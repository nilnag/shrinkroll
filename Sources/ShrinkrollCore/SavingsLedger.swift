import Foundation

/// Overflow-safe ledger separating pending Recently Deleted savings from confirmed reclaimed storage.
public struct SavingsLedger: Sendable, Equatable, Codable {
    public private(set) var pendingBytes: Int64
    public private(set) var confirmedBytes: Int64

    private enum CodingKeys: String, CodingKey {
        case pendingBytes
        case confirmedBytes
    }

    public init(pendingBytes: Int64 = 0, confirmedBytes: Int64 = 0) {
        self.pendingBytes = max(0, pendingBytes)
        self.confirmedBytes = max(0, confirmedBytes)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let pending = try container.decode(Int64.self, forKey: .pendingBytes)
        let confirmed = try container.decode(Int64.self, forKey: .confirmedBytes)
        guard pending >= 0, confirmed >= 0 else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "SavingsLedger byte counters cannot be negative (pendingBytes: \(pending), confirmedBytes: \(confirmed))."
                )
            )
        }
        self.pendingBytes = pending
        self.confirmedBytes = confirmed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pendingBytes, forKey: .pendingBytes)
        try container.encode(confirmedBytes, forKey: .confirmedBytes)
    }

    public var totalPotentialBytes: Int64 {
        Self.saturatingAdd(pendingBytes, confirmedBytes)
    }

    public mutating func addPending(_ bytes: Int64) {
        guard bytes > 0 else { return }
        pendingBytes = Self.saturatingAdd(pendingBytes, bytes)
    }

    public mutating func movePendingToConfirmed(_ bytes: Int64) {
        guard bytes > 0 else { return }
        let moved = min(bytes, pendingBytes)
        pendingBytes -= moved
        confirmedBytes = Self.saturatingAdd(confirmedBytes, moved)
    }

    public mutating func discardPending(_ bytes: Int64) {
        guard bytes > 0 else { return }
        pendingBytes -= min(bytes, pendingBytes)
    }

    public func pendingSummary(formattedSize: String) -> String {
        "Pending (~\(formattedSize)) — frees up after emptying Recently Deleted"
    }

    public func formattedPendingSummary(using formatter: (Int64) -> String) -> String {
        pendingSummary(formattedSize: formatter(pendingBytes))
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : sum
    }
}

/// Atomic JSON persistence for `SavingsLedger`.
public struct SavingsLedgerStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func save(_ ledger: SavingsLedger) throws {
        let parentURL = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let data = try encoder.encode(ledger)
        try data.write(to: fileURL, options: .atomic)
    }

    public func load() throws -> SavingsLedger {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return SavingsLedger()
        }

        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(SavingsLedger.self, from: data)
    }
}
