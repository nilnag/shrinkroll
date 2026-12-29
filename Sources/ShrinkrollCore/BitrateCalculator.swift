import Foundation

/// Compression presets using decimal megabytes (`1 MB = 1_000_000 bytes`) to match messaging and email upload caps.
public enum CompressionPreset: String, Sendable, CaseIterable, Equatable {
    case chat10MB
    case email25MB
    case balanced1080p
    case maxSave720p

    public var displayName: String {
        switch self {
        case .chat10MB: return "Chat 10 MB"
        case .email25MB: return "Email 25 MB"
        case .balanced1080p: return "Balanced 1080p"
        case .maxSave720p: return "Max Save 720p"
        }
    }

    /// Strict decimal byte ceiling for target-size presets, or `nil` for quality-based presets.
    public var targetCapBytes: Int64? {
        switch self {
        case .chat10MB: return 10_000_000
        case .email25MB: return 25_000_000
        case .balanced1080p, .maxSave720p: return nil
        }
    }
}

public enum BitrateCalculationResult: Equatable, Sendable {
    case fit(videoBitrateBps: Int, audioBitrateBps: Int, estimatedBytes: Int64)
    case cannotFit(maxDurationSeconds: TimeInterval, targetBytes: Int64)
}

public enum PostEncodeCapResult: Equatable, Sendable {
    case compliant(actualBytes: Int64, targetCapBytes: Int64)
    case retryRecommended(retryVideoBitrateBps: Int, actualBytes: Int64, targetCapBytes: Int64)
    case exceededCap(actualBytes: Int64, targetCapBytes: Int64)
}

/// Pure, deterministic bitrate planner and post-encode size-cap verifier for Shrinkroll.
public enum BitrateCalculator: Sendable {
    /// Reserve 8% headroom for container overhead and VBR encoder spikes.
    public static let safetyHeadroom: Double = 0.92
    public static let minimumVideoBitrateBps: Int = 150_000
    public static let minimumAudioBitrateBps: Int = 64_000
    public static let defaultAudioBitrateBps: Int = 96_000
    public static let retryScaleFactor: Double = 0.85

    /// Computes deterministic target bitrates for a strict decimal byte cap.
    /// Returns `.cannotFit(maxDurationSeconds:targetBytes:)` whenever the clip cannot fit above the minimum bitrate floor.
    public static func calculate(
        durationSeconds: TimeInterval,
        targetCapBytes: Int64,
        hasAudio: Bool
    ) -> BitrateCalculationResult {
        guard targetCapBytes > 0, durationSeconds > 0, durationSeconds.isFinite else {
            return .cannotFit(maxDurationSeconds: 0, targetBytes: max(0, targetCapBytes))
        }

        let usableBytes = floor(Double(targetCapBytes) * safetyHeadroom)
        let usableBits = usableBytes * 8.0
        let minAudioBps = hasAudio ? minimumAudioBitrateBps : 0
        let preferredAudioBps = hasAudio ? defaultAudioBitrateBps : 0

        let maxDuration = floor(usableBits / Double(minimumVideoBitrateBps + minAudioBps))
        let totalBudgetBps = usableBits / durationSeconds

        guard totalBudgetBps >= Double(minimumVideoBitrateBps + minAudioBps) else {
            return .cannotFit(maxDurationSeconds: maxDuration, targetBytes: targetCapBytes)
        }

        let audioBps = (totalBudgetBps >= Double(minimumVideoBitrateBps + preferredAudioBps))
            ? preferredAudioBps
            : minAudioBps
        let videoBps = max(minimumVideoBitrateBps, Int(floor(totalBudgetBps - Double(audioBps))))
        let rawEstimatedBytes = Int64(ceil((Double(videoBps + audioBps) * durationSeconds) / 8.0))
        let clampedEstimatedBytes = min(rawEstimatedBytes, Int64(usableBytes))

        return .fit(
            videoBitrateBps: videoBps,
            audioBitrateBps: audioBps,
            estimatedBytes: clampedEstimatedBytes
        )
    }

    /// Post-encode gate required because average encoder bitrate is not a hard container-size guarantee.
    public static func verifyEncodedSize(
        actualBytes: Int64,
        targetCapBytes: Int64,
        usedVideoBitrateBps: Int
    ) -> PostEncodeCapResult {
        if actualBytes <= targetCapBytes {
            return .compliant(actualBytes: actualBytes, targetCapBytes: targetCapBytes)
        }
        let retryBps = Int(floor(Double(usedVideoBitrateBps) * retryScaleFactor))
        if retryBps >= minimumVideoBitrateBps {
            return .retryRecommended(
                retryVideoBitrateBps: retryBps,
                actualBytes: actualBytes,
                targetCapBytes: targetCapBytes
            )
        }
        return .exceededCap(actualBytes: actualBytes, targetCapBytes: targetCapBytes)
    }
}
