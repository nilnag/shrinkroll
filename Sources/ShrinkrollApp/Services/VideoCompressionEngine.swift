import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import os
import ShrinkrollCore
import VideoToolbox

public actor VideoCompressionEngine {
    private final class EventChannel: Sendable {
        private struct State: Sendable {
            var buffer: [CompressionProgressEvent] = []
            var head: Int = 0
            var finished = false
            var terminated = false
            var waiter: CheckedContinuation<CompressionProgressEvent?, Never>?
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        @discardableResult
        func yield(_ event: CompressionProgressEvent) -> Bool {
            enum YieldAction { case delivered(CheckedContinuation<CompressionProgressEvent?, Never>), enqueued, terminated }
            let action: YieldAction = state.withLock { s in
                guard !s.finished, !s.terminated else { return .terminated }
                if let w = s.waiter {
                    s.waiter = nil
                    return .delivered(w)
                }
                s.buffer.append(event)
                return .enqueued
            }
            switch action {
            case let .delivered(waiter):
                waiter.resume(returning: event)
                return true
            case .enqueued:
                return true
            case .terminated:
                return false
            }
        }

        func finish() {
            let waiter: CheckedContinuation<CompressionProgressEvent?, Never>? = state.withLock { s in
                s.finished = true
                let w = s.waiter
                s.waiter = nil
                return w
            }
            waiter?.resume(returning: nil)
        }

        func terminate() {
            let waiter: CheckedContinuation<CompressionProgressEvent?, Never>? = state.withLock { s in
                s.terminated = true
                s.finished = true
                s.buffer.removeAll()
                s.head = 0
                let w = s.waiter
                s.waiter = nil
                return w
            }
            waiter?.resume(returning: nil)
        }

        func next() async -> CompressionProgressEvent? {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let immediate: CompressionProgressEvent?? = state.withLock { s in
                        if s.head < s.buffer.count {
                            let item = s.buffer[s.head]
                            s.head += 1
                            if s.head == s.buffer.count {
                                s.buffer.removeAll(keepingCapacity: false)
                                s.head = 0
                            }
                            return .some(item)
                        }
                        if s.finished || s.terminated {
                            return .some(nil)
                        }
                        s.waiter = continuation
                        return nil
                    }
                    if let immediate {
                        continuation.resume(returning: immediate)
                    }
                }
            } onCancel: {
                self.terminate()
            }
        }
    }

    private final class StreamLease: Sendable {
        let streamID: UUID
        let cancelFlag: OSAllocatedUnfairLock<Bool>
        let unclaimedExports: OSAllocatedUnfairLock<[UUID: URL]>
        let channel: EventChannel
        let taskBox = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

        init(
            streamID: UUID,
            cancelFlag: OSAllocatedUnfairLock<Bool>,
            unclaimedExports: OSAllocatedUnfairLock<[UUID: URL]>,
            channel: EventChannel
        ) {
            self.streamID = streamID
            self.cancelFlag = cancelFlag
            self.unclaimedExports = unclaimedExports
            self.channel = channel
        }

        func cancelAndCleanupUnclaimed() {
            cancelFlag.withLock { $0 = true }
            taskBox.withLock { $0 }?.cancel()
            channel.terminate()
            if let url = unclaimedExports.withLock({ $0.removeValue(forKey: streamID) }) {
                VideoCompressionEngine.removeFileIfExists(url)
            }
        }

        deinit {
            cancelAndCleanupUnclaimed()
        }
    }

    private var activeTask: Task<Void, Never>?
    private var cancelFlag: OSAllocatedUnfairLock<Bool>?
    private var activeStreamID: UUID?
    private let unclaimedExports = OSAllocatedUnfairLock<[UUID: URL]>(initialState: [:])

    public init() {}

    public func claimFinishedExport(_ url: URL) {
        unclaimedExports.withLock { map in
            for (sid, pending) in map where pending == url {
                map.removeValue(forKey: sid)
            }
        }
    }

    public func cancelCurrent() {
        cancelFlag?.withLock { $0 = true }
        activeTask?.cancel()
        if let sid = activeStreamID, let url = unclaimedExports.withLock({ $0.removeValue(forKey: sid) }) {
            Self.removeFileIfExists(url)
        }
        activeTask = nil
        cancelFlag = nil
        activeStreamID = nil
    }

    public func cancelCurrentAndWait() async {
        cancelFlag?.withLock { $0 = true }
        let taskToAwait = activeTask
        let streamIDToClean = activeStreamID
        taskToAwait?.cancel()
        activeTask = nil
        cancelFlag = nil
        activeStreamID = nil
        if let taskToAwait { await taskToAwait.value }
        if let sid = streamIDToClean, let url = unclaimedExports.withLock({ $0.removeValue(forKey: sid) }) {
            Self.removeFileIfExists(url)
        }
    }

    public func compressVideo(
        sourceURL: URL, preset: CompressionPreset, codec: VideoCodec,
        sourceBytes: Int64, trimRange: TrimRange?, preserveGPS: Bool,
        enforceSmallerThanSource: Bool = true,
        fallbackLocation: Coordinate2D? = nil,
        tempFilePrefix: String = "shrinkroll-video-"
    ) -> AsyncStream<CompressionProgressEvent> {
        cancelCurrent()
        let streamID = UUID()
        let localCancelFlag = OSAllocatedUnfairLock(initialState: false)
        let registry = self.unclaimedExports
        let channel = EventChannel()
        let lease = StreamLease(streamID: streamID, cancelFlag: localCancelFlag, unclaimedExports: registry, channel: channel)
        self.cancelFlag = localCancelFlag
        self.activeStreamID = streamID

        let task = Task.detached(priority: .userInitiated) {
            await Self.executePipeline(
                sourceURL: sourceURL, preset: preset, codec: codec, sourceBytes: sourceBytes,
                trimRange: trimRange, preserveGPS: preserveGPS,
                enforceSmallerThanSource: enforceSmallerThanSource,
                fallbackLocation: fallbackLocation,
                tempFilePrefix: tempFilePrefix,
                streamID: streamID, unclaimedExports: registry,
                cancelFlag: localCancelFlag, channel: channel
            )
        }
        lease.taskBox.withLock { $0 = task }
        self.activeTask = task

        return AsyncStream<CompressionProgressEvent>(
            unfolding: { [lease, channel] in
                _ = lease
                return await channel.next()
            },
            onCancel: {
                lease.cancelAndCleanupUnclaimed()
            }
        )
    }

    // MARK: - Pipeline Types

    private struct HDRColorSpec: Sendable {
        let primaries: String, transferFunction: String, yCbCrMatrix: String
    }

    private struct SourceInspection: Sendable {
        let durationSeconds: TimeInterval, naturalWidth: Double, naturalHeight: Double
        let transform: CGAffineTransform, audioTrackCount: Int
        let estimatedVideoBitrateBps: Int?, isHDR: Bool, hdrColorSpec: HDRColorSpec?, hdrTransferFunction: String?
        var hasAudio: Bool { audioTrackCount > 0 }
    }

    private struct EncodeConfig: Sendable {
        let sourceURL: URL, outputURL: URL, fileType: AVFileType, codec: VideoCodec
        let width: Int, height: Int, videoBitrateBps: Int, audioBitrateBps: Int
        let preserveHDR: Bool, inspection: SourceInspection
        let timeRangeStartSeconds: TimeInterval, timeRangeDurationSeconds: TimeInterval, preserveGPS: Bool
        let fallbackLocation: Coordinate2D?
    }

    // MARK: - Pipeline Execution

    private nonisolated static func executePipeline(
        sourceURL: URL, preset: CompressionPreset, codec: VideoCodec,
        sourceBytes: Int64, trimRange: TrimRange?, preserveGPS: Bool,
        enforceSmallerThanSource: Bool,
        fallbackLocation: Coordinate2D?,
        tempFilePrefix: String,
        streamID: UUID, unclaimedExports: OSAllocatedUnfairLock<[UUID: URL]>,
        cancelFlag: OSAllocatedUnfairLock<Bool>,
        channel: EventChannel
    ) async {
        defer { channel.finish() }
        if isCancelled(cancelFlag) { channel.yield(.cancelled); return }

        if enforceSmallerThanSource, trimRange == nil, let targetCap = preset.targetCapBytes,
           BitrateCalculator.isAlreadyWithinCap(sourceBytes: sourceBytes, targetCapBytes: targetCap) {
            channel.yield(.alreadyWithinCap); return
        }

        let inspection: SourceInspection
        do { inspection = try await inspectSource(url: sourceURL) }
        catch is CancellationError { channel.yield(.cancelled); return }
        catch {
            channel.yield(.failed(error.localizedDescription, diagnosticCode: SafetyGuards.diagnosticSummary(for: error)))
            return
        }

        let startSeconds: TimeInterval, effectiveDuration: TimeInterval
        if let trimRange {
            let clampedEnd = min(trimRange.endSeconds, inspection.durationSeconds)
            guard clampedEnd > trimRange.startSeconds else {
                channel.yield(.failed("Selected trim range is outside the video duration.", diagnosticCode: "VideoCompressionEngine.trimRangeOutOfBounds")); return
            }
            startSeconds = trimRange.startSeconds; effectiveDuration = clampedEnd - trimRange.startSeconds
        } else { startSeconds = 0; effectiveDuration = inspection.durationSeconds }

        let profile = preset.encodeProfile(for: codec)
        var currentVideoBitrate: Int; let audioBitrate: Int; let estimatedOutputBytes: Int64

        if let targetCapBytes = preset.targetCapBytes {
            let calcSourceBytes: Int64? = (trimRange == nil && enforceSmallerThanSource) ? sourceBytes : nil
            switch BitrateCalculator.calculate(
                durationSeconds: effectiveDuration, targetCapBytes: targetCapBytes,
                hasAudio: inspection.hasAudio, sourceBytes: calcSourceBytes
            ) {
            case .cannotFit(let maxDuration, _):
                channel.yield(.failed("Clip is too long for \(DecimalByteFormatter.format(targetCapBytes)). Trim to \(Int(maxDuration))s or shorter.", diagnosticCode: "VideoCompressionEngine.cannotFitCap")); return
            case .fit(let videoBps, let audioBps, let estBytes):
                currentVideoBitrate = videoBps; audioBitrate = audioBps; estimatedOutputBytes = estBytes
            }
        } else {
            let profileVideoBps = profile.defaultVideoBitrateBps ?? (codec == .hevc ? 4_500_000 : 7_500_000)
            audioBitrate = inspection.hasAudio ? profile.defaultAudioBitrateBps : 0
            let fallbackSourceBps: Int = {
                guard sourceBytes > 0, inspection.durationSeconds > 0 else { return 0 }
                let rawVideo = max(0, (Double(sourceBytes) * 8.0 / inspection.durationSeconds) - Double(audioBitrate))
                return rawVideo.isFinite ? Int(min(rawVideo, Double(Int.max / 2))) : 0
            }()
            let sourceAvgVideoBps = inspection.estimatedVideoBitrateBps ?? fallbackSourceBps
            currentVideoBitrate = sourceAvgVideoBps > 0
                ? min(profileVideoBps, max(BitrateCalculator.minimumVideoBitrateBps, Int(Double(sourceAvgVideoBps) * 0.85)))
                : profileVideoBps
            let rawEst = ceil((Double(currentVideoBitrate + audioBitrate) * effectiveDuration) / 8.0)
            estimatedOutputBytes = (rawEst.isFinite && rawEst > 0 && rawEst < Double(Int64.max)) ? Int64(rawEst) : max(sourceBytes, 1)
        }

        if case .insufficient(let required, let available, _) = FreeSpaceGuard.evaluate(
            availableBytes: availableTemporaryStorageBytes(), estimatedOutputBytes: estimatedOutputBytes
        ) {
            channel.yield(.insufficientSpace(requiredBytes: required, availableBytes: available)); return
        }

        let (outWidth, outHeight) = computeOutputDimensions(
            naturalWidth: inspection.naturalWidth, naturalHeight: inspection.naturalHeight, maxLongEdge: profile.maxLongEdgePixels
        )
        // Require a known HDR color spec to preserve HDR; unknown HDR transfers fall back explicitly to SDR BT.709.
        let preserveHDR = inspection.isHDR && codec == .hevc && inspection.hdrColorSpec != nil
        let fileType: AVFileType = preserveHDR ? .mov : .mp4
        let fileExtension = preserveHDR ? "mov" : "mp4"

        var isRetry = false
        let safePrefix = tempFilePrefix.hasPrefix("shrinkroll-") ? tempFilePrefix : "shrinkroll-video-"
        while true {
            if isCancelled(cancelFlag) { channel.yield(.cancelled); return }
            let outputURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(safePrefix)\(UUID().uuidString)")
                .appendingPathExtension(fileExtension)
            let config = EncodeConfig(
                sourceURL: sourceURL, outputURL: outputURL, fileType: fileType, codec: codec,
                width: outWidth, height: outHeight, videoBitrateBps: currentVideoBitrate, audioBitrateBps: audioBitrate,
                preserveHDR: preserveHDR, inspection: inspection,
                timeRangeStartSeconds: startSeconds, timeRangeDurationSeconds: effectiveDuration,
                preserveGPS: preserveGPS, fallbackLocation: fallbackLocation
            )

            do {
                try await runTranscode(config: config, cancelFlag: cancelFlag) { channel.yield(.progress($0)) }
            } catch is CancellationError {
                removeFileIfExists(outputURL); channel.yield(.cancelled); return
            } catch {
                removeFileIfExists(outputURL)
                channel.yield(.failed(error.localizedDescription, diagnosticCode: SafetyGuards.diagnosticSummary(for: error)))
                return
            }

            if isCancelled(cancelFlag) { removeFileIfExists(outputURL); channel.yield(.cancelled); return }

            let actualBytes = fileSizeBytes(at: outputURL)
            if let targetCapBytes = preset.targetCapBytes {
                switch BitrateCalculator.verifyEncodedSize(
                    actualBytes: actualBytes, targetCapBytes: targetCapBytes,
                    usedVideoBitrateBps: currentVideoBitrate, isRetry: isRetry
                ) {
                case .compliant(let bytes, _):
                    await finalizeAndEmit(outputURL: outputURL, outputBytes: bytes, sourceBytes: sourceBytes,
                                          enforceSmallerThanSource: enforceSmallerThanSource,
                                          preserveGPS: preserveGPS, expectedHDRTransfer: preserveHDR ? inspection.hdrTransferFunction : nil,
                                          streamID: streamID, unclaimedExports: unclaimedExports,
                                          cancelFlag: cancelFlag, channel: channel)
                    return
                case .retryRecommended(let retryBps, _, _):
                    removeFileIfExists(outputURL); isRetry = true; currentVideoBitrate = retryBps
                    channel.yield(.retrying(newVideoBitrateBps: retryBps)); continue
                case .exceededCap(let overBytes, let capBytes):
                    removeFileIfExists(outputURL); channel.yield(.exceededCap(actualBytes: overBytes, targetCapBytes: capBytes)); return
                case .invalidOutput:
                    removeFileIfExists(outputURL); channel.yield(.failed("Encoded video output was empty.", diagnosticCode: "VideoCompressionEngine.emptyOutput")); return
                }
            } else {
                await finalizeAndEmit(outputURL: outputURL, outputBytes: actualBytes, sourceBytes: sourceBytes,
                                      enforceSmallerThanSource: enforceSmallerThanSource,
                                      preserveGPS: preserveGPS, expectedHDRTransfer: preserveHDR ? inspection.hdrTransferFunction : nil,
                                      streamID: streamID, unclaimedExports: unclaimedExports,
                                      cancelFlag: cancelFlag, channel: channel)
                return
            }
        }
    }

    private nonisolated static func finalizeAndEmit(
        outputURL: URL, outputBytes: Int64, sourceBytes: Int64,
        enforceSmallerThanSource: Bool,
        preserveGPS: Bool,
        expectedHDRTransfer: String?,
        streamID: UUID, unclaimedExports: OSAllocatedUnfairLock<[UUID: URL]>,
        cancelFlag: OSAllocatedUnfairLock<Bool>, channel: EventChannel
    ) async {
        guard outputBytes > 0 else {
            removeFileIfExists(outputURL); channel.yield(.failed("Encoded video output was empty.", diagnosticCode: "VideoCompressionEngine.emptyOutput")); return
        }
        if enforceSmallerThanSource && sourceBytes > 0 && outputBytes >= sourceBytes {
            removeFileIfExists(outputURL); channel.yield(.notSmallerThanOriginal(actualBytes: outputBytes, sourceBytes: sourceBytes)); return
        }
        if !preserveGPS {
            do {
                if try await hasLocationMetadata(url: outputURL) {
                    removeFileIfExists(outputURL)
                    let stripErr = ShrinkrollServiceError.metadataStripFailed("Location metadata remained in exported video.")
                    channel.yield(.failed(stripErr.localizedDescription, diagnosticCode: SafetyGuards.diagnosticSummary(for: stripErr)))
                    return
                }
            } catch {
                removeFileIfExists(outputURL)
                let stripErr = ShrinkrollServiceError.metadataStripFailed(error.localizedDescription)
                channel.yield(.failed(stripErr.localizedDescription, diagnosticCode: SafetyGuards.diagnosticSummary(for: stripErr)))
                return
            }
        }
        if isCancelled(cancelFlag) { removeFileIfExists(outputURL); channel.yield(.cancelled); return }
        let outputTransfer = await inspectHDRTransferFunction(url: outputURL)
        let actualHDRPreserved: Bool = {
            guard let expectedHDRTransfer,
                  !expectedHDRTransfer.isEmpty,
                  !expectedHDRTransfer.hasSuffix("Unknown")
            else { return false }
            return outputTransfer == expectedHDRTransfer
        }()
        if isCancelled(cancelFlag) { removeFileIfExists(outputURL); channel.yield(.cancelled); return }
        channel.yield(.progress(1.0))
        unclaimedExports.withLock { $0[streamID] = outputURL }
        if isCancelled(cancelFlag) {
            if let unclaimed = unclaimedExports.withLock({ $0.removeValue(forKey: streamID) }) {
                removeFileIfExists(unclaimed)
            }
            channel.yield(.cancelled)
            return
        }
        if !channel.yield(.finished(outputURL: outputURL, outputBytes: outputBytes, wasHDRPreserved: actualHDRPreserved)) {
            if let unclaimed = unclaimedExports.withLock({ $0.removeValue(forKey: streamID) }) {
                removeFileIfExists(unclaimed)
            }
        }
    }

    // MARK: - AVAsset Inspection & Transcode

    private nonisolated static func inspectSource(url: URL) async throws -> SourceInspection {
        let asset = AVURLAsset(url: url)
        let (duration, tracks) = try await asset.load(.duration, .tracks)
        let videoTracks = tracks.filter { $0.mediaType == .video }
        guard videoTracks.count == 1, let videoTrack = videoTracks.first else {
            throw ShrinkrollServiceError.encodeFailed(
                videoTracks.isEmpty ? "Source video contains no video track." : "Videos with multiple video tracks are not supported."
            )
        }
        let durationSeconds = CMTimeGetSeconds(duration)
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw ShrinkrollServiceError.encodeFailed("Source video has an invalid duration.")
        }
        let (naturalSize, transform, characteristics, formatDescriptions, estRate) = try await videoTrack.load(
            .naturalSize, .preferredTransform, .mediaCharacteristics, .formatDescriptions, .estimatedDataRate
        )
        let detectedSpec = detectHDRColorSpec(from: formatDescriptions)
        let transferFunction = detectHDRTransferLabel(from: formatDescriptions)
        let isHDR = characteristics.contains(.containsHDRVideo) || detectedSpec != nil || transferFunction != nil
        let estBps: Int? = (estRate.isFinite && estRate > 0) ? Int(min(Double(estRate), Double(Int.max / 2))) : nil
        return SourceInspection(
            durationSeconds: durationSeconds, naturalWidth: abs(Double(naturalSize.width)),
            naturalHeight: abs(Double(naturalSize.height)), transform: transform,
            audioTrackCount: tracks.filter { $0.mediaType == .audio }.count,
            estimatedVideoBitrateBps: estBps, isHDR: isHDR, hdrColorSpec: detectedSpec,
            hdrTransferFunction: transferFunction
        )
    }

    private nonisolated static func selectPrimaryAudioTrack(from audioTracks: [AVAssetTrack]) async -> AVAssetTrack? {
        var fallback: AVAssetTrack?
        for track in audioTracks {
            guard let (enabled, decodable, descs) = try? await track.load(.isEnabled, .isDecodable, .formatDescriptions),
                  enabled, decodable else { continue }
            if fallback == nil { fallback = track }
            for desc in descs {
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                   asbd.mFormatID == kAudioFormatMPEG4AAC, asbd.mChannelsPerFrame >= 1, asbd.mChannelsPerFrame <= 2 {
                    return track
                }
            }
        }
        return fallback
    }

    private nonisolated static func runTranscode(
        config: EncodeConfig, cancelFlag: OSAllocatedUnfairLock<Bool>, onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: config.sourceURL)
        let (tracks, sourceMetadata) = try await asset.load(.tracks, .metadata)
        let audioTracks = tracks.filter { $0.mediaType == .audio }
        let videoTracks = tracks.filter { $0.mediaType == .video }
        guard videoTracks.count == 1, let videoTrack = videoTracks.first else {
            throw ShrinkrollServiceError.encodeFailed(
                videoTracks.isEmpty ? "Source video track unavailable." : "Videos with multiple video tracks are not supported."
            )
        }

        let reader = try AVAssetReader(asset: asset)
        let startTime = CMTime(seconds: config.timeRangeStartSeconds, preferredTimescale: 600)
        let durationTime = CMTime(seconds: config.timeRangeDurationSeconds, preferredTimescale: 600)
        guard CMTimeCompare(durationTime, .zero) > 0 else {
            throw ShrinkrollServiceError.encodeFailed("Trim duration is too short.")
        }
        reader.timeRange = CMTimeRange(start: startTime, duration: durationTime)

        let pixelFormat: OSType = config.preserveHDR ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw ShrinkrollServiceError.encodeFailed("Cannot configure video reader output.") }
        reader.add(videoOutput)

        let expectsAudio = !audioTracks.isEmpty
        var audioOutput: AVAssetReaderTrackOutput?
        if expectsAudio {
            guard let chosenAudio = await selectPrimaryAudioTrack(from: audioTracks) else {
                throw ShrinkrollServiceError.encodeFailed("Source audio track is disabled or not decodable.")
            }
            let pcmSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
            ]
            let trackOutput = AVAssetReaderTrackOutput(track: chosenAudio, outputSettings: pcmSettings)
            trackOutput.alwaysCopiesSampleData = false
            guard reader.canAdd(trackOutput) else { throw ShrinkrollServiceError.encodeFailed("Cannot configure audio reader output.") }
            reader.add(trackOutput); audioOutput = trackOutput
        }

        let writer = try AVAssetWriter(outputURL: config.outputURL, fileType: config.fileType)
        writer.shouldOptimizeForNetworkUse = true
        let sourceLocationISO = await extractISO6709LocationString(from: asset, preloadedItems: sourceMetadata)
        writer.metadata = buildOutputMetadata(
            from: sourceMetadata,
            preserveGPS: config.preserveGPS,
            fileType: config.fileType,
            fallbackLocation: config.fallbackLocation,
            sourceLocationISO6709: sourceLocationISO
        )

        let videoSettings = try buildVideoWriterSettings(config: config)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false; videoInput.transform = config.inspection.transform
        guard writer.canAdd(videoInput) else { throw ShrinkrollServiceError.encodeFailed("Cannot configure video writer input.") }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if expectsAudio {
            let aacSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
                AVEncoderBitRateKey: max(BitrateCalculator.minimumAudioBitrateBps, config.audioBitrateBps)
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            input.expectsMediaDataInRealTime = false
            guard writer.canAdd(input) else { throw ShrinkrollServiceError.encodeFailed("Cannot configure audio writer input.") }
            writer.add(input); audioInput = input
        }

        guard reader.startReading() else { throw ShrinkrollServiceError.encodeFailed(reader.error?.localizedDescription ?? "Failed starting video reader.") }
        guard writer.startWriting() else {
            reader.cancelReading(); throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Failed starting video writer.")
        }
        writer.startSession(atSourceTime: startTime)

        var videoDone = false, audioDone = !expectsAudio, audioSamplesAppended = 0, lastReported = -1.0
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
                    audioSamplesAppended += 1; didWork = true
                } else { aIn.markAsFinished(); audioDone = true; didWork = true }
            }
            if !didWork {
                if reader.status == .failed || reader.status == .cancelled {
                    writer.cancelWriting(); throw ShrinkrollServiceError.encodeFailed(reader.error?.localizedDescription ?? "Video reader stopped unexpectedly.")
                }
                if writer.status == .failed || writer.status == .cancelled {
                    reader.cancelReading(); throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Video writer stopped unexpectedly.")
                }
                do { try await Task.sleep(for: .milliseconds(2)) }
                catch { reader.cancelReading(); writer.cancelWriting(); throw CancellationError() }
            }
        }

        if isCancelled(cancelFlag) { reader.cancelReading(); writer.cancelWriting(); throw CancellationError() }
        guard reader.status == .completed else {
            let reason = reader.error?.localizedDescription ?? "Video reader did not complete cleanly."
            reader.cancelReading(); writer.cancelWriting(); throw ShrinkrollServiceError.encodeFailed(reason)
        }
        if expectsAudio && audioSamplesAppended == 0 {
            writer.cancelWriting(); throw ShrinkrollServiceError.encodeFailed("Source audio track produced zero output samples.")
        }

        await withCheckedContinuation { (finishCont: CheckedContinuation<Void, Never>) in writer.finishWriting { finishCont.resume() } }
        if isCancelled(cancelFlag) { throw CancellationError() }
        guard writer.status == .completed else { throw ShrinkrollServiceError.encodeFailed(writer.error?.localizedDescription ?? "Video writer did not complete.") }
    }

    // MARK: - Settings, Metadata & Color Utilities

    private nonisolated static func buildVideoWriterSettings(config: EncodeConfig) throws -> [String: Any] {
        var compression: [String: Any] = [AVVideoAverageBitRateKey: max(BitrateCalculator.minimumVideoBitrateBps, config.videoBitrateBps)]
        let codecType: AVVideoCodecType
        switch config.codec {
        case .hevc:
            codecType = .hevc
            if config.preserveHDR { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        case .h264:
            codecType = .h264; compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        var settings: [String: Any] = [
            AVVideoCodecKey: codecType, AVVideoWidthKey: config.width, AVVideoHeightKey: config.height,
            AVVideoCompressionPropertiesKey: compression
        ]
        if config.preserveHDR {
            guard let spec = config.inspection.hdrColorSpec else {
                throw ShrinkrollServiceError.encodeFailed("HDR color specification is unknown and cannot be preserved.")
            }
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: spec.primaries, AVVideoTransferFunctionKey: spec.transferFunction,
                AVVideoYCbCrMatrixKey: spec.yCbCrMatrix
            ]
        } else if config.codec == .h264 || config.inspection.isHDR {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }
        return settings
    }

    private nonisolated static func detectHDRColorSpec(from descriptions: [CMFormatDescription]) -> HDRColorSpec? {
        for desc in descriptions {
            guard let ext = CMFormatDescriptionGetExtensions(desc) as? [CFString: Any],
                  let transfer = ext[kCMFormatDescriptionExtension_TransferFunction] as? String else { continue }
            let mappedTransfer: String
            if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
                mappedTransfer = AVVideoTransferFunction_SMPTE_ST_2084_PQ
            } else if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
                mappedTransfer = AVVideoTransferFunction_ITU_R_2100_HLG
            } else { continue }
            let primaries = (ext[kCMFormatDescriptionExtension_ColorPrimaries] as? String) == (kCVImageBufferColorPrimaries_P3_D65 as String)
                ? AVVideoColorPrimaries_P3_D65 : AVVideoColorPrimaries_ITU_R_2020
            let matrix = (ext[kCMFormatDescriptionExtension_YCbCrMatrix] as? String) == (kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String)
                ? AVVideoYCbCrMatrix_ITU_R_709_2 : AVVideoYCbCrMatrix_ITU_R_2020
            return HDRColorSpec(primaries: primaries, transferFunction: mappedTransfer, yCbCrMatrix: matrix)
        }
        return nil
    }

    public nonisolated static func hasDolbyVisionConfigurationBox(in description: CMFormatDescription) -> Bool {
        let subType = CMFormatDescriptionGetMediaSubType(description)
        let dvSubTypes: Set<FourCharCode> = [
            kCMVideoCodecType_DolbyVisionHEVC,
            0x6476_6865, // 'dvhe'
            0x6476_6831, // 'dvh1'
            0x6461_7631, // 'dav1'
        ]
        if dvSubTypes.contains(subType) {
            return true
        }
        guard let ext = CMFormatDescriptionGetExtensions(description) as? [String: Any] else {
            return false
        }
        let dvBoxKeys: Set<String> = ["dvcC", "dvvC", "dvwC"]
        if ext.keys.contains(where: { dvBoxKeys.contains($0) }) {
            return true
        }
        if let atoms = ext[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any],
           atoms.keys.contains(where: { dvBoxKeys.contains($0) })
        {
            return true
        }
        return false
    }

    public nonisolated static func detectHDRTransferLabel(from descriptions: [CMFormatDescription]) -> String? {
        let hasDolbyVision = descriptions.contains(where: hasDolbyVisionConfigurationBox(in:))
        var baseTransfer: String?
        for desc in descriptions {
            guard let ext = CMFormatDescriptionGetExtensions(desc) as? [CFString: Any],
                  let transfer = ext[kCMFormatDescriptionExtension_TransferFunction] as? String else { continue }
            if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
                baseTransfer = "PQ"
                break
            }
            if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
                baseTransfer = "HLG"
                break
            }
        }
        if hasDolbyVision {
            return "DolbyVision+\(baseTransfer ?? "Unknown")"
        }
        return baseTransfer
    }

    public nonisolated static func inspectHDRTransferFunction(url: URL) async -> String? {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks),
              let videoTrack = tracks.first(where: { $0.mediaType == .video }),
              let descs = try? await videoTrack.load(.formatDescriptions) else { return nil }
        return detectHDRTransferLabel(from: descs)
    }

    public nonisolated static func inspectShareCopyTempFile(at url: URL) async -> ShareCopyTempDescriptor {
        let existsLocally = FileManager.default.fileExists(atPath: url.path)
        let outputBytes = fileSizeBytes(at: url)
        guard existsLocally, outputBytes > 0 else {
            return ShareCopyTempDescriptor(
                existsLocally: existsLocally,
                isPlayable: false,
                outputBytes: outputBytes,
                durationSeconds: nil,
                videoTrackCount: 0,
                playableAudioTrackCount: 0,
                hasLocationMetadata: false,
                locationMetadataReadFailed: false
            )
        }
        let locationState = await inspectLocationMetadataState(url: url)
        let asset = AVURLAsset(url: url)
        guard let (isPlayable, duration, tracks) = try? await asset.load(.isPlayable, .duration, .tracks) else {
            return ShareCopyTempDescriptor(
                existsLocally: true,
                isPlayable: false,
                outputBytes: outputBytes,
                durationSeconds: nil,
                videoTrackCount: 0,
                playableAudioTrackCount: 0,
                hasLocationMetadata: locationState.hasLocation,
                locationMetadataReadFailed: locationState.readFailed
            )
        }
        let rawDuration = CMTimeGetSeconds(duration)
        let validDuration = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : nil
        var videoCount = 0
        var playableAudioCount = 0
        for track in tracks {
            if track.mediaType == .video {
                let decodable = (try? await track.load(.isDecodable)) ?? true
                if decodable { videoCount += 1 }
            } else if track.mediaType == .audio {
                let playable = (try? await track.load(.isPlayable)) == true
                let durSecs = (try? await track.load(.timeRange)).map { CMTimeGetSeconds($0.duration) } ?? 0
                if playable && durSecs.isFinite && durSecs > 0 {
                    playableAudioCount += 1
                }
            }
        }
        return ShareCopyTempDescriptor(
            existsLocally: true,
            isPlayable: isPlayable && videoCount >= 1,
            outputBytes: outputBytes,
            durationSeconds: validDuration,
            videoTrackCount: videoCount,
            playableAudioTrackCount: playableAudioCount,
            hasLocationMetadata: locationState.hasLocation,
            locationMetadataReadFailed: locationState.readFailed
        )
    }

    private nonisolated static func inspectLocationMetadataState(url: URL) async -> (hasLocation: Bool, readFailed: Bool) {
        do {
            let hasLocation = try await hasLocationMetadata(url: url)
            return (hasLocation: hasLocation, readFailed: false)
        } catch {
            return (hasLocation: false, readFailed: true)
        }
    }

    public nonisolated static func verifyShareCopyTempFile(
        at url: URL,
        assetID: String,
        sourceDurationSeconds: TimeInterval,
        sourceVideoTrackCount: Int = 1,
        sourceAudioTrackCount: Int,
        sourceHasLocation: Bool,
        targetCapBytes: Int64,
        includeLocation: Bool,
        trimRange: TrimRange? = nil
    ) async -> ShareCopyVerificationOutcome {
        let descriptor = await inspectShareCopyTempFile(at: url)
        return PostSaveVerifier.verifyShareCopy(
            assetID: assetID,
            sourceDurationSeconds: sourceDurationSeconds,
            sourceVideoTrackCount: sourceVideoTrackCount,
            sourceAudioTrackCount: sourceAudioTrackCount,
            sourceHasLocation: sourceHasLocation,
            temp: descriptor,
            targetCapBytes: targetCapBytes,
            includeLocation: includeLocation,
            trimRange: trimRange
        )
    }

    private nonisolated static func extractISO6709LocationString(
        from asset: AVURLAsset,
        preloadedItems: [AVMetadataItem]
    ) async -> String? {
        for item in preloadedItems where isLocationMetadataItem(item) {
            if let str = try? await item.load(.stringValue), !str.isEmpty {
                return str
            }
        }
        if let commonItems = try? await asset.load(.commonMetadata) {
            for item in commonItems where isLocationMetadataItem(item) {
                if let str = try? await item.load(.stringValue), !str.isEmpty {
                    return str
                }
            }
        }
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats {
                if let items = try? await asset.loadMetadata(for: format) {
                    for item in items where isLocationMetadataItem(item) {
                        if let str = try? await item.load(.stringValue), !str.isEmpty {
                            return str
                        }
                    }
                }
            }
        }
        return nil
    }

    private nonisolated static func formatISO6709(_ coordinate: Coordinate2D) -> String? {
        guard coordinate.isValid else { return nil }
        return String(
            format: "%+08.4f%+09.4f/",
            locale: Locale(identifier: "en_US_POSIX"),
            coordinate.latitude,
            coordinate.longitude
        )
    }

    private nonisolated static func buildOutputMetadata(
        from items: [AVMetadataItem],
        preserveGPS: Bool,
        fileType: AVFileType,
        fallbackLocation: Coordinate2D?,
        sourceLocationISO6709: String?
    ) -> [AVMetadataItem] {
        guard preserveGPS else {
            return items.filter { $0.commonKey == .commonKeyCreationDate }
        }
        var output = items
        let isoString = sourceLocationISO6709 ?? fallbackLocation.flatMap(formatISO6709)
        if let isoString, !isoString.isEmpty {
            if fileType == .mp4 {
                let udtaLoc = AVMutableMetadataItem()
                udtaLoc.identifier = .quickTimeUserDataLocationISO6709
                udtaLoc.value = isoString as NSString
                output.append(udtaLoc)
            } else if !output.contains(where: isLocationMetadataItem) {
                let qtLoc = AVMutableMetadataItem()
                qtLoc.identifier = .quickTimeMetadataLocationISO6709
                qtLoc.value = isoString as NSString
                qtLoc.dataType = kCMMetadataBaseDataType_UTF8 as String
                output.append(qtLoc)
            }
        }
        return output
    }

    private nonisolated static func hasLocationMetadata(url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        let (allItems, commonItems, formats, tracks) = try await asset.load(.metadata, .commonMetadata, .availableMetadataFormats, .tracks)
        if allItems.contains(where: isLocationMetadataItem) || commonItems.contains(where: isLocationMetadataItem) { return true }
        for format in formats {
            if try await asset.loadMetadata(for: format).contains(where: isLocationMetadataItem) { return true }
        }
        for track in tracks {
            let (trackItems, trackCommon) = try await track.load(.metadata, .commonMetadata)
            if trackItems.contains(where: isLocationMetadataItem) || trackCommon.contains(where: isLocationMetadataItem) { return true }
        }
        return false
    }

    private nonisolated static func isLocationMetadataItem(_ item: AVMetadataItem) -> Bool {
        if item.commonKey == .commonKeyLocation { return true }
        if let id = item.identifier {
            if id == .commonIdentifierLocation || id == .quickTimeMetadataLocationISO6709 || id == .quickTimeUserDataLocationISO6709 { return true }
            let raw = id.rawValue.lowercased()
            if raw.contains("location") || raw.contains("gps") || raw.contains("xyz") { return true }
        }
        if let keyStr = item.key as? String {
            let low = keyStr.lowercased()
            if low.contains("location") || low.contains("gps") || low.contains("xyz") { return true }
        }
        return false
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
