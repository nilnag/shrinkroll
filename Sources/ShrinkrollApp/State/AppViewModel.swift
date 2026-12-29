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
    private static let maxThumbnails = 160

    var authState: PhotoLibraryAuthState = .notDetermined
    var cellularStatus: CellularNetworkStatus = .unknown
    var videos: [VideoAssetItem] = []
    var photos: [PhotoAssetItem] = []
    var similarGroups: [SimilarPhotoGroup] = []
    var triageModel = SwipeTriageModel()
    var queue = BatchQueueStateMachine()
    var ledger = SavingsLedger()
    var selectedPreset: CompressionPreset = .balanced1080p
    var defaultCodec: VideoCodec { didSet { defaults.set(defaultCodec.rawValue, forKey: Self.codecKey) } }
    var preserveGPS: Bool { didSet { defaults.set(preserveGPS, forKey: Self.gpsKey) } }
    var activeProgress: Double = 0
    var activeStatusMessage: String?
    var lowPowerOrThermalNotice: String?
    var lastErrorMessage: String?
    var activeEncodingAssetID: String?
    var isEncoding = false
    var isCancelling = false
    var isDecisionInFlight = false
    var isDemoMode = false
    var isLoadingLibrary = false
    var isScanningSimilar = false
    var activeTab = 0
    var recoveryItems: [QueueItemRecord] = []
    var activeSheet: ActiveSheet?
    var selectedPhotosSegment: PhotosSegment = .triage
    var thumbnailCache: [String: Data] = [:]

    @ObservationIgnored private let photoLibrary: PhotoLibraryActor
    @ObservationIgnored private let videoEngine: VideoCompressionEngine
    @ObservationIgnored private let photoEngine: PhotoCompressionEngine
    @ObservationIgnored private let queueStore: QueuePersistenceStore
    @ObservationIgnored private let ledgerStore: SavingsLedgerStore
    @ObservationIgnored private let placeholderJournal: PlaceholderJournalStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var hasBootstrapped = false
    @ObservationIgnored private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var activeEncodeTask: Task<Void, Never>?
    @ObservationIgnored private var libraryObserverTask: Task<Void, Never>?
    @ObservationIgnored private var similarScanTask: Task<Void, Never>?
    @ObservationIgnored private var activeAttemptID: UUID?
    @ObservationIgnored private var activeImageRequestID: PHImageRequestID?
    @ObservationIgnored private var thumbnailOrder: [String] = []
    @ObservationIgnored private var journalPlaceholders: [String: String] = [:]
    @ObservationIgnored private var lastInspectionBySavedID: [String: SavedAssetInspection] = [:]
    @ObservationIgnored private var libraryLoadGeneration: UInt64 = 0

    init(
        photoLibrary: PhotoLibraryActor = PhotoLibraryActor(), videoEngine: VideoCompressionEngine = VideoCompressionEngine(),
        photoEngine: PhotoCompressionEngine = PhotoCompressionEngine(), defaults: UserDefaults = .standard
    ) {
        self.photoLibrary = photoLibrary; self.videoEngine = videoEngine; self.photoEngine = photoEngine; self.defaults = defaults
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.queueStore = QueuePersistenceStore(fileURL: support.appendingPathComponent("shrinkroll-queue.json"))
        self.ledgerStore = SavingsLedgerStore(fileURL: support.appendingPathComponent("shrinkroll-ledger.json"))
        self.placeholderJournal = PlaceholderJournalStore(fileURL: support.appendingPathComponent("shrinkroll-placeholders.json"))
        self.defaultCodec = defaults.string(forKey: Self.codecKey).flatMap(VideoCodec.init(rawValue:)) ?? .hevc
        self.preserveGPS = defaults.object(forKey: Self.gpsKey) as? Bool ?? true
        #if DEBUG
        if ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_MODE"] == "1" {
            let snap = DemoFixtures.makeSnapshot(screen: ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_SCREEN"], captionOSAvailable: isCaptionVerificationAvailable)
            isDemoMode = true; authState = .authorized; videos = snap.videos; photos = snap.photos; similarGroups = snap.similarGroups
            ledger = snap.ledger; activeTab = snap.activeTab; selectedPhotosSegment = snap.photosSegment; activeSheet = snap.activeSheet
            rebuildTriageModel(from: photos); return
        }
        #endif
        AppSystemHelpers.sweepAbandonedTempFiles()
        let loaded = AppSystemHelpers.loadPersistedQueue(queueStore: queueStore, journal: placeholderJournal, supportDir: support)
        queue = loaded.queue; journalPlaceholders = loaded.placeholders
        if let err = loaded.error { lastErrorMessage = err }
        if loaded.mutated { persistQueue() }
        refreshRecoveryItems()
        do { ledger = try ledgerStore.load() } catch { lastErrorMessage = "Could not load savings ledger: \(error.localizedDescription)" }
        lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice()
    }

    var isOnCellular: Bool { cellularStatus == .cellular }
    var isCaptionVerificationAvailable: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    var screenshotPhotos: [PhotoAssetItem] { photos.filter(\.isScreenshot) }
    var interruptedRestartItems: [QueueItemRecord] { queue.orderedItems.filter { switch $0.state { case .interruptedForRestart, .queued: true; default: false } } }
    var pendingDecisionItems: [QueueItemRecord] { queue.orderedItems.filter { switch $0.state { case .readyForDeletePrompt, .verificationFailed: true; default: false } } }
    var activeQueueCount: Int { queue.orderedItems.filter { switch $0.state { case .idle, .completed, .deleteDeclined, .saveFailed: false; default: true } }.count }
    var sortedVideosLargestFirst: [VideoAssetItem] {
        videos.sorted { lhs, rhs in
            if lhs.isInCloud != rhs.isInCloud { return !lhs.isInCloud }
            let lSize = lhs.knownByteSize ?? -1, rSize = rhs.knownByteSize ?? -1
            if lSize != rSize { return lSize > rSize }
            if lhs.durationSeconds != rhs.durationSeconds { return lhs.durationSeconds > rhs.durationSeconds }
            return (lhs.creationDate ?? .distantPast) > (rhs.creationDate ?? .distantPast)
        }
    }
    var largePhotosSorted: [PhotoAssetItem] { photos.sorted { ($0.knownByteSize ?? -1, $0.creationDate ?? .distantPast) > ($1.knownByteSize ?? -1, $1.creationDate ?? .distantPast) } }
    private var activeOrUnresolvedQueueIDs: Set<String> {
        var ids = AppSystemHelpers.activeOrUnresolvedIDs(in: queue)
        if let activeEncodingAssetID { ids.insert(activeEncodingAssetID) }
        ids.formUnion(journalPlaceholders.keys)
        ids.formUnion(journalPlaceholders.values)
        return ids
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }; hasBootstrapped = true; guard !isDemoMode else { return }
        authState = await photoLibrary.authorizationStatus(); cellularStatus = await photoLibrary.checkCellularStatus()
        lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice(); startLibraryObserverIfNeeded()
        if authState == .authorized || authState == .limited { await reloadMediaLibrary() }
    }
    func requestPhotosAccess() async { guard !isDemoMode else { return }; authState = await photoLibrary.requestAuthorization(); startLibraryObserverIfNeeded(); if authState == .authorized || authState == .limited { await reloadMediaLibrary() } }
    func reloadMediaLibrary() async {
        guard !isDemoMode else { return }
        libraryLoadGeneration &+= 1
        let gen = libraryLoadGeneration
        isLoadingLibrary = true
        defer { if gen == libraryLoadGeneration { isLoadingLibrary = false } }
        let fetchedVideos = await photoLibrary.fetchVideos()
        let fetchedPhotos = await photoLibrary.fetchPhotos()
        guard gen == libraryLoadGeneration else { return }
        videos = fetchedVideos
        photos = fetchedPhotos
        purgeRevokedAssets()
        rebuildTriageModel(from: photos)
    }
    func loadThumbnailIfNeeded(assetID: String, maxDimension: Int = 240) async {
        guard !isDemoMode else { return }
        if thumbnailCache[assetID] != nil { touchThumbnailLRU(assetID); return }
        if let data = await photoLibrary.loadThumbnailPNGData(assetID: assetID, maxDimension: maxDimension) { storeThumbnailLRU(assetID: assetID, data: data) }
    }
    func presentLimitedLibraryPicker() {
        guard !isDemoMode, let scene = AppSystemHelpers.activeWindowScene(), var vc = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController else { return }
        while let next = vc.presentedViewController { vc = next }; PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: vc)
    }
    func openSystemSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        if newPhase == .background, isEncoding {
            endBackgroundTaskIfNeeded()
            backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "ShrinkrollCancelEncode") { [weak self] in Task { @MainActor in self?.endBackgroundTaskIfNeeded() } }
            cancelInFlightWork(status: "Paused when app entered background.", endBgTask: true)
        } else if newPhase == .active {
            lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice(); guard !isDemoMode else { return }
            Task { @MainActor [weak self] in guard let self else { return }; self.authState = await self.photoLibrary.authorizationStatus(); self.cellularStatus = await self.photoLibrary.checkCellularStatus() }
        }
    }
    func eligibility(for video: VideoAssetItem) -> MediaEligibilityResult { var d = video.descriptor; d.isOnCellular = isOnCellular; return MediaEligibility.evaluate(d, codec: defaultCodec) }
    func eligibility(for photo: PhotoAssetItem) -> MediaEligibilityResult { var d = photo.descriptor; d.isOnCellular = isOnCellular; return MediaEligibility.evaluate(d, codec: defaultCodec) }

    func prepareVideoCompression(_ video: VideoAssetItem, trimRange: TrimRange? = nil) {
        lastErrorMessage = nil
        if routeExistingQueueRecordIfActive(assetID: video.id) { return }
        let result = eligibility(for: video); guard result.canCompress else { return }
        if let cap = selectedPreset.targetCapBytes {
            if trimRange == nil, let bytes = video.knownByteSize, BitrateCalculator.isAlreadyWithinCap(sourceBytes: bytes, targetCapBytes: cap) {
                lastErrorMessage = "This video is already within the \(selectedPreset.displayName) cap."; return
            }
            if case let .cannotFit(maxDur, target) = BitrateCalculator.calculate(durationSeconds: trimRange?.durationSeconds ?? video.durationSeconds, targetCapBytes: cap, hasAudio: video.audioTrackCount > 0, sourceBytes: video.knownByteSize) {
                activeSheet = .trim(TrimPromptContext(id: video.id, title: videoDisplayTitle(video), sourceDuration: video.durationSeconds, maxDurationSeconds: maxDur, targetCapBytes: target, preset: selectedPreset)); return
            }
        }
        if result.requiresConfirmationBeforeEncode {
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(id: video.id, title: videoDisplayTitle(video), kind: .video, preset: selectedPreset, codec: defaultCodec, originalBytes: video.knownByteSize, warnings: result.warnings, trimRange: trimRange)); return
        }
        startVideoCompression(assetID: video.id, preset: selectedPreset, codec: defaultCodec, preserveGPS: preserveGPS, trimRange: trimRange, allowNetwork: false, confirmedWarnings: [], resolvedLocalURL: nil)
    }

    func prepareBatchVideoCompression(_ videoIDs: [String]) {
        lastErrorMessage = nil; guard !isEncoding else { return }
        let jobs = AppSystemHelpers.buildBatchJobs(videoIDs: videoIDs, videos: videos, preset: selectedPreset, codec: defaultCodec, preserveGPS: preserveGPS, isOnCellular: isOnCellular, verifyCaption: isCaptionVerificationAvailable)
        let enqueued = jobs.reduce(0) { let o = queue.enqueue(job: $1); return $0 + ((o == .enqueued || o == .reEnqueued) ? 1 : 0) }
        guard enqueued > 0 else { lastErrorMessage = "No eligible local videos without warnings could be batch-queued."; return }
        persistQueue(); startNextQueuedJobIfIdle()
    }

    func preparePhotoCompression(_ photo: PhotoAssetItem) {
        lastErrorMessage = nil
        if routeExistingQueueRecordIfActive(assetID: photo.id) { return }
        let result = eligibility(for: photo); guard result.canCompress else { return }
        activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(id: photo.id, title: photoDisplayTitle(photo), kind: .photo, preset: selectedPreset, codec: defaultCodec, originalBytes: photo.knownByteSize, warnings: result.warnings, trimRange: nil))
    }

    func confirmPendingEncode(_ c: PendingEncodeConfirmation) async {
        let wantsDownload = c.warnings.contains(.inCloudRequiresDownload) && c.resolvedLocalURL == nil
        if wantsDownload && !c.warnings.contains(.inCloudCellularDownload) {
            cellularStatus = await photoLibrary.checkCellularStatus()
            if cellularStatus == .cellular || cellularStatus == .unknown {
                activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(id: c.id, title: c.title, kind: c.kind, preset: c.preset, codec: c.codec, originalBytes: c.originalBytes, warnings: c.warnings + [.inCloudCellularDownload], trimRange: c.trimRange, confirmedWarnings: c.confirmedWarnings, resolvedLocalURL: c.resolvedLocalURL)); return
            }
        }
        activeSheet = nil
        if c.kind == .video {
            startVideoCompression(assetID: c.id, preset: c.preset, codec: c.codec, preserveGPS: preserveGPS, trimRange: c.trimRange, allowNetwork: wantsDownload, confirmedWarnings: c.confirmedWarnings.union(c.warnings), resolvedLocalURL: c.resolvedLocalURL)
        } else { startPhotoCompression(assetID: c.id, preset: c.preset, codec: c.codec, preserveGPS: preserveGPS, allowNetwork: wantsDownload) }
    }

    func cancelActiveEncode() { activeProgress = 0; cancelInFlightWork(status: "Compression cancelled.", endBgTask: false) }
    func resumeInterruptedItems() {
        let targets = interruptedRestartItems.filter { if case .interruptedForRestart = $0.state { return true }; return false }
        for r in targets { try? queue.restartInterrupted(for: r.id) }
        if !targets.isEmpty { persistQueue() }
        startNextQueuedJobIfIdle()
    }
    func scanSimilarPhotos() async {
        guard !isDemoMode, !isScanningSimilar else { return }
        similarScanTask?.cancel(); isScanningSimilar = true
        let scanGen = libraryLoadGeneration
        let excluded = activeOrUnresolvedQueueIDs
        let eligible = Array(photos.prefix(120)).filter { !$0.isInCloud && !excluded.contains($0.id) && !$0.descriptor.isRawPlusJpegPair && !$0.isRawPhoto && eligibility(for: $0).canCompress }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }; defer { self.isScanningSimilar = false }
            var candidates: [FeaturePrintCandidate] = []; var byID: [String: PhotoAssetItem] = [:]
            for p in eligible {
                if Task.isCancelled { return }
                guard let data = try? await self.photoLibrary.resolveLocalImageData(assetID: p.id, allowNetwork: false), !Task.isCancelled, let vec = await self.photoEngine.computeFeaturePrint(imageData: data) else { continue }
                let sharp = await self.photoEngine.computeSharpnessEstimate(imageData: data)
                candidates.append(FeaturePrintCandidate(id: p.id, vector: vec, sharpnessScore: sharp, pixelWidth: p.pixelWidth, pixelHeight: p.pixelHeight, fileBytes: p.knownByteSize ?? Int64(data.count))); byID[p.id] = p
            }
            guard !Task.isCancelled, scanGen == self.libraryLoadGeneration else { return }
            self.similarGroups = SimilarityClusterer.cluster(candidates).compactMap { cl in
                let members = ([cl.keeperID] + cl.duplicateIDs).compactMap { byID[$0] }
                return members.count >= 2 ? SimilarPhotoGroup(keeperID: cl.keeperID, duplicateIDs: cl.duplicateIDs, items: members) : nil
            }
        }
        similarScanTask = task; await task.value
    }
    func performTriage(_ action: TriageAction, itemID: String? = nil, inMonth monthKey: String?) {
        if action == .queueForRecentlyDeleted, let id = itemID ?? triageModel.currentItem(inMonth: monthKey)?.id, activeOrUnresolvedQueueIDs.contains(id) {
            lastErrorMessage = "This photo has an active or pending compression job and cannot be queued for deletion."; return
        }
        AccessibilityNotification.Announcement(triageModel.perform(action, for: itemID, inMonth: monthKey)).post()
    }
    func handleTriageSwipe(translationX: Double, inMonth monthKey: String?) {
        if translationX < 0, let current = triageModel.currentItem(inMonth: monthKey), activeOrUnresolvedQueueIDs.contains(current.id) {
            lastErrorMessage = "This photo has an active or pending compression job and cannot be queued for deletion."
            return
        }
        if let msg = triageModel.mapSwipe(translationX: translationX, inMonth: monthKey) { AccessibilityNotification.Announcement(msg).post() }
    }
    func queueDuplicateIDs(_ ids: [String]) {
        let excluded = activeOrUnresolvedQueueIDs; var queued = 0
        for id in ids where !excluded.contains(id) && triageModel.decisions[id] != .keep { triageModel.perform(.queueForRecentlyDeleted, for: id); queued += 1 }
        AccessibilityNotification.Announcement("Queued \(queued) similar photos for Recently Deleted.").post()
    }
    func commitQueuedTriageToRecentlyDeleted(exactIDs: [String]) async {
        guard !isDecisionInFlight, !isEncoding else { return }
        isDecisionInFlight = true; defer { isDecisionInFlight = false }
        let queuedNow = Set(triageModel.queuedAssetIDs)
        let exactSet = Set(exactIDs)
        let excluded = activeOrUnresolvedQueueIDs
        guard !exactIDs.isEmpty, exactSet == queuedNow, exactIDs.allSatisfy({ !excluded.contains($0) }) else {
            lastErrorMessage = "Queued selection changed or overlaps an active job. Please review and try again."
            return
        }
        let check = AppSystemHelpers.validateTriageCommit(ids: exactIDs, similarGroups: similarGroups, photos: photos)
        if let err = check.error { lastErrorMessage = err; return }
        let validPhotoIDs = Set(photos.map(\.id))
        var requiredSurviving: [String] = []
        for group in similarGroups where group.items.contains(where: { exactSet.contains($0.id) }) {
            if !exactSet.contains(group.keeperID), validPhotoIDs.contains(group.keeperID) {
                requiredSurviving.append(group.keeperID)
            } else if let survivor = group.items.first(where: { !exactSet.contains($0.id) && validPhotoIDs.contains($0.id) }) {
                requiredSurviving.append(survivor.id)
            } else {
                lastErrorMessage = "Cannot queue every photo in a similar group. Unqueue the keeper or one duplicate first."
                return
            }
        }
        if isDemoMode { ledger.addPending(check.bytes); photos.removeAll { exactSet.contains($0.id) }; rebuildTriageModel(from: photos); return }
        do { try await photoLibrary.moveToRecentlyDeleted(assetIDs: exactIDs, requiringSurvivingIDs: requiredSurviving); ledger.addPending(check.bytes); persistLedger(); await reloadMediaLibrary() } catch { lastErrorMessage = error.localizedDescription }
    }

    func acceptVerifiedDelete(for receipt: VerifiedSaveReceipt) async {
        guard !isDecisionInFlight else { return }; isDecisionInFlight = true; defer { isDecisionInFlight = false }
        if isDemoMode { ledger.addPending(receipt.savedBytes); activeSheet = nil; return }
        guard let record = queue.items[receipt.originalAssetID], case let .readyForDeletePrompt(stored) = record.state, stored == receipt else {
            activeSheet = nil
            lastErrorMessage = "Verification receipt is no longer current. Your original was kept untouched."; return
        }
        let fresh = await fetchInspection(for: record.job, savedID: receipt.savedAssetID)
        let origOK = await photoLibrary.isOriginalUnchanged(originalID: receipt.originalAssetID, expected: record.job.source)
        guard let fresh else {
            try? queue.markDeleteDeclined(for: receipt.originalAssetID); finishDecisionCleanup(for: receipt.originalAssetID)
            activeSheet = nil
            lastErrorMessage = "Saved copy or original changed in Photos. Your original was kept untouched."
            startNextQueuedJobIfIdle(); return
        }
        let outcome = PostSaveVerifier.verify(source: record.job.source, saved: fresh.descriptor, expectation: record.job.expectation)
        guard origOK, case let .passed(freshReceipt) = outcome, freshReceipt == receipt else {
            activeSheet = nil
            lastErrorMessage = "Saved copy or original changed in Photos. Your original was kept untouched."; return
        }
        do {
            try await photoLibrary.moveOriginalToRecentlyDeletedVerified(originalID: receipt.originalAssetID, savedID: receipt.savedAssetID)
            try queue.markDeleteAccepted(for: receipt.originalAssetID); finishDecisionCleanup(for: receipt.originalAssetID)
            ledger.addPending(receipt.savedBytes); persistLedger(); activeSheet = nil
            await requestReviewIfEligible(verifiedSavedBytes: receipt.savedBytes, hadErrorOrCancel: false); await reloadMediaLibrary()
            startNextQueuedJobIfIdle()
        } catch {
            let nsError = error as NSError
            if (nsError.domain == PHPhotosErrorDomain && nsError.code == PHPhotosError.userCancelled.rawValue)
                || error.localizedDescription.localizedCaseInsensitiveContains("cancel") {
                lastErrorMessage = "Deletion cancelled. Your original was kept untouched."
            } else {
                lastErrorMessage = error.localizedDescription
            }
        }
    }

    func deleteDefectiveCopy(savedID: String, originalID: String, requeue: Bool) async {
        guard !isDecisionInFlight else { return }; isDecisionInFlight = true; defer { isDecisionInFlight = false }
        if isDemoMode { activeSheet = nil; return }
        do {
            try await photoLibrary.moveDefectiveCopyToRecentlyDeleted(savedID: savedID, originalID: originalID)
            try queue.resolveDefectiveCopy(for: originalID, requeue: requeue); finishDecisionCleanup(for: originalID); activeSheet = nil
            startNextQueuedJobIfIdle()
        } catch { lastErrorMessage = error.localizedDescription }
    }
    func keepDefectiveCopyAndOriginal(originalID: String) { if !isDemoMode { try? queue.resolveDefectiveCopy(for: originalID, requeue: false); finishDecisionCleanup(for: originalID) }; activeSheet = nil; startNextQueuedJobIfIdle() }
    func keepBoth(for originalAssetID: String) { if !isDemoMode { try? queue.markKeepBoth(for: originalAssetID); finishDecisionCleanup(for: originalAssetID) }; activeSheet = nil; startNextQueuedJobIfIdle() }
    func deferVerificationDecision() { activeSheet = nil; startNextQueuedJobIfIdle() }
    func markOriginalAlreadyRemoved(for originalAssetID: String) { if !isDemoMode { try? queue.markOriginalAlreadyDeleted(for: originalAssetID); finishDecisionCleanup(for: originalAssetID) }; if recoveryItems.isEmpty { activeSheet = nil } }
    func effectivePlaceholderID(for record: QueueItemRecord) -> String? { switch record.state { case let .interruptedDuringSave(pid): pid ?? journalPlaceholders[record.id]; case let .interruptedBetweenSaveAndDelete(sid, _, _): sid; default: nil } }
    func retryInterruptedDuringSave(_ record: QueueItemRecord) { try? queue.transition(record.id, to: .interruptedForRestart); try? queue.restartInterrupted(for: record.id); persistQueue(); refreshRecoveryItems(); if recoveryItems.isEmpty { activeSheet = nil }; startNextQueuedJobIfIdle() }
    func reverifyRecoveredItem(_ record: QueueItemRecord) async {
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        guard let targetSavedID = effectivePlaceholderID(for: record) else { retryInterruptedDuringSave(record); return }
        let inspection = await fetchInspection(for: record.job, savedID: targetSavedID)
        if case .interruptedDuringSave = record.state {
            guard inspection != nil else { clearJournal(for: record.id); retryInterruptedDuringSave(record); return }
            do { try queue.transition(record.id, to: .verifyingSavedAsset(savedAssetID: targetSavedID)) } catch { lastErrorMessage = "Could not advance recovery state."; return }
        }
        do {
            let outcome = try queue.verifyAndAdvance(for: record.id, saved: inspection?.descriptor); persistQueue(); refreshRecoveryItems()
            switch outcome {
            case let .passed(receipt): if let inspection { lastInspectionBySavedID[receipt.savedAssetID] = inspection; activeSheet = .verification(receipt: receipt, inspection: inspection) }
            case let .failed(reasons): activeSheet = .defectiveCopy(savedAssetID: targetSavedID, originalAssetID: record.id, reasons: reasons)
            }
        } catch { lastErrorMessage = "Recovery verification failed: \(error.localizedDescription)" }
    }

    func openRecoverySheet() { activeSheet = .recovery(items: recoveryItems) }
    func openFirstPendingDecision() async { if let first = pendingDecisionItems.first { await openPendingDecision(first) } }
    func openPendingDecision(_ record: QueueItemRecord) async {
        switch record.state {
        case let .readyForDeletePrompt(receipt):
            if let fresh = await fetchInspection(for: record.job, savedID: receipt.savedAssetID) {
                lastInspectionBySavedID[receipt.savedAssetID] = fresh; activeSheet = .verification(receipt: receipt, inspection: fresh)
            } else if let cached = lastInspectionBySavedID[receipt.savedAssetID] { activeSheet = .verification(receipt: receipt, inspection: cached) }
            else { lastErrorMessage = "Saved copy is no longer available in Photos. Original was kept untouched." }
        case let .verificationFailed(savedID, reasons): activeSheet = .defectiveCopy(savedAssetID: savedID, originalAssetID: record.id, reasons: reasons)
        default: break
        }
    }
    func loadComparisonURLs(originalID: String, savedID: String, kind: MediaKind) async -> (original: URL?, saved: URL?) {
        guard !isDemoMode else { return (nil, nil) }
        if kind == .video { return (try? await photoLibrary.resolveLocalVideoURL(assetID: originalID, allowNetwork: false), try? await photoLibrary.resolveLocalVideoURL(assetID: savedID, allowNetwork: false)) }
        return (AppSystemHelpers.writeTempCompareData(try? await photoLibrary.resolveLocalImageData(assetID: originalID, allowNetwork: false)), AppSystemHelpers.writeTempCompareData(try? await photoLibrary.resolveLocalImageData(assetID: savedID, allowNetwork: false)))
    }
    func openComparisonForVerification(receipt: VerifiedSaveReceipt, inspection: SavedAssetInspection) async {
        lastInspectionBySavedID[receipt.savedAssetID] = inspection; let d = verificationDetails(for: receipt, inspection: inspection)
        let urls = await loadComparisonURLs(originalID: receipt.originalAssetID, savedID: receipt.savedAssetID, kind: d.kind)
        activeSheet = .preview(originalURL: urls.original, savedURL: urls.saved, originalBytes: d.originalBytes, outputBytes: d.outputBytes, kind: d.kind, label: d.title, wasHDRPreserved: inspection.colorPreserved, isDemoSample: isDemoMode, receipt: receipt)
    }
    func returnToVerification(for receipt: VerifiedSaveReceipt) { if let cached = lastInspectionBySavedID[receipt.savedAssetID] { activeSheet = .verification(receipt: receipt, inspection: cached) } else if let record = queue.items[receipt.originalAssetID] { Task { await openPendingDecision(record) } } else { activeSheet = nil } }
    func verificationDetails(for receipt: VerifiedSaveReceipt, inspection: SavedAssetInspection) -> VerificationDisplayDetails { let job = queue.items[receipt.originalAssetID]?.job; let m = job.map { expectedMetadata(for: $0) } ?? (fav: false, albums: [], hdr: false); return AppSystemHelpers.verificationDetails(for: receipt, inspection: inspection, job: job, expectedFavorite: m.fav, expectedAlbums: m.albums, fallbackPreset: selectedPreset, captionOSAvailable: isCaptionVerificationAvailable) }
    func confirmEmptiedRecentlyDeleted() { guard ledger.pendingBytes > 0 else { return }; ledger.movePendingToConfirmed(ledger.pendingBytes); if !isDemoMode { persistLedger() } }
    func requestReviewIfEligible(verifiedSavedBytes: Int64, hadErrorOrCancel: Bool) async {
        #if DEBUG
        return
        #else
        guard let scene = AppSystemHelpers.foregroundActiveWindowScene() else { return }
        let isProduction: Bool
        if let txResult = try? await AppTransaction.shared, case let .verified(tx) = txResult, tx.environment == .production {
            isProduction = true
        } else {
            isProduction = false
        }
        let isProvisioned = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
        let ctx = ReviewPromptContext(isDebugBuild: false, isTestFlightOrProvisioned: isProvisioned || !isProduction, hasPromptedBefore: defaults.bool(forKey: Self.reviewKey), hadErrorOrCancellation: hadErrorOrCancel, verifiedSavedBytes: verifiedSavedBytes)
        guard ReviewPromptPolicy.evaluate(ctx) == .requestReview else { return }
        AppStore.requestReview(in: scene); defaults.set(true, forKey: Self.reviewKey)
        #endif
    }
    func videoDisplayTitle(_ v: VideoAssetItem) -> String { v.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Video Clip" }
    func photoDisplayTitle(_ p: PhotoAssetItem) -> String { p.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? (p.isScreenshot ? "Screenshot" : "Photo") }

    private func launchAttempt(assetID: String, estBytes: Int64, status: String, idleDisabled: Bool, work: @escaping @MainActor (UUID) async -> Void) {
        guard !isEncoding else { return }
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        if let err = AppSystemHelpers.freeSpaceError(estimatedOutputBytes: estBytes) { lastErrorMessage = err; return }
        let aid = UUID(); activeAttemptID = aid; activeEncodingAssetID = assetID; isEncoding = true; activeProgress = 0; activeStatusMessage = status
        if idleDisabled { UIApplication.shared.isIdleTimerDisabled = true }; activeEncodeTask = Task { @MainActor in await work(aid) }
    }
    private func startVideoCompression(assetID: String, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool, trimRange: TrimRange?, allowNetwork: Bool, confirmedWarnings: Set<MediaWarning>, resolvedLocalURL: URL?) {
        guard let video = videos.first(where: { $0.id == assetID }) else { return }
        launchAttempt(assetID: assetID, estBytes: preset.targetCapBytes ?? max(5_000_000, (video.knownByteSize ?? 100_000_000) / 3), status: "Preparing video…", idleDisabled: true) { [weak self] aid in await self?.runVideoPrepare(attemptID: aid, video: video, preset: preset, codec: codec, preserveGPS: preserveGPS, trimRange: trimRange, allowNetwork: allowNetwork, confirmedWarnings: confirmedWarnings, preResolvedURL: resolvedLocalURL) }
    }
    private func startPhotoCompression(assetID: String, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool, allowNetwork: Bool) {
        guard let photo = photos.first(where: { $0.id == assetID }) else { return }
        launchAttempt(assetID: assetID, estBytes: max(500_000, (photo.knownByteSize ?? 4_000_000) / 3), status: "Preparing photo…", idleDisabled: false) { [weak self] aid in await self?.runPhotoPrepare(attemptID: aid, photo: photo, preset: preset, codec: codec, preserveGPS: preserveGPS, allowNetwork: allowNetwork) }
    }
    private func startNextQueuedJobIfIdle() {
        guard !isEncoding, let next = queue.orderedItems.first(where: { $0.state == .queued }) else { return }
        launchAttempt(assetID: next.id, estBytes: next.job.expectation.targetCapBytes ?? max(5_000_000, next.job.source.originalBytes / 3), status: "Resuming queued item…", idleDisabled: next.job.source.kind == .video) { [weak self] aid in await self?.runQueuedRecord(attemptID: aid, record: next) }
    }
    private func finishAttemptIfCurrent(_ aid: UUID) {
        guard activeAttemptID == aid else { return }
        activeAttemptID = nil; activeImageRequestID = nil; activeEncodeTask = nil
        if !isCancelling { activeEncodingAssetID = nil; isEncoding = false; UIApplication.shared.isIdleTimerDisabled = false }
    }
    private func isCurrent(_ aid: UUID) -> Bool { activeAttemptID == aid && !Task.isCancelled }
    private func routeExistingQueueRecordIfActive(assetID: String) -> Bool {
        guard let record = queue.items[assetID] else { return false }
        switch record.state {
        case .readyForDeletePrompt, .verificationFailed:
            Task { await openPendingDecision(record) }; return true
        case .interruptedDuringSave, .interruptedBetweenSaveAndDelete:
            openRecoverySheet(); return true
        case .interruptedForRestart:
            try? queue.restartInterrupted(for: assetID); persistQueue(); startNextQueuedJobIfIdle(); return true
        case .queued, .encoding, .savingToPhotos, .verifyingSavedAsset:
            lastErrorMessage = "This item already has an active or pending compression job."; return true
        case .idle, .scanning, .completed, .deleteDeclined, .saveFailed:
            return false
        }
    }
    private func resolveVideo(id: String, allowNetwork: Bool, attemptID: UUID) async throws -> URL { try await photoLibrary.resolveLocalVideoURL(assetID: id, allowNetwork: allowNetwork) { [weak self] rid in Task { @MainActor in if self?.activeAttemptID == attemptID { self?.activeImageRequestID = rid } } } }
    private func resolveImage(id: String, allowNetwork: Bool, attemptID: UUID) async throws -> Data { try await photoLibrary.resolveLocalImageData(assetID: id, allowNetwork: allowNetwork) { [weak self] rid in Task { @MainActor in if self?.activeAttemptID == attemptID { self?.activeImageRequestID = rid } } } }
    private func enqueueChecked(_ job: CompressionJobSpec) -> QueueItemRecord? {
        let enq = queue.enqueue(job: job)
        guard (enq == .enqueued || enq == .reEnqueued), let rec = queue.items[job.originalAssetID] else {
            lastErrorMessage = enq == .ignoredAlreadyInFlight ? "This item already has an active or pending compression job." : "Invalid compression job specification."; return nil
        }
        persistQueue(); return rec
    }
    private func cancelInFlightWork(status: String, endBgTask: Bool) {
        guard !isCancelling else { if endBgTask { endBackgroundTaskIfNeeded() }; return }
        let activeID = activeEncodingAssetID, reqID = activeImageRequestID
        isCancelling = true
        activeEncodeTask?.cancel(); activeEncodeTask = nil; activeAttemptID = nil; activeImageRequestID = nil; activeStatusMessage = status
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let reqID { await self.photoLibrary.cancelImageRequest(reqID) }
            await self.videoEngine.cancelCurrentAndWait()
            if let activeID, case .encoding = self.queue.items[activeID]?.state { try? self.queue.transition(activeID, to: .interruptedForRestart); self.persistQueue(); self.refreshRecoveryItems() }
            self.isCancelling = false; self.isEncoding = false; self.activeEncodingAssetID = nil; UIApplication.shared.isIdleTimerDisabled = false
            if endBgTask { self.endBackgroundTaskIfNeeded() }
        }
    }

    private func runVideoPrepare(attemptID: UUID, video: VideoAssetItem, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool, trimRange: TrimRange?, allowNetwork: Bool, confirmedWarnings: Set<MediaWarning>, preResolvedURL: URL?) async {
        defer { finishAttemptIfCurrent(attemptID) }
        do {
            activeStatusMessage = allowNetwork ? "Downloading from iCloud…" : "Reading local video…"
            let sourceURL = if let preResolvedURL { preResolvedURL } else { try await resolveVideo(id: video.id, allowNetwork: allowNetwork, attemptID: attemptID) }
            guard isCurrent(attemptID) else { return }
            var working = video
            if video.isInCloud || !video.hasVerifiedTrackCounts {
                activeStatusMessage = "Inspecting downloaded video…"
                working = try await photoLibrary.probeResolvedVideo(url: sourceURL, asset: video); guard isCurrent(attemptID) else { return }
                if let idx = videos.firstIndex(where: { $0.id == working.id }) { videos[idx] = working }
                var d = working.descriptor; d.isOnCellular = isOnCellular; let elig = MediaEligibility.evaluate(d, codec: codec)
                guard elig.canCompress else { lastErrorMessage = elig.skipReasons.first?.explanation ?? "This video cannot be compressed."; return }
                let newWarnings = elig.warnings.filter { $0 != .inCloudRequiresDownload && $0 != .inCloudCellularDownload && !confirmedWarnings.contains($0) }
                if !newWarnings.isEmpty {
                    activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(id: working.id, title: videoDisplayTitle(working), kind: .video, preset: preset, codec: codec, originalBytes: working.knownByteSize, warnings: newWarnings, trimRange: trimRange, confirmedWarnings: confirmedWarnings, resolvedLocalURL: sourceURL)); return
                }
                if let cap = preset.targetCapBytes, let bytes = working.knownByteSize {
                    if trimRange == nil, BitrateCalculator.isAlreadyWithinCap(sourceBytes: bytes, targetCapBytes: cap) { lastErrorMessage = "This video is already within the \(preset.displayName) cap."; return }
                    if case let .cannotFit(maxDur, target) = BitrateCalculator.calculate(durationSeconds: trimRange?.durationSeconds ?? working.durationSeconds, targetCapBytes: cap, hasAudio: working.audioTrackCount > 0, sourceBytes: bytes) {
                        activeSheet = .trim(TrimPromptContext(id: working.id, title: videoDisplayTitle(working), sourceDuration: working.durationSeconds, maxDurationSeconds: maxDur, targetCapBytes: target, preset: preset)); return
                    }
                }
            }
            guard let source = working.makeSourceDescriptor() else { lastErrorMessage = "Could not verify source video tracks and size."; return }
            guard let record = enqueueChecked(CompressionJobSpec(preset: preset, codec: codec, source: source, expectation: EncodeExpectation(trimRange: trimRange, targetCapBytes: preset.targetCapBytes, preserveGPS: preserveGPS, verifyCaption: isCaptionVerificationAvailable))) else { return }
            try await executeVideoJob(attemptID: attemptID, record: record, sourceURL: sourceURL, video: working)
        } catch ShrinkrollServiceError.inCloudRequiresDownload where !allowNetwork {
            guard isCurrent(attemptID) else { return }
            cellularStatus = await photoLibrary.checkCellularStatus()
            var d = video.descriptor; d.isInCloud = true; d.isOnCellular = (cellularStatus == .cellular)
            var warnings = MediaEligibility.evaluate(d, codec: codec).warnings.filter { !confirmedWarnings.contains($0) }
            if !warnings.contains(.inCloudRequiresDownload) { warnings.append(.inCloudRequiresDownload) }
            if (cellularStatus == .cellular || cellularStatus == .unknown), !warnings.contains(.inCloudCellularDownload) { warnings.append(.inCloudCellularDownload) }
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(id: video.id, title: videoDisplayTitle(video), kind: .video, preset: preset, codec: codec, originalBytes: video.knownByteSize, warnings: warnings, trimRange: trimRange, confirmedWarnings: confirmedWarnings))
        } catch is CancellationError { return }
        catch { if isCurrent(attemptID) { failJob(video.id, error.localizedDescription) } }
    }

    private func runPhotoPrepare(attemptID: UUID, photo: PhotoAssetItem, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool, allowNetwork: Bool) async {
        defer { finishAttemptIfCurrent(attemptID) }
        do {
            activeStatusMessage = allowNetwork ? "Downloading photo from iCloud…" : "Reading local photo…"
            let data = try await resolveImage(id: photo.id, allowNetwork: allowNetwork, attemptID: attemptID); guard isCurrent(attemptID) else { return }
            let source = photo.makeSourceDescriptor() ?? SourceMediaDescriptor(
                assetID: photo.id, kind: .photo, originalBytes: max(1, Int64(data.count)),
                durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                creationDate: PhotoLibraryActor.sanitizeDate(photo.creationDate),
                location: photo.location.flatMap { $0.isValid ? $0 : nil },
                caption: photo.caption.flatMap { $0.isEmpty ? nil : $0 }
            )
            guard let record = enqueueChecked(CompressionJobSpec(preset: preset, codec: codec, source: source, expectation: EncodeExpectation(preserveGPS: preserveGPS, verifyCaption: isCaptionVerificationAvailable))) else { return }
            try await executePhotoJob(attemptID: attemptID, record: record, imageData: data, photo: photo)
        } catch ShrinkrollServiceError.inCloudRequiresDownload where !allowNetwork {
            guard isCurrent(attemptID) else { return }
            cellularStatus = await photoLibrary.checkCellularStatus()
            var d = photo.descriptor; d.isInCloud = true; d.isOnCellular = (cellularStatus == .cellular)
            var warnings = MediaEligibility.evaluate(d, codec: codec).warnings
            if !warnings.contains(.inCloudRequiresDownload) { warnings.append(.inCloudRequiresDownload) }
            if (cellularStatus == .cellular || cellularStatus == .unknown), !warnings.contains(.inCloudCellularDownload) { warnings.append(.inCloudCellularDownload) }
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(id: photo.id, title: photoDisplayTitle(photo), kind: .photo, preset: preset, codec: codec, originalBytes: photo.knownByteSize, warnings: warnings, trimRange: nil))
        } catch is CancellationError { return }
        catch { if isCurrent(attemptID) { failJob(photo.id, error.localizedDescription) } }
    }

    private func runQueuedRecord(attemptID: UUID, record: QueueItemRecord) async {
        var hasMore = false; defer { finishAttemptIfCurrent(attemptID); if hasMore { startNextQueuedJobIfIdle() } }
        do {
            if record.job.source.kind == .video {
                let video = videos.first(where: { $0.id == record.id })
                if let video {
                    var d = video.descriptor; d.isOnCellular = isOnCellular
                    let elig = MediaEligibility.evaluate(d, codec: record.job.codec)
                    guard elig.canCompress else { failJob(record.id, elig.skipReasons.first?.explanation ?? "This video is no longer eligible for compression."); return }
                }
                let url = try await resolveVideo(id: record.id, allowNetwork: false, attemptID: attemptID); guard isCurrent(attemptID) else { return }
                try await executeVideoJob(attemptID: attemptID, record: record, sourceURL: url, video: video)
            } else {
                let photo = photos.first(where: { $0.id == record.id })
                if let photo {
                    var d = photo.descriptor; d.isOnCellular = isOnCellular
                    let elig = MediaEligibility.evaluate(d, codec: record.job.codec)
                    guard elig.canCompress else { failJob(record.id, elig.skipReasons.first?.explanation ?? "This photo is no longer eligible for compression."); return }
                }
                let data = try await resolveImage(id: record.id, allowNetwork: false, attemptID: attemptID); guard isCurrent(attemptID) else { return }
                try await executePhotoJob(attemptID: attemptID, record: record, imageData: data, photo: photo)
            }
            hasMore = isCurrent(attemptID) && queue.orderedItems.contains { $0.state == .queued }
        } catch ShrinkrollServiceError.inCloudRequiresDownload {
            if isCurrent(attemptID) { failJob(record.id, "Item is now in iCloud. Tap Compress to confirm download.") }
        } catch is CancellationError { return }
        catch { if isCurrent(attemptID) { failJob(record.id, error.localizedDescription) } }
    }

    private func executeVideoJob(attemptID: UUID, record: QueueItemRecord, sourceURL: URL, video: VideoAssetItem?) async throws {
        let job = record.job; try queue.transition(record.id, to: .encoding(progress: 0)); persistQueue()
        var tempURL: URL?; var outputBytes: Int64 = 0; defer { if let url = tempURL { try? FileManager.default.removeItem(at: url) } }
        for await event in await videoEngine.compressVideo(sourceURL: sourceURL, preset: job.preset, codec: job.codec, sourceBytes: job.source.originalBytes, trimRange: job.expectation.trimRange, preserveGPS: job.expectation.preserveGPS) {
            guard isCurrent(attemptID) else { return }
            switch event {
            case let .progress(f): activeProgress = f; activeStatusMessage = "Encoding on device (\(Int((f * 100).rounded()))%)…"; try queue.transition(record.id, to: .encoding(progress: f))
            case .retrying: activeStatusMessage = "Refining bitrate to fit preset cap…"
            case let .finished(url, bytes, _): tempURL = url; outputBytes = bytes
            case .alreadyWithinCap: failJob(record.id, "This video is already within the \(job.preset.displayName) cap."); return
            case let .notSmallerThanOriginal(a, s): failJob(record.id, "Compressed file (\(DecimalByteFormatter.format(a))) was not smaller than original (\(DecimalByteFormatter.format(s)))."); return
            case let .exceededCap(a, c): failJob(record.id, "Encoded copy (\(DecimalByteFormatter.format(a))) exceeded \(DecimalByteFormatter.format(c)). Try trimming."); return
            case let .insufficientSpace(r, a): failJob(record.id, ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: r, availableBytes: a).localizedDescription); return
            case .cancelled: try? queue.transition(record.id, to: .interruptedForRestart); persistQueue(); return
            case let .failed(reason): failJob(record.id, reason); return
            }
        }
        guard isCurrent(attemptID), let fileURL = tempURL, outputBytes > 0 else { return }
        try await saveAndVerify(attemptID: attemptID, fileURL: fileURL, job: job, isFavorite: video?.isFavorite ?? false, userAlbumIDs: video?.userAlbumIDs ?? [], expectedHDR: (video?.isHDR ?? false) && job.codec == .hevc)
    }

    private func executePhotoJob(attemptID: UUID, record: QueueItemRecord, imageData: Data, photo: PhotoAssetItem?) async throws {
        let job = record.job; try queue.transition(record.id, to: .encoding(progress: 0.3)); persistQueue()
        activeProgress = 0.3; activeStatusMessage = "Compressing photo on device…"
        var tempURL: URL?; defer { if let url = tempURL { try? FileManager.default.removeItem(at: url) } }
        let compressed = try await photoEngine.compressPhoto(imageData: imageData, targetMaxLongEdge: 2560, quality: 0.78, preserveGPS: job.expectation.preserveGPS)
        tempURL = compressed.fileURL; guard isCurrent(attemptID) else { return }
        guard compressed.outputBytes > 0, compressed.outputBytes < job.source.originalBytes else {
            failJob(record.id, "Compressed file (\(DecimalByteFormatter.format(compressed.outputBytes))) was not smaller than original (\(DecimalByteFormatter.format(job.source.originalBytes))).")
            return
        }
        try await saveAndVerify(attemptID: attemptID, fileURL: compressed.fileURL, job: job, isFavorite: photo?.isFavorite ?? false, userAlbumIDs: photo?.userAlbumIDs ?? [], expectedHDR: false)
    }

    private func saveAndVerify(attemptID: UUID, fileURL: URL, job: CompressionJobSpec, isFavorite: Bool, userAlbumIDs: [String], expectedHDR: Bool) async throws {
        guard isCurrent(attemptID) else { return }
        let originalID = job.originalAssetID; activeStatusMessage = "Saving verified copy to Photos…"
        try queue.transition(originalID, to: .savingToPhotos(placeholderAssetID: nil)); try persistQueueOrThrow()
        let request = SaveToPhotosRequest(fileURL: fileURL, kind: job.source.kind, creationDate: job.source.creationDate, location: job.source.location, preserveGPS: job.expectation.preserveGPS, isFavorite: isFavorite, userAlbumIDs: userAlbumIDs, caption: job.source.caption)
        let savedAssetID = try await photoLibrary.saveToPhotos(request, attemptID: attemptID, originalAssetID: originalID, journal: placeholderJournal)
        activeStatusMessage = "Verifying saved copy…"; try queue.transition(originalID, to: .verifyingSavedAsset(savedAssetID: savedAssetID)); persistQueue()
        let inspection = await photoLibrary.fetchSavedAssetInspection(assetID: savedAssetID, kind: job.source.kind, expectedFavorite: isFavorite, expectedAlbumIDs: userAlbumIDs, expectedHDR: expectedHDR)
        let outcome = try queue.verifyAndAdvance(for: originalID, saved: inspection?.descriptor); persistQueue(); refreshRecoveryItems()
        switch outcome {
        case let .passed(receipt):
            if let inspection {
                lastInspectionBySavedID[receipt.savedAssetID] = inspection
                if isCurrent(attemptID) {
                    activeProgress = 1.0; activeStatusMessage = nil
                    if activeSheet == nil { activeSheet = .verification(receipt: receipt, inspection: inspection) }
                }
            }
        case let .failed(reasons):
            if isCurrent(attemptID) { activeStatusMessage = nil; activeSheet = .defectiveCopy(savedAssetID: savedAssetID, originalAssetID: originalID, reasons: reasons) }
        }
    }

    private func startLibraryObserverIfNeeded() {
        guard !isDemoMode, libraryObserverTask == nil else { return }
        libraryObserverTask = Task { @MainActor [weak self] in guard let self else { return }; for await _ in await self.photoLibrary.libraryChangeStream() { if Task.isCancelled { break }; self.similarScanTask?.cancel(); await self.reloadMediaLibrary() } }
    }
    private func purgeRevokedAssets() {
        let valid = Set(videos.map(\.id)).union(photos.map(\.id)); thumbnailOrder.removeAll { !valid.contains($0) }
        for k in Array(thumbnailCache.keys) where !valid.contains(k) { thumbnailCache.removeValue(forKey: k) }
        similarGroups = AppSystemHelpers.purgeRevokedGroups(similarGroups, validIDs: valid)
        switch activeSheet {
        case let .preEncodeConfirm(c) where !valid.contains(c.id): activeSheet = nil
        case let .trim(t) where !valid.contains(t.id): activeSheet = nil
        case let .verification(receipt, _):
            if !valid.contains(receipt.originalAssetID) || !valid.contains(receipt.savedAssetID) {
                activeSheet = nil; lastErrorMessage = "Photos library changed while verification was open. Original was kept untouched."
            }
        case let .preview(_, _, _, _, _, _, _, _, receipt?):
            if !valid.contains(receipt.originalAssetID) || !valid.contains(receipt.savedAssetID) {
                activeSheet = nil; lastErrorMessage = "Photos library changed while verification was open. Original was kept untouched."
            }
        case let .defectiveCopy(savedID, origID, _):
            if !valid.contains(savedID) || !valid.contains(origID) { activeSheet = nil }
        default: break
        }
    }
    private func touchThumbnailLRU(_ id: String) { if let idx = thumbnailOrder.firstIndex(of: id) { thumbnailOrder.remove(at: idx) }; thumbnailOrder.append(id) }
    private func storeThumbnailLRU(assetID: String, data: Data) { if thumbnailCache[assetID] == nil, thumbnailCache.count >= Self.maxThumbnails, !thumbnailOrder.isEmpty { thumbnailCache.removeValue(forKey: thumbnailOrder.removeFirst()) }; thumbnailCache[assetID] = data; touchThumbnailLRU(assetID) }
    private func expectedMetadata(for job: CompressionJobSpec) -> (fav: Bool, albums: [String], hdr: Bool) {
        if job.source.kind == .video, let v = videos.first(where: { $0.id == job.originalAssetID }) { return (v.isFavorite, v.userAlbumIDs, v.isHDR && job.codec == .hevc) }
        if job.source.kind == .photo, let p = photos.first(where: { $0.id == job.originalAssetID }) { return (p.isFavorite, p.userAlbumIDs, false) }
        return (false, [], false)
    }
    private func fetchInspection(for job: CompressionJobSpec, savedID: String) async -> SavedAssetInspection? { let m = expectedMetadata(for: job); return await photoLibrary.fetchSavedAssetInspection(assetID: savedID, kind: job.source.kind, expectedFavorite: m.fav, expectedAlbumIDs: m.albums, expectedHDR: m.hdr) }
    private func finishDecisionCleanup(for id: String) { clearJournal(for: id); persistQueue(); refreshRecoveryItems() }
    private func clearJournal(for id: String) { try? placeholderJournal.remove(originalAssetID: id); journalPlaceholders.removeValue(forKey: id) }
    private func failJob(_ id: String, _ message: String) { try? queue.markSaveFailed(for: id, reason: message); persistQueue(); lastErrorMessage = message }
    private func refreshRecoveryItems() { recoveryItems = queue.orderedItems.filter { switch $0.state { case .interruptedBetweenSaveAndDelete, .interruptedDuringSave: true; default: false } } }
    private func persistQueue() { do { try queueStore.save(queue) } catch { lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)" } }
    private func persistQueueOrThrow() throws { try queueStore.save(queue) }
    private func persistLedger() { do { try ledgerStore.save(ledger) } catch { lastErrorMessage = "Failed to save savings ledger: \(error.localizedDescription)" } }
    private func rebuildTriageModel(from items: [PhotoAssetItem]) {
        let excluded = activeOrUnresolvedQueueIDs
        let triageItems = items.filter { !excluded.contains($0.id) }.map { TriageItem(id: $0.id, monthKey: $0.monthKey, byteSize: $0.knownByteSize, isScreenshot: $0.isScreenshot) }
        let validIDs = Set(triageItems.map(\.id)); triageModel = SwipeTriageModel(items: triageItems, decisions: triageModel.decisions.filter { validIDs.contains($0.key) })
    }
    private func endBackgroundTaskIfNeeded() { guard backgroundTaskID != .invalid else { return }; UIApplication.shared.endBackgroundTask(backgroundTaskID); backgroundTaskID = .invalid }
}
