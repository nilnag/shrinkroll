import Foundation

/// Reasons a media item is ineligible for compression and must be skipped.
public enum MediaSkipReason: String, Sendable, Equatable, CaseIterable {
    case slowMotion
    case cinematic
    case spatialVideo
    case livePhoto
    case burstStack
    case hidden

    public var badgeText: String {
        switch self {
        case .slowMotion: return "Slo-Mo"
        case .cinematic: return "Cinematic"
        case .spatialVideo: return "Spatial"
        case .livePhoto: return "Live Photo"
        case .burstStack: return "Burst"
        case .hidden: return "Hidden"
        }
    }

    public var explanation: String {
        switch self {
        case .slowMotion:
            return "Slow-motion videos use variable frame-rate timing and are skipped to keep their speed ramp intact."
        case .cinematic:
            return "Cinematic videos contain depth and focus tracks that re-encoding would discard."
        case .spatialVideo:
            return "Spatial videos use stereoscopic 3D tracks that this encoder cannot preserve."
        case .livePhoto:
            return "Live Photos pair a still image with a short motion clip and are skipped to keep them linked."
        case .burstStack:
            return "Burst stacks are grouped photos and are skipped."
        case .hidden:
            return "Hidden items are skipped unless you unhide them in Photos."
        }
    }
}

/// Non-blocking warnings surfaced before compressing a media item.
public enum MediaWarning: String, Sendable, Equatable, CaseIterable {
    case editedOriginalWillBeReplaced
    case rawPlusJpegPair
    case multiTrackAudioMixdown
    case hdrToSDRConversion
    case inCloudRequiresDownload
    case inCloudCellularDownload

    public var title: String {
        switch self {
        case .editedOriginalWillBeReplaced: return "Edited media"
        case .rawPlusJpegPair: return "RAW+JPEG pair"
        case .multiTrackAudioMixdown: return "Multiple audio tracks"
        case .hdrToSDRConversion: return "HDR to SDR conversion"
        case .inCloudRequiresDownload: return "Stored in iCloud"
        case .inCloudCellularDownload: return "Cellular download"
        }
    }

    public var message: String {
        switch self {
        case .editedOriginalWillBeReplaced:
            return "Compressing bakes in your current edits and moves the unedited original (and edit history) to Recently Deleted if you choose to remove it."
        case .rawPlusJpegPair:
            return "This photo has a paired RAW original. Moving the original to Recently Deleted will discard the RAW file once Recently Deleted is emptied."
        case .multiTrackAudioMixdown:
            return "Compression mixes multiple audio tracks down to a single stereo AAC track, dropping spatial or alternate audio tracks."
        case .hdrToSDRConversion:
            return "HDR video will be converted to SDR (BT.709) because H.264 is selected or this clip's HDR color profile cannot be preserved in HEVC."
        case .inCloudRequiresDownload:
            return "This video must be downloaded from iCloud before compression can start."
        case .inCloudCellularDownload:
            return "Downloading this video from iCloud over cellular data may use a large amount of data."
        }
    }
}

/// Pure metadata snapshot describing a media item for eligibility evaluation.
public struct MediaDescriptor: Sendable, Equatable {
    public var isSlowMotion: Bool
    public var isCinematic: Bool
    public var isSpatialVideo: Bool
    public var isLivePhoto: Bool
    public var representsBurst: Bool
    public var isHidden: Bool
    public var isEdited: Bool
    public var isRawPlusJpegPair: Bool
    public var audioTrackCount: Int
    public var isHDR: Bool
    public var hasUnknownHDRColorProfile: Bool
    public var isInCloud: Bool
    public var isOnCellular: Bool

    public init(
        isSlowMotion: Bool = false,
        isCinematic: Bool = false,
        isSpatialVideo: Bool = false,
        isLivePhoto: Bool = false,
        representsBurst: Bool = false,
        isHidden: Bool = false,
        isEdited: Bool = false,
        isRawPlusJpegPair: Bool = false,
        audioTrackCount: Int = 0,
        isHDR: Bool = false,
        hasUnknownHDRColorProfile: Bool = false,
        isInCloud: Bool = false,
        isOnCellular: Bool = false
    ) {
        self.isSlowMotion = isSlowMotion
        self.isCinematic = isCinematic
        self.isSpatialVideo = isSpatialVideo
        self.isLivePhoto = isLivePhoto
        self.representsBurst = representsBurst
        self.isHidden = isHidden
        self.isEdited = isEdited
        self.isRawPlusJpegPair = isRawPlusJpegPair
        self.audioTrackCount = audioTrackCount
        self.isHDR = isHDR
        self.hasUnknownHDRColorProfile = hasUnknownHDRColorProfile
        self.isInCloud = isInCloud
        self.isOnCellular = isOnCellular
    }
}

/// Result of evaluating whether a media item can be compressed and which warnings apply.
public struct MediaEligibilityResult: Sendable, Equatable {
    public let skipReasons: [MediaSkipReason]
    public let warnings: [MediaWarning]

    public init(skipReasons: [MediaSkipReason], warnings: [MediaWarning]) {
        self.skipReasons = skipReasons
        self.warnings = warnings
    }

    public var canCompress: Bool {
        skipReasons.isEmpty
    }

    public var requiresConfirmationBeforeEncode: Bool {
        !warnings.isEmpty
    }

    public var primaryBadge: String? {
        skipReasons.first?.badgeText ?? warnings.first?.title
    }
}

/// Evaluates media eligibility and pre-encode warnings using pure metadata rules.
public enum MediaEligibility: Sendable {
    public static func evaluate(
        _ media: MediaDescriptor,
        codec: VideoCodec
    ) -> MediaEligibilityResult {
        var skipReasons: [MediaSkipReason] = []
        if media.isSlowMotion { skipReasons.append(.slowMotion) }
        if media.isCinematic { skipReasons.append(.cinematic) }
        if media.isSpatialVideo { skipReasons.append(.spatialVideo) }
        if media.isLivePhoto { skipReasons.append(.livePhoto) }
        if media.representsBurst { skipReasons.append(.burstStack) }
        if media.isHidden { skipReasons.append(.hidden) }

        var warnings: [MediaWarning] = []
        if media.isEdited { warnings.append(.editedOriginalWillBeReplaced) }
        if media.isRawPlusJpegPair { warnings.append(.rawPlusJpegPair) }
        if media.audioTrackCount > 1 { warnings.append(.multiTrackAudioMixdown) }
        if CompressionPreset.balanced1080p
            .encodeProfile(for: codec)
            .requiresHDRToSDRWarning(
                sourceIsHDR: media.isHDR,
                codec: codec,
                hasUnknownHDRColorProfile: media.hasUnknownHDRColorProfile
            )
        {
            warnings.append(.hdrToSDRConversion)
        }
        if media.isInCloud {
            warnings.append(.inCloudRequiresDownload)
            if media.isOnCellular {
                warnings.append(.inCloudCellularDownload)
            }
        }

        return MediaEligibilityResult(skipReasons: skipReasons, warnings: warnings)
    }
}
