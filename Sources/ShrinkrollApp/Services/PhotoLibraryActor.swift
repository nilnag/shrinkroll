import AVFoundation
import CoreLocation
import Foundation
import ImageIO
import Network
import os
import Photos
import ShrinkrollCore
import UIKit
import UniformTypeIdentifiers

public actor PhotoLibraryActor {
    public init() {}

    public func authorizationStatus() -> PhotoLibraryAuthState { Self.mapAuthStatus(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    public func requestAuthorization() async -> PhotoLibraryAuthState { Self.mapAuthStatus(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) }

    public func checkCellularStatus() async -> CellularNetworkStatus {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let resumed = OSAllocatedUnfairLock(initialState: false)
            monitor.pathUpdateHandler = { path in
                guard Self.claimOnce(resumed) else { return }
                let status: CellularNetworkStatus = if path.status != .satisfied { .unknown }
                    else if path.usesInterfaceType(.cellular) { .cellular }
                    else { .wifiOrOther }
                monitor.pathUpdateHandler = nil
                monitor.cancel()
                continuation.resume(returning: status)
            }
            monitor.start(queue: DispatchQueue(label: "local.nilnag.shrinkroll.pathmonitor"))
        }
    }

    public func fetchVideos() async -> [VideoAssetItem] {
        let isOnCellular = await checkCellularStatus() == .cellular
        let albumIndex = Self.buildUserAlbumIndex(mediaType: .video)
        let fetchResult = Self.fetchAssetsByCreationDate(mediaType: .video)

        var assets: [PHAsset] = []
        assets.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in assets.append(asset) }

        var items: [VideoAssetItem] = []
        items.reserveCapacity(assets.count)
        for asset in assets {
            if Task.isCancelled { break }
            let resources = PHAssetResource.assetResources(for: asset)
            let probe = await Self.probeLocalVideo(asset: asset)
            let byteSize = Self.resourceByteSize(Self.preferredResource(from: resources, kind: .video))
                ?? probe.localFileBytes.flatMap { $0 > 0 ? $0 : nil }
            let subtypes = asset.mediaSubtypes
            let descriptor = MediaDescriptor(
                isSlowMotion: subtypes.contains(.videoHighFrameRate), isCinematic: subtypes.contains(.videoCinematic),
                isSpatialVideo: subtypes.contains(.spatialMedia), isLivePhoto: subtypes.contains(.photoLive),
                representsBurst: asset.representsBurst, isHidden: asset.isHidden,
                isEdited: resources.contains { $0.type == .adjustmentData || $0.type == .fullSizeVideo },
                isRawPlusJpegPair: false, audioTrackCount: probe.audioTrackCount,
                isHDR: probe.isHDR, isInCloud: probe.isInCloud, isOnCellular: isOnCellular
            )
            items.append(VideoAssetItem(
                id: asset.localIdentifier, creationDate: Self.sanitizeDate(asset.creationDate),
                durationSeconds: asset.duration.isFinite ? max(0, asset.duration) : 0,
                pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, knownByteSize: byteSize,
                isInCloud: probe.isInCloud, isHDR: probe.isHDR,
                audioTrackCount: probe.audioTrackCount, videoTrackCount: probe.videoTrackCount,
                descriptor: descriptor, location: Self.sanitizeCoordinate(asset.location),
                caption: Self.readCaption(from: asset), isFavorite: asset.isFavorite,
                userAlbumIDs: albumIndex[asset.localIdentifier] ?? []
            ))
        }
        return items.sorted(by: Self.videoSortComparator)
    }

    public func fetchPhotos() async -> [PhotoAssetItem] {
        let isOnCellular = await checkCellularStatus() == .cellular
        let albumIndex = Self.buildUserAlbumIndex(mediaType: .image)
        let fetchResult = Self.fetchAssetsByCreationDate(mediaType: .image)
        let calendar = Calendar(identifier: .gregorian)

        var items: [PhotoAssetItem] = []
        items.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in
            let resources = PHAssetResource.assetResources(for: asset)
            let subtypes = asset.mediaSubtypes
            let creationDate = Self.sanitizeDate(asset.creationDate)
            let descriptor = MediaDescriptor(
                isSlowMotion: false, isCinematic: false,
                isSpatialVideo: subtypes.contains(.spatialMedia), isLivePhoto: subtypes.contains(.photoLive),
                representsBurst: asset.representsBurst, isHidden: asset.isHidden,
                isEdited: resources.contains { $0.type == .adjustmentData || $0.type == .fullSizePhoto },
                isRawPlusJpegPair: Self.isRawPlusJpegPair(resources: resources),
                audioTrackCount: 0, isHDR: subtypes.contains(.photoHDR),
                isInCloud: false, isOnCellular: isOnCellular
            )
            items.append(PhotoAssetItem(
                id: asset.localIdentifier, monthKey: Self.monthKey(for: creationDate, calendar: calendar),
                creationDate: creationDate, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight,
                knownByteSize: Self.resourceByteSize(Self.preferredResource(from: resources, kind: .photo)),
                isInCloud: false, isScreenshot: subtypes.contains(.photoScreenshot),
                descriptor: descriptor, location: Self.sanitizeCoordinate(asset.location),
                caption: Self.readCaption(from: asset), isFavorite: asset.isFavorite,
                userAlbumIDs: albumIndex[asset.localIdentifier] ?? []
            ))
        }
        return items
    }

    public func loadThumbnailPNGData(assetID: String, maxDimension: Int = 240) async -> Data? {
        guard let asset = Self.fetchAsset(id: assetID) else { return nil }
        let side = CGFloat(max(1, maxDimension))
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false; options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast; options.isSynchronous = false
        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options
            ) { image, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                guard Self.claimOnce(resumed) else { return }
                continuation.resume(returning: image?.pngData())
            }
        }
    }

    public func resolveLocalVideoURL(assetID: String, allowNetwork: Bool) async throws -> URL {
        guard let asset = Self.fetchAsset(id: assetID) else { throw ShrinkrollServiceError.assetNotFound }
        let options = PHVideoRequestOptions()
        options.version = .current; options.deliveryMode = .highQualityFormat; options.isNetworkAccessAllowed = allowNetwork
        return try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                guard Self.claimOnce(resumed) else { return }
                if let urlAsset = avAsset as? AVURLAsset, urlAsset.url.isFileURL { continuation.resume(returning: urlAsset.url); return }
                continuation.resume(throwing: Self.resolveMediaError(
                    info: info, allowNetwork: allowNetwork, isMissing: avAsset == nil,
                    fallback: "Could not resolve a local video file URL."
                ))
            }
        }
    }

    public func resolveLocalImageData(assetID: String, allowNetwork: Bool) async throws -> Data {
        guard let asset = Self.fetchAsset(id: assetID) else { throw ShrinkrollServiceError.assetNotFound }
        let options = PHImageRequestOptions()
        options.version = .current; options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowNetwork; options.isSynchronous = false
        return try await withCheckedThrowingContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                guard Self.claimOnce(resumed) else { return }
                if let data, !data.isEmpty { continuation.resume(returning: data); return }
                continuation.resume(throwing: Self.resolveMediaError(
                    info: info, allowNetwork: allowNetwork, isMissing: data == nil,
                    fallback: "Could not load image data from Photos."
                ))
            }
        }
    }

    public func saveToPhotos(
        _ request: SaveToPhotosRequest,
        onPlaceholderCreated: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> String {
        let placeholderIDLock = OSAllocatedUnfairLock<String?>(initialState: nil)
        let creationFailedLock = OSAllocatedUnfairLock<Bool>(initialState: false)

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let changeRequest: PHAssetChangeRequest? = switch request.kind {
                case .video: PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: request.fileURL)
                case .photo: PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: request.fileURL)
                }
                guard let changeRequest else { creationFailedLock.withLock { $0 = true }; return }
                if let creationDate = Self.sanitizeDate(request.creationDate) { changeRequest.creationDate = creationDate }
                if request.preserveGPS {
                    if let coord = request.location, coord.isValid {
                        changeRequest.location = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
                    }
                } else { changeRequest.location = nil }
                changeRequest.isFavorite = request.isFavorite
                if #available(iOS 27, *), let caption = request.caption, !caption.isEmpty { changeRequest.caption = caption }
                guard let placeholder = changeRequest.placeholderForCreatedAsset else { creationFailedLock.withLock { $0 = true }; return }
                let localID = placeholder.localIdentifier
                placeholderIDLock.withLock { $0 = localID }
                onPlaceholderCreated(localID)

                if !request.userAlbumIDs.isEmpty {
                    let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: request.userAlbumIDs, options: nil)
                    collections.enumerateObjects { collection, _, _ in
                        guard collection.assetCollectionType == .album, collection.canPerform(.addContent) else { return }
                        PHAssetCollectionChangeRequest(for: collection)?.addAssets([placeholder] as NSArray)
                    }
                }
            }
        } catch {
            throw ShrinkrollServiceError.saveFailed(error.localizedDescription)
        }

        if creationFailedLock.withLock({ $0 }) {
            throw ShrinkrollServiceError.saveFailed("Photos could not create an asset from the exported file.")
        }
        guard let savedID = placeholderIDLock.withLock({ $0 }), !savedID.isEmpty else {
            throw ShrinkrollServiceError.saveFailed("Photos did not return an identifier for the saved asset.")
        }
        return savedID
    }

    public func fetchSavedAssetDescriptor(assetID: String, kind: MediaKind) async -> SavedAssetDescriptor? {
        guard let asset = Self.fetchAsset(id: assetID) else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        let resourceBytes = Self.resourceByteSize(Self.preferredResource(from: resources, kind: kind))
        let creationDate = Self.sanitizeDate(asset.creationDate)
        let location = Self.sanitizeCoordinate(asset.location)
        let caption = Self.readCaption(from: asset)

        switch kind {
        case .video:
            let probe = await Self.probeLocalVideo(asset: asset)
            return SavedAssetDescriptor(
                assetID: asset.localIdentifier, existsLocally: !probe.isInCloud && probe.hasLocalAsset,
                isPlayableOrDecodable: probe.isPlayable, outputBytes: resourceBytes ?? probe.localFileBytes ?? 0,
                durationSeconds: probe.durationSeconds, videoTrackCount: probe.videoTrackCount,
                playableAudioTrackCount: probe.playableAudioTrackCount,
                creationDate: creationDate, location: location, caption: caption
            )
        case .photo:
            let imageData = try? await resolveLocalImageData(assetID: assetID, allowNetwork: false)
            return SavedAssetDescriptor(
                assetID: asset.localIdentifier, existsLocally: imageData.map { !$0.isEmpty } ?? false,
                isPlayableOrDecodable: imageData.map { Self.verifyDecodableImage(data: $0) } ?? false,
                outputBytes: resourceBytes ?? imageData.map { Int64($0.count) } ?? 0,
                durationSeconds: nil, videoTrackCount: 0, playableAudioTrackCount: 0,
                creationDate: creationDate, location: location, caption: caption
            )
        }
    }

    public func moveToRecentlyDeleted(assetIDs: [String]) async throws {
        guard !assetIDs.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
                guard assets.count > 0 else { return }
                PHAssetChangeRequest.deleteAssets(assets)
            }
        } catch {
            throw ShrinkrollServiceError.saveFailed(error.localizedDescription)
        }
    }

    public static func sanitizeCoordinate(_ loc: CLLocation?) -> Coordinate2D? {
        guard let loc else { return nil }
        let coord = Coordinate2D(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        return coord.isValid ? coord : nil
    }

    public static func sanitizeDate(_ date: Date?) -> Date? {
        guard let date, date.timeIntervalSinceReferenceDate.isFinite else { return nil }
        return date
    }

    // MARK: - Private Helpers

    private struct VideoProbeResult: Sendable {
        let hasLocalAsset: Bool, isInCloud: Bool, isPlayable: Bool, isHDR: Bool
        let durationSeconds: TimeInterval?, videoTrackCount: Int, audioTrackCount: Int
        let playableAudioTrackCount: Int, localFileBytes: Int64?

        static func empty(hasLocal: Bool = false, inCloud: Bool = false, localBytes: Int64? = nil) -> VideoProbeResult {
            VideoProbeResult(
                hasLocalAsset: hasLocal, isInCloud: inCloud, isPlayable: false, isHDR: false,
                durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                playableAudioTrackCount: 0, localFileBytes: localBytes
            )
        }
    }

    private nonisolated static func claimOnce(_ lock: OSAllocatedUnfairLock<Bool>) -> Bool {
        lock.withLock { done in guard !done else { return false }; done = true; return true }
    }

    private nonisolated static func resolveMediaError(
        info: [AnyHashable: Any]?, allowNetwork: Bool, isMissing: Bool, fallback: String
    ) -> ShrinkrollServiceError {
        let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
        if !allowNetwork && (inCloud || isMissing) { return .inCloudRequiresDownload }
        if let error = info?[PHImageErrorKey] as? Error { return .downloadFailed(error.localizedDescription) }
        return .downloadFailed(fallback)
    }

    private nonisolated static func probeLocalVideo(asset: PHAsset) async -> VideoProbeResult {
        enum Lookup: Sendable { case fileURL(URL), nonURLAsset, inCloud, unavailable }
        let options = PHVideoRequestOptions()
        options.version = .current; options.deliveryMode = .highQualityFormat; options.isNetworkAccessAllowed = false

        let lookup: Lookup = await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                guard Self.claimOnce(resumed) else { return }
                if let urlAsset = avAsset as? AVURLAsset, urlAsset.url.isFileURL { continuation.resume(returning: .fileURL(urlAsset.url)) }
                else if avAsset != nil { continuation.resume(returning: .nonURLAsset) }
                else if (info?[PHImageResultIsInCloudKey] as? Bool) == true { continuation.resume(returning: .inCloud) }
                else { continuation.resume(returning: .unavailable) }
            }
        }

        switch lookup {
        case .inCloud: return .empty(inCloud: true)
        case .unavailable: return .empty()
        case .nonURLAsset:
            let dur = asset.duration.isFinite && asset.duration > 0 ? asset.duration : nil
            return VideoProbeResult(
                hasLocalAsset: true, isInCloud: false, isPlayable: true, isHDR: false,
                durationSeconds: dur, videoTrackCount: 1, audioTrackCount: 0, playableAudioTrackCount: 0, localFileBytes: nil
            )
        case .fileURL(let url):
            let localBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
            let urlAsset = AVURLAsset(url: url)
            guard let (isPlayable, duration, tracks) = try? await urlAsset.load(.isPlayable, .duration, .tracks) else {
                return .empty(hasLocal: true, localBytes: localBytes)
            }
            let rawDuration = CMTimeGetSeconds(duration)
            var videoCount = 0, audioCount = 0, playableAudioCount = 0, isHDR = false
            for track in tracks {
                if track.mediaType == .video {
                    videoCount += 1
                    if let chars = try? await track.load(.mediaCharacteristics), chars.contains(.containsHDRVideo) { isHDR = true }
                } else if track.mediaType == .audio {
                    audioCount += 1
                    if (try? await track.load(.isPlayable)) == true { playableAudioCount += 1 }
                }
            }
            return VideoProbeResult(
                hasLocalAsset: true, isInCloud: false, isPlayable: isPlayable, isHDR: isHDR,
                durationSeconds: (rawDuration.isFinite && rawDuration > 0) ? rawDuration : nil,
                videoTrackCount: videoCount, audioTrackCount: audioCount,
                playableAudioTrackCount: playableAudioCount, localFileBytes: localBytes
            )
        }
    }

    private nonisolated static func mapAuthStatus(_ status: PHAuthorizationStatus) -> PhotoLibraryAuthState {
        switch status {
        case .notDetermined: .notDetermined
        case .authorized: .authorized
        case .limited: .limited
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .denied
        }
    }

    private nonisolated static func fetchAssetsByCreationDate(mediaType: PHAssetMediaType) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return PHAsset.fetchAssets(with: mediaType, options: options)
    }

    private nonisolated static func fetchAsset(id: String) -> PHAsset? {
        id.isEmpty ? nil : PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private nonisolated static func preferredResource(from resources: [PHAssetResource], kind: MediaKind) -> PHAssetResource? {
        switch kind {
        case .video: resources.first { $0.type == .fullSizeVideo } ?? resources.first { $0.type == .video } ?? resources.first
        case .photo: resources.first { $0.type == .fullSizePhoto } ?? resources.first { $0.type == .photo } ?? resources.first
        }
    }

    private nonisolated static func resourceByteSize(_ resource: PHAssetResource?) -> Int64? {
        if #available(iOS 27, *), let size = resource?.dataSize, size > 0 { return Int64(size) }
        return nil
    }

    private nonisolated static func readCaption(from asset: PHAsset) -> String? {
        if #available(iOS 27, *), let caption = asset.extendedMetadata.caption, !caption.isEmpty { return caption }
        return nil
    }

    private nonisolated static func isRawPlusJpegPair(resources: [PHAssetResource]) -> Bool {
        if resources.contains(where: { $0.type == .alternatePhoto }) { return true }
        var hasRaw = false, hasNonRaw = false
        for resource in resources where resource.type == .photo || resource.type == .fullSizePhoto {
            if let ut = UTType(resource.uniformTypeIdentifier), ut.conforms(to: .rawImage) { hasRaw = true }
            else { hasNonRaw = true }
        }
        return hasRaw && hasNonRaw
    }

    private nonisolated static func buildUserAlbumIndex(mediaType: PHAssetMediaType) -> [String: [String]] {
        var index: [String: [String]] = [:]
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "mediaType == %d", mediaType.rawValue)
        albums.enumerateObjects { collection, _, _ in
            guard collection.canPerform(.addContent) else { return }
            let albumID = collection.localIdentifier
            PHAsset.fetchAssets(in: collection, options: fetchOptions).enumerateObjects { asset, _, _ in
                index[asset.localIdentifier, default: []].append(albumID)
            }
        }
        return index
    }

    private nonisolated static func monthKey(for date: Date?, calendar: Calendar) -> String {
        guard let date else { return "Unknown" }
        let c = calendar.dateComponents([.year, .month], from: date)
        guard let y = c.year, let m = c.month else { return "Unknown" }
        return String(format: "%04d-%02d", y, m)
    }

    private nonisolated static func verifyDecodableImage(data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return false }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) != nil
    }

    private nonisolated static func videoSortComparator(_ lhs: VideoAssetItem, _ rhs: VideoAssetItem) -> Bool {
        func rank(_ item: VideoAssetItem) -> Int {
            switch (item.isInCloud, item.knownByteSize != nil) {
            case (false, true): 0
            case (false, false): 1
            case (true, true): 2
            case (true, false): 3
            }
        }
        let lRank = rank(lhs), rRank = rank(rhs)
        if lRank != rRank { return lRank < rRank }
        if let lSize = lhs.knownByteSize, let rSize = rhs.knownByteSize, lSize != rSize { return lSize > rSize }
        if lhs.durationSeconds != rhs.durationSeconds { return lhs.durationSeconds > rhs.durationSeconds }
        return lhs.id < rhs.id
    }
}
