import Foundation

/// Explicit top-level video workflows separating temporary Share Sheet copies from Photos library replacements.
public enum VideoCompressionIntent: String, Sendable, CaseIterable, Codable, Equatable {
    case shareCopy
    case saveAndFreeSpace

    public var displayName: String {
        switch self {
        case .shareCopy: return "Share Copy"
        case .saveAndFreeSpace: return "Save & Free Space"
        }
    }

    public var availablePresets: [CompressionPreset] {
        switch self {
        case .shareCopy:
            return [.chat10MB, .email25MB]
        case .saveAndFreeSpace:
            return CompressionPreset.allCases
        }
    }

    public func normalizedPreset(_ preset: CompressionPreset) -> CompressionPreset {
        availablePresets.contains(preset) ? preset : .chat10MB
    }
}

/// Compression presets using decimal megabytes (`1 MB = 1_000_000 bytes`) to match messaging and email upload caps.
public enum CompressionPreset: String, Sendable, CaseIterable, Codable, Equatable {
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
    case invalidOutput(actualBytes: Int64)
}

/// Pure, deterministic bitrate planner and post-encode size-cap verifier for Shrinkroll.
public enum BitrateCalculator: Sendable {
    /// Reserve 8% headroom for container overhead and VBR encoder spikes.
    public static let safetyHeadroom: Double = 0.92
    public static let minimumVideoBitrateBps: Int = 150_000
    public static let minimumAudioBitrateBps: Int = 64_000
    public static let defaultAudioBitrateBps: Int = 96_000
    public static let retryScaleFactor: Double = 0.85

    /// Returns `true` when the source asset is already within the requested byte cap and should not be upscaled.
    public static func isAlreadyWithinCap(sourceBytes: Int64, targetCapBytes: Int64) -> Bool {
        sourceBytes > 0 && targetCapBytes > 0 && sourceBytes <= targetCapBytes
    }

    /// Computes deterministic target bitrates for a strict decimal byte cap.
    /// Returns `.cannotFit(maxDurationSeconds:targetBytes:)` whenever the clip cannot fit above the minimum bitrate floor.
    public static func calculate(
        durationSeconds: TimeInterval,
        targetCapBytes: Int64,
        hasAudio: Bool,
        sourceBytes: Int64? = nil
    ) -> BitrateCalculationResult {
        guard targetCapBytes > 0, durationSeconds > 0, durationSeconds.isFinite else {
            return .cannotFit(maxDurationSeconds: 0, targetBytes: max(0, targetCapBytes))
        }

        let usableBytes = floor(Double(targetCapBytes) * safetyHeadroom)
        let usableBits = usableBytes * 8.0
        let minAudioBps = hasAudio ? minimumAudioBitrateBps : 0
        let preferredAudioBps = hasAudio ? defaultAudioBitrateBps : 0

        let maxDuration = floor(usableBits / Double(minimumVideoBitrateBps + minAudioBps))
        var totalBudgetBps = usableBits / durationSeconds
        var byteCeiling = Int64(usableBytes)

        if let sourceBytes, sourceBytes > 0, Double(sourceBytes) < usableBytes {
            let sourceBudgetBps = floor((Double(sourceBytes) * 8.0) / durationSeconds)
            totalBudgetBps = min(totalBudgetBps, sourceBudgetBps)
            byteCeiling = min(byteCeiling, sourceBytes)
        }

        guard totalBudgetBps >= Double(minimumVideoBitrateBps + minAudioBps) else {
            return .cannotFit(maxDurationSeconds: maxDuration, targetBytes: targetCapBytes)
        }

        let audioBps = (totalBudgetBps >= Double(minimumVideoBitrateBps + preferredAudioBps))
            ? preferredAudioBps
            : minAudioBps
        let maxVideoBps = Double(Int.max / 2)
        let rawVideoBps = min(floor(totalBudgetBps - Double(audioBps)), maxVideoBps)
        let videoBps = max(minimumVideoBitrateBps, min(Int(rawVideoBps), Int.max / 2))

        let rawEstimatedDouble = ceil((Double(videoBps + audioBps) * durationSeconds) / 8.0)
        let clampedEstimatedBytes: Int64
        if !rawEstimatedDouble.isFinite || rawEstimatedDouble >= Double(byteCeiling) {
            clampedEstimatedBytes = byteCeiling
        } else {
            clampedEstimatedBytes = Int64(rawEstimatedDouble)
        }

        return .fit(
            videoBitrateBps: videoBps,
            audioBitrateBps: audioBps,
            estimatedBytes: clampedEstimatedBytes
        )
    }

    /// Post-encode gate required because average encoder bitrate is not a hard container-size guarantee.
    /// Strictly enforces at most a single retry when `isRetry` is `true`.
    public static func verifyEncodedSize(
        actualBytes: Int64,
        targetCapBytes: Int64,
        usedVideoBitrateBps: Int,
        isRetry: Bool
    ) -> PostEncodeCapResult {
        guard actualBytes > 0 else {
            return .invalidOutput(actualBytes: actualBytes)
        }
        guard targetCapBytes > 0 else {
            return .exceededCap(actualBytes: actualBytes, targetCapBytes: targetCapBytes)
        }
        if actualBytes <= targetCapBytes {
            return .compliant(actualBytes: actualBytes, targetCapBytes: targetCapBytes)
        }
        if isRetry {
            return .exceededCap(actualBytes: actualBytes, targetCapBytes: targetCapBytes)
        }
        let clampedRetryBps = min(floor(Double(usedVideoBitrateBps) * retryScaleFactor), Double(Int.max / 2))
        let retryBps = Int(clampedRetryBps)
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

/// Supported video codecs for Shrinkroll exports.
public enum VideoCodec: String, Sendable, CaseIterable, Codable, Equatable {
    case hevc
    case h264

    public var displayName: String {
        switch self {
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        }
    }
}

/// Resolution ceiling and bitrate defaults for a compression preset and codec pairing.
public struct PresetEncodeProfile: Sendable, Equatable {
    public let preset: CompressionPreset
    public let maxLongEdgePixels: Int?
    public let defaultVideoBitrateBps: Int?
    public let defaultAudioBitrateBps: Int

    public init(
        preset: CompressionPreset,
        maxLongEdgePixels: Int?,
        defaultVideoBitrateBps: Int?,
        defaultAudioBitrateBps: Int
    ) {
        self.preset = preset
        self.maxLongEdgePixels = maxLongEdgePixels
        self.defaultVideoBitrateBps = defaultVideoBitrateBps
        self.defaultAudioBitrateBps = defaultAudioBitrateBps
    }

    /// Returns `true` when encoding HDR source media with the selected codec will convert HDR to SDR.
    public func requiresHDRToSDRWarning(
        sourceIsHDR: Bool,
        codec: VideoCodec,
        hasUnknownHDRColorProfile: Bool = false
    ) -> Bool {
        sourceIsHDR && (codec == .h264 || hasUnknownHDRColorProfile)
    }
}

extension CompressionPreset {
    /// Returns the encoding profile (resolution ceiling and bitrate defaults) for the given codec.
    public func encodeProfile(for codec: VideoCodec) -> PresetEncodeProfile {
        switch self {
        case .chat10MB:
            return PresetEncodeProfile(
                preset: self,
                maxLongEdgePixels: 1280,
                defaultVideoBitrateBps: nil,
                defaultAudioBitrateBps: BitrateCalculator.defaultAudioBitrateBps
            )
        case .email25MB:
            return PresetEncodeProfile(
                preset: self,
                maxLongEdgePixels: 1920,
                defaultVideoBitrateBps: nil,
                defaultAudioBitrateBps: BitrateCalculator.defaultAudioBitrateBps
            )
        case .balanced1080p:
            return PresetEncodeProfile(
                preset: self,
                maxLongEdgePixels: 1920,
                defaultVideoBitrateBps: codec == .hevc ? 4_500_000 : 7_500_000,
                defaultAudioBitrateBps: 128_000
            )
        case .maxSave720p:
            return PresetEncodeProfile(
                preset: self,
                maxLongEdgePixels: 1280,
                defaultVideoBitrateBps: codec == .hevc ? 2_000_000 : 3_200_000,
                defaultAudioBitrateBps: 96_000
            )
        }
    }
}

/// Formats byte counts strictly in base-10 SI decimal units (`1 KB = 1_000 B`, `1 MB = 1_000_000 B`, etc.).
public enum DecimalByteFormatter: Sendable {
    public static let bytesPerKB: Int64 = 1_000
    public static let bytesPerMB: Int64 = 1_000_000
    public static let bytesPerGB: Int64 = 1_000_000_000
    public static let bytesPerTB: Int64 = 1_000_000_000_000

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Formats `bytes` with explicit decimal units (never ambiguous binary MiB/GiB).
    /// Negative values are formatted with a leading `-` without trapping on `Int64.min`.
    public static func format(_ bytes: Int64) -> String {
        let sign = bytes < 0 ? "-" : ""
        let magnitude = bytes.magnitude

        if magnitude < UInt64(bytesPerKB) {
            return "\(sign)\(magnitude) B"
        }

        let kb = Double(magnitude) / Double(bytesPerKB)
        if magnitude < UInt64(bytesPerMB), (kb * 10.0).rounded() < 10_000.0 {
            return sign + String(format: "%.1f KB", locale: posixLocale, kb)
        }

        let mb = Double(magnitude) / Double(bytesPerMB)
        if magnitude < UInt64(bytesPerGB), (mb * 10.0).rounded() < 10_000.0 {
            return sign + String(format: "%.1f MB", locale: posixLocale, mb)
        }

        let gb = Double(magnitude) / Double(bytesPerGB)
        if magnitude < UInt64(bytesPerTB), (gb * 100.0).rounded() < 100_000.0 {
            return sign + String(format: "%.2f GB", locale: posixLocale, gb)
        }

        let tb = Double(magnitude) / Double(bytesPerTB)
        return sign + String(format: "%.2f TB", locale: posixLocale, tb)
    }
}

/// Validated time range within a source media item.
public struct TrimRange: Sendable, Equatable, Codable {
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval

    private enum CodingKeys: String, CodingKey {
        case startSeconds
        case endSeconds
    }

    public var durationSeconds: TimeInterval {
        endSeconds - startSeconds
    }

    /// Creates a validated trim range within `0...sourceDuration`.
    /// Returns `nil` for non-finite values, negative `startSeconds`, `endSeconds <= startSeconds`, or `endSeconds > sourceDuration`.
    public init?(startSeconds: TimeInterval, endSeconds: TimeInterval, sourceDuration: TimeInterval) {
        guard startSeconds.isFinite,
              endSeconds.isFinite,
              sourceDuration.isFinite,
              sourceDuration > 0,
              startSeconds >= 0,
              endSeconds > startSeconds,
              endSeconds <= sourceDuration
        else {
            return nil
        }
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decode(TimeInterval.self, forKey: .startSeconds)
        let end = try container.decode(TimeInterval.self, forKey: .endSeconds)
        guard start.isFinite, end.isFinite, start >= 0, end > start else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "Invalid TrimRange: startSeconds (\(start)) and endSeconds (\(end)) must be finite with 0 <= startSeconds < endSeconds."
                )
            )
        }
        self.startSeconds = start
        self.endSeconds = end
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(startSeconds, forKey: .startSeconds)
        try container.encode(endSeconds, forKey: .endSeconds)
    }

    /// Returns a range starting at `0` clamped to `min(maxDuration, sourceDuration)`, or `nil` if inputs are invalid.
    public static func clampToMaxDuration(
        maxDuration: TimeInterval,
        sourceDuration: TimeInterval
    ) -> TrimRange? {
        guard maxDuration.isFinite,
              sourceDuration.isFinite,
              maxDuration > 0,
              sourceDuration > 0
        else {
            return nil
        }
        let clampedEnd = min(maxDuration, sourceDuration)
        return TrimRange(
            startSeconds: 0,
            endSeconds: clampedEnd,
            sourceDuration: sourceDuration
        )
    }
}
