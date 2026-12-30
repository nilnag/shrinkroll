import Foundation

/// Persisted specification for a single compression job, capturing source metadata and verification rules.
public struct CompressionJobSpec: Sendable, Equatable, Codable {
    public let preset: CompressionPreset
    public let codec: VideoCodec
    public let source: SourceMediaDescriptor
    public let expectation: EncodeExpectation

    public var originalAssetID: String { source.assetID }
    public var wasTrimmed: Bool { expectation.wasTrimmed }

    /// Rejects non-finite durations/coordinates, empty IDs, non-positive sizes, and out-of-bounds trim ranges
    /// so persisted queue JSON can never become unencodable.
    public var isValidForPersistence: Bool {
        guard !source.assetID.isEmpty, source.originalBytes > 0 else {
            return false
        }
        if let duration = source.durationSeconds, !(duration.isFinite && duration > 0) {
            return false
        }
        if let location = source.location, !location.isValid {
            return false
        }
        if let creationDate = source.creationDate,
           !creationDate.timeIntervalSinceReferenceDate.isFinite
        {
            return false
        }
        if let modificationDate = source.modificationDate,
           !modificationDate.timeIntervalSinceReferenceDate.isFinite
        {
            return false
        }
        if let trim = expectation.trimRange {
            guard trim.startSeconds.isFinite,
                  trim.endSeconds.isFinite,
                  trim.startSeconds >= 0,
                  trim.endSeconds > trim.startSeconds
            else {
                return false
            }
            if let duration = source.durationSeconds, trim.endSeconds > duration {
                return false
            }
        }
        return true
    }

    public init(
        preset: CompressionPreset,
        codec: VideoCodec,
        source: SourceMediaDescriptor,
        expectation: EncodeExpectation
    ) {
        self.preset = preset
        self.codec = codec
        self.source = source
        self.expectation = expectation
    }
}

public enum QueueItemState: Sendable, Equatable, Codable {
    case idle
    case scanning
    case queued
    case encoding(progress: Double)
    case savingToPhotos(placeholderAssetID: String?)
    case verifyingSavedAsset(savedAssetID: String)
    case readyForDeletePrompt(receipt: VerifiedSaveReceipt)
    case completed(savedBytes: Int64, keptBoth: Bool)
    case saveFailed(reason: String)
    case verificationFailed(savedAssetID: String, reasons: [VerificationFailureReason])
    case deleteDeclined(savedAssetID: String)
    case interruptedForRestart
    case interruptedDuringSave(placeholderAssetID: String?)
    case interruptedBetweenSaveAndDelete(
        savedAssetID: String,
        originalAssetID: String,
        receipt: VerifiedSaveReceipt?
    )
}

public struct QueueItemRecord: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public var job: CompressionJobSpec
    public var state: QueueItemState
    public var updatedAt: Date
    public var activeAttemptID: UUID?
    public var lastResolvedAttemptID: UUID?

    private enum CodingKeys: String, CodingKey {
        case id
        case job
        case state
        case updatedAt
        case activeAttemptID
        case lastResolvedAttemptID
    }

    public init(
        id: String,
        job: CompressionJobSpec,
        state: QueueItemState,
        updatedAt: Date,
        activeAttemptID: UUID? = nil,
        lastResolvedAttemptID: UUID? = nil
    ) {
        self.id = id
        self.job = job
        self.state = state
        self.updatedAt = updatedAt
        self.activeAttemptID = activeAttemptID
        self.lastResolvedAttemptID = lastResolvedAttemptID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.job = try container.decode(CompressionJobSpec.self, forKey: .job)
        self.state = try container.decode(QueueItemState.self, forKey: .state)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        self.activeAttemptID = try container.decodeIfPresent(UUID.self, forKey: .activeAttemptID)
        self.lastResolvedAttemptID = try container.decodeIfPresent(UUID.self, forKey: .lastResolvedAttemptID)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(job, forKey: .job)
        try container.encode(state, forKey: .state)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(activeAttemptID, forKey: .activeAttemptID)
        try container.encodeIfPresent(lastResolvedAttemptID, forKey: .lastResolvedAttemptID)
    }
}

public enum EnqueueResult: Sendable, Equatable {
    case enqueued
    case reEnqueued
    case ignoredAlreadyInFlight
    case rejectedInvalidJob
}

public enum QueueTransitionError: Error, Sendable, Equatable {
    case invalidTransition(from: QueueItemState, action: String)
    case verificationRequired
    case persistenceFailed(String)
}

/// Deterministic, Sendable state machine enforcing save-and-verify before any original deletion prompt.
public struct BatchQueueStateMachine: Sendable, Equatable, Codable {
    public private(set) var items: [String: QueueItemRecord]
    public private(set) var orderedIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case items
        case orderedIDs
    }

    public init(items: [String: QueueItemRecord] = [:], orderedIDs: [String] = []) {
        var validItems: [String: QueueItemRecord] = [:]
        validItems.reserveCapacity(items.count)
        for (key, record) in items {
            guard !key.isEmpty,
                  key == record.id,
                  record.job.originalAssetID == record.id,
                  Self.isValidRecordState(record)
            else {
                continue
            }
            validItems[key] = record
        }

        var seen: Set<String> = []
        var normalizedOrder: [String] = []
        normalizedOrder.reserveCapacity(validItems.count)

        for id in orderedIDs where validItems[id] != nil {
            if seen.insert(id).inserted {
                normalizedOrder.append(id)
            }
        }

        let orphans = validItems.keys.filter { !seen.contains($0) }.sorted()
        normalizedOrder.append(contentsOf: orphans)

        self.items = validItems
        self.orderedIDs = normalizedOrder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedItems = try container.decode([String: QueueItemRecord].self, forKey: .items)
        let decodedOrder = try container.decode([String].self, forKey: .orderedIDs)

        for (key, record) in decodedItems {
            guard !key.isEmpty,
                  key == record.id,
                  record.job.originalAssetID == record.id,
                  Self.isValidRecordState(record)
            else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: "Invalid QueueItemRecord for key '\(key)'."
                    )
                )
            }
        }

        var seen: Set<String> = []
        seen.reserveCapacity(decodedOrder.count)
        for id in decodedOrder {
            guard seen.insert(id).inserted else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: "Duplicate ID '\(id)' in orderedIDs."
                    )
                )
            }
            guard decodedItems[id] != nil else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: "Ghost ID '\(id)' in orderedIDs missing from items."
                    )
                )
            }
        }

        let orphans = decodedItems.keys.filter { !seen.contains($0) }.sorted()
        self.items = decodedItems
        self.orderedIDs = decodedOrder + orphans
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encode(orderedIDs, forKey: .orderedIDs)
    }

    public var orderedItems: [QueueItemRecord] {
        orderedIDs.compactMap { items[$0] }
    }

    @discardableResult
    public mutating func enqueue(job: CompressionJobSpec, now: Date = Date()) -> EnqueueResult {
        guard job.isValidForPersistence else {
            return .rejectedInvalidJob
        }
        let id = job.originalAssetID
        guard !id.isEmpty else {
            return .ignoredAlreadyInFlight
        }

        if let existing = items[id] {
            switch existing.state {
            case .idle, .completed, .deleteDeclined, .saveFailed:
                items[id] = QueueItemRecord(
                    id: id,
                    job: job,
                    state: .queued,
                    updatedAt: now
                )
                return .reEnqueued
            default:
                return .ignoredAlreadyInFlight
            }
        }

        orderedIDs.append(id)
        items[id] = QueueItemRecord(
            id: id,
            job: job,
            state: .queued,
            updatedAt: now
        )
        return .enqueued
    }

    /// Pins or clears the active save attempt UUID on a queued record for attempt-matched crash recovery.
    public mutating func setActiveAttemptID(_ attemptID: UUID?, for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "setActiveAttemptID(missing:\(id))")
        }
        record.activeAttemptID = attemptID
        record.updatedAt = now
        items[id] = record
    }

    /// Transitions an item strictly along legal edges. Direct transitions to `readyForDeletePrompt` are always rejected.
    public mutating func transition(_ id: String, to nextState: QueueItemState, now: Date = Date()) throws {
        if case .readyForDeletePrompt = nextState {
            throw QueueTransitionError.verificationRequired
        }

        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "transition(missing:\(id))")
        }

        let resolvedNextState = try validateTransition(for: id, from: record.state, to: nextState)
        record.state = resolvedNextState
        switch resolvedNextState {
        case .saveFailed:
            if let aid = record.activeAttemptID {
                record.lastResolvedAttemptID = aid
            }
            record.activeAttemptID = nil
        case .interruptedForRestart, .queued:
            record.activeAttemptID = nil
        default:
            break
        }
        record.updatedAt = now
        items[id] = record
    }

    /// Runs `PostSaveVerifier` directly against the persisted `CompressionJobSpec` and advances to
    /// `readyForDeletePrompt(receipt:)` or `verificationFailed(savedAssetID:reasons:)`.
    @discardableResult
    public mutating func verifyAndAdvance(
        for id: String,
        saved: SavedAssetDescriptor?,
        effectiveFavorite: Bool? = nil,
        effectiveUserAlbumIDs: [String]? = nil,
        now: Date = Date()
    ) throws -> VerificationOutcome {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "verifyAndAdvance(missing:\(id))")
        }

        let expectedSavedAssetID: String
        switch record.state {
        case let .verifyingSavedAsset(currentID):
            expectedSavedAssetID = currentID
        case let .interruptedBetweenSaveAndDelete(currentID, originalAssetID, _):
            guard originalAssetID == id else {
                throw QueueTransitionError.invalidTransition(
                    from: record.state,
                    action: "verifyAndAdvance(originalAssetIDMismatch)"
                )
            }
            expectedSavedAssetID = currentID
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "verifyAndAdvance")
        }

        if let saved, saved.assetID != expectedSavedAssetID {
            throw QueueTransitionError.invalidTransition(
                from: record.state,
                action: "verifyAndAdvance(savedAssetIDMismatch)"
            )
        }

        let verificationSource: SourceMediaDescriptor
        if effectiveFavorite != nil || effectiveUserAlbumIDs != nil {
            let src = record.job.source
            verificationSource = SourceMediaDescriptor(
                assetID: src.assetID,
                kind: src.kind,
                originalBytes: src.originalBytes,
                durationSeconds: src.durationSeconds,
                videoTrackCount: src.videoTrackCount,
                audioTrackCount: src.audioTrackCount,
                creationDate: src.creationDate,
                location: src.location,
                caption: src.caption,
                modificationDate: src.modificationDate,
                pixelWidth: src.pixelWidth,
                pixelHeight: src.pixelHeight,
                sourceRevisionFingerprint: src.sourceRevisionFingerprint,
                isFavorite: effectiveFavorite ?? src.isFavorite,
                userAlbumIDs: effectiveUserAlbumIDs ?? src.userAlbumIDs,
                isHDR: src.isHDR,
                hdrTransferFunction: src.hdrTransferFunction
            )
        } else {
            verificationSource = record.job.source
        }

        let outcome = PostSaveVerifier.verify(
            source: verificationSource,
            saved: saved,
            expectation: record.job.expectation
        )

        record.updatedAt = now
        switch outcome {
        case let .passed(receipt):
            record.state = .readyForDeletePrompt(receipt: receipt)
        case let .failed(reasons):
            record.state = .verificationFailed(savedAssetID: expectedSavedAssetID, reasons: reasons)
        }

        items[id] = record
        return outcome
    }

    public mutating func markDeleteAccepted(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "markDeleteAccepted(missing:\(id))")
        }

        guard case let .readyForDeletePrompt(receipt) = record.state else {
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markDeleteAccepted")
        }

        record.state = .completed(savedBytes: receipt.savedBytes, keptBoth: false)
        if let aid = record.activeAttemptID {
            record.lastResolvedAttemptID = aid
        }
        record.activeAttemptID = nil
        record.updatedAt = now
        items[id] = record
    }

    public mutating func markKeepBoth(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "markKeepBoth(missing:\(id))")
        }

        switch record.state {
        case .readyForDeletePrompt, .interruptedBetweenSaveAndDelete:
            record.state = .completed(savedBytes: 0, keptBoth: true)
            if let aid = record.activeAttemptID {
                record.lastResolvedAttemptID = aid
            }
            record.activeAttemptID = nil
            record.updatedAt = now
            items[id] = record
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markKeepBoth")
        }
    }

    public mutating func markDeleteDeclined(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "markDeleteDeclined(missing:\(id))")
        }

        let savedAssetID: String
        switch record.state {
        case let .readyForDeletePrompt(receipt):
            savedAssetID = receipt.savedAssetID
        case let .interruptedBetweenSaveAndDelete(savedID, _, _):
            savedAssetID = savedID
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markDeleteDeclined")
        }

        record.state = .deleteDeclined(savedAssetID: savedAssetID)
        if let aid = record.activeAttemptID {
            record.lastResolvedAttemptID = aid
        }
        record.activeAttemptID = nil
        record.updatedAt = now
        items[id] = record
    }

    public mutating func markOriginalAlreadyDeleted(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(
                from: .idle,
                action: "markOriginalAlreadyDeleted(missing:\(id))"
            )
        }

        guard case let .interruptedBetweenSaveAndDelete(_, _, receipt) = record.state else {
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markOriginalAlreadyDeleted")
        }

        record.state = .completed(savedBytes: receipt?.savedBytes ?? 0, keptBoth: false)
        if let aid = record.activeAttemptID {
            record.lastResolvedAttemptID = aid
        }
        record.activeAttemptID = nil
        record.updatedAt = now
        items[id] = record
    }

    public mutating func markSaveFailed(for id: String, reason: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "markSaveFailed(missing:\(id))")
        }

        switch record.state {
        case .queued, .encoding, .savingToPhotos:
            record.state = .saveFailed(reason: reason)
            if let aid = record.activeAttemptID {
                record.lastResolvedAttemptID = aid
            }
            record.activeAttemptID = nil
            record.updatedAt = now
            items[id] = record
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markSaveFailed")
        }
    }

    public mutating func resolveDefectiveCopy(for id: String, requeue: Bool, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "resolveDefectiveCopy(missing:\(id))")
        }

        guard case .verificationFailed = record.state else {
            throw QueueTransitionError.invalidTransition(from: record.state, action: "resolveDefectiveCopy")
        }

        if requeue {
            if let aid = record.activeAttemptID {
                record.lastResolvedAttemptID = aid
            }
            record.state = .queued
            record.activeAttemptID = nil
            record.updatedAt = now
            items[id] = record
        } else {
            items.removeValue(forKey: id)
            orderedIDs.removeAll { $0 == id }
        }
    }

    public mutating func removeItem(for id: String) throws {
        guard let record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "removeItem(missing:\(id))")
        }

        switch record.state {
        case .idle, .completed, .deleteDeclined, .saveFailed:
            items.removeValue(forKey: id)
            orderedIDs.removeAll { $0 == id }
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "removeItem")
        }
    }

    /// Cancels and removes a paused (`.interruptedForRestart`) or waiting (`.queued`) item before any Photos save occurs.
    public mutating func cancelInterruptedOrQueued(for id: String) throws {
        guard let record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "cancelInterruptedOrQueued(missing:\(id))")
        }

        switch record.state {
        case .interruptedForRestart, .queued:
            items.removeValue(forKey: id)
            orderedIDs.removeAll { $0 == id }
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "cancelInterruptedOrQueued")
        }
    }

    public mutating func restartInterrupted(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "restartInterrupted(missing:\(id))")
        }

        guard case .interruptedForRestart = record.state else {
            throw QueueTransitionError.invalidTransition(from: record.state, action: "restartInterrupted")
        }

        record.state = .queued
        record.activeAttemptID = nil
        record.updatedAt = now
        items[id] = record
    }

    /// Idempotently recovers in-flight items after app termination without blindly re-encoding assets that may already be saved.
    @discardableResult
    public mutating func recoverOnLaunch(now: Date = Date()) -> [String] {
        var recoveredIDs: [String] = []

        for id in orderedIDs {
            guard var record = items[id] else { continue }

            switch record.state {
            case .encoding:
                record.state = .interruptedForRestart
                record.updatedAt = now
                items[id] = record
                recoveredIDs.append(id)

            case let .savingToPhotos(placeholder):
                record.state = .interruptedDuringSave(placeholderAssetID: placeholder)
                record.updatedAt = now
                items[id] = record
                recoveredIDs.append(id)

            case let .verifyingSavedAsset(savedID):
                record.state = .interruptedBetweenSaveAndDelete(
                    savedAssetID: savedID,
                    originalAssetID: id,
                    receipt: nil
                )
                record.updatedAt = now
                items[id] = record
                recoveredIDs.append(id)

            case let .readyForDeletePrompt(receipt):
                record.state = .interruptedBetweenSaveAndDelete(
                    savedAssetID: receipt.savedAssetID,
                    originalAssetID: id,
                    receipt: receipt
                )
                record.updatedAt = now
                items[id] = record
                recoveredIDs.append(id)

            default:
                break
            }
        }

        return recoveredIDs
    }

    private func validateTransition(
        for id: String,
        from current: QueueItemState,
        to next: QueueItemState
    ) throws -> QueueItemState {
        switch (current, next) {
        case (.idle, .scanning),
             (.idle, .queued),
             (.scanning, .queued),
             (.scanning, .idle),
             (.queued, .saveFailed),
             (.encoding, .saveFailed),
             (.encoding, .interruptedForRestart),
             (.savingToPhotos, .saveFailed),
             (.interruptedDuringSave, .interruptedForRestart),
             (.saveFailed, .queued),
             (.interruptedForRestart, .queued):
            return next

        case let (.queued, .encoding(progress)),
             let (.encoding, .encoding(progress)):
            guard progress.isFinite else {
                throw QueueTransitionError.invalidTransition(from: current, action: "encoding(nonFiniteProgress)")
            }
            return .encoding(progress: min(max(progress, 0.0), 1.0))

        case let (.encoding, .savingToPhotos(placeholder)):
            if let placeholder, placeholder.isEmpty {
                throw QueueTransitionError.invalidTransition(from: current, action: "savingToPhotos(emptyPlaceholder)")
            }
            return next

        case (.savingToPhotos(placeholderAssetID: nil), .savingToPhotos(placeholderAssetID: let nextPlaceholder?)):
            guard !nextPlaceholder.isEmpty else {
                throw QueueTransitionError.invalidTransition(from: current, action: "savingToPhotos(emptyPlaceholder)")
            }
            return .savingToPhotos(placeholderAssetID: nextPlaceholder)

        case (.savingToPhotos(let placeholder), .interruptedDuringSave(let nextPlaceholder))
            where placeholder == nextPlaceholder:
            return next

        case (.savingToPhotos(let placeholder), .verifyingSavedAsset(let savedAssetID)),
             (.interruptedDuringSave(let placeholder), .verifyingSavedAsset(let savedAssetID)):
            guard !savedAssetID.isEmpty, savedAssetID != id else {
                throw QueueTransitionError.invalidTransition(
                    from: current,
                    action: "verifyingSavedAsset(invalidSavedAssetID)"
                )
            }
            if let placeholder, savedAssetID != placeholder {
                throw QueueTransitionError.invalidTransition(
                    from: current,
                    action: "verifyingSavedAsset(placeholderMismatch)"
                )
            }
            return next

        case (.verifyingSavedAsset(let savedAssetID), .interruptedBetweenSaveAndDelete(let nextSavedID, let nextOriginalID, nil))
            where savedAssetID == nextSavedID && nextOriginalID == id:
            return next

        case (.readyForDeletePrompt(let receipt), .interruptedBetweenSaveAndDelete(let nextSavedID, let nextOriginalID, let nextReceipt))
            where receipt.savedAssetID == nextSavedID && nextOriginalID == id && nextReceipt == receipt:
            return next

        case (.interruptedBetweenSaveAndDelete(let savedAssetID, let originalAssetID, _), .verifyingSavedAsset(let nextSavedID))
            where savedAssetID == nextSavedID && originalAssetID == id:
            return next

        default:
            throw QueueTransitionError.invalidTransition(from: current, action: "transition(to:\(next))")
        }
    }

    private static func isValidRecordState(_ record: QueueItemRecord) -> Bool {
        guard record.job.isValidForPersistence,
              record.updatedAt.timeIntervalSinceReferenceDate.isFinite
        else {
            return false
        }
        switch record.state {
        case .idle, .scanning, .queued, .saveFailed, .interruptedForRestart:
            return true

        case let .encoding(progress):
            return progress.isFinite && (0.0...1.0).contains(progress)

        case let .savingToPhotos(placeholder), let .interruptedDuringSave(placeholder):
            return placeholder.map { !$0.isEmpty } ?? true

        case let .verifyingSavedAsset(savedID),
             let .verificationFailed(savedID, _),
             let .deleteDeclined(savedID):
            return !savedID.isEmpty && savedID != record.id

        case let .readyForDeletePrompt(receipt):
            return receipt.originalAssetID == record.id
                && receipt.savedAssetID != record.id
                && receipt.wasTrimmed == record.job.wasTrimmed
                && receipt.verifiedTrimRange == record.job.expectation.trimRange
                && receipt.savedBytes > 0
                && receipt.savedBytes < record.job.source.originalBytes

        case let .completed(savedBytes, keptBoth):
            return savedBytes >= 0
                && savedBytes < record.job.source.originalBytes
                && (!keptBoth || savedBytes == 0)

        case let .interruptedBetweenSaveAndDelete(savedAssetID, originalAssetID, receipt):
            guard !savedAssetID.isEmpty,
                  savedAssetID != record.id,
                  originalAssetID == record.id
            else {
                return false
            }
            if let receipt {
                return receipt.originalAssetID == record.id
                    && receipt.savedAssetID == savedAssetID
                    && receipt.wasTrimmed == record.job.wasTrimmed
                    && receipt.verifiedTrimRange == record.job.expectation.trimRange
                    && receipt.savedBytes > 0
                    && receipt.savedBytes < record.job.source.originalBytes
            }
            return true
        }
    }
}

/// Atomic ISO-8601 JSON store for `BatchQueueStateMachine` preserving fractional-second timestamps.
public struct QueuePersistenceStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func save(_ machine: BatchQueueStateMachine) throws {
        do {
            let parentURL = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, encoder in
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                var container = encoder.singleValueContainer()
                try container.encode(formatter.string(from: date))
            }

            let data = try encoder.encode(machine)
            try data.write(to: fileURL, options: .atomic)
        } catch let error as QueueTransitionError {
            throw error
        } catch {
            throw QueueTransitionError.persistenceFailed(error.localizedDescription)
        }
    }

    public func load() throws -> BatchQueueStateMachine {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return BatchQueueStateMachine()
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { decoder in
                let container = try decoder.singleValueContainer()
                let value = try container.decode(String.self)

                let fractional = ISO8601DateFormatter()
                fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                if let date = fractional.date(from: value) {
                    return date
                }

                let standard = ISO8601DateFormatter()
                standard.formatOptions = [.withInternetDateTime]
                if let date = standard.date(from: value) {
                    return date
                }

                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid ISO-8601 date string: \(value)"
                )
            }
            return try decoder.decode(BatchQueueStateMachine.self, from: data)
        } catch let error as QueueTransitionError {
            throw error
        } catch {
            throw QueueTransitionError.persistenceFailed(error.localizedDescription)
        }
    }
}
