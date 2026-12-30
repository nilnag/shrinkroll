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
    public let modificationDate: Date?
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let sourceRevisionFingerprint: String?
    public let isFavorite: Bool
    public let userAlbumIDs: [String]
    public let isHDR: Bool
    public let hdrTransferFunction: String?

    private enum CodingKeys: String, CodingKey {
        case assetID
        case kind
        case originalBytes
        case durationSeconds
        case videoTrackCount
        case audioTrackCount
        case creationDate
        case location
        case caption
        case modificationDate
        case pixelWidth
        case pixelHeight
        case sourceRevisionFingerprint
        case isFavorite
        case userAlbumIDs
        case isHDR
        case hdrTransferFunction
    }

    public init(
        assetID: String,
        kind: MediaKind,
        originalBytes: Int64,
        durationSeconds: TimeInterval?,
        videoTrackCount: Int,
        audioTrackCount: Int,
        creationDate: Date?,
        location: Coordinate2D?,
        caption: String?,
        modificationDate: Date? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        sourceRevisionFingerprint: String? = nil,
        isFavorite: Bool = false,
        userAlbumIDs: [String] = [],
        isHDR: Bool = false,
        hdrTransferFunction: String? = nil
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
        self.modificationDate = modificationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sourceRevisionFingerprint = sourceRevisionFingerprint
        self.isFavorite = isFavorite
        self.userAlbumIDs = userAlbumIDs
        self.isHDR = isHDR
        self.hdrTransferFunction = hdrTransferFunction
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.assetID = try container.decode(String.self, forKey: .assetID)
        self.kind = try container.decode(MediaKind.self, forKey: .kind)
        self.originalBytes = try container.decode(Int64.self, forKey: .originalBytes)
        self.durationSeconds = try container.decodeIfPresent(TimeInterval.self, forKey: .durationSeconds)
        self.videoTrackCount = try container.decode(Int.self, forKey: .videoTrackCount)
        self.audioTrackCount = try container.decode(Int.self, forKey: .audioTrackCount)
        self.creationDate = try container.decodeIfPresent(Date.self, forKey: .creationDate)
        self.location = try container.decodeIfPresent(Coordinate2D.self, forKey: .location)
        self.caption = try container.decodeIfPresent(String.self, forKey: .caption)
        self.modificationDate = try container.decodeIfPresent(Date.self, forKey: .modificationDate)
        self.pixelWidth = try container.decodeIfPresent(Int.self, forKey: .pixelWidth)
        self.pixelHeight = try container.decodeIfPresent(Int.self, forKey: .pixelHeight)
        self.sourceRevisionFingerprint = try container.decodeIfPresent(String.self, forKey: .sourceRevisionFingerprint)
        self.isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.userAlbumIDs = try container.decodeIfPresent([String].self, forKey: .userAlbumIDs) ?? []
        self.isHDR = try container.decodeIfPresent(Bool.self, forKey: .isHDR) ?? false
        self.hdrTransferFunction = try container.decodeIfPresent(String.self, forKey: .hdrTransferFunction)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(assetID, forKey: .assetID)
        try container.encode(kind, forKey: .kind)
        try container.encode(originalBytes, forKey: .originalBytes)
        try container.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
        try container.encode(videoTrackCount, forKey: .videoTrackCount)
        try container.encode(audioTrackCount, forKey: .audioTrackCount)
        try container.encodeIfPresent(creationDate, forKey: .creationDate)
        try container.encodeIfPresent(location, forKey: .location)
        try container.encodeIfPresent(caption, forKey: .caption)
        try container.encodeIfPresent(modificationDate, forKey: .modificationDate)
        try container.encodeIfPresent(pixelWidth, forKey: .pixelWidth)
        try container.encodeIfPresent(pixelHeight, forKey: .pixelHeight)
        try container.encodeIfPresent(sourceRevisionFingerprint, forKey: .sourceRevisionFingerprint)
        try container.encode(isFavorite, forKey: .isFavorite)
        try container.encode(userAlbumIDs, forKey: .userAlbumIDs)
        try container.encode(isHDR, forKey: .isHDR)
        try container.encodeIfPresent(hdrTransferFunction, forKey: .hdrTransferFunction)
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
    public let favoriteMatched: Bool?
    public let albumsMatched: Bool?
    public let hdrTransferFunction: String?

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
        caption: String?,
        favoriteMatched: Bool? = nil,
        albumsMatched: Bool? = nil,
        hdrTransferFunction: String? = nil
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
        self.favoriteMatched = favoriteMatched
        self.albumsMatched = albumsMatched
        self.hdrTransferFunction = hdrTransferFunction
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
    case favoriteMismatch
    case albumMembershipMismatch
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

/// Metadata inspected from a temporary `Share Copy` export file before opening the native Share Sheet.
public struct ShareCopyTempDescriptor: Sendable, Equatable {
    public let existsLocally: Bool
    public let isPlayable: Bool
    public let outputBytes: Int64
    public let durationSeconds: TimeInterval?
    public let videoTrackCount: Int
    public let playableAudioTrackCount: Int
    public let hasLocationMetadata: Bool
    public let locationMetadataReadFailed: Bool

    public init(
        existsLocally: Bool,
        isPlayable: Bool,
        outputBytes: Int64,
        durationSeconds: TimeInterval?,
        videoTrackCount: Int,
        playableAudioTrackCount: Int,
        hasLocationMetadata: Bool,
        locationMetadataReadFailed: Bool = false
    ) {
        self.existsLocally = existsLocally
        self.isPlayable = isPlayable
        self.outputBytes = outputBytes
        self.durationSeconds = durationSeconds
        self.videoTrackCount = videoTrackCount
        self.playableAudioTrackCount = playableAudioTrackCount
        self.hasLocationMetadata = hasLocationMetadata
        self.locationMetadataReadFailed = locationMetadataReadFailed
    }
}

/// Unforgeable receipt minted only by `PostSaveVerifier.verifyShareCopy` after temporary export checks pass.
public struct VerifiedShareCopyReceipt: Sendable, Equatable {
    public let assetID: String
    public let outputBytes: Int64
    public let targetCapBytes: Int64
    public let includeLocation: Bool
    public let wasTrimmed: Bool
    public let verifiedTrimRange: TrimRange?

    public var locationStatusLabel: String {
        includeLocation ? "Location included" : "Location removed"
    }

    internal init(
        assetID: String,
        outputBytes: Int64,
        targetCapBytes: Int64,
        includeLocation: Bool,
        wasTrimmed: Bool,
        verifiedTrimRange: TrimRange?
    ) {
        self.assetID = assetID
        self.outputBytes = outputBytes
        self.targetCapBytes = targetCapBytes
        self.includeLocation = includeLocation
        self.wasTrimmed = wasTrimmed
        self.verifiedTrimRange = verifiedTrimRange
    }
}

public enum ShareCopyVerificationOutcome: Sendable, Equatable {
    case passed(VerifiedShareCopyReceipt)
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

        if source.isFavorite && saved.favoriteMatched != true {
            reasons.append(.favoriteMismatch)
        }

        if !source.userAlbumIDs.isEmpty && saved.albumsMatched != true {
            reasons.append(.albumMembershipMismatch)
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

    /// Fail-closed gate that verifies a temporary `Share Copy` file (playability, audio, `0 < size <= targetCapBytes`,
    /// duration, and exact GPS presence/removal matching `includeLocation`) before opening the system Share Sheet.
    public static func verifyShareCopy(
        assetID: String,
        sourceDurationSeconds: TimeInterval,
        sourceVideoTrackCount: Int = 1,
        sourceAudioTrackCount: Int,
        sourceHasLocation: Bool,
        temp: ShareCopyTempDescriptor?,
        targetCapBytes: Int64,
        includeLocation: Bool,
        trimRange: TrimRange? = nil
    ) -> ShareCopyVerificationOutcome {
        guard let temp else {
            return .failed(reasons: [.missingSavedAsset])
        }

        var reasons: [VerificationFailureReason] = []

        if assetID.isEmpty {
            reasons.append(.invalidAssetIdentity)
        }

        if !temp.existsLocally {
            reasons.append(.notLocal)
        }

        if !temp.isPlayable {
            reasons.append(.notPlayableOrDecodable)
        }

        if temp.outputBytes <= 0 {
            reasons.append(.zeroOrNegativeOutput)
        } else if targetCapBytes <= 0 || temp.outputBytes > targetCapBytes {
            reasons.append(.exceededTargetCap(actualBytes: temp.outputBytes, targetCapBytes: targetCapBytes))
        }

        let expectedDuration: TimeInterval?
        if sourceDurationSeconds.isFinite, sourceDurationSeconds > 0 {
            if let trim = trimRange {
                if trim.startSeconds.isFinite,
                   trim.endSeconds.isFinite,
                   trim.startSeconds >= 0,
                   trim.endSeconds > trim.startSeconds,
                   trim.endSeconds <= sourceDurationSeconds
                {
                    expectedDuration = trim.durationSeconds
                } else {
                    expectedDuration = nil
                }
            } else {
                expectedDuration = sourceDurationSeconds
            }
        } else {
            expectedDuration = nil
        }

        if let expected = expectedDuration,
           expected.isFinite,
           expected > 0,
           let actual = temp.durationSeconds,
           actual.isFinite,
           actual > 0
        {
            if abs(actual - expected) > maxDurationDriftSeconds {
                reasons.append(.durationDrift(actualSeconds: actual, expectedSeconds: expected))
            }
        } else {
            reasons.append(.invalidDuration)
        }

        if sourceVideoTrackCount < 1 {
            reasons.append(.missingSourceVideoTrack)
        } else if temp.videoTrackCount != sourceVideoTrackCount {
            reasons.append(.videoTrackCountMismatch(actual: temp.videoTrackCount, expected: sourceVideoTrackCount))
        }

        if sourceAudioTrackCount >= 1 && temp.playableAudioTrackCount < 1 {
            reasons.append(.audioDropped(sourceAudioTracks: sourceAudioTrackCount))
        }

        if includeLocation {
            if temp.locationMetadataReadFailed || (sourceHasLocation && !temp.hasLocationMetadata) {
                reasons.append(.locationMismatch)
            }
        } else if temp.locationMetadataReadFailed || temp.hasLocationMetadata {
            reasons.append(.unexpectedLocationRetained)
        }

        if !reasons.isEmpty {
            return .failed(reasons: reasons)
        }

        let receipt = VerifiedShareCopyReceipt(
            assetID: assetID,
            outputBytes: temp.outputBytes,
            targetCapBytes: targetCapBytes,
            includeLocation: includeLocation,
            wasTrimmed: trimRange != nil,
            verifiedTrimRange: trimRange
        )
        return .passed(receipt)
    }
}
