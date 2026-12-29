import Foundation
import os

/// Persisted record of a newly created Photos placeholder before `performChanges` completes,
/// enabling crash recovery without losing track of newly written copies.
public struct PendingSaveJournalEntry: Sendable, Equatable, Codable {
    public let attemptID: UUID
    public let originalAssetID: String
    public let placeholderAssetID: String
    public let recordedAt: Date

    public init(
        attemptID: UUID,
        originalAssetID: String,
        placeholderAssetID: String,
        recordedAt: Date = Date()
    ) {
        self.attemptID = attemptID
        self.originalAssetID = originalAssetID
        self.placeholderAssetID = placeholderAssetID
        self.recordedAt = recordedAt
    }
}

/// Thread-safe, atomic JSON journal for tracking in-flight Photos asset creations.
public final class PlaceholderJournalStore: Sendable {
    public let fileURL: URL
    private let lock = OSAllocatedUnfairLock<Void>()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func record(_ entry: PendingSaveJournalEntry) throws {
        guard !entry.originalAssetID.isEmpty,
              !entry.placeholderAssetID.isEmpty,
              entry.recordedAt.timeIntervalSinceReferenceDate.isFinite
        else {
            throw ShrinkrollServiceError.saveFailed("Invalid placeholder journal entry.")
        }

        try lock.withLock {
            var entries = try self.readEntriesUnlocked()
            entries.removeAll {
                $0.originalAssetID == entry.originalAssetID || $0.attemptID == entry.attemptID
            }
            entries.append(entry)
            try self.writeEntriesUnlocked(entries)
        }
    }

    public func remove(originalAssetID: String) throws {
        guard !originalAssetID.isEmpty else { return }

        try lock.withLock {
            guard FileManager.default.fileExists(atPath: self.fileURL.path) else {
                return
            }
            var entries = try self.readEntriesUnlocked()
            let originalCount = entries.count
            entries.removeAll { $0.originalAssetID == originalAssetID }
            guard entries.count != originalCount else { return }
            try self.writeEntriesUnlocked(entries)
        }
    }

    public func remove(attemptID: UUID) throws {
        try lock.withLock {
            guard FileManager.default.fileExists(atPath: self.fileURL.path) else {
                return
            }
            var entries = try self.readEntriesUnlocked()
            let originalCount = entries.count
            entries.removeAll { $0.attemptID == attemptID }
            guard entries.count != originalCount else { return }
            try self.writeEntriesUnlocked(entries)
        }
    }

    public func loadAll() throws -> [PendingSaveJournalEntry] {
        try lock.withLock {
            try self.readEntriesUnlocked()
        }
    }

    /// Preflights parent directory creation, existing journal integrity, and write access before starting a Photos change block.
    internal func preflightWritability() throws {
        try lock.withLock {
            let parentURL = self.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)
            _ = try self.readEntriesUnlocked()
            let probeURL = parentURL.appendingPathComponent(".shrinkroll-journal-probe-\(UUID().uuidString).tmp")
            defer { try? FileManager.default.removeItem(at: probeURL) }
            try Data("ok".utf8).write(to: probeURL, options: .atomic)
        }
    }

    // MARK: - Private Helpers (Caller Holds Lock)

    private func readEntriesUnlocked() throws -> [PendingSaveJournalEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([PendingSaveJournalEntry].self, from: data)
        } catch {
            // Atomically back up corrupt journal and remove the broken file so subsequent records succeed cleanly.
            let backupURL = fileURL
                .deletingLastPathComponent()
                .appendingPathComponent("shrinkroll-placeholders.corrupt.json")
            if let raw = try? Data(contentsOf: fileURL) {
                try? raw.write(to: backupURL, options: .atomic)
            }
            try? FileManager.default.removeItem(at: fileURL)
            throw ShrinkrollServiceError.saveFailed(
                "Placeholder journal was unreadable and backed up to shrinkroll-placeholders.corrupt.json."
            )
        }
    }

    private func writeEntriesUnlocked(_ entries: [PendingSaveJournalEntry]) throws {
        let parentURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
    }
}
