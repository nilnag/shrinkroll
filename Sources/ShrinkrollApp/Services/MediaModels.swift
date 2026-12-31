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
    public var hasVerifiedTrackCounts: Bool
    public let modificationDate: Date?
    public let sourceRevisionFingerprint: String?
    public let hdrTransferFunction: String?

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
        userAlbumIDs: [String],
        hasVerifiedTrackCounts: Bool = false,
        modificationDate: Date? = nil,
        sourceRevisionFingerprint: String? = nil,
        hdrTransferFunction: String? = nil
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
        self.hasVerifiedTrackCounts = hasVerifiedTrackCounts
        self.modificationDate = modificationDate
        self.sourceRevisionFingerprint = sourceRevisionFingerprint
        self.hdrTransferFunction = hdrTransferFunction
    }

    public func makeSourceDescriptor() -> SourceMediaDescriptor? {
        guard hasVerifiedTrackCounts,
              let originalBytes = knownByteSize,
              originalBytes > 0,
              durationSeconds.isFinite,
              durationSeconds > 0,
              videoTrackCount >= 1
        else {
            return nil
        }

        let sanitizedDate = creationDate.flatMap {
            $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil
        }
        let sanitizedModDate = modificationDate.flatMap {
            $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil
        }
        let sanitizedLocation = location.flatMap { $0.isValid ? $0 : nil }
        let sanitizedCaption = caption.flatMap { $0.isEmpty ? nil : $0 }

        return SourceMediaDescriptor(
            assetID: id,
            kind: .video,
            originalBytes: originalBytes,
            durationSeconds: durationSeconds,
            videoTrackCount: videoTrackCount,
            audioTrackCount: max(0, audioTrackCount),
            creationDate: sanitizedDate,
            location: sanitizedLocation,
            caption: sanitizedCaption,
            modificationDate: sanitizedModDate,
            pixelWidth: pixelWidth > 0 ? pixelWidth : nil,
            pixelHeight: pixelHeight > 0 ? pixelHeight : nil,
            sourceRevisionFingerprint: sourceRevisionFingerprint,
            isFavorite: isFavorite,
            userAlbumIDs: userAlbumIDs,
            isHDR: isHDR,
            hdrTransferFunction: hdrTransferFunction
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
    public let isRawPhoto: Bool
    public let modificationDate: Date?
    public let sourceRevisionFingerprint: String?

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
        userAlbumIDs: [String],
        isRawPhoto: Bool = false,
        modificationDate: Date? = nil,
        sourceRevisionFingerprint: String? = nil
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
        self.isRawPhoto = isRawPhoto
        self.modificationDate = modificationDate
        self.sourceRevisionFingerprint = sourceRevisionFingerprint
    }

    public func makeSourceDescriptor() -> SourceMediaDescriptor? {
        guard let originalBytes = knownByteSize, originalBytes > 0 else {
            return nil
        }

        let sanitizedDate = creationDate.flatMap {
            $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil
        }
        let sanitizedModDate = modificationDate.flatMap {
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
            caption: sanitizedCaption,
            modificationDate: sanitizedModDate,
            pixelWidth: pixelWidth > 0 ? pixelWidth : nil,
            pixelHeight: pixelHeight > 0 ? pixelHeight : nil,
            sourceRevisionFingerprint: sourceRevisionFingerprint,
            isFavorite: isFavorite,
            userAlbumIDs: userAlbumIDs,
            isHDR: descriptor.isHDR,
            hdrTransferFunction: nil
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

    public init(groupID: String, keeperID: String, duplicateIDs: [String], items: [PhotoAssetItem]) {
        self.id = groupID.isEmpty ? keeperID : groupID
        self.keeperID = keeperID
        self.duplicateIDs = duplicateIDs
        self.items = items
    }

    /// Returns an updated group promoting `newKeeperID` to keeper while preserving stable card `id` and member ordering.
    public func swappingKeeper(to newKeeperID: String) -> SimilarPhotoGroup {
        guard newKeeperID != keeperID,
              items.contains(where: { $0.id == newKeeperID })
        else {
            return self
        }
        let updatedDuplicates = items.map(\.id).filter { $0 != newKeeperID }
        return SimilarPhotoGroup(
            groupID: id,
            keeperID: newKeeperID,
            duplicateIDs: updatedDuplicates,
            items: items
        )
    }
}

public struct SavedAssetInspection: Sendable, Equatable {
    public let descriptor: SavedAssetDescriptor
    public let favoriteMatched: Bool
    public let albumsMatched: Bool
    public let colorPreserved: Bool?
    public let outputIsHDR: Bool?
    public let modificationDate: Date?
    public let sourceRevisionFingerprint: String?
    public let hdrTransferFunction: String?
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public init(
        descriptor: SavedAssetDescriptor,
        favoriteMatched: Bool,
        albumsMatched: Bool,
        colorPreserved: Bool?,
        outputIsHDR: Bool? = nil,
        modificationDate: Date? = nil,
        sourceRevisionFingerprint: String? = nil,
        hdrTransferFunction: String? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil
    ) {
        self.descriptor = descriptor
        self.favoriteMatched = favoriteMatched
        self.albumsMatched = albumsMatched
        self.colorPreserved = colorPreserved
        self.outputIsHDR = outputIsHDR
        self.modificationDate = modificationDate
        self.sourceRevisionFingerprint = sourceRevisionFingerprint
        self.hdrTransferFunction = hdrTransferFunction
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

public enum CompressionProgressEvent: Sendable, Equatable {
    case progress(Double)
    case retrying(newVideoBitrateBps: Int)
    case finished(outputURL: URL, outputBytes: Int64, wasHDRPreserved: Bool)
    case alreadyWithinCap
    case notSmallerThanOriginal(actualBytes: Int64, sourceBytes: Int64)
    case exceededCap(actualBytes: Int64, targetCapBytes: Int64)
    case insufficientSpace(requiredBytes: Int64, availableBytes: Int64)
    case failed(String, diagnosticCode: String)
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
    case assetNotFoundOrChanged
    case userCancelled
    case inCloudRequiresDownload
    case downloadFailed(String)
    case saveFailed(String)
    case ambiguousSave(String)
    case encodeFailed(String)
    case invalidMedia(String)
    case metadataStripFailed(String)
    case insufficientDiskSpace(requiredBytes: Int64, availableBytes: Int64)

    public var errorDescription: String? {
        switch self {
        case .assetNotFound:
            return "The selected Photos item could not be found."
        case .assetNotFoundOrChanged:
            return "One or more Photos items changed or could no longer be found. No files were deleted."
        case .userCancelled:
            return "Operation was cancelled."
        case .inCloudRequiresDownload:
            return "This item is stored in iCloud and must be downloaded first."
        case .downloadFailed(let detail):
            return "Failed to load media from Photos: \(detail)"
        case .saveFailed(let detail):
            return "Failed to update Photos library: \(detail)"
        case .ambiguousSave(let detail):
            return detail
        case .encodeFailed(let detail):
            return "Compression failed: \(detail)"
        case .invalidMedia(let detail):
            return "Media could not be processed: \(detail)"
        case .metadataStripFailed(let detail):
            return "Metadata removal check failed: \(detail)"
        case .insufficientDiskSpace(let requiredBytes, let availableBytes):
            let req = DecimalByteFormatter.format(requiredBytes)
            let avail = DecimalByteFormatter.format(availableBytes)
            return "Not enough free storage (\(avail) available, \(req) needed)."
        }
    }
}

/// Verified temporary Share Copy item retained inline until shared or discarded.
public struct ReadyShareCopyItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let assetID: String
    public let title: String
    public let fileURL: URL
    public let outputBytes: Int64
    public let targetCapBytes: Int64
    public let preset: CompressionPreset
    public let codec: VideoCodec
    public let includeLocation: Bool
    public let wasTrimmed: Bool

    public init(
        id: UUID = UUID(),
        assetID: String,
        title: String,
        fileURL: URL,
        outputBytes: Int64,
        targetCapBytes: Int64,
        preset: CompressionPreset,
        codec: VideoCodec,
        includeLocation: Bool,
        wasTrimmed: Bool
    ) {
        self.id = id
        self.assetID = assetID
        self.title = title
        self.fileURL = fileURL
        self.outputBytes = outputBytes
        self.targetCapBytes = targetCapBytes
        self.preset = preset
        self.codec = codec
        self.includeLocation = includeLocation
        self.wasTrimmed = wasTrimmed
    }

    public var locationStatusLabel: String {
        includeLocation ? "Location included" : "Location removed"
    }
}

/// Request-token model driving `UIActivityViewController` presentation so every initial share and `"Share Again"` tap mints a unique `UUID`.
public struct ShareSheetPresentationRequest: Sendable, Equatable {
    public let token: UUID
    public let itemID: UUID
    public let fileURL: URL

    public init(token: UUID = UUID(), itemID: UUID, fileURL: URL) {
        self.token = token
        self.itemID = itemID
        self.fileURL = fileURL
    }
}

/// Deterministic Share Copy session state tracking temporary export lifecycle, presentation request tokens, and per-share GPS toggle reset.
public struct ShareCopySessionState: Sendable, Equatable {
    public var includeLocation: Bool
    public private(set) var readyItem: ReadyShareCopyItem?
    public private(set) var activeRequest: ShareSheetPresentationRequest?

    public init(
        includeLocation: Bool = false,
        readyItem: ReadyShareCopyItem? = nil,
        activeRequest: ShareSheetPresentationRequest? = nil
    ) {
        self.includeLocation = includeLocation
        self.readyItem = readyItem
        self.activeRequest = activeRequest
    }

    public mutating func toggleIncludeLocation() {
        includeLocation.toggle()
    }

    @discardableResult
    public mutating func presentReadyCopy(
        _ item: ReadyShareCopyItem,
        removeFile: (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
    ) -> ShareSheetPresentationRequest {
        stageReadyCopy(item, removeFile: removeFile)
        let request = ShareSheetPresentationRequest(token: UUID(), itemID: item.id, fileURL: item.fileURL)
        activeRequest = request
        return request
    }

    /// Stages a verified temporary Share Copy item as `readyItem` without presenting the Share Sheet yet.
    public mutating func stageReadyCopy(
        _ item: ReadyShareCopyItem,
        removeFile: (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
    ) {
        if let previous = readyItem, previous.fileURL != item.fileURL {
            removeFile(previous.fileURL)
        }
        readyItem = item
        activeRequest = nil
    }

    public mutating func shareAgain(
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> ShareSheetPresentationRequest? {
        guard let current = readyItem else { return nil }
        guard fileExists(current.fileURL) else {
            readyItem = nil
            activeRequest = nil
            return nil
        }
        let request = ShareSheetPresentationRequest(token: UUID(), itemID: current.id, fileURL: current.fileURL)
        activeRequest = request
        return request
    }

    public mutating func clearActiveRequest(matching token: UUID? = nil) {
        if let token {
            if activeRequest?.token == token {
                activeRequest = nil
            }
        } else {
            activeRequest = nil
        }
    }

    public mutating func handleShareCompletion(
        itemID: UUID,
        completed: Bool,
        requestToken: UUID? = nil,
        removeFile: (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
    ) {
        if let requestToken {
            if activeRequest?.token == requestToken {
                activeRequest = nil
            }
        } else if activeRequest?.itemID == itemID {
            activeRequest = nil
        }
        guard let current = readyItem, current.id == itemID else { return }
        if completed {
            removeFile(current.fileURL)
            readyItem = nil
            includeLocation = false
        }
    }

    public mutating func discardReadyCopy(
        resetIncludeLocation: Bool = true,
        removeFile: (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
    ) {
        activeRequest = nil
        if let current = readyItem {
            removeFile(current.fileURL)
            readyItem = nil
        }
        if resetIncludeLocation {
            includeLocation = false
        }
    }

    public mutating func discardReadyCopy(
        forLaunchingIntent intent: VideoCompressionIntent,
        removeFile: (URL) -> Void = { try? FileManager.default.removeItem(at: $0) }
    ) {
        discardReadyCopy(resetIncludeLocation: intent != .shareCopy, removeFile: removeFile)
    }
}

/// Independent preset memory per video workflow so visiting `Share Copy` (`Chat 10 MB`) never clobbers `Balanced 1080p` in `Save & Free Space`.
public struct WorkflowPresetSelection: Sendable, Equatable {
    public private(set) var intent: VideoCompressionIntent
    public private(set) var saveAndFreeSpacePreset: CompressionPreset
    public private(set) var shareCopyPreset: CompressionPreset

    public init(
        intent: VideoCompressionIntent = .saveAndFreeSpace,
        saveAndFreeSpacePreset: CompressionPreset = .balanced1080p,
        shareCopyPreset: CompressionPreset = .chat10MB
    ) {
        self.intent = intent
        self.saveAndFreeSpacePreset = VideoCompressionIntent.saveAndFreeSpace.normalizedPreset(saveAndFreeSpacePreset)
        self.shareCopyPreset = VideoCompressionIntent.shareCopy.normalizedPreset(shareCopyPreset)
    }

    public var activePreset: CompressionPreset {
        get { preset(for: intent) }
        set { setPreset(newValue, for: intent) }
    }

    public mutating func setIntent(_ newIntent: VideoCompressionIntent) {
        intent = newIntent
    }

    public mutating func setPreset(_ preset: CompressionPreset, for targetIntent: VideoCompressionIntent) {
        let normalized = targetIntent.normalizedPreset(preset)
        switch targetIntent {
        case .saveAndFreeSpace:
            saveAndFreeSpacePreset = normalized
        case .shareCopy:
            shareCopyPreset = normalized
        }
    }

    public func preset(for targetIntent: VideoCompressionIntent) -> CompressionPreset {
        switch targetIntent {
        case .saveAndFreeSpace:
            return saveAndFreeSpacePreset
        case .shareCopy:
            return shareCopyPreset
        }
    }
}

/// Explicit source associated with the currently displayed error banner so `Retry` and `Dismiss` never touch an unrelated job.
public enum ErrorBannerRetryTarget: Sendable, Equatable {
    case none
    case shareCopy(videoID: String)
    case batchQueue(itemIDs: [String])
}
