import Foundation

public enum QueueItemState: Sendable, Equatable, Codable {
    case idle
    case scanning
    case queued
    case encoding(progress: Double)
    case savingToPhotos
    case verifyingSavedAsset(savedAssetID: String)
    case readyForDeletePrompt(savedAssetID: String, originalAssetID: String, savedBytes: Int64, wasTrimmed: Bool)
    case completed(savedBytes: Int64, keptBoth: Bool)
    case saveFailed(reason: String)
    case verificationFailed(savedAssetID: String, reasons: [VerificationFailureReason])
    case deleteDeclined(savedAssetID: String)
    case interruptedForRestart
    case interruptedBetweenSaveAndDelete(savedAssetID: String, originalAssetID: String, savedBytes: Int64, wasTrimmed: Bool)
}

public struct QueueItemRecord: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public var state: QueueItemState
    public var wasTrimmed: Bool
    public var updatedAt: Date

    public init(id: String, state: QueueItemState, wasTrimmed: Bool, updatedAt: Date) {
        self.id = id
        self.state = state
        self.wasTrimmed = wasTrimmed
        self.updatedAt = updatedAt
    }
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

    public init(items: [String: QueueItemRecord] = [:], orderedIDs: [String] = []) {
        self.items = items
        self.orderedIDs = orderedIDs
    }

    public var orderedItems: [QueueItemRecord] {
        orderedIDs.compactMap { items[$0] }
    }

    public mutating func enqueue(originalAssetID: String, wasTrimmed: Bool, now: Date = Date()) {
        if let existing = items[originalAssetID] {
            if case .idle = existing.state {
                items[originalAssetID] = QueueItemRecord(
                    id: originalAssetID,
                    state: .queued,
                    wasTrimmed: wasTrimmed,
                    updatedAt: now
                )
            }
            return
        }

        orderedIDs.append(originalAssetID)
        items[originalAssetID] = QueueItemRecord(
            id: originalAssetID,
            state: .queued,
            wasTrimmed: wasTrimmed,
            updatedAt: now
        )
    }

    /// Transitions an item strictly along legal edges. Direct transitions to `readyForDeletePrompt` are always rejected.
    public mutating func transition(_ id: String, to nextState: QueueItemState, now: Date = Date()) throws {
        if case .readyForDeletePrompt = nextState {
            throw QueueTransitionError.verificationRequired
        }

        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "transition(missing:\(id))")
        }

        let resolvedNextState = try validateTransition(from: record.state, to: nextState)
        record.state = resolvedNextState
        record.updatedAt = now
        items[id] = record
    }

    /// Applies a `PostSaveVerifier` outcome to advance an item into `readyForDeletePrompt` or `verificationFailed`.
    public mutating func applyVerification(
        for id: String,
        savedAssetID: String,
        outcome: VerificationOutcome,
        wasTrimmed: Bool,
        now: Date = Date()
    ) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "applyVerification(missing:\(id))")
        }

        let expectedSavedAssetID: String
        switch record.state {
        case let .verifyingSavedAsset(currentID):
            expectedSavedAssetID = currentID
        case let .interruptedBetweenSaveAndDelete(currentID, _, _, _):
            expectedSavedAssetID = currentID
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "applyVerification")
        }

        guard savedAssetID == expectedSavedAssetID else {
            throw QueueTransitionError.invalidTransition(
                from: record.state,
                action: "applyVerification(savedAssetIDMismatch)"
            )
        }

        record.wasTrimmed = wasTrimmed
        record.updatedAt = now

        switch outcome {
        case let .passed(savedBytes, _, _):
            record.state = .readyForDeletePrompt(
                savedAssetID: savedAssetID,
                originalAssetID: id,
                savedBytes: savedBytes,
                wasTrimmed: wasTrimmed
            )
        case let .failed(reasons):
            record.state = .verificationFailed(savedAssetID: savedAssetID, reasons: reasons)
        }

        items[id] = record
    }

    public mutating func markDeleteAccepted(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "markDeleteAccepted(missing:\(id))")
        }

        guard case let .readyForDeletePrompt(_, _, savedBytes, _) = record.state else {
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markDeleteAccepted")
        }

        record.state = .completed(savedBytes: savedBytes, keptBoth: false)
        record.updatedAt = now
        items[id] = record
    }

    public mutating func markDeleteDeclined(for id: String, now: Date = Date()) throws {
        guard var record = items[id] else {
            throw QueueTransitionError.invalidTransition(from: .idle, action: "markDeleteDeclined(missing:\(id))")
        }

        guard case let .readyForDeletePrompt(savedAssetID, _, _, _) = record.state else {
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markDeleteDeclined")
        }

        record.state = .deleteDeclined(savedAssetID: savedAssetID)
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
            record.updatedAt = now
            items[id] = record
        default:
            throw QueueTransitionError.invalidTransition(from: record.state, action: "markSaveFailed")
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
        record.updatedAt = now
        items[id] = record
    }

    /// Recovers in-flight items after app termination without blindly re-encoding assets that may already be saved.
    @discardableResult
    public mutating func recoverOnLaunch(now: Date = Date()) -> [String] {
        var recoveredIDs: [String] = []

        for id in orderedIDs {
            guard var record = items[id] else { continue }

            switch record.state {
            case .encoding, .savingToPhotos:
                record.state = .interruptedForRestart
                record.updatedAt = now
                items[id] = record
                recoveredIDs.append(id)

            case let .readyForDeletePrompt(savedAssetID, originalAssetID, savedBytes, wasTrimmed):
                record.state = .interruptedBetweenSaveAndDelete(
                    savedAssetID: savedAssetID,
                    originalAssetID: originalAssetID,
                    savedBytes: savedBytes,
                    wasTrimmed: wasTrimmed
                )
                record.updatedAt = now
                items[id] = record
                recoveredIDs.append(id)

            case let .verifyingSavedAsset(savedAssetID):
                record.state = .interruptedBetweenSaveAndDelete(
                    savedAssetID: savedAssetID,
                    originalAssetID: id,
                    savedBytes: 0,
                    wasTrimmed: record.wasTrimmed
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

    private func validateTransition(from current: QueueItemState, to next: QueueItemState) throws -> QueueItemState {
        switch (current, next) {
        case (.idle, .scanning),
             (.idle, .queued),
             (.scanning, .queued),
             (.scanning, .idle),
             (.queued, .saveFailed),
             (.encoding, .savingToPhotos),
             (.encoding, .saveFailed),
             (.encoding, .interruptedForRestart),
             (.savingToPhotos, .verifyingSavedAsset),
             (.savingToPhotos, .saveFailed),
             (.savingToPhotos, .interruptedForRestart),
             (.saveFailed, .queued),
             (.verificationFailed, .queued),
             (.interruptedForRestart, .queued):
            return next

        case let (.queued, .encoding(progress)),
             let (.encoding, .encoding(progress)):
            guard progress.isFinite else {
                throw QueueTransitionError.invalidTransition(from: current, action: "encoding(nonFiniteProgress)")
            }
            return .encoding(progress: min(max(progress, 0.0), 1.0))

        case let (.verifyingSavedAsset(savedAssetID), .interruptedBetweenSaveAndDelete(nextSavedID, _, _, _))
            where savedAssetID == nextSavedID:
            return next

        case let (.readyForDeletePrompt(savedAssetID, _, _, _), .interruptedBetweenSaveAndDelete(nextSavedID, _, _, _))
            where savedAssetID == nextSavedID:
            return next

        case let (.interruptedBetweenSaveAndDelete(savedAssetID, _, _, _), .verifyingSavedAsset(nextSavedID))
            where savedAssetID == nextSavedID:
            return next

        case let (.readyForDeletePrompt(_, _, savedBytes, _), .completed(nextSavedBytes, true))
            where savedBytes == nextSavedBytes:
            return next

        default:
            throw QueueTransitionError.invalidTransition(from: current, action: "transition(to:\(next))")
        }
    }
}

/// Atomic ISO-8601 JSON store for `BatchQueueStateMachine`.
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
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]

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
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(BatchQueueStateMachine.self, from: data)
        } catch let error as QueueTransitionError {
            throw error
        } catch {
            throw QueueTransitionError.persistenceFailed(error.localizedDescription)
        }
    }
}
