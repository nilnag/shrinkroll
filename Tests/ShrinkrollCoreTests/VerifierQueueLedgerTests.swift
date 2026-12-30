import XCTest
@testable import ShrinkrollCore

final class VerifierQueueLedgerTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_767_000_000.75)

    private func sampleSource(
        assetID: String = "orig-1",
        kind: MediaKind = .video,
        originalBytes: Int64 = 100_000_000,
        durationSeconds: TimeInterval? = 60.0,
        videoTrackCount: Int = 1,
        audioTrackCount: Int = 1,
        creationDate: Date? = Date(timeIntervalSince1970: 1_767_000_000),
        location: Coordinate2D? = Coordinate2D(latitude: 33.7490, longitude: -84.3880),
        caption: String? = "Family picnic"
    ) -> SourceMediaDescriptor {
        SourceMediaDescriptor(
            assetID: assetID,
            kind: kind,
            originalBytes: originalBytes,
            durationSeconds: durationSeconds,
            videoTrackCount: videoTrackCount,
            audioTrackCount: audioTrackCount,
            creationDate: creationDate,
            location: location,
            caption: caption
        )
    }

    private func sampleSaved(
        assetID: String = "saved-1",
        existsLocally: Bool = true,
        isPlayableOrDecodable: Bool = true,
        outputBytes: Int64 = 20_000_000,
        durationSeconds: TimeInterval? = 60.0,
        videoTrackCount: Int = 1,
        playableAudioTrackCount: Int = 1,
        creationDate: Date? = Date(timeIntervalSince1970: 1_767_000_000),
        location: Coordinate2D? = Coordinate2D(latitude: 33.7490, longitude: -84.3880),
        caption: String? = "Family picnic"
    ) -> SavedAssetDescriptor {
        SavedAssetDescriptor(
            assetID: assetID,
            existsLocally: existsLocally,
            isPlayableOrDecodable: isPlayableOrDecodable,
            outputBytes: outputBytes,
            durationSeconds: durationSeconds,
            videoTrackCount: videoTrackCount,
            playableAudioTrackCount: playableAudioTrackCount,
            creationDate: creationDate,
            location: location,
            caption: caption
        )
    }

    private func sampleJob(
        assetID: String = "orig-1",
        durationSeconds: TimeInterval = 60.0,
        trimRange: TrimRange? = nil,
        targetCapBytes: Int64? = 25_000_000,
        preserveGPS: Bool = true,
        verifyCaption: Bool = true
    ) -> CompressionJobSpec {
        CompressionJobSpec(
            preset: .email25MB,
            codec: .hevc,
            source: sampleSource(assetID: assetID, durationSeconds: durationSeconds),
            expectation: EncodeExpectation(
                trimRange: trimRange,
                targetCapBytes: targetCapBytes,
                preserveGPS: preserveGPS,
                verifyCaption: verifyCaption
            )
        )
    }

    func testPostSaveVerifierPassesUntrimmedAndAcceptsMultiTrackDownmixAndAntimeridian() {
        let source = sampleSource(
            audioTrackCount: 2,
            location: Coordinate2D(latitude: 0.0, longitude: 179.9999)
        )
        let saved = sampleSaved(
            playableAudioTrackCount: 1,
            location: Coordinate2D(latitude: 0.0, longitude: -179.9999)
        )

        let outcome = PostSaveVerifier.verify(
            source: source,
            saved: saved,
            expectation: EncodeExpectation(trimRange: nil, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        guard case let .passed(receipt) = outcome else {
            return XCTFail("Expected pass for stereo downmix + antimeridian GPS, got \(outcome)")
        }
        XCTAssertEqual(receipt.originalAssetID, "orig-1")
        XCTAssertEqual(receipt.savedAssetID, "saved-1")
        XCTAssertEqual(receipt.savedBytes, 80_000_000)
        XCTAssertFalse(receipt.wasTrimmed)
        XCTAssertEqual(receipt.defaultAction, .offerMoveToRecentlyDeleted)
        XCTAssertNil(receipt.trimmedFootageWarning)
    }

    func testPostSaveVerifierTrimmedEncodeDefaultsToKeepBothAndRejectsDrift() {
        let source = sampleSource(durationSeconds: 120.0)
        let trim = TrimRange(startSeconds: 0, endSeconds: 45.0, sourceDuration: 120.0)!
        let exp = EncodeExpectation(trimRange: trim, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)

        let outcome = PostSaveVerifier.verify(source: source, saved: sampleSaved(durationSeconds: 45.2), expectation: exp)
        guard case let .passed(receipt) = outcome else {
            return XCTFail("Expected pass for trimmed copy, got \(outcome)")
        }
        XCTAssertTrue(receipt.wasTrimmed)
        XCTAssertEqual(receipt.defaultAction, .keepBoth)
        XCTAssertEqual(receipt.trimmedFootageWarning, PostSaveVerifier.trimmedWarningMessage)

        let drifted = PostSaveVerifier.verify(source: source, saved: sampleSaved(durationSeconds: 45.7), expectation: exp)
        XCTAssertEqual(drifted, .failed(reasons: [.durationDrift(actualSeconds: 45.7, expectedSeconds: 45.0)]))

        // Non-trimmed copy that is 10s instead of 60s MUST fail duration drift (cannot lose footage silently).
        let untrimmedShort = PostSaveVerifier.verify(
            source: source,
            saved: sampleSaved(durationSeconds: 10.0),
            expectation: EncodeExpectation(trimRange: nil, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        XCTAssertEqual(untrimmedShort, .failed(reasons: [.durationDrift(actualSeconds: 10.0, expectedSeconds: 120.0)]))

        // Trim range strictly past source duration fails closed (no 0.5s tolerance on selection bounds).
        let outOfBoundsTrim = TrimRange(startSeconds: 30.1, endSeconds: 30.4, sourceDuration: 40.0)!
        let oobOutcome = PostSaveVerifier.verify(
            source: sampleSource(durationSeconds: 30.0),
            saved: sampleSaved(durationSeconds: 0.3),
            expectation: EncodeExpectation(trimRange: outOfBoundsTrim, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        XCTAssertEqual(oobOutcome, .failed(reasons: [.invalidDuration]))
    }

    func testPostSaveVerifierFailsClosedOnIdentityTracksDurationGPSAndMetadata() {
        let source = sampleSource()
        let exp = EncodeExpectation(trimRange: nil, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)

        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: nil, expectation: exp),
            .failed(reasons: [.missingSavedAsset])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(assetID: "orig-1"), expectation: exp),
            .failed(reasons: [.invalidAssetIdentity])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(assetID: ""), expectation: exp),
            .failed(reasons: [.invalidAssetIdentity])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: sampleSource(videoTrackCount: 0), saved: sampleSaved(videoTrackCount: 0), expectation: exp),
            .failed(reasons: [.missingSourceVideoTrack])
        )
        for badDuration in [TimeInterval.nan, .infinity, -.infinity, 0.0, -0.0] {
            XCTAssertEqual(
                PostSaveVerifier.verify(source: source, saved: sampleSaved(durationSeconds: badDuration), expectation: exp),
                .failed(reasons: [.invalidDuration])
            )
        }
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(existsLocally: false), expectation: exp),
            .failed(reasons: [.notLocal])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(isPlayableOrDecodable: false), expectation: exp),
            .failed(reasons: [.notPlayableOrDecodable])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(outputBytes: 0), expectation: exp),
            .failed(reasons: [.zeroOrNegativeOutput])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(
                source: source,
                saved: sampleSaved(outputBytes: 100_000_000),
                expectation: EncodeExpectation(trimRange: nil, targetCapBytes: nil, preserveGPS: true, verifyCaption: true)
            ),
            .failed(reasons: [.notSmallerThanOriginal(outputBytes: 100_000_000, originalBytes: 100_000_000)])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(outputBytes: 25_000_001), expectation: exp),
            .failed(reasons: [.exceededTargetCap(actualBytes: 25_000_001, targetCapBytes: 25_000_000)])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(videoTrackCount: 0), expectation: exp),
            .failed(reasons: [.videoTrackCountMismatch(actual: 0, expected: 1)])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(playableAudioTrackCount: 0), expectation: exp),
            .failed(reasons: [.audioDropped(sourceAudioTracks: 1)])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(creationDate: Date(timeIntervalSince1970: 1_767_000_005)), expectation: exp),
            .failed(reasons: [.creationDateMismatch])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(location: nil), expectation: exp),
            .failed(reasons: [.locationMismatch])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(caption: "Wrong"), expectation: exp),
            .failed(reasons: [.captionMismatch])
        )

        // When preserveGPS == false, retaining GPS must fail (.unexpectedLocationRetained); stripping both passes.
        let stripExp = EncodeExpectation(trimRange: nil, targetCapBytes: 25_000_000, preserveGPS: false, verifyCaption: false)
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(caption: nil), expectation: stripExp),
            .failed(reasons: [.unexpectedLocationRetained])
        )
        guard case .passed = PostSaveVerifier.verify(source: source, saved: sampleSaved(location: nil, caption: nil), expectation: stripExp) else {
            return XCTFail("Expected pass when GPS and caption are stripped with flags disabled")
        }
    }

    func testQueuePersistsNonFiniteDurationFailureAndSubSecondDates() throws {
        var machine = BatchQueueStateMachine()
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "bad-dur"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "healthy"), now: baseDate), .enqueued)

        try machine.transition("bad-dur", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("bad-dur", to: .savingToPhotos(placeholderAssetID: "sv-bad"), now: baseDate)
        try machine.transition("bad-dur", to: .verifyingSavedAsset(savedAssetID: "sv-bad"), now: baseDate)
        let outcome = try machine.verifyAndAdvance(
            for: "bad-dur",
            saved: sampleSaved(assetID: "sv-bad", durationSeconds: .nan),
            now: baseDate
        )
        XCTAssertEqual(outcome, .failed(reasons: [.invalidDuration]))

        try machine.transition("healthy", to: .encoding(progress: 0.4), now: baseDate)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-queue-nan-\(UUID().uuidString)")
            .appendingPathComponent("queue.json")
        defer { try? FileManager.default.removeItem(at: tmpURL.deletingLastPathComponent()) }

        let store = QueuePersistenceStore(fileURL: tmpURL)
        try store.save(machine)
        let reloaded = try store.load()
        XCTAssertEqual(reloaded, machine)
        XCTAssertEqual(reloaded.items["bad-dur"]?.updatedAt.timeIntervalSince1970 ?? 0, baseDate.timeIntervalSince1970, accuracy: 0.001)
    }

    func testQueueFullRecoveryExitsVerifyAndAdvanceAndEnqueueResults() throws {
        var machine = BatchQueueStateMachine()
        let trim = TrimRange(startSeconds: 0, endSeconds: 20.0, sourceDuration: 120.0)!
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-enc"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-enc"), now: baseDate), .ignoredAlreadyInFlight)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-save"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-ver", durationSeconds: 120.0, trimRange: trim), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-ready"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-def"), now: baseDate), .enqueued)

        // Direct transition to readyForDeletePrompt always blocked.
        let dummyOutcome = PostSaveVerifier.verify(
            source: sampleSource(assetID: "a-ready"),
            saved: sampleSaved(assetID: "s-ready"),
            expectation: EncodeExpectation(trimRange: nil, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        guard case let .passed(readyReceipt) = dummyOutcome else {
            return XCTFail("Expected valid receipt")
        }
        XCTAssertThrowsError(try machine.transition("a-ready", to: .readyForDeletePrompt(receipt: readyReceipt), now: baseDate)) { err in
            XCTAssertEqual(err as? QueueTransitionError, .verificationRequired)
        }

        // Prepare each in-flight state.
        try machine.transition("a-enc", to: .encoding(progress: 0.5), now: baseDate)
        try machine.transition("a-save", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("a-save", to: .savingToPhotos(placeholderAssetID: nil), now: baseDate)
        try machine.transition("a-save", to: .savingToPhotos(placeholderAssetID: "ph-save"), now: baseDate)

        try machine.transition("a-ver", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("a-ver", to: .savingToPhotos(placeholderAssetID: "s-ver"), now: baseDate)
        try machine.transition("a-ver", to: .verifyingSavedAsset(savedAssetID: "s-ver"), now: baseDate)

        try machine.transition("a-ready", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("a-ready", to: .savingToPhotos(placeholderAssetID: "s-ready"), now: baseDate)
        try machine.transition("a-ready", to: .verifyingSavedAsset(savedAssetID: "s-ready"), now: baseDate)
        _ = try machine.verifyAndAdvance(for: "a-ready", saved: sampleSaved(assetID: "s-ready"), now: baseDate)

        // Mismatched savedAssetID throws without mutating.
        try machine.transition("a-def", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("a-def", to: .savingToPhotos(placeholderAssetID: "s-def"), now: baseDate)
        try machine.transition("a-def", to: .verifyingSavedAsset(savedAssetID: "s-def"), now: baseDate)
        XCTAssertThrowsError(try machine.verifyAndAdvance(for: "a-def", saved: sampleSaved(assetID: "WRONG"), now: baseDate))
        _ = try machine.verifyAndAdvance(for: "a-def", saved: sampleSaved(assetID: "s-def", playableAudioTrackCount: 0), now: baseDate)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-def"), now: baseDate), .ignoredAlreadyInFlight)
        XCTAssertThrowsError(try machine.removeItem(for: "a-def"))

        // Persist, reload, and recover from ALL in-flight states using ONLY reloaded JSON!
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-queue-rec-\(UUID().uuidString)")
            .appendingPathComponent("queue.json")
        defer { try? FileManager.default.removeItem(at: tmpURL.deletingLastPathComponent()) }
        let store = QueuePersistenceStore(fileURL: tmpURL)
        try store.save(machine)
        var reloaded = try store.load()

        let recovered = reloaded.recoverOnLaunch(now: baseDate.addingTimeInterval(10))
        XCTAssertEqual(recovered, ["a-enc", "a-save", "a-ver", "a-ready"])
        // Repeated recovery must be idempotent.
        XCTAssertEqual(reloaded.recoverOnLaunch(now: baseDate.addingTimeInterval(20)), [])

        XCTAssertEqual(reloaded.items["a-enc"]?.state, .interruptedForRestart)
        try reloaded.restartInterrupted(for: "a-enc")
        XCTAssertEqual(reloaded.items["a-enc"]?.state, .queued)

        XCTAssertEqual(reloaded.items["a-save"]?.state, .interruptedDuringSave(placeholderAssetID: "ph-save"))
        try reloaded.transition("a-save", to: .verifyingSavedAsset(savedAssetID: "ph-save"))

        // Trimmed copy killed during verifyingSavedAsset re-verifies with persisted trimRange!
        XCTAssertEqual(
            reloaded.items["a-ver"]?.state,
            .interruptedBetweenSaveAndDelete(savedAssetID: "s-ver", originalAssetID: "a-ver", receipt: nil)
        )
        let reVerified = try reloaded.verifyAndAdvance(for: "a-ver", saved: sampleSaved(assetID: "s-ver", durationSeconds: 20.1))
        guard case let .passed(trimReceipt) = reVerified else {
            return XCTFail("Expected trimmed re-verification to pass using persisted job spec")
        }
        XCTAssertTrue(trimReceipt.wasTrimmed)
        try reloaded.markKeepBoth(for: "a-ver")
        XCTAssertEqual(reloaded.items["a-ver"]?.state, .completed(savedBytes: 0, keptBoth: true))
        XCTAssertEqual(reloaded.enqueue(job: sampleJob(assetID: "a-ver"), now: baseDate), .reEnqueued)

        // Interrupted ready item can choose markOriginalAlreadyDeleted or markDeleteDeclined or markKeepBoth.
        try reloaded.markOriginalAlreadyDeleted(for: "a-ready")
        XCTAssertEqual(reloaded.items["a-ready"]?.state, .completed(savedBytes: 80_000_000, keptBoth: false))
        try reloaded.removeItem(for: "a-ready")
        XCTAssertNil(reloaded.items["a-ready"])

        // Resolve defective copy.
        try reloaded.resolveDefectiveCopy(for: "a-def", requeue: false)
        XCTAssertNil(reloaded.items["a-def"])
    }

    func testQueueRejectsNonFiniteSourceMetadataWhilePreservingHealthyPersistenceAndAllowsPhotos() throws {
        var machine = BatchQueueStateMachine()
        let healthy = sampleJob(assetID: "healthy")
        XCTAssertEqual(machine.enqueue(job: healthy, now: baseDate), .enqueued)

        let badJobs: [CompressionJobSpec] = [
            CompressionJobSpec(preset: .email25MB, codec: .hevc, source: sampleSource(assetID: "nan-dur", durationSeconds: .nan), expectation: EncodeExpectation()),
            CompressionJobSpec(preset: .email25MB, codec: .hevc, source: sampleSource(assetID: "pinf-dur", durationSeconds: .infinity), expectation: EncodeExpectation()),
            CompressionJobSpec(preset: .email25MB, codec: .hevc, source: sampleSource(assetID: "ninf-dur", durationSeconds: -.infinity), expectation: EncodeExpectation()),
            CompressionJobSpec(preset: .email25MB, codec: .hevc, source: sampleSource(assetID: "zero-dur", durationSeconds: 0), expectation: EncodeExpectation()),
            CompressionJobSpec(
                preset: .email25MB,
                codec: .hevc,
                source: sampleSource(assetID: "nan-lat", location: Coordinate2D(latitude: .nan, longitude: 0)),
                expectation: EncodeExpectation()
            ),
            CompressionJobSpec(
                preset: .email25MB,
                codec: .hevc,
                source: sampleSource(assetID: "empty-id", durationSeconds: 10),
                expectation: EncodeExpectation()
            ),
        ].filter { !$0.originalAssetID.isEmpty }
        // Verify empty ID explicitly too.
        let emptyIDJob = CompressionJobSpec(preset: .email25MB, codec: .hevc, source: sampleSource(assetID: ""), expectation: EncodeExpectation())
        XCTAssertEqual(machine.enqueue(job: emptyIDJob, now: baseDate), .rejectedInvalidJob)

        // Verify non-finite source.creationDate values are rejected by enqueue, init, and decode.
        for (label, badDate) in [
            ("nan-date", Date(timeIntervalSinceReferenceDate: .nan)),
            ("pinf-date", Date(timeIntervalSinceReferenceDate: .infinity)),
            ("ninf-date", Date(timeIntervalSinceReferenceDate: -.infinity)),
        ] {
            let badDateJob = CompressionJobSpec(
                preset: .email25MB,
                codec: .hevc,
                source: sampleSource(assetID: label, creationDate: badDate),
                expectation: EncodeExpectation()
            )
            XCTAssertEqual(machine.enqueue(job: badDateJob, now: baseDate), .rejectedInvalidJob, "Expected reject for \(label)")
            let constructed = BatchQueueStateMachine(
                items: [label: QueueItemRecord(id: label, job: badDateJob, state: .queued, updatedAt: baseDate)],
                orderedIDs: [label]
            )
            XCTAssertTrue(constructed.items.isEmpty, "Expected init to drop \(label)")
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .custom { date, encoder in
                var container = encoder.singleValueContainer()
                if date.timeIntervalSinceReferenceDate.isFinite {
                    try container.encode(date.timeIntervalSinceReferenceDate)
                } else {
                    try container.encode(String(describing: date.timeIntervalSinceReferenceDate))
                }
            }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .custom { decoder in
                let container = try decoder.singleValueContainer()
                if let val = try? container.decode(Double.self) {
                    return Date(timeIntervalSinceReferenceDate: val)
                }
                let text = try container.decode(String.self)
                if text == "nan" { return Date(timeIntervalSinceReferenceDate: .nan) }
                if text == "inf" { return Date(timeIntervalSinceReferenceDate: .infinity) }
                return Date(timeIntervalSinceReferenceDate: -.infinity)
            }
            let rawQueue = ["items": [label: QueueItemRecord(id: label, job: badDateJob, state: .queued, updatedAt: baseDate)]]
            let rawData = try enc.encode(rawQueue)
            let obj = try JSONSerialization.jsonObject(with: rawData) as! [String: Any]
            var full = obj
            full["orderedIDs"] = [label]
            let fullData = try JSONSerialization.data(withJSONObject: full)
            XCTAssertThrowsError(try dec.decode(BatchQueueStateMachine.self, from: fullData), "Expected decode to reject \(label)")
        }

        for bad in badJobs where bad.originalAssetID != "empty-id" {
            XCTAssertEqual(machine.enqueue(job: bad, now: baseDate), .rejectedInvalidJob, "Expected reject for \(bad.originalAssetID)")
            XCTAssertNil(machine.items[bad.originalAssetID])
        }

        // Photos with nil duration & nil location remain valid.
        let photoJob = CompressionJobSpec(
            preset: .balanced1080p,
            codec: .hevc,
            source: sampleSource(assetID: "photo-1", kind: .photo, durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0, location: nil),
            expectation: EncodeExpectation()
        )
        XCTAssertEqual(machine.enqueue(job: photoJob, now: baseDate), .enqueued)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-queue-srcval-\(UUID().uuidString)")
            .appendingPathComponent("queue.json")
        defer { try? FileManager.default.removeItem(at: tmpURL.deletingLastPathComponent()) }
        let store = QueuePersistenceStore(fileURL: tmpURL)
        try store.save(machine)
        XCTAssertEqual(try store.load(), machine)
    }

    func testQueueEnforcesPlaceholderBindingAndRejectsForgedTrimOrSavingsReceipt() throws {
        var machine = BatchQueueStateMachine()
        let trimA = TrimRange(startSeconds: 0, endSeconds: 10, sourceDuration: 60)!
        let trimB = TrimRange(startSeconds: 10, endSeconds: 30, sourceDuration: 60)!
        machine.enqueue(job: sampleJob(assetID: "a1", durationSeconds: 60, trimRange: trimA), now: baseDate)
        try machine.transition("a1", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("a1", to: .savingToPhotos(placeholderAssetID: "S"), now: baseDate)

        // Switching from known placeholder S to T must throw without mutating.
        XCTAssertThrowsError(try machine.transition("a1", to: .verifyingSavedAsset(savedAssetID: "T"), now: baseDate))
        XCTAssertEqual(machine.items["a1"]?.state, .savingToPhotos(placeholderAssetID: "S"))

        // Same enforcement after recovery into interruptedDuringSave.
        _ = machine.recoverOnLaunch(now: baseDate.addingTimeInterval(1))
        XCTAssertEqual(machine.items["a1"]?.state, .interruptedDuringSave(placeholderAssetID: "S"))
        XCTAssertThrowsError(try machine.transition("a1", to: .verifyingSavedAsset(savedAssetID: "T"), now: baseDate))
        XCTAssertEqual(machine.items["a1"]?.state, .interruptedDuringSave(placeholderAssetID: "S"))

        // Receipt verified for trimA cannot decode/load against a job with trimB.
        let outcome = PostSaveVerifier.verify(
            source: sampleSource(assetID: "a1", originalBytes: 100, durationSeconds: 60),
            saved: sampleSaved(assetID: "S", outputBytes: 40, durationSeconds: 10),
            expectation: EncodeExpectation(trimRange: trimA, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        guard case let .passed(receiptA) = outcome else {
            return XCTFail("Expected valid receipt for trimA")
        }
        let mismatchedJob = sampleJob(assetID: "a1", durationSeconds: 60, trimRange: trimB)
        let badRecord = QueueItemRecord(id: "a1", job: mismatchedJob, state: .readyForDeletePrompt(receipt: receiptA), updatedAt: baseDate)
        let badMachine = BatchQueueStateMachine(items: ["a1": badRecord], orderedIDs: ["a1"])
        XCTAssertTrue(badMachine.items.isEmpty)

        // Receipt JSON with impossible savings (101 >= 100 originalBytes) must fail decode.
        var validMachine = BatchQueueStateMachine()
        let job100 = CompressionJobSpec(
            preset: .email25MB,
            codec: .hevc,
            source: sampleSource(assetID: "a1", originalBytes: 100, durationSeconds: 60),
            expectation: EncodeExpectation(trimRange: trimA, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        validMachine.enqueue(job: job100, now: baseDate)
        try validMachine.transition("a1", to: .encoding(progress: 1.0), now: baseDate)
        try validMachine.transition("a1", to: .savingToPhotos(placeholderAssetID: "S"), now: baseDate)
        try validMachine.transition("a1", to: .verifyingSavedAsset(savedAssetID: "S"), now: baseDate)
        _ = try validMachine.verifyAndAdvance(for: "a1", saved: sampleSaved(assetID: "S", outputBytes: 40, durationSeconds: 10), now: baseDate)
        let encoded = try JSONEncoder().encode(validMachine)
        let tampered = String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: "\"savedBytes\":60", with: "\"savedBytes\":101")
        XCTAssertThrowsError(try JSONDecoder().decode(BatchQueueStateMachine.self, from: Data(tampered.utf8)))

        // Completed savings must stay strictly below originalBytes (100) when keptBoth == false.
        let job100Only = CompressionJobSpec(
            preset: .email25MB,
            codec: .hevc,
            source: sampleSource(assetID: "c1", originalBytes: 100, durationSeconds: 60),
            expectation: EncodeExpectation(trimRange: trimA, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)
        )
        for badSaved in [Int64(100), Int64(101)] {
            let badRec = QueueItemRecord(id: "c1", job: job100Only, state: .completed(savedBytes: badSaved, keptBoth: false), updatedAt: baseDate)
            XCTAssertTrue(BatchQueueStateMachine(items: ["c1": badRec], orderedIDs: ["c1"]).items.isEmpty)
            let badJSON = try JSONEncoder().encode(["c1": badRec])
            var dict = try JSONSerialization.jsonObject(with: badJSON) as! [String: Any]
            let wrapped: [String: Any] = ["items": dict, "orderedIDs": ["c1"]]
            dict.removeAll()
            let wrappedData = try JSONSerialization.data(withJSONObject: wrapped)
            XCTAssertThrowsError(try JSONDecoder().decode(BatchQueueStateMachine.self, from: wrappedData))
        }
        let okKeptBoth = QueueItemRecord(id: "c1", job: job100Only, state: .completed(savedBytes: 0, keptBoth: true), updatedAt: baseDate)
        let okSaved99 = QueueItemRecord(id: "c2", job: CompressionJobSpec(preset: .email25MB, codec: .hevc, source: sampleSource(assetID: "c2", originalBytes: 100, durationSeconds: 60), expectation: EncodeExpectation(trimRange: trimA, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: true)), state: .completed(savedBytes: 99, keptBoth: false), updatedAt: baseDate)
        XCTAssertEqual(BatchQueueStateMachine(items: ["c1": okKeptBoth, "c2": okSaved99], orderedIDs: ["c1", "c2"]).items.count, 2)
    }

    func testQueueAndLedgerRejectCorruptJSON() throws {
        // Corrupt queue: duplicate orderedIDs.
        let badOrder = #"{"items":{},"orderedIDs":["ghost"]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(BatchQueueStateMachine.self, from: Data(badOrder.utf8)))

        // Corrupt ledger: negative balance.
        let badLedger = #"{"confirmedBytes":8,"pendingBytes":-4}"#
        XCTAssertThrowsError(try JSONDecoder().decode(SavingsLedger.self, from: Data(badLedger.utf8)))
    }

    func testSavingsLedgerMultiTBOverflowSafetyAndPersistence() throws {
        var ledger = SavingsLedger()
        ledger.addPending(5_000_000_000_000)
        ledger.addPending(-999)
        XCTAssertEqual(ledger.pendingBytes, 5_000_000_000_000)
        XCTAssertEqual(
            ledger.formattedPendingSummary(using: DecimalByteFormatter.format),
            "Pending (~5.00 TB) — frees up after emptying Recently Deleted"
        )

        ledger.movePendingToConfirmed(2_000_000_000_000)
        XCTAssertEqual(ledger.pendingBytes, 3_000_000_000_000)
        XCTAssertEqual(ledger.confirmedBytes, 2_000_000_000_000)
        XCTAssertEqual(ledger.totalPotentialBytes, 5_000_000_000_000)

        ledger.discardPending(1_000_000_000_000)
        XCTAssertEqual(ledger.pendingBytes, 2_000_000_000_000)

        ledger.addPending(Int64.max)
        XCTAssertEqual(ledger.pendingBytes, Int64.max)
        XCTAssertEqual(ledger.totalPotentialBytes, Int64.max)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-ledger-test-\(UUID().uuidString)")
            .appendingPathComponent("ledger.json")
        defer { try? FileManager.default.removeItem(at: tmpURL.deletingLastPathComponent()) }

        let store = SavingsLedgerStore(fileURL: tmpURL)
        XCTAssertEqual(try store.load(), SavingsLedger())
        try store.save(ledger)
        XCTAssertEqual(try store.load(), ledger)
    }

    func testBackwardCompatibleDecodingAndMetadataPreservationEnforcement() throws {
        // Legacy JSON lacking modificationDate, pixelWidth/Height, sourceRevisionFingerprint,
        // isFavorite, userAlbumIDs, isHDR, hdrTransferFunction, and activeAttemptID must decode cleanly.
        let legacyQueueJSON = """
        {
          "items": {
            "legacy-1": {
              "id": "legacy-1",
              "job": {
                "codec": "hevc",
                "expectation": {
                  "preserveGPS": true,
                  "verifyCaption": false
                },
                "preset": "balanced1080p",
                "source": {
                  "assetID": "legacy-1",
                  "audioTrackCount": 1,
                  "durationSeconds": 30.0,
                  "kind": "video",
                  "originalBytes": 50000000,
                  "videoTrackCount": 1
                }
              },
              "state": { "queued": {} },
              "updatedAt": 0
            }
          },
          "orderedIDs": ["legacy-1"]
        }
        """
        let decoded = try JSONDecoder().decode(BatchQueueStateMachine.self, from: Data(legacyQueueJSON.utf8))
        let record = try XCTUnwrap(decoded.items["legacy-1"])
        XCTAssertNil(record.activeAttemptID)
        XCTAssertNil(record.lastResolvedAttemptID)
        XCTAssertNil(record.job.source.modificationDate)
        XCTAssertNil(record.job.source.sourceRevisionFingerprint)
        XCTAssertFalse(record.job.source.isFavorite)
        XCTAssertEqual(record.job.source.userAlbumIDs, [])
        XCTAssertFalse(record.job.source.isHDR)
        XCTAssertNil(record.job.source.hdrTransferFunction)

        // Favorite & album membership preservation must fail closed when unmatched.
        let richSource = SourceMediaDescriptor(
            assetID: "orig-meta",
            kind: .video,
            originalBytes: 100_000_000,
            durationSeconds: 45.0,
            videoTrackCount: 1,
            audioTrackCount: 1,
            creationDate: baseDate,
            location: nil,
            caption: nil,
            modificationDate: baseDate,
            pixelWidth: 1920,
            pixelHeight: 1080,
            sourceRevisionFingerprint: "v1|fp",
            isFavorite: true,
            userAlbumIDs: ["alb-1", "alb-2"],
            isHDR: true,
            hdrTransferFunction: "PQ"
        )
        let exp = EncodeExpectation(trimRange: nil, targetCapBytes: nil, preserveGPS: true, verifyCaption: false)

        let badFav = SavedAssetDescriptor(
            assetID: "saved-meta", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 25_000_000, durationSeconds: 45.0, videoTrackCount: 1,
            playableAudioTrackCount: 1, creationDate: baseDate, location: nil, caption: nil,
            favoriteMatched: false, albumsMatched: true, hdrTransferFunction: "PQ"
        )
        XCTAssertEqual(PostSaveVerifier.verify(source: richSource, saved: badFav, expectation: exp), .failed(reasons: [.favoriteMismatch]))

        let badAlbums = SavedAssetDescriptor(
            assetID: "saved-meta", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 25_000_000, durationSeconds: 45.0, videoTrackCount: 1,
            playableAudioTrackCount: 1, creationDate: baseDate, location: nil, caption: nil,
            favoriteMatched: true, albumsMatched: false, hdrTransferFunction: "PQ"
        )
        XCTAssertEqual(PostSaveVerifier.verify(source: richSource, saved: badAlbums, expectation: exp), .failed(reasons: [.albumMembershipMismatch]))

        let bothMatched = SavedAssetDescriptor(
            assetID: "saved-meta", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 25_000_000, durationSeconds: 45.0, videoTrackCount: 1,
            playableAudioTrackCount: 1, creationDate: baseDate, location: nil, caption: nil,
            favoriteMatched: true, albumsMatched: true, hdrTransferFunction: "PQ"
        )
        guard case .passed = PostSaveVerifier.verify(source: richSource, saved: bothMatched, expectation: exp) else {
            return XCTFail("Expected pass when favoriteMatched and albumsMatched are true")
        }

        // Non-finite modificationDate must be rejected by isValidForPersistence.
        let badModSource = SourceMediaDescriptor(
            assetID: "bad-mod", kind: .photo, originalBytes: 5_000_000,
            durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
            creationDate: baseDate, location: nil, caption: nil,
            modificationDate: Date(timeIntervalSinceReferenceDate: .infinity)
        )
        let badModJob = CompressionJobSpec(preset: .balanced1080p, codec: .hevc, source: badModSource, expectation: exp)
        XCTAssertFalse(badModJob.isValidForPersistence)
    }

    func testQueueActiveAttemptIDPersistsAcrossRecoveryAndClearsOnTerminalTransitions() throws {
        var machine = BatchQueueStateMachine()
        let attemptID = UUID()
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "a-pin"), now: baseDate), .enqueued)
        try machine.transition("a-pin", to: .encoding(progress: 1.0), now: baseDate)
        try machine.setActiveAttemptID(attemptID, for: "a-pin", now: baseDate)
        try machine.transition("a-pin", to: .savingToPhotos(placeholderAssetID: nil), now: baseDate)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-attempt-pin-\(UUID().uuidString)")
            .appendingPathComponent("queue.json")
        defer { try? FileManager.default.removeItem(at: tmpURL.deletingLastPathComponent()) }
        let store = QueuePersistenceStore(fileURL: tmpURL)
        try store.save(machine)

        var reloaded = try store.load()
        XCTAssertEqual(reloaded.items["a-pin"]?.activeAttemptID, attemptID)
        _ = reloaded.recoverOnLaunch(now: baseDate.addingTimeInterval(5))
        XCTAssertEqual(reloaded.items["a-pin"]?.state, .interruptedDuringSave(placeholderAssetID: nil))
        XCTAssertEqual(reloaded.items["a-pin"]?.activeAttemptID, attemptID)

        // Advancing to ready and accepting delete copies activeAttemptID -> lastResolvedAttemptID and clears activeAttemptID.
        try reloaded.transition("a-pin", to: .verifyingSavedAsset(savedAssetID: "s-pin"), now: baseDate)
        _ = try reloaded.verifyAndAdvance(for: "a-pin", saved: sampleSaved(assetID: "s-pin"), now: baseDate)
        try reloaded.markDeleteAccepted(for: "a-pin", now: baseDate)
        XCTAssertNil(reloaded.items["a-pin"]?.activeAttemptID)
        XCTAssertEqual(reloaded.items["a-pin"]?.lastResolvedAttemptID, attemptID)

        // Setting a new activeAttemptID on a record must leave lastResolvedAttemptID untouched until resolution.
        let keepBothAttempt = UUID()
        XCTAssertEqual(reloaded.enqueue(job: sampleJob(assetID: "a-kb"), now: baseDate), .enqueued)
        try reloaded.transition("a-kb", to: .encoding(progress: 1.0), now: baseDate)
        try reloaded.setActiveAttemptID(keepBothAttempt, for: "a-kb", now: baseDate)
        try reloaded.transition("a-kb", to: .savingToPhotos(placeholderAssetID: "s-kb"), now: baseDate)
        try reloaded.transition("a-kb", to: .verifyingSavedAsset(savedAssetID: "s-kb"), now: baseDate)
        _ = try reloaded.verifyAndAdvance(for: "a-kb", saved: sampleSaved(assetID: "s-kb"), now: baseDate)
        try reloaded.markKeepBoth(for: "a-kb", now: baseDate)
        XCTAssertNil(reloaded.items["a-kb"]?.activeAttemptID)
        XCTAssertEqual(reloaded.items["a-kb"]?.lastResolvedAttemptID, keepBothAttempt)

        // Also check markSaveFailed records lastResolvedAttemptID and persists across save/load.
        let failAttempt = UUID()
        XCTAssertEqual(reloaded.enqueue(job: sampleJob(assetID: "a-fail"), now: baseDate), .enqueued)
        try reloaded.setActiveAttemptID(failAttempt, for: "a-fail", now: baseDate)
        XCTAssertNil(reloaded.items["a-fail"]?.lastResolvedAttemptID)
        try reloaded.markSaveFailed(for: "a-fail", reason: "boom", now: baseDate)
        XCTAssertNil(reloaded.items["a-fail"]?.activeAttemptID)
        XCTAssertEqual(reloaded.items["a-fail"]?.lastResolvedAttemptID, failAttempt)

        try store.save(reloaded)
        let persistedAgain = try store.load()
        XCTAssertEqual(persistedAgain.items["a-pin"]?.lastResolvedAttemptID, attemptID)
        XCTAssertEqual(persistedAgain.items["a-kb"]?.lastResolvedAttemptID, keepBothAttempt)
        XCTAssertEqual(persistedAgain.items["a-fail"]?.lastResolvedAttemptID, failAttempt)
    }

    func testPostSaveVerifierRequiresPositiveEvidenceForFavoriteAndAlbumsAndLegacyOverrides() throws {
        // C12: nil favoriteMatched / albumsMatched must fail closed when expected.
        let favAndAlbumSource = SourceMediaDescriptor(
            assetID: "orig-pos",
            kind: .video,
            originalBytes: 100_000_000,
            durationSeconds: 30.0,
            videoTrackCount: 1,
            audioTrackCount: 1,
            creationDate: baseDate,
            location: nil,
            caption: nil,
            sourceRevisionFingerprint: "v1|fp",
            isFavorite: true,
            userAlbumIDs: ["alb-1"]
        )
        let exp = EncodeExpectation(trimRange: nil, targetCapBytes: nil, preserveGPS: true, verifyCaption: false)

        let nilFav = SavedAssetDescriptor(
            assetID: "saved-pos", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 25_000_000, durationSeconds: 30.0, videoTrackCount: 1,
            playableAudioTrackCount: 1, creationDate: baseDate, location: nil, caption: nil,
            favoriteMatched: nil, albumsMatched: true
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: favAndAlbumSource, saved: nilFav, expectation: exp),
            .failed(reasons: [.favoriteMismatch])
        )

        let nilAlbums = SavedAssetDescriptor(
            assetID: "saved-pos", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 25_000_000, durationSeconds: 30.0, videoTrackCount: 1,
            playableAudioTrackCount: 1, creationDate: baseDate, location: nil, caption: nil,
            favoriteMatched: true, albumsMatched: nil
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: favAndAlbumSource, saved: nilAlbums, expectation: exp),
            .failed(reasons: [.albumMembershipMismatch])
        )

        let bothNil = SavedAssetDescriptor(
            assetID: "saved-pos", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 25_000_000, durationSeconds: 30.0, videoTrackCount: 1,
            playableAudioTrackCount: 1, creationDate: baseDate, location: nil, caption: nil,
            favoriteMatched: nil, albumsMatched: nil
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: favAndAlbumSource, saved: bothNil, expectation: exp),
            .failed(reasons: [.favoriteMismatch, .albumMembershipMismatch])
        )

        // Legacy queue record (isFavorite=false, userAlbumIDs=[]) verified with live effective expectations must fail closed on mismatch.
        var machine = BatchQueueStateMachine()
        let legacySource = SourceMediaDescriptor(
            assetID: "legacy-meta",
            kind: .photo,
            originalBytes: 5_000_000,
            durationSeconds: nil,
            videoTrackCount: 0,
            audioTrackCount: 0,
            creationDate: baseDate,
            location: nil,
            caption: nil
        )
        let legacyJob = CompressionJobSpec(preset: .balanced1080p, codec: .hevc, source: legacySource, expectation: exp)
        XCTAssertEqual(machine.enqueue(job: legacyJob, now: baseDate), .enqueued)
        try machine.transition("legacy-meta", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("legacy-meta", to: .savingToPhotos(placeholderAssetID: "sv-legacy"), now: baseDate)
        try machine.transition("legacy-meta", to: .verifyingSavedAsset(savedAssetID: "sv-legacy"), now: baseDate)

        let failedLegacyOutcome = try machine.verifyAndAdvance(
            for: "legacy-meta",
            saved: SavedAssetDescriptor(
                assetID: "sv-legacy", existsLocally: true, isPlayableOrDecodable: true,
                outputBytes: 2_000_000, durationSeconds: nil, videoTrackCount: 0,
                playableAudioTrackCount: 0, creationDate: baseDate, location: nil, caption: nil,
                favoriteMatched: false, albumsMatched: false
            ),
            effectiveFavorite: true,
            effectiveUserAlbumIDs: ["alb-live"],
            now: baseDate
        )
        XCTAssertEqual(failedLegacyOutcome, .failed(reasons: [.favoriteMismatch, .albumMembershipMismatch]))
    }

    func testSavingToPhotosTransitionsCleanlyOnThrownImportAndAmbiguousSave() throws {
        // C16 + C07: Thrown Photos import transitions to .saveFailed; ambiguous save transitions to .interruptedDuringSave(nil).
        var machine = BatchQueueStateMachine()
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "imp-throw"), now: baseDate), .enqueued)
        try machine.transition("imp-throw", to: .encoding(progress: 1.0), now: baseDate)
        try machine.setActiveAttemptID(UUID(), for: "imp-throw", now: baseDate)
        try machine.transition("imp-throw", to: .savingToPhotos(placeholderAssetID: nil), now: baseDate)
        try machine.markSaveFailed(for: "imp-throw", reason: "Photos rejected change", now: baseDate)
        XCTAssertEqual(machine.items["imp-throw"]?.state, .saveFailed(reason: "Photos rejected change"))
        XCTAssertNil(machine.items["imp-throw"]?.activeAttemptID)
        // Can be re-enqueued cleanly once out of .savingToPhotos.
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "imp-throw"), now: baseDate), .reEnqueued)

        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "imp-ambig"), now: baseDate), .enqueued)
        let ambigAttempt = UUID()
        try machine.transition("imp-ambig", to: .encoding(progress: 1.0), now: baseDate)
        try machine.setActiveAttemptID(ambigAttempt, for: "imp-ambig", now: baseDate)
        try machine.transition("imp-ambig", to: .savingToPhotos(placeholderAssetID: nil), now: baseDate)
        try machine.transition("imp-ambig", to: .interruptedDuringSave(placeholderAssetID: nil), now: baseDate)
        XCTAssertEqual(machine.items["imp-ambig"]?.state, .interruptedDuringSave(placeholderAssetID: nil))
        XCTAssertEqual(machine.items["imp-ambig"]?.activeAttemptID, ambigAttempt)
    }

    func testShareCopyVerifierEnforcesGPSChoicePlayabilityAudioAndDecimalCap() {
        XCTAssertEqual(VideoCompressionIntent.shareCopy.availablePresets, [.chat10MB, .email25MB])
        XCTAssertEqual(VideoCompressionIntent.shareCopy.normalizedPreset(.balanced1080p), .chat10MB)
        XCTAssertEqual(VideoCompressionIntent.shareCopy.normalizedPreset(.email25MB), .email25MB)
        XCTAssertEqual(VideoCompressionIntent.saveAndFreeSpace.availablePresets, CompressionPreset.allCases)

        let cleanStrippedTemp = ShareCopyTempDescriptor(
            existsLocally: true,
            isPlayable: true,
            outputBytes: 9_850_000,
            durationSeconds: 30.0,
            videoTrackCount: 1,
            playableAudioTrackCount: 1,
            hasLocationMetadata: false
        )
        let strippedOutcome = PostSaveVerifier.verifyShareCopy(
            assetID: "vid-gps",
            sourceDurationSeconds: 30.0,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            temp: cleanStrippedTemp,
            targetCapBytes: 10_000_000,
            includeLocation: false
        )
        guard case let .passed(strippedReceipt) = strippedOutcome else {
            return XCTFail("Expected GPS-stripped Share Copy to pass, got \(strippedOutcome)")
        }
        XCTAssertFalse(strippedReceipt.includeLocation)
        XCTAssertEqual(strippedReceipt.locationStatusLabel, "Location removed")
        XCTAssertEqual(strippedReceipt.outputBytes, 9_850_000)

        // Fail closed if GPS metadata remained when user chose "Location removed".
        let leakedGPSTemp = ShareCopyTempDescriptor(
            existsLocally: true,
            isPlayable: true,
            outputBytes: 8_000_000,
            durationSeconds: 30.0,
            videoTrackCount: 1,
            playableAudioTrackCount: 1,
            hasLocationMetadata: true
        )
        XCTAssertEqual(
            PostSaveVerifier.verifyShareCopy(
                assetID: "vid-gps",
                sourceDurationSeconds: 30.0,
                sourceAudioTrackCount: 1,
                sourceHasLocation: true,
                temp: leakedGPSTemp,
                targetCapBytes: 10_000_000,
                includeLocation: false
            ),
            .failed(reasons: [.unexpectedLocationRetained])
        )

        // Pass when user explicitly toggled "Location included" and temp file preserved GPS.
        let includedOutcome = PostSaveVerifier.verifyShareCopy(
            assetID: "vid-gps",
            sourceDurationSeconds: 30.0,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            temp: leakedGPSTemp,
            targetCapBytes: 10_000_000,
            includeLocation: true
        )
        guard case let .passed(includedReceipt) = includedOutcome else {
            return XCTFail("Expected GPS-included Share Copy to pass, got \(includedOutcome)")
        }
        XCTAssertTrue(includedReceipt.includeLocation)
        XCTAssertEqual(includedReceipt.locationStatusLabel, "Location included")

        // Fail closed if source had location, user chose "Location included", and temp file dropped GPS.
        XCTAssertEqual(
            PostSaveVerifier.verifyShareCopy(
                assetID: "vid-gps",
                sourceDurationSeconds: 30.0,
                sourceAudioTrackCount: 1,
                sourceHasLocation: true,
                temp: cleanStrippedTemp,
                targetCapBytes: 10_000_000,
                includeLocation: true
            ),
            .failed(reasons: [.locationMismatch])
        )

        // Fail closed on exceeded cap, dropped audio, or unplayable output.
        let overCapTemp = ShareCopyTempDescriptor(
            existsLocally: true,
            isPlayable: true,
            outputBytes: 10_000_001,
            durationSeconds: 30.0,
            videoTrackCount: 1,
            playableAudioTrackCount: 1,
            hasLocationMetadata: false
        )
        XCTAssertEqual(
            PostSaveVerifier.verifyShareCopy(
                assetID: "vid-gps",
                sourceDurationSeconds: 30.0,
                sourceAudioTrackCount: 1,
                sourceHasLocation: true,
                temp: overCapTemp,
                targetCapBytes: 10_000_000,
                includeLocation: false
            ),
            .failed(reasons: [.exceededTargetCap(actualBytes: 10_000_001, targetCapBytes: 10_000_000)])
        )
    }

    func testCancelInterruptedOrQueuedItemsAndRetrySaveFailedTransition() throws {
        var machine = BatchQueueStateMachine()
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "q-wait"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "q-paused"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "q-saved"), now: baseDate), .enqueued)
        XCTAssertEqual(machine.enqueue(job: sampleJob(assetID: "q-fail"), now: baseDate), .enqueued)

        try machine.transition("q-paused", to: .encoding(progress: 0.4), now: baseDate)
        try machine.transition("q-paused", to: .interruptedForRestart, now: baseDate)

        try machine.transition("q-saved", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("q-saved", to: .savingToPhotos(placeholderAssetID: "ph-1"), now: baseDate)
        try machine.transition("q-saved", to: .interruptedDuringSave(placeholderAssetID: "ph-1"), now: baseDate)

        try machine.markSaveFailed(for: "q-fail", reason: "Disk full", now: baseDate)

        // Cancel removes both .queued and .interruptedForRestart cleanly.
        try machine.cancelInterruptedOrQueued(for: "q-wait")
        try machine.cancelInterruptedOrQueued(for: "q-paused")
        XCTAssertNil(machine.items["q-wait"])
        XCTAssertNil(machine.items["q-paused"])

        // Must refuse to cancel an item that already reached Photos save recovery.
        XCTAssertThrowsError(try machine.cancelInterruptedOrQueued(for: "q-saved"))
        XCTAssertNotNil(machine.items["q-saved"])

        // Retry transitions .saveFailed back to .queued cleanly.
        try machine.transition("q-fail", to: .queued, now: baseDate)
        XCTAssertEqual(machine.items["q-fail"]?.state, .queued)
    }
}
