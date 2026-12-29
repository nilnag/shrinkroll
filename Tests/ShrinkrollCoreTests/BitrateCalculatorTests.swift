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

    func testInvalidInputsFailSafely() {
        XCTAssertEqual(
            BitrateCalculator.calculate(durationSeconds: 0, targetCapBytes: 10_000_000, hasAudio: true),
            .cannotFit(maxDurationSeconds: 0, targetBytes: 10_000_000)
        )
        XCTAssertEqual(
            BitrateCalculator.calculate(durationSeconds: -12, targetCapBytes: 10_000_000, hasAudio: true),
            .cannotFit(maxDurationSeconds: 0, targetBytes: 10_000_000)
        )
    }

    func testPostEncodeCapGateHandlesComplianceRetryAndFloorFailure() {
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 9_950_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 500_000),
            .compliant(actualBytes: 9_950_000, targetCapBytes: 10_000_000)
        )
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 10_200_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 500_000),
            .retryRecommended(retryVideoBitrateBps: 425_000, actualBytes: 10_200_000, targetCapBytes: 10_000_000)
        )
        XCTAssertEqual(
            BitrateCalculator.verifyEncodedSize(actualBytes: 10_200_000, targetCapBytes: 10_000_000, usedVideoBitrateBps: 160_000),
            .exceededCap(actualBytes: 10_200_000, targetCapBytes: 10_000_000)
        )
    }
}
