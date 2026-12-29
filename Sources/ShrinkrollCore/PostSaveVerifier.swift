import Foundation

/// Geographic coordinate stored as plain Sendable values without CoreLocation coupling.
public struct Coordinate2D: Sendable, Equatable, Codable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite
            && longitude.isFinite
            && (-90.0...90.0).contains(latitude)
            && (-180.0...180.0).contains(longitude)
    }

    /// Returns `true` when both coordinates are valid and within `tolerance` degrees, handling antimeridian wraparound (`+180`/`-180`).
    public func isWithin(degrees tolerance: Double, of other: Coordinate2D) -> Bool {
        guard isValid, other.isValid, tolerance.isFinite, tolerance >= 0 else {
            return false
        }
        let dLat = abs(latitude - other.latitude)
        let rawLon = abs(longitude - other.longitude)
        let dLon = min(rawLon, 360.0 - rawLon)
        return dLat <= tolerance && dLon <= tolerance
    }
}

public enum MediaKind: String, Sendable, Equatable, Codable {
    case video
    case photo
}

/// Metadata captured from the source Photos asset before encoding.
public struct SourceMediaDescriptor: Sendable, Equatable, Codable {
    public let assetID: String
    public let kind: MediaKind
    public let originalBytes: Int64
    public let durationSeconds: TimeInterval?
    public let videoTrackCount: Int
    public let audioTrackCount: Int
    public let creationDate: Date?
    public let location: Coordinate2D?
    public let caption: String?

    public init(
        assetID: String,
        kind: MediaKind,
        originalBytes: Int64,
        durationSeconds: TimeInterval?,
        videoTrackCount: Int,
        audioTrackCount: Int,
        creationDate: Date?,
        location: Coordinate2D?,
        caption: String?
    ) {
        self.assetID = assetID
        self.kind = kind
        self.originalBytes = originalBytes
        self.durationSeconds = durationSeconds
        self.videoTrackCount = videoTrackCount
        self.audioTrackCount = audioTrackCount
        self.creationDate = creationDate
        self.location = location
        self.caption = caption
    }
}

/// Metadata re-fetched from the newly saved Photos asset prior to offering deletion of the original.
public struct SavedAssetDescriptor: Sendable, Equatable {
    public let assetID: String
    public let existsLocally: Bool
    public let isPlayableOrDecodable: Bool
    public let outputBytes: Int64
    public let durationSeconds: TimeInterval?
    public let videoTrackCount: Int
    public let playableAudioTrackCount: Int
    public let creationDate: Date?
    public let location: Coordinate2D?
    public let caption: String?

    public init(
        assetID: String,
        existsLocally: Bool,
        isPlayableOrDecodable: Bool,
        outputBytes: Int64,
        durationSeconds: TimeInterval?,
        videoTrackCount: Int,
        playableAudioTrackCount: Int,
        creationDate: Date?,
        location: Coordinate2D?,
        caption: String?
    ) {
        self.assetID = assetID
        self.existsLocally = existsLocally
        self.isPlayableOrDecodable = isPlayableOrDecodable
        self.outputBytes = outputBytes
        self.durationSeconds = durationSeconds
        self.videoTrackCount = videoTrackCount
        self.playableAudioTrackCount = playableAudioTrackCount
        self.creationDate = creationDate
        self.location = location
        self.caption = caption
    }
}

/// Verification rules derived from the user's selected preset and encode options.
public struct EncodeExpectation: Sendable, Equatable, Codable {
    public let trimRange: TrimRange?
    public let targetCapBytes: Int64?
    public let preserveGPS: Bool
    public let verifyCaption: Bool

    public var wasTrimmed: Bool {
        trimRange != nil
    }

    public init(
        trimRange: TrimRange? = nil,
        targetCapBytes: Int64? = nil,
        preserveGPS: Bool = true,
        verifyCaption: Bool = true
    ) {
        self.trimRange = trimRange
        self.targetCapBytes = targetCapBytes
        self.preserveGPS = preserveGPS
        self.verifyCaption = verifyCaption
    }
}

public enum VerificationFailureReason: Sendable, Equatable, Codable {
    case missingSavedAsset
    case invalidAssetIdentity
    case notLocal
    case notPlayableOrDecodable
    case zeroOrNegativeOutput
    case notSmallerThanOriginal(outputBytes: Int64, originalBytes: Int64)
    case exceededTargetCap(actualBytes: Int64, targetCapBytes: Int64)
    case invalidDuration
    case durationDrift(actualSeconds: TimeInterval, expectedSeconds: TimeInterval)
    case missingSourceVideoTrack
    case videoTrackCountMismatch(actual: Int, expected: Int)
    case audioDropped(sourceAudioTracks: Int)
    case creationDateMismatch
    case locationMismatch
    case unexpectedLocationRetained
    case captionMismatch
}

public enum PostSaveDefaultAction: String, Sendable, Equatable, Codable {
    case offerMoveToRecentlyDeleted
    case keepBoth
}

/// Unforgeable receipt minted only by `PostSaveVerifier.verify` after all fail-closed checks pass.
public struct VerifiedSaveReceipt: Sendable, Equatable, Codable {
    public let originalAssetID: String
    public let savedAssetID: String
    public let savedBytes: Int64
    public let wasTrimmed: Bool
    public let verifiedTrimRange: TrimRange?
    public let defaultAction: PostSaveDefaultAction
    public let trimmedFootageWarning: String?

    private enum CodingKeys: String, CodingKey {
        case originalAssetID
        case savedAssetID
        case savedBytes
        case wasTrimmed
        case verifiedTrimRange
        case defaultAction
        case trimmedFootageWarning
    }

    internal init(
        originalAssetID: String,
        savedAssetID: String,
        savedBytes: Int64,
        wasTrimmed: Bool,
        verifiedTrimRange: TrimRange?,
        defaultAction: PostSaveDefaultAction,
        trimmedFootageWarning: String?
    ) {
        self.originalAssetID = originalAssetID
        self.savedAssetID = savedAssetID
        self.savedBytes = savedBytes
        self.wasTrimmed = wasTrimmed
        self.verifiedTrimRange = verifiedTrimRange
        self.defaultAction = defaultAction
        self.trimmedFootageWarning = trimmedFootageWarning
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let originalAssetID = try container.decode(String.self, forKey: .originalAssetID)
        let savedAssetID = try container.decode(String.self, forKey: .savedAssetID)
        let savedBytes = try container.decode(Int64.self, forKey: .savedBytes)
        let wasTrimmed = try container.decode(Bool.self, forKey: .wasTrimmed)
        let verifiedTrimRange = try container.decodeIfPresent(TrimRange.self, forKey: .verifiedTrimRange)
        let defaultAction = try container.decode(PostSaveDefaultAction.self, forKey: .defaultAction)
        let trimmedFootageWarning = try container.decodeIfPresent(String.self, forKey: .trimmedFootageWarning)

        let expectedAction: PostSaveDefaultAction = wasTrimmed ? .keepBoth : .offerMoveToRecentlyDeleted
        let warningValid = wasTrimmed
            ? (trimmedFootageWarning.map { !$0.isEmpty } ?? false)
            : (trimmedFootageWarning == nil)

        guard !originalAssetID.isEmpty,
              !savedAssetID.isEmpty,
              originalAssetID != savedAssetID,
              savedBytes > 0,
              wasTrimmed == (verifiedTrimRange != nil),
              defaultAction == expectedAction,
              warningValid
        else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "Invalid VerifiedSaveReceipt invariants."
                )
            )
        }

        self.originalAssetID = originalAssetID
        self.savedAssetID = savedAssetID
        self.savedBytes = savedBytes
        self.wasTrimmed = wasTrimmed
        self.verifiedTrimRange = verifiedTrimRange
        self.defaultAction = defaultAction
        self.trimmedFootageWarning = trimmedFootageWarning
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(originalAssetID, forKey: .originalAssetID)
        try container.encode(savedAssetID, forKey: .savedAssetID)
        try container.encode(savedBytes, forKey: .savedBytes)
        try container.encode(wasTrimmed, forKey: .wasTrimmed)
        try container.encodeIfPresent(verifiedTrimRange, forKey: .verifiedTrimRange)
        try container.encode(defaultAction, forKey: .defaultAction)
        try container.encodeIfPresent(trimmedFootageWarning, forKey: .trimmedFootageWarning)
    }
}

public enum VerificationOutcome: Sendable, Equatable, Codable {
    case passed(VerifiedSaveReceipt)
    case failed(reasons: [VerificationFailureReason])
}

/// Fail-closed gate that checks the re-fetched saved Photos asset before the original can be offered for deletion.
public enum PostSaveVerifier: Sendable {
    public static let maxDurationDriftSeconds: TimeInterval = 0.5
    public static let maxCreationDateDriftSeconds: TimeInterval = 1.0
    public static let maxLocationDeltaDegrees: Double = 0.0005

    public static let trimmedWarningMessage: String =
        "This copy is trimmed—moving the original to Recently Deleted will permanently lose the trimmed-out footage once Recently Deleted is emptied."

    public static let iCloudDeleteWarningMessage: String =
        "If iCloud Photos is turned on, moving items to Recently Deleted removes them across all synced Apple devices."

    public static func verify(
        source: SourceMediaDescriptor,
        saved: SavedAssetDescriptor?,
        expectation: EncodeExpectation
    ) -> VerificationOutcome {
        guard let saved else {
            return .failed(reasons: [.missingSavedAsset])
        }

        var reasons: [VerificationFailureReason] = []

        if source.assetID.isEmpty || saved.assetID.isEmpty || source.assetID == saved.assetID {
            reasons.append(.invalidAssetIdentity)
        }

        if !saved.existsLocally {
            reasons.append(.notLocal)
        }

        if !saved.isPlayableOrDecodable {
            reasons.append(.notPlayableOrDecodable)
        }

        if saved.outputBytes <= 0 {
            reasons.append(.zeroOrNegativeOutput)
        } else if saved.outputBytes >= source.originalBytes {
            reasons.append(.notSmallerThanOriginal(outputBytes: saved.outputBytes, originalBytes: source.originalBytes))
        }

        if let targetCapBytes = expectation.targetCapBytes, saved.outputBytes > targetCapBytes {
            reasons.append(.exceededTargetCap(actualBytes: saved.outputBytes, targetCapBytes: targetCapBytes))
        }

        if source.kind == .video {
            let expectedDuration: TimeInterval?
            if let sourceDuration = source.durationSeconds,
               sourceDuration.isFinite,
               sourceDuration > 0
            {
                if let trim = expectation.trimRange {
                    if trim.startSeconds.isFinite,
                       trim.endSeconds.isFinite,
                       trim.startSeconds >= 0,
                       trim.endSeconds > trim.startSeconds,
                       trim.endSeconds <= sourceDuration
                    {
                        expectedDuration = trim.durationSeconds
                    } else {
                        expectedDuration = nil
                    }
                } else {
                    expectedDuration = sourceDuration
                }
            } else {
                expectedDuration = nil
            }

            if let expected = expectedDuration,
               expected.isFinite,
               expected > 0,
               let actual = saved.durationSeconds,
               actual.isFinite,
               actual > 0
            {
                if abs(actual - expected) > maxDurationDriftSeconds {
                    reasons.append(.durationDrift(actualSeconds: actual, expectedSeconds: expected))
                }
            } else {
                reasons.append(.invalidDuration)
            }

            if source.videoTrackCount < 1 {
                reasons.append(.missingSourceVideoTrack)
            } else if saved.videoTrackCount != source.videoTrackCount {
                reasons.append(.videoTrackCountMismatch(actual: saved.videoTrackCount, expected: source.videoTrackCount))
            }
        }

        // Accepts downmixing >= 2 source audio tracks into 1 playable stereo track.
        if source.audioTrackCount >= 1 && saved.playableAudioTrackCount < 1 {
            reasons.append(.audioDropped(sourceAudioTracks: source.audioTrackCount))
        }

        if let sourceDate = source.creationDate {
            if let savedDate = saved.creationDate {
                let drift = abs(savedDate.timeIntervalSince(sourceDate))
                if !drift.isFinite || drift > maxCreationDateDriftSeconds {
                    reasons.append(.creationDateMismatch)
                }
            } else {
                reasons.append(.creationDateMismatch)
            }
        }

        if expectation.preserveGPS {
            if let sourceLocation = source.location {
                if let savedLocation = saved.location,
                   sourceLocation.isWithin(degrees: maxLocationDeltaDegrees, of: savedLocation)
                {
                    // Preserved within tolerance.
                } else {
                    reasons.append(.locationMismatch)
                }
            }
        } else if saved.location != nil {
            reasons.append(.unexpectedLocationRetained)
        }

        if expectation.verifyCaption, let sourceCaption = source.caption, !sourceCaption.isEmpty {
            if saved.caption != sourceCaption {
                reasons.append(.captionMismatch)
            }
        }

        if !reasons.isEmpty {
            return .failed(reasons: reasons)
        }

        let savedBytes = source.originalBytes - saved.outputBytes
        let defaultAction: PostSaveDefaultAction = expectation.wasTrimmed ? .keepBoth : .offerMoveToRecentlyDeleted
        let warning: String? = expectation.wasTrimmed ? trimmedWarningMessage : nil

        let receipt = VerifiedSaveReceipt(
            originalAssetID: source.assetID,
            savedAssetID: saved.assetID,
            savedBytes: savedBytes,
            wasTrimmed: expectation.wasTrimmed,
            verifiedTrimRange: expectation.trimRange,
            defaultAction: defaultAction,
            trimmedFootageWarning: warning
        )
        return .passed(receipt)
    }
}
