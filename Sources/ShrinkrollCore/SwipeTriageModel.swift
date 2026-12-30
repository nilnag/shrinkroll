import Foundation

/// Persisted review outcome for a single photo item in swipe triage.
public enum TriageDecision: String, Sendable, Equatable, Codable {
    case keep
    case queueForRecentlyDeleted
}

/// Explicit 1:1 action mapping so VoiceOver and button controls mirror swipe gestures.
public enum TriageAction: String, Sendable, Equatable {
    case keep
    case queueForRecentlyDeleted
    case undo
}

/// Lightweight value model for a triageable photo grouped by month key (e.g. `"2026-11"`).
public struct TriageItem: Sendable, Equatable, Identifiable, Codable {
    public let id: String
    public let monthKey: String
    public let byteSize: Int64?
    public let isScreenshot: Bool

    public init(
        id: String,
        monthKey: String,
        byteSize: Int64? = nil,
        isScreenshot: Bool = false
    ) {
        self.id = id
        self.monthKey = monthKey
        self.byteSize = byteSize
        self.isScreenshot = isScreenshot
    }
}

/// Pure, undoable state machine for month-by-month swipe triage and accessible button review.
public struct SwipeTriageModel: Sendable, Equatable {
    private struct UndoEntry: Sendable, Equatable {
        let itemID: String
        let monthKey: String
        let previousDecision: TriageDecision?
    }

    public private(set) var items: [TriageItem]
    public private(set) var decisions: [String: TriageDecision]
    private var undoStack: [UndoEntry]

    public init(
        items: [TriageItem] = [],
        decisions: [String: TriageDecision] = [:]
    ) {
        var seen: Set<String> = []
        var deduplicated: [TriageItem] = []
        deduplicated.reserveCapacity(items.count)
        for item in items where seen.insert(item.id).inserted {
            deduplicated.append(item)
        }
        self.items = deduplicated
        self.decisions = decisions
        self.undoStack = []
    }

    /// Unique month keys ordered newest first.
    public var months: [String] {
        Array(Set(items.map(\.monthKey))).sorted(by: >)
    }

    /// Asset identifiers queued for iOS Recently Deleted, preserving item order without duplicates.
    public var queuedAssetIDs: [String] {
        assetIDs(matching: .queueForRecentlyDeleted)
    }

    /// Asset identifiers explicitly kept, preserving item order without duplicates.
    public var keptAssetIDs: [String] {
        assetIDs(matching: .keep)
    }

    /// Returns the next undecided item overall or inside `monthKey`.
    public func currentItem(inMonth monthKey: String? = nil) -> TriageItem? {
        items.first { item in
            matchesMonth(item, monthKey: monthKey) && decisions[item.id] == nil
        }
    }

    /// Returns how many undecided items remain overall or inside `monthKey`.
    public func remainingCount(inMonth monthKey: String? = nil) -> Int {
        items.reduce(into: 0) { count, item in
            if matchesMonth(item, monthKey: monthKey) && decisions[item.id] == nil {
                count += 1
            }
        }
    }

    /// Performs an explicit triage action and returns a concise VoiceOver announcement string.
    @discardableResult
    public mutating func perform(
        _ action: TriageAction,
        for itemID: String? = nil,
        inMonth monthKey: String? = nil
    ) -> String {
        switch action {
        case .undo:
            if let monthKey {
                guard let index = undoStack.lastIndex(where: { $0.monthKey == monthKey }) else {
                    return "Nothing to undo in this month."
                }
                let entry = undoStack.remove(at: index)
                decisions[entry.itemID] = entry.previousDecision
                return "Undid last action."
            }
            guard let entry = undoStack.popLast() else {
                return "Nothing to undo."
            }
            decisions[entry.itemID] = entry.previousDecision
            return "Undid last action."

        case .keep, .queueForRecentlyDeleted:
            let targetItem: TriageItem?
            if let itemID {
                guard let matched = items.first(where: { $0.id == itemID }) else {
                    return "No photo selected."
                }
                if let monthKey, matched.monthKey != monthKey {
                    return "Item is not in selected month."
                }
                targetItem = matched
            } else {
                targetItem = currentItem(inMonth: monthKey)
            }

            guard let target = targetItem else {
                return "No photos left to review."
            }

            undoStack.append(
                UndoEntry(
                    itemID: target.id,
                    monthKey: target.monthKey,
                    previousDecision: decisions[target.id]
                )
            )
            let newDecision: TriageDecision = (action == .keep) ? .keep : .queueForRecentlyDeleted
            decisions[target.id] = newDecision

            let remaining = remainingCount(inMonth: monthKey)
            switch action {
            case .keep:
                return "Kept photo. \(remaining) left."
            case .queueForRecentlyDeleted:
                return "Queued for Recently Deleted. \(remaining) left."
            case .undo:
                return "Undid last action."
            }
        }
    }

    /// Unqueues `itemID` if it was queued for `Recently Deleted` and prunes queued undo snapshots for `itemID`
    /// so a newly promoted Similar keeper cannot remain queued or be silently re-queued via Undo.
    public mutating func clearQueuedDecision(for itemID: String) {
        if decisions[itemID] == .queueForRecentlyDeleted {
            decisions.removeValue(forKey: itemID)
        }
        undoStack.removeAll { $0.itemID == itemID }
    }

    /// Maps horizontal drag translation to a triage action.
    /// Left (`<= -threshold`) queues for Recently Deleted; right (`>= threshold`) keeps; otherwise returns `nil`.
    @discardableResult
    public mutating func mapSwipe(
        translationX: Double,
        threshold: Double = 80,
        inMonth monthKey: String? = nil
    ) -> String? {
        guard threshold > 0, threshold.isFinite, translationX.isFinite else {
            return nil
        }
        guard currentItem(inMonth: monthKey) != nil else {
            return nil
        }

        if translationX <= -threshold {
            return perform(.queueForRecentlyDeleted, for: nil, inMonth: monthKey)
        }
        if translationX >= threshold {
            return perform(.keep, for: nil, inMonth: monthKey)
        }
        return nil
    }

    private func matchesMonth(_ item: TriageItem, monthKey: String?) -> Bool {
        guard let monthKey else { return true }
        return item.monthKey == monthKey
    }

    private func assetIDs(matching decision: TriageDecision) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in items where decisions[item.id] == decision {
            if seen.insert(item.id).inserted {
                result.append(item.id)
            }
        }
        return result
    }
}
