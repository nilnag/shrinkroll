import XCTest
@testable import ShrinkrollCore

final class CompressionEligibilityTests: XCTestCase {
    func testVideoCodecDisplayNames() {
        XCTAssertEqual(VideoCodec.hevc.displayName, "HEVC")
        XCTAssertEqual(VideoCodec.h264.displayName, "H.264")
        XCTAssertEqual(VideoCodec.allCases, [.hevc, .h264])
    }

    func testPresetEncodeProfilesAndHDRWarning() {
        let balancedHEVC = CompressionPreset.balanced1080p.encodeProfile(for: .hevc)
        XCTAssertEqual(balancedHEVC.maxLongEdgePixels, 1920)
        XCTAssertEqual(balancedHEVC.defaultVideoBitrateBps, 4_500_000)
        XCTAssertEqual(balancedHEVC.defaultAudioBitrateBps, 128_000)
        XCTAssertFalse(balancedHEVC.requiresHDRToSDRWarning(sourceIsHDR: true, codec: .hevc))
        XCTAssertFalse(balancedHEVC.requiresHDRToSDRWarning(sourceIsHDR: false, codec: .h264))

        let balancedH264 = CompressionPreset.balanced1080p.encodeProfile(for: .h264)
        XCTAssertEqual(balancedH264.defaultVideoBitrateBps, 7_500_000)
        XCTAssertTrue(balancedH264.requiresHDRToSDRWarning(sourceIsHDR: true, codec: .h264))

        let maxSaveHEVC = CompressionPreset.maxSave720p.encodeProfile(for: .hevc)
        XCTAssertEqual(maxSaveHEVC.maxLongEdgePixels, 1280)
        XCTAssertEqual(maxSaveHEVC.defaultVideoBitrateBps, 2_000_000)
        XCTAssertEqual(maxSaveHEVC.defaultAudioBitrateBps, 96_000)

        let maxSaveH264 = CompressionPreset.maxSave720p.encodeProfile(for: .h264)
        XCTAssertEqual(maxSaveH264.defaultVideoBitrateBps, 3_200_000)

        XCTAssertNil(CompressionPreset.chat10MB.encodeProfile(for: .hevc).defaultVideoBitrateBps)
        XCTAssertNil(CompressionPreset.email25MB.encodeProfile(for: .h264).defaultVideoBitrateBps)
    }

    func testDecimalByteFormatterUnitsRoundingPromotionAndInt64Min() {
        XCTAssertEqual(DecimalByteFormatter.format(0), "0 B")
        XCTAssertEqual(DecimalByteFormatter.format(999), "999 B")
        XCTAssertEqual(DecimalByteFormatter.format(1_000), "1.0 KB")
        XCTAssertEqual(DecimalByteFormatter.format(999_950), "1.0 MB")
        XCTAssertEqual(DecimalByteFormatter.format(10_000_000), "10.0 MB")
        XCTAssertEqual(DecimalByteFormatter.format(25_000_000), "25.0 MB")
        XCTAssertEqual(DecimalByteFormatter.format(999_950_000), "1.00 GB")
        XCTAssertEqual(DecimalByteFormatter.format(1_420_000_000), "1.42 GB")
        XCTAssertEqual(DecimalByteFormatter.format(1_000_000_000_000), "1.00 TB")
        XCTAssertEqual(DecimalByteFormatter.format(-2_500_000), "-2.5 MB")
        let minFormatted = DecimalByteFormatter.format(Int64.min)
        XCTAssertTrue(minFormatted.hasPrefix("-"))
        XCTAssertTrue(minFormatted.hasSuffix(" TB"))
    }

    func testTrimRangeValidationClampingAndCorruptJSONRejection() throws {
        XCTAssertNotNil(TrimRange(startSeconds: 0, endSeconds: 10, sourceDuration: 10))
        let mid = TrimRange(startSeconds: 5, endSeconds: 20, sourceDuration: 60)
        XCTAssertEqual(mid?.durationSeconds, 15)

        XCTAssertNil(TrimRange(startSeconds: -1, endSeconds: 5, sourceDuration: 10))
        XCTAssertNil(TrimRange(startSeconds: 5, endSeconds: 5, sourceDuration: 10))
        XCTAssertNil(TrimRange(startSeconds: 8, endSeconds: 5, sourceDuration: 10))
        XCTAssertNil(TrimRange(startSeconds: 0, endSeconds: 10.1, sourceDuration: 10))
        XCTAssertNil(TrimRange(startSeconds: .nan, endSeconds: 5, sourceDuration: 10))
        XCTAssertNil(TrimRange(startSeconds: 0, endSeconds: .infinity, sourceDuration: 10))
        XCTAssertNil(TrimRange(startSeconds: 0, endSeconds: 5, sourceDuration: 0))

        XCTAssertEqual(
            TrimRange.clampToMaxDuration(maxDuration: 120, sourceDuration: 300),
            TrimRange(startSeconds: 0, endSeconds: 120, sourceDuration: 300)
        )
        XCTAssertEqual(
            TrimRange.clampToMaxDuration(maxDuration: 500, sourceDuration: 300),
            TrimRange(startSeconds: 0, endSeconds: 300, sourceDuration: 300)
        )
        XCTAssertNil(TrimRange.clampToMaxDuration(maxDuration: 0, sourceDuration: 300))
        XCTAssertNil(TrimRange.clampToMaxDuration(maxDuration: .nan, sourceDuration: 300))

        let validData = try JSONEncoder().encode(mid!)
        XCTAssertEqual(try JSONDecoder().decode(TrimRange.self, from: validData), mid)

        let badJSONs = [
            #"{"startSeconds":10,"endSeconds":2}"#,
            #"{"startSeconds":-1,"endSeconds":5}"#,
            #"{"startSeconds":3,"endSeconds":3}"#,
        ]
        for json in badJSONs {
            XCTAssertThrowsError(try JSONDecoder().decode(TrimRange.self, from: Data(json.utf8)))
        }
    }

    func testFreeSpaceGuardFloorMultiplierOverflowAndNegativeAvailable() {
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: 0), 250_000_000)
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: -50), 250_000_000)
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: 50_000_000), 250_000_000)
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: 100_000_000), 250_000_000)
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: 200_000_000), 500_000_000)
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: Int64.max), Int64.max)
        XCTAssertEqual(FreeSpaceGuard.requiredBytes(forEstimatedOutputBytes: Int64.max / 2), Int64.max)

        XCTAssertEqual(
            FreeSpaceGuard.evaluate(availableBytes: 500_000_000, estimatedOutputBytes: 200_000_000),
            .sufficient(requiredBytes: 500_000_000, availableBytes: 500_000_000)
        )
        XCTAssertEqual(
            FreeSpaceGuard.evaluate(availableBytes: 499_999_999, estimatedOutputBytes: 200_000_000),
            .insufficient(requiredBytes: 500_000_000, availableBytes: 499_999_999, shortfallBytes: 1)
        )
        XCTAssertEqual(
            FreeSpaceGuard.evaluate(availableBytes: -10, estimatedOutputBytes: 10_000_000),
            .insufficient(requiredBytes: 250_000_000, availableBytes: 0, shortfallBytes: 250_000_000)
        )
    }

    func testMediaEligibilityCoversAllSixSkipReasonsSixWarningsAndLossCopy() {
        let plain = MediaEligibility.evaluate(MediaDescriptor(), codec: .hevc)
        XCTAssertTrue(plain.canCompress)
        XCTAssertFalse(plain.requiresConfirmationBeforeEncode)
        XCTAssertNil(plain.primaryBadge)

        let skipCases: [(MediaDescriptor, MediaSkipReason)] = [
            (MediaDescriptor(isSlowMotion: true), .slowMotion),
            (MediaDescriptor(isCinematic: true), .cinematic),
            (MediaDescriptor(isSpatialVideo: true), .spatialVideo),
            (MediaDescriptor(isLivePhoto: true), .livePhoto),
            (MediaDescriptor(representsBurst: true), .burstStack),
            (MediaDescriptor(isHidden: true), .hidden),
        ]
        for (descriptor, expectedReason) in skipCases {
            let result = MediaEligibility.evaluate(descriptor, codec: .hevc)
            XCTAssertFalse(result.canCompress)
            XCTAssertEqual(result.skipReasons, [expectedReason])
            XCTAssertEqual(result.primaryBadge, expectedReason.badgeText)
            XCTAssertFalse(expectedReason.explanation.isEmpty)
        }

        // Spec §3 warning copy assertions (media-neutral edited label, RAW discard, stereo AAC mixdown).
        XCTAssertEqual(MediaWarning.editedOriginalWillBeReplaced.title, "Edited media")
        XCTAssertTrue(MediaWarning.editedOriginalWillBeReplaced.message.contains("Recently Deleted"))
        XCTAssertTrue(MediaWarning.editedOriginalWillBeReplaced.message.contains("edit"))
        XCTAssertTrue(MediaWarning.rawPlusJpegPair.message.contains("RAW"))
        XCTAssertTrue(MediaWarning.rawPlusJpegPair.message.contains("Recently Deleted"))
        XCTAssertTrue(MediaWarning.multiTrackAudioMixdown.message.contains("stereo AAC"))
        XCTAssertTrue(MediaWarning.multiTrackAudioMixdown.message.contains("spatial"))

        let allWarningsHEVC = MediaEligibility.evaluate(
            MediaDescriptor(
                isEdited: true,
                isRawPlusJpegPair: true,
                audioTrackCount: 2,
                isHDR: true,
                isInCloud: true,
                isOnCellular: true
            ),
            codec: .hevc
        )
        XCTAssertTrue(allWarningsHEVC.canCompress)
        XCTAssertTrue(allWarningsHEVC.requiresConfirmationBeforeEncode)
        XCTAssertEqual(
            allWarningsHEVC.warnings,
            [.editedOriginalWillBeReplaced, .rawPlusJpegPair, .multiTrackAudioMixdown, .inCloudRequiresDownload, .inCloudCellularDownload]
        )

        let allWarningsH264 = MediaEligibility.evaluate(
            MediaDescriptor(
                isEdited: true,
                isRawPlusJpegPair: true,
                audioTrackCount: 2,
                isHDR: true,
                isInCloud: true,
                isOnCellular: false
            ),
            codec: .h264
        )
        XCTAssertTrue(allWarningsH264.warnings.contains(.hdrToSDRConversion))
        XCTAssertTrue(allWarningsH264.warnings.contains(.inCloudRequiresDownload))
        XCTAssertFalse(allWarningsH264.warnings.contains(.inCloudCellularDownload))

        let localOnCellular = MediaEligibility.evaluate(
            MediaDescriptor(isInCloud: false, isOnCellular: true),
            codec: .hevc
        )
        XCTAssertTrue(localOnCellular.warnings.isEmpty)
    }

    // MARK: - C11: Single Codec-Aware HDR Warning Rule (HEVC Known vs Unknown Profile & H.264)

    func testUnknownHDRColorProfileEmitsHDRToSDRWarningEvenForHEVC() {
        let balancedHEVC = CompressionPreset.balanced1080p.encodeProfile(for: .hevc)
        XCTAssertFalse(
            balancedHEVC.requiresHDRToSDRWarning(
                sourceIsHDR: true,
                codec: .hevc,
                hasUnknownHDRColorProfile: false
            )
        )
        XCTAssertTrue(
            balancedHEVC.requiresHDRToSDRWarning(
                sourceIsHDR: true,
                codec: .hevc,
                hasUnknownHDRColorProfile: true
            )
        )
        XCTAssertFalse(
            balancedHEVC.requiresHDRToSDRWarning(
                sourceIsHDR: false,
                codec: .hevc,
                hasUnknownHDRColorProfile: true
            )
        )

        let knownHDR = MediaEligibility.evaluate(
            MediaDescriptor(audioTrackCount: 1, isHDR: true, hasUnknownHDRColorProfile: false),
            codec: .hevc
        )
        XCTAssertTrue(knownHDR.canCompress)
        XCTAssertFalse(knownHDR.requiresConfirmationBeforeEncode)
        XCTAssertFalse(knownHDR.warnings.contains(.hdrToSDRConversion))

        let unknownHDR = MediaEligibility.evaluate(
            MediaDescriptor(audioTrackCount: 1, isHDR: true, hasUnknownHDRColorProfile: true),
            codec: .hevc
        )
        XCTAssertTrue(unknownHDR.canCompress)
        XCTAssertTrue(unknownHDR.requiresConfirmationBeforeEncode)
        XCTAssertEqual(unknownHDR.warnings, [.hdrToSDRConversion])

        // Copy must explain BOTH H.264 and unpreservable HEVC HDR profiles accurately (never blindly tell user to pick HEVC).
        XCTAssertTrue(MediaWarning.hdrToSDRConversion.message.contains("BT.709"))
        XCTAssertTrue(MediaWarning.hdrToSDRConversion.message.contains("HEVC"))
        XCTAssertFalse(MediaWarning.hdrToSDRConversion.message.contains("Choose HEVC to keep HDR"))
    }
}
