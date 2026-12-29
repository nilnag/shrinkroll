import XCTest
@testable import ShrinkrollCore

final class BitrateCalculatorTests: XCTestCase {
    func testDecimalCapsFitValidDurations() {
        let cases: [(CompressionPreset, TimeInterval)] = [
            (.chat10MB, 5),
            (.chat10MB, 60),
            (.chat10MB, 300),
            (.email25MB, 5),
            (.email25MB, 60),
            (.email25MB, 300),
        ]

        for (preset, duration) in cases {
            guard let cap = preset.targetCapBytes else {
                return XCTFail("Expected targetCapBytes on \(preset)")
            }
            let result = BitrateCalculator.calculate(
                durationSeconds: duration,
                targetCapBytes: cap,
                hasAudio: true
            )
            switch result {
            case let .fit(videoBps, audioBps, estimatedBytes):
                XCTAssertGreaterThanOrEqual(videoBps, BitrateCalculator.minimumVideoBitrateBps)
                XCTAssertGreaterThanOrEqual(audioBps, BitrateCalculator.minimumAudioBitrateBps)
                XCTAssertLessThanOrEqual(estimatedBytes, cap)
            case let .cannotFit(maxDuration, targetBytes):
                XCTFail("Expected fit for \(preset) @ \(duration)s, got cannotFit(max=\(maxDuration)s, cap=\(targetBytes))")
            }
        }
    }

    func testLongClipReturnsCannotFitWithTrimGuidance() {
        for cap in [Int64(10_000_000), Int64(25_000_000)] {
            let result = BitrateCalculator.calculate(
                durationSeconds: 3_600,
                targetCapBytes: cap,
                hasAudio: true
            )
            guard case let .cannotFit(maxDuration, targetBytes) = result else {
                return XCTFail("Expected cannotFit for 3600s clip under \(cap) bytes")
            }
            XCTAssertEqual(targetBytes, cap)
            XCTAssertGreaterThan(maxDuration, 0)
            XCTAssertLessThan(maxDuration, 3_600)
        }
    }

    func testSilentClipAllocatesZeroAudioBitrate() {
        let result = BitrateCalculator.calculate(
            durationSeconds: 60,
            targetCapBytes: 10_000_000,
            hasAudio: false
        )
        guard case let .fit(videoBps, audioBps, estimatedBytes) = result else {
            return XCTFail("Expected fit for silent 60s clip")
        }
        XCTAssertEqual(audioBps, 0)
        XCTAssertGreaterThan(videoBps, BitrateCalculator.minimumVideoBitrateBps)
        XCTAssertLessThanOrEqual(estimatedBytes, 10_000_000)
    }

    func testInvalidInputsAndExtremeBudgetsFailOrClampSafely() {
        XCTAssertEqual(
            BitrateCalculator.calculate(durationSeconds: 0, targetCapBytes: 10_000_000, hasAudio: true),
            .cannotFit(maxDurationSeconds: 0, targetBytes: 10_000_000)
        )
        XCTAssertEqual(
            BitrateCalculator.calculate(durationSeconds: -12, targetCapBytes: 10_000_000, hasAudio: true),
            .cannotFit(maxDurationSeconds: 0, targetBytes: 10_000_000)
        )

        // Tiny duration + huge cap must not trap on Int conversion overflow.
        let extreme = BitrateCalculator.calculate(
            durationSeconds: 1e-12,
            targetCapBytes: Int64.max,
            hasAudio: false
        )
        guard case let .fit(videoBps, _, _) = extreme else {
            return XCTFail("Expected clamped fit for extreme finite budget")
        }
        XCTAssertGreaterThanOrEqual(videoBps, BitrateCalculator.minimumVideoBitrateBps)
        XCTAssertLessThanOrEqual(videoBps, Int.max / 2)
    }

    func testSourceBytesCapAndAlreadyWithinCapPreventUpscaling() {
        XCTAssertTrue(BitrateCalculator.isAlreadyWithinCap(sourceBytes: 4_000_000, targetCapBytes: 10_000_000))
        XCTAssertTrue(BitrateCalculator.isAlreadyWithinCap(sourceBytes: 10_000_000, targetCapBytes: 10_000_000))
        XCTAssertFalse(BitrateCalculator.isAlreadyWithinCap(sourceBytes: 10_000_001, targetCapBytes: 10_000_000))
        XCTAssertFalse(BitrateCalculator.isAlreadyWithinCap(sourceBytes: 0, targetCapBytes: 10_000_000))

        let capped = BitrateCalculator.calculate(
            durationSeconds: 5,
            targetCapBytes: 10_000_000,
            hasAudio: true,
            sourceBytes: 4_000_000
        )
        guard case let .fit(_, _, estimatedBytes) = capped else {
            return XCTFail("Expected fit capped by sourceBytes")
        }
        XCTAssertLessThanOrEqual(estimatedBytes, 4_000_000)
    }

    func testPostEncodeCapGateEnforcesSingleRetryFloorAndInvalidOutput() {
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 0, targetCapBytes: 10_000_000, usedVideoBitrateBps: 500_000, isRetry: false),
            .invalidOutput(actualBytes: 0)
        )
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: -42, targetCapBytes: 10_000_000, usedVideoBitrateBps: 500_000, isRetry: true),
            .invalidOutput(actualBytes: -42)
        )
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 9_950_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 500_000, isRetry: false),
            .compliant(actualBytes: 9_950_000, targetCapBytes: 10_000_000)
        )

        // First overshoot above floor recommends exactly one 0.85x retry.
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 10_200_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 1_000_000, isRetry: false),
            .retryRecommended(retryVideoBitrateBps: 850_000, actualBytes: 10_200_000, targetCapBytes: 10_000_000)
        )
        // Second overshoot (isRetry == true) MUST return .exceededCap even far above minimum bitrate floor.
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 10_200_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 850_000, isRetry: true),
            .exceededCap(actualBytes: 10_200_000, targetCapBytes: 10_000_000)
        )
        // First overshoot whose 0.85x retry would fall below floor returns .exceededCap immediately.
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 10_200_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 160_000, isRetry: false),
            .exceededCap(actualBytes: 10_200_000, targetCapBytes: 10_000_000)
        )
        // Invalid cap never reports compliant.
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 500, targetCapBytes: 0, usedVideoBitrateBps: 500_000, isRetry: false),
            .exceededCap(actualBytes: 500, targetCapBytes: 0)
        )
    }
}
