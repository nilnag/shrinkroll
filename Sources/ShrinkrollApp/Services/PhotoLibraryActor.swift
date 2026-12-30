import AVFoundation
import CoreLocation
import CoreMedia
import Foundation
import ImageIO
import Network
import os
import Photos
import ShrinkrollCore
import UIKit
import UniformTypeIdentifiers

public actor PhotoLibraryActor {
    private struct CachedPhotoProbe: Sendable {
        let modificationDate: Date?
        let byteSize: Int64?
        let isInCloud: Bool
    }

    private var changeObservers: [UUID: LibraryObserver] = [:]
    private var photoProbeCache: [String: CachedPhotoProbe] = [:]
    public init() {}

    public func authorizationStatus() -> PhotoLibraryAuthState { Self.mapAuthStatus(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    public func requestAuthorization() async -> PhotoLibraryAuthState { Self.mapAuthStatus(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) }

    public func checkCellularStatus() async -> CellularNetworkStatus {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let resumed = OSAllocatedUnfairLock(initialState: false)
            monitor.pathUpdateHandler = { path in
                guard Self.claimOnce(resumed) else { return }
                let status: CellularNetworkStatus = path.status != .satisfied ? .unknown : (path.usesInterfaceType(.cellular) ? .cellular : .wifiOrOther)
                monitor.pathUpdateHandler = nil; monitor.cancel(); continuation.resume(returning: status)
            }
            monitor.start(queue: DispatchQueue(label: "local.nilnag.shrinkroll.pathmonitor"))
        }
    }

    public func cancelImageRequest(_ requestID: PHImageRequestID) {
        if requestID != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(requestID) }
    }
    public func libraryChangeStream() -> AsyncStream<Void> {
        let observerID = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let observer = LibraryObserver(continuation: continuation)
            self.changeObservers[observerID] = observer
            PHPhotoLibrary.shared().register(observer)
            continuation.onTermination = { _ in Task { await self.unregisterChangeObserver(id: observerID) } }
        }
    }

    public func fetchVideos() async -> [VideoAssetItem] {
        let isOnCellular = await checkCellularStatus() == .cellular
        let albumIndex = Self.buildUserAlbumIndex(mediaType: .video)
        let assets = Self.collectAssets(mediaType: .video)
        var items: [VideoAssetItem] = []; items.reserveCapacity(assets.count)
        for asset in assets {
            if Task.isCancelled { break }
            let item = await Self.buildVideoItem(
                asset: asset,
                userAlbumIDs: albumIndex[asset.localIdentifier] ?? [],
                isOnCellular: isOnCellular
            )
            items.append(item)
        }
        return items.sorted(by: Self.videoSortComparator)
    }

    public func fetchVideoItem(assetID: String) async -> VideoAssetItem? {
        guard let asset = Self.fetchAsset(id: assetID), asset.mediaType == .video else { return nil }
        let isOnCellular = await checkCellularStatus() == .cellular
        let albumIDs = Self.userAlbumIDsContaining(asset: asset)
        return await Self.buildVideoItem(asset: asset, userAlbumIDs: albumIDs, isOnCellular: isOnCellular)
    }

    public func fetchPhotos() async -> [PhotoAssetItem] {
        let isOnCellular = await checkCellularStatus() == .cellular
        let albumIndex = Self.buildUserAlbumIndex(mediaType: .image)
        let assets = Self.collectAssets(mediaType: .image)
        let calendar = Calendar(identifier: .gregorian)
        var items: [PhotoAssetItem] = []; items.reserveCapacity(assets.count)
        var seenIDs: Set<String> = []; seenIDs.reserveCapacity(assets.count)
        for asset in assets {
            if Task.isCancelled { break }
            seenIDs.insert(asset.localIdentifier)
            let item = await buildPhotoItem(
                asset: asset,
                userAlbumIDs: albumIndex[asset.localIdentifier] ?? [],
                isOnCellular: isOnCellular,
                calendar: calendar
            )
            items.append(item)
        }
        if !Task.isCancelled {
            photoProbeCache = photoProbeCache.filter { seenIDs.contains($0.key) }
        }
        return items
    }

    public func fetchPhotoItem(assetID: String) async -> PhotoAssetItem? {
        guard let asset = Self.fetchAsset(id: assetID), asset.mediaType == .image else { return nil }
        let isOnCellular = await checkCellularStatus() == .cellular
        let albumIDs = Self.userAlbumIDsContaining(asset: asset)
        return await buildPhotoItem(
            asset: asset,
            userAlbumIDs: albumIDs,
            isOnCellular: isOnCellular,
            calendar: Calendar(identifier: .gregorian)
        )
    }

    public func assetExists(id: String) -> Bool {
        Self.fetchAsset(id: id) != nil
    }

    public func currentRevisionFingerprint(assetID: String) -> String? {
        guard let asset = Self.fetchAsset(id: assetID) else { return nil }
        return Self.revisionFingerprint(for: asset)
    }

    public func loadThumbnailPNGData(assetID: String, maxDimension: Int = 240) async -> Data? {
        guard !Task.isCancelled, let asset = Self.fetchAsset(id: assetID) else { return nil }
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

    public func resolveLocalVideoURLWithRevision(
        assetID: String,
        allowNetwork: Bool,
        expectedFingerprint: String? = nil,
        onRequestID: (@Sendable (PHImageRequestID) -> Void)? = nil
    ) async throws -> (url: URL, revisionFingerprint: String) {
        guard let asset = Self.fetchAsset(id: assetID) else { throw ShrinkrollServiceError.assetNotFound }
        let fingerprintBefore = Self.revisionFingerprint(for: asset)
        if let expectedFingerprint, !expectedFingerprint.isEmpty, fingerprintBefore != expectedFingerprint {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        let url: URL = try await Self.runCancellableImageRequest(onRequestID: onRequestID) { finish in
            let opts = PHVideoRequestOptions(); opts.version = .current; opts.deliveryMode = .highQualityFormat; opts.isNetworkAccessAllowed = allowNetwork
            return PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { avAsset, _, info in
                if (info?[PHImageCancelledKey] as? Bool) == true { finish(.failure(CancellationError())); return }
                if let urlAsset = avAsset as? AVURLAsset, urlAsset.url.isFileURL { finish(.success(urlAsset.url)); return }
                finish(.failure(Self.resolveMediaError(info: info, allowNetwork: allowNetwork, isMissing: avAsset == nil, fallback: "Could not resolve a local video file URL.")))
            }
        }
        guard let assetAfter = Self.fetchAsset(id: assetID) else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        let fingerprintAfter = Self.revisionFingerprint(for: assetAfter)
        guard let validated = SafetyGuards.validateResolvedRevision(
            expectedFingerprint: expectedFingerprint,
            fingerprintBefore: fingerprintBefore,
            fingerprintAfter: fingerprintAfter
        ) else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        return (url: url, revisionFingerprint: validated)
    }

    public func resolveLocalVideoURL(
        assetID: String,
        allowNetwork: Bool,
        expectedFingerprint: String? = nil,
        onRequestID: (@Sendable (PHImageRequestID) -> Void)? = nil
    ) async throws -> URL {
        try await resolveLocalVideoURLWithRevision(
            assetID: assetID,
            allowNetwork: allowNetwork,
            expectedFingerprint: expectedFingerprint,
            onRequestID: onRequestID
        ).url
    }

    public func resolveLocalImageData(
        assetID: String,
        allowNetwork: Bool,
        expectedFingerprint: String? = nil,
        onRequestID: (@Sendable (PHImageRequestID) -> Void)? = nil
    ) async throws -> Data {
        guard let asset = Self.fetchAsset(id: assetID) else { throw ShrinkrollServiceError.assetNotFound }
        let fingerprintBefore = Self.revisionFingerprint(for: asset)
        if let expectedFingerprint, !expectedFingerprint.isEmpty, fingerprintBefore != expectedFingerprint {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        let data: Data = try await Self.runCancellableImageRequest(onRequestID: onRequestID) { finish in
            let opts = PHImageRequestOptions(); opts.version = .current; opts.deliveryMode = .highQualityFormat; opts.isNetworkAccessAllowed = allowNetwork; opts.isSynchronous = false
            return PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, _, _, info in
                if (info?[PHImageCancelledKey] as? Bool) == true { finish(.failure(CancellationError())); return }
                if let data, !data.isEmpty { finish(.success(data)); return }
                finish(.failure(Self.resolveMediaError(info: info, allowNetwork: allowNetwork, isMissing: data == nil || data?.isEmpty == true, fallback: "Could not load image data from Photos.")))
            }
        }
        guard let assetAfter = Self.fetchAsset(id: assetID) else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        let fingerprintAfter = Self.revisionFingerprint(for: assetAfter)
        guard SafetyGuards.validateResolvedRevision(
            expectedFingerprint: expectedFingerprint,
            fingerprintBefore: fingerprintBefore,
            fingerprintAfter: fingerprintAfter
        ) != nil else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        return data
    }

    public func probeResolvedVideo(url: URL, asset: VideoAssetItem, expectedFingerprint: String) async throws -> VideoAssetItem {
        try Task.checkCancellation()
        guard !expectedFingerprint.isEmpty else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        guard let liveAssetBefore = Self.fetchAsset(id: asset.id) else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        let fingerprintBefore = Self.revisionFingerprint(for: liveAssetBefore)
        guard fingerprintBefore == expectedFingerprint else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        guard let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init), fileSize > 0 else {
            throw ShrinkrollServiceError.invalidMedia("Resolved video file size could not be read.")
        }
        let probe = await Self.inspectLocalVideoURL(url)
        guard probe.isPlayable, let duration = probe.durationSeconds, duration.isFinite, duration > 0, probe.videoTrackCount >= 1 else {
            throw ShrinkrollServiceError.invalidMedia("Resolved video is unplayable or has invalid tracks or duration.")
        }
        guard let liveAssetAfter = Self.fetchAsset(id: asset.id) else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        let fingerprintAfter = Self.revisionFingerprint(for: liveAssetAfter)
        guard SafetyGuards.validateProbedRevision(
            expectedFingerprint: expectedFingerprint,
            fingerprintBeforeProbe: fingerprintBefore,
            fingerprintAfterProbe: fingerprintAfter
        ) else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        var updatedDescriptor = asset.descriptor
        updatedDescriptor.isInCloud = false
        updatedDescriptor.isHDR = probe.isHDR
        updatedDescriptor.hasUnknownHDRColorProfile = probe.isHDR && (probe.hdrTransferFunction == nil || probe.hdrTransferFunction?.hasSuffix("Unknown") == true)
        updatedDescriptor.audioTrackCount = probe.audioTrackCount
        let modDate = Self.sanitizeDate(liveAssetAfter.modificationDate) ?? asset.modificationDate
        return VideoAssetItem(
            id: asset.id, creationDate: asset.creationDate, durationSeconds: duration,
            pixelWidth: liveAssetAfter.pixelWidth,
            pixelHeight: liveAssetAfter.pixelHeight,
            knownByteSize: fileSize, isInCloud: false, isHDR: probe.isHDR,
            audioTrackCount: probe.audioTrackCount, videoTrackCount: probe.videoTrackCount, descriptor: updatedDescriptor,
            location: asset.location, caption: asset.caption, isFavorite: liveAssetAfter.isFavorite,
            userAlbumIDs: Self.userAlbumIDsContaining(asset: liveAssetAfter),
            hasVerifiedTrackCounts: true,
            modificationDate: modDate,
            sourceRevisionFingerprint: fingerprintAfter,
            hdrTransferFunction: probe.hdrTransferFunction
        )
    }

    public func saveToPhotos(
        _ request: SaveToPhotosRequest,
        attemptID: UUID,
        originalAssetID: String,
        journal: PlaceholderJournalStore
    ) async throws -> (savedAssetID: String, journalError: String?) {
        do { try journal.preflightWritability() } catch { throw ShrinkrollServiceError.saveFailed("Save journal is not writable: \(error.localizedDescription)") }
        let placeholderIDLock = OSAllocatedUnfairLock<String?>(initialState: nil)
        let failureLock = OSAllocatedUnfairLock<String?>(initialState: nil)
        let journalFailureLock = OSAllocatedUnfairLock<String?>(initialState: nil)
        let createdChangeRequestLock = OSAllocatedUnfairLock<Bool>(initialState: false)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let changeRequest: PHAssetChangeRequest? = request.kind == .video
                    ? PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: request.fileURL)
                    : PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: request.fileURL)
                guard let changeRequest else { failureLock.withLock { $0 = "Photos could not create an asset from the exported file." }; return }
                createdChangeRequestLock.withLock { $0 = true }
                if let creationDate = Self.sanitizeDate(request.creationDate) { changeRequest.creationDate = creationDate }
                if request.preserveGPS {
                    if let coord = request.location, coord.isValid { changeRequest.location = CLLocation(latitude: coord.latitude, longitude: coord.longitude) }
                } else { changeRequest.location = nil }
                changeRequest.isFavorite = request.isFavorite
                if #available(iOS 27, *) { changeRequest.caption = (request.caption?.isEmpty == false) ? request.caption : nil }
                guard let placeholder = changeRequest.placeholderForCreatedAsset, !placeholder.localIdentifier.isEmpty else {
                    failureLock.withLock { $0 = "Photos may have created a copy without returning an identifier. Check Photos before retrying." }; return
                }
                let localID = placeholder.localIdentifier
                placeholderIDLock.withLock { $0 = localID }
                do { try journal.record(PendingSaveJournalEntry(attemptID: attemptID, originalAssetID: originalAssetID, placeholderAssetID: localID)) } catch {
                    journalFailureLock.withLock { $0 = "Failed to persist save journal: \(error.localizedDescription)" }
                }
                if !request.userAlbumIDs.isEmpty {
                    PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: request.userAlbumIDs, options: nil).enumerateObjects { collection, _, _ in
                        guard collection.assetCollectionType == .album, collection.canPerform(.addContent) else { return }
                        PHAssetCollectionChangeRequest(for: collection)?.addAssets([placeholder] as NSArray)
                    }
                }
            }
        } catch {
            try? journal.remove(attemptID: attemptID)
            if Self.isPhotosUserCancelled(error) {
                throw ShrinkrollServiceError.userCancelled
            }
            throw ShrinkrollServiceError.saveFailed(error.localizedDescription)
        }
        if let savedID = placeholderIDLock.withLock({ $0 }), !savedID.isEmpty {
            let jErr = journalFailureLock.withLock { $0 }
            return (savedAssetID: savedID, journalError: jErr)
        }
        if createdChangeRequestLock.withLock({ $0 }) {
            throw ShrinkrollServiceError.ambiguousSave(
                "Photos may have created a copy without returning an identifier. Check Photos before retrying."
            )
        }
        try? journal.remove(attemptID: attemptID)
        if let failure = failureLock.withLock({ $0 }) {
            throw ShrinkrollServiceError.saveFailed(failure)
        }
        throw ShrinkrollServiceError.saveFailed("Photos could not create an asset from the exported file.")
    }

    public func isAssetMatchingRevision(assetID: String, expected: SourceMediaDescriptor) -> Bool {
        guard let asset = Self.fetchAsset(id: assetID) else { return false }
        let expectedMediaType: PHAssetMediaType = expected.kind == .video ? .video : .image
        guard asset.mediaType == expectedMediaType else { return false }
        let resources = PHAssetResource.assetResources(for: asset)
        let currentFingerprint = Self.revisionFingerprint(for: asset, resources: resources)
        return SafetyGuards.revisionMatches(
            expected: expected,
            currentFingerprint: currentFingerprint,
            currentCreationDate: Self.sanitizeDate(asset.creationDate),
            currentModificationDate: Self.sanitizeDate(asset.modificationDate),
            currentPixelWidth: asset.pixelWidth,
            currentPixelHeight: asset.pixelHeight,
            currentDurationSeconds: asset.mediaType == .video ? (asset.duration.isFinite ? asset.duration : nil) : nil
        )
    }

    public func isOriginalUnchanged(originalID: String, expected: SourceMediaDescriptor) -> Bool {
        isAssetMatchingRevision(assetID: originalID, expected: expected)
    }

    public func fetchSavedAssetInspection(
        assetID: String,
        kind: MediaKind,
        expectedFavorite: Bool,
        expectedAlbumIDs: [String],
        expectedHDR: Bool,
        expectedHDRTransfer: String? = nil
    ) async -> SavedAssetInspection? {
        guard let asset = Self.fetchAsset(id: assetID) else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        let resourceBytes = Self.resourceByteSize(Self.preferredResource(from: resources, kind: kind))
        let creationDate = Self.sanitizeDate(asset.creationDate)
        let modificationDate = Self.sanitizeDate(asset.modificationDate)
        let fingerprint = Self.revisionFingerprint(for: asset, resources: resources)
        let location = Self.sanitizeCoordinate(asset.location)
        let caption = Self.readCaption(from: asset)
        let favoriteMatched = (asset.isFavorite == expectedFavorite)
        let albumsMatched = Self.matchesExpectedAlbums(asset: asset, expectedAlbumIDs: expectedAlbumIDs)
        switch kind {
        case .video:
            let p = await Self.probeLocalVideo(asset: asset)
            let desc = SavedAssetDescriptor(
                assetID: asset.localIdentifier,
                existsLocally: !p.isInCloud && p.hasLocalAsset,
                isPlayableOrDecodable: p.hasLocalAsset && p.isPlayable,
                outputBytes: resourceBytes ?? p.localFileBytes ?? 0,
                durationSeconds: p.durationSeconds,
                videoTrackCount: p.videoTrackCount,
                playableAudioTrackCount: p.playableAudioTrackCount,
                creationDate: creationDate,
                location: location,
                caption: caption,
                favoriteMatched: favoriteMatched,
                albumsMatched: albumsMatched,
                hdrTransferFunction: p.hdrTransferFunction
            )
            let hdrEval = SafetyGuards.evaluateHDRColorPreservation(
                expectedHDR: expectedHDR,
                expectedHDRTransfer: expectedHDRTransfer,
                hasReadableColorFormat: p.hasReadableColorFormat,
                probeIsHDR: p.isHDR,
                probeHDRTransfer: p.hdrTransferFunction
            )
            return SavedAssetInspection(
                descriptor: desc,
                favoriteMatched: favoriteMatched,
                albumsMatched: albumsMatched,
                colorPreserved: hdrEval.colorPreserved,
                outputIsHDR: hdrEval.outputIsHDR,
                modificationDate: modificationDate,
                sourceRevisionFingerprint: fingerprint,
                hdrTransferFunction: p.hdrTransferFunction,
                pixelWidth: asset.pixelWidth > 0 ? asset.pixelWidth : nil,
                pixelHeight: asset.pixelHeight > 0 ? asset.pixelHeight : nil
            )
        case .photo:
            let data = try? await resolveLocalImageData(assetID: assetID, allowNetwork: false)
            let desc = SavedAssetDescriptor(
                assetID: asset.localIdentifier,
                existsLocally: data.map { !$0.isEmpty } ?? false,
                isPlayableOrDecodable: data.map { Self.verifyStrictDecodablePhoto(data: $0) } ?? false,
                outputBytes: resourceBytes ?? data.map { Int64($0.count) } ?? 0,
                durationSeconds: nil,
                videoTrackCount: 0,
                playableAudioTrackCount: 0,
                creationDate: creationDate,
                location: location,
                caption: caption,
                favoriteMatched: favoriteMatched,
                albumsMatched: albumsMatched,
                hdrTransferFunction: nil
            )
            return SavedAssetInspection(
                descriptor: desc,
                favoriteMatched: favoriteMatched,
                albumsMatched: albumsMatched,
                colorPreserved: nil,
                modificationDate: modificationDate,
                sourceRevisionFingerprint: fingerprint,
                hdrTransferFunction: nil,
                pixelWidth: asset.pixelWidth > 0 ? asset.pixelWidth : nil,
                pixelHeight: asset.pixelHeight > 0 ? asset.pixelHeight : nil
            )
        }
    }
    public func moveToRecentlyDeleted(assetIDs: [String], requiringSurvivingIDs: [String] = []) async throws {
        var seen: Set<String> = []; let uniqueIDs = assetIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !uniqueIDs.isEmpty else { return }
        var seenSurviving: Set<String> = []; let uniqueSurviving = requiringSurvivingIDs.filter { !$0.isEmpty && seenSurviving.insert($0).inserted }
        if !uniqueSurviving.isEmpty && !seen.isDisjoint(with: seenSurviving) {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        try await Self.performVerifiedDelete {
            if !uniqueSurviving.isEmpty {
                let surviving = PHAsset.fetchAssets(withLocalIdentifiers: uniqueSurviving, options: nil)
                guard surviving.count == uniqueSurviving.count else { return false }
            }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: uniqueIDs, options: nil)
            guard assets.count == uniqueIDs.count else { return false }
            PHAssetChangeRequest.deleteAssets(assets); return true
        }
    }
    public func moveOriginalToRecentlyDeletedVerified(
        originalID: String,
        savedID: String,
        expectedOriginalFingerprint: String,
        expectedSavedFingerprint: String
    ) async throws {
        guard !originalID.isEmpty,
              !savedID.isEmpty,
              savedID != originalID,
              !expectedOriginalFingerprint.isEmpty,
              !expectedSavedFingerprint.isEmpty
        else {
            throw ShrinkrollServiceError.assetNotFoundOrChanged
        }
        try await Self.performVerifiedDelete {
            guard !expectedOriginalFingerprint.isEmpty, !expectedSavedFingerprint.isEmpty else {
                return false
            }
            let savedFetch = PHAsset.fetchAssets(withLocalIdentifiers: [savedID], options: nil)
            let originalFetch = PHAsset.fetchAssets(withLocalIdentifiers: [originalID], options: nil)
            guard savedFetch.count == 1, originalFetch.count == 1,
                  let s = savedFetch.firstObject, let o = originalFetch.firstObject,
                  s.localIdentifier != o.localIdentifier,
                  Self.revisionFingerprint(for: o) == expectedOriginalFingerprint,
                  Self.revisionFingerprint(for: s) == expectedSavedFingerprint
            else { return false }
            PHAssetChangeRequest.deleteAssets([o] as NSArray); return true
        }
    }
    public func moveDefectiveCopyToRecentlyDeleted(savedID: String, originalID: String) async throws {
        guard !savedID.isEmpty, !originalID.isEmpty, savedID != originalID else { throw ShrinkrollServiceError.assetNotFoundOrChanged }
        try await Self.performVerifiedDelete {
            let savedFetch = PHAsset.fetchAssets(withLocalIdentifiers: [savedID], options: nil)
            let originalFetch = PHAsset.fetchAssets(withLocalIdentifiers: [originalID], options: nil)
            guard savedFetch.count == 1, originalFetch.count == 1,
                  let savedAsset = savedFetch.firstObject, let originalAsset = originalFetch.firstObject,
                  savedAsset.localIdentifier != originalAsset.localIdentifier
            else { return false }
            PHAssetChangeRequest.deleteAssets([savedAsset] as NSArray); return true
        }
    }

    public static func sanitizeCoordinate(_ loc: CLLocation?) -> Coordinate2D? {
        loc.flatMap { let c = Coordinate2D(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude); return c.isValid ? c : nil }
    }
    public static func sanitizeDate(_ date: Date?) -> Date? { date.flatMap { $0.timeIntervalSinceReferenceDate.isFinite ? $0 : nil } }

    private final class LibraryObserver: NSObject, PHPhotoLibraryChangeObserver {
        private let continuation: AsyncStream<Void>.Continuation
        init(continuation: AsyncStream<Void>.Continuation) { self.continuation = continuation }
        func photoLibraryDidChange(_ changeInstance: PHChange) { continuation.yield(()) }
    }
    private struct PendingImageRequest<Value: Sendable>: Sendable {
        var requestID: PHImageRequestID = PHInvalidImageRequestID, continuation: CheckedContinuation<Value, Error>?, cancelled = false
        mutating func takeContinuation() -> CheckedContinuation<Value, Error>? { defer { continuation = nil }; return continuation }
    }
    private struct VideoProbeResult: Sendable {
        let hasLocalAsset: Bool, isInCloud: Bool, isPlayable: Bool, isHDR: Bool, hdrTransferFunction: String?, hasReadableColorFormat: Bool, hasVerifiedTrackCounts: Bool
        let durationSeconds: TimeInterval?, videoTrackCount: Int, audioTrackCount: Int, playableAudioTrackCount: Int, localFileBytes: Int64?
        static func empty(inCloud: Bool = false, localBytes: Int64? = nil) -> VideoProbeResult {
            VideoProbeResult(hasLocalAsset: false, isInCloud: inCloud, isPlayable: false, isHDR: false, hdrTransferFunction: nil,
                             hasReadableColorFormat: false, hasVerifiedTrackCounts: false, durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0, playableAudioTrackCount: 0, localFileBytes: localBytes)
        }
    }
    private func unregisterChangeObserver(id: UUID) {
        if let observer = changeObservers.removeValue(forKey: id) { PHPhotoLibrary.shared().unregisterChangeObserver(observer) }
    }
    private func buildPhotoItem(
        asset: PHAsset,
        userAlbumIDs: [String],
        isOnCellular: Bool,
        calendar: Calendar
    ) async -> PhotoAssetItem {
        let resources = PHAssetResource.assetResources(for: asset)
        let resourceBytes = Self.resourceByteSize(Self.preferredResource(from: resources, kind: .photo))
        let modDate = Self.sanitizeDate(asset.modificationDate)
        let probe: (isInCloud: Bool, byteSize: Int64?)
        if let cached = photoProbeCache[asset.localIdentifier], cached.modificationDate == modDate, cached.byteSize != nil {
            probe = (cached.isInCloud, resourceBytes ?? cached.byteSize)
        } else {
            let fresh = await Self.probeLocalPhoto(asset: asset, resourceBytes: resourceBytes)
            photoProbeCache[asset.localIdentifier] = CachedPhotoProbe(
                modificationDate: modDate,
                byteSize: fresh.byteSize,
                isInCloud: fresh.isInCloud
            )
            probe = fresh
        }
        let sub = asset.mediaSubtypes
        let creationDate = Self.sanitizeDate(asset.creationDate)
        let descriptor = MediaDescriptor(
            isSlowMotion: false, isCinematic: false, isSpatialVideo: sub.contains(.spatialMedia),
            isLivePhoto: sub.contains(.photoLive), representsBurst: asset.representsBurst, isHidden: asset.isHidden,
            isEdited: resources.contains { $0.type == .adjustmentData || $0.type == .fullSizePhoto },
            isRawPlusJpegPair: Self.isRawPlusJpegPair(resources: resources), audioTrackCount: 0,
            isHDR: sub.contains(.photoHDR), isInCloud: probe.isInCloud, isOnCellular: isOnCellular
        )
        return PhotoAssetItem(
            id: asset.localIdentifier, monthKey: Self.monthKey(for: creationDate, calendar: calendar),
            creationDate: creationDate, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight,
            knownByteSize: probe.byteSize, isInCloud: probe.isInCloud, isScreenshot: sub.contains(.photoScreenshot),
            descriptor: descriptor, location: Self.sanitizeCoordinate(asset.location),
            caption: Self.readCaption(from: asset), isFavorite: asset.isFavorite,
            userAlbumIDs: userAlbumIDs,
            isRawPhoto: Self.containsRawResource(resources: resources),
            modificationDate: modDate,
            sourceRevisionFingerprint: Self.revisionFingerprint(for: asset, resources: resources)
        )
    }
    private nonisolated static func buildVideoItem(
        asset: PHAsset,
        userAlbumIDs: [String],
        isOnCellular: Bool
    ) async -> VideoAssetItem {
        let resources = PHAssetResource.assetResources(for: asset)
        let probe = await probeLocalVideo(asset: asset)
        let byteSize = resourceByteSize(preferredResource(from: resources, kind: .video))
            ?? probe.localFileBytes.flatMap { $0 > 0 ? $0 : nil }
        let sub = asset.mediaSubtypes
        let modDate = sanitizeDate(asset.modificationDate)
        let hasUnknownHDRProfile = probe.isHDR && (probe.hdrTransferFunction == nil || probe.hdrTransferFunction?.hasSuffix("Unknown") == true)
        let descriptor = MediaDescriptor(
            isSlowMotion: sub.contains(.videoHighFrameRate), isCinematic: sub.contains(.videoCinematic),
            isSpatialVideo: sub.contains(.spatialMedia), isLivePhoto: sub.contains(.photoLive),
            representsBurst: asset.representsBurst, isHidden: asset.isHidden,
            isEdited: resources.contains { $0.type == .adjustmentData || $0.type == .fullSizeVideo },
            isRawPlusJpegPair: false, audioTrackCount: probe.audioTrackCount,
            isHDR: probe.isHDR, hasUnknownHDRColorProfile: hasUnknownHDRProfile,
            isInCloud: probe.isInCloud, isOnCellular: isOnCellular
        )
        return VideoAssetItem(
            id: asset.localIdentifier, creationDate: sanitizeDate(asset.creationDate),
            durationSeconds: probe.durationSeconds ?? (asset.duration.isFinite ? max(0, asset.duration) : 0),
            pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight, knownByteSize: byteSize,
            isInCloud: probe.isInCloud, isHDR: probe.isHDR, audioTrackCount: probe.audioTrackCount,
            videoTrackCount: probe.videoTrackCount, descriptor: descriptor, location: sanitizeCoordinate(asset.location),
            caption: readCaption(from: asset), isFavorite: asset.isFavorite,
            userAlbumIDs: userAlbumIDs, hasVerifiedTrackCounts: probe.hasVerifiedTrackCounts,
            modificationDate: modDate,
            sourceRevisionFingerprint: revisionFingerprint(for: asset, resources: resources),
            hdrTransferFunction: probe.hdrTransferFunction
        )
    }
    private nonisolated static func revisionFingerprint(for asset: PHAsset, resources: [PHAssetResource]? = nil) -> String {
        let resolvedResources = resources ?? PHAssetResource.assetResources(for: asset)
        let summaries = resolvedResources.map { res in
            AssetResourceSummary(
                typeRawValue: res.type.rawValue,
                uniformTypeIdentifier: res.uniformTypeIdentifier,
                dataSize: resourceByteSize(res)
            )
        }
        return SafetyGuards.makeRevisionFingerprint(
            modificationDate: sanitizeDate(asset.modificationDate),
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            durationSeconds: asset.mediaType == .video ? (asset.duration.isFinite ? asset.duration : nil) : nil,
            resources: summaries
        )
    }
    private nonisolated static func isPhotosUserCancelled(_ error: Error) -> Bool {
        if let phError = error as? PHPhotosError, phError.code == .userCancelled { return true }
        let nsError = error as NSError
        return nsError.domain == PHPhotosErrorDomain && nsError.code == PHPhotosError.userCancelled.rawValue
    }
    private nonisolated static func performVerifiedDelete(_ changes: @escaping @Sendable () -> Bool) async throws {
        let missingLock = OSAllocatedUnfairLock(initialState: false)
        do { try await PHPhotoLibrary.shared().performChanges { if !changes() { missingLock.withLock { $0 = true } } } }
        catch {
            if isPhotosUserCancelled(error) { throw ShrinkrollServiceError.userCancelled }
            throw ShrinkrollServiceError.saveFailed(error.localizedDescription)
        }
        if missingLock.withLock({ $0 }) { throw ShrinkrollServiceError.assetNotFoundOrChanged }
    }

    private nonisolated static func runCancellableImageRequest<T: Sendable>(
        onRequestID: (@Sendable (PHImageRequestID) -> Void)?,
        start: @Sendable (@escaping @Sendable (Result<T, Error>) -> Void) -> PHImageRequestID
    ) async throws -> T {
        try Task.checkCancellation()
        let state = OSAllocatedUnfairLock(initialState: PendingImageRequest<T>())
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard state.withLock({ box -> Bool in if box.cancelled { return false }; box.continuation = continuation; return true }) else {
                    continuation.resume(throwing: CancellationError()); return
                }
                let reqID = start { result in state.withLock({ $0.takeContinuation() })?.resume(with: result) }
                let cancelAfter = state.withLock { box -> (Bool, CheckedContinuation<T, Error>?) in
                    box.requestID = reqID; return box.cancelled ? (true, box.takeContinuation()) : (false, nil)
                }
                onRequestID?(reqID)
                if cancelAfter.0 {
                    if reqID != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(reqID) }
                    cancelAfter.1?.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let (reqID, cont) = state.withLock { box -> (PHImageRequestID, CheckedContinuation<T, Error>?) in
                box.cancelled = true; return (box.requestID, box.takeContinuation())
            }
            if reqID != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(reqID) }
            cont?.resume(throwing: CancellationError())
        }
    }

    private nonisolated static func claimOnce(_ lock: OSAllocatedUnfairLock<Bool>) -> Bool {
        lock.withLock { done in guard !done else { return false }; done = true; return true }
    }
    private nonisolated static func resolveMediaError(info: [AnyHashable: Any]?, allowNetwork: Bool, isMissing: Bool, fallback: String) -> ShrinkrollServiceError {
        let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
        if !allowNetwork && (inCloud || isMissing) { return .inCloudRequiresDownload }
        return .downloadFailed((info?[PHImageErrorKey] as? Error)?.localizedDescription ?? fallback)
    }
    private nonisolated static func probeLocalVideo(asset: PHAsset) async -> VideoProbeResult {
        enum Lookup: Sendable { case fileURL(URL), inCloud, unavailable }
        let options = PHVideoRequestOptions(); options.version = .current; options.deliveryMode = .highQualityFormat; options.isNetworkAccessAllowed = false
        let lookup: Lookup = await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                guard Self.claimOnce(resumed) else { return }
                if let urlAsset = avAsset as? AVURLAsset, urlAsset.url.isFileURL { continuation.resume(returning: .fileURL(urlAsset.url)) }
                else if (info?[PHImageResultIsInCloudKey] as? Bool) == true { continuation.resume(returning: .inCloud) }
                else { continuation.resume(returning: .unavailable) }
            }
        }
        switch lookup {
        case .inCloud: return .empty(inCloud: true); case .unavailable: return .empty(); case .fileURL(let url): return await inspectLocalVideoURL(url)
        }
    }

    private nonisolated static func inspectLocalVideoURL(_ url: URL) async -> VideoProbeResult {
        let localBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let urlAsset = AVURLAsset(url: url)
        guard let (isPlayable, duration, tracks) = try? await urlAsset.load(.isPlayable, .duration, .tracks) else { return .empty(localBytes: localBytes) }
        let rawDuration = CMTimeGetSeconds(duration), validDuration = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : nil
        var videoCount = 0, audioCount = 0, playableAudioCount = 0, isHDR = false, hasReadableColorFormat = false
        var hdrTransferFunction: String?
        for track in tracks {
            if track.mediaType == .video {
                videoCount += 1
                if let chars = try? await track.load(.mediaCharacteristics), chars.contains(.containsHDRVideo) { isHDR = true }
                if let descs = try? await track.load(.formatDescriptions), !descs.isEmpty {
                    hasReadableColorFormat = true
                    if let transfer = detectHDRTransferFunction(descs) {
                        isHDR = true; hdrTransferFunction = transfer
                    }
                }
            } else if track.mediaType == .audio {
                audioCount += 1
                let playable = (try? await track.load(.isPlayable)) == true
                let durSecs = (try? await track.load(.timeRange)).map { CMTimeGetSeconds($0.duration) } ?? 0
                if playable && durSecs.isFinite && durSecs > 0 { playableAudioCount += 1 }
            }
        }
        return VideoProbeResult(
            hasLocalAsset: true, isInCloud: false, isPlayable: isPlayable, isHDR: isHDR, hdrTransferFunction: hdrTransferFunction,
            hasReadableColorFormat: hasReadableColorFormat, hasVerifiedTrackCounts: videoCount >= 1 && validDuration != nil, durationSeconds: validDuration,
            videoTrackCount: videoCount, audioTrackCount: audioCount, playableAudioTrackCount: playableAudioCount, localFileBytes: localBytes
        )
    }

    private nonisolated static func detectHDRTransferFunction(_ descriptions: [CMFormatDescription]) -> String? {
        VideoCompressionEngine.detectHDRTransferLabel(from: descriptions)
    }

    private nonisolated static func probeLocalPhoto(asset: PHAsset, resourceBytes: Int64?) async -> (isInCloud: Bool, byteSize: Int64?) {
        let editOpts = PHContentEditingInputRequestOptions(); editOpts.isNetworkAccessAllowed = false
        if #available(iOS 27, *) { editOpts.skipsDisplaySizeImage = true }
        enum EditProbe: Sendable { case local(Int64?), inCloud, fallback }
        let editResult: EditProbe = await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            asset.requestContentEditingInput(with: editOpts) { input, info in
                guard Self.claimOnce(resumed) else { return }
                if let url = input?.fullSizeImageURL {
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                    continuation.resume(returning: .local(size.flatMap { $0 > 0 ? $0 : nil }))
                } else if (info[PHContentEditingInputResultIsInCloudKey] as? Bool) == true { continuation.resume(returning: .inCloud) }
                else { continuation.resume(returning: .fallback) }
            }
        }
        if case .local(let urlBytes) = editResult { return (false, resourceBytes ?? urlBytes) }
        if case .inCloud = editResult { return (true, resourceBytes) }
        let imgOpts = PHImageRequestOptions()
        imgOpts.version = .current; imgOpts.deliveryMode = .highQualityFormat; imgOpts.isNetworkAccessAllowed = false; imgOpts.isSynchronous = false
        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: imgOpts) { data, _, _, info in
                guard Self.claimOnce(resumed) else { return }
                if let data, !data.isEmpty { continuation.resume(returning: (false, resourceBytes ?? Int64(data.count))) }
                else if (info?[PHImageResultIsInCloudKey] as? Bool) == true { continuation.resume(returning: (true, resourceBytes)) }
                else { continuation.resume(returning: (false, resourceBytes)) }
            }
        }
    }

    private nonisolated static func userAlbumIDsContaining(asset: PHAsset) -> [String] {
        var ids: [String] = []
        PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil).enumerateObjects { c, _, _ in
            if c.assetCollectionType == .album && c.canPerform(.addContent) {
                ids.append(c.localIdentifier)
            }
        }
        return ids
    }
    private nonisolated static func matchesExpectedAlbums(asset: PHAsset, expectedAlbumIDs: [String]) -> Bool {
        let expected = Set(expectedAlbumIDs.filter { !$0.isEmpty }); guard !expected.isEmpty else { return true }
        var actual: Set<String> = []
        PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil).enumerateObjects { c, _, _ in actual.insert(c.localIdentifier) }
        return expected.isSubset(of: actual)
    }
    private nonisolated static func verifyStrictDecodablePhoto(data: Data) -> Bool {
        ImageIntegrityVerifier.verifySingleFrameComplete(data: data)
    }
    private nonisolated static func mapAuthStatus(_ status: PHAuthorizationStatus) -> PhotoLibraryAuthState {
        switch status {
        case .notDetermined: .notDetermined; case .authorized: .authorized; case .limited: .limited
        case .denied: .denied; case .restricted: .restricted; @unknown default: .denied
        }
    }
    private nonisolated static func collectAssets(mediaType: PHAssetMediaType) -> [PHAsset] {
        let options = PHFetchOptions(); options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: mediaType, options: options)
        var assets: [PHAsset] = []; assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }; return assets
    }
    private nonisolated static func fetchAsset(id: String) -> PHAsset? {
        id.isEmpty ? nil : PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }
    private nonisolated static func preferredResource(from resources: [PHAssetResource], kind: MediaKind) -> PHAssetResource? {
        kind == .video
            ? (resources.first { $0.type == .fullSizeVideo } ?? resources.first { $0.type == .video } ?? resources.first)
            : (resources.first { $0.type == .fullSizePhoto } ?? resources.first { $0.type == .photo } ?? resources.first)
    }
    private nonisolated static func resourceByteSize(_ resource: PHAssetResource?) -> Int64? {
        if #available(iOS 27, *), let size = resource?.dataSize, size > 0 { return Int64(size) }; return nil
    }
    private nonisolated static func readCaption(from asset: PHAsset) -> String? {
        if #available(iOS 27, *), let caption = asset.extendedMetadata.caption, !caption.isEmpty { return caption }; return nil
    }
    private nonisolated static func containsRawResource(resources: [PHAssetResource]) -> Bool {
        resources.contains { r in
            (r.type == .photo || r.type == .fullSizePhoto)
                && (UTType(r.uniformTypeIdentifier)?.conforms(to: .rawImage) == true)
        }
    }
    private nonisolated static func isRawPlusJpegPair(resources: [PHAssetResource]) -> Bool {
        if resources.contains(where: { $0.type == .alternatePhoto }) { return true }
        var hasRaw = false, hasNonRaw = false
        for r in resources where r.type == .photo || r.type == .fullSizePhoto {
            if let ut = UTType(r.uniformTypeIdentifier), ut.conforms(to: .rawImage) { hasRaw = true } else { hasNonRaw = true }
        }
        return hasRaw && hasNonRaw
    }
    private nonisolated static func buildUserAlbumIndex(mediaType: PHAssetMediaType) -> [String: [String]] {
        var index: [String: [String]] = [:]
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        let fetchOptions = PHFetchOptions(); fetchOptions.predicate = NSPredicate(format: "mediaType == %d", mediaType.rawValue)
        albums.enumerateObjects { collection, _, _ in
            guard collection.canPerform(.addContent) else { return }
            let albumID = collection.localIdentifier
            PHAsset.fetchAssets(in: collection, options: fetchOptions).enumerateObjects { asset, _, _ in index[asset.localIdentifier, default: []].append(albumID) }
        }
        return index
    }
    private nonisolated static func monthKey(for date: Date?, calendar: Calendar) -> String {
        guard let date else { return "Unknown" }
        let c = calendar.dateComponents([.year, .month], from: date)
        return (c.year != nil && c.month != nil) ? String(format: "%04d-%02d", c.year!, c.month!) : "Unknown"
    }
    private nonisolated static func videoSortComparator(_ lhs: VideoAssetItem, _ rhs: VideoAssetItem) -> Bool {
        func rank(_ i: VideoAssetItem) -> Int { (i.isInCloud ? 2 : 0) + (i.knownByteSize == nil ? 1 : 0) }
        let lRank = rank(lhs), rRank = rank(rhs)
        if lRank != rRank { return lRank < rRank }
        if let lSize = lhs.knownByteSize, let rSize = rhs.knownByteSize, lSize != rSize { return lSize > rSize }
        return lhs.durationSeconds != rhs.durationSeconds ? lhs.durationSeconds > rhs.durationSeconds : lhs.id < rhs.id
    }
}
