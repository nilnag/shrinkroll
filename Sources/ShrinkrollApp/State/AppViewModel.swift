import Foundation
import Observation
import Photos
import PhotosUI
import ShrinkrollCore
import StoreKit
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppViewModel {
    private static let codecKey = "shrinkroll.defaultCodec"
    private static let gpsKey = "shrinkroll.preserveGPS"
    private static let reviewKey = "shrinkroll.hasPromptedReview"

    var authState: PhotoLibraryAuthState = .notDetermined
    var cellularStatus: CellularNetworkStatus = .unknown
    var videos: [VideoAssetItem] = []
    var photos: [PhotoAssetItem] = []
    var similarGroups: [SimilarPhotoGroup] = []
    var triageModel: SwipeTriageModel = SwipeTriageModel()
    var queue: BatchQueueStateMachine = BatchQueueStateMachine()
    var ledger: SavingsLedger = SavingsLedger()
    var selectedPreset: CompressionPreset = .balanced1080p
    var defaultCodec: VideoCodec { didSet { defaults.set(defaultCodec.rawValue, forKey: Self.codecKey) } }
    var preserveGPS: Bool { didSet { defaults.set(preserveGPS, forKey: Self.gpsKey) } }
    var activeProgress: Double = 0
    var activeStatusMessage: String?
    var isEncoding: Bool = false
    var lowPowerOrThermalNotice: String?
    var activeTab: Int = 0
    var isDemoMode: Bool = false
    var recoveryItems: [QueueItemRecord] = []
    var activeSheet: ActiveCompressionSheet?
    var isLoadingLibrary: Bool = false
    var isScanningSimilar: Bool = false
    var lastErrorMessage: String?
    var activeEncodingAssetID: String?
    var selectedPhotosSegment: PhotosSegment = .triage
    var thumbnailCache: [String: Data] = [:]

    private let photoLibrary: PhotoLibraryActor
    private let videoEngine: VideoCompressionEngine
    private let photoEngine: PhotoCompressionEngine
    private let queueStore: QueuePersistenceStore
    private let ledgerStore: SavingsLedgerStore
    private let defaults: UserDefaults
    private var hasBootstrapped = false
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var activeEncodeTask: Task<Void, Never>?

    init(
        photoLibrary: PhotoLibraryActor = PhotoLibraryActor(),
        videoEngine: VideoCompressionEngine = VideoCompressionEngine(),
        photoEngine: PhotoCompressionEngine = PhotoCompressionEngine(),
        defaults: UserDefaults = .standard
    ) {
        self.photoLibrary = photoLibrary; self.videoEngine = videoEngine
        self.photoEngine = photoEngine; self.defaults = defaults
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.queueStore = QueuePersistenceStore(fileURL: support.appendingPathComponent("shrinkroll-queue.json"))
        self.ledgerStore = SavingsLedgerStore(fileURL: support.appendingPathComponent("shrinkroll-ledger.json"))
        self.defaultCodec = defaults.string(forKey: Self.codecKey).flatMap(VideoCodec.init(rawValue:)) ?? .hevc
        self.preserveGPS = defaults.object(forKey: Self.gpsKey) as? Bool ?? true
        #if DEBUG
        if ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_MODE"] == "1" {
            let snap = DemoFixtures.makeSnapshot(screen: ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_SCREEN"], captionOSAvailable: isCaptionVerificationAvailable)
            isDemoMode = true; authState = .authorized
            videos = snap.videos; photos = snap.photos; similarGroups = snap.similarGroups
            ledger = snap.ledger; activeTab = snap.activeTab
            selectedPhotosSegment = snap.photosSegment; activeSheet = snap.activeSheet
            rebuildTriageModel(from: photos); return
        }
        #endif
        if let loaded = try? queueStore.load() {
            queue = loaded
            if !queue.recoverOnLaunch().isEmpty { persistQueue() }
            refreshRecoveryItems()
        }
        if let loadedLedger = try? ledgerStore.load() { ledger = loadedLedger }
        lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice()
    }

    var isOnCellular: Bool { cellularStatus == .cellular }
    var screenshotPhotos: [PhotoAssetItem] { photos.filter(\.isScreenshot) }
    var interruptedRestartItems: [QueueItemRecord] {
        queue.orderedItems.filter { if case .interruptedForRestart = $0.state { return true }; return false }
    }
    var sortedVideosLargestFirst: [VideoAssetItem] {
        videos.sorted { ($0.knownByteSize ?? -1, $0.creationDate ?? .distantPast) > ($1.knownByteSize ?? -1, $1.creationDate ?? .distantPast) }
    }
    var largePhotosSorted: [PhotoAssetItem] {
        photos.sorted { ($0.knownByteSize ?? -1, $0.creationDate ?? .distantPast) > ($1.knownByteSize ?? -1, $1.creationDate ?? .distantPast) }
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }; hasBootstrapped = true; guard !isDemoMode else { return }
        authState = await photoLibrary.authorizationStatus()
        cellularStatus = await photoLibrary.checkCellularStatus()
        lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice()
        if authState == .authorized || authState == .limited { await reloadMediaLibrary() }
    }
    func requestPhotosAccess() async {
        guard !isDemoMode else { return }
        authState = await photoLibrary.requestAuthorization()
        if authState == .authorized || authState == .limited { await reloadMediaLibrary() }
    }
    func reloadMediaLibrary() async {
        guard !isDemoMode else { return }
        isLoadingLibrary = true; defer { isLoadingLibrary = false }
        videos = await photoLibrary.fetchVideos(); photos = await photoLibrary.fetchPhotos()
        rebuildTriageModel(from: photos)
    }
    func loadThumbnailIfNeeded(assetID: String, maxDimension: Int = 240) async {
        guard !isDemoMode, thumbnailCache[assetID] == nil else { return }
        if let data = await photoLibrary.loadThumbnailPNGData(assetID: assetID, maxDimension: maxDimension) {
            if thumbnailCache.count > 160 { thumbnailCache.removeAll(keepingCapacity: true) }
            thumbnailCache[assetID] = data
        }
    }
    func presentLimitedLibraryPicker() {
        guard !isDemoMode, let scene = AppSystemHelpers.activeWindowScene(),
              var controller = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController else { return }
        while let presented = controller.presentedViewController { controller = presented }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }
    func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        if newPhase == .background, isEncoding {
            endBackgroundTaskIfNeeded()
            backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "ShrinkrollCancelEncode") { [weak self] in
                Task { @MainActor [weak self] in self?.endBackgroundTaskIfNeeded() }
            }
            let activeID = activeEncodingAssetID
            activeEncodeTask?.cancel(); activeEncodeTask = nil
            isEncoding = false; activeEncodingAssetID = nil
            activeStatusMessage = "Paused when app entered background."
            UIApplication.shared.isIdleTimerDisabled = false
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.videoEngine.cancelCurrent()
                if let activeID { try? self.queue.transition(activeID, to: .interruptedForRestart); self.persistQueue() }
                self.endBackgroundTaskIfNeeded()
            }
        } else if newPhase == .active {
            lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice()
            guard !isDemoMode else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.authState = await self.photoLibrary.authorizationStatus()
                self.cellularStatus = await self.photoLibrary.checkCellularStatus()
            }
        }
    }

    func eligibility(for video: VideoAssetItem) -> MediaEligibilityResult { var d = video.descriptor; d.isOnCellular = isOnCellular; return MediaEligibility.evaluate(d, codec: defaultCodec) }
    func eligibility(for photo: PhotoAssetItem) -> MediaEligibilityResult { var d = photo.descriptor; d.isOnCellular = isOnCellular; return MediaEligibility.evaluate(d, codec: defaultCodec) }

    func prepareVideoCompression(_ video: VideoAssetItem, trimRange: TrimRange? = nil) {
        lastErrorMessage = nil
        let result = eligibility(for: video)
        guard result.canCompress else { return }
        if let capBytes = selectedPreset.targetCapBytes {
            if trimRange == nil, let bytes = video.knownByteSize,
               BitrateCalculator.isAlreadyWithinCap(sourceBytes: bytes, targetCapBytes: capBytes)
            {
                lastErrorMessage = "This video is already within the \(selectedPreset.displayName) cap."; return
            }
            let plan = BitrateCalculator.calculate(durationSeconds: trimRange?.durationSeconds ?? video.durationSeconds, targetCapBytes: capBytes, hasAudio: video.audioTrackCount > 0, sourceBytes: video.knownByteSize)
            if case let .cannotFit(maxDur, target) = plan {
                activeSheet = .trimRequired(TrimPromptContext(id: video.id, title: videoDisplayTitle(video), sourceDuration: video.durationSeconds, maxDurationSeconds: maxDur, targetCapBytes: target, preset: selectedPreset))
                return
            }
        }
        if result.requiresConfirmationBeforeEncode {
            activeSheet = .confirmEncode(PendingEncodeConfirmation(id: video.id, title: videoDisplayTitle(video), kind: .video, preset: selectedPreset, codec: defaultCodec, originalBytes: video.knownByteSize, warnings: result.warnings, trimRange: trimRange))
            return
        }
        startVideoCompression(assetID: video.id, trimRange: trimRange, allowNetwork: !video.isInCloud)
    }

    func confirmPendingEncode(_ confirmation: PendingEncodeConfirmation) {
        activeSheet = nil
        let allowNetwork = confirmation.warnings.contains(.inCloudRequiresDownload)
        if confirmation.kind == .video { startVideoCompression(assetID: confirmation.id, trimRange: confirmation.trimRange, allowNetwork: allowNetwork) }
        else { startPhotoCompression(assetID: confirmation.id, allowNetwork: allowNetwork) }
    }

    func startVideoCompression(assetID: String, trimRange: TrimRange?, allowNetwork: Bool) {
        guard !isEncoding else { return }
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        guard let video = videos.first(where: { $0.id == assetID }) else { return }
        let est = selectedPreset.targetCapBytes ?? max(5_000_000, (video.knownByteSize ?? 100_000_000) / 3)
        if let err = AppSystemHelpers.freeSpaceError(estimatedOutputBytes: est) { lastErrorMessage = err; return }
        isEncoding = true; activeEncodingAssetID = assetID; activeProgress = 0; activeStatusMessage = "Preparing video…"
        UIApplication.shared.isIdleTimerDisabled = true
        activeEncodeTask = Task { @MainActor [weak self] in await self?.runVideoPipeline(video: video, trimRange: trimRange, allowNetwork: allowNetwork) }
    }

    func cancelActiveEncode() {
        activeEncodeTask?.cancel(); activeEncodeTask = nil
        let activeID = activeEncodingAssetID
        isEncoding = false; activeEncodingAssetID = nil; activeProgress = 0
        activeStatusMessage = "Compression cancelled."
        UIApplication.shared.isIdleTimerDisabled = false
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.videoEngine.cancelCurrent()
            if let activeID { try? self.queue.transition(activeID, to: .interruptedForRestart); self.persistQueue() }
        }
    }

    func resumeInterruptedItems() {
        let targets = interruptedRestartItems
        guard !targets.isEmpty else { return }
        for record in targets { try? queue.restartInterrupted(for: record.id) }
        persistQueue()
        if let first = targets.first { startVideoCompression(assetID: first.id, trimRange: first.job.expectation.trimRange, allowNetwork: false) }
    }

    func preparePhotoCompression(_ photo: PhotoAssetItem) {
        lastErrorMessage = nil
        let result = eligibility(for: photo)
        guard result.canCompress else { return }
        if result.requiresConfirmationBeforeEncode {
            activeSheet = .confirmEncode(PendingEncodeConfirmation(id: photo.id, title: photoDisplayTitle(photo), kind: .photo, preset: selectedPreset, codec: defaultCodec, originalBytes: photo.knownByteSize, warnings: result.warnings, trimRange: nil))
            return
        }
        startPhotoCompression(assetID: photo.id, allowNetwork: !photo.isInCloud)
    }

    func startPhotoCompression(assetID: String, allowNetwork: Bool) {
        guard !isEncoding else { return }
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        guard let photo = photos.first(where: { $0.id == assetID }) else { return }
        if let err = AppSystemHelpers.freeSpaceError(estimatedOutputBytes: max(500_000, (photo.knownByteSize ?? 4_000_000) / 3)) {
            lastErrorMessage = err; return
        }
        isEncoding = true; activeEncodingAssetID = assetID; activeProgress = 0.2; activeStatusMessage = "Compressing photo on device…"
        activeEncodeTask = Task { @MainActor [weak self] in await self?.runPhotoPipeline(photo: photo, allowNetwork: allowNetwork) }
    }

    func scanSimilarPhotos() async {
        guard !isDemoMode, !isScanningSimilar else { return }
        isScanningSimilar = true; defer { isScanningSimilar = false }
        var candidates: [FeaturePrintCandidate] = []; var byID: [String: PhotoAssetItem] = [:]
        for photo in photos.prefix(120) where !photo.isInCloud {
            guard let data = try? await photoLibrary.resolveLocalImageData(assetID: photo.id, allowNetwork: false),
                  let vector = await photoEngine.computeFeaturePrint(imageData: data)
            else { continue }
            let sharp = await photoEngine.computeSharpnessEstimate(imageData: data)
            candidates.append(FeaturePrintCandidate(id: photo.id, vector: vector, sharpnessScore: sharp, pixelWidth: photo.pixelWidth, pixelHeight: photo.pixelHeight, fileBytes: photo.knownByteSize ?? Int64(data.count)))
            byID[photo.id] = photo
        }
        similarGroups = SimilarityClusterer.cluster(candidates).compactMap { cluster in
            let members = ([cluster.keeperID] + cluster.duplicateIDs).compactMap { byID[$0] }
            return members.count >= 2 ? SimilarPhotoGroup(keeperID: cluster.keeperID, duplicateIDs: cluster.duplicateIDs, items: members) : nil
        }
    }

    func performTriage(_ action: TriageAction, itemID: String? = nil, inMonth monthKey: String?) { AccessibilityNotification.Announcement(triageModel.perform(action, for: itemID, inMonth: monthKey)).post() }
    func handleTriageSwipe(translationX: Double, inMonth monthKey: String?) { if let msg = triageModel.mapSwipe(translationX: translationX, inMonth: monthKey) { AccessibilityNotification.Announcement(msg).post() } }
    func queueDuplicateIDs(_ ids: [String]) {
        for id in ids { triageModel.perform(.queueForRecentlyDeleted, for: id) }
        AccessibilityNotification.Announcement("Queued \(ids.count) similar photos for Recently Deleted.").post()
    }

    func commitQueuedTriageToRecentlyDeleted() async {
        let ids = triageModel.queuedAssetIDs
        guard !ids.isEmpty else { return }
        let bytes = ids.reduce(Int64(0)) { total, id in
            let next = photos.first(where: { $0.id == id })?.knownByteSize ?? 0
            let (sum, overflow) = total.addingReportingOverflow(next)
            return overflow ? Int64.max : sum
        }
        if isDemoMode { ledger.addPending(bytes); photos.removeAll { ids.contains($0.id) }; rebuildTriageModel(from: photos); return }
        do {
            try await photoLibrary.moveToRecentlyDeleted(assetIDs: ids)
            ledger.addPending(bytes); persistLedger(); await reloadMediaLibrary()
        } catch { lastErrorMessage = error.localizedDescription }
    }

    func acceptVerifiedDelete(for receipt: VerifiedSaveReceipt) async {
        if isDemoMode { ledger.addPending(receipt.savedBytes); activeSheet = nil; return }
        do {
            try await photoLibrary.moveToRecentlyDeleted(assetIDs: [receipt.originalAssetID])
            try? queue.markDeleteAccepted(for: receipt.originalAssetID); persistQueue()
            ledger.addPending(receipt.savedBytes); persistLedger(); activeSheet = nil
            requestReviewIfEligible(verifiedSavedBytes: receipt.savedBytes, hadErrorOrCancel: false)
            await reloadMediaLibrary()
        } catch {
            try? queue.markDeleteDeclined(for: receipt.originalAssetID); persistQueue()
            lastErrorMessage = error.localizedDescription
        }
    }

    func keepBoth(for originalAssetID: String) {
        if !isDemoMode { try? queue.markKeepBoth(for: originalAssetID); persistQueue(); refreshRecoveryItems() }
        activeSheet = nil
    }
    func markOriginalAlreadyRemoved(for originalAssetID: String) {
        if !isDemoMode { try? queue.markOriginalAlreadyDeleted(for: originalAssetID); persistQueue(); refreshRecoveryItems() }
        if recoveryItems.isEmpty { activeSheet = nil }
    }

    func reverifyRecoveredItem(_ record: QueueItemRecord) async {
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        let savedID: String? = switch record.state {
        case let .interruptedBetweenSaveAndDelete(id, _, _): id
        case let .interruptedDuringSave(placeholderID): placeholderID
        default: nil
        }
        guard let targetSavedID = savedID else {
            try? queue.transition(record.id, to: .interruptedForRestart); persistQueue(); refreshRecoveryItems(); return
        }
        if case .interruptedDuringSave = record.state { try? queue.transition(record.id, to: .verifyingSavedAsset(savedAssetID: targetSavedID)) }
        let descriptor = await photoLibrary.fetchSavedAssetDescriptor(assetID: targetSavedID, kind: record.job.source.kind)
        let outcome = try? queue.verifyAndAdvance(for: record.id, saved: descriptor)
        persistQueue(); refreshRecoveryItems()
        if case let .passed(receipt) = outcome { presentVerificationSheet(for: record.job, receipt: receipt, descriptor: descriptor) }
        else { lastErrorMessage = "Saved copy did not pass verification. Original was kept untouched." }
    }

    func requestReviewIfEligible(verifiedSavedBytes: Int64, hadErrorOrCancel: Bool) {
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif
        let provisioned = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
        let ctx = ReviewPromptContext(isDebugBuild: isDebugBuild, isTestFlightOrProvisioned: provisioned, hasPromptedBefore: defaults.bool(forKey: Self.reviewKey), hadErrorOrCancellation: hadErrorOrCancel, verifiedSavedBytes: verifiedSavedBytes)
        guard ReviewPromptPolicy.evaluate(ctx) == .requestReview, let scene = AppSystemHelpers.activeWindowScene() else { return }
        AppStore.requestReview(in: scene)
        defaults.set(true, forKey: Self.reviewKey)
    }

    func videoDisplayTitle(_ video: VideoAssetItem) -> String { video.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Video Clip" }
    func photoDisplayTitle(_ photo: PhotoAssetItem) -> String { photo.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? (photo.isScreenshot ? "Screenshot" : "Photo") }

    private func runVideoPipeline(video: VideoAssetItem, trimRange: TrimRange?, allowNetwork: Bool) async {
        defer { isEncoding = false; activeEncodingAssetID = nil; activeEncodeTask = nil; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            activeStatusMessage = allowNetwork ? "Downloading from iCloud…" : "Reading local video…"
            let sourceURL = try await photoLibrary.resolveLocalVideoURL(assetID: video.id, allowNetwork: allowNetwork)
            let diskSize = Int64((try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let source = video.makeSourceDescriptor() ?? SourceMediaDescriptor(assetID: video.id, kind: .video, originalBytes: max(1, diskSize), durationSeconds: video.durationSeconds, videoTrackCount: max(1, video.videoTrackCount), audioTrackCount: max(0, video.audioTrackCount), creationDate: video.creationDate, location: video.location, caption: video.caption)
            let job = CompressionJobSpec(preset: selectedPreset, codec: defaultCodec, source: source, expectation: EncodeExpectation(trimRange: trimRange, targetCapBytes: selectedPreset.targetCapBytes, preserveGPS: preserveGPS, verifyCaption: isCaptionVerificationAvailable))
            queue.enqueue(job: job); try? queue.transition(video.id, to: .encoding(progress: 0)); persistQueue()
            var outputURL: URL?; var outputBytes: Int64 = 0
            for await event in await videoEngine.compressVideo(sourceURL: sourceURL, preset: selectedPreset, codec: defaultCodec, sourceBytes: source.originalBytes, trimRange: trimRange, preserveGPS: preserveGPS) {
                switch event {
                case let .progress(f): activeProgress = f; activeStatusMessage = "Encoding on device (\(Int((f * 100).rounded()))%)…"; try? queue.transition(video.id, to: .encoding(progress: f))
                case .retrying: activeStatusMessage = "Refining bitrate to fit preset cap…"
                case let .finished(url, bytes, _): outputURL = url; outputBytes = bytes
                case .alreadyWithinCap: failJob(video.id, "This video is already within the \(selectedPreset.displayName) cap."); return
                case let .exceededCap(actual, cap): failJob(video.id, "Encoded copy (\(DecimalByteFormatter.format(actual))) exceeded \(DecimalByteFormatter.format(cap)). Try trimming."); return
                case let .insufficientSpace(req, avail): failJob(video.id, ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: req, availableBytes: avail).localizedDescription); return
                case .cancelled: try? queue.transition(video.id, to: .interruptedForRestart); persistQueue(); return
                case let .failed(reason): failJob(video.id, reason); return
                }
            }
            guard let fileURL = outputURL, outputBytes > 0 else { return }
            try await saveAndVerify(fileURL: fileURL, job: job, isFavorite: video.isFavorite, userAlbumIDs: video.userAlbumIDs, caption: video.caption)
        } catch { failJob(video.id, error.localizedDescription) }
    }

    private func runPhotoPipeline(photo: PhotoAssetItem, allowNetwork: Bool) async {
        defer { isEncoding = false; activeEncodingAssetID = nil; activeEncodeTask = nil }
        do {
            let data = try await photoLibrary.resolveLocalImageData(assetID: photo.id, allowNetwork: allowNetwork)
            let source = photo.makeSourceDescriptor() ?? SourceMediaDescriptor(assetID: photo.id, kind: .photo, originalBytes: max(1, Int64(data.count)), durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0, creationDate: photo.creationDate, location: photo.location, caption: photo.caption)
            let job = CompressionJobSpec(preset: selectedPreset, codec: defaultCodec, source: source, expectation: EncodeExpectation(preserveGPS: preserveGPS, verifyCaption: isCaptionVerificationAvailable))
            queue.enqueue(job: job); try? queue.transition(photo.id, to: .encoding(progress: 0.4)); persistQueue()
            let compressed = try await photoEngine.compressPhoto(imageData: data, targetMaxLongEdge: 2560, quality: 0.78, preserveGPS: preserveGPS)
            try await saveAndVerify(fileURL: compressed.fileURL, job: job, isFavorite: photo.isFavorite, userAlbumIDs: photo.userAlbumIDs, caption: photo.caption)
        } catch { failJob(photo.id, error.localizedDescription) }
    }

    private func saveAndVerify(fileURL: URL, job: CompressionJobSpec, isFavorite: Bool, userAlbumIDs: [String], caption: String?) async throws {
        let originalID = job.originalAssetID
        activeStatusMessage = "Saving verified copy to Photos…"
        try? queue.transition(originalID, to: .savingToPhotos(placeholderAssetID: nil)); persistQueue()
        let request = SaveToPhotosRequest(fileURL: fileURL, kind: job.source.kind, creationDate: job.source.creationDate, location: job.source.location, preserveGPS: preserveGPS, isFavorite: isFavorite, userAlbumIDs: userAlbumIDs, caption: caption)
        let savedAssetID = try await photoLibrary.saveToPhotos(request) { placeholderID in
            Task { @MainActor [weak self] in self?.recordSavePlaceholder(for: originalID, placeholderID: placeholderID) }
        }
        try? FileManager.default.removeItem(at: fileURL)
        activeStatusMessage = "Verifying saved copy…"
        try? queue.transition(originalID, to: .verifyingSavedAsset(savedAssetID: savedAssetID)); persistQueue()
        let descriptor = await photoLibrary.fetchSavedAssetDescriptor(assetID: savedAssetID, kind: job.source.kind)
        let outcome = try queue.verifyAndAdvance(for: originalID, saved: descriptor)
        persistQueue(); refreshRecoveryItems()
        if case let .passed(receipt) = outcome {
            activeProgress = 1.0; activeStatusMessage = nil
            presentVerificationSheet(for: job, receipt: receipt, descriptor: descriptor)
        } else { lastErrorMessage = "Saved copy failed post-save checks. Original was kept safe." }
    }

    private func recordSavePlaceholder(for originalAssetID: String, placeholderID: String) {
        guard case .savingToPhotos(placeholderAssetID: nil) = queue.items[originalAssetID]?.state else { return }
        try? queue.transition(originalAssetID, to: .savingToPhotos(placeholderAssetID: placeholderID)); persistQueue()
    }

    private func failJob(_ assetID: String, _ message: String) { try? queue.markSaveFailed(for: assetID, reason: message); persistQueue(); lastErrorMessage = message }

    private func presentVerificationSheet(for job: CompressionJobSpec, receipt: VerifiedSaveReceipt, descriptor: SavedAssetDescriptor?) {
        activeSheet = .postSaveVerification(PostSaveVerificationContext(id: receipt.savedAssetID, title: job.source.kind == .video ? "Compressed Video" : "Compressed Photo", receipt: receipt, originalBytes: job.source.originalBytes, outputBytes: descriptor?.outputBytes ?? max(1, job.source.originalBytes - receipt.savedBytes), hasAudio: job.source.audioTrackCount > 0, hadCreationDate: job.source.creationDate != nil, preserveGPS: job.expectation.preserveGPS, hadLocation: job.source.location != nil, hadAlbumsOrFavorite: true, captionVerifiedOnOS: isCaptionVerificationAvailable))
    }

    private var isCaptionVerificationAvailable: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }

    private func refreshRecoveryItems() {
        recoveryItems = queue.orderedItems.filter {
            switch $0.state {
            case .interruptedBetweenSaveAndDelete, .interruptedDuringSave: return true
            default: return false
            }
        }
    }
    private func persistQueue() { try? queueStore.save(queue) }
    private func persistLedger() { try? ledgerStore.save(ledger) }
    private func rebuildTriageModel(from items: [PhotoAssetItem]) {
        triageModel = SwipeTriageModel(items: items.map { TriageItem(id: $0.id, monthKey: $0.monthKey, byteSize: $0.knownByteSize, isScreenshot: $0.isScreenshot) })
    }
    private func endBackgroundTaskIfNeeded() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID); backgroundTaskID = .invalid
    }
}
