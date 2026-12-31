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

    // MARK: - Phase 3 R1: Critical Trimmed-Delete Gate, Keep This One Reparenting (FU-008), & Take C Contrast

    func testPhase3TrimmedDeleteRequiresSecondExplicitConfirmationFailClosed() throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let source = SourceMediaDescriptor(
            assetID: "orig-trim-1",
            kind: .video,
            originalBytes: 120_000_000,
            durationSeconds: 180.0,
            videoTrackCount: 1,
            audioTrackCount: 1,
            creationDate: now,
            location: nil,
            caption: nil,
            sourceRevisionFingerprint: "v1|orig-trim-1"
        )
        let trim = try XCTUnwrap(TrimRange(startSeconds: 0, endSeconds: 45, sourceDuration: 180.0))
        let trimmedSaved = SavedAssetDescriptor(
            assetID: "saved-trim-1",
            existsLocally: true,
            isPlayableOrDecodable: true,
            outputBytes: 9_200_000,
            durationSeconds: 45.0,
            videoTrackCount: 1,
            playableAudioTrackCount: 1,
            creationDate: now,
            location: nil,
            caption: nil
        )
        let trimmedOutcome = PostSaveVerifier.verify(
            source: source,
            saved: trimmedSaved,
            expectation: EncodeExpectation(trimRange: trim, targetCapBytes: 10_000_000, preserveGPS: true, verifyCaption: false)
        )
        guard case let .passed(trimmedReceipt) = trimmedOutcome else {
            return XCTFail("Expected trimmed receipt to pass verification")
        }
        XCTAssertTrue(trimmedReceipt.wasTrimmed)
        XCTAssertEqual(trimmedReceipt.defaultAction, .keepBoth)

        // Fail closed until second Critical-tier confirmation is explicitly granted!
        XCTAssertEqual(
            SafetyGuards.evaluateVerifiedDeleteApproval(receipt: trimmedReceipt, trimmedDeleteConfirmed: false),
            .requiresSecondTrimmedConfirmation(warningMessage: PostSaveVerifier.trimmedWarningMessage)
        )
        XCTAssertEqual(
            SafetyGuards.evaluateVerifiedDeleteApproval(receipt: trimmedReceipt, trimmedDeleteConfirmed: true),
            .proceedWithDelete
        )

        // Untrimmed receipt does not require trimmed second dialog.
        let fullSaved = SavedAssetDescriptor(
            assetID: "saved-full-1",
            existsLocally: true,
            isPlayableOrDecodable: true,
            outputBytes: 22_000_000,
            durationSeconds: 180.0,
            videoTrackCount: 1,
            playableAudioTrackCount: 1,
            creationDate: now,
            location: nil,
            caption: nil
        )
        guard case let .passed(fullReceipt) = PostSaveVerifier.verify(
            source: source,
            saved: fullSaved,
            expectation: EncodeExpectation(trimRange: nil, targetCapBytes: 25_000_000, preserveGPS: true, verifyCaption: false)
        ) else {
            return XCTFail("Expected full receipt to pass verification")
        }
        XCTAssertFalse(fullReceipt.wasTrimmed)
        XCTAssertEqual(
            SafetyGuards.evaluateVerifiedDeleteApproval(receipt: fullReceipt, trimmedDeleteConfirmed: false),
            .proceedWithDelete
        )
    }

    func testPhase3KeepThisOneSwapsKeeperUnqueuesNewKeeperAndReparentsRemainingDuplicates() {
        func makePhoto(_ id: String, bytes: Int64) -> PhotoAssetItem {
            PhotoAssetItem(
                id: id,
                monthKey: "2026-12",
                creationDate: Date(timeIntervalSince1970: 1_767_000_000),
                pixelWidth: 4032,
                pixelHeight: 3024,
                knownByteSize: bytes,
                isInCloud: false,
                isScreenshot: false,
                descriptor: MediaDescriptor(),
                location: nil,
                caption: nil,
                isFavorite: false,
                userAlbumIDs: []
            )
        }

        let photoK = makePhoto("K", bytes: 8_000_000)
        let photoA = makePhoto("A", bytes: 7_500_000)
        let photoB = makePhoto("B", bytes: 7_200_000)
        let initialGroup = SimilarPhotoGroup(keeperID: "K", duplicateIDs: ["A", "B"], items: [photoK, photoA, photoB])

        var triage = SwipeTriageModel(items: [
            TriageItem(id: "K", monthKey: "2026-12", byteSize: 8_000_000, isScreenshot: false),
            TriageItem(id: "A", monthKey: "2026-12", byteSize: 7_500_000, isScreenshot: false),
            TriageItem(id: "B", monthKey: "2026-12", byteSize: 7_200_000, isScreenshot: false),
        ])

        // Step 1: Queue duplicates A and B with initial keeper K.
        _ = triage.perform(.queueForRecentlyDeleted, for: "A")
        _ = triage.perform(.queueForRecentlyDeleted, for: "B")
        let initialDeps = SafetyGuards.recordDuplicateDependencies(
            duplicateIDs: ["A", "B"],
            keeperID: "K",
            existing: [:]
        )
        XCTAssertEqual(triage.queuedAssetIDs, ["A", "B"])
        XCTAssertEqual(initialDeps, ["A": "K", "B": "K"])

        // Step 2: Tap "Keep This One" on A.
        let swap = SafetyGuards.applyKeeperSwap(
            in: initialGroup,
            newKeeperID: "A",
            triageModel: triage,
            bulkDuplicateKeeperByID: initialDeps
        )
        XCTAssertTrue(swap.didSwap)
        XCTAssertEqual(swap.updatedGroup.keeperID, "A")
        XCTAssertEqual(swap.updatedGroup.duplicateIDs, ["K", "B"])

        // Invariant 1: New keeper A MUST be unqueued!
        XCTAssertNil(swap.updatedTriageModel.decisions["A"])
        XCTAssertEqual(swap.updatedTriageModel.queuedAssetIDs, ["B"])

        // Invariant 2: A's old duplicate dependency link MUST be removed, and remaining queued duplicate B MUST reparent to A!
        XCTAssertNil(swap.updatedDuplicateDependencies["A"])
        XCTAssertEqual(swap.updatedDuplicateDependencies, ["B": "A"])

        // Invariant 3: `requiredSurvivingIDsForTriageCommit` MUST protect A (both with visible groups and if groups were cleared)!
        let validIDs: Set<String> = ["K", "A", "B"]
        XCTAssertEqual(
            SafetyGuards.requiredSurvivingIDsForTriageCommit(
                exactIDs: swap.updatedTriageModel.queuedAssetIDs,
                similarGroups: [swap.updatedGroup],
                bulkDuplicateKeeperByID: swap.updatedDuplicateDependencies,
                validPhotoIDs: validIDs
            ),
            .success(["A"])
        )
        XCTAssertEqual(
            SafetyGuards.requiredSurvivingIDsForTriageCommit(
                exactIDs: swap.updatedTriageModel.queuedAssetIDs,
                similarGroups: [],
                bulkDuplicateKeeperByID: swap.updatedDuplicateDependencies,
                validPhotoIDs: validIDs
            ),
            .success(["A"])
        )
        XCTAssertEqual(
            SafetyGuards.requiredSurvivingIDsForTriageCommit(
                exactIDs: ["A", "B"],
                similarGroups: [],
                bulkDuplicateKeeperByID: swap.updatedDuplicateDependencies,
                validPhotoIDs: validIDs
            ),
            .failure(.missingOrQueuedKeeper(duplicateID: "B", keeperID: "A"))
        )
    }

    func testPhase3ShareCopyTrimRecoveryDiagnosticsAndTakeC4WayWCAGContrast() {
        // 1. Share Copy .cannotFit recovery never allows Balanced 1080p.
        XCTAssertEqual(SafetyGuards.allowedTrimPresetSwitches(intent: .shareCopy, currentPreset: .chat10MB), [.email25MB])
        XCTAssertEqual(SafetyGuards.allowedTrimPresetSwitches(intent: .shareCopy, currentPreset: .email25MB), [])
        XCTAssertFalse(SafetyGuards.allowedTrimPresetSwitches(intent: .shareCopy, currentPreset: .chat10MB).contains(.balanced1080p))

        // Save & Free Space allows Email 25 MB (from Chat 10 MB) and Balanced 1080p.
        XCTAssertEqual(
            SafetyGuards.allowedTrimPresetSwitches(intent: .saveAndFreeSpace, currentPreset: .chat10MB),
            [.email25MB, .balanced1080p]
        )
        XCTAssertEqual(
            SafetyGuards.allowedTrimPresetSwitches(intent: .saveAndFreeSpace, currentPreset: .email25MB),
            [.balanced1080p]
        )

        // 2. Level 3 diagnostic sanitizer strips private filenames and paths.
        let rawError = "Failed reading file:///Users/alice/Movies/Birthday_Secret_2026.MOV and /private/var/mobile/Media/DCIM/100APPLE/IMG_4242.MOV"
        let sanitized = SafetyGuards.sanitizeDiagnosticText(rawError)
        XCTAssertFalse(sanitized.contains("Birthday_Secret_2026"))
        XCTAssertFalse(sanitized.contains("IMG_4242"))
        XCTAssertTrue(sanitized.contains("<local-file>"))
        XCTAssertTrue(sanitized.contains("<local-path>"))
        XCTAssertEqual(
            SafetyGuards.diagnosticCode(for: .exceededTargetCap(actualBytes: 10_412_800, targetCapBytes: 10_000_000)),
            "exceededTargetCap(actualBytes: 10412800, targetCapBytes: 10000000)"
        )

        // 3. Take C 4-way palette WCAG 2.1 AA (>= 4.5:1) & Increase Contrast AAA (>= 7.0:1) verification.
        func relLuminance(_ r: Int, _ g: Int, _ b: Int) -> Double {
            func chan(_ c: Int) -> Double {
                let s = Double(c) / 255.0
                return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * chan(r) + 0.7152 * chan(g) + 0.0722 * chan(b)
        }
        func contrast(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Double {
            let l1 = relLuminance(a.0, a.1, a.2)
            let l2 = relLuminance(b.0, b.1, b.2)
            return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }

        let lightSurfaces = [(255, 255, 255), (242, 242, 247)]
        let darkSurfaces = [(0, 0, 0), (28, 28, 30), (44, 44, 46)]
        let darkHighSurfaces = [(0, 0, 0), (28, 28, 30), (44, 44, 46), (0x36, 0x36, 0x38)]
        func blend(_ fg: (Int, Int, Int), _ bg: (Int, Int, Int), alpha: Double) -> (Int, Int, Int) {
            (
                Int((Double(fg.0) * alpha + Double(bg.0) * (1.0 - alpha)).rounded()),
                Int((Double(fg.1) * alpha + Double(bg.1) * (1.0 - alpha)).rounded()),
                Int((Double(fg.2) * alpha + Double(bg.2) * (1.0 - alpha)).rounded())
            )
        }
        let tokens: [(String, (Int, Int, Int), (Int, Int, Int), (Int, Int, Int), (Int, Int, Int))] = [
            ("terracotta", (0x8C, 0x3B, 0x08), (0x6B, 0x28, 0x00), (0xF0, 0x9A, 0x4F), (0xFF, 0xB8, 0x78)),
            ("jade", (0x0D, 0x5E, 0x43), (0x06, 0x4A, 0x33), (0x53, 0xCF, 0xA0), (0x70, 0xF0, 0xBE)),
            ("caution", (0x75, 0x43, 0x00), (0x59, 0x31, 0x00), (0xF0, 0xBC, 0x54), (0xFF, 0xD2, 0x75)),
            ("danger", (0x9C, 0x1E, 0x19), (0x7A, 0x10, 0x0C), (0xFF, 0x85, 0x7D), (0xFF, 0xB8, 0xB3)),
            ("mutedText", (0x54, 0x48, 0x40), (0x3A, 0x30, 0x2A), (0xB5, 0xAA, 0xA0), (0xD8, 0xCF, 0xC7)),
        ]
        for (name, light, lightHigh, dark, darkHigh) in tokens {
            for bg in lightSurfaces {
                XCTAssertGreaterThanOrEqual(contrast(light, bg), 4.5, "\(name) light failed AA on \(bg)")
                XCTAssertGreaterThanOrEqual(contrast(light, blend(light, bg, alpha: 0.14)), 4.5, "\(name) light pill failed AA on \(bg)")
                XCTAssertGreaterThanOrEqual(contrast(lightHigh, bg), 7.0, "\(name) lightHigh failed AAA on \(bg)")
            }
            for bg in darkSurfaces {
                XCTAssertGreaterThanOrEqual(contrast(dark, bg), 4.5, "\(name) dark failed AA on \(bg)")
                XCTAssertGreaterThanOrEqual(contrast(dark, blend(dark, bg, alpha: 0.14)), 4.5, "\(name) dark pill failed AA on \(bg)")
            }
            for bg in darkHighSurfaces {
                XCTAssertGreaterThanOrEqual(contrast(darkHigh, bg), 7.0, "\(name) darkHigh failed AAA on \(bg)")
            }
        }

        // Filled button backgrounds with #FFFFFF labels.
        let white = (255, 255, 255)
        for (btnName, normal, high) in [
            ("terracottaButton", (0x8C, 0x3B, 0x08), (0x6B, 0x28, 0x00)),
            ("jadeButton", (0x0D, 0x5E, 0x43), (0x06, 0x4A, 0x33)),
            ("cautionButton", (0x75, 0x43, 0x00), (0x59, 0x31, 0x00)),
            ("dangerButton", (0x9C, 0x1E, 0x19), (0x7A, 0x10, 0x0C)),
        ] {
            XCTAssertGreaterThanOrEqual(contrast(normal, white), 7.0, "\(btnName) normal failed AAA with white label")
            XCTAssertGreaterThanOrEqual(contrast(high, white), 10.0, "\(btnName) highContrast failed 10:1 AAA with white label")
        }
    }

    // MARK: - Phase 3 R1 Remediation v2 Regressions (P1-1, P2-1..3, P3-3..5)

    func testR1v2ShareCopySessionTokenMintingCancelShareAgainCompleteAndLocationReset() throws {
        let tempFileA = tempDir.appendingPathComponent("shrinkroll-share-token-A.mp4")
        let tempFileB = tempDir.appendingPathComponent("shrinkroll-share-token-B.mp4")
        try Data("verified-share-bytes-A".utf8).write(to: tempFileA, options: .atomic)
        try Data("verified-share-bytes-B".utf8).write(to: tempFileB, options: .atomic)

        var session = ShareCopySessionState()
        XCTAssertFalse(session.includeLocation)

        // User enables Location included for this share.
        session.toggleIncludeLocation()
        XCTAssertTrue(session.includeLocation)

        let itemA = ReadyShareCopyItem(
            assetID: "vid-share-1",
            title: "Clip 1",
            fileURL: tempFileA,
            outputBytes: 8_400_000,
            targetCapBytes: 10_000_000,
            preset: .chat10MB,
            codec: .hevc,
            includeLocation: session.includeLocation,
            wasTrimmed: false
        )

        // 1. Initial presentation mints token T1 and populates readyItem + activeRequest.
        let req1 = session.presentReadyCopy(itemA)
        XCTAssertEqual(session.readyItem, itemA)
        XCTAssertEqual(session.activeRequest, req1)
        XCTAssertEqual(req1.itemID, itemA.id)
        XCTAssertEqual(req1.fileURL, tempFileA)

        // 2. Cancelling the Share Sheet (`completed == false`) retains `readyItem` + temp file and clears `activeRequest`.
        session.handleShareCompletion(itemID: itemA.id, completed: false, requestToken: req1.token)
        XCTAssertNil(session.activeRequest, "Active share request must clear on dismiss/cancel")
        XCTAssertEqual(session.readyItem, itemA, "readyShareCopy must survive cancelled Share Sheet")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempFileA.path), "Temp file must remain on disk after cancel")

        // 3. Tapping "Share Again" mints a distinct fresh UUID token T2 != T1.
        let req2 = try XCTUnwrap(session.shareAgain())
        XCTAssertNotEqual(req2.token, req1.token, "shareAgain() must always mint a fresh request UUID")
        XCTAssertEqual(req2.itemID, itemA.id)
        XCTAssertEqual(session.activeRequest, req2)

        // 4. Completing the Share Sheet (`completed == true`) purges the temp file, clears readyItem & activeRequest,
        //    and resets `includeLocation` back to `false` ("Location removed") for the next video.
        session.handleShareCompletion(itemID: itemA.id, completed: true, requestToken: req2.token)
        XCTAssertNil(session.activeRequest)
        XCTAssertNil(session.readyItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFileA.path), "Completed share must purge temp file")
        XCTAssertFalse(session.includeLocation, "Completed share must reset Location included back to Location removed")

        // 5. Discarding a retained Share Copy ("Done (Discard Temp Copy)") also purges temp file and resets `includeLocation` to `false`.
        session.toggleIncludeLocation()
        XCTAssertTrue(session.includeLocation)
        let itemB = ReadyShareCopyItem(
            assetID: "vid-share-2",
            title: "Clip 2",
            fileURL: tempFileB,
            outputBytes: 9_100_000,
            targetCapBytes: 10_000_000,
            preset: .chat10MB,
            codec: .hevc,
            includeLocation: session.includeLocation,
            wasTrimmed: false
        )
        let reqB = session.presentReadyCopy(itemB)
        session.handleShareCompletion(itemID: itemB.id, completed: false, requestToken: reqB.token)
        XCTAssertEqual(session.readyItem, itemB)
        session.discardReadyCopy()
        XCTAssertNil(session.readyItem)
        XCTAssertNil(session.activeRequest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFileB.path), "Discard must purge temp file")
        XCTAssertFalse(session.includeLocation, "Discard must reset Location included back to Location removed")
    }

    func testR1v2ErrorBannerRetryTargetRoutesStrictlyWithoutCrossWorkflowPollution() {
        let olderFailedLibraryIDs = ["vid-library-failed-1"]
        let latestShareCopyID = "vid-share-failed-2"

        // 1. When a Share Copy failure occurs AFTER an older Save & Free Space failure still sits in the queue,
        //    Retry MUST route strictly to `.retryShareCopy(videoID:)` and NEVER re-queue the library job into Photos!
        XCTAssertTrue(
            SafetyGuards.canRetryErrorBanner(
                target: .shareCopy(videoID: latestShareCopyID),
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            )
        )
        XCTAssertEqual(
            SafetyGuards.resolveErrorBannerRetry(
                target: .shareCopy(videoID: latestShareCopyID),
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            ),
            .retryShareCopy(videoID: latestShareCopyID)
        )

        // 2. Conversely, when a Save & Free Space batch queue failure is the active banner target,
        //    Retry MUST route strictly to `.retryBatchQueue` for those exact IDs and NEVER re-run a Share Copy context.
        XCTAssertTrue(
            SafetyGuards.canRetryErrorBanner(
                target: .batchQueue(itemIDs: olderFailedLibraryIDs),
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            )
        )
        XCTAssertEqual(
            SafetyGuards.resolveErrorBannerRetry(
                target: .batchQueue(itemIDs: olderFailedLibraryIDs),
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            ),
            .retryBatchQueue(itemIDs: olderFailedLibraryIDs)
        )

        // 3. Non-retryable banners (`.none`) MUST NOT show Retry even when older failures exist in queue/state.
        XCTAssertFalse(
            SafetyGuards.canRetryErrorBanner(
                target: .none,
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            )
        )
        XCTAssertEqual(
            SafetyGuards.resolveErrorBannerRetry(
                target: .none,
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            ),
            .none
        )

        // 4. Mismatched Share Copy videoID fails closed to `.none`.
        XCTAssertFalse(
            SafetyGuards.canRetryErrorBanner(
                target: .shareCopy(videoID: "other-id"),
                failedQueueIDs: olderFailedLibraryIDs,
                retryableShareCopyAssetID: latestShareCopyID
            )
        )
    }

    func testR1v2ShareCopyUnderCapCannotFitAndExceededCapBothOpenTrimSheetWithoutBalanced1080p() {
        // Case 1: 9 MB (already under 10,000,000 B cap!), 6-minute (360s) clip with audio under `Chat 10 MB`.
        // Must NOT skip `.cannotFit` feasibility check — must open TrimRequiredSheet clamped to 343s with only `[.email25MB]`.
        let underCapLongEval = SafetyGuards.evaluateShareCopyFeasibility(
            preset: .chat10MB,
            knownByteSize: 9_000_000,
            durationSeconds: 360.0,
            hasAudio: true,
            trimRange: nil
        )
        guard case let .presentTrimSheet(maxDur1, cap1, switches1, exceeded1) = underCapLongEval else {
            return XCTFail("Expected 9 MB, 6-min Share Copy clip to trigger TrimRequiredSheet, got \(underCapLongEval)")
        }
        XCTAssertEqual(maxDur1, 343.0, accuracy: 1.0)
        XCTAssertEqual(cap1, 10_000_000)
        XCTAssertEqual(switches1, [.email25MB])
        XCTAssertFalse(switches1.contains(.balanced1080p))
        XCTAssertNil(exceeded1)

        // Once trimmed to 300s (or switched to Email 25 MB), feasibility proceeds cleanly.
        let trimmedRange = TrimRange(startSeconds: 0, endSeconds: 300, sourceDuration: 360)
        XCTAssertEqual(
            SafetyGuards.evaluateShareCopyFeasibility(
                preset: .chat10MB,
                knownByteSize: 9_000_000,
                durationSeconds: 360.0,
                hasAudio: true,
                trimRange: trimmedRange
            ),
            .proceed
        )
        XCTAssertEqual(
            SafetyGuards.evaluateShareCopyFeasibility(
                preset: .email25MB,
                knownByteSize: 9_000_000,
                durationSeconds: 360.0,
                hasAudio: true,
                trimRange: nil
            ),
            .proceed
        )

        // Case 2: Post-encode VBR `.exceededCap` in Share Copy (`Chat 10 MB` and `Email 25 MB`) opens TrimRequiredSheet
        // with a strictly shorter maxDurationSeconds (< attemptedDuration), never a dead-end Retry loop and never `Balanced 1080p`.
        let exceededChatEval = SafetyGuards.evaluateShareCopyExceededCap(
            preset: .chat10MB,
            sourceDurationSeconds: 120.0,
            attemptedDurationSeconds: 100.0,
            hasAudio: true,
            actualBytes: 11_500_000,
            targetCapBytes: 10_000_000
        )
        guard case let .presentTrimSheet(maxDur2, cap2, switches2, exceeded2) = exceededChatEval else {
            return XCTFail("Expected Share Copy .exceededCap to open TrimRequiredSheet, got \(exceededChatEval)")
        }
        XCTAssertLessThan(maxDur2, 100.0)
        XCTAssertEqual(maxDur2, 80.0, accuracy: 1.0)
        XCTAssertEqual(cap2, 10_000_000)
        XCTAssertEqual(switches2, [.email25MB])
        XCTAssertFalse(switches2.contains(.balanced1080p))
        XCTAssertEqual(exceeded2, 11_500_000)

        let exceededEmailEval = SafetyGuards.evaluateShareCopyExceededCap(
            preset: .email25MB,
            sourceDurationSeconds: 240.0,
            attemptedDurationSeconds: 200.0,
            hasAudio: true,
            actualBytes: 27_600_000,
            targetCapBytes: 25_000_000
        )
        guard case let .presentTrimSheet(maxDur3, cap3, switches3, exceeded3) = exceededEmailEval else {
            return XCTFail("Expected Email 25 MB Share Copy .exceededCap to open TrimRequiredSheet")
        }
        XCTAssertLessThan(maxDur3, 200.0)
        XCTAssertEqual(cap3, 25_000_000)
        XCTAssertEqual(switches3, [])
        XCTAssertEqual(exceeded3, 27_600_000)
    }

    func testR1v2DiagnosticSanitizerScrubsQuotedSpacedAndBareMediaFilenamesAndLogsSafeNSError() {
        // 1. Exact review cases: curly-quoted filename with apostrophe contraction + Unix path containing spaces.
        let cocoaStyle = "The file “IMG_4821.MOV” couldn’t be opened because there is no such file."
        let scrubbedCocoa = SafetyGuards.sanitizeDiagnosticText(cocoaStyle)
        XCTAssertFalse(scrubbedCocoa.contains("IMG_4821"))
        XCTAssertFalse(scrubbedCocoa.lowercased().contains(".mov"))
        XCTAssertTrue(scrubbedCocoa.contains("couldn’t"), "Apostrophe contraction must not be mangled: \(scrubbedCocoa)")

        let spacedUnixPath = "/private/var/mobile/Trip to Doctor.mov"
        let scrubbedSpacedPath = SafetyGuards.sanitizeDiagnosticText(spacedUnixPath)
        XCTAssertEqual(scrubbedSpacedPath, "<local-path>")
        XCTAssertFalse(scrubbedSpacedPath.contains("Trip"))
        XCTAssertFalse(scrubbedSpacedPath.contains("Doctor"))

        let embeddedSpacedPath = "Reader failed opening /private/var/mobile/Trip to Doctor.mov during transcode"
        let scrubbedEmbedded = SafetyGuards.sanitizeDiagnosticText(embeddedSpacedPath)
        XCTAssertFalse(scrubbedEmbedded.contains("Trip"))
        XCTAssertFalse(scrubbedEmbedded.contains("Doctor"))
        XCTAssertTrue(scrubbedEmbedded.contains("<local-path>"))

        // 2. Straight single/double quotes, curly single quotes, and all 10 bare media extensions.
        let mixedLeaks = """
        Could not read "Secret Tax Clip.mp4", 'Doctor's Visit.m4v', ‘Scan_99.HEIC’, \
        or bare files family.mov clip.mp4 cut.m4v live.heic burst.heif pic.jpg shot.jpeg screen.png neg.dng sensor.raw couldn't finish
        """
        let scrubbedMixed = SafetyGuards.sanitizeDiagnosticText(mixedLeaks)
        for forbidden in [
            "Secret Tax Clip", "Doctor", "Scan_99", "family", "clip", "cut", "live",
            "burst", "pic", "shot", "screen", "neg", "sensor",
            ".mov", ".mp4", ".m4v", ".heic", ".heif", ".jpg", ".jpeg", ".png", ".dng", ".raw",
        ] {
            XCTAssertFalse(
                scrubbedMixed.lowercased().contains(forbidden.lowercased()),
                "Leaked '\(forbidden)' in sanitized text: \(scrubbedMixed)"
            )
        }
        XCTAssertTrue(scrubbedMixed.contains("couldn't"))

        // 3. Safe NSError domain + code summary never logs raw `localizedDescription` or `NSFilePathErrorKey`.
        let sensitiveNSError = NSError(
            domain: NSCocoaErrorDomain,
            code: 260,
            userInfo: [
                NSLocalizedDescriptionKey: "The file “IMG_4821.MOV” couldn’t be opened.",
                NSFilePathErrorKey: "/private/var/mobile/Trip to Doctor.mov",
            ]
        )
        let summary = SafetyGuards.diagnosticSummary(for: sensitiveNSError)
        XCTAssertEqual(summary, "NSError(domain: \(NSCocoaErrorDomain), code: 260)")
        XCTAssertFalse(summary.contains("IMG_4821"))
        XCTAssertFalse(summary.contains("Doctor"))
    }

    func testR1v2ShareCopySecondGPSCheckFailsClosedOnMetadataReadError() async throws {
        // 1. Corrupt non-video file on disk causes AVURLAsset metadata loading to throw -> MUST mark `locationMetadataReadFailed`
        //    and fail closed instead of treating error as "no location"!
        let corruptURL = tempDir.appendingPathComponent("corrupt-non-video.mov")
        try Data("not-a-valid-quicktime-or-mp4-container-header-bytes".utf8).write(to: corruptURL, options: .atomic)

        let inspected = await VideoCompressionEngine.inspectShareCopyTempFile(at: corruptURL)
        XCTAssertTrue(inspected.existsLocally)
        XCTAssertTrue(inspected.locationMetadataReadFailed, "Metadata read error must be recorded rather than defaulted to false")

        let verifyRemoved = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: corruptURL,
            assetID: "vid-corrupt",
            sourceDurationSeconds: 5.0,
            sourceAudioTrackCount: 0,
            sourceHasLocation: true,
            targetCapBytes: 10_000_000,
            includeLocation: false
        )
        guard case let .failed(removedReasons) = verifyRemoved else {
            return XCTFail("Expected unreadable metadata file to fail closed when includeLocation == false")
        }
        XCTAssertTrue(removedReasons.contains(.unexpectedLocationRetained))

        // 2. Pure PostSaveVerifier check: even if playability/duration/size/tracks all passed, `locationMetadataReadFailed == true`
        //    MUST fail closed for BOTH `includeLocation == false` AND `includeLocation == true`!
        let unreadMetaTemp = ShareCopyTempDescriptor(
            existsLocally: true,
            isPlayable: true,
            outputBytes: 4_200_000,
            durationSeconds: 10.0,
            videoTrackCount: 1,
            playableAudioTrackCount: 1,
            hasLocationMetadata: false,
            locationMetadataReadFailed: true
        )
        let outcomeWhenRemovingGPS = PostSaveVerifier.verifyShareCopy(
            assetID: "vid-gps-fail-closed",
            sourceDurationSeconds: 10.0,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            temp: unreadMetaTemp,
            targetCapBytes: 10_000_000,
            includeLocation: false
        )
        XCTAssertEqual(outcomeWhenRemovingGPS, .failed(reasons: [.unexpectedLocationRetained]))

        let outcomeWhenIncludingGPS = PostSaveVerifier.verifyShareCopy(
            assetID: "vid-gps-fail-closed",
            sourceDurationSeconds: 10.0,
            sourceAudioTrackCount: 1,
            sourceHasLocation: false,
            temp: unreadMetaTemp,
            targetCapBytes: 10_000_000,
            includeLocation: true
        )
        XCTAssertEqual(outcomeWhenIncludingGPS, .failed(reasons: [.locationMismatch]))
    }

    func testR1v2IndependentWorkflowPresetsPreserveSaveAndFreeSpacePresetAcrossShareCopyVisit() {
        var presets = WorkflowPresetSelection()
        XCTAssertEqual(presets.intent, .saveAndFreeSpace)
        XCTAssertEqual(presets.activePreset, .balanced1080p)

        // Switch to Share Copy -> defaults to Chat 10 MB without clobbering Save & Free Space's Balanced 1080p.
        presets.setIntent(.shareCopy)
        XCTAssertEqual(presets.activePreset, .chat10MB)
        XCTAssertEqual(presets.saveAndFreeSpacePreset, .balanced1080p)

        // Change Share Copy preset to Email 25 MB, then return to Save & Free Space -> Balanced 1080p is intact!
        presets.activePreset = .email25MB
        XCTAssertEqual(presets.shareCopyPreset, .email25MB)
        presets.setIntent(.saveAndFreeSpace)
        XCTAssertEqual(presets.activePreset, .balanced1080p)

        // Change Save & Free Space preset to Max Save 720p, visit Share Copy (still Email 25 MB), and return (still Max Save 720p).
        presets.activePreset = .maxSave720p
        presets.setIntent(.shareCopy)
        XCTAssertEqual(presets.activePreset, .email25MB)
        presets.setIntent(.saveAndFreeSpace)
        XCTAssertEqual(presets.activePreset, .maxSave720p)
    }

    // MARK: - FU-011 + FU-013 Final Remediation Regressions (P2-A, P2-B, P3-D, P3-E, Ember Crimson #FFB8B3)

    func testFU011P2AScopedBatchQueueRetryAndDismissNeverRestartOrPurgeOlderFailedItems() throws {
        let now = Date(timeIntervalSince1970: 1_767_100_000)
        var queue = BatchQueueStateMachine()

        func makeJob(_ id: String) -> CompressionJobSpec {
            CompressionJobSpec(
                preset: .balanced1080p,
                codec: .hevc,
                source: SourceMediaDescriptor(
                    assetID: id,
                    kind: .video,
                    originalBytes: 50_000_000,
                    durationSeconds: 30,
                    videoTrackCount: 1,
                    audioTrackCount: 1,
                    creationDate: now,
                    location: nil,
                    caption: nil,
                    sourceRevisionFingerprint: "v1|\(id)"
                ),
                expectation: EncodeExpectation(preserveGPS: true)
            )
        }

        // 1. Video A fails earlier and stays in `.saveFailed` when the user moves on to Video B without tapping Dismiss.
        XCTAssertEqual(queue.enqueue(job: makeJob("video-A"), now: now), .enqueued)
        try queue.markSaveFailed(for: "video-A", reason: "Older failure A", now: now)

        // 2. Video B subsequently fails; `failJob` / `saveAndVerify` scopes the banner strictly to `["video-B"]`.
        XCTAssertEqual(queue.enqueue(job: makeJob("video-B"), now: now), .enqueued)
        try queue.markSaveFailed(for: "video-B", reason: "Newer failure B", now: now)
        let bannerTargetB: ErrorBannerRetryTarget = .batchQueue(itemIDs: ["video-B"])

        let allFailedIDs = queue.orderedItems.compactMap { record -> String? in
            if case .saveFailed = record.state { return record.id }
            return nil
        }
        XCTAssertEqual(allFailedIDs, ["video-A", "video-B"])

        // 3. `canRetryErrorBanner` and `resolveErrorBannerRetry` MUST scope strictly to `["video-B"]` — NEVER restarting `video-A`!
        XCTAssertTrue(
            SafetyGuards.canRetryErrorBanner(
                target: bannerTargetB,
                failedQueueIDs: allFailedIDs,
                retryableShareCopyAssetID: nil
            )
        )
        let retryResolution = SafetyGuards.resolveErrorBannerRetry(
            target: bannerTargetB,
            failedQueueIDs: allFailedIDs,
            retryableShareCopyAssetID: nil
        )
        XCTAssertEqual(retryResolution, .retryBatchQueue(itemIDs: ["video-B"]))

        if case let .retryBatchQueue(idsToRetry) = retryResolution {
            for id in idsToRetry {
                try queue.transition(id, to: .queued, now: now)
            }
        }
        XCTAssertEqual(queue.items["video-B"]?.state, .queued, "Newly failed video B must re-queue on Retry")
        XCTAssertEqual(
            queue.items["video-A"]?.state,
            .saveFailed(reason: "Older failure A"),
            "Older failed video A must NEVER restart when retrying video B"
        )

        // 4. If video B fails again and the user taps `Dismiss`, ONLY `video-B` is removed from `queue` (`video-A` remains untouched).
        try queue.markSaveFailed(for: "video-B", reason: "Newer failure B2", now: now)
        let dismissRemovalIDs = SafetyGuards.resolveErrorBannerDismissQueueRemovalIDs(
            target: bannerTargetB,
            failedQueueIDs: ["video-A", "video-B"]
        )
        XCTAssertEqual(dismissRemovalIDs, ["video-B"])
        for id in dismissRemovalIDs {
            try queue.removeItem(for: id)
        }
        XCTAssertNil(queue.items["video-B"])
        XCTAssertEqual(queue.items["video-A"]?.state, .saveFailed(reason: "Older failure A"))

        // 5. Once `video-B` is gone, a stale `.batchQueue(itemIDs: ["video-B"])` target cannot retry or dismiss `video-A`.
        XCTAssertFalse(
            SafetyGuards.canRetryErrorBanner(
                target: bannerTargetB,
                failedQueueIDs: ["video-A"],
                retryableShareCopyAssetID: nil
            )
        )
        XCTAssertEqual(
            SafetyGuards.resolveErrorBannerRetry(
                target: bannerTargetB,
                failedQueueIDs: ["video-A"],
                retryableShareCopyAssetID: nil
            ),
            .none
        )
        XCTAssertEqual(
            SafetyGuards.resolveErrorBannerDismissQueueRemovalIDs(
                target: bannerTargetB,
                failedQueueIDs: ["video-A"]
            ),
            []
        )
        XCTAssertEqual(
            SafetyGuards.resolveErrorBannerDismissQueueRemovalIDs(
                target: .shareCopy(videoID: "video-A"),
                failedQueueIDs: ["video-A"]
            ),
            []
        )
    }

    func testFU011P2BAndFU013OpaqueThumbnailOverlayBadgeContrastAndEmberCrimsonDarkHigh() {
        func relLuminance(_ r: Int, _ g: Int, _ b: Int) -> Double {
            func chan(_ c: Int) -> Double {
                let s = Double(c) / 255.0
                return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * chan(r) + 0.7152 * chan(g) + 0.0722 * chan(b)
        }
        func contrast(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Double {
            let l1 = relLuminance(a.0, a.1, a.2)
            let l2 = relLuminance(b.0, b.1, b.2)
            return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
        }

        // FU-013: Ember Crimson `darkHigh` `#FFB8B3` achieves 7.33:1 AAA contrast on `#363638`.
        let emberCrimsonDarkHigh = (0xFF, 0xB8, 0xB3)
        let darkHighElevatedSurface = (0x36, 0x36, 0x38)
        let emberRatio = contrast(emberCrimsonDarkHigh, darkHighElevatedSurface)
        XCTAssertGreaterThanOrEqual(emberRatio, 7.0)
        XCTAssertEqual(emberRatio, 7.33, accuracy: 0.02)

        // FU-011 P2-B: Thumbnail overlay badges (`Screenshot` in terracotta, `Queued` in caution, plus jade & danger)
        // over worst-case dark/bright screenshot thumbnails.
        let thumbnailSamples = [
            (0x00, 0x00, 0x00), // pitch-black screenshot
            (0x12, 0x12, 0x14), // dark terminal/UI screenshot
            (0x80, 0x80, 0x80), // mid-gray photo
            (0xFF, 0xFF, 0xFF), // pure-white screenshot
        ]

        // Without opaque surface backing (`surfaceBackingAlpha: 0.0`), Light Mode terracotta over a dark `#000000` screenshot drops below 4.5:1.
        let unbackedBg = SafetyGuards.compositedOverlayBadgeBackgroundRGB(
            tintRGB: (0x8C, 0x3B, 0x08),
            surfaceRGB: (0xFF, 0xFF, 0xFF),
            thumbnailRGB: (0x00, 0x00, 0x00),
            surfaceBackingAlpha: 0.0,
            pillWashAlpha: 0.14,
            isIncreasedContrast: false
        )
        XCTAssertLessThan(contrast((0x8C, 0x3B, 0x08), unbackedBg), 4.5)

        let badgeTokens: [(String, (Int, Int, Int), (Int, Int, Int), (Int, Int, Int), (Int, Int, Int))] = [
            ("Screenshot(terracotta)", (0x8C, 0x3B, 0x08), (0x6B, 0x28, 0x00), (0xF0, 0x9A, 0x4F), (0xFF, 0xB8, 0x78)),
            ("Queued(caution)", (0x75, 0x43, 0x00), (0x59, 0x31, 0x00), (0xF0, 0xBC, 0x54), (0xFF, 0xD2, 0x75)),
            ("Keeper(jade)", (0x0D, 0x5E, 0x43), (0x06, 0x4A, 0x33), (0x53, 0xCF, 0xA0), (0x70, 0xF0, 0xBE)),
            ("Danger(crimson)", (0x9C, 0x1E, 0x19), (0x7A, 0x10, 0x0C), (0xFF, 0x85, 0x7D), (0xFF, 0xB8, 0xB3)),
        ]

        for (label, light, lightHigh, dark, darkHigh) in badgeTokens {
            for thumb in thumbnailSamples {
                // Standard Light on `ShrinkrollPalette.surface` (#FFFFFF)
                let lightBg = SafetyGuards.compositedOverlayBadgeBackgroundRGB(
                    tintRGB: light,
                    surfaceRGB: (0xFF, 0xFF, 0xFF),
                    thumbnailRGB: thumb,
                    surfaceBackingAlpha: 1.0,
                    pillWashAlpha: 0.14,
                    isIncreasedContrast: false
                )
                XCTAssertGreaterThanOrEqual(contrast(light, lightBg), 4.5, "\(label) failed AA over thumb \(thumb) in Light")

                // Increase Contrast Light on `ShrinkrollPalette.surface` (#FFFFFF)
                let lightHighBg = SafetyGuards.compositedOverlayBadgeBackgroundRGB(
                    tintRGB: lightHigh,
                    surfaceRGB: (0xFF, 0xFF, 0xFF),
                    thumbnailRGB: thumb,
                    surfaceBackingAlpha: 1.0,
                    pillWashAlpha: 0.14,
                    isIncreasedContrast: true
                )
                XCTAssertGreaterThanOrEqual(contrast(lightHigh, lightHighBg), 7.0, "\(label) failed AAA over thumb \(thumb) in LightHigh")

                // Standard Dark on `ShrinkrollPalette.surface` (#1C1C1E and #2C2C2E)
                for darkSurface in [(0x1C, 0x1C, 0x1E), (0x2C, 0x2C, 0x2E)] {
                    let darkBg = SafetyGuards.compositedOverlayBadgeBackgroundRGB(
                        tintRGB: dark,
                        surfaceRGB: darkSurface,
                        thumbnailRGB: thumb,
                        surfaceBackingAlpha: 1.0,
                        pillWashAlpha: 0.14,
                        isIncreasedContrast: false
                    )
                    XCTAssertGreaterThanOrEqual(contrast(dark, darkBg), 4.5, "\(label) failed AA over thumb \(thumb) in Dark \(darkSurface)")
                }

                // Increase Contrast Dark on `ShrinkrollPalette.surface` (#1C1C1E, #2C2C2E, #363638)
                for darkHighSurface in [(0x1C, 0x1C, 0x1E), (0x2C, 0x2C, 0x2E), (0x36, 0x36, 0x38)] {
                    let darkHighBg = SafetyGuards.compositedOverlayBadgeBackgroundRGB(
                        tintRGB: darkHigh,
                        surfaceRGB: darkHighSurface,
                        thumbnailRGB: thumb,
                        surfaceBackingAlpha: 1.0,
                        pillWashAlpha: 0.14,
                        isIncreasedContrast: true
                    )
                    XCTAssertGreaterThanOrEqual(contrast(darkHigh, darkHighBg), 7.0, "\(label) failed AAA over thumb \(thumb) in DarkHigh \(darkHighSurface)")
                }
            }
        }
    }

    func testFU011P3DEngineFailureEmitsSafeErrorCodesAndScrubsSpaced3gpPaths() async throws {
        // 1. Live VideoCompressionEngine failure on a spaced `.3gp` path MUST emit a safe `diagnosticCode`
        //    (`SafetyGuards.diagnosticSummary(for:)`) free of raw engine message text, spaces, or `.3gp` filenames.
        let spaced3gpURL = tempDir.appendingPathComponent("Private Clinic Visit 2026.3gp")
        let engine = VideoCompressionEngine()
        var capturedDiagnosticCode: String?
        for await event in await engine.compressVideo(
            sourceURL: spaced3gpURL,
            preset: .chat10MB,
            codec: .hevc,
            sourceBytes: 25_000_000,
            trimRange: nil,
            preserveGPS: false
        ) {
            if case let .failed(_, diagnosticCode) = event {
                capturedDiagnosticCode = diagnosticCode
            }
        }
        let diag = try XCTUnwrap(capturedDiagnosticCode, "Expected VideoCompressionEngine to emit .failed event for missing .3gp file")
        for forbidden in ["Private", "Clinic", "Visit", "2026", ".3gp", "/"] {
            XCTAssertFalse(
                diag.lowercased().contains(forbidden.lowercased()),
                "Engine failure diagnosticCode leaked '\(forbidden)': \(diag)"
            )
        }
        XCTAssertTrue(
            diag.hasPrefix("NSError(domain:") || diag.hasPrefix("ShrinkrollServiceError.") || diag.hasPrefix("VideoCompressionEngine."),
            "Unexpected diagnosticCode format: \(diag)"
        )

        // 2. Sanitizer defense-in-depth also scrubs unquoted paths with spaces and `.3gp` / uncommon extensions.
        let rawSpaced3gp = "AVAssetReader failed opening /private/var/mobile/Private Clinic Visit 2026.3gp and file:///Users/alice/Movies/Home Clip.3gp plus bare secret_note.3gp"
        let scrubbed = SafetyGuards.sanitizeDiagnosticText(rawSpaced3gp)
        for forbidden in ["Private", "Clinic", "Visit", "Home Clip", "secret_note", ".3gp"] {
            XCTAssertFalse(
                scrubbed.lowercased().contains(forbidden.lowercased()),
                "Sanitizer leaked '\(forbidden)' in: \(scrubbed)"
            )
        }
        XCTAssertTrue(scrubbed.contains("<local-path>"))
        XCTAssertTrue(scrubbed.contains("<local-file>"))
        XCTAssertTrue(scrubbed.contains("<redacted-file>"))
    }

    func testFU011P3ELaunchingLibraryJobResetsShareCopyIncludeLocationWhileShareCopyLaunchPreservesIt() throws {
        let tempShare1 = tempDir.appendingPathComponent("shrinkroll-share-p3e-1.mp4")
        let tempShare2 = tempDir.appendingPathComponent("shrinkroll-share-p3e-2.mp4")
        try Data("share-1".utf8).write(to: tempShare1, options: .atomic)
        try Data("share-2".utf8).write(to: tempShare2, options: .atomic)

        var session = ShareCopySessionState()
        session.toggleIncludeLocation()
        XCTAssertTrue(session.includeLocation)

        // Staging a ready copy (used by `share_copy_ready` and scrolled `share_sheet` demo flows) sets `readyItem` without `activeRequest`.
        let stagedItem = ReadyShareCopyItem(
            assetID: "vid-1",
            title: "Staged Clip",
            fileURL: tempShare1,
            outputBytes: 6_200_000,
            targetCapBytes: 10_000_000,
            preset: .chat10MB,
            codec: .hevc,
            includeLocation: true,
            wasTrimmed: false
        )
        session.stageReadyCopy(stagedItem)
        XCTAssertEqual(session.readyItem, stagedItem)
        XCTAssertNil(session.activeRequest)

        // 1. Launching another `.shareCopy` attempt (`resetIncludeLocation: intent != .shareCopy` -> `false`)
        //    purges the old temp file while preserving `includeLocation == true` for the launching Share Copy job!
        session.discardReadyCopy(resetIncludeLocation: VideoCompressionIntent.shareCopy != .shareCopy)
        XCTAssertNil(session.readyItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempShare1.path))
        XCTAssertTrue(session.includeLocation, "Launching a Share Copy job must preserve the user's active includeLocation choice")

        // 2. User retains a ready Share Copy with `includeLocation == true`, then switches to and launches a `.saveAndFreeSpace` library job
        //    (`resetIncludeLocation: intent != .shareCopy` -> `true`). Temp file MUST be purged AND `includeLocation` MUST reset to `false`!
        let retainedItem = ReadyShareCopyItem(
            assetID: "vid-2",
            title: "Retained Clip",
            fileURL: tempShare2,
            outputBytes: 7_100_000,
            targetCapBytes: 10_000_000,
            preset: .chat10MB,
            codec: .hevc,
            includeLocation: true,
            wasTrimmed: false
        )
        _ = session.presentReadyCopy(retainedItem)
        session.clearActiveRequest()
        XCTAssertTrue(session.includeLocation)

        session.discardReadyCopy(forLaunchingIntent: .saveAndFreeSpace)
        XCTAssertNil(session.readyItem)
        XCTAssertNil(session.activeRequest)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempShare2.path))
        XCTAssertFalse(
            session.includeLocation,
            "Launching a Save & Free Space library job must reset Share Copy includeLocation back to Location removed"
        )

        // 3. Even if no `readyItem` existed when the user toggled `Include Location` ON and then launched a library job,
        //    `discardReadyCopy(resetIncludeLocation: intent != .shareCopy)` resets `includeLocation` back to `false`.
        session.toggleIncludeLocation()
        XCTAssertTrue(session.includeLocation)
        session.discardReadyCopy(resetIncludeLocation: VideoCompressionIntent.saveAndFreeSpace != .shareCopy)
        XCTAssertFalse(session.includeLocation)
    }
}
