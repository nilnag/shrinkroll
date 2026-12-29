import Foundation
import ShrinkrollCore

public enum PhotoLibraryAuthState: String, Sendable, Equatable {
    case notDetermined
    case authorized
    case limited
    case denied
    case restricted
}

public enum CellularNetworkStatus: String, Sendable, Equatable {
    case wifiOrOther
    case cellular
    case unknown
}

public struct VideoAssetItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let creationDate: Date?
    public let durationSeconds: TimeInterval
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let knownByteSize: Int64?
    public let isInCloud: Bool
    public let isHDR: Bool
    public let audioTrackCount: Int
    public let videoTrackCount: Int
    public let descriptor: MediaDescriptor
    public let location: Coordinate2D?
    public let caption: String?
    public let isFavorite: Bool
    public let userAlbumIDs: [String]

    public init(
        id: String,
        creationDate: Date?,
        durationSeconds: TimeInterval,
        pixelWidth: Int,
        pixelHeight: Int,
        knownByteSize: Int64?,
        isInCloud: Bool,
        isHDR: Bool,
        audioTrackCount: Int,
        videoTrackCount: Int,
        descriptor: MediaDescriptor,
        location: Coordinate2D?,
        caption: String?,
        isFavorite: Bool,
        userAlbumIDs: [String]
    ) {
        self.id = id
        self.creationDate = creationDate
        self.durationSeconds = durationSeconds
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.knownByteSize = knownByteSize
        self.isInCloud = isInCloud
        self.isHDR = isHDR
        self.audioTrackCount = audioTrackCount
        self.videoTrackCount = videoTrackCount
        self.descriptor = descriptor
        self.location = location
        self.caption = caption
        self.isFavorite = isFavorite
        self.userAlbumIDs = userAlbumIDs
    }

    public func makeSourceDescriptor() -> SourceMediaDescriptor? {
        guard let originalBytes = knownByteSize,
              originalBytes > 0,
              durationSeconds.isFinite,
              durationSeconds > 0
        else {
            return nil
        }

        let sanitizedDate = creationDate.flatMap {
            $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil
        }
        let sanitizedLocation = location.flatMap { $0.isValid ? $0 : nil }
        let sanitizedCaption = caption.flatMap { $0.isEmpty ? nil : $0 }

        return SourceMediaDescriptor(
            assetID: id,
            kind: .video,
            originalBytes: originalBytes,
            durationSeconds: durationSeconds,
            videoTrackCount: max(0, videoTrackCount),
            audioTrackCount: max(0, audioTrackCount),
            creationDate: sanitizedDate,
            location: sanitizedLocation,
            caption: sanitizedCaption
        )
    }
}

public struct PhotoAssetItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let monthKey: String
    public let creationDate: Date?
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let knownByteSize: Int64?
    public let isInCloud: Bool
    public let isScreenshot: Bool
    public let descriptor: MediaDescriptor
    public let location: Coordinate2D?
    public let caption: String?
    public let isFavorite: Bool
    public let userAlbumIDs: [String]

    public init(
        id: String,
        monthKey: String,
        creationDate: Date?,
        pixelWidth: Int,
        pixelHeight: Int,
        knownByteSize: Int64?,
        isInCloud: Bool,
        isScreenshot: Bool,
        descriptor: MediaDescriptor,
        location: Coordinate2D?,
        caption: String?,
        isFavorite: Bool,
        userAlbumIDs: [String]
    ) {
        self.id = id
        self.monthKey = monthKey
        self.creationDate = creationDate
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.knownByteSize = knownByteSize
        self.isInCloud = isInCloud
        self.isScreenshot = isScreenshot
        self.descriptor = descriptor
        self.location = location
        self.caption = caption
        self.isFavorite = isFavorite
        self.userAlbumIDs = userAlbumIDs
    }

    public func makeSourceDescriptor() -> SourceMediaDescriptor? {
        guard let originalBytes = knownByteSize, originalBytes > 0 else {
            return nil
        }

        let sanitizedDate = creationDate.flatMap {
            $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil
        }
        let sanitizedLocation = location.flatMap { $0.isValid ? $0 : nil }
        let sanitizedCaption = caption.flatMap { $0.isEmpty ? nil : $0 }

        return SourceMediaDescriptor(
            assetID: id,
            kind: .photo,
            originalBytes: originalBytes,
            durationSeconds: nil,
            videoTrackCount: 0,
            audioTrackCount: 0,
            creationDate: sanitizedDate,
            location: sanitizedLocation,
            caption: sanitizedCaption
        )
    }
}

public struct SimilarPhotoGroup: Sendable, Equatable, Identifiable {
    public let id: String
    public let keeperID: String
    public let duplicateIDs: [String]
    public let items: [PhotoAssetItem]

    public init(keeperID: String, duplicateIDs: [String], items: [PhotoAssetItem]) {
        self.id = keeperID
        self.keeperID = keeperID
        self.duplicateIDs = duplicateIDs
        self.items = items
    }
}

public enum CompressionProgressEvent: Sendable, Equatable {
    case progress(Double)
    case retrying(newVideoBitrateBps: Int)
    case finished(outputURL: URL, outputBytes: Int64, wasHDRPreserved: Bool)
    case alreadyWithinCap
    case exceededCap(actualBytes: Int64, targetCapBytes: Int64)
    case insufficientSpace(requiredBytes: Int64, availableBytes: Int64)
    case failed(String)
    case cancelled
}

public struct SaveToPhotosRequest: Sendable, Equatable {
    public let fileURL: URL
    public let kind: MediaKind
    public let creationDate: Date?
    public let location: Coordinate2D?
    public let preserveGPS: Bool
    public let isFavorite: Bool
    public let userAlbumIDs: [String]
    public let caption: String?

    public init(
        fileURL: URL,
        kind: MediaKind,
        creationDate: Date?,
        location: Coordinate2D?,
        preserveGPS: Bool,
        isFavorite: Bool,
        userAlbumIDs: [String],
        caption: String?
    ) {
        self.fileURL = fileURL
        self.kind = kind
        self.creationDate = creationDate
        self.location = location
        self.preserveGPS = preserveGPS
        self.isFavorite = isFavorite
        self.userAlbumIDs = userAlbumIDs
        self.caption = caption
    }
}

public enum ShrinkrollServiceError: Error, Sendable, Equatable, LocalizedError {
    case assetNotFound
    case inCloudRequiresDownload
    case downloadFailed(String)
    case saveFailed(String)
    case encodeFailed(String)
    case insufficientDiskSpace(requiredBytes: Int64, availableBytes: Int64)

    public var errorDescription: String? {
        switch self {
        case .assetNotFound:
            return "The selected Photos item could not be found."
        case .inCloudRequiresDownload:
            return "This item is stored in iCloud and must be downloaded first."
        case .downloadFailed(let detail):
            return "Failed to load media from Photos: \(detail)"
        case .saveFailed(let detail):
            return "Failed to update Photos library: \(detail)"
        case .encodeFailed(let detail):
            return "Compression failed: \(detail)"
        case .insufficientDiskSpace(let requiredBytes, let availableBytes):
            let req = DecimalByteFormatter.format(requiredBytes)
            let avail = DecimalByteFormatter.format(availableBytes)
            return "Not enough free storage (\(avail) available, \(req) needed)."
        }
    }
}
