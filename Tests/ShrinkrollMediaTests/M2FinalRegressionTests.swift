import Foundation
import XCTest
@testable import ShrinkrollCore
@testable import ShrinkrollMediaServices

final class M2FinalRegressionTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-m2final-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - C01: Revision Binding Across Network Download -> URL -> Probe

    func testC01DownloadAndProbeRejectRevisionDriftBetweenRequestURLAndProbe() {
        let revA = SafetyGuards.makeRevisionFingerprint(
            modificationDate: Date(timeIntervalSince1970: 1_767_000_000),
            pixelWidth: 3840,
            pixelHeight: 2160,
            durationSeconds: 120.0,
            resources: [AssetResourceSummary(typeRawValue: 2, uniformTypeIdentifier: "public.mpeg-4", dataSize: 120_000_000)]
        )
        let revB = SafetyGuards.makeRevisionFingerprint(
            modificationDate: Date(timeIntervalSince1970: 1_767_000_060),
            pixelWidth: 3840,
            pixelHeight: 2160,
            durationSeconds: 120.0,
            resources: [
                AssetResourceSummary(typeRawValue: 2, uniformTypeIdentifier: "public.mpeg-4", dataSize: 120_000_000),
                AssetResourceSummary(typeRawValue: 7, uniformTypeIdentifier: "com.apple.property-list", dataSize: 4096),
            ]
        )

        // 1. Stable download/resolution for revA returns revA.
        let resolvedA = SafetyGuards.validateResolvedRevision(
            expectedFingerprint: revA,
            fingerprintBefore: revA,
            fingerprintAfter: revA
        )
        XCTAssertEqual(resolvedA, revA)

        // 2. Asset edited from revA -> revB DURING iCloud download is rejected (even if expectedFingerprint was nil).
        XCTAssertNil(
            SafetyGuards.validateResolvedRevision(
                expectedFingerprint: nil,
                fingerprintBefore: revA,
                fingerprintAfter: revB
            )
        )
        XCTAssertNil(
            SafetyGuards.validateResolvedRevision(
                expectedFingerprint: revA,
                fingerprintBefore: revA,
                fingerprintAfter: revB
            )
        )

        // 3. Asset edited from revA -> revB BEFORE request starts is rejected.
        XCTAssertNil(
            SafetyGuards.validateResolvedRevision(
                expectedFingerprint: revA,
                fingerprintBefore: revB,
                fingerprintAfter: revB
            )
        )

        // 4. URL resolved at revA, then asset edited to revB BEFORE probe starts (stable as B during probe) -> REJECTED!
        XCTAssertFalse(
            SafetyGuards.validateProbedRevision(
                expectedFingerprint: revA,
                fingerprintBeforeProbe: revB,
                fingerprintAfterProbe: revB
            )
        )

        // 5. Asset edited from revA -> revB DURING probe -> REJECTED!
        XCTAssertFalse(
            SafetyGuards.validateProbedRevision(
                expectedFingerprint: revA,
                fingerprintBeforeProbe: revA,
                fingerprintAfterProbe: revB
            )
        )

        // 6. Empty expected fingerprint -> REJECTED!
        XCTAssertFalse(
            SafetyGuards.validateProbedRevision(
                expectedFingerprint: "",
                fingerprintBeforeProbe: revA,
                fingerprintAfterProbe: revA
            )
        )

        // 7. Stable revA across resolution AND probe -> ACCEPTED.
        XCTAssertTrue(
            SafetyGuards.validateProbedRevision(
                expectedFingerprint: revA,
                fingerprintBeforeProbe: revA,
                fingerprintAfterProbe: revA
            )
        )
    }

    // MARK: - C06 + R3-1: Trim Context Retains Policy & Paused Record Survives Cancel Until Enqueue

    func testC06AndR31TrimPolicyRetainsGPSFalseAndPausedRecordSurvivesCancelUntilReplacementEnqueues() throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let coord = Coordinate2D(latitude: 37.7749, longitude: -122.4194)
        let downloadedURL = tempDir.appendingPathComponent("downloaded-cloud-clip.mov")
        let downloadedVideo = VideoAssetItem(
            id: "cloud-400s",
            creationDate: now,
            durationSeconds: 400,
            pixelWidth: 1920,
            pixelHeight: 1080,
            knownByteSize: 80_000_000,
            isInCloud: false,
            isHDR: false,
            audioTrackCount: 1,
            videoTrackCount: 1,
            descriptor: MediaDescriptor(audioTrackCount: 1, isInCloud: false),
            location: coord,
            caption: nil,
            isFavorite: false,
            userAlbumIDs: [],
            hasVerifiedTrackCounts: true,
            modificationDate: now,
            sourceRevisionFingerprint: "v1|cloud-fp-A"
        )

        // Simulated user defaults changed to preserveGPS = true after the job was originally queued with preserveGPS = false.
        let currentDefaultPreserveGPS = true
        let currentDefaultCodec: VideoCodec = .h264
        let currentDefaultPreset: CompressionPreset = .balanced1080p

        let trimPolicy = TrimPolicyContext(
            assetID: downloadedVideo.id,
            preset: .chat10MB,
            codec: .hevc,
            preserveGPS: false,
            confirmedWarnings: [.inCloudRequiresDownload],
            resolvedLocalURL: downloadedURL,
            resolvedSourceFingerprint: "v1|cloud-fp-A",
            resolvedVideo: downloadedVideo,
            resumedQueueAssetID: "cloud-400s"
        )

        // Trim policy MUST retain original job's settings, independent of mutated defaults or an empty video list.
        XCTAssertNotEqual(trimPolicy.preserveGPS, currentDefaultPreserveGPS)
        XCTAssertFalse(trimPolicy.preserveGPS)
        XCTAssertNotEqual(trimPolicy.codec, currentDefaultCodec)
        XCTAssertEqual(trimPolicy.codec, .hevc)
        XCTAssertNotEqual(trimPolicy.preset, currentDefaultPreset)
        XCTAssertEqual(trimPolicy.preset, .chat10MB)
        XCTAssertEqual(trimPolicy.resolvedVideo?.id, "cloud-400s")
        XCTAssertEqual(trimPolicy.resolvedLocalURL, downloadedURL)
        XCTAssertEqual(trimPolicy.resolvedSourceFingerprint, "v1|cloud-fp-A")
        XCTAssertEqual(trimPolicy.resumedQueueAssetID, "cloud-400s")

        // Set up paused `.interruptedForRestart` record in the queue.
        var queue = BatchQueueStateMachine()
        let initialSource = try XCTUnwrap(downloadedVideo.makeSourceDescriptor())
        let pausedJob = CompressionJobSpec(
            preset: .chat10MB,
            codec: .hevc,
            source: initialSource,
            expectation: EncodeExpectation(trimRange: nil, targetCapBytes: CompressionPreset.chat10MB.targetCapBytes, preserveGPS: false)
        )
        XCTAssertEqual(queue.enqueue(job: pausedJob, now: now), .enqueued)
        try queue.transition("cloud-400s", to: .encoding(progress: 0), now: now)
        try queue.transition("cloud-400s", to: .interruptedForRestart, now: now)

        // Cancelling confirmation or trim never calls enqueueReplacingPausedIfNeeded -> paused record survives untouched.
        XCTAssertEqual(queue.items["cloud-400s"]?.state, .interruptedForRestart)
        XCTAssertEqual(queue.items["cloud-400s"]?.job.expectation.preserveGPS, false)

        // An invalid replacement job must NOT delete the paused record either.
        let invalidJob = CompressionJobSpec(
            preset: .chat10MB,
            codec: .hevc,
            source: SourceMediaDescriptor(
                assetID: "cloud-400s", kind: .video, originalBytes: 0,
                durationSeconds: 400, videoTrackCount: 1, audioTrackCount: 1,
                creationDate: now, location: nil, caption: nil
            ),
            expectation: EncodeExpectation(preserveGPS: false)
        )
        XCTAssertEqual(
            SafetyGuards.enqueueReplacingPausedIfNeeded(
                queue: &queue,
                job: invalidJob,
                replacingPausedID: trimPolicy.resumedQueueAssetID,
                now: now
            ),
            .rejectedInvalidJob
        )
        XCTAssertEqual(queue.items["cloud-400s"]?.state, .interruptedForRestart)

        // Confirming the trimmed clip builds a valid replacement job with preserveGPS: false and replaces paused record atomically at enqueue.
        let trimRange = try XCTUnwrap(TrimRange(startSeconds: 0, endSeconds: 300, sourceDuration: 400))
        let replacementJob = CompressionJobSpec(
            preset: trimPolicy.preset,
            codec: trimPolicy.codec,
            source: initialSource,
            expectation: EncodeExpectation(
                trimRange: trimRange,
                targetCapBytes: trimPolicy.preset.targetCapBytes,
                preserveGPS: trimPolicy.preserveGPS
            )
        )
        let enqResult = SafetyGuards.enqueueReplacingPausedIfNeeded(
            queue: &queue,
            job: replacementJob,
            replacingPausedID: trimPolicy.resumedQueueAssetID,
            now: now
        )
        XCTAssertEqual(enqResult, .enqueued)
        XCTAssertEqual(queue.items["cloud-400s"]?.state, .queued)
        XCTAssertEqual(queue.items["cloud-400s"]?.job.expectation.preserveGPS, false)
        XCTAssertEqual(queue.items["cloud-400s"]?.job.expectation.trimRange, trimRange)
        XCTAssertEqual(queue.items["cloud-400s"]?.job.codec, .hevc)
        XCTAssertEqual(queue.items["cloud-400s"]?.job.preset, .chat10MB)
    }

    // MARK: - C07: Two-Launch Recovery Preservation & Durable-First Decision Retirement

    func testC07TwoLaunchRecoveryPreservesUnpairedJournalAndDecisionRetiresOnlyAfterDurableQueueSave() throws {
        // Part A: Two consecutive launches after corrupt queue + healthy journal.
        let dir = tempDir.appendingPathComponent("two-launch", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let queueURL = dir.appendingPathComponent("shrinkroll-queue.json")
        let journalURL = dir.appendingPathComponent("shrinkroll-placeholders.json")
        try Data("{not valid json!!!".utf8).write(to: queueURL, options: .atomic)

        let journal = PlaceholderJournalStore(fileURL: journalURL)
        let preservedEntry = PendingSaveJournalEntry(
            attemptID: UUID(),
            originalAssetID: "orig-survivor",
            placeholderAssetID: "ph-survivor"
        )
        try journal.record(preservedEntry)

        let queueStore = QueuePersistenceStore(fileURL: queueURL)

        // Launch 1: corrupt queue backed up & removed; 1 unpaired journal entry returned & kept on disk.
        let launch1 = SafetyGuards.loadQueueWithJournalRecovery(
            queueStore: queueStore,
            journal: journal,
            supportDir: dir
        )
        XCTAssertTrue(launch1.queueLoadFailed)
        XCTAssertEqual(launch1.unpairedJournalEntries, [preservedEntry])
        XCTAssertEqual(try journal.loadAll(), [preservedEntry])
        XCTAssertFalse(FileManager.default.fileExists(atPath: queueURL.path))

        // Launch 2: queue file is now absent (loads empty); unpaired journal entry MUST STILL be preserved!
        let launch2 = SafetyGuards.loadQueueWithJournalRecovery(
            queueStore: queueStore,
            journal: journal,
            supportDir: dir
        )
        XCTAssertFalse(launch2.queueLoadFailed)
        XCTAssertEqual(launch2.unpairedJournalEntries, [preservedEntry], "Second launch must preserve unpaired recovery entry")
        XCTAssertEqual(try journal.loadAll(), [preservedEntry], "On-disk journal count must remain 1 across relaunches")

        // Launch 3: remains durable indefinitely until explicitly resolved.
        let launch3 = SafetyGuards.loadQueueWithJournalRecovery(
            queueStore: queueStore,
            journal: journal,
            supportDir: dir
        )
        XCTAssertEqual(launch3.unpairedJournalEntries, [preservedEntry])
        XCTAssertEqual(try journal.loadAll().count, 1)

        // Part B: Failed decision persistence leaves journal entry intact; succeeding persistence retires exact attemptID.
        let dirB = tempDir.appendingPathComponent("decision-order", isDirectory: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        let blockedQueueURL = dirB.appendingPathComponent("blocked-queue-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: blockedQueueURL, withIntermediateDirectories: true)
        let validQueueURL = dirB.appendingPathComponent("valid-queue.json")
        let decisionJournalURL = dirB.appendingPathComponent("shrinkroll-placeholders.json")
        let decisionJournal = PlaceholderJournalStore(fileURL: decisionJournalURL)

        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let targetAttempt = UUID()
        let otherAttempt = UUID()
        let targetEntry = PendingSaveJournalEntry(attemptID: targetAttempt, originalAssetID: "asset-1", placeholderAssetID: "saved-1")
        let otherEntry = PendingSaveJournalEntry(attemptID: otherAttempt, originalAssetID: "asset-2", placeholderAssetID: "saved-2")
        try decisionJournal.record(targetEntry)
        try decisionJournal.record(otherEntry)

        var queueB = BatchQueueStateMachine()
        let jobB = CompressionJobSpec(
            preset: .balanced1080p,
            codec: .hevc,
            source: SourceMediaDescriptor(
                assetID: "asset-1", kind: .photo, originalBytes: 5_000_000,
                durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                creationDate: now, location: nil, caption: nil, sourceRevisionFingerprint: "v1|fp1"
            ),
            expectation: EncodeExpectation()
        )
        queueB.enqueue(job: jobB, now: now)
        try queueB.transition("asset-1", to: .encoding(progress: 1.0), now: now)
        try queueB.setActiveAttemptID(targetAttempt, for: "asset-1", now: now)
        try queueB.transition("asset-1", to: .savingToPhotos(placeholderAssetID: "saved-1"), now: now)
        try queueB.transition("asset-1", to: .verifyingSavedAsset(savedAssetID: "saved-1"), now: now)
        let savedDesc = SavedAssetDescriptor(
            assetID: "saved-1", existsLocally: true, isPlayableOrDecodable: true,
            outputBytes: 1_500_000, durationSeconds: nil, videoTrackCount: 0, playableAudioTrackCount: 0,
            creationDate: now, location: nil, caption: nil
        )
        _ = try queueB.verifyAndAdvance(for: "asset-1", saved: savedDesc, now: now)
        let capturedAttempt = queueB.items["asset-1"]?.activeAttemptID
        XCTAssertEqual(capturedAttempt, targetAttempt)
        try queueB.markKeepBoth(for: "asset-1", now: now)
        XCTAssertNil(queueB.items["asset-1"]?.activeAttemptID, "Core markKeepBoth clears activeAttemptID, so caller must capture before transition")

        // 1. Persisting to unwritable destination (directory path) throws and MUST NOT touch the journal!
        XCTAssertThrowsError(
            try SafetyGuards.persistQueueThenRetireJournal(
                queue: queueB,
                queueStore: QueuePersistenceStore(fileURL: blockedQueueURL),
                journal: decisionJournal,
                originalAssetID: "asset-1",
                attemptID: capturedAttempt
            )
        )
        XCTAssertEqual(try decisionJournal.loadAll(), [targetEntry, otherEntry], "Journal must remain untouched when queue write fails")

        // 2. Persisting to valid queue store succeeds and retires ONLY the exact captured attemptID.
        try SafetyGuards.persistQueueThenRetireJournal(
            queue: queueB,
            queueStore: QueuePersistenceStore(fileURL: validQueueURL),
            journal: decisionJournal,
            originalAssetID: "asset-1",
            attemptID: capturedAttempt
        )
        XCTAssertEqual(try decisionJournal.loadAll(), [otherEntry], "Only the exact resolved attemptID should be retired after durable queue save")
    }

    // MARK: - C17: Edited Media While Confirmation Sheet Is Open Triggers Re-Confirmation

    func testC17EditedAssetAfterConfirmationTriggersReconfirmationInsteadOfBypassingConsent() {
        // User confirmed iCloud download for unedited photo A (fp-A).
        let confirmed: Set<MediaWarning> = [.inCloudRequiresDownload]

        // Before Continue resolves, photo A is edited into photo B (fp-B, isEdited == true).
        let editedDescriptor = MediaDescriptor(
            isEdited: true,
            isInCloud: true,
            isOnCellular: false
        )
        let result = SafetyGuards.evaluatePostConfirmationEligibility(
            descriptor: editedDescriptor,
            codec: .hevc,
            allowNetwork: true,
            confirmedWarnings: confirmed,
            reviewedRevisionFingerprint: "v1|photo-A",
            currentRevisionFingerprint: "v1|photo-B"
        )
        guard case let .requiresReconfirmation(warnings, revisionChanged) = result else {
            XCTFail("Expected .requiresReconfirmation, got \(result)")
            return
        }
        XCTAssertTrue(revisionChanged)
        XCTAssertTrue(warnings.contains(.editedOriginalWillBeReplaced))

        // If photo B became ineligible (e.g., hidden or Live Photo), it must abort without encoding.
        let hiddenDescriptor = MediaDescriptor(isHidden: true, isEdited: true)
        let ineligibleResult = SafetyGuards.evaluatePostConfirmationEligibility(
            descriptor: hiddenDescriptor,
            codec: .hevc,
            allowNetwork: true,
            confirmedWarnings: confirmed,
            reviewedRevisionFingerprint: "v1|photo-A",
            currentRevisionFingerprint: "v1|photo-B"
        )
        if case .ineligible = ineligibleResult {
            // Expected
        } else {
            XCTFail("Expected .ineligible, got \(ineligibleResult)")
        }

        // Once user confirms the updated sheet bound to fp-B with [.editedOriginalWillBeReplaced, .inCloudRequiresDownload], it proceeds.
        let proceedResult = SafetyGuards.evaluatePostConfirmationEligibility(
            descriptor: editedDescriptor,
            codec: .hevc,
            allowNetwork: true,
            confirmedWarnings: [.editedOriginalWillBeReplaced, .inCloudRequiresDownload],
            reviewedRevisionFingerprint: "v1|photo-B",
            currentRevisionFingerprint: "v1|photo-B"
        )
        XCTAssertEqual(proceedResult, .proceed)
    }

    // MARK: - C15: Delayed Comparison Action After Purge Cannot Repopulate or Reuse Stale Cache

    func testC15DelayedComparisonAfterGenerationAdvanceAndPurgeCannotRepopulateOrReuseCache() {
        // Simulate inspection cache + generation map purged when library generation advanced from 1 -> 2.
        var lastInspectionBySavedID: [String: SavedAssetInspection] = [:]
        var lastInspectionGenerationBySavedID: [String: UInt64] = [:]

        let capturedGen: UInt64 = 1
        var currentGen: UInt64 = 1
        let savedID = "saved-1"
        let origID = "orig-1"
        let inspection = SavedAssetInspection(
            descriptor: SavedAssetDescriptor(
                assetID: savedID, existsLocally: true, isPlayableOrDecodable: true,
                outputBytes: 1_200_000, durationSeconds: nil, videoTrackCount: 0, playableAudioTrackCount: 0,
                creationDate: Date(timeIntervalSince1970: 1_767_000_000),
                location: Coordinate2D(latitude: 37.7749, longitude: -122.4194),
                caption: "Sensitive caption"
            ),
            favoriteMatched: true,
            albumsMatched: true,
            colorPreserved: nil
        )

        // Advance generation, purge cache, and deny both asset lookups before delayed comparison finishes.
        currentGen = 2
        lastInspectionBySavedID.removeAll()
        lastInspectionGenerationBySavedID.removeAll()

        if SafetyGuards.canPublishInspection(
            capturedGeneration: capturedGen,
            currentGeneration: currentGen,
            originalExists: false,
            savedExists: false
        ) {
            lastInspectionBySavedID[savedID] = inspection
            lastInspectionGenerationBySavedID[savedID] = capturedGen
        }

        // Cache MUST remain empty (no early write before async access check).
        XCTAssertTrue(lastInspectionBySavedID.isEmpty)
        XCTAssertTrue(lastInspectionGenerationBySavedID.isEmpty)

        // Even if a stale entry existed from gen 1, returnToVerification MUST reject reuse on gen 2 or missing IDs.
        XCTAssertFalse(
            SafetyGuards.canReuseCachedInspection(
                cachedGeneration: 1,
                currentGeneration: 2,
                originalAssetID: origID,
                savedAssetID: savedID,
                validLibraryAssetIDs: [origID, savedID]
            )
        )
        XCTAssertFalse(
            SafetyGuards.canReuseCachedInspection(
                cachedGeneration: 2,
                currentGeneration: 2,
                originalAssetID: origID,
                savedAssetID: savedID,
                validLibraryAssetIDs: [origID]
            )
        )
        XCTAssertTrue(
            SafetyGuards.canReuseCachedInspection(
                cachedGeneration: 2,
                currentGeneration: 2,
                originalAssetID: origID,
                savedAssetID: savedID,
                validLibraryAssetIDs: [origID, savedID]
            )
        )

        // C15 (R2): Delayed comparison carrying capturedGeneration=1 invoked AFTER library advances to gen=2
        // WITH BOTH IDs STILL VISIBLE must be rejected and must NOT write gen=2 to the inspection cache!
        func simulateDelayedComparison(capturedGen: UInt64, currentGen: UInt64, origExists: Bool, savedExists: Bool) -> Bool {
            guard capturedGen == currentGen else { return false }
            guard SafetyGuards.canPublishInspection(
                capturedGeneration: capturedGen,
                currentGeneration: currentGen,
                originalExists: origExists,
                savedExists: savedExists
            ) else { return false }
            lastInspectionBySavedID[savedID] = inspection
            lastInspectionGenerationBySavedID[savedID] = capturedGen
            return true
        }

        XCTAssertFalse(
            simulateDelayedComparison(capturedGen: 1, currentGen: 2, origExists: true, savedExists: true)
        )
        XCTAssertFalse(
            SafetyGuards.canPublishInspection(
                capturedGeneration: 1,
                currentGeneration: 2,
                originalExists: true,
                savedExists: true
            )
        )
        XCTAssertNil(lastInspectionBySavedID[savedID], "Delayed gen-1 comparison must not populate cache after gen advanced to 2")
        XCTAssertNil(lastInspectionGenerationBySavedID[savedID], "Delayed gen-1 comparison must never stamp gen-2 onto stale inspection")
    }

    // MARK: - C07 (R2): Same-Original Retry B Never Erases Unresolved Attempt A

    func testC07SameOriginalRetryBFailureAndRecordingAndNilAttemptNeverRetireUnresolvedAttemptA() throws {
        let dir = tempDir.appendingPathComponent("c07-same-orig-two-attempts", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let queueURL = dir.appendingPathComponent("shrinkroll-queue.json")
        let journalURL = dir.appendingPathComponent("shrinkroll-placeholders.json")
        let queueStore = QueuePersistenceStore(fileURL: queueURL)
        let journal = PlaceholderJournalStore(fileURL: journalURL)
        let now = Date(timeIntervalSince1970: 1_767_000_000)

        let attemptA = UUID()
        let attemptB = UUID()
        let entryA = PendingSaveJournalEntry(attemptID: attemptA, originalAssetID: "orig-same", placeholderAssetID: "ph-A")
        let entryB = PendingSaveJournalEntry(attemptID: attemptB, originalAssetID: "orig-same", placeholderAssetID: "ph-B")

        // Corrupt queue + healthy journal with attempt A.
        try Data("{corrupt".utf8).write(to: queueURL, options: .atomic)
        try journal.record(entryA)

        // Launch 1 & Launch 2 preserve attempt A on disk and in unpairedJournalEntries.
        let launch1 = SafetyGuards.loadQueueWithJournalRecovery(queueStore: queueStore, journal: journal, supportDir: dir, now: now)
        XCTAssertTrue(launch1.queueLoadFailed)
        XCTAssertEqual(launch1.unpairedJournalEntries, [entryA])
        let launch2 = SafetyGuards.loadQueueWithJournalRecovery(queueStore: queueStore, journal: journal, supportDir: dir, now: now)
        XCTAssertEqual(launch2.unpairedJournalEntries, [entryA])
        XCTAssertEqual(try journal.loadAll(), [entryA])

        // 1. Recording attempt B for the SAME originalAssetID MUST preserve attempt A on disk!
        try journal.record(entryB)
        XCTAssertEqual(try journal.loadAll(), [entryA, entryB])
        try journal.remove(attemptID: attemptB)
        XCTAssertEqual(try journal.loadAll(), [entryA])

        // 2. Queue retry B on the same original, fail retry B before import with its own UUID -> persist queue ->
        //    Launch 3 MUST STILL preserve attempt A on disk and in unpairedJournalEntries!
        var queue = launch2.queue
        let jobSame = CompressionJobSpec(
            preset: .balanced1080p,
            codec: .hevc,
            source: SourceMediaDescriptor(
                assetID: "orig-same", kind: .photo, originalBytes: 6_000_000,
                durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                creationDate: now, location: nil, caption: nil, sourceRevisionFingerprint: "v1|fp-same"
            ),
            expectation: EncodeExpectation()
        )
        XCTAssertEqual(queue.enqueue(job: jobSame, now: now), .enqueued)
        try queue.setActiveAttemptID(attemptB, for: "orig-same", now: now)
        try queue.markSaveFailed(for: "orig-same", reason: "Retry B failed before import", now: now)
        XCTAssertEqual(queue.items["orig-same"]?.lastResolvedAttemptID, attemptB)

        // Calling persistQueueThenRetireJournal with attemptID: nil MUST skip retirement and preserve attempt A!
        try SafetyGuards.persistQueueThenRetireJournal(
            queue: queue,
            queueStore: queueStore,
            journal: journal,
            originalAssetID: "orig-same",
            attemptID: nil
        )
        XCTAssertEqual(try journal.loadAll(), [entryA], "nil attemptID must never retire attempt A by originalAssetID")

        // Calling persistQueueThenRetireJournal with attemptB also preserves attempt A.
        try SafetyGuards.persistQueueThenRetireJournal(
            queue: queue,
            queueStore: queueStore,
            journal: journal,
            originalAssetID: "orig-same",
            attemptID: attemptB
        )
        XCTAssertEqual(try journal.loadAll(), [entryA])

        // Launch 3: queue has terminal retry B (lastResolvedAttemptID == attemptB != attemptA) -> attempt A MUST survive!
        let launch3 = SafetyGuards.loadQueueWithJournalRecovery(queueStore: queueStore, journal: journal, supportDir: dir, now: now)
        XCTAssertEqual(launch3.unpairedJournalEntries, [entryA], "Launch 3 must keep attempt A unpaired when only retry B resolved")
        XCTAssertEqual(try journal.loadAll(), [entryA], "Launch 3 must keep attempt A on disk")

        // 3. ONLY resolving attempt A itself (lastResolvedAttemptID == attemptA) retires attempt A on relaunch.
        var queueResolveA = launch3.queue
        XCTAssertEqual(queueResolveA.enqueue(job: jobSame, now: now), .reEnqueued)
        try queueResolveA.setActiveAttemptID(attemptA, for: "orig-same", now: now)
        try queueResolveA.markSaveFailed(for: "orig-same", reason: "Attempt A explicitly resolved", now: now)
        XCTAssertEqual(queueResolveA.items["orig-same"]?.lastResolvedAttemptID, attemptA)
        try queueStore.save(queueResolveA)

        let launch4 = SafetyGuards.loadQueueWithJournalRecovery(queueStore: queueStore, journal: journal, supportDir: dir, now: now)
        XCTAssertEqual(launch4.unpairedJournalEntries, [])
        XCTAssertEqual(try journal.loadAll(), [], "Only matching lastResolvedAttemptID == attemptA may retire attempt A")
    }

    // MARK: - C11 (R2): Unclassified/Unreadable HDR Output Never Displays As Confirmed SDR

    func testC11UnclassifiedHDROutputShowsUnverifiedAndConfirmedSDRShowsSDR() {
        // 1. Known HDR source ("HLG") with unclassified HDR output (isHDR=true, transfer=nil) -> unverified!
        let unclassifiedEval = SafetyGuards.evaluateHDRColorPreservation(
            expectedHDR: true,
            expectedHDRTransfer: "HLG",
            hasReadableColorFormat: true,
            probeIsHDR: true,
            probeHDRTransfer: nil
        )
        XCTAssertNil(unclassifiedEval.colorPreserved)
        XCTAssertNil(unclassifiedEval.outputIsHDR)

        // Even if caller directly passes outputIsHDR=true, outputHDRTransfer=nil -> BOTH views show "HDR Transfer Unverified".
        let unclassifiedInfo = SafetyGuards.hdrDisplayInfo(
            colorPreserved: nil,
            outputIsHDR: true,
            outputHDRTransfer: nil,
            sourceHDRTransfer: "HLG",
            expectedHDR: true
        )
        XCTAssertEqual(unclassifiedInfo?.previewBadge, "HDR Transfer Unverified")
        XCTAssertEqual(unclassifiedInfo?.verificationRow, "HDR Transfer Unverified")
        XCTAssertEqual(
            SafetyGuards.hdrBadgeLabel(
                colorPreserved: nil,
                outputIsHDR: true,
                outputHDRTransfer: nil,
                sourceHDRTransfer: "HLG",
                expectedHDR: true
            ),
            "HDR Transfer Unverified"
        )

        // Unreadable color format (hasReadableColorFormat=false) -> unverified, NEVER SDR!
        let unreadableEval = SafetyGuards.evaluateHDRColorPreservation(
            expectedHDR: true,
            expectedHDRTransfer: "HLG",
            hasReadableColorFormat: false,
            probeIsHDR: false,
            probeHDRTransfer: nil
        )
        XCTAssertNil(unreadableEval.colorPreserved)
        XCTAssertNil(unreadableEval.outputIsHDR)
        let unreadableInfo = SafetyGuards.hdrDisplayInfo(
            colorPreserved: unreadableEval.colorPreserved,
            outputIsHDR: unreadableEval.outputIsHDR,
            outputHDRTransfer: nil,
            sourceHDRTransfer: "HLG",
            expectedHDR: true
        )
        XCTAssertEqual(unreadableInfo?.previewBadge, "HDR Transfer Unverified")
        XCTAssertEqual(unreadableInfo?.verificationRow, "HDR Transfer Unverified")

        // 2. Confirmed SDR output (hasReadableColorFormat=true, probeIsHDR=false) -> SDR Output & HLG -> SDR!
        let confirmedSDREval = SafetyGuards.evaluateHDRColorPreservation(
            expectedHDR: true,
            expectedHDRTransfer: "HLG",
            hasReadableColorFormat: true,
            probeIsHDR: false,
            probeHDRTransfer: nil
        )
        XCTAssertEqual(confirmedSDREval.colorPreserved, false)
        XCTAssertEqual(confirmedSDREval.outputIsHDR, false)
        let confirmedSDRInfo = SafetyGuards.hdrDisplayInfo(
            colorPreserved: confirmedSDREval.colorPreserved,
            outputIsHDR: confirmedSDREval.outputIsHDR,
            outputHDRTransfer: nil,
            sourceHDRTransfer: "HLG",
            expectedHDR: true
        )
        XCTAssertEqual(confirmedSDRInfo?.previewBadge, "SDR Output")
        XCTAssertEqual(confirmedSDRInfo?.verificationRow, "HDR Transfer Changed (HLG → SDR)")

        // 3. Recognized transfer change (HLG -> PQ) and preserved HDR (HLG -> HLG).
        let changedEval = SafetyGuards.evaluateHDRColorPreservation(
            expectedHDR: true,
            expectedHDRTransfer: "HLG",
            hasReadableColorFormat: true,
            probeIsHDR: true,
            probeHDRTransfer: "PQ"
        )
        XCTAssertEqual(changedEval.colorPreserved, false)
        XCTAssertEqual(changedEval.outputIsHDR, true)
        let changedInfo = SafetyGuards.hdrDisplayInfo(
            colorPreserved: changedEval.colorPreserved,
            outputIsHDR: changedEval.outputIsHDR,
            outputHDRTransfer: "PQ",
            sourceHDRTransfer: "HLG",
            expectedHDR: true
        )
        XCTAssertEqual(changedInfo?.previewBadge, "HDR Transfer Changed (PQ)")
        XCTAssertEqual(changedInfo?.verificationRow, "HDR Transfer Changed (HLG → PQ)")

        let preservedEval = SafetyGuards.evaluateHDRColorPreservation(
            expectedHDR: true,
            expectedHDRTransfer: "HLG",
            hasReadableColorFormat: true,
            probeIsHDR: true,
            probeHDRTransfer: "HLG"
        )
        XCTAssertEqual(preservedEval.colorPreserved, true)
        XCTAssertEqual(preservedEval.outputIsHDR, true)
        let preservedInfo = SafetyGuards.hdrDisplayInfo(
            colorPreserved: preservedEval.colorPreserved,
            outputIsHDR: preservedEval.outputIsHDR,
            outputHDRTransfer: "HLG",
            sourceHDRTransfer: "HLG",
            expectedHDR: true
        )
        XCTAssertEqual(preservedInfo?.previewBadge, "HDR Preserved")
        XCTAssertEqual(preservedInfo?.verificationRow, "HDR Color Preserved (HLG)")
    }

    // MARK: - R3-1 (R2): Cap/Trim Check After All Warnings AND On Local Resume

    func testR31CapCheckTriggersTrimAfterTwoAudioTrackWarningAndOnLocalResume() throws {
        // Case 1: 400s Chat 10 MB video with 2 audio tracks AFTER multi-track warning confirmation.
        // Clip is now local and has verified tracks, trimRange is nil -> MUST require trim (343s max) before encoding!
        let postWarningCap = SafetyGuards.evaluateCapRequirement(
            preset: .chat10MB,
            knownByteSize: 80_000_000,
            durationSeconds: 400,
            hasAudio: true,
            trimRange: nil
        )
        guard case let .requiresTrim(maxDur1, capBytes1) = postWarningCap else {
            return XCTFail("Expected .requiresTrim after 2-audio-track warning continuation, got \(postWarningCap)")
        }
        XCTAssertEqual(maxDur1, 343, accuracy: 1.0)
        XCTAssertEqual(capBytes1, 10_000_000)

        // Once user trims to 0..300s, cap requirement proceeds cleanly.
        let trimRange = try XCTUnwrap(TrimRange(startSeconds: 0, endSeconds: 300, sourceDuration: 400))
        XCTAssertEqual(
            SafetyGuards.evaluateCapRequirement(
                preset: .chat10MB,
                knownByteSize: 80_000_000,
                durationSeconds: 400,
                hasAudio: true,
                trimRange: trimRange
            ),
            .proceed
        )

        // Case 2: Local resume after cancelled one-track trim -> queued record has trimRange == nil and 400s duration.
        // Before executeVideoJob, evaluateCapRequirement MUST return .requiresTrim so record pauses back to .interruptedForRestart.
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        var queue = BatchQueueStateMachine()
        let source = SourceMediaDescriptor(
            assetID: "local-resume-400s",
            kind: .video,
            originalBytes: 80_000_000,
            durationSeconds: 400,
            videoTrackCount: 1,
            audioTrackCount: 1,
            creationDate: now,
            location: nil,
            caption: nil,
            sourceRevisionFingerprint: "v1|local-400s"
        )
        let queuedJob = CompressionJobSpec(
            preset: .chat10MB,
            codec: .hevc,
            source: source,
            expectation: EncodeExpectation(trimRange: nil, targetCapBytes: CompressionPreset.chat10MB.targetCapBytes, preserveGPS: false)
        )
        XCTAssertEqual(queue.enqueue(job: queuedJob, now: now), .enqueued)
        try queue.transition("local-resume-400s", to: .encoding(progress: 0), now: now)
        try queue.transition("local-resume-400s", to: .interruptedForRestart, now: now)

        // User taps Resume -> restarts to .queued; runQueuedRecord evaluates cap before executing encoder.
        try queue.restartInterrupted(for: "local-resume-400s", now: now)
        let record = try XCTUnwrap(queue.items["local-resume-400s"])
        let resumeCap = SafetyGuards.evaluateCapRequirement(
            preset: record.job.preset,
            knownByteSize: record.job.source.originalBytes,
            durationSeconds: record.job.source.durationSeconds ?? 0,
            hasAudio: record.job.source.audioTrackCount > 0,
            trimRange: record.job.expectation.trimRange
        )
        guard case let .requiresTrim(maxDur2, capBytes2) = resumeCap else {
            return XCTFail("Expected .requiresTrim on local resume after cancelled trim, got \(resumeCap)")
        }
        XCTAssertEqual(maxDur2, 343, accuracy: 1.0)
        XCTAssertEqual(capBytes2, 10_000_000)

        // Pausing back to .interruptedForRestart preserves queued job settings (preserveGPS=false, codec=.hevc, preset=.chat10MB).
        try queue.transition(record.id, to: .encoding(progress: 0), now: now)
        try queue.transition(record.id, to: .interruptedForRestart, now: now)
        XCTAssertEqual(queue.items[record.id]?.state, .interruptedForRestart)
        XCTAssertEqual(queue.items[record.id]?.job.expectation.preserveGPS, false)
        XCTAssertEqual(queue.items[record.id]?.job.codec, .hevc)
        XCTAssertEqual(queue.items[record.id]?.job.preset, .chat10MB)

        // Already-within-cap clip returns .alreadyWithinCap.
        XCTAssertEqual(
            SafetyGuards.evaluateCapRequirement(
                preset: .chat10MB,
                knownByteSize: 8_000_000,
                durationSeconds: 400,
                hasAudio: true,
                trimRange: nil
            ),
            .alreadyWithinCap
        )
    }
}
