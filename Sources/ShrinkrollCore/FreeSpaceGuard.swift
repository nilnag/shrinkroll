import Foundation

/// Outcome of checking available disk space before starting an encode.
public enum FreeSpaceStatus: Sendable, Equatable {
    case sufficient(requiredBytes: Int64, availableBytes: Int64)
    case insufficient(requiredBytes: Int64, availableBytes: Int64, shortfallBytes: Int64)
}

/// Guards against out-of-space encode failures by enforcing a safety multiplier and hard floor.
public enum FreeSpaceGuard: Sendable {
    /// Minimum free space required regardless of how small the estimated output is (250 MB decimal).
    public static let minimumFloorBytes: Int64 = 250_000_000
    /// Headroom multiplier covering temporary files, remux buffers, and encoder spikes.
    public static let safetyMultiplier: Double = 2.5

    /// Computes required free bytes as `max(ceil(estimated * 2.5), 250_000_000)`, clamped safely to `Int64.max`.
    public static func requiredBytes(forEstimatedOutputBytes estimated: Int64) -> Int64 {
        guard estimated > 0 else {
            return minimumFloorBytes
        }

        let scaled = ceil(Double(estimated) * safetyMultiplier)
        // Double(Int64.max) rounds up to 2^63, so any finite value strictly less than it converts without trapping.
        guard scaled.isFinite, scaled < Double(Int64.max) else {
            return Int64.max
        }

        return max(Int64(scaled), minimumFloorBytes)
    }

    /// Evaluates whether `availableBytes` satisfies the required free space for `estimatedOutputBytes`.
    /// Negative `availableBytes` values are clamped to `0` so `availableBytes + shortfallBytes == requiredBytes`.
    public static func evaluate(
        availableBytes: Int64,
        estimatedOutputBytes: Int64
    ) -> FreeSpaceStatus {
        let required = requiredBytes(forEstimatedOutputBytes: estimatedOutputBytes)
        let safeAvailable = max(0, availableBytes)

        if safeAvailable >= required {
            return .sufficient(requiredBytes: required, availableBytes: safeAvailable)
        }

        return .insufficient(
            requiredBytes: required,
            availableBytes: safeAvailable,
            shortfallBytes: required - safeAvailable
        )
    }
}
