import Foundation

/// Geographic coordinate stored as plain Sendable values without CoreLocation coupling.
public struct Coordinate2D: Sendable, Equatable, Codable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum MediaKind: String, Sendable, Equatable, Codable {
    case video
    case photo
}

/// Metadata captured from the source Photos asset before encoding.
public struct SourceMediaDescriptor: Sendable, Equatable {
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
public struct EncodeExpectation: Sendable, Equatable {
    public let expectedDurationSeconds: TimeInterval?
    public let targetCapBytes: Int64?
    public let wasTrimmed: Bool
    public let preserveGPS: Bool
    public let verifyCaption: Bool

    public init(
        expectedDurationSeconds: TimeInterval?,
        targetCapBytes: Int64?,
        wasTrimmed: Bool,
        preserveGPS: Bool,
        verifyCaption: Bool
    ) {
        self.expectedDurationSeconds = expectedDurationSeconds
        self.targetCapBytes = targetCapBytes
        self.wasTrimmed = wasTrimmed
        self.preserveGPS = preserveGPS
        self.verifyCaption = verifyCaption
    }
}

public enum VerificationFailureReason: Sendable, Equatable, Codable {
    case missingSavedAsset
    case notLocal
    case notPlayableOrDecodable
    case zeroOrNegativeOutput
    case notSmallerThanOriginal(outputBytes: Int64, originalBytes: Int64)
    case exceededTargetCap(actualBytes: Int64, targetCapBytes: Int64)
    case durationDrift(actualSeconds: TimeInterval, expectedSeconds: TimeInterval)
    case videoTrackCountMismatch(actual: Int, expected: Int)
    case audioDropped(sourceAudioTracks: Int)
    case creationDateMismatch
    case locationMismatch
    case captionMismatch
}

public enum PostSaveDefaultAction: String, Sendable, Equatable, Codable {
    case offerMoveToRecentlyDeleted
    case keepBoth
}

public enum VerificationOutcome: Sendable, Equatable, Codable {
    case passed(savedBytes: Int64, defaultAction: PostSaveDefaultAction, trimmedFootageWarning: String?)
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
            let expectedDuration = expectation.expectedDurationSeconds ?? source.durationSeconds
            if let expected = expectedDuration, expected.isFinite, expected >= 0 {
                if let actual = saved.durationSeconds, actual.isFinite, actual >= 0 {
                    if abs(actual - expected) > maxDurationDriftSeconds {
                        reasons.append(.durationDrift(actualSeconds: actual, expectedSeconds: expected))
                    }
                } else {
                    reasons.append(.durationDrift(actualSeconds: saved.durationSeconds ?? -1, expectedSeconds: expected))
                }
            } else {
                reasons.append(.durationDrift(actualSeconds: saved.durationSeconds ?? -1, expectedSeconds: expectedDuration ?? -1))
            }

            if saved.videoTrackCount != source.videoTrackCount {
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

        if expectation.preserveGPS, let sourceLocation = source.location {
            if let savedLocation = saved.location,
               sourceLocation.latitude.isFinite,
               sourceLocation.longitude.isFinite,
               savedLocation.latitude.isFinite,
               savedLocation.longitude.isFinite {
                let dLat = abs(savedLocation.latitude - sourceLocation.latitude)
                let dLon = abs(savedLocation.longitude - sourceLocation.longitude)
                if dLat > maxLocationDeltaDegrees || dLon > maxLocationDeltaDegrees {
                    reasons.append(.locationMismatch)
                }
            } else {
                reasons.append(.locationMismatch)
            }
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

        return .passed(
            savedBytes: savedBytes,
            defaultAction: defaultAction,
            trimmedFootageWarning: warning
        )
    }
}
