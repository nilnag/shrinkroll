import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import ShrinkrollCore
import VideoToolbox

public actor VideoCompressionEngine {
    private var activeTask: Task<Void, Never>?
    private var cancelFlag: OSAllocatedUnfairLock<Bool>?

    public init() {}

    public func cancelCurrent() {
        cancelFlag?.withLock { $0 = true }
        activeTask?.cancel()
        activeTask = nil
        cancelFlag = nil
    }

    public func compressVideo(
        sourceURL: URL,
        preset: CompressionPreset,
        codec: VideoCodec,
        sourceBytes: Int64,
        trimRange: TrimRange?,
        preserveGPS: Bool
    ) -> AsyncStream<CompressionProgressEvent> {
        cancelCurrent()
        let localCancelFlag = OSAllocatedUnfairLock(initialState: false)
        self.cancelFlag = localCancelFlag

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                await Self.executePipeline(
                    sourceURL: sourceURL, preset: preset, codec: codec, sourceBytes: sourceBytes,
                    trimRange: trimRange, preserveGPS: preserveGPS,
                    cancelFlag: localCancelFlag, continuation: continuation
                )
            }
            self.activeTask = task
            continuation.onTermination = { _ in localCancelFlag.withLock { $0 = true }; task.cancel() }
        }
    }

    // MARK: - Pipeline Types

    private struct HDRColorSpec: Sendable {
        let primaries: String, transferFunction: String, yCbCrMatrix: String
    }

    private struct SourceInspection: Sendable {
        let durationSeconds: TimeInterval, naturalWidth: Double, naturalHeight: Double
        let transform: CGAffineTransform, hasAudio: Bool, isHDR: Bool, hdrColorSpec: HDRColorSpec?
    }

    private struct EncodeConfig: Sendable {
        let sourceURL: URL, outputURL: URL, fileType: AVFileType, codec: VideoCodec
        let width: Int, height: Int, videoBitrateBps: Int, audioBitrateBps: Int
        let preserveHDR: Bool, inspection: SourceInspection
        let timeRangeStartSeconds: TimeInterval, timeRangeDurationSeconds: TimeInterval, preserveGPS: Bool
    }

    // MARK: - Pipeline Execution

    private nonisolated static func executePipeline(
        sourceURL: URL,
        preset: CompressionPreset,
        codec: VideoCodec,
        sourceBytes: Int64,
        trimRange: TrimRange?,
        preserveGPS: Bool,
        cancelFlag: OSAllocatedUnfairLock<Bool>,
        continuation: AsyncStream<CompressionProgressEvent>.Continuation
    ) async {
        defer { continuation.finish() }
        if isCancelled(cancelFlag) { continuation.yield(.cancelled); return }

        if trimRange == nil,
           let targetCap = preset.targetCapBytes,
           BitrateCalculator.isAlreadyWithinCap(sourceBytes: sourceBytes, targetCapBytes: targetCap)
        {
            continuation.yield(.alreadyWithinCap)
            return
        }

        let inspection: SourceInspection
        do { inspection = try await inspectSource(url: sourceURL) }
        catch is CancellationError { continuation.yield(.cancelled); return }
        catch { continuation.yield(.failed(error.localizedDescription)); return }

        let startSeconds: TimeInterval
        let effectiveDuration: TimeInterval
        if let trimRange {
            let clampedEnd = min(trimRange.endSeconds, inspection.durationSeconds)
            guard clampedEnd > trimRange.startSeconds else {
                continuation.yield(.failed("Selected trim range is outside the video duration."))
                return
            }
            startSeconds = trimRange.startSeconds
            effectiveDuration = clampedEnd - trimRange.startSeconds
        } else {
            startSeconds = 0
            effectiveDuration = inspection.durationSeconds
        }

        let profile = preset.encodeProfile(for: codec)
        var currentVideoBitrate: Int
        let audioBitrate: Int
        let estimatedOutputBytes: Int64

        if let targetCapBytes = preset.targetCapBytes {
            switch BitrateCalculator.calculate(
                durationSeconds: effectiveDuration,
                targetCapBytes: targetCapBytes,
                hasAudio: inspection.hasAudio,
                sourceBytes: trimRange == nil ? sourceBytes : nil
            ) {
            case .cannotFit(let maxDuration, _):
                continuation.yield(.failed("Clip is too long for \(DecimalByteFormatter.format(targetCapBytes)). Trim to \(Int(maxDuration))s or shorter."))
                return
            case .fit(let videoBps, let audioBps, let estBytes):
                currentVideoBitrate = videoBps; audioBitrate = audioBps; estimatedOutputBytes = estBytes
            }
        } else {
            currentVideoBitrate = profile.defaultVideoBitrateBps ?? (codec == .hevc ? 4_500_000 : 7_500_000)
            audioBitrate = inspection.hasAudio ? profile.defaultAudioBitrateBps : 0
            let rawEst = ceil((Double(currentVideoBitrate + audioBitrate) * effectiveDuration) / 8.0)
            estimatedOutputBytes = (rawEst.isFinite && rawEst > 0 && rawEst < Double(Int64.max)) ? Int64(rawEst) : max(sourceBytes, 1)
        }

        if case .insufficient(let required, let available, _) = FreeSpaceGuard.evaluate(
            availableBytes: availableTemporaryStorageBytes(),
            estimatedOutputBytes: estimatedOutputBytes
        ) {
            continuation.yield(.insufficientSpace(requiredBytes: required, availableBytes: available))
            return
        }

        let (outWidth, outHeight) = computeOutputDimensions(
            naturalWidth: inspection.naturalWidth,
            naturalHeight: inspection.naturalHeight,
            maxLongEdge: profile.maxLongEdgePixels
        )
        let preserveHDR = inspection.isHDR && codec == .hevc
        let fileType: AVFileType = preserveHDR ? .mov : .mp4
        let fileExtension = preserveHDR ? "mov" : "mp4"

        var isRetry = false
        while true {
            if isCancelled(cancelFlag) { continuation.yield(.cancelled); return }
            let outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("shrinkroll-video-\(UUID().uuidString)")
                .appendingPathExtension(fileExtension)

            let config = EncodeConfig(
                sourceURL: sourceURL, outputURL: outputURL, fileType: fileType, codec: codec,
                width: outWidth, height: outHeight, videoBitrateBps: currentVideoBitrate, audioBitrateBps: audioBitrate,
                preserveHDR: preserveHDR, inspection: inspection,
                timeRangeStartSeconds: startSeconds, timeRangeDurationSeconds: effectiveDuration, preserveGPS: preserveGPS
            )

            do {
                try await runTranscode(config: config, cancelFlag: cancelFlag) { continuation.yield(.progress($0)) }
            } catch is CancellationError {
                removeFileIfExists(outputURL); continuation.yield(.cancelled); return
            } catch {
                removeFileIfExists(outputURL); continuation.yield(.failed(error.localizedDescription)); return
            }

            let actualBytes = fileSizeBytes(at: outputURL)
            if let targetCapBytes = preset.targetCapBytes {
                switch BitrateCalculator.verifyEncodedSize(
                    actualBytes: actualBytes,
                    targetCapBytes: targetCapBytes,
                    usedVideoBitrateBps: currentVideoBitrate,
                    isRetry: isRetry
                ) {
                case .compliant(let bytes, _):
                    continuation.yield(.progress(1.0))
                    continuation.yield(.finished(outputURL: outputURL, outputBytes: bytes, wasHDRPreserved: preserveHDR))
                    return
                case .retryRecommended(let retryBps, _, _):
                    removeFileIfExists(outputURL)
                    isRetry = true
                    currentVideoBitrate = retryBps
                    continuation.yield(.retrying(newVideoBitrateBps: retryBps))
                    continue
                case .exceededCap(let overBytes, let capBytes):
                    removeFileIfExists(outputURL)
                    continuation.yield(.exceededCap(actualBytes: overBytes, targetCapBytes: capBytes))
                    return
                case .invalidOutput:
                    removeFileIfExists(outputURL)
                    continuation.yield(.failed("Encoded video output was empty."))
                    return
                }
            } else {
                guard actualBytes > 0 else {
                    removeFileIfExists(outputURL); continuation.yield(.failed("Encoded video output was empty.")); return
                }
                continuation.yield(.progress(1.0))
                continuation.yield(.finished(outputURL: outputURL, outputBytes: actualBytes, wasHDRPreserved: preserveHDR))
                return
            }
        }
    }

    // MARK: - AVAsset Inspection & Transcode

    private nonisolated static func inspectSource(url: URL) async throws -> SourceInspection {
        let asset = AVURLAsset(url: url)
        let (duration, tracks) = try await asset.load(.duration, .tracks)
        guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else {
            throw ShrinkrollServiceError.encodeFailed("Source video contains no video track.")
        }
        let durationSeconds = CMTimeGetSeconds(duration)
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw ShrinkrollServiceError.encodeFailed("Source video has an invalid duration.")
        }
        let (naturalSize, transform, characteristics, formatDescriptions) = try await videoTrack.load(
            .naturalSize, .preferredTransform, .mediaCharacteristics, .formatDescriptions
        )
        let detectedSpec = detectHDRColorSpec(from: formatDescriptions)
        let isHDR = characteristics.contains(.containsHDRVideo) || detectedSpec != nil
        return SourceInspection(
            durationSeconds: durationSeconds,
            naturalWidth: abs(Double(naturalSize.width)),
            naturalHeight: abs(Double(naturalSize.height)),
            transform: transform,
            hasAudio: tracks.contains { $0.mediaType == .audio },
            isHDR: isHDR,
            hdrColorSpec: detectedSpec
        )
    }

    private nonisolated static func runTranscode(
        config: EncodeConfig,
        cancelFlag: OSAllocatedUnfairLock<Bool>,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: config.sourceURL)
        let (tracks, sourceMetadata) = try await asset.load(.tracks, .metadata)
        let audioTracks = tracks.filter { $0.mediaType == .audio }
        guard let videoTrack = tracks.first(where: { $0.mediaType == .video }) else {
            throw ShrinkrollServiceError.encodeFailed("Source video track unavailable.")
        }

        let reader = try AVAssetReader(asset: asset)
        let startTime = CMTime(seconds: config.timeRangeStartSeconds, preferredTimescale: 600)
        reader.timeRange = CMTimeRange(start: startTime, duration: CMTime(seconds: config.timeRangeDurationSeconds, preferredTimescale: 600))

        let pixelFormat: OSType = config.preserveHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw ShrinkrollServiceError.encodeFailed("Cannot configure video reader output.") }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        if config.inspection.hasAudio, !audioTracks.isEmpty {
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
            ]
            let mixOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: pcmSettings)
            mixOutput.alwaysCopiesSampleData = false
            if reader.canAdd(mixOutput) { reader.add(mixOutput); audioOutput = mixOutput }
        }

        let writer = try AVAssetWriter(outputURL: config.outputURL, fileType: config.fileType)
        writer.shouldOptimizeForNetworkUse = true
        writer.metadata = filteredMetadata(from: sourceMetadata, preserveGPS: config.preserveGPS)

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: buildVideoWriterSettings(config: config))
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = config.inspection.transform
        guard writer.canAdd(videoInput) else { throw ShrinkrollServiceError.encodeFailed("Cannot configure video writer input.") }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
                AVEncoderBitRateKey: max(BitrateCalculator.minimumAudioBitrateBps, config.audioBitrateBps)
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) { writer.add(input); audioInput = input }
        }

        guard reader.startReading() else {
            throw ShrinkrollServiceError.encodeFailed(reader.error?.localizedDescription ?? "Failed starting video reader.")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Failed starting video writer.")
        }
        writer.startSession(atSourceTime: startTime)

        var videoDone = false, audioDone = (audioOutput == nil || audioInput == nil), lastReported = -1.0
        while !videoDone || !audioDone {
            if isCancelled(cancelFlag) { reader.cancelReading(); writer.cancelWriting(); throw CancellationError() }
            var didWork = false
            if !videoDone, videoInput.isReadyForMoreMediaData {
                if let sample = videoOutput.copyNextSampleBuffer() {
                    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                    if pts.isValid, config.timeRangeDurationSeconds > 0 {
                        let fraction = min(0.99, max(0.0, CMTimeGetSeconds(CMTimeSubtract(pts, startTime)) / config.timeRangeDurationSeconds))
                        if fraction - lastReported >= 0.02 { lastReported = fraction; onProgress(fraction) }
                    }
                    if !videoInput.append(sample) {
                        reader.cancelReading(); writer.cancelWriting()
                        throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Failed appending video frame.")
                    }
                    didWork = true
                } else { videoInput.markAsFinished(); videoDone = true; didWork = true }
            }
            if !audioDone, let aOut = audioOutput, let aIn = audioInput, aIn.isReadyForMoreMediaData {
                if let sample = aOut.copyNextSampleBuffer() {
                    if !aIn.append(sample) {
                        reader.cancelReading(); writer.cancelWriting()
                        throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Failed appending audio sample.")
                    }
                    didWork = true
                } else { aIn.markAsFinished(); audioDone = true; didWork = true }
            }
            if !didWork {
                if reader.status == .failed {
                    writer.cancelWriting()
                    throw ShrinkrollServiceError.encodeFailed(reader.error?.localizedDescription ?? "Video reader failed.")
                }
                if writer.status == .failed {
                    reader.cancelReading()
                    throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Video writer failed.")
                }
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        if reader.status == .failed {
            writer.cancelWriting()
            throw ShrinkrollServiceError.encodeFailed(reader.error?.localizedDescription ?? "Video reader failed.")
        }
        await withCheckedContinuation { (finishCont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { finishCont.resume() }
        }
        if isCancelled(cancelFlag) { throw CancellationError() }
        guard writer.status == .completed else {
            throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Video writer did not complete.")
        }
    }

    // MARK: - Settings & Utilities

    private nonisolated static func buildVideoWriterSettings(config: EncodeConfig) -> [String: Any] {
        var compression: [String: Any] = [AVVideoAverageBitRateKey: max(BitrateCalculator.minimumVideoBitrateBps, config.videoBitrateBps)]
        let codecType: AVVideoCodecType
        switch config.codec {
        case .hevc:
            codecType = .hevc
            if config.preserveHDR { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        case .h264:
            codecType = .h264
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }

        var settings: [String: Any] = [
            AVVideoCodecKey: codecType, AVVideoWidthKey: config.width, AVVideoHeightKey: config.height,
            AVVideoCompressionPropertiesKey: compression
        ]
        if config.preserveHDR {
            let spec = config.inspection.hdrColorSpec ?? HDRColorSpec(
                primaries: AVVideoColorPrimaries_ITU_R_2020,
                transferFunction: AVVideoTransferFunction_ITU_R_2100_HLG,
                yCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_2020
            )
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: spec.primaries,
                AVVideoTransferFunctionKey: spec.transferFunction,
                AVVideoYCbCrMatrixKey: spec.yCbCrMatrix
            ]
        } else if config.codec == .h264 {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }
        return settings
    }

    private nonisolated static func detectHDRColorSpec(from descriptions: [CMFormatDescription]) -> HDRColorSpec? {
        guard let first = descriptions.first,
              let ext = CMFormatDescriptionGetExtensions(first) as? [CFString: Any],
              let transfer = ext[kCVImageBufferTransferFunctionKey] as? String
        else { return nil }
        let mappedTransfer: String
        if transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String) {
            mappedTransfer = AVVideoTransferFunction_SMPTE_ST_2084_PQ
        } else if transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String) {
            mappedTransfer = AVVideoTransferFunction_ITU_R_2100_HLG
        } else {
            return nil
        }
        let primaries = (ext[kCVImageBufferColorPrimariesKey] as? String) == (kCVImageBufferColorPrimaries_P3_D65 as String)
            ? AVVideoColorPrimaries_P3_D65 : AVVideoColorPrimaries_ITU_R_2020
        let matrix = (ext[kCVImageBufferYCbCrMatrixKey] as? String) == (kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
            ? AVVideoYCbCrMatrix_ITU_R_709_2 : AVVideoYCbCrMatrix_ITU_R_2020
        return HDRColorSpec(primaries: primaries, transferFunction: mappedTransfer, yCbCrMatrix: matrix)
    }

    private nonisolated static func filteredMetadata(from items: [AVMetadataItem], preserveGPS: Bool) -> [AVMetadataItem] {
        items.filter { item in
            if preserveGPS { return true }
            if item.commonKey == .commonKeyLocation { return false }
            if let id = item.identifier {
                if id == .quickTimeMetadataLocationISO6709 || id == .quickTimeUserDataLocationISO6709 { return false }
                let raw = id.rawValue.lowercased()
                if raw.contains("location") || raw.contains("gps") || raw.contains("xyz") { return false }
            }
            return true
        }
    }

    private nonisolated static func computeOutputDimensions(naturalWidth: Double, naturalHeight: Double, maxLongEdge: Int?) -> (Int, Int) {
        let safeW = max(2.0, naturalWidth), safeH = max(2.0, naturalHeight)
        let longEdge = max(safeW, safeH)
        let scale = (maxLongEdge.map { $0 > 0 && longEdge > Double($0) ? Double($0) / longEdge : 1.0 }) ?? 1.0
        return (max(2, (Int((safeW * scale).rounded()) / 2) * 2), max(2, (Int((safeH * scale).rounded()) / 2) * 2))
    }

    private nonisolated static func availableTemporaryStorageBytes() -> Int64 {
        (try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
    }

    private nonisolated static func fileSizeBytes(at url: URL) -> Int64 { Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    private nonisolated static func removeFileIfExists(_ url: URL) { try? FileManager.default.removeItem(at: url) }
    private nonisolated static func isCancelled(_ cancelFlag: OSAllocatedUnfairLock<Bool>) -> Bool { Task.isCancelled || cancelFlag.withLock { $0 } }
}
