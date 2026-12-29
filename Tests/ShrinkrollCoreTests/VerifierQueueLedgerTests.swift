import XCTest
@testable import ShrinkrollCore

final class VerifierQueueLedgerTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_767_000_000)

    private func sampleSource(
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
            assetID: "orig-1",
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
            assetID: "saved-1",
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

    private func sampleExpectation(
        expectedDurationSeconds: TimeInterval? = nil,
        targetCapBytes: Int64? = 25_000_000,
        wasTrimmed: Bool = false,
        preserveGPS: Bool = true,
        verifyCaption: Bool = true
    ) -> EncodeExpectation {
        EncodeExpectation(
            expectedDurationSeconds: expectedDurationSeconds,
            targetCapBytes: targetCapBytes,
            wasTrimmed: wasTrimmed,
            preserveGPS: preserveGPS,
            verifyCaption: verifyCaption
        )
    }

    func testPostSaveVerifierPassesUntrimmedAndAcceptsMultiTrackDownmixToSingleStereoTrack() {
        let multiTrackSource = sampleSource(audioTrackCount: 2)
        let stereoSaved = sampleSaved(playableAudioTrackCount: 1)

        let outcome = PostSaveVerifier.verify(
            source: multiTrackSource,
            saved: stereoSaved,
            expectation: sampleExpectation()
        )
        XCTAssertEqual(
            outcome,
            .passed(
                savedBytes: 80_000_000,
                defaultAction: .offerMoveToRecentlyDeleted,
                trimmedFootageWarning: nil
            )
        )
    }

    func testPostSaveVerifierTrimmedEncodeDefaultsToKeepBothWithWarning() {
        let source = sampleSource(durationSeconds: 120.0)
        let saved = sampleSaved(durationSeconds: 45.2)
        let outcome = PostSaveVerifier.verify(
            source: source,
            saved: saved,
            expectation: sampleExpectation(expectedDurationSeconds: 45.0, wasTrimmed: true)
        )
        XCTAssertEqual(
            outcome,
            .passed(
                savedBytes: 80_000_000,
                defaultAction: .keepBoth,
                trimmedFootageWarning: PostSaveVerifier.trimmedWarningMessage
            )
        )

        // Drift > 0.5s relative to trimmed expected duration must fail.
        let drifted = PostSaveVerifier.verify(
            source: source,
            saved: sampleSaved(durationSeconds: 45.7),
            expectation: sampleExpectation(expectedDurationSeconds: 45.0, wasTrimmed: true)
        )
        XCTAssertEqual(drifted, .failed(reasons: [.durationDrift(actualSeconds: 45.7, expectedSeconds: 45.0)]))
    }

    func testPostSaveVerifierFailsClosedOnEverySingleInvariant() {
        let source = sampleSource()
        let exp = sampleExpectation()

        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: nil, expectation: exp),
            .failed(reasons: [.missingSavedAsset])
        )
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
                expectation: sampleExpectation(targetCapBytes: nil)
            ),
            .failed(reasons: [.notSmallerThanOriginal(outputBytes: 100_000_000, originalBytes: 100_000_000)])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(outputBytes: 25_000_001), expectation: exp),
            .failed(reasons: [.exceededTargetCap(actualBytes: 25_000_001, targetCapBytes: 25_000_000)])
        )
        XCTAssertEqual(
            PostSaveVerifier.verify(source: source, saved: sampleSaved(durationSeconds: 60.6), expectation: exp),
            .failed(reasons: [.durationDrift(actualSeconds: 60.6, expectedSeconds: 60.0)])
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
            PostSaveVerifier.verify(source: source, saved: sampleSaved(creationDate: baseDate.addingTimeInterval(2.0)), expectation: exp),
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

        // When preserveGPS == false and verifyCaption == false (e.g. iOS 17-26), stripped GPS & missing caption pass.
        let iOS17Exp = sampleExpectation(preserveGPS: false, verifyCaption: false)
        let strippedSaved = sampleSaved(location: nil, caption: nil)
        guard case .passed = PostSaveVerifier.verify(source: source, saved: strippedSaved, expectation: iOS17Exp) else {
            return XCTFail("Expected pass when preserveGPS and verifyCaption are disabled")
        }
    }

    func testBatchQueueStateMachineGuardsPersistenceAndRecovery() throws {
        var machine = BatchQueueStateMachine()
        machine.enqueue(originalAssetID: "a1", wasTrimmed: false, now: baseDate)
        machine.enqueue(originalAssetID: "a2", wasTrimmed: true, now: baseDate)
        machine.enqueue(originalAssetID: "a3", wasTrimmed: false, now: baseDate)
        machine.enqueue(originalAssetID: "a4", wasTrimmed: false, now: baseDate)
        machine.enqueue(originalAssetID: "a5", wasTrimmed: false, now: baseDate)

        // Direct transition to readyForDeletePrompt must always be rejected.
        XCTAssertThrowsError(
            try machine.transition(
                "a1",
                to: .readyForDeletePrompt(savedAssetID: "s1", originalAssetID: "a1", savedBytes: 100, wasTrimmed: false),
                now: baseDate
            )
        ) { error in
            XCTAssertEqual(error as? QueueTransitionError, .verificationRequired)
        }

        // a1: happy path through verification -> ready -> accepted.
        try machine.transition("a1", to: .encoding(progress: 0.4), now: baseDate)
        try machine.transition("a1", to: .savingToPhotos, now: baseDate)
        try machine.transition("a1", to: .verifyingSavedAsset(savedAssetID: "s1"), now: baseDate)
        try machine.applyVerification(
            for: "a1",
            savedAssetID: "s1",
            outcome: .passed(savedBytes: 80_000_000, defaultAction: .offerMoveToRecentlyDeleted, trimmedFootageWarning: nil),
            wasTrimmed: false,
            now: baseDate
        )
        try machine.markDeleteAccepted(for: "a1", now: baseDate)
        XCTAssertEqual(machine.items["a1"]?.state, .completed(savedBytes: 80_000_000, keptBoth: false))

        // a2: verification fails -> refused readyForDeletePrompt.
        try machine.transition("a2", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("a2", to: .savingToPhotos, now: baseDate)
        try machine.transition("a2", to: .verifyingSavedAsset(savedAssetID: "s2"), now: baseDate)
        try machine.applyVerification(
            for: "a2",
            savedAssetID: "s2",
            outcome: .failed(reasons: [.audioDropped(sourceAudioTracks: 1)]),
            wasTrimmed: true,
            now: baseDate
        )
        XCTAssertEqual(machine.items["a2"]?.state, .verificationFailed(savedAssetID: "s2", reasons: [.audioDropped(sourceAudioTracks: 1)]))

        // a3: delete declined.
        try machine.transition("a3", to: .encoding(progress: 0.8), now: baseDate)
        try machine.transition("a3", to: .savingToPhotos, now: baseDate)
        try machine.transition("a3", to: .verifyingSavedAsset(savedAssetID: "s3"), now: baseDate)
        try machine.applyVerification(
            for: "a3",
            savedAssetID: "s3",
            outcome: .passed(savedBytes: 10_000_000, defaultAction: .offerMoveToRecentlyDeleted, trimmedFootageWarning: nil),
            wasTrimmed: false,
            now: baseDate
        )
        try machine.markDeleteDeclined(for: "a3", now: baseDate)
        XCTAssertEqual(machine.items["a3"]?.state, .deleteDeclined(savedAssetID: "s3"))

        // a4: mid-encode -> recovers to interruptedForRestart -> can restart to queued.
        try machine.transition("a4", to: .encoding(progress: 0.5), now: baseDate)

        // a5: readyForDeletePrompt -> persists -> recovers to interruptedBetweenSaveAndDelete.
        try machine.transition("a5", to: .encoding(progress: 0.9), now: baseDate)
        try machine.transition("a5", to: .savingToPhotos, now: baseDate)
        try machine.transition("a5", to: .verifyingSavedAsset(savedAssetID: "s5"), now: baseDate)
        try machine.applyVerification(
            for: "a5",
            savedAssetID: "s5",
            outcome: .passed(savedBytes: 50_000_000, defaultAction: .offerMoveToRecentlyDeleted, trimmedFootageWarning: nil),
            wasTrimmed: false,
            now: baseDate
        )

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-queue-test-\(UUID().uuidString)")
            .appendingPathComponent("queue.json")
        defer { try? FileManager.default.removeItem(at: tmpURL.deletingLastPathComponent()) }

        let store = QueuePersistenceStore(fileURL: tmpURL)
        try store.save(machine)
        var reloaded = try store.load()
        XCTAssertEqual(reloaded, machine)

        let recoveredIDs = reloaded.recoverOnLaunch(now: baseDate.addingTimeInterval(60))
        XCTAssertEqual(recoveredIDs, ["a4", "a5"])
        XCTAssertEqual(reloaded.items["a4"]?.state, .interruptedForRestart)
        XCTAssertEqual(
            reloaded.items["a5"]?.state,
            .interruptedBetweenSaveAndDelete(savedAssetID: "s5", originalAssetID: "a5", savedBytes: 50_000_000, wasTrimmed: false)
        )

        try reloaded.restartInterrupted(for: "a4", now: baseDate.addingTimeInterval(61))
        XCTAssertEqual(reloaded.items["a4"]?.state, .queued)
    }

    func testBatchQueueSaveFailedAndVerifyingRecovery() throws {
        var machine = BatchQueueStateMachine()
        machine.enqueue(originalAssetID: "fail-1", wasTrimmed: false, now: baseDate)
        try machine.transition("fail-1", to: .encoding(progress: 0.2), now: baseDate)
        try machine.markSaveFailed(for: "fail-1", reason: "Disk full", now: baseDate)
        XCTAssertEqual(machine.items["fail-1"]?.state, .saveFailed(reason: "Disk full"))

        machine.enqueue(originalAssetID: "ver-1", wasTrimmed: true, now: baseDate)
        try machine.transition("ver-1", to: .encoding(progress: 1.0), now: baseDate)
        try machine.transition("ver-1", to: .savingToPhotos, now: baseDate)
        try machine.transition("ver-1", to: .verifyingSavedAsset(savedAssetID: "sv-1"), now: baseDate)
        let recovered = machine.recoverOnLaunch(now: baseDate.addingTimeInterval(5))
        XCTAssertEqual(recovered, ["ver-1"])
        XCTAssertEqual(
            machine.items["ver-1"]?.state,
            .interruptedBetweenSaveAndDelete(savedAssetID: "sv-1", originalAssetID: "ver-1", savedBytes: 0, wasTrimmed: true)
        )
    }

    func testSavingsLedgerMultiTBOverflowSafetyAndPersistence() throws {
        var ledger = SavingsLedger()
        ledger.addPending(5_000_000_000_000) // 5 TB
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

        // Saturation test near Int64.max (multi-exabyte boundary, never traps).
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
}
