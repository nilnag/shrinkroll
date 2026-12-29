import Foundation

/// Inputs describing whether the app may ask for a single App Store review prompt.
public struct ReviewPromptContext: Sendable, Equatable {
    public let isDebugBuild: Bool
    public let isTestFlightOrProvisioned: Bool
    public let hasPromptedBefore: Bool
    public let hadErrorOrCancellation: Bool
    public let verifiedSavedBytes: Int64

    public init(
        isDebugBuild: Bool,
        isTestFlightOrProvisioned: Bool,
        hasPromptedBefore: Bool,
        hadErrorOrCancellation: Bool,
        verifiedSavedBytes: Int64
    ) {
        self.isDebugBuild = isDebugBuild
        self.isTestFlightOrProvisioned = isTestFlightOrProvisioned
        self.hasPromptedBefore = hasPromptedBefore
        self.hadErrorOrCancellation = hadErrorOrCancellation
        self.verifiedSavedBytes = verifiedSavedBytes
    }
}

/// Gate result for the zero-nag, one-time review prompt policy.
public enum ReviewPromptDecision: Sendable, Equatable {
    case requestReview
    case suppress(reason: String)
}

/// Pure policy ensuring at most one App Store review prompt in production after verified savings.
/// Callers must only consume the persisted `hasPromptedBefore` flag when `evaluate(_:)` returns `.requestReview`.
public enum ReviewPromptPolicy: Sendable {
    /// Minimum verified savings required before asking (100 decimal MB).
    public static let minimumVerifiedSavedBytes: Int64 = 100_000_000

    public static func evaluate(_ ctx: ReviewPromptContext) -> ReviewPromptDecision {
        if ctx.isDebugBuild {
            return .suppress(reason: "debug_build")
        }
        if ctx.isTestFlightOrProvisioned {
            return .suppress(reason: "testflight_or_provisioned")
        }
        if ctx.hasPromptedBefore {
            return .suppress(reason: "already_prompted")
        }
        if ctx.hadErrorOrCancellation {
            return .suppress(reason: "error_or_cancellation")
        }
        if ctx.verifiedSavedBytes < minimumVerifiedSavedBytes {
            return .suppress(reason: "below_minimum_savings")
        }
        return .requestReview
    }
}
