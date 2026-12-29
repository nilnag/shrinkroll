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

final class ImageIntegrityAndBoundaryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-boundary-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - R2-1: ImageIntegrityVerifier Across Formats & Sizes (256px, 1200x900, 12MP)

    func testImageIntegrityVerifierIntactAndTruncatedAcrossFormatsAndSizes() throws {
        let supportedTypes = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        var formats: [(name: String, uti: String, quality: Double?)] = [
            ("JPEG", UTType.jpeg.identifier, 0.85),
            ("PNG", UTType.png.identifier, nil),
        ]
        if supportedTypes.contains(UTType.heic.identifier) {
            formats.append(("HEIC", UTType.heic.identifier, 0.80))
        }

        let sizes: [(w: Int, h: Int)] = [
            (256, 256),
            (1200, 900),
            (4032, 3024),
        ]

        for size in sizes {
            let image = try Self.makeSyntheticCGImage(width: size.w, height: size.h)

            for fmt in formats {
                for orientation in [1, 6] {
                    // Only run orientation 6 at 256x256 and 1200x900 + orientation 1 at all 3 sizes to keep runtime crisp,
                    // or run both at 256 & 1200 and orientation 1 at 12MP (still fast).
                    if size.w == 4032 && orientation == 6 { continue }

                    let intact = try Self.encodeImage(
                        image,
                        uti: fmt.uti,
                        quality: fmt.quality,
                        orientation: orientation
                    )

                    XCTAssertTrue(
                        ImageIntegrityVerifier.verifySingleFrameComplete(data: intact),
                        "Expected intact \(fmt.name) \(size.w)x\(size.h) orient=\(orientation) to PASS"
                    )

                    // JPEG must allow harmless trailing bytes after EOI (FF D9).
                    if fmt.name == "JPEG" {
                        var withTrailing = intact
                        withTrailing.append(contentsOf: [0x00, 0x01, 0x02, 0x45, 0x4E, 0x44])
                        XCTAssertTrue(
                            ImageIntegrityVerifier.verifySingleFrameComplete(data: withTrailing),
                            "Expected JPEG \(size.w)x\(size.h) with harmless trailing bytes after EOI to PASS"
                        )
                    }

                    // Truncated variants: drop 10 bytes, drop 50 bytes, and half-missing MUST ALL FAIL.
                    let drop10 = Data(intact.prefix(max(1, intact.count - 10)))
                    let drop50 = Data(intact.prefix(max(1, intact.count - 50)))
                    let half = Data(intact.prefix(max(1, intact.count / 2)))

                    for (variant, truncated) in [("drop10", drop10), ("drop50", drop50), ("half", half)] {
                        XCTAssertFalse(
                            ImageIntegrityVerifier.verifySingleFrameComplete(data: truncated),
                            "Expected truncated \(fmt.name) \(size.w)x\(size.h) orient=\(orientation) (\(variant)) to FAIL"
                        )
                    }
                }
            }
        }

        // Intact TIFF fallback must also PASS.
        let smallImage = try Self.makeSyntheticCGImage(width: 256, height: 256)
        let intactTIFF = try Self.encodeImage(smallImage, uti: UTType.tiff.identifier, quality: nil, orientation: 6)
        XCTAssertTrue(ImageIntegrityVerifier.verifySingleFrameComplete(data: intactTIFF))
    }

    // MARK: - C07 + P3-2: Corrupt PlaceholderJournalStore Backup & Recovery

    func testCorruptPlaceholderJournalBacksUpAndAllowsSubsequentRecord() throws {
        let journalURL = tempDir.appendingPathComponent("shrinkroll-placeholders.json")
        let backupURL = tempDir.appendingPathComponent("shrinkroll-placeholders.corrupt.json")
        let store = PlaceholderJournalStore(fileURL: journalURL)

        let garbage = Data("{not valid json!!!".utf8)
        try garbage.write(to: journalURL, options: .atomic)

        // First read throws AND backs up corrupt file atomically.
        XCTAssertThrowsError(try store.loadAll())
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertEqual(try Data(contentsOf: backupURL), garbage)

        // Subsequent record succeeds cleanly without permanent breakage.
        let attempt = UUID()
        let entry = PendingSaveJournalEntry(attemptID: attempt, originalAssetID: "orig-1", placeholderAssetID: "ph-1")
        try store.record(entry)
        XCTAssertEqual(try store.loadAll(), [entry])

        // Removing by attemptID removes only that attempt.
        let attempt2 = UUID()
        let entry2 = PendingSaveJournalEntry(attemptID: attempt2, originalAssetID: "orig-2", placeholderAssetID: "ph-2")
        try store.record(entry2)
        try store.remove(attemptID: attempt)
        XCTAssertEqual(try store.loadAll(), [entry2])
    }

    // MARK: - C10: VideoCompressionEngine Consumer-Terminated Stream Cleanup

    func testVideoCompressionEngineTerminatedConsumerLeavesNoTempFiles() async throws {
        let sourceURL = tempDir.appendingPathComponent("terminated-consumer.mov")
        try await Self.writeSyntheticVideo(to: sourceURL, width: 640, height: 360, durationSeconds: 2.0, fps: 15, videoBitrateBps: 8_000_000)

        let before = Self.listTempFiles(prefix: "shrinkroll-video-")
        let engine = VideoCompressionEngine()
        let sourceBytes = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)

        // Drop the consumer stream early without consuming `.finished`.
        do {
            let stream = await engine.compressVideo(
                sourceURL: sourceURL,
                preset: .maxSave720p,
                codec: .h264,
                sourceBytes: sourceBytes,
                trimRange: nil,
                preserveGPS: true
            )
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
            // Scope exits here, terminating the AsyncStream while producer is active or finishing.
        }

        await engine.cancelCurrentAndWait()
        let after = Self.listTempFiles(prefix: "shrinkroll-video-")
        XCTAssertEqual(after.subtracting(before), [], "Terminated video stream leaked temporary file(s)")
    }

    // MARK: - C01: Revision Fingerprint Catches Same-Date Crop/Edit

    func testRevisionFingerprintDetectsSameDateCropAndResourceAdjustment() {
        let creation = Date(timeIntervalSince1970: 1_767_000_000)
        let mod = Date(timeIntervalSince1970: 1_767_000_500.125)
        let baseResources = [
            AssetResourceSummary(typeRawValue: 1, uniformTypeIdentifier: "public.heic", dataSize: 4_500_000)
        ]
        let originalFP = SafetyGuards.makeRevisionFingerprint(
            modificationDate: mod,
            pixelWidth: 4032,
            pixelHeight: 3024,
            durationSeconds: nil,
            resources: baseResources
        )
        let source = SourceMediaDescriptor(
            assetID: "photo-1",
            kind: .photo,
            originalBytes: 4_500_000,
            durationSeconds: nil,
            videoTrackCount: 0,
            audioTrackCount: 0,
            creationDate: creation,
            location: nil,
            caption: nil,
            modificationDate: mod,
            pixelWidth: 4032,
            pixelHeight: 3024,
            sourceRevisionFingerprint: originalFP
        )

        // Exact match passes.
        XCTAssertTrue(
            SafetyGuards.revisionMatches(
                expected: source,
                currentFingerprint: originalFP,
                currentCreationDate: creation,
                currentModificationDate: mod,
                currentPixelWidth: 4032,
                currentPixelHeight: 3024,
                currentDurationSeconds: nil
            )
        )

        // Same creationDate AND same modificationDate, but cropped width -> MUST FAIL!
        let croppedFP = SafetyGuards.makeRevisionFingerprint(
            modificationDate: mod,
            pixelWidth: 3000,
            pixelHeight: 3024,
            durationSeconds: nil,
            resources: baseResources
        )
        XCTAssertFalse(
            SafetyGuards.revisionMatches(
                expected: source,
                currentFingerprint: croppedFP,
                currentCreationDate: creation,
                currentModificationDate: mod,
                currentPixelWidth: 3000,
                currentPixelHeight: 3024,
                currentDurationSeconds: nil
            )
        )

        // Same dates and dimensions, but adjustmentData resource added -> MUST FAIL!
        let editedResources = baseResources + [
            AssetResourceSummary(typeRawValue: 7, uniformTypeIdentifier: "com.apple.property-list", dataSize: 2048)
        ]
        let editedFP = SafetyGuards.makeRevisionFingerprint(
            modificationDate: mod,
            pixelWidth: 4032,
            pixelHeight: 3024,
            durationSeconds: nil,
            resources: editedResources
        )
        XCTAssertFalse(
            SafetyGuards.revisionMatches(
                expected: source,
                currentFingerprint: editedFP,
                currentCreationDate: creation,
                currentModificationDate: mod,
                currentPixelWidth: 4032,
                currentPixelHeight: 3024,
                currentDurationSeconds: nil
            )
        )
    }

    // MARK: - C02: Keeper Dependency Retention & Invalidation Independent of Similar Groups

    func testKeeperDependencyEnforcedWithoutSimilarGroupsAndInvalidatedOnKeeperLoss() {
        // Record D as a bulk duplicate of keeper K.
        let deps = SafetyGuards.recordDuplicateDependencies(
            duplicateIDs: ["D"],
            keeperID: "K",
            existing: [:]
        )
        XCTAssertEqual(deps, ["D": "K"])

        // Even when similarGroups is empty (e.g. after refresh), committing D while K exists requires K to survive.
        let withKeeper = SafetyGuards.requiredSurvivingIDsForTriageCommit(
            exactIDs: ["D"],
            similarGroups: [],
            bulkDuplicateKeeperByID: deps,
            validPhotoIDs: ["K", "D", "M"]
        )
        XCTAssertEqual(withKeeper, .success(["K"]))

        // If K disappears from Photos before commit, committing D MUST be rejected!
        let missingKeeper = SafetyGuards.requiredSurvivingIDsForTriageCommit(
            exactIDs: ["D"],
            similarGroups: [],
            bulkDuplicateKeeperByID: deps,
            validPhotoIDs: ["D", "M"]
        )
        XCTAssertEqual(missingKeeper, .failure(.missingOrQueuedKeeper(duplicateID: "D", keeperID: "K")))

        // Reconciling after K disappears invalidates D while retaining manual triage decision M.
        let decisions: [String: TriageDecision] = [
            "D": .queueForRecentlyDeleted,
            "M": .queueForRecentlyDeleted,
        ]
        let reconciled = SafetyGuards.reconcileKeeperDependencies(
            bulkDuplicateKeeperByID: deps,
            validPhotoIDs: ["D", "M"],
            triageDecisions: decisions
        )
        XCTAssertEqual(reconciled.invalidatedDuplicateIDs, ["D"])
        XCTAssertTrue(reconciled.updatedMap.isEmpty)
        // Manual triage item M was not in bulkDuplicateKeeperByID and is NOT invalidated.
        XCTAssertFalse(reconciled.invalidatedDuplicateIDs.contains("M"))
    }

    // MARK: - C05: Confirmation-ID Guard

    func testConfirmationIDGuardBlocksCancelDismissalAndReplacement() {
        let idA = UUID()
        let idB = UUID()

        XCTAssertTrue(
            SafetyGuards.canProceedWithConfirmation(
                confirmationID: idA,
                activeConfirmationID: idA,
                activeSheetConfirmationID: idA,
                isTaskCancelled: false
            )
        )
        XCTAssertFalse(
            SafetyGuards.canProceedWithConfirmation(
                confirmationID: idA,
                activeConfirmationID: idA,
                activeSheetConfirmationID: idA,
                isTaskCancelled: true
            )
        )
        // Dismissed sheet
        XCTAssertFalse(
            SafetyGuards.canProceedWithConfirmation(
                confirmationID: idA,
                activeConfirmationID: nil,
                activeSheetConfirmationID: nil,
                isTaskCancelled: false
            )
        )
        // Replaced sheet
        XCTAssertFalse(
            SafetyGuards.canProceedWithConfirmation(
                confirmationID: idA,
                activeConfirmationID: idB,
                activeSheetConfirmationID: idB,
                isTaskCancelled: false
            )
        )
    }

    // MARK: - C07 + R2-5: Attempt-Matched Journal Merge Rejects Stale/Orphan Entries

    func testAttemptMatchedJournalMergeRejectsStaleAndOrphanEntries() throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        var queue = BatchQueueStateMachine()

        func makeJob(id: String) -> CompressionJobSpec {
            CompressionJobSpec(
                preset: .balanced1080p,
                codec: .hevc,
                source: SourceMediaDescriptor(
                    assetID: id, kind: .photo, originalBytes: 5_000_000,
                    durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                    creationDate: now, location: nil, caption: nil
                ),
                expectation: EncodeExpectation()
            )
        }

        let liveAttempt = UUID()
        let staleAttempt = UUID()

        queue.enqueue(job: makeJob(id: "live-1"), now: now)
        try queue.transition("live-1", to: .encoding(progress: 1.0), now: now)
        try queue.setActiveAttemptID(liveAttempt, for: "live-1", now: now)
        try queue.transition("live-1", to: .savingToPhotos(placeholderAssetID: nil), now: now)

        queue.enqueue(job: makeJob(id: "failed-1"), now: now)
        try queue.markSaveFailed(for: "failed-1", reason: "rejected", now: now)

        let entries = [
            PendingSaveJournalEntry(attemptID: liveAttempt, originalAssetID: "live-1", placeholderAssetID: "ph-live"),
            PendingSaveJournalEntry(attemptID: staleAttempt, originalAssetID: "live-1", placeholderAssetID: "ph-stale"),
            PendingSaveJournalEntry(attemptID: UUID(), originalAssetID: "failed-1", placeholderAssetID: "ph-failed"),
            PendingSaveJournalEntry(attemptID: UUID(), originalAssetID: "ghost-1", placeholderAssetID: "ph-ghost"),
        ]

        let merged = SafetyGuards.mergeJournalIntoQueue(queue: &queue, entries: entries, now: now)
        XCTAssertTrue(merged.mutated)
        XCTAssertEqual(merged.matchedPlaceholders, ["live-1": "ph-live"])
        XCTAssertEqual(queue.items["live-1"]?.state, .savingToPhotos(placeholderAssetID: "ph-live"))
        XCTAssertEqual(Set(merged.orphanOriginalIDs), Set(["live-1", "failed-1", "ghost-1"]))
    }

    // MARK: - C09: Defective Copy Cleanup Guard

    func testDefectiveCopyCleanupGuardRejectsMissingOriginalAndNonFailedState() throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        var queue = BatchQueueStateMachine()
        let job = CompressionJobSpec(
            preset: .balanced1080p,
            codec: .hevc,
            source: SourceMediaDescriptor(
                assetID: "orig-1", kind: .photo, originalBytes: 5_000_000,
                durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                creationDate: now, location: nil, caption: nil
            ),
            expectation: EncodeExpectation()
        )
        queue.enqueue(job: job, now: now)
        try queue.transition("orig-1", to: .encoding(progress: 1.0), now: now)
        try queue.transition("orig-1", to: .savingToPhotos(placeholderAssetID: "saved-bad"), now: now)
        try queue.transition("orig-1", to: .verifyingSavedAsset(savedAssetID: "saved-bad"), now: now)
        _ = try queue.verifyAndAdvance(for: "orig-1", saved: nil, now: now)

        let failedRecord = try XCTUnwrap(queue.items["orig-1"])

        // Both present & exact failed pair -> allowed.
        XCTAssertEqual(
            SafetyGuards.canDeleteDefectiveCopy(
                record: failedRecord,
                savedID: "saved-bad",
                originalID: "orig-1",
                originalExistsInLibrary: true,
                savedExistsInLibrary: true
            ),
            .allowed
        )

        // Original deleted outside app -> MUST refuse deletion!
        XCTAssertEqual(
            SafetyGuards.canDeleteDefectiveCopy(
                record: failedRecord,
                savedID: "saved-bad",
                originalID: "orig-1",
                originalExistsInLibrary: false,
                savedExistsInLibrary: true
            ),
            .originalMissing
        )

        // Mismatched savedID -> rejected.
        XCTAssertEqual(
            SafetyGuards.canDeleteDefectiveCopy(
                record: failedRecord,
                savedID: "other-saved",
                originalID: "orig-1",
                originalExistsInLibrary: true,
                savedExistsInLibrary: true
            ),
            .notVerificationFailed
        )

        // Already resolved record -> rejected.
        try queue.resolveDefectiveCopy(for: "orig-1", requeue: false, now: now)
        XCTAssertEqual(
            SafetyGuards.canDeleteDefectiveCopy(
                record: queue.items["orig-1"],
                savedID: "saved-bad",
                originalID: "orig-1",
                originalExistsInLibrary: true,
                savedExistsInLibrary: true
            ),
            .notVerificationFailed
        )
    }

    // MARK: - Helpers

    private static func listTempFiles(prefix: String) -> Set<String> {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []
        return Set(entries.filter { $0.hasPrefix(prefix) })
    }

    private static func makeSyntheticCGImage(width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let row = y * width * 4
            let gy = UInt8((y &* 251) & 0xFF)
            for x in 0..<width {
                let p = row + x * 4
                let gx = UInt8((x &* 197) & 0xFF)
                bytes[p] = gx ^ gy
                bytes[p + 1] = gx &+ gy
                bytes[p + 2] = UInt8(((x &* 31) ^ (y &* 17)) & 0xFF)
                bytes[p + 3] = 255
            }
        }
        guard let image = bytes.withUnsafeMutableBytes({ raw -> CGImage? in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            return ctx.makeImage()
        }) else {
            throw NSError(domain: "ImageIntegrityAndBoundaryTests", code: 1)
        }
        return image
    }

    private static func encodeImage(
        _ image: CGImage,
        uti: String,
        quality: Double?,
        orientation: Int
    ) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, uti as CFString, 1, nil) else {
            throw NSError(domain: "ImageIntegrityAndBoundaryTests", code: 2)
        }
        var props: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if let quality {
            props[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "ImageIntegrityAndBoundaryTests", code: 3)
        }
        return out as Data
    }

    private static func writeSyntheticVideo(
        to url: URL, width: Int, height: Int, durationSeconds: Double, fps: Int, videoBitrateBps: Int
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: videoBitrateBps],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(videoInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = max(1, Int((durationSeconds * Double(fps)).rounded()))
        var frame = 0
        while frame < totalFrames {
            if videoInput.isReadyForMoreMediaData {
                var pb: CVPixelBuffer?
                CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, nil, &pb)
                if let pb {
                    CVPixelBufferLockBaseAddress(pb, [])
                    if let base = CVPixelBufferGetBaseAddress(pb) {
                        let bpr = CVPixelBufferGetBytesPerRow(pb)
                        memset(base, Int32((frame * 37) & 0xFF), bpr * height)
                    }
                    CVPixelBufferUnlockBaseAddress(pb, [])
                    adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
                }
                frame += 1
            } else {
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        videoInput.markAsFinished()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        guard writer.status == .completed else {
            throw writer.error ?? NSError(domain: "ImageIntegrityAndBoundaryTests", code: 4)
        }
    }
}
