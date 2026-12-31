import Foundation
import ShrinkrollCore

/// Canonical summary of a Photos asset resource used to build deterministic revision fingerprints.
public struct AssetResourceSummary: Sendable, Equatable {
    public let typeRawValue: Int
    public let uniformTypeIdentifier: String
    public let dataSize: Int64?

    public init(typeRawValue: Int, uniformTypeIdentifier: String, dataSize: Int64?) {
        self.typeRawValue = typeRawValue
        self.uniformTypeIdentifier = uniformTypeIdentifier
        self.dataSize = dataSize
    }
}

public enum TriageCommitGuardError: Error, Sendable, Equatable {
    case emptyGroupRemaining
    case missingOrQueuedKeeper(duplicateID: String, keeperID: String)

    public var userMessage: String {
        switch self {
        case .emptyGroupRemaining:
            return "Cannot queue every photo in a similar group. Unqueue the keeper or one duplicate first."
        case .missingOrQueuedKeeper:
            return "A queued duplicate's keeper photo is missing or also queued for deletion. Review your queued photos before continuing."
        }
    }
}

public enum DefectiveCleanupGuardResult: Sendable, Equatable {
    case allowed
    case invalidIDs
    case notVerificationFailed
    case originalMissing
    case savedCopyMissing
}

public enum TrimmedDeleteApprovalGate: Sendable, Equatable {
    case proceedWithDelete
    case requiresSecondTrimmedConfirmation(warningMessage: String)
}

public struct KeeperSwapResult: Sendable, Equatable {
    public let didSwap: Bool
    public let updatedGroup: SimilarPhotoGroup
    public let updatedTriageModel: SwipeTriageModel
    public let updatedDuplicateDependencies: [String: String]

    public init(
        didSwap: Bool,
        updatedGroup: SimilarPhotoGroup,
        updatedTriageModel: SwipeTriageModel,
        updatedDuplicateDependencies: [String: String]
    ) {
        self.didSwap = didSwap
        self.updatedGroup = updatedGroup
        self.updatedTriageModel = updatedTriageModel
        self.updatedDuplicateDependencies = updatedDuplicateDependencies
    }
}

/// Pure confirmation policy carried across multi-step confirmation sheets (cellular re-prompt, post-download warnings, resumed jobs).
public struct EncodeConfirmationPolicy: Sendable, Equatable {
    public let preserveGPS: Bool
    public let warnings: [MediaWarning]
    public let confirmedWarnings: Set<MediaWarning>
    public let resolvedLocalURL: URL?
    public let resolvedSourceFingerprint: String?
    public let reviewedRevisionFingerprint: String?
    public let resumedQueueAssetID: String?

    public init(
        preserveGPS: Bool,
        warnings: [MediaWarning],
        confirmedWarnings: Set<MediaWarning> = [],
        resolvedLocalURL: URL? = nil,
        resolvedSourceFingerprint: String? = nil,
        reviewedRevisionFingerprint: String? = nil,
        resumedQueueAssetID: String? = nil
    ) {
        self.preserveGPS = preserveGPS
        self.warnings = warnings
        self.confirmedWarnings = confirmedWarnings
        self.resolvedLocalURL = resolvedLocalURL
        self.resolvedSourceFingerprint = resolvedSourceFingerprint
        self.reviewedRevisionFingerprint = reviewedRevisionFingerprint
        self.resumedQueueAssetID = resumedQueueAssetID
    }

    public func addingCellularWarning() -> EncodeConfirmationPolicy {
        let updatedWarnings = warnings.contains(.inCloudCellularDownload)
            ? warnings
            : warnings + [.inCloudCellularDownload]
        return EncodeConfirmationPolicy(
            preserveGPS: preserveGPS,
            warnings: updatedWarnings,
            confirmedWarnings: confirmedWarnings,
            resolvedLocalURL: resolvedLocalURL,
            resolvedSourceFingerprint: resolvedSourceFingerprint,
            reviewedRevisionFingerprint: reviewedRevisionFingerprint,
            resumedQueueAssetID: resumedQueueAssetID
        )
    }

    public func withPostDownloadWarnings(
        _ newWarnings: [MediaWarning],
        resolvedLocalURL: URL,
        resolvedSourceFingerprint: String?
    ) -> EncodeConfirmationPolicy {
        EncodeConfirmationPolicy(
            preserveGPS: preserveGPS,
            warnings: newWarnings,
            confirmedWarnings: confirmedWarnings.union(warnings),
            resolvedLocalURL: resolvedLocalURL,
            resolvedSourceFingerprint: resolvedSourceFingerprint,
            reviewedRevisionFingerprint: resolvedSourceFingerprint ?? reviewedRevisionFingerprint,
            resumedQueueAssetID: resumedQueueAssetID
        )
    }
}

/// Pure trim-prompt policy carrying full job settings and resolved media state through trimming.
public struct TrimPolicyContext: Sendable, Equatable {
    public let assetID: String
    public let preset: CompressionPreset
    public let codec: VideoCodec
    public let preserveGPS: Bool
    public let confirmedWarnings: Set<MediaWarning>
    public let resolvedLocalURL: URL?
    public let resolvedSourceFingerprint: String?
    public let resolvedVideo: VideoAssetItem?
    public let resumedQueueAssetID: String?

    public init(
        assetID: String,
        preset: CompressionPreset,
        codec: VideoCodec,
        preserveGPS: Bool,
        confirmedWarnings: Set<MediaWarning> = [],
        resolvedLocalURL: URL? = nil,
        resolvedSourceFingerprint: String? = nil,
        resolvedVideo: VideoAssetItem? = nil,
        resumedQueueAssetID: String? = nil
    ) {
        self.assetID = assetID
        self.preset = preset
        self.codec = codec
        self.preserveGPS = preserveGPS
        self.confirmedWarnings = confirmedWarnings
        self.resolvedLocalURL = resolvedLocalURL
        self.resolvedSourceFingerprint = resolvedSourceFingerprint
        self.resolvedVideo = resolvedVideo
        self.resumedQueueAssetID = resumedQueueAssetID
    }
}

public enum PostConfirmationCheckResult: Sendable, Equatable {
    case proceed
    case ineligible(reason: String)
    case requiresReconfirmation(warnings: [MediaWarning], revisionChanged: Bool)
}

public enum CapRequirementResult: Sendable, Equatable {
    case proceed
    case alreadyWithinCap
    case requiresTrim(maxDurationSeconds: TimeInterval, targetCapBytes: Int64)
}

public enum ShareCopyCapEvaluation: Sendable, Equatable {
    case proceed
    case presentTrimSheet(
        maxDurationSeconds: TimeInterval,
        targetCapBytes: Int64,
        allowedPresetSwitches: [CompressionPreset],
        exceededActualBytes: Int64?
    )
}

public enum ErrorBannerRetryResolution: Sendable, Equatable {
    case none
    case retryShareCopy(videoID: String)
    case retryBatchQueue(itemIDs: [String])
}

public struct HDRDisplayInfo: Sendable, Equatable {
    public let previewBadge: String
    public let verificationRow: String
    public let isPreserved: Bool

    public init(previewBadge: String, verificationRow: String, isPreserved: Bool) {
        self.previewBadge = previewBadge
        self.verificationRow = verificationRow
        self.isPreserved = isPreserved
    }
}

public struct QueueRecoveryLoadResult: Sendable, Equatable {
    public let queue: BatchQueueStateMachine
    public let placeholders: [String: String]
    public let unpairedJournalEntries: [PendingSaveJournalEntry]
    public let queueLoadFailed: Bool
    public let mutated: Bool
    public let error: String?
}

/// Pure, deterministic boundary guards shared by `AppViewModel`, `AppSystemHelpers`, and `PhotoLibraryActor`
/// so critical safety invariants can be verified directly in offline SwiftPM tests.
public enum SafetyGuards: Sendable {
    // MARK: - C01: Revision Fingerprinting

    /// Computes a deterministic revision fingerprint capturing modification timestamp (microseconds),
    /// dimensions, duration (milliseconds), and sorted resource metadata so same-date edits/crops are detected.
    public static func makeRevisionFingerprint(
        modificationDate: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        durationSeconds: TimeInterval?,
        resources: [AssetResourceSummary]
    ) -> String {
        let modPart: String = {
            guard let modificationDate, modificationDate.timeIntervalSinceReferenceDate.isFinite else {
                return "nil"
            }
            let micros = Int64((modificationDate.timeIntervalSinceReferenceDate * 1_000_000.0).rounded())
            return String(micros)
        }()

        let durPart: String = {
            guard let durationSeconds, durationSeconds.isFinite, durationSeconds >= 0 else {
                return "nil"
            }
            let millis = Int64((durationSeconds * 1_000.0).rounded())
            return String(millis)
        }()

        let sortedResources = resources.sorted { lhs, rhs in
            if lhs.typeRawValue != rhs.typeRawValue { return lhs.typeRawValue < rhs.typeRawValue }
            if lhs.uniformTypeIdentifier != rhs.uniformTypeIdentifier {
                return lhs.uniformTypeIdentifier < rhs.uniformTypeIdentifier
            }
            return (lhs.dataSize ?? -1) < (rhs.dataSize ?? -1)
        }
        let resPart = sortedResources
            .map { "\($0.typeRawValue):\($0.uniformTypeIdentifier):\($0.dataSize.map(String.init) ?? "?")" }
            .joined(separator: ",")

        return "v1|m=\(modPart)|w=\(pixelWidth)|h=\(pixelHeight)|d=\(durPart)|r=[\(resPart)]"
    }

    /// Compares a live asset's revision state against the persisted `SourceMediaDescriptor`.
    public static func revisionMatches(
        expected: SourceMediaDescriptor,
        currentFingerprint: String,
        currentCreationDate: Date?,
        currentModificationDate: Date?,
        currentPixelWidth: Int,
        currentPixelHeight: Int,
        currentDurationSeconds: TimeInterval?
    ) -> Bool {
        // Check creation date parity.
        switch (currentCreationDate, expected.creationDate) {
        case let (cur?, exp?):
            let drift = abs(cur.timeIntervalSince(exp))
            if !drift.isFinite || drift > 1.0 { return false }
        case (nil, _?), (_?, nil):
            return false
        case (nil, nil):
            break
        }

        // Require a non-empty revision fingerprint; legacy records lacking revision proof cannot authorize deletion.
        guard let expectedFingerprint = expected.sourceRevisionFingerprint,
              !expectedFingerprint.isEmpty,
              !currentFingerprint.isEmpty,
              currentFingerprint == expectedFingerprint
        else {
            return false
        }

        // Check modification date if persisted.
        if let expectedMod = expected.modificationDate {
            guard let currentMod = currentModificationDate,
                  currentMod.timeIntervalSince(expectedMod).isFinite,
                  abs(currentMod.timeIntervalSince(expectedMod)) <= 0.001
            else {
                return false
            }
        }

        // Check dimensions if persisted.
        if let expectedW = expected.pixelWidth, expectedW != currentPixelWidth { return false }
        if let expectedH = expected.pixelHeight, expectedH != currentPixelHeight { return false }

        // Check video duration if applicable.
        if expected.kind == .video, let expectedDuration = expected.durationSeconds {
            guard let currentDurationSeconds,
                  currentDurationSeconds.isFinite,
                  abs(currentDurationSeconds - expectedDuration) <= 0.5
            else {
                return false
            }
        }

        return true
    }

    /// Validates that a pre-resolved local URL's captured revision fingerprint still matches the live Photos asset.
    public static func resolvedSourceFingerprintMatches(
        expectedFingerprint: String?,
        currentFingerprint: String?
    ) -> Bool {
        guard let expectedFingerprint, !expectedFingerprint.isEmpty,
              let currentFingerprint, !currentFingerprint.isEmpty
        else {
            return false
        }
        return expectedFingerprint == currentFingerprint
    }

    /// Validates that an asset's revision remained unchanged across URL resolution (both local and iCloud download).
    public static func validateResolvedRevision(
        expectedFingerprint: String?,
        fingerprintBefore: String?,
        fingerprintAfter: String?
    ) -> String? {
        guard let fingerprintBefore, !fingerprintBefore.isEmpty,
              let fingerprintAfter, !fingerprintAfter.isEmpty,
              fingerprintBefore == fingerprintAfter
        else {
            return nil
        }
        if let expectedFingerprint, !expectedFingerprint.isEmpty, fingerprintBefore != expectedFingerprint {
            return nil
        }
        return fingerprintAfter
    }

    /// Validates that probing a resolved video URL remains strictly bound to the fingerprint captured at resolution time.
    public static func validateProbedRevision(
        expectedFingerprint: String,
        fingerprintBeforeProbe: String?,
        fingerprintAfterProbe: String?
    ) -> Bool {
        guard !expectedFingerprint.isEmpty,
              let fingerprintBeforeProbe, !fingerprintBeforeProbe.isEmpty,
              let fingerprintAfterProbe, !fingerprintAfterProbe.isEmpty
        else {
            return false
        }
        return fingerprintBeforeProbe == expectedFingerprint && fingerprintAfterProbe == expectedFingerprint
    }

    // MARK: - C06 + R3-1 + C17: Post-Confirmation Re-Evaluation & Safe Paused-Job Replacement

    /// Re-evaluates eligibility, unconfirmed warnings, and revision drift against a live asset after confirmation.
    public static func evaluatePostConfirmationEligibility(
        descriptor: MediaDescriptor,
        codec: VideoCodec,
        allowNetwork: Bool,
        confirmedWarnings: Set<MediaWarning>,
        reviewedRevisionFingerprint: String?,
        currentRevisionFingerprint: String?
    ) -> PostConfirmationCheckResult {
        let eligibility = MediaEligibility.evaluate(descriptor, codec: codec)
        guard eligibility.canCompress else {
            return .ineligible(
                reason: eligibility.skipReasons.first?.explanation ?? "This item is no longer eligible for compression."
            )
        }

        let unconfirmedWarnings = eligibility.warnings.filter { warning in
            if allowNetwork,
               (warning == .inCloudRequiresDownload || warning == .inCloudCellularDownload),
               confirmedWarnings.contains(warning)
            {
                return false
            }
            return !confirmedWarnings.contains(warning)
        }

        let revisionChanged: Bool = {
            guard let reviewed = reviewedRevisionFingerprint, !reviewed.isEmpty else {
                return false
            }
            return currentRevisionFingerprint != reviewed
        }()

        if revisionChanged {
            let promptWarnings = eligibility.warnings.isEmpty ? unconfirmedWarnings : eligibility.warnings
            return .requiresReconfirmation(warnings: promptWarnings, revisionChanged: true)
        }

        if !unconfirmedWarnings.isEmpty {
            return .requiresReconfirmation(warnings: unconfirmedWarnings, revisionChanged: false)
        }

        return .proceed
    }

    /// Evaluates whether a target-cap preset can proceed, is already within cap, or requires trimming.
    public static func evaluateCapRequirement(
        preset: CompressionPreset,
        knownByteSize: Int64?,
        durationSeconds: TimeInterval,
        hasAudio: Bool,
        trimRange: TrimRange?
    ) -> CapRequirementResult {
        guard let cap = preset.targetCapBytes else {
            return .proceed
        }
        if trimRange == nil,
           let bytes = knownByteSize,
           BitrateCalculator.isAlreadyWithinCap(sourceBytes: bytes, targetCapBytes: cap)
        {
            return .alreadyWithinCap
        }
        let effectiveDuration = trimRange?.durationSeconds ?? durationSeconds
        let sourceBytesForCalc = trimRange == nil ? knownByteSize : nil
        if case let .cannotFit(maxDur, target) = BitrateCalculator.calculate(
            durationSeconds: effectiveDuration,
            targetCapBytes: cap,
            hasAudio: hasAudio,
            sourceBytes: sourceBytesForCalc
        ) {
            return .requiresTrim(maxDurationSeconds: maxDur, targetCapBytes: target)
        }
        return .proceed
    }

    // MARK: - C11: HDR Preservation Classification & Display Labels

    /// Classifies output HDR status and color preservation without ever equating unknown/unreadable transfer with SDR.
    public static func evaluateHDRColorPreservation(
        expectedHDR: Bool,
        expectedHDRTransfer: String?,
        hasReadableColorFormat: Bool,
        probeIsHDR: Bool,
        probeHDRTransfer: String?
    ) -> (colorPreserved: Bool?, outputIsHDR: Bool?) {
        let recognizedOutput = probeHDRTransfer.flatMap { (!$0.isEmpty && !$0.hasSuffix("Unknown")) ? $0 : nil }
        let outputIsHDR: Bool? = hasReadableColorFormat ? (probeIsHDR ? (recognizedOutput != nil ? true : nil) : false) : nil
        guard expectedHDR, hasReadableColorFormat else { return (nil, outputIsHDR) }
        if probeIsHDR {
            guard let actual = recognizedOutput,
                  let expected = expectedHDRTransfer, !expected.isEmpty, !expected.hasSuffix("Unknown")
            else { return (nil, outputIsHDR) }
            return (actual == expected, outputIsHDR)
        }
        return (false, false)
    }

    /// Computes consistent HDR status labels for both Before/After Preview and Post-Save Verification views.
    /// Never claims SDR unless `outputIsHDR == false` (positively confirmed SDR).
    public static func hdrDisplayInfo(
        colorPreserved: Bool?,
        outputIsHDR: Bool?,
        outputHDRTransfer: String?,
        sourceHDRTransfer: String?,
        expectedHDR: Bool = false
    ) -> HDRDisplayInfo? {
        let normalizedSource = sourceHDRTransfer.flatMap { $0.isEmpty ? nil : $0 }
        guard (colorPreserved != nil) || expectedHDR || (normalizedSource != nil) else { return nil }
        let recognizedOutput = outputHDRTransfer.flatMap { (!$0.isEmpty && !$0.hasSuffix("Unknown")) ? $0 : nil }
        let unverified = HDRDisplayInfo(previewBadge: "HDR Transfer Unverified", verificationRow: "HDR Transfer Unverified", isPreserved: false)

        if colorPreserved == true {
            let row = recognizedOutput.map { "HDR Color Preserved (\($0))" } ?? "HDR Color Preserved"
            return HDRDisplayInfo(previewBadge: "HDR Preserved", verificationRow: row, isPreserved: true)
        }
        if colorPreserved == nil || outputIsHDR == nil || (outputIsHDR == true && recognizedOutput == nil) {
            return unverified
        }
        if let transfer = recognizedOutput {
            let row = normalizedSource.map { "HDR Transfer Changed (\($0) → \(transfer))" } ?? "HDR Transfer Changed (\(transfer))"
            return HDRDisplayInfo(previewBadge: "HDR Transfer Changed (\(transfer))", verificationRow: row, isPreserved: false)
        }
        if outputIsHDR == false {
            let row = normalizedSource.map { "HDR Transfer Changed (\($0) → SDR)" } ?? "Converted to SDR"
            return HDRDisplayInfo(previewBadge: "SDR Output", verificationRow: row, isPreserved: false)
        }
        return unverified
    }

    public static func hdrBadgeLabel(
        colorPreserved: Bool?,
        outputIsHDR: Bool?,
        outputHDRTransfer: String?,
        sourceHDRTransfer: String?,
        expectedHDR: Bool = false
    ) -> String? {
        hdrDisplayInfo(
            colorPreserved: colorPreserved,
            outputIsHDR: outputIsHDR,
            outputHDRTransfer: outputHDRTransfer,
            sourceHDRTransfer: sourceHDRTransfer,
            expectedHDR: expectedHDR
        )?.previewBadge
    }

    /// Replaces a paused `.interruptedForRestart` record ONLY once the validated replacement job is ready to enqueue.
    public static func enqueueReplacingPausedIfNeeded(
        queue: inout BatchQueueStateMachine,
        job: CompressionJobSpec,
        replacingPausedID: String?,
        now: Date = Date()
    ) -> EnqueueResult {
        guard job.isValidForPersistence else { return .rejectedInvalidJob }
        if let pausedID = replacingPausedID,
           case .interruptedForRestart = queue.items[pausedID]?.state
        {
            if pausedID != job.originalAssetID, let existing = queue.items[job.originalAssetID] {
                switch existing.state {
                case .idle, .completed, .deleteDeclined, .saveFailed:
                    break
                default:
                    return .ignoredAlreadyInFlight
                }
            }
            try? queue.restartInterrupted(for: pausedID, now: now)
            try? queue.markSaveFailed(for: pausedID, reason: "Replaced by confirmed job.", now: now)
            try? queue.removeItem(for: pausedID)
        }
        return queue.enqueue(job: job, now: now)
    }

    // MARK: - C02: Keeper-Dependency Tracking Independent of Visible Groups

    public static func recordDuplicateDependencies(
        duplicateIDs: [String],
        keeperID: String,
        existing: [String: String]
    ) -> [String: String] {
        guard !keeperID.isEmpty else { return existing }
        var updated = existing
        for dupID in duplicateIDs where !dupID.isEmpty && dupID != keeperID {
            updated[dupID] = keeperID
        }
        return updated
    }

    /// Reconciles persisted bulk-duplicate keeper dependencies after library reload or revocation.
    /// Manual triage decisions (not in `bulkDuplicateKeeperByID`) are left completely untouched.
    public static func reconcileKeeperDependencies(
        bulkDuplicateKeeperByID: [String: String],
        validPhotoIDs: Set<String>,
        triageDecisions: [String: TriageDecision]
    ) -> (updatedMap: [String: String], invalidatedDuplicateIDs: [String]) {
        var updatedMap: [String: String] = [:]
        var invalidated: [String] = []

        for (dupID, keeperID) in bulkDuplicateKeeperByID.sorted(by: { $0.key < $1.key }) {
            guard validPhotoIDs.contains(dupID),
                  triageDecisions[dupID] == .queueForRecentlyDeleted
            else {
                continue
            }
            if !validPhotoIDs.contains(keeperID) {
                invalidated.append(dupID)
            } else {
                updatedMap[dupID] = keeperID
            }
        }

        return (updatedMap, invalidated)
    }

    /// Derives all required surviving IDs from BOTH visible `similarGroups` AND persisted `bulkDuplicateKeeperByID`.
    public static func requiredSurvivingIDsForTriageCommit(
        exactIDs: [String],
        similarGroups: [SimilarPhotoGroup],
        bulkDuplicateKeeperByID: [String: String],
        validPhotoIDs: Set<String>
    ) -> Result<[String], TriageCommitGuardError> {
        let exactSet = Set(exactIDs)
        var required: [String] = []
        var seen: Set<String> = []

        func appendRequired(_ id: String) {
            if !id.isEmpty && seen.insert(id).inserted {
                required.append(id)
            }
        }

        // Enforce visible similar-group survivor invariant.
        for group in similarGroups where group.items.contains(where: { exactSet.contains($0.id) }) {
            if !exactSet.contains(group.keeperID), validPhotoIDs.contains(group.keeperID) {
                appendRequired(group.keeperID)
            } else if let survivor = group.items.first(where: { !exactSet.contains($0.id) && validPhotoIDs.contains($0.id) }) {
                appendRequired(survivor.id)
            } else {
                return .failure(.emptyGroupRemaining)
            }
        }

        // Enforce independent bulk-duplicate keeper dependency even if `similarGroups` dropped the group.
        for id in exactIDs {
            if let keeperID = bulkDuplicateKeeperByID[id] {
                guard !exactSet.contains(keeperID), validPhotoIDs.contains(keeperID) else {
                    return .failure(.missingOrQueuedKeeper(duplicateID: id, keeperID: keeperID))
                }
                appendRequired(keeperID)
            }
        }

        return .success(required)
    }

    // MARK: - C05: Confirmation-ID Guard

    public static func canProceedWithConfirmation(
        confirmationID: UUID,
        activeConfirmationID: UUID?,
        activeSheetConfirmationID: UUID?,
        isTaskCancelled: Bool
    ) -> Bool {
        !isTaskCancelled
            && activeConfirmationID == confirmationID
            && activeSheetConfirmationID == confirmationID
    }

    // MARK: - C07 + R2-5: Attempt-Matched Journal Merge & Safe Recovery Load

    public static func mergeJournalIntoQueue(
        queue: inout BatchQueueStateMachine,
        entries: [PendingSaveJournalEntry],
        now: Date = Date()
    ) -> (
        matchedPlaceholders: [String: String],
        retirableAttemptIDs: [UUID],
        unpairedEntries: [PendingSaveJournalEntry],
        mutated: Bool
    ) {
        var matchedPlaceholders: [String: String] = [:]
        var retirableAttemptIDs: [UUID] = []
        var unpairedEntries: [PendingSaveJournalEntry] = []
        var mutated = false

        for entry in entries {
            guard let record = queue.items[entry.originalAssetID] else {
                unpairedEntries.append(entry)
                continue
            }

            switch record.state {
            case .completed, .deleteDeclined, .saveFailed:
                if let resolvedAttemptID = record.lastResolvedAttemptID,
                   resolvedAttemptID == entry.attemptID
                {
                    retirableAttemptIDs.append(entry.attemptID)
                } else {
                    unpairedEntries.append(entry)
                }
                continue
            default:
                break
            }

            guard let recordAttemptID = record.activeAttemptID,
                  recordAttemptID == entry.attemptID
            else {
                unpairedEntries.append(entry)
                continue
            }

            switch record.state {
            case .savingToPhotos(placeholderAssetID: nil):
                if (try? queue.transition(
                    entry.originalAssetID,
                    to: .savingToPhotos(placeholderAssetID: entry.placeholderAssetID),
                    now: now
                )) != nil {
                    mutated = true
                    matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID
                } else {
                    unpairedEntries.append(entry)
                }

            case let .savingToPhotos(placeholderAssetID: existing?) where existing == entry.placeholderAssetID:
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            case .interruptedDuringSave(placeholderAssetID: nil):
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            case let .interruptedDuringSave(placeholderAssetID: existing?) where existing == entry.placeholderAssetID:
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            case let .verifyingSavedAsset(savedID) where savedID == entry.placeholderAssetID:
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            case let .readyForDeletePrompt(receipt) where receipt.savedAssetID == entry.placeholderAssetID:
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            case let .verificationFailed(savedID, _) where savedID == entry.placeholderAssetID:
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            case let .interruptedBetweenSaveAndDelete(savedID, _, _) where savedID == entry.placeholderAssetID:
                matchedPlaceholders[entry.originalAssetID] = entry.placeholderAssetID

            default:
                unpairedEntries.append(entry)
            }
        }

        return (matchedPlaceholders, retirableAttemptIDs, unpairedEntries, mutated)
    }

    /// Persists the updated queue FIRST, and retires the journal entry ONLY AFTER durable queue save succeeds.
    /// Skips journal retirement completely when `attemptID` is `nil` so unrelated attempts are never erased.
    public static func persistQueueThenRetireJournal(
        queue: BatchQueueStateMachine,
        queueStore: QueuePersistenceStore,
        journal: PlaceholderJournalStore,
        originalAssetID: String,
        attemptID: UUID?
    ) throws {
        try queueStore.save(queue)
        guard let attemptID else { return }
        try? journal.remove(attemptID: attemptID)
    }

    /// Loads persisted queue and placeholder journal without ever discarding recovery entries on unreadable queue or failed backup.
    public static func loadQueueWithJournalRecovery(
        queueStore: QueuePersistenceStore,
        journal: PlaceholderJournalStore,
        supportDir: URL,
        now: Date = Date()
    ) -> QueueRecoveryLoadResult {
        var queue = BatchQueueStateMachine()
        var queueLoadFailed = false
        var errorMessage: String?

        do {
            queue = try queueStore.load()
        } catch {
            queueLoadFailed = true
            let queueURL = queueStore.fileURL
            if FileManager.default.fileExists(atPath: queueURL.path),
               let rawData = try? Data(contentsOf: queueURL),
               !rawData.isEmpty
            {
                let corruptURL = supportDir.appendingPathComponent("shrinkroll-queue.corrupt.json")
                do {
                    try rawData.write(to: corruptURL, options: .atomic)
                    let backupSize = (try? corruptURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                    if FileManager.default.fileExists(atPath: corruptURL.path), backupSize == rawData.count {
                        try? FileManager.default.removeItem(at: queueURL)
                        errorMessage = "Saved queue file was corrupt and backed up to shrinkroll-queue.corrupt.json."
                    } else {
                        errorMessage = "Saved queue file backup verification failed; original queue file was left intact."
                    }
                } catch {
                    errorMessage = "Saved queue file could not be backed up (\(error.localizedDescription)); original queue file was left intact."
                }
            } else {
                errorMessage = "Saved queue file could not be read and was left intact."
            }
        }

        var placeholders: [String: String] = [:]
        var unpairedJournalEntries: [PendingSaveJournalEntry] = []
        var mutated = false

        do {
            let entries = try journal.loadAll()
            if queueLoadFailed {
                // Never prune ANY journal entries when the queue failed to load!
                unpairedJournalEntries = entries
                if !entries.isEmpty {
                    let note = "Preserved \(entries.count) saved-copy recovery journal record(s). Check Photos before retrying."
                    errorMessage = errorMessage.map { "\($0) \(note)" } ?? note
                }
            } else {
                let merged = mergeJournalIntoQueue(queue: &queue, entries: entries, now: now)
                placeholders = merged.matchedPlaceholders
                unpairedJournalEntries = merged.unpairedEntries
                if merged.mutated { mutated = true }
                for retirableAttemptID in merged.retirableAttemptIDs {
                    try? journal.remove(attemptID: retirableAttemptID)
                }
            }
        } catch {
            let journalMsg = "Could not load placeholder recovery journal: \(error.localizedDescription)"
            errorMessage = errorMessage.map { "\($0) \(journalMsg)" } ?? journalMsg
        }

        if !queue.recoverOnLaunch(now: now).isEmpty {
            mutated = true
        }

        return QueueRecoveryLoadResult(
            queue: queue,
            placeholders: placeholders,
            unpairedJournalEntries: unpairedJournalEntries,
            queueLoadFailed: queueLoadFailed,
            mutated: mutated,
            error: errorMessage
        )
    }

    // MARK: - C15: Inspection Publishing & Cache Reuse Guards

    public static func canPublishInspection(
        capturedGeneration: UInt64,
        currentGeneration: UInt64,
        originalExists: Bool,
        savedExists: Bool
    ) -> Bool {
        capturedGeneration == currentGeneration && originalExists && savedExists
    }

    public static func canReuseCachedInspection(
        cachedGeneration: UInt64?,
        currentGeneration: UInt64,
        originalAssetID: String,
        savedAssetID: String,
        validLibraryAssetIDs: Set<String>
    ) -> Bool {
        guard let cachedGeneration, cachedGeneration == currentGeneration else {
            return false
        }
        return validLibraryAssetIDs.contains(originalAssetID) && validLibraryAssetIDs.contains(savedAssetID)
    }

    // MARK: - C09: Defective Copy Cleanup Guard

    public static func canDeleteDefectiveCopy(
        record: QueueItemRecord?,
        savedID: String,
        originalID: String,
        originalExistsInLibrary: Bool,
        savedExistsInLibrary: Bool
    ) -> DefectiveCleanupGuardResult {
        guard !savedID.isEmpty, !originalID.isEmpty, savedID != originalID else {
            return .invalidIDs
        }
        guard let record,
              record.id == originalID,
              case let .verificationFailed(recordedSavedID, _) = record.state,
              recordedSavedID == savedID
        else {
            return .notVerificationFailed
        }
        guard originalExistsInLibrary else {
            return .originalMissing
        }
        guard savedExistsInLibrary else {
            return .savedCopyMissing
        }
        return .allowed
    }

    // MARK: - R1 Phase 3: Trimmed-Delete Gate, Share Copy Preset Guard, Keeper Swap & Diagnostics

    /// Enforces a fail-closed Critical-tier second explicit confirmation whenever `receipt.wasTrimmed == true`.
    public static func evaluateVerifiedDeleteApproval(
        receipt: VerifiedSaveReceipt,
        trimmedDeleteConfirmed: Bool
    ) -> TrimmedDeleteApprovalGate {
        if receipt.wasTrimmed && !trimmedDeleteConfirmed {
            return .requiresSecondTrimmedConfirmation(
                warningMessage: receipt.trimmedFootageWarning ?? PostSaveVerifier.trimmedWarningMessage
            )
        }
        return .proceedWithDelete
    }

    /// Returns strictly allowed recovery preset switches from `.cannotFit` / `TrimRequiredSheet`.
    /// `Share Copy` never allows switching to `Balanced 1080p` or `Max Save 720p`.
    public static func allowedTrimPresetSwitches(
        intent: VideoCompressionIntent,
        currentPreset: CompressionPreset
    ) -> [CompressionPreset] {
        switch intent {
        case .shareCopy:
            return currentPreset == .chat10MB ? [.email25MB] : []
        case .saveAndFreeSpace:
            return currentPreset == .chat10MB ? [.email25MB, .balanced1080p] : [.balanced1080p]
        }
    }

    /// Always runs the `.cannotFit` feasibility check for `Share Copy`, even when the source byte size is already under the target cap
    /// (for example, a 9 MB, 6-minute clip under `Chat 10 MB`), because `Share Copy` re-encodes above the 150 kbps minimum quality floor.
    public static func evaluateShareCopyFeasibility(
        preset: CompressionPreset,
        knownByteSize: Int64?,
        durationSeconds: TimeInterval,
        hasAudio: Bool,
        trimRange: TrimRange?
    ) -> ShareCopyCapEvaluation {
        _ = knownByteSize
        guard let cap = preset.targetCapBytes else {
            return .proceed
        }
        let effectiveDuration = trimRange?.durationSeconds ?? durationSeconds
        if case let .cannotFit(maxDur, target) = BitrateCalculator.calculate(
            durationSeconds: effectiveDuration,
            targetCapBytes: cap,
            hasAudio: hasAudio,
            sourceBytes: nil
        ) {
            return .presentTrimSheet(
                maxDurationSeconds: maxDur,
                targetCapBytes: target,
                allowedPresetSwitches: allowedTrimPresetSwitches(intent: .shareCopy, currentPreset: preset),
                exceededActualBytes: nil
            )
        }
        return .proceed
    }

    /// Routes post-encode `.exceededCap` in `Share Copy` directly into `TrimRequiredSheet` (never a dead-end `Retry` loop or `Balanced 1080p`).
    public static func evaluateShareCopyExceededCap(
        preset: CompressionPreset,
        sourceDurationSeconds: TimeInterval,
        attemptedDurationSeconds: TimeInterval,
        hasAudio: Bool,
        actualBytes: Int64,
        targetCapBytes: Int64
    ) -> ShareCopyCapEvaluation {
        let usableBits = floor(Double(max(1, targetCapBytes)) * BitrateCalculator.safetyHeadroom) * 8.0
        let minAudioBps = hasAudio ? BitrateCalculator.minimumAudioBitrateBps : 0
        let floorMax = max(1.0, floor(usableBits / Double(BitrateCalculator.minimumVideoBitrateBps + minAudioBps)))
        let safeAttempted = (attemptedDurationSeconds.isFinite && attemptedDurationSeconds > 0)
            ? attemptedDurationSeconds
            : max(1.0, sourceDurationSeconds)
        let denominator = Double(max(actualBytes, targetCapBytes + 1))
        let scaled = floor(safeAttempted * (Double(max(1, targetCapBytes)) * BitrateCalculator.safetyHeadroom) / denominator)
        let reducedUpper = safeAttempted > 1.0 ? max(1.0, floor(safeAttempted - 1.0)) : 1.0
        let recommendedMax = max(1.0, min(floorMax, min(reducedUpper, max(1.0, scaled))))
        return .presentTrimSheet(
            maxDurationSeconds: recommendedMax,
            targetCapBytes: targetCapBytes,
            allowedPresetSwitches: allowedTrimPresetSwitches(intent: .shareCopy, currentPreset: preset),
            exceededActualBytes: actualBytes
        )
    }

    /// Filters `failedQueueIDs` strictly to the non-empty IDs scoped on `.batchQueue(itemIDs:)`, preserving queue order.
    public static func scopedFailedBatchQueueIDs(
        targetIDs: [String],
        failedQueueIDs: [String]
    ) -> [String] {
        let allowed = Set(targetIDs.filter { !$0.isEmpty })
        guard !allowed.isEmpty else { return [] }
        var seen: Set<String> = []
        return failedQueueIDs.filter { id in
            !id.isEmpty && allowed.contains(id) && seen.insert(id).inserted
        }
    }

    /// Returns `true` only when the active error banner's recorded `ErrorBannerRetryTarget` has a matching retryable payload.
    public static func canRetryErrorBanner(
        target: ErrorBannerRetryTarget,
        failedQueueIDs: [String],
        retryableShareCopyAssetID: String?
    ) -> Bool {
        switch target {
        case .none:
            return false
        case let .shareCopy(videoID):
            return !videoID.isEmpty && retryableShareCopyAssetID == videoID
        case let .batchQueue(targetIDs):
            return !scopedFailedBatchQueueIDs(targetIDs: targetIDs, failedQueueIDs: failedQueueIDs).isEmpty
        }
    }

    /// Resolves the exact action for tapping `Retry` on the error banner so a `Share Copy` failure never re-queues a `Save & Free Space` job,
    /// and retrying a newly failed batch/library video B never restarts an older `.saveFailed` video A.
    public static func resolveErrorBannerRetry(
        target: ErrorBannerRetryTarget,
        failedQueueIDs: [String],
        retryableShareCopyAssetID: String?
    ) -> ErrorBannerRetryResolution {
        switch target {
        case .none:
            return .none
        case let .shareCopy(videoID):
            guard !videoID.isEmpty, retryableShareCopyAssetID == videoID else {
                return .none
            }
            return .retryShareCopy(videoID: videoID)
        case let .batchQueue(targetIDs):
            let scoped = scopedFailedBatchQueueIDs(targetIDs: targetIDs, failedQueueIDs: failedQueueIDs)
            guard !scoped.isEmpty else {
                return .none
            }
            return .retryBatchQueue(itemIDs: scoped)
        }
    }

    /// Resolves the exact `.saveFailed` queue item IDs to remove when tapping `Dismiss` on an error banner.
    public static func resolveErrorBannerDismissQueueRemovalIDs(
        target: ErrorBannerRetryTarget,
        failedQueueIDs: [String]
    ) -> [String] {
        switch target {
        case .none, .shareCopy:
            return []
        case let .batchQueue(targetIDs):
            return scopedFailedBatchQueueIDs(targetIDs: targetIDs, failedQueueIDs: failedQueueIDs)
        }
    }

    /// Computes the effective sRGB background `(r, g, b)` behind a thumbnail-overlaid `StatusBadgePill`
    /// given the underlying thumbnail pixel, `ShrinkrollPalette.surface` backing alpha, and translucent pill tint wash.
    public static func compositedOverlayBadgeBackgroundRGB(
        tintRGB: (Int, Int, Int),
        surfaceRGB: (Int, Int, Int),
        thumbnailRGB: (Int, Int, Int),
        surfaceBackingAlpha: Double = 1.0,
        pillWashAlpha: Double = 0.14,
        isIncreasedContrast: Bool = false
    ) -> (Int, Int, Int) {
        let clampedBacking = min(1.0, max(0.0, surfaceBackingAlpha))
        let effectiveWash = isIncreasedContrast ? 0.0 : min(1.0, max(0.0, pillWashAlpha))
        func blendChannel(_ fg: Int, _ bg: Double, _ alpha: Double) -> Double {
            Double(fg) * alpha + bg * (1.0 - alpha)
        }
        let afterBackingR = blendChannel(surfaceRGB.0, Double(thumbnailRGB.0), clampedBacking)
        let afterBackingG = blendChannel(surfaceRGB.1, Double(thumbnailRGB.1), clampedBacking)
        let afterBackingB = blendChannel(surfaceRGB.2, Double(thumbnailRGB.2), clampedBacking)
        return (
            Int(blendChannel(tintRGB.0, afterBackingR, effectiveWash).rounded()),
            Int(blendChannel(tintRGB.1, afterBackingG, effectiveWash).rounded()),
            Int(blendChannel(tintRGB.2, afterBackingB, effectiveWash).rounded())
        )
    }

    /// Swaps a `SimilarPhotoGroup` keeper to `newKeeperID`, atomically unqueuing the newly chosen keeper,
    /// removing its prior duplicate-dependency link, and reparenting all remaining queued duplicates in that group
    /// to `newKeeperID` (`FU-008` P2 invariant).
    public static func applyKeeperSwap(
        in group: SimilarPhotoGroup,
        newKeeperID: String,
        triageModel: SwipeTriageModel,
        bulkDuplicateKeeperByID: [String: String]
    ) -> KeeperSwapResult {
        guard !newKeeperID.isEmpty,
              newKeeperID != group.keeperID,
              group.items.contains(where: { $0.id == newKeeperID })
        else {
            return KeeperSwapResult(
                didSwap: false,
                updatedGroup: group,
                updatedTriageModel: triageModel,
                updatedDuplicateDependencies: bulkDuplicateKeeperByID
            )
        }

        let updatedGroup = group.swappingKeeper(to: newKeeperID)
        var updatedTriage = triageModel
        updatedTriage.clearQueuedDecision(for: newKeeperID)

        var updatedDeps = bulkDuplicateKeeperByID
        updatedDeps.removeValue(forKey: newKeeperID)

        for member in updatedGroup.items where member.id != newKeeperID {
            if updatedTriage.decisions[member.id] == .queueForRecentlyDeleted {
                updatedDeps[member.id] = newKeeperID
            } else if updatedDeps[member.id] != nil {
                updatedDeps.removeValue(forKey: member.id)
            }
        }

        return KeeperSwapResult(
            didSwap: true,
            updatedGroup: updatedGroup,
            updatedTriageModel: updatedTriage,
            updatedDuplicateDependencies: updatedDeps
        )
    }

    /// Formats a deterministic, filename-free Level 3 technical diagnostic string for a verification failure reason.
    public static func diagnosticCode(for reason: VerificationFailureReason) -> String {
        switch reason {
        case .missingSavedAsset:
            return "missingSavedAsset"
        case .invalidAssetIdentity:
            return "invalidAssetIdentity"
        case .notLocal:
            return "notLocal"
        case .notPlayableOrDecodable:
            return "notPlayableOrDecodable"
        case .zeroOrNegativeOutput:
            return "zeroOrNegativeOutput"
        case let .notSmallerThanOriginal(outputBytes, originalBytes):
            return "notSmallerThanOriginal(outputBytes: \(outputBytes), originalBytes: \(originalBytes))"
        case let .exceededTargetCap(actualBytes, targetCapBytes):
            return "exceededTargetCap(actualBytes: \(actualBytes), targetCapBytes: \(targetCapBytes))"
        case .invalidDuration:
            return "invalidDuration"
        case let .durationDrift(actualSeconds, expectedSeconds):
            let actual = actualSeconds.isFinite ? String(format: "%.2f", actualSeconds) : "nonFinite"
            let expected = expectedSeconds.isFinite ? String(format: "%.2f", expectedSeconds) : "nonFinite"
            return "durationDrift(actualSeconds: \(actual), expectedSeconds: \(expected))"
        case .missingSourceVideoTrack:
            return "missingSourceVideoTrack"
        case let .videoTrackCountMismatch(actual, expected):
            return "videoTrackCountMismatch(actual: \(actual), expected: \(expected))"
        case let .audioDropped(sourceAudioTracks):
            return "audioDropped(sourceAudioTracks: \(sourceAudioTracks))"
        case .creationDateMismatch:
            return "creationDateMismatch"
        case .locationMismatch:
            return "locationMismatch"
        case .unexpectedLocationRetained:
            return "unexpectedLocationRetained"
        case .captionMismatch:
            return "captionMismatch"
        case .favoriteMismatch:
            return "favoriteMismatch"
        case .albumMembershipMismatch:
            return "albumMembershipMismatch"
        }
    }

    /// Formats a safe, filename-free diagnostic summary for an `Error` using enum case names or `NSError` domain + code (never raw `localizedDescription`).
    public static func diagnosticSummary(for error: any Error) -> String {
        if error is CancellationError {
            return "CancellationError"
        }
        if let serviceError = error as? ShrinkrollServiceError {
            switch serviceError {
            case .assetNotFound:
                return "ShrinkrollServiceError.assetNotFound"
            case .assetNotFoundOrChanged:
                return "ShrinkrollServiceError.assetNotFoundOrChanged"
            case .userCancelled:
                return "ShrinkrollServiceError.userCancelled"
            case .inCloudRequiresDownload:
                return "ShrinkrollServiceError.inCloudRequiresDownload"
            case .downloadFailed:
                return "ShrinkrollServiceError.downloadFailed"
            case .saveFailed:
                return "ShrinkrollServiceError.saveFailed"
            case .ambiguousSave:
                return "ShrinkrollServiceError.ambiguousSave"
            case .encodeFailed:
                return "ShrinkrollServiceError.encodeFailed"
            case .invalidMedia:
                return "ShrinkrollServiceError.invalidMedia"
            case .metadataStripFailed:
                return "ShrinkrollServiceError.metadataStripFailed"
            case let .insufficientDiskSpace(requiredBytes, availableBytes):
                return "ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: \(requiredBytes), availableBytes: \(availableBytes))"
            }
        }
        let nsError = error as NSError
        let safeDomain = sanitizeDiagnosticText(nsError.domain)
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            let safeUnderlyingDomain = sanitizeDiagnosticText(underlying.domain)
            return "NSError(domain: \(safeDomain), code: \(nsError.code), underlyingDomain: \(safeUnderlyingDomain), underlyingCode: \(underlying.code))"
        }
        return "NSError(domain: \(safeDomain), code: \(nsError.code))"
    }

    /// Scrubs filesystem paths (including spaces and uncommon extensions), file URLs, quoted filenames, and bare media filenames from Level 3 diagnostic strings.
    public static func sanitizeDiagnosticText(_ raw: String) -> String {
        var scrubbed = raw
        let mediaExts = "mov|mp4|m4v|3gp|3g2|avi|mkv|webm|mts|m2ts|mpg|mpeg|wmv|flv|heic|heif|avif|jxl|jpe?g|png|gif|tiff?|webp|bmp|dng|raw|arw|cr2|cr3|nef|orf|raf|rw2|m4a|aac|wav|mp3|caf"
        let allFileExts = "\(mediaExts)|json|tmp|img|plist|sqlite|db|log|txt"
        let segWord = #"(?:(?!\.(?:"# + allFileExts + #")\b)[^\s/\r\n"'“”‘’()<>])+"#
        let dirWord = #"[^\s/\r\n"'“”‘’()<>]+"#

        // 1. Scrub `file://` URLs with spaces up to a known file extension, then any remaining non-whitespace `file://` URLs.
        if let spacedFileURLRegex = try? NSRegularExpression(
            pattern: "file:///(?:\(dirWord)(?:\\s+\(dirWord))*/)*\(segWord)(?:\\s+\(segWord))*\\.(?:\(allFileExts))\\b",
            options: [.caseInsensitive]
        ) {
            scrubbed = spacedFileURLRegex.stringByReplacingMatches(
                in: scrubbed,
                range: NSRange(scrubbed.startIndex..., in: scrubbed),
                withTemplate: "<local-file>"
            )
        }
        if let urlRegex = try? NSRegularExpression(pattern: #"file://[^\s"'“”‘’()<>]+"#, options: [.caseInsensitive]) {
            scrubbed = urlRegex.stringByReplacingMatches(
                in: scrubbed,
                range: NSRange(scrubbed.startIndex..., in: scrubbed),
                withTemplate: "<local-file>"
            )
        }

        // 2. Scrub Unix file paths containing spaces up to a known file extension (e.g., `/private/var/mobile/Trip to Doctor.3gp`),
        //    then any root-prefixed Unix path without spaces.
        if let spacedPathRegex = try? NSRegularExpression(
            pattern: "(?<![A-Za-z0-9_:])/(?:\(dirWord)(?:\\s+\(dirWord))*/)+\(segWord)(?:\\s+\(segWord))*\\.(?:\(allFileExts))\\b",
            options: [.caseInsensitive]
        ) {
            scrubbed = spacedPathRegex.stringByReplacingMatches(
                in: scrubbed,
                range: NSRange(scrubbed.startIndex..., in: scrubbed),
                withTemplate: "<local-path>"
            )
        }
        if let pathRegex = try? NSRegularExpression(
            pattern: #"/(?:Users|var|private|tmp|Volumes|System|Library|Applications|Containers)/[^\s"'“”‘’()<>]+"#
        ) {
            scrubbed = pathRegex.stringByReplacingMatches(
                in: scrubbed,
                range: NSRange(scrubbed.startIndex..., in: scrubbed),
                withTemplate: "<local-path>"
            )
        }

        // 3. Scrub quoted filenames (`“...”`, `‘...’`, `"..."`, `'...'`) while leaving English contractions (`couldn’t`, `couldn't`) intact.
        let quotedPatterns = [
            #"\u201C[^\u201D\r\n]+\u201D"#,
            #"\u2018(?:[^\u2018\u2019\r\n]|\u2019(?=[A-Za-z0-9]))+\u2019(?![A-Za-z0-9])"#,
            #""[^"\r\n]+""#,
            #"(?<![A-Za-z0-9])'(?:[^'\r\n]|'(?=[A-Za-z0-9]))+'(?![A-Za-z0-9])"#,
        ]
        for pattern in quotedPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                scrubbed = regex.stringByReplacingMatches(
                    in: scrubbed,
                    range: NSRange(scrubbed.startIndex..., in: scrubbed),
                    withTemplate: "<redacted-file>"
                )
            }
        }

        // 4. Scrub bare media filenames with extensions (`.mov`, `.mp4`, `.m4v`, `.heic`, `.heif`, `.jpg`, `.jpeg`, `.png`, `.dng`, `.raw`).
        if let bareMediaRegex = try? NSRegularExpression(
            pattern: #"[^\s"'“”‘’<>()/:]+\.(?:"# + mediaExts + #")\b"#,
            options: [.caseInsensitive]
        ) {
            scrubbed = bareMediaRegex.stringByReplacingMatches(
                in: scrubbed,
                range: NSRange(scrubbed.startIndex..., in: scrubbed),
                withTemplate: "<redacted-file>"
            )
        }

        return scrubbed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
