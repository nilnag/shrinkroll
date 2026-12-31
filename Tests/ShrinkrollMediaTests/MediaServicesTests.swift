import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ShrinkrollCore
import ShrinkrollMediaServices
import UniformTypeIdentifiers
import XCTest

final class MediaServicesTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-media-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - PlaceholderJournalStore

    func testPlaceholderJournalStoreLifecycleAndCorruptJSON() throws {
        let journalURL = tempDir.appendingPathComponent("nested/journal.json")
        let store = PlaceholderJournalStore(fileURL: journalURL)
        let firstAttempt = UUID()
        let secondAttempt = UUID()
        let thirdAttempt = UUID()

        let entriesBefore = try store.loadAll()
        XCTAssertTrue(entriesBefore.isEmpty)

        try store.record(PendingSaveJournalEntry(attemptID: firstAttempt, originalAssetID: "orig-1", placeholderAssetID: "ph-1"))
        try store.record(PendingSaveJournalEntry(attemptID: secondAttempt, originalAssetID: "orig-2", placeholderAssetID: "ph-2"))
        var loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 2)

        // Distinct attemptID for same originalAssetID MUST preserve both entries (never overwrite by originalAssetID)
        try store.record(PendingSaveJournalEntry(attemptID: thirdAttempt, originalAssetID: "orig-1", placeholderAssetID: "ph-1-new"))
        loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(loaded.first(where: { $0.attemptID == firstAttempt })?.placeholderAssetID, "ph-1")
        XCTAssertEqual(loaded.first(where: { $0.attemptID == thirdAttempt })?.placeholderAssetID, "ph-1-new")

        // Overwrite by attemptID
        try store.record(PendingSaveJournalEntry(attemptID: secondAttempt, originalAssetID: "orig-3", placeholderAssetID: "ph-3"))
        loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 3)
        XCTAssertNil(loaded.first(where: { $0.originalAssetID == "orig-2" }))
        XCTAssertEqual(loaded.first(where: { $0.attemptID == secondAttempt })?.placeholderAssetID, "ph-3")

        try store.remove(attemptID: firstAttempt)
        try store.remove(attemptID: thirdAttempt)
        loaded = try store.loadAll()
        XCTAssertEqual(loaded.map(\.originalAssetID), ["orig-3"])

        try Data("not-json".utf8).write(to: journalURL, options: .atomic)
        XCTAssertThrowsError(try store.loadAll())
    }

    // MARK: - PhotoCompressionEngine

    func testPhotoCompressionEngineRejectsAnimatedGif() async throws {
        let gifData = try Self.makeAnimatedGIF(frameCount: 2, width: 64, height: 64)
        let engine = PhotoCompressionEngine()
        do {
            let result = try await engine.compressPhoto(imageData: gifData, targetMaxLongEdge: 2560, quality: 0.78, preserveGPS: true)
            try? FileManager.default.removeItem(at: result.fileURL)
            XCTFail("Expected animated GIF to be rejected.")
        } catch let error as ShrinkrollServiceError {
            if case .invalidMedia = error {
                // Expected
            } else {
                XCTFail("Expected invalidMedia, got \(error)")
            }
        }
    }

    func testPhotoCompressionEngineRejectsTruncatedJPEG() async throws {
        let fullJPEG = try Self.makeNoisyImageData(width: 256, height: 256, uti: UTType.jpeg.identifier, quality: 0.9, metadata: [:])
        let truncatedVariants = [
            ("drop50", Data(fullJPEG.prefix(max(64, fullJPEG.count - 50)))),
            ("half", Data(fullJPEG.prefix(max(64, fullJPEG.count / 2))))
        ]
        let engine = PhotoCompressionEngine()
        for (label, truncated) in truncatedVariants {
            for maxEdge in [2560, 128] {
                do {
                    let result = try await engine.compressPhoto(imageData: truncated, targetMaxLongEdge: maxEdge, quality: 0.78, preserveGPS: true)
                    try? FileManager.default.removeItem(at: result.fileURL)
                    XCTFail("Expected truncated JPEG (\(label), maxEdge=\(maxEdge)) to be rejected.")
                } catch let error as ShrinkrollServiceError {
                    if case .invalidMedia = error {
                        // Expected
                    } else {
                        XCTFail("Expected invalidMedia for (\(label), maxEdge=\(maxEdge)), got \(error)")
                    }
                }
            }
        }
    }

    func testPhotoCompressionEngineStripsAndPreservesLocationMetadata() async throws {
        let metadata: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.7749,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.4194,
                kCGImagePropertyGPSLongitudeRef: "W"
            ],
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCity: "San Francisco",
                kCGImagePropertyIPTCSubLocation: "Mission"
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "Near 37.7749,-122.4194",
                kCGImagePropertyExifDateTimeOriginal: "2026:12:20 10:15:30"
            ]
        ]
        // Uncompressed TIFF is much larger than lossy HEIC/JPEG so size shrinks reliably.
        let sourceData = try Self.makeNoisyImageData(width: 800, height: 600, uti: UTType.tiff.identifier, quality: nil, metadata: metadata)
        let engine = PhotoCompressionEngine()

        let stripped = try await engine.compressPhoto(imageData: sourceData, targetMaxLongEdge: 800, quality: 0.72, preserveGPS: false)
        defer { try? FileManager.default.removeItem(at: stripped.fileURL) }
        XCTAssertLessThan(stripped.outputBytes, Int64(sourceData.count))

        let strippedProps = try Self.imageProperties(at: stripped.fileURL)
        XCTAssertNil(strippedProps[kCGImagePropertyGPSDictionary])
        XCTAssertNil(strippedProps[kCGImagePropertyIPTCDictionary])
        let strippedExif = strippedProps[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(strippedExif?[kCGImagePropertyExifUserComment])
        XCTAssertEqual(strippedExif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:12:20 10:15:30")

        let preserved = try await engine.compressPhoto(imageData: sourceData, targetMaxLongEdge: 800, quality: 0.72, preserveGPS: true)
        defer { try? FileManager.default.removeItem(at: preserved.fileURL) }
        let preservedProps = try Self.imageProperties(at: preserved.fileURL)
        XCTAssertNotNil(preservedProps[kCGImagePropertyGPSDictionary])
    }

    func testPhotoCompressionEngineRejectsTinyPNGAndCleansTempFiles() async throws {
        let tinyPNG = try Self.makeSolidPNG(width: 16, height: 16)
        let before = Self.listTempFiles(prefix: "shrinkroll-photo-")
        let engine = PhotoCompressionEngine()
        do {
            let result = try await engine.compressPhoto(imageData: tinyPNG, targetMaxLongEdge: 2560, quality: 0.78, preserveGPS: true)
            try? FileManager.default.removeItem(at: result.fileURL)
            XCTFail("Expected tiny PNG not to shrink and be rejected.")
        } catch let error as ShrinkrollServiceError {
            if case .invalidMedia = error {
                // Expected
            } else {
                XCTFail("Expected invalidMedia, got \(error)")
            }
        }
        let after = Self.listTempFiles(prefix: "shrinkroll-photo-")
        XCTAssertEqual(after.subtracting(before), [])
    }

    func testPhotoCompressionEngineCancellationLeavesNoTempFiles() async throws {
        let sourceData = try Self.makeNoisyImageData(width: 800, height: 600, uti: UTType.tiff.identifier, quality: nil, metadata: [:])
        let before = Self.listTempFiles(prefix: "shrinkroll-photo-")
        let engine = PhotoCompressionEngine()
        let task = Task {
            try await engine.compressPhoto(imageData: sourceData, targetMaxLongEdge: 800, quality: 0.78, preserveGPS: true)
        }
        task.cancel()
        do {
            let result = try await task.value
            try? FileManager.default.removeItem(at: result.fileURL)
            // If encode completed before cooperative check saw cancellation, ensure cleanup ran.
        } catch is CancellationError {
            // Expected
        }
        let after = Self.listTempFiles(prefix: "shrinkroll-photo-")
        XCTAssertEqual(after.subtracting(before), [])
    }

    // MARK: - VideoCompressionEngine

    func testVideoCompressionEngineDualAudioTracksSelectsSingleTrack() async throws {
        let oneTrackURL = tempDir.appendingPathComponent("one-audio.mov")
        let twoTrackURL = tempDir.appendingPathComponent("two-audio.mov")
        try await Self.writeSyntheticVideo(
            to: oneTrackURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 8_000_000, audioTrackCount: 1, transform: .identity,
            includeLocation: false, patterned: true
        )
        try await Self.writeSyntheticVideo(
            to: twoTrackURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 8_000_000, audioTrackCount: 2, transform: .identity,
            includeLocation: false, patterned: true
        )

        let engine = VideoCompressionEngine()
        let controlOut = try await Self.runEncode(engine: engine, sourceURL: oneTrackURL, preset: .maxSave720p, codec: .h264, preserveGPS: true)
        defer { try? FileManager.default.removeItem(at: controlOut) }
        let dualOut = try await Self.runEncode(engine: engine, sourceURL: twoTrackURL, preset: .maxSave720p, codec: .h264, preserveGPS: true)
        defer { try? FileManager.default.removeItem(at: dualOut) }

        let controlPeak = try await Self.maxAudioSamplePeak(at: controlOut)
        let dualPeak = try await Self.maxAudioSamplePeak(at: dualOut)
        XCTAssertGreaterThan(controlPeak, 1_000)
        let ratio = Double(dualPeak) / Double(controlPeak)
        XCTAssertGreaterThan(ratio, 0.80, "Dual-track audio peak unexpectedly attenuated: \(ratio)")
        XCTAssertLessThan(ratio, 1.20, "Dual-track audio tracks were summed instead of selecting one track: \(ratio)")
    }

    func testVideoCompressionEngineRejectsNonSmallerOutputAndCleansTempFiles() async throws {
        let lowURL = tempDir.appendingPathComponent("low-bitrate.mov")
        try await Self.writeSyntheticVideo(
            to: lowURL, width: 640, height: 360, durationSeconds: 2.0, fps: 15,
            videoBitrateBps: 100_000, audioTrackCount: 0, transform: .identity,
            includeLocation: false, patterned: true
        )
        let sourceBytes = Self.fileSize(lowURL)
        let before = Self.listTempFiles(prefix: "shrinkroll-video-")
        let engine = VideoCompressionEngine()
        var sawNotSmaller = false
        var finishedURL: URL?

        for await event in await engine.compressVideo(
            sourceURL: lowURL, preset: .balanced1080p, codec: .h264,
            sourceBytes: sourceBytes, trimRange: nil, preserveGPS: true
        ) {
            switch event {
            case .notSmallerThanOriginal:
                sawNotSmaller = true
            case let .finished(url, _, _):
                finishedURL = url
            default:
                break
            }
        }
        if let finishedURL {
            try? FileManager.default.removeItem(at: finishedURL)
            XCTFail("Expected low-bitrate patterned clip to trigger notSmallerThanOriginal rather than emit a larger file.")
        }
        XCTAssertTrue(sawNotSmaller)
        XCTAssertEqual(Self.listTempFiles(prefix: "shrinkroll-video-").subtracting(before), [])
    }

    func testVideoCompressionEngineStripsLocationMetadata() async throws {
        let locURL = tempDir.appendingPathComponent("with-gps.mov")
        try await Self.writeSyntheticVideo(
            to: locURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 8_000_000, audioTrackCount: 0, transform: .identity,
            includeLocation: true, patterned: true
        )
        let engine = VideoCompressionEngine()
        let outURL = try await Self.runEncode(engine: engine, sourceURL: locURL, preset: .maxSave720p, codec: .h264, preserveGPS: false)
        defer { try? FileManager.default.removeItem(at: outURL) }

        let asset = AVURLAsset(url: outURL)
        let (allItems, commonItems) = try await asset.load(.metadata, .commonMetadata)
        let hasLocation = (allItems + commonItems).contains {
            $0.commonKey == .commonKeyLocation
                || $0.identifier == .commonIdentifierLocation
                || $0.identifier == .quickTimeMetadataLocationISO6709
        }
        XCTAssertFalse(hasLocation)
    }

    func testVideoCompressionEngineSilentVideoSucceeds() async throws {
        let silentURL = tempDir.appendingPathComponent("silent.mov")
        try await Self.writeSyntheticVideo(
            to: silentURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 8_000_000, audioTrackCount: 0, transform: .identity,
            includeLocation: false, patterned: true
        )
        let engine = VideoCompressionEngine()
        let outURL = try await Self.runEncode(engine: engine, sourceURL: silentURL, preset: .maxSave720p, codec: .hevc, preserveGPS: true)
        defer { try? FileManager.default.removeItem(at: outURL) }

        let tracks = try await AVURLAsset(url: outURL).load(.tracks)
        XCTAssertEqual(tracks.filter { $0.mediaType == .video }.count, 1)
        XCTAssertEqual(tracks.filter { $0.mediaType == .audio }.count, 0)
    }

    func testVideoCompressionEnginePreservesPortraitTransform() async throws {
        let portraitURL = tempDir.appendingPathComponent("portrait.mov")
        let expected = CGAffineTransform(rotationAngle: .pi / 2)
        try await Self.writeSyntheticVideo(
            to: portraitURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 8_000_000, audioTrackCount: 0, transform: expected,
            includeLocation: false, patterned: true
        )
        let engine = VideoCompressionEngine()
        let outURL = try await Self.runEncode(engine: engine, sourceURL: portraitURL, preset: .maxSave720p, codec: .h264, preserveGPS: true)
        defer { try? FileManager.default.removeItem(at: outURL) }

        let tracks = try await AVURLAsset(url: outURL).load(.tracks)
        let videoTrack = try XCTUnwrap(tracks.first { $0.mediaType == .video })
        let actual = try await videoTrack.load(.preferredTransform)
        XCTAssertEqual(actual.a, expected.a, accuracy: 0.001)
        XCTAssertEqual(actual.b, expected.b, accuracy: 0.001)
        XCTAssertEqual(actual.c, expected.c, accuracy: 0.001)
        XCTAssertEqual(actual.d, expected.d, accuracy: 0.001)
    }

    func testVideoCompressionEngineCancelCurrentAndWaitLeavesNoTempFiles() async throws {
        let longURL = tempDir.appendingPathComponent("cancel-target.mov")
        try await Self.writeSyntheticVideo(
            to: longURL, width: 1280, height: 720, durationSeconds: 3.0, fps: 15,
            videoBitrateBps: 10_000_000, audioTrackCount: 0, transform: .identity,
            includeLocation: false, patterned: true
        )
        let before = Self.listTempFiles(prefix: "shrinkroll-video-")
        let engine = VideoCompressionEngine()
        let stream = await engine.compressVideo(
            sourceURL: longURL, preset: .maxSave720p, codec: .h264,
            sourceBytes: Self.fileSize(longURL), trimRange: nil, preserveGPS: true
        )
        let cancelTask = Task {
            try? await Task.sleep(for: .milliseconds(30))
            await engine.cancelCurrentAndWait()
        }
        var lastFinished: URL?
        var sawTerminal = false
        for await event in stream {
            switch event {
            case .cancelled:
                sawTerminal = true
            case let .finished(url, _, _):
                await engine.claimFinishedExport(url)
                lastFinished = url
                sawTerminal = true
            case .failed, .notSmallerThanOriginal, .exceededCap, .alreadyWithinCap, .insufficientSpace:
                sawTerminal = true
            case .progress, .retrying:
                break
            }
        }
        await cancelTask.value
        if let lastFinished {
            try? FileManager.default.removeItem(at: lastFinished)
        }
        XCTAssertTrue(sawTerminal)
        XCTAssertEqual(Self.listTempFiles(prefix: "shrinkroll-video-").subtracting(before), [])
    }

    func testShareCopyTempFileGPSVerificationRemovedAndIncludedEndToEnd() async throws {
        let gpsVideoURL = tempDir.appendingPathComponent("share-source-with-gps.mov")
        try await Self.writeSyntheticVideo(
            to: gpsVideoURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 6_000_000, audioTrackCount: 1, transform: .identity,
            includeLocation: true, patterned: true
        )
        let noGpsContainerURL = tempDir.appendingPathComponent("share-source-photo-coord-only.mov")
        try await Self.writeSyntheticVideo(
            to: noGpsContainerURL, width: 640, height: 360, durationSeconds: 1.5, fps: 15,
            videoBitrateBps: 6_000_000, audioTrackCount: 1, transform: .identity,
            includeLocation: false, patterned: true
        )

        let engine = VideoCompressionEngine()
        let fallbackCoord = Coordinate2D(latitude: 37.7749, longitude: -122.4194)

        // 1. Default Share Copy (`includeLocation == false` -> "Location removed") on an already-under-cap clip MUST strip GPS and pass.
        let strippedOutURL = try await Self.runShareCopyEncode(
            engine: engine,
            sourceURL: gpsVideoURL,
            preset: .chat10MB,
            codec: .h264,
            includeLocation: false,
            fallbackLocation: nil
        )
        defer { try? FileManager.default.removeItem(at: strippedOutURL) }

        let strippedVerify = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: strippedOutURL,
            assetID: "vid-1",
            sourceDurationSeconds: 1.5,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            targetCapBytes: 10_000_000,
            includeLocation: false
        )
        guard case let .passed(strippedReceipt) = strippedVerify else {
            return XCTFail("Expected Share Copy GPS-removed temp file to pass verification, got \(strippedVerify)")
        }
        XCTAssertEqual(strippedReceipt.locationStatusLabel, "Location removed")
        XCTAssertGreaterThan(strippedReceipt.outputBytes, 0)
        XCTAssertLessThanOrEqual(strippedReceipt.outputBytes, 10_000_000)

        // Mismatched expectation (`includeLocation: true` on stripped temp file) MUST fail closed with .locationMismatch!
        let mismatchOnStripped = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: strippedOutURL,
            assetID: "vid-1",
            sourceDurationSeconds: 1.5,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            targetCapBytes: 10_000_000,
            includeLocation: true
        )
        XCTAssertEqual(mismatchOnStripped, .failed(reasons: [.locationMismatch]))

        // 2. Explicit Share Copy (`includeLocation == true` -> "Location included") into MP4 preserves GPS from container OR PhotoKit fallback.
        let includedFromContainerURL = try await Self.runShareCopyEncode(
            engine: engine,
            sourceURL: gpsVideoURL,
            preset: .chat10MB,
            codec: .h264,
            includeLocation: true,
            fallbackLocation: fallbackCoord
        )
        defer { try? FileManager.default.removeItem(at: includedFromContainerURL) }

        let includedVerify = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: includedFromContainerURL,
            assetID: "vid-1",
            sourceDurationSeconds: 1.5,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            targetCapBytes: 10_000_000,
            includeLocation: true
        )
        guard case let .passed(includedReceipt) = includedVerify else {
            return XCTFail("Expected Share Copy GPS-included MP4 temp file to pass verification, got \(includedVerify)")
        }
        XCTAssertEqual(includedReceipt.locationStatusLabel, "Location included")

        // Mismatched expectation (`includeLocation: false` on GPS-bearing temp file) MUST fail closed with .unexpectedLocationRetained!
        let mismatchOnIncluded = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: includedFromContainerURL,
            assetID: "vid-1",
            sourceDurationSeconds: 1.5,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            targetCapBytes: 10_000_000,
            includeLocation: false
        )
        XCTAssertEqual(mismatchOnIncluded, .failed(reasons: [.unexpectedLocationRetained]))

        // 3. Also verify PhotoKit coordinate fallback writes GPS when container lacked atoms and `includeLocation == true`.
        let includedFromFallbackURL = try await Self.runShareCopyEncode(
            engine: engine,
            sourceURL: noGpsContainerURL,
            preset: .email25MB,
            codec: .h264,
            includeLocation: true,
            fallbackLocation: fallbackCoord
        )
        defer { try? FileManager.default.removeItem(at: includedFromFallbackURL) }

        let fallbackVerify = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: includedFromFallbackURL,
            assetID: "vid-2",
            sourceDurationSeconds: 1.5,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            targetCapBytes: 25_000_000,
            includeLocation: true
        )
        guard case .passed = fallbackVerify else {
            return XCTFail("Expected Share Copy fallback GPS write to pass verification, got \(fallbackVerify)")
        }
    }

    func testDolbyVisionEnhancementBoxDetectionFlagsDvvCAndDvcC() throws {
        func makeFormatDesc(
            codec: CMVideoCodecType,
            transfer: CFString?,
            atoms: [String: Data]?
        ) throws -> CMFormatDescription {
            var extensions: [CFString: Any] = [:]
            if let transfer {
                extensions[kCMFormatDescriptionExtension_TransferFunction] = transfer
            }
            if let atoms {
                extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] = atoms
            }
            var desc: CMVideoFormatDescription?
            let status = CMVideoFormatDescriptionCreate(
                allocator: kCFAllocatorDefault,
                codecType: codec,
                width: 3840,
                height: 2160,
                extensions: extensions.isEmpty ? nil : (extensions as CFDictionary),
                formatDescriptionOut: &desc
            )
            guard status == noErr, let desc else {
                throw NSError(domain: "MediaServicesTests", code: Int(status))
            }
            return desc
        }

        // 1. iPhone Dolby Vision Profile 8.4: `hvc1` + HLG + `dvvC` enhancement box -> "DolbyVision+HLG".
        let hvc1DvvC = try makeFormatDesc(
            codec: kCMVideoCodecType_HEVC,
            transfer: kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG,
            atoms: ["hvcC": Data([0x01]), "dvvC": Data([0x01, 0x00, 0x10])]
        )
        XCTAssertTrue(VideoCompressionEngine.hasDolbyVisionConfigurationBox(in: hvc1DvvC))
        XCTAssertEqual(VideoCompressionEngine.detectHDRTransferLabel(from: [hvc1DvvC]), "DolbyVision+HLG")

        // When re-encoded output is standard 10-bit HLG (without dvvC), verification flags DolbyVision+HLG -> HLG explicitly.
        let hdrEval = SafetyGuards.evaluateHDRColorPreservation(
            expectedHDR: true,
            expectedHDRTransfer: "DolbyVision+HLG",
            hasReadableColorFormat: true,
            probeIsHDR: true,
            probeHDRTransfer: "HLG"
        )
        XCTAssertEqual(hdrEval.colorPreserved, false)
        XCTAssertEqual(hdrEval.outputIsHDR, true)
        let hdrInfo = SafetyGuards.hdrDisplayInfo(
            colorPreserved: hdrEval.colorPreserved,
            outputIsHDR: hdrEval.outputIsHDR,
            outputHDRTransfer: "HLG",
            sourceHDRTransfer: "DolbyVision+HLG",
            expectedHDR: true
        )
        XCTAssertEqual(hdrInfo?.verificationRow, "HDR Transfer Changed (DolbyVision+HLG → HLG)")
        XCTAssertEqual(hdrInfo?.isPreserved, false)

        // 2. `hvc1` + PQ + `dvcC` box -> "DolbyVision+PQ".
        let hvc1DvcC = try makeFormatDesc(
            codec: kCMVideoCodecType_HEVC,
            transfer: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
            atoms: ["dvcC": Data([0x01, 0x00])]
        )
        XCTAssertTrue(VideoCompressionEngine.hasDolbyVisionConfigurationBox(in: hvc1DvcC))
        XCTAssertEqual(VideoCompressionEngine.detectHDRTransferLabel(from: [hvc1DvcC]), "DolbyVision+PQ")

        // 3. Plain 10-bit HLG `hvc1` without `dvvC`/`dvcC` stays "HLG".
        let plainHLG = try makeFormatDesc(
            codec: kCMVideoCodecType_HEVC,
            transfer: kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG,
            atoms: ["hvcC": Data([0x01])]
        )
        XCTAssertFalse(VideoCompressionEngine.hasDolbyVisionConfigurationBox(in: plainHLG))
        XCTAssertEqual(VideoCompressionEngine.detectHDRTransferLabel(from: [plainHLG]), "HLG")
    }

    // MARK: - Helpers

    private static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private static func listTempFiles(prefix: String) -> Set<String> {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        return Set(entries.filter { $0.hasPrefix(prefix) })
    }

    private static func imageProperties(at url: URL) throws -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            throw NSError(domain: "MediaServicesTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing image properties"])
        }
        return props
    }

    private static func makeSolidPNG(width: Int, height: Int) throws -> Data {
        var bytes = [UInt8](repeating: 120, count: width * height * 4)
        for i in stride(from: 3, to: bytes.count, by: 4) { bytes[i] = 255 }
        return try encodeBitmap(bytes: &bytes, width: width, height: height, uti: UTType.png.identifier, quality: nil, metadata: [:])
    }

    private static func makeNoisyImageData(width: Int, height: Int, uti: String, quality: Double?, metadata: [CFString: Any]) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for idx in stride(from: 0, to: bytes.count, by: 4) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            bytes[idx] = UInt8((state >> 16) & 0xFF)
            bytes[idx + 1] = UInt8((state >> 24) & 0xFF)
            bytes[idx + 2] = UInt8((state >> 32) & 0xFF)
            bytes[idx + 3] = 255
        }
        return try encodeBitmap(bytes: &bytes, width: width, height: height, uti: uti, quality: quality, metadata: metadata)
    }

    private static func makeAnimatedGIF(frameCount: Int, width: Int, height: Int) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, frameCount, nil) else {
            throw NSError(domain: "MediaServicesTests", code: 2)
        }
        let fileProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        let frameProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]]
        for f in 0..<frameCount {
            var bytes = [UInt8](repeating: UInt8(f == 0 ? 40 : 210), count: width * height * 4)
            for i in stride(from: 3, to: bytes.count, by: 4) { bytes[i] = 255 }
            let image = try makeCGImage(bytes: &bytes, width: width, height: height)
            CGImageDestinationAddImage(dest, image, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "MediaServicesTests", code: 3) }
        return out as Data
    }

    private static func encodeBitmap(bytes: inout [UInt8], width: Int, height: Int, uti: String, quality: Double?, metadata: [CFString: Any]) throws -> Data {
        let image = try makeCGImage(bytes: &bytes, width: width, height: height)
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, uti as CFString, 1, nil) else { throw NSError(domain: "MediaServicesTests", code: 4) }
        var props = metadata
        if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw NSError(domain: "MediaServicesTests", code: 5) }
        return out as Data
    }

    private static func makeCGImage(bytes: inout [UInt8], width: Int, height: Int) throws -> CGImage {
        guard let image = bytes.withUnsafeMutableBytes({ raw -> CGImage? in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            return ctx.makeImage()
        }) else { throw NSError(domain: "MediaServicesTests", code: 6) }
        return image
    }

    private static func runEncode(engine: VideoCompressionEngine, sourceURL: URL, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool) async throws -> URL {
        var finishedURL: URL?
        var errorMsg: String?
        for await event in await engine.compressVideo(
            sourceURL: sourceURL, preset: preset, codec: codec,
            sourceBytes: fileSize(sourceURL), trimRange: nil, preserveGPS: preserveGPS
        ) {
            switch event {
            case let .finished(url, _, _):
                await engine.claimFinishedExport(url)
                finishedURL = url
            case let .failed(reason, _): errorMsg = reason
            case let .notSmallerThanOriginal(a, s): errorMsg = "notSmaller(\(a) vs \(s))"
            case let .exceededCap(a, c): errorMsg = "exceededCap(\(a) vs \(c))"
            case .cancelled: errorMsg = "cancelled"
            case .alreadyWithinCap: errorMsg = "alreadyWithinCap"
            case let .insufficientSpace(r, a): errorMsg = "insufficientSpace(\(r) vs \(a))"
            case .progress, .retrying: break
            }
        }
        if let errorMsg { throw NSError(domain: "MediaServicesTests", code: 10, userInfo: [NSLocalizedDescriptionKey: errorMsg]) }
        guard let finishedURL else { throw NSError(domain: "MediaServicesTests", code: 11, userInfo: [NSLocalizedDescriptionKey: "No output URL emitted"]) }
        return finishedURL
    }

    private static func runShareCopyEncode(
        engine: VideoCompressionEngine,
        sourceURL: URL,
        preset: CompressionPreset,
        codec: VideoCodec,
        includeLocation: Bool,
        fallbackLocation: Coordinate2D?
    ) async throws -> URL {
        var finishedURL: URL?
        var errorMsg: String?
        for await event in await engine.compressVideo(
            sourceURL: sourceURL,
            preset: preset,
            codec: codec,
            sourceBytes: fileSize(sourceURL),
            trimRange: nil,
            preserveGPS: includeLocation,
            enforceSmallerThanSource: false,
            fallbackLocation: fallbackLocation,
            tempFilePrefix: "shrinkroll-share-"
        ) {
            switch event {
            case let .finished(url, _, _):
                await engine.claimFinishedExport(url)
                finishedURL = url
            case let .failed(reason, _): errorMsg = reason
            case let .notSmallerThanOriginal(a, s): errorMsg = "notSmaller(\(a) vs \(s))"
            case let .exceededCap(a, c): errorMsg = "exceededCap(\(a) vs \(c))"
            case .cancelled: errorMsg = "cancelled"
            case .alreadyWithinCap: errorMsg = "alreadyWithinCap"
            case let .insufficientSpace(r, a): errorMsg = "insufficientSpace(\(r) vs \(a))"
            case .progress, .retrying: break
            }
        }
        if let errorMsg { throw NSError(domain: "MediaServicesTests", code: 12, userInfo: [NSLocalizedDescriptionKey: errorMsg]) }
        guard let finishedURL else { throw NSError(domain: "MediaServicesTests", code: 13, userInfo: [NSLocalizedDescriptionKey: "No Share Copy URL emitted"]) }
        return finishedURL
    }

    private static func writeSyntheticVideo(
        to url: URL, width: Int, height: Int, durationSeconds: Double, fps: Int,
        videoBitrateBps: Int, audioTrackCount: Int, transform: CGAffineTransform,
        includeLocation: Bool, patterned: Bool
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        if includeLocation {
            let locItem = AVMutableMetadataItem()
            locItem.identifier = .quickTimeMetadataLocationISO6709
            locItem.value = "+37.7749-122.4194/" as NSString
            locItem.dataType = kCMMetadataBaseDataType_UTF8 as String
            writer.metadata = [locItem]
        }

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: videoBitrateBps]
        ])
        videoInput.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(videoInput)

        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2,
            AVSampleRateKey: 48_000, AVEncoderBitRateKey: 128_000
        ]
        var audioInputs: [AVAssetWriterInput] = []
        for _ in 0..<audioTrackCount {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            writer.add(input); audioInputs.append(input)
        }

        writer.startWriting(); writer.startSession(atSourceTime: .zero)
        let totalFrames = max(1, Int((durationSeconds * Double(fps)).rounded()))
        let totalSamples = Int((durationSeconds * 48_000).rounded())
        let chunkFrames = 1024
        var videoFrame = 0
        var videoDone = false
        var audioOffsets = [Int](repeating: 0, count: audioInputs.count)
        var audioDone = [Bool](repeating: false, count: audioInputs.count)
        let deadline = Date().addingTimeInterval(30)

        while !videoDone || audioDone.contains(false) {
            if writer.status == .failed || writer.status == .cancelled {
                throw writer.error ?? NSError(domain: "MediaServicesTests", code: 19, userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter failed"])
            }
            if Date() > deadline {
                writer.cancelWriting()
                throw NSError(domain: "MediaServicesTests", code: 18, userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter timed out"])
            }
            var didWork = false
            if !videoDone && videoInput.isReadyForMoreMediaData {
                if videoFrame < totalFrames {
                    let buf = try makePixelBuffer(width: width, height: height, seed: videoFrame, patterned: patterned)
                    adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(videoFrame), timescale: CMTimeScale(fps)))
                    videoFrame += 1
                    didWork = true
                } else {
                    videoInput.markAsFinished()
                    videoDone = true
                    didWork = true
                }
            }
            for idx in audioInputs.indices where !audioDone[idx] && audioInputs[idx].isReadyForMoreMediaData {
                if audioOffsets[idx] < totalSamples {
                    let count = min(chunkFrames, totalSamples - audioOffsets[idx])
                    let sample = try makeSineAudioSampleBuffer(startFrame: audioOffsets[idx], frameCount: count)
                    audioInputs[idx].append(sample)
                    audioOffsets[idx] += count
                    didWork = true
                } else {
                    audioInputs[idx].markAsFinished()
                    audioDone[idx] = true
                    didWork = true
                }
            }
            if !didWork {
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        guard writer.status == .completed else {
            throw writer.error ?? NSError(domain: "MediaServicesTests", code: 20)
        }
    }

    private static func makePixelBuffer(width: Int, height: Int, seed: Int, patterned: Bool) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, nil, &pixelBuffer)
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { throw NSError(domain: "MediaServicesTests", code: 21) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { throw NSError(domain: "MediaServicesTests", code: 22) }
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        if !patterned {
            memset(ptr, 0, bpr * height)
            return buffer
        }
        var rng = UInt64(seed &+ 1) &* 0x9E37_79B9_7F4A_7C15
        for y in 0..<height {
            let row = ptr + y * bpr
            for x in 0..<width {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                row[x * 4] = 255
                row[x * 4 + 1] = UInt8((rng >> 16) & 0xFF)
                row[x * 4 + 2] = UInt8((rng >> 24) & 0xFF)
                row[x * 4 + 3] = UInt8((rng >> 32) & 0xFF)
            }
        }
        return buffer
    }

    private static func makeSineAudioSampleBuffer(startFrame: Int, frameCount: Int) throws -> CMSampleBuffer {
        let channels = 2, bytesPerFrame = channels * MemoryLayout<Int16>.size, byteCount = frameCount * bytesPerFrame
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: UInt32(bytesPerFrame), mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(bytesPerFrame), mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 16, mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc) == noErr,
              let fmt = formatDesc else { throw NSError(domain: "MediaServicesTests", code: 23) }

        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &blockBuffer) == noErr,
              let block = blockBuffer else { throw NSError(domain: "MediaServicesTests", code: 24) }
        CMBlockBufferAssureBlockMemory(block)

        var samples = [Int16](repeating: 0, count: frameCount * channels)
        for i in 0..<frameCount {
            let phase = (2.0 * Double.pi * 440.0 * Double(startFrame + i)) / 48_000.0
            let val = Int16(sin(phase) * 8_000.0)
            samples[i * 2] = val; samples[i * 2 + 1] = val
        }
        samples.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        }
        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: CMTime(value: CMTimeValue(startFrame), timescale: 48_000), decodeTimeStamp: .invalid)
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt, sampleCount: frameCount, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sampleBuffer) == noErr,
              let out = sampleBuffer else { throw NSError(domain: "MediaServicesTests", code: 25) }
        return out
    }

    private static func maxAudioSamplePeak(at url: URL) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.load(.tracks)
        guard let audioTrack = tracks.first(where: { $0.mediaType == .audio }) else {
            throw NSError(domain: "MediaServicesTests", code: 30)
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48_000,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? NSError(domain: "MediaServicesTests", code: 31) }
        var peak = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
                  let dataPtr = ptr else { continue }
            let count = length / MemoryLayout<Int16>.size
            dataPtr.withMemoryRebound(to: Int16.self, capacity: count) { shorts in
                for idx in 0..<count {
                    let absVal = abs(Int(shorts[idx]))
                    if absVal > peak { peak = absVal }
                }
            }
        }
        return peak
    }
}
