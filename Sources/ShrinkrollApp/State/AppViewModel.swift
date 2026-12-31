import Foundation
import Observation
import Photos
import PhotosUI
import ShrinkrollCore
import SwiftUI
import UIKit

@MainActor
@Observable
final class AppViewModel {
    static let codecKey = "shrinkroll.defaultCodec"
    static let gpsKey = "shrinkroll.preserveGPS"
    static let reviewKey = "shrinkroll.hasPromptedReview"
    static let maxThumbnails = 160

    var authState: PhotoLibraryAuthState = .notDetermined
    var cellularStatus: CellularNetworkStatus = .unknown
    var videos: [VideoAssetItem] = []
    var photos: [PhotoAssetItem] = []
    var similarGroups: [SimilarPhotoGroup] = []
    var triageModel = SwipeTriageModel()
    var queue = BatchQueueStateMachine()
    var ledger = SavingsLedger()
    var workflowPresets = WorkflowPresetSelection()
    var shareCopySession = ShareCopySessionState()
    var selectedVideoIntent: VideoCompressionIntent {
        get { workflowPresets.intent }
        set { workflowPresets.setIntent(newValue) }
    }
    var selectedPreset: CompressionPreset {
        get { workflowPresets.activePreset }
        set { workflowPresets.activePreset = newValue }
    }
    var shareCopyIncludeLocation: Bool {
        get { shareCopySession.includeLocation }
        set { shareCopySession.includeLocation = newValue }
    }
    var readyShareCopy: ReadyShareCopyItem? { shareCopySession.readyItem }
    var activeShareSheetRequest: ShareSheetPresentationRequest? { shareCopySession.activeRequest }
    var interruptedShareCopy: InterruptedShareCopyContext?
    var defaultCodec: VideoCodec { didSet { defaults.set(defaultCodec.rawValue, forKey: Self.codecKey) } }
    var preserveGPS: Bool { didSet { defaults.set(preserveGPS, forKey: Self.gpsKey) } }
    var activeProgress: Double = 0
    var activeStatusMessage: String?
    var lowPowerOrThermalNotice: String?
    private(set) var lastErrorMessage: String?
    private(set) var lastTechnicalErrorDetails: [String] = []
    private(set) var errorBannerRetryTarget: ErrorBannerRetryTarget = .none
    var activeEncodingAssetID: String?
    var isEncoding = false
    var isCancelling = false
    var isDecisionInFlight = false
    var isDemoMode = false
    #if DEBUG
    var demoScrollVideosToBottom = false
    @ObservationIgnored var demoPendingScrolledSharePresentation = false
    #endif
    var isLoadingLibrary = false
    var isScanningSimilar = false
    var isCheckingConfirmationNetwork = false
    var activeTab = 0
    var recoveryItems: [QueueItemRecord] = []
    var unpairedJournalEntries: [PendingSaveJournalEntry] = []
    var activeSheet: ActiveSheet? {
        didSet {
            let nextConfirmID: UUID? = if case let .preEncodeConfirm(c) = activeSheet { c.confirmationID } else { nil }
            if let old = activeConfirmationID, old != nextConfirmID {
                activeConfirmationTask?.cancel()
                activeConfirmationTask = nil
                isCheckingConfirmationNetwork = false
            }
            activeConfirmationID = nextConfirmID
        }
    }
    var selectedPhotosSegment: PhotosSegment = .triage
    var thumbnailCache: [String: Data] = [:]

    @ObservationIgnored let photoLibrary: PhotoLibraryActor
    @ObservationIgnored let videoEngine: VideoCompressionEngine
    @ObservationIgnored let photoEngine: PhotoCompressionEngine
    @ObservationIgnored let queueStore: QueuePersistenceStore
    @ObservationIgnored let ledgerStore: SavingsLedgerStore
    @ObservationIgnored let placeholderJournal: PlaceholderJournalStore
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored var hasBootstrapped = false
    @ObservationIgnored var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored var activeEncodeTask: Task<Void, Never>?
    @ObservationIgnored var activeConfirmationID: UUID?
    @ObservationIgnored var activeConfirmationTask: Task<Void, Never>?
    @ObservationIgnored var libraryObserverTask: Task<Void, Never>?
    @ObservationIgnored var similarScanTask: Task<Void, Never>?
    @ObservationIgnored var activeAttemptID: UUID?
    @ObservationIgnored var activeImageRequestID: PHImageRequestID?
    @ObservationIgnored var thumbnailOrder: [String] = []
    @ObservationIgnored var journalPlaceholders: [String: String] = [:]
    @ObservationIgnored var lastInspectionBySavedID: [String: SavedAssetInspection] = [:]
    @ObservationIgnored var lastInspectionGenerationBySavedID: [String: UInt64] = [:]
    @ObservationIgnored var bulkDuplicateKeeperByID: [String: String] = [:]
    @ObservationIgnored var nonDurableSavedIDs: Set<String> = []
    @ObservationIgnored var libraryLoadGeneration: UInt64 = 0
    @ObservationIgnored var inFlightShareCopy: InterruptedShareCopyContext?
    @ObservationIgnored var retryableShareCopyFailure: InterruptedShareCopyContext?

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
            let demoScreen = ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_SCREEN"]
            let scrollBottom = ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_SCROLL_BOTTOM"] == "1"
            let snap = DemoFixtures.makeSnapshot(
                screen: demoScreen,
                scrollBottom: scrollBottom,
                captionOSAvailable: isCaptionVerificationAvailable
            )
            isDemoMode = true; authState = .authorized; videos = snap.videos; photos = snap.photos; similarGroups = snap.similarGroups
            ledger = snap.ledger; activeTab = snap.activeTab; selectedPhotosSegment = snap.photosSegment; activeSheet = snap.activeSheet
            if demoScreen == "share_sheet" || demoScreen == "share_copy_ready" {
                workflowPresets.setIntent(.shareCopy)
                workflowPresets.setPreset(.chat10MB, for: .shareCopy)
                if demoScreen == "share_sheet" {
                    demoScrollVideosToBottom = scrollBottom
                    demoPendingScrolledSharePresentation = scrollBottom
                }
            }
            rebuildTriageModel(from: photos); return
        }
        #endif
        AppSystemHelpers.sweepAbandonedTempFiles()
        let loaded = AppSystemHelpers.loadPersistedQueue(queueStore: queueStore, journal: placeholderJournal, supportDir: support)
        queue = loaded.queue; journalPlaceholders = loaded.placeholders; unpairedJournalEntries = loaded.unpairedJournalEntries
        if let err = loaded.error {
            recordUserError(err, technicalDetails: ["queueLoadRecovery"])
        }
        if loaded.mutated { persistQueue() }
        refreshRecoveryItems()
        do { ledger = try ledgerStore.load() } catch {
            recordUserError(
                "Could not load savings ledger: \(error.localizedDescription)",
                technicalDetails: [SafetyGuards.diagnosticSummary(for: error)]
            )
        }
        lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice()
    }

    var isOnCellular: Bool { cellularStatus == .cellular }
    var isCaptionVerificationAvailable: Bool { ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 }
    var screenshotPhotos: [PhotoAssetItem] { photos.filter(\.isScreenshot) }
    var interruptedRestartItems: [QueueItemRecord] { queue.orderedItems.filter { switch $0.state { case .interruptedForRestart, .queued: true; default: false } } }
    var failedQueueItems: [QueueItemRecord] { queue.orderedItems.filter { if case .saveFailed = $0.state { return true }; return false } }
    var canRetryLastFailure: Bool {
        SafetyGuards.canRetryErrorBanner(
            target: errorBannerRetryTarget,
            failedQueueIDs: failedQueueItems.map(\.id),
            retryableShareCopyAssetID: retryableShareCopyFailure?.assetID
        )
    }
    var pendingDecisionItems: [QueueItemRecord] { queue.orderedItems.filter { switch $0.state { case .readyForDeletePrompt, .verificationFailed: true; default: false } } }
    var activeQueueItems: [QueueItemRecord] { queue.orderedItems.filter { switch $0.state { case .idle, .completed, .deleteDeclined, .saveFailed: false; default: true } } }
    var activeQueueCount: Int { activeQueueItems.count }
    private var currentConfirmationSheetID: UUID? {
        if case let .preEncodeConfirm(c) = activeSheet { return c.confirmationID }
        return nil
    }
    var validLibraryAssetIDs: Set<String> {
        Set(videos.map(\.id)).union(photos.map(\.id))
    }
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
    var activeOrUnresolvedQueueIDs: Set<String> {
        var ids = AppSystemHelpers.activeOrUnresolvedIDs(in: queue)
        if let activeEncodingAssetID { ids.insert(activeEncodingAssetID) }
        ids.formUnion(journalPlaceholders.keys)
        ids.formUnion(journalPlaceholders.values)
        for entry in unpairedJournalEntries {
            ids.insert(entry.originalAssetID)
            ids.insert(entry.placeholderAssetID)
        }
        return ids
    }

    func bootstrapIfNeeded() async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        #if DEBUG
        if isDemoMode {
            let demoScreen = ProcessInfo.processInfo.environment["SHRINKROLL_DEMO_SCREEN"]
            if demoScreen == "share_sheet" || demoScreen == "share_copy_ready" {
                await seedDemoShareCopyIfNeeded(screen: demoScreen)
            }
            return
        }
        #else
        guard !isDemoMode else { return }
        #endif
        authState = await photoLibrary.authorizationStatus(); cellularStatus = await photoLibrary.checkCellularStatus()
        lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice(); startLibraryObserverIfNeeded()
        if authState == .authorized || authState == .limited { await reloadMediaLibrary() }
    }
    #if DEBUG
    private func seedDemoShareCopyIfNeeded(screen: String?) async {
        let targetVideo = (demoScrollVideosToBottom ? sortedVideosLargestFirst.last : sortedVideosLargestFirst.first)
        let assetID = targetVideo?.id ?? "demo-v1"
        let title = targetVideo.map(videoDisplayTitle) ?? "Coastal Trail 4K HDR"
        if let item = try? await DemoFixtures.makeVerifiedDemoShareCopyItem(
            assetID: assetID,
            title: title,
            preset: .chat10MB,
            codec: defaultCodec,
            includeLocation: false
        ) {
            if screen == "share_copy_ready" || demoScrollVideosToBottom {
                shareCopySession.stageReadyCopy(item)
            } else {
                presentVerifiedShareCopy(item)
            }
        }
    }

    func presentStagedDemoShareSheetIfNeeded() {
        guard demoPendingScrolledSharePresentation, readyShareCopy != nil else { return }
        demoPendingScrolledSharePresentation = false
        shareReadyCopyAgain()
    }
    #endif
    func requestPhotosAccess() async { guard !isDemoMode else { return }; authState = await photoLibrary.requestAuthorization(); startLibraryObserverIfNeeded(); if authState == .authorized || authState == .limited { await reloadMediaLibrary() } }
    func reloadMediaLibrary() async {
        guard !isDemoMode else { return }
        libraryLoadGeneration &+= 1
        let gen = libraryLoadGeneration
        isLoadingLibrary = true
        defer { if gen == libraryLoadGeneration { isLoadingLibrary = false } }
        let fetchedVideos = await photoLibrary.fetchVideos()
        guard gen == libraryLoadGeneration else { return }
        videos = fetchedVideos
        let fetchedPhotos = await photoLibrary.fetchPhotos()
        guard gen == libraryLoadGeneration else { return }
        photos = fetchedPhotos
        await purgeRevokedAssets()
        rebuildTriageModel(from: photos)
    }
    func loadThumbnailIfNeeded(assetID: String, maxDimension: Int = 240) async {
        guard !isDemoMode else { return }
        if thumbnailCache[assetID] != nil { touchThumbnailLRU(assetID); return }
        let gen = libraryLoadGeneration
        if let data = await photoLibrary.loadThumbnailPNGData(assetID: assetID, maxDimension: maxDimension) {
            guard gen == libraryLoadGeneration, validLibraryAssetIDs.contains(assetID) else { return }
            storeThumbnailLRU(assetID: assetID, data: data)
        }
    }
    func presentLimitedLibraryPicker() {
        guard !isDemoMode, let scene = AppSystemHelpers.activeWindowScene(), var vc = scene.keyWindow?.rootViewController ?? scene.windows.first?.rootViewController else { return }
        while let next = vc.presentedViewController { vc = next }; PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: vc)
    }
    func openSystemSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
    func handleAppTermination() {
        discardReadyShareCopy()
        AppSystemHelpers.sweepAbandonedTempFiles()
    }
    func handleScenePhaseChange(_ newPhase: ScenePhase) {
        if newPhase == .background, isEncoding {
            if let shareCtx = inFlightShareCopy {
                interruptedShareCopy = shareCtx
                inFlightShareCopy = nil
            }
            endBackgroundTaskIfNeeded()
            backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "ShrinkrollCancelEncode") { [weak self] in Task { @MainActor in self?.endBackgroundTaskIfNeeded() } }
            cancelInFlightWork(status: "Paused when app entered background.", endBgTask: true)
        } else if newPhase == .active {
            lowPowerOrThermalNotice = AppSystemHelpers.deviceConditionNotice(); guard !isDemoMode else { return }
            Task { @MainActor [weak self] in guard let self else { return }; self.authState = await self.photoLibrary.authorizationStatus(); self.cellularStatus = await self.photoLibrary.checkCellularStatus() }
        }
    }
    func setVideoIntent(_ intent: VideoCompressionIntent) {
        workflowPresets.setIntent(intent)
    }
    func toggleShareCopyLocation() {
        shareCopySession.toggleIncludeLocation()
    }
    @discardableResult
    func presentVerifiedShareCopy(_ item: ReadyShareCopyItem) -> ShareSheetPresentationRequest {
        shareCopySession.presentReadyCopy(item)
    }
    func clearActiveShareSheetRequest(matching token: UUID? = nil) {
        shareCopySession.clearActiveRequest(matching: token)
    }
    func handleShareSheetCompletion(itemID: UUID, completed: Bool, requestToken: UUID? = nil) {
        shareCopySession.handleShareCompletion(
            itemID: itemID,
            completed: completed,
            requestToken: requestToken
        )
    }
    func shareReadyCopyAgain() {
        guard readyShareCopy != nil else { return }
        guard shareCopySession.shareAgain() != nil else {
            recordUserError(
                "The temporary export file is no longer available. Tap Share Copy to create a fresh export.",
                technicalDetails: ["shareCopyTempFileMissing"]
            )
            return
        }
    }
    func discardReadyShareCopy(resetIncludeLocation: Bool = true) {
        shareCopySession.discardReadyCopy(resetIncludeLocation: resetIncludeLocation)
    }
    func retryInterruptedShareCopy() {
        guard let ctx = interruptedShareCopy, !isEncoding else { return }
        interruptedShareCopy = nil
        clearErrorState()
        startShareCopyCompression(
            assetID: ctx.assetID,
            title: ctx.title,
            preset: ctx.preset,
            codec: ctx.codec,
            includeLocation: ctx.includeLocation,
            trimRange: ctx.trimRange,
            allowNetwork: false,
            confirmedWarnings: ctx.confirmedWarnings,
            preloadedVideo: ctx.preloadedVideo,
            resolvedLocalURL: nil,
            resolvedSourceFingerprint: nil,
            reviewedRevisionFingerprint: ctx.preloadedVideo?.sourceRevisionFingerprint
        )
    }
    func cancelInterruptedShareCopy() {
        interruptedShareCopy = nil
    }
    func eligibility(for video: VideoAssetItem) -> MediaEligibilityResult { var d = video.descriptor; d.isOnCellular = isOnCellular; return MediaEligibility.evaluate(d, codec: defaultCodec) }
    func eligibility(for photo: PhotoAssetItem) -> MediaEligibilityResult { var d = photo.descriptor; d.isOnCellular = isOnCellular; return MediaEligibility.evaluate(d, codec: defaultCodec) }

    func prepareVideoCompression(
        _ video: VideoAssetItem,
        trimRange: TrimRange? = nil,
        intentOverride: VideoCompressionIntent? = nil,
        presetOverride: CompressionPreset? = nil,
        includeLocationOverride: Bool? = nil
    ) {
        clearErrorState()
        let intent = intentOverride ?? selectedVideoIntent
        let preset = intent.normalizedPreset(presetOverride ?? workflowPresets.preset(for: intent))
        let effectiveGPS = (intent == .shareCopy) ? (includeLocationOverride ?? shareCopyIncludeLocation) : self.preserveGPS

        if intent == .saveAndFreeSpace, routeExistingQueueRecordIfActive(assetID: video.id) { return }
        let result = eligibility(for: video); guard result.canCompress else { return }

        if intent == .shareCopy {
            if case let .presentTrimSheet(maxDur, target, _, exceededBytes) = SafetyGuards.evaluateShareCopyFeasibility(
                preset: preset,
                knownByteSize: video.knownByteSize,
                durationSeconds: video.durationSeconds,
                hasAudio: video.audioTrackCount > 0,
                trimRange: trimRange
            ) {
                activeSheet = .trim(TrimPromptContext(
                    id: video.id, title: videoDisplayTitle(video),
                    intent: .shareCopy,
                    sourceDuration: video.durationSeconds, maxDurationSeconds: maxDur,
                    targetCapBytes: target, preset: preset,
                    codec: defaultCodec, preserveGPS: effectiveGPS,
                    resolvedVideo: video,
                    exceededActualBytes: exceededBytes
                ))
                return
            }
            let shareWarnings = result.warnings.filter { $0 != .editedOriginalWillBeReplaced && $0 != .rawPlusJpegPair }
            if !shareWarnings.isEmpty {
                activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                    id: video.id, title: videoDisplayTitle(video), kind: .video,
                    intent: .shareCopy,
                    preset: preset, codec: defaultCodec, preserveGPS: effectiveGPS,
                    originalBytes: video.knownByteSize, warnings: shareWarnings, trimRange: trimRange,
                    reviewedRevisionFingerprint: video.sourceRevisionFingerprint
                ))
                return
            }
            startShareCopyCompression(
                assetID: video.id,
                title: videoDisplayTitle(video),
                preset: preset,
                codec: defaultCodec,
                includeLocation: effectiveGPS,
                trimRange: trimRange,
                allowNetwork: false,
                confirmedWarnings: [],
                preloadedVideo: video,
                resolvedLocalURL: nil,
                resolvedSourceFingerprint: nil,
                reviewedRevisionFingerprint: video.sourceRevisionFingerprint
            )
            return
        }

        switch SafetyGuards.evaluateCapRequirement(
            preset: preset,
            knownByteSize: video.knownByteSize,
            durationSeconds: video.durationSeconds,
            hasAudio: video.audioTrackCount > 0,
            trimRange: trimRange
        ) {
        case .proceed:
            break
        case .alreadyWithinCap:
            recordUserError(
                "This video is already within the \(preset.displayName) cap.",
                technicalDetails: ["alreadyWithinCap(preset: \(preset.rawValue))"]
            )
            return
        case let .requiresTrim(maxDur, target):
            activeSheet = .trim(TrimPromptContext(
                id: video.id, title: videoDisplayTitle(video),
                intent: .saveAndFreeSpace,
                sourceDuration: video.durationSeconds, maxDurationSeconds: maxDur,
                targetCapBytes: target, preset: preset,
                codec: defaultCodec, preserveGPS: effectiveGPS,
                resolvedVideo: video
            )); return
        }
        let warnings = result.warnings
        if !warnings.isEmpty {
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                id: video.id, title: videoDisplayTitle(video), kind: .video,
                intent: .saveAndFreeSpace,
                preset: preset, codec: defaultCodec, preserveGPS: effectiveGPS,
                originalBytes: video.knownByteSize, warnings: warnings, trimRange: trimRange,
                reviewedRevisionFingerprint: video.sourceRevisionFingerprint
            )); return
        }
        startVideoCompression(
            assetID: video.id, preset: preset, codec: defaultCodec, preserveGPS: effectiveGPS,
            trimRange: trimRange, allowNetwork: false, confirmedWarnings: [],
            preloadedVideo: video, resolvedLocalURL: nil, resolvedSourceFingerprint: nil,
            reviewedRevisionFingerprint: video.sourceRevisionFingerprint, resumedQueueAssetID: nil
        )
    }

    func confirmTrimmedVideoCompression(context: TrimPromptContext, trimRange: TrimRange) {
        clearErrorState()
        activeSheet = nil
        if context.intent == .shareCopy {
            startShareCopyCompression(
                assetID: context.id,
                title: context.title,
                preset: context.preset,
                codec: context.codec,
                includeLocation: context.preserveGPS,
                trimRange: trimRange,
                allowNetwork: false,
                confirmedWarnings: context.confirmedWarnings,
                preloadedVideo: context.resolvedVideo,
                resolvedLocalURL: context.resolvedLocalURL,
                resolvedSourceFingerprint: context.resolvedSourceFingerprint,
                reviewedRevisionFingerprint: context.resolvedSourceFingerprint ?? context.resolvedVideo?.sourceRevisionFingerprint
            )
            return
        }
        startVideoCompression(
            assetID: context.id,
            preset: context.preset,
            codec: context.codec,
            preserveGPS: context.preserveGPS,
            trimRange: trimRange,
            allowNetwork: false,
            confirmedWarnings: context.confirmedWarnings,
            preloadedVideo: context.resolvedVideo,
            resolvedLocalURL: context.resolvedLocalURL,
            resolvedSourceFingerprint: context.resolvedSourceFingerprint,
            reviewedRevisionFingerprint: context.resolvedSourceFingerprint ?? context.resolvedVideo?.sourceRevisionFingerprint,
            resumedQueueAssetID: context.resumedQueueAssetID
        )
    }

    func switchTrimPreset(context: TrimPromptContext, to newPreset: CompressionPreset) {
        let allowed = SafetyGuards.allowedTrimPresetSwitches(intent: context.intent, currentPreset: context.preset)
        guard allowed.contains(newPreset) else { return }
        clearErrorState()
        workflowPresets.setPreset(newPreset, for: context.intent)
        activeSheet = nil
        if context.intent == .shareCopy {
            startShareCopyCompression(
                assetID: context.id,
                title: context.title,
                preset: newPreset,
                codec: context.codec,
                includeLocation: context.preserveGPS,
                trimRange: nil,
                allowNetwork: false,
                confirmedWarnings: context.confirmedWarnings,
                preloadedVideo: context.resolvedVideo,
                resolvedLocalURL: context.resolvedLocalURL,
                resolvedSourceFingerprint: context.resolvedSourceFingerprint,
                reviewedRevisionFingerprint: context.resolvedSourceFingerprint ?? context.resolvedVideo?.sourceRevisionFingerprint
            )
        } else {
            startVideoCompression(
                assetID: context.id,
                preset: newPreset,
                codec: context.codec,
                preserveGPS: context.preserveGPS,
                trimRange: nil,
                allowNetwork: false,
                confirmedWarnings: context.confirmedWarnings,
                preloadedVideo: context.resolvedVideo,
                resolvedLocalURL: context.resolvedLocalURL,
                resolvedSourceFingerprint: context.resolvedSourceFingerprint,
                reviewedRevisionFingerprint: context.resolvedSourceFingerprint ?? context.resolvedVideo?.sourceRevisionFingerprint,
                resumedQueueAssetID: context.resumedQueueAssetID
            )
        }
    }

    func prepareBatchVideoCompression(_ videoIDs: [String]) {
        clearErrorState(); guard !isEncoding else { return }
        let built = AppSystemHelpers.buildBatchJobs(
            videoIDs: videoIDs,
            videos: videos,
            preset: workflowPresets.saveAndFreeSpacePreset,
            codec: defaultCodec,
            preserveGPS: preserveGPS,
            isOnCellular: isOnCellular,
            verifyCaption: isCaptionVerificationAvailable
        )
        enqueueBatchResult(built, singular: "video", plural: "videos")
    }

    func prepareBatchPhotoCompression(_ photoIDs: [String]) {
        clearErrorState(); guard !isEncoding else { return }
        let built = AppSystemHelpers.buildBatchPhotoJobs(
            photoIDs: photoIDs,
            photos: photos,
            preset: workflowPresets.saveAndFreeSpacePreset,
            codec: defaultCodec,
            preserveGPS: preserveGPS,
            isOnCellular: isOnCellular,
            verifyCaption: isCaptionVerificationAvailable
        )
        enqueueBatchResult(built, singular: "photo", plural: "photos")
    }

    private func enqueueBatchResult(_ built: BatchQueueBuildResult, singular: String, plural: String) {
        let unpairedOriginalIDs = Set(unpairedJournalEntries.map(\.originalAssetID))
        var enqueued = 0, alreadyInFlight = 0, blockedByUnpaired = 0
        for job in built.jobs {
            if unpairedOriginalIDs.contains(job.originalAssetID) { blockedByUnpaired += 1; continue }
            let o = queue.enqueue(job: job)
            if o == .enqueued || o == .reEnqueued { enqueued += 1 }
            else if o == .ignoredAlreadyInFlight { alreadyInFlight += 1 }
        }
        let totalSkipped = built.skippedCount + alreadyInFlight + blockedByUnpaired
        guard enqueued > 0 else {
            var reasonParts: [String] = []
            if let s = built.skipReasonSummary { reasonParts.append(s) }
            if blockedByUnpaired > 0 { reasonParts.append("unresolved saved-copy recovery record") }
            let detail = reasonParts.isEmpty ? "" : " (\(reasonParts.joined(separator: ", ")))"
            recordUserError("No eligible local \(plural) could be batch-queued\(detail).")
            return
        }
        if totalSkipped > 0 {
            var reasonParts: [String] = []
            if let s = built.skipReasonSummary { reasonParts.append(s) }
            if alreadyInFlight > 0 { reasonParts.append("already queued") }
            if blockedByUnpaired > 0 { reasonParts.append("unresolved recovery record") }
            recordUserError("Queued \(enqueued) \(singular)(s). Skipped \(totalSkipped) (\(reasonParts.joined(separator: ", "))).")
        }
        persistQueue(); startNextQueuedJobIfIdle()
    }

    func preparePhotoCompression(_ photo: PhotoAssetItem) {
        clearErrorState()
        if routeExistingQueueRecordIfActive(assetID: photo.id) { return }
        let result = eligibility(for: photo); guard result.canCompress else { return }
        activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
            id: photo.id, title: photoDisplayTitle(photo), kind: .photo,
            preset: workflowPresets.saveAndFreeSpacePreset, codec: defaultCodec, preserveGPS: self.preserveGPS,
            originalBytes: photo.knownByteSize, warnings: result.warnings, trimRange: nil,
            reviewedRevisionFingerprint: photo.sourceRevisionFingerprint
        ))
    }

    func startConfirmPendingEncode(_ c: PendingEncodeConfirmation) {
        guard SafetyGuards.canProceedWithConfirmation(
            confirmationID: c.confirmationID,
            activeConfirmationID: activeConfirmationID,
            activeSheetConfirmationID: currentConfirmationSheetID,
            isTaskCancelled: false
        ) else { return }
        activeConfirmationTask?.cancel()
        isCheckingConfirmationNetwork = true
        activeConfirmationTask = Task { @MainActor [weak self] in
            await self?.confirmPendingEncode(c)
        }
    }

    func cancelPendingConfirmation(_ confirmationID: UUID) {
        guard activeConfirmationID == confirmationID else { return }
        activeConfirmationTask?.cancel()
        activeConfirmationTask = nil
        isCheckingConfirmationNetwork = false
        activeConfirmationID = nil
        if currentConfirmationSheetID == confirmationID {
            activeSheet = nil
        }
    }

    func confirmPendingEncode(_ c: PendingEncodeConfirmation) async {
        defer {
            if activeConfirmationID == c.confirmationID {
                isCheckingConfirmationNetwork = false
                activeConfirmationTask = nil
            }
        }
        guard SafetyGuards.canProceedWithConfirmation(
            confirmationID: c.confirmationID,
            activeConfirmationID: activeConfirmationID,
            activeSheetConfirmationID: currentConfirmationSheetID,
            isTaskCancelled: Task.isCancelled
        ) else { return }

        let wantsDownload = (c.warnings.contains(.inCloudRequiresDownload) || c.confirmedWarnings.contains(.inCloudRequiresDownload)) && c.resolvedLocalURL == nil
        if wantsDownload && !c.warnings.contains(.inCloudCellularDownload) && !c.confirmedWarnings.contains(.inCloudCellularDownload) {
            let latestStatus = await photoLibrary.checkCellularStatus()
            guard SafetyGuards.canProceedWithConfirmation(
                confirmationID: c.confirmationID,
                activeConfirmationID: activeConfirmationID,
                activeSheetConfirmationID: currentConfirmationSheetID,
                isTaskCancelled: Task.isCancelled
            ) else { return }
            cellularStatus = latestStatus
            if cellularStatus == .cellular || cellularStatus == .unknown {
                let policy = EncodeConfirmationPolicy(
                    preserveGPS: c.preserveGPS,
                    warnings: c.warnings,
                    confirmedWarnings: c.confirmedWarnings,
                    resolvedLocalURL: c.resolvedLocalURL,
                    resolvedSourceFingerprint: c.resolvedSourceFingerprint,
                    reviewedRevisionFingerprint: c.reviewedRevisionFingerprint,
                    resumedQueueAssetID: c.resumedQueueAssetID
                ).addingCellularWarning()
                activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                    id: c.id, title: c.title, kind: c.kind, intent: c.intent, preset: c.preset, codec: c.codec,
                    preserveGPS: policy.preserveGPS, originalBytes: c.originalBytes,
                    warnings: policy.warnings, trimRange: c.trimRange,
                    confirmedWarnings: policy.confirmedWarnings,
                    resolvedLocalURL: policy.resolvedLocalURL,
                    resolvedSourceFingerprint: policy.resolvedSourceFingerprint,
                    reviewedRevisionFingerprint: policy.reviewedRevisionFingerprint,
                    resumedQueueAssetID: policy.resumedQueueAssetID
                ))
                return
            }
        }

        guard SafetyGuards.canProceedWithConfirmation(
            confirmationID: c.confirmationID,
            activeConfirmationID: activeConfirmationID,
            activeSheetConfirmationID: currentConfirmationSheetID,
            isTaskCancelled: Task.isCancelled
        ) else { return }

        activeSheet = nil
        let allConfirmedWarnings = c.confirmedWarnings.union(c.warnings)
        if c.kind == .video {
            if c.intent == .shareCopy {
                startShareCopyCompression(
                    assetID: c.id, title: c.title, preset: c.preset, codec: c.codec,
                    includeLocation: c.preserveGPS, trimRange: c.trimRange,
                    allowNetwork: wantsDownload,
                    confirmedWarnings: allConfirmedWarnings,
                    preloadedVideo: videos.first(where: { $0.id == c.id }),
                    resolvedLocalURL: c.resolvedLocalURL,
                    resolvedSourceFingerprint: c.resolvedSourceFingerprint,
                    reviewedRevisionFingerprint: c.reviewedRevisionFingerprint
                )
            } else {
                startVideoCompression(
                    assetID: c.id, preset: c.preset, codec: c.codec, preserveGPS: c.preserveGPS,
                    trimRange: c.trimRange, allowNetwork: wantsDownload,
                    confirmedWarnings: allConfirmedWarnings,
                    resolvedLocalURL: c.resolvedLocalURL,
                    resolvedSourceFingerprint: c.resolvedSourceFingerprint,
                    reviewedRevisionFingerprint: c.reviewedRevisionFingerprint,
                    resumedQueueAssetID: c.resumedQueueAssetID
                )
            }
        } else {
            startPhotoCompression(
                assetID: c.id, preset: c.preset, codec: c.codec, preserveGPS: c.preserveGPS,
                allowNetwork: wantsDownload,
                confirmedWarnings: allConfirmedWarnings,
                reviewedRevisionFingerprint: c.reviewedRevisionFingerprint,
                resumedQueueAssetID: c.resumedQueueAssetID
            )
        }
    }

    func cancelActiveEncode() {
        inFlightShareCopy = nil
        activeProgress = 0
        cancelInFlightWork(status: "Compression cancelled.", endBgTask: false)
    }
    func resumeInterruptedItems() {
        let targets = interruptedRestartItems.filter { if case .interruptedForRestart = $0.state { return true }; return false }
        for r in targets { try? queue.restartInterrupted(for: r.id) }
        if !targets.isEmpty { persistQueue() }
        startNextQueuedJobIfIdle()
    }
    func cancelInterruptedItems() {
        let targets = interruptedRestartItems
        var changed = false
        for record in targets {
            if (try? queue.cancelInterruptedOrQueued(for: record.id)) != nil {
                changed = true
            }
        }
        if changed {
            persistQueue()
            refreshRecoveryItems()
        }
    }
    func retryFailedItems() {
        guard !isEncoding else { return }
        let target = errorBannerRetryTarget
        let failed = failedQueueItems
        let shareRetry = retryableShareCopyFailure
        let resolution = SafetyGuards.resolveErrorBannerRetry(
            target: target,
            failedQueueIDs: failed.map(\.id),
            retryableShareCopyAssetID: shareRetry?.assetID
        )
        clearErrorState()
        switch resolution {
        case .none:
            return
        case let .retryShareCopy(videoID):
            guard let ctx = shareRetry, ctx.assetID == videoID else { return }
            startShareCopyCompression(
                assetID: ctx.assetID,
                title: ctx.title,
                preset: ctx.preset,
                codec: ctx.codec,
                includeLocation: ctx.includeLocation,
                trimRange: ctx.trimRange,
                allowNetwork: false,
                confirmedWarnings: ctx.confirmedWarnings,
                preloadedVideo: ctx.preloadedVideo,
                resolvedLocalURL: nil,
                resolvedSourceFingerprint: nil,
                reviewedRevisionFingerprint: ctx.preloadedVideo?.sourceRevisionFingerprint
            )
        case let .retryBatchQueue(itemIDs):
            var changed = false
            for id in itemIDs {
                if (try? queue.transition(id, to: .queued)) != nil {
                    changed = true
                }
            }
            if changed {
                persistQueue()
                startNextQueuedJobIfIdle()
            }
        }
    }
    func dismissErrorBanner() {
        let target = errorBannerRetryTarget
        let failedIDs = failedQueueItems.map(\.id)
        clearErrorState()
        let idsToRemove = SafetyGuards.resolveErrorBannerDismissQueueRemovalIDs(
            target: target,
            failedQueueIDs: failedIDs
        )
        guard !idsToRemove.isEmpty else { return }
        var removed = false
        for id in idsToRemove {
            if (try? queue.removeItem(for: id)) != nil {
                removed = true
            }
        }
        if removed {
            persistQueue()
        }
    }
    func clearErrorState() {
        lastErrorMessage = nil
        lastTechnicalErrorDetails = []
        errorBannerRetryTarget = .none
        retryableShareCopyFailure = nil
    }
    func recordUserError(
        _ message: String,
        technicalDetails: [String] = [],
        retryTarget: ErrorBannerRetryTarget = .none
    ) {
        lastErrorMessage = message
        lastTechnicalErrorDetails = technicalDetails
            .map(SafetyGuards.sanitizeDiagnosticText)
            .filter { !$0.isEmpty }
        errorBannerRetryTarget = retryTarget
        if case .shareCopy = retryTarget {
            // Retain matching retryableShareCopyFailure assigned by the Share Copy caller.
        } else {
            retryableShareCopyFailure = nil
        }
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
            recordUserError("This photo has an active or pending compression job and cannot be queued for deletion.")
            return
        }
        AccessibilityNotification.Announcement(triageModel.perform(action, for: itemID, inMonth: monthKey)).post()
        pruneStaleDuplicateDependencies()
    }
    func handleTriageSwipe(translationX: Double, inMonth monthKey: String?) {
        if translationX < 0, let current = triageModel.currentItem(inMonth: monthKey), activeOrUnresolvedQueueIDs.contains(current.id) {
            recordUserError("This photo has an active or pending compression job and cannot be queued for deletion.")
            return
        }
        if let msg = triageModel.mapSwipe(translationX: translationX, inMonth: monthKey) {
            AccessibilityNotification.Announcement(msg).post()
            pruneStaleDuplicateDependencies()
        }
    }
    func selectSimilarGroupKeeper(_ newKeeperID: String, in groupID: String) {
        guard let idx = similarGroups.firstIndex(where: { $0.id == groupID }) else { return }
        let swap = SafetyGuards.applyKeeperSwap(
            in: similarGroups[idx],
            newKeeperID: newKeeperID,
            triageModel: triageModel,
            bulkDuplicateKeeperByID: bulkDuplicateKeeperByID
        )
        guard swap.didSwap else { return }
        similarGroups[idx] = swap.updatedGroup
        triageModel = swap.updatedTriageModel
        bulkDuplicateKeeperByID = swap.updatedDuplicateDependencies
        AccessibilityNotification.Announcement("Selected new keeper photo.").post()
    }
    func queueDuplicateIDs(_ ids: [String], keeperID: String) {
        let excluded = activeOrUnresolvedQueueIDs; var queuedIDs: [String] = []
        for id in ids where !excluded.contains(id) && triageModel.decisions[id] != .keep {
            triageModel.perform(.queueForRecentlyDeleted, for: id)
            queuedIDs.append(id)
        }
        bulkDuplicateKeeperByID = SafetyGuards.recordDuplicateDependencies(
            duplicateIDs: queuedIDs,
            keeperID: keeperID,
            existing: bulkDuplicateKeeperByID
        )
        AccessibilityNotification.Announcement("Queued \(queuedIDs.count) similar photos for Recently Deleted.").post()
    }
    func commitQueuedTriageToRecentlyDeleted(exactIDs: [String]) async {
        guard !isDecisionInFlight, !isEncoding else { return }
        isDecisionInFlight = true; defer { isDecisionInFlight = false }
        let queuedNow = Set(triageModel.queuedAssetIDs)
        let exactSet = Set(exactIDs)
        let excluded = activeOrUnresolvedQueueIDs
        guard !exactIDs.isEmpty, exactSet == queuedNow, exactIDs.allSatisfy({ !excluded.contains($0) }) else {
            recordUserError("Queued selection changed or overlaps an active job. Please review and try again.")
            return
        }
        let check = AppSystemHelpers.validateTriageCommit(ids: exactIDs, similarGroups: similarGroups, photos: photos)
        if let err = check.error { recordUserError(err); return }
        let validPhotoIDs = Set(photos.map(\.id))
        let requiredSurviving: [String]
        switch SafetyGuards.requiredSurvivingIDsForTriageCommit(
            exactIDs: exactIDs,
            similarGroups: similarGroups,
            bulkDuplicateKeeperByID: bulkDuplicateKeeperByID,
            validPhotoIDs: validPhotoIDs
        ) {
        case let .success(survivors):
            requiredSurviving = survivors
        case let .failure(guardError):
            recordUserError(guardError.userMessage)
            return
        }
        if isDemoMode {
            ledger.addPending(check.bytes)
            for id in exactSet { bulkDuplicateKeeperByID.removeValue(forKey: id) }
            photos.removeAll { exactSet.contains($0.id) }
            rebuildTriageModel(from: photos)
            return
        }
        do {
            try await photoLibrary.moveToRecentlyDeleted(assetIDs: exactIDs, requiringSurvivingIDs: requiredSurviving)
            for id in exactSet { bulkDuplicateKeeperByID.removeValue(forKey: id) }
            ledger.addPending(check.bytes); persistLedger(); await reloadMediaLibrary()
        } catch ShrinkrollServiceError.userCancelled {
            recordUserError("Deletion cancelled. Your photos were kept untouched.")
        } catch {
            recordUserError(error.localizedDescription, technicalDetails: [SafetyGuards.diagnosticSummary(for: error)])
        }
    }

    func acceptVerifiedDelete(for receipt: VerifiedSaveReceipt, trimmedDeleteConfirmed: Bool = false) async {
        if case let .requiresSecondTrimmedConfirmation(warning) = SafetyGuards.evaluateVerifiedDeleteApproval(
            receipt: receipt,
            trimmedDeleteConfirmed: trimmedDeleteConfirmed
        ) {
            recordUserError(warning, technicalDetails: ["trimmedDeleteSecondConfirmationRequired"])
            return
        }
        guard !isDecisionInFlight else { return }; isDecisionInFlight = true; defer { isDecisionInFlight = false }
        if isDemoMode { ledger.addPending(receipt.savedBytes); activeSheet = nil; return }
        if nonDurableSavedIDs.contains(receipt.savedAssetID) {
            do {
                try persistQueueOrThrow()
                nonDurableSavedIDs.remove(receipt.savedAssetID)
            } catch {
                recordUserError(
                    "Saved-copy state could not be persisted to disk. Original deletion is blocked until persistence succeeds.",
                    technicalDetails: [SafetyGuards.diagnosticSummary(for: error)]
                )
                return
            }
        }
        guard let record = queue.items[receipt.originalAssetID], case let .readyForDeletePrompt(stored) = record.state, stored == receipt else {
            activeSheet = nil
            recordUserError("Verification receipt is no longer current. Your original was kept untouched.")
            return
        }
        guard let expectedOrigFP = record.job.source.sourceRevisionFingerprint, !expectedOrigFP.isEmpty else {
            recordUserError("Original revision could not be verified for this legacy record. Keep Both is required.")
            return
        }
        let meta = expectedMetadata(for: record.job)
        let fresh = await fetchInspection(for: record.job, savedID: receipt.savedAssetID, metaOverride: meta)
        let origOK = await photoLibrary.isAssetMatchingRevision(assetID: receipt.originalAssetID, expected: record.job.source)
        guard let fresh, let expectedSavedFP = fresh.sourceRevisionFingerprint, !expectedSavedFP.isEmpty else {
            let attemptToRetire = queue.items[receipt.originalAssetID]?.activeAttemptID
            try? queue.markDeleteDeclined(for: receipt.originalAssetID)
            finishDecisionCleanup(for: receipt.originalAssetID, attemptID: attemptToRetire)
            activeSheet = nil
            recordUserError("Saved copy or original changed in Photos. Your original was kept untouched.")
            startNextQueuedJobIfIdle(); return
        }
        let effectiveSource = effectiveVerificationSource(for: record.job, meta: meta)
        let outcome = PostSaveVerifier.verify(source: effectiveSource, saved: fresh.descriptor, expectation: record.job.expectation)
        guard origOK, case let .passed(freshReceipt) = outcome, freshReceipt == receipt else {
            let attemptToRetire = queue.items[receipt.originalAssetID]?.activeAttemptID
            try? queue.markDeleteDeclined(for: receipt.originalAssetID)
            finishDecisionCleanup(for: receipt.originalAssetID, attemptID: attemptToRetire)
            activeSheet = nil
            recordUserError("Saved copy or original changed in Photos. Your original was kept untouched.")
            startNextQueuedJobIfIdle(); return
        }
        do {
            try await photoLibrary.moveOriginalToRecentlyDeletedVerified(
                originalID: receipt.originalAssetID,
                savedID: receipt.savedAssetID,
                expectedOriginalFingerprint: expectedOrigFP,
                expectedSavedFingerprint: expectedSavedFP
            )
            let attemptToRetire = queue.items[receipt.originalAssetID]?.activeAttemptID
            try queue.markDeleteAccepted(for: receipt.originalAssetID)
            finishDecisionCleanup(for: receipt.originalAssetID, attemptID: attemptToRetire)
            ledger.addPending(receipt.savedBytes); persistLedger(); activeSheet = nil
            await requestReviewIfEligible(verifiedSavedBytes: receipt.savedBytes, hadErrorOrCancel: false); await reloadMediaLibrary()
            startNextQueuedJobIfIdle()
        } catch ShrinkrollServiceError.userCancelled {
            let attemptToRetire = queue.items[receipt.originalAssetID]?.activeAttemptID
            try? queue.markDeleteDeclined(for: receipt.originalAssetID)
            finishDecisionCleanup(for: receipt.originalAssetID, attemptID: attemptToRetire)
            activeSheet = nil
            recordUserError("Deletion cancelled. Your original was kept untouched.")
            startNextQueuedJobIfIdle()
        } catch {
            recordUserError(error.localizedDescription, technicalDetails: [SafetyGuards.diagnosticSummary(for: error)])
        }
    }

    func deleteDefectiveCopy(savedID: String, originalID: String, requeue: Bool) async {
        guard !isDecisionInFlight else { return }; isDecisionInFlight = true; defer { isDecisionInFlight = false }
        if isDemoMode { activeSheet = nil; return }
        let originalExists = await photoLibrary.assetExists(id: originalID)
        let savedExists = await photoLibrary.assetExists(id: savedID)
        switch SafetyGuards.canDeleteDefectiveCopy(
            record: queue.items[originalID],
            savedID: savedID,
            originalID: originalID,
            originalExistsInLibrary: originalExists,
            savedExistsInLibrary: savedExists
        ) {
        case .allowed:
            do {
                try await photoLibrary.moveDefectiveCopyToRecentlyDeleted(savedID: savedID, originalID: originalID)
                let attemptToRetire = queue.items[originalID]?.activeAttemptID
                try queue.resolveDefectiveCopy(for: originalID, requeue: requeue)
                finishDecisionCleanup(for: originalID, attemptID: attemptToRetire)
                activeSheet = nil
                startNextQueuedJobIfIdle()
            } catch ShrinkrollServiceError.userCancelled {
                recordUserError("Deletion cancelled. The compressed copy was kept untouched.")
            } catch {
                recordUserError(error.localizedDescription, technicalDetails: [SafetyGuards.diagnosticSummary(for: error)])
            }
        case .originalMissing:
            let attemptToRetire = queue.items[originalID]?.activeAttemptID
            try? queue.resolveDefectiveCopy(for: originalID, requeue: false)
            finishDecisionCleanup(for: originalID, attemptID: attemptToRetire)
            activeSheet = nil
            recordUserError("Original item is no longer in Photos, so Shrinkroll kept the compressed copy safe and cleared this pending decision.")
            startNextQueuedJobIfIdle()
        case .savedCopyMissing:
            let attemptToRetire = queue.items[originalID]?.activeAttemptID
            try? queue.resolveDefectiveCopy(for: originalID, requeue: false)
            finishDecisionCleanup(for: originalID, attemptID: attemptToRetire)
            activeSheet = nil
            recordUserError("The defective copy was already removed from Photos.")
            startNextQueuedJobIfIdle()
        case .invalidIDs, .notVerificationFailed:
            activeSheet = nil
            recordUserError("This defective-copy record is no longer current. No files were deleted.")
        }
    }
    func keepDefectiveCopyAndOriginal(originalID: String) {
        if !isDemoMode {
            let attemptToRetire = queue.items[originalID]?.activeAttemptID
            try? queue.resolveDefectiveCopy(for: originalID, requeue: false)
            finishDecisionCleanup(for: originalID, attemptID: attemptToRetire)
        }
        activeSheet = nil; startNextQueuedJobIfIdle()
    }
    func keepBoth(for originalAssetID: String) {
        if !isDemoMode {
            let attemptToRetire = queue.items[originalAssetID]?.activeAttemptID
            try? queue.markKeepBoth(for: originalAssetID)
            finishDecisionCleanup(for: originalAssetID, attemptID: attemptToRetire)
        }
        activeSheet = nil; startNextQueuedJobIfIdle()
    }
    func deferVerificationDecision() { activeSheet = nil; startNextQueuedJobIfIdle() }
    func markOriginalAlreadyRemoved(for originalAssetID: String) {
        if !isDemoMode {
            let attemptToRetire = queue.items[originalAssetID]?.activeAttemptID
            try? queue.markOriginalAlreadyDeleted(for: originalAssetID)
            finishDecisionCleanup(for: originalAssetID, attemptID: attemptToRetire)
        }
        if recoveryItems.isEmpty { activeSheet = nil }
    }
    func effectivePlaceholderID(for record: QueueItemRecord) -> String? { switch record.state { case let .interruptedDuringSave(pid): pid ?? journalPlaceholders[record.id]; case let .interruptedBetweenSaveAndDelete(sid, _, _): sid; default: nil } }
    func retryInterruptedDuringSave(_ record: QueueItemRecord) {
        let attemptToRetire = queue.items[record.id]?.activeAttemptID
        try? queue.transition(record.id, to: .interruptedForRestart)
        try? queue.restartInterrupted(for: record.id)
        finishDecisionCleanup(for: record.id, attemptID: attemptToRetire)
        if recoveryItems.isEmpty { activeSheet = nil }
        startNextQueuedJobIfIdle()
    }
    func reverifyRecoveredItem(_ record: QueueItemRecord) async {
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        guard let targetSavedID = effectivePlaceholderID(for: record) else {
            recordUserError("Saved copy identifier was not recorded before interruption. Check Photos for an existing copy before choosing Retry From Start.")
            return
        }
        let gen = libraryLoadGeneration
        let meta = expectedMetadata(for: record.job)
        let inspection = await fetchInspection(for: record.job, savedID: targetSavedID, metaOverride: meta)
        guard gen == libraryLoadGeneration else { return }
        if case .interruptedDuringSave = record.state {
            guard inspection != nil else {
                // Inconclusive lookup: do NOT clear journal or auto-retry; keep unresolved for explicit user choice.
                if authState == .limited {
                    recordUserError("Could not inspect the saved copy under Limited Photos Access. Grant access to the new item or check Photos before choosing Retry From Start.")
                } else {
                    recordUserError("Could not confirm whether the saved copy exists in Photos. Check Photos before choosing Retry From Start.")
                }
                return
            }
            do {
                try queue.transition(record.id, to: .verifyingSavedAsset(savedAssetID: targetSavedID))
            } catch {
                recordUserError("Could not advance recovery state.", technicalDetails: [SafetyGuards.diagnosticSummary(for: error)])
                return
            }
        }
        do {
            let outcome = try queue.verifyAndAdvance(
                for: record.id,
                saved: inspection?.descriptor,
                effectiveFavorite: meta.fav,
                effectiveUserAlbumIDs: meta.albums
            )
            persistQueue(); refreshRecoveryItems()
            switch outcome {
            case let .passed(receipt):
                if let inspection {
                    let origExists = await photoLibrary.assetExists(id: record.id)
                    let savedExists = await photoLibrary.assetExists(id: receipt.savedAssetID)
                    guard SafetyGuards.canPublishInspection(
                        capturedGeneration: gen,
                        currentGeneration: libraryLoadGeneration,
                        originalExists: origExists,
                        savedExists: savedExists
                    ) else { return }
                    lastInspectionBySavedID[receipt.savedAssetID] = inspection
                    lastInspectionGenerationBySavedID[receipt.savedAssetID] = gen
                    activeSheet = .verification(receipt: receipt, inspection: inspection, capturedGeneration: gen)
                }
            case let .failed(reasons):
                let origExists = isDemoMode ? true : await photoLibrary.assetExists(id: record.id)
                if origExists {
                    activeSheet = .defectiveCopy(savedAssetID: targetSavedID, originalAssetID: record.id, reasons: reasons)
                } else {
                    let attemptToRetire = queue.items[record.id]?.activeAttemptID
                    try? queue.resolveDefectiveCopy(for: record.id, requeue: false)
                    finishDecisionCleanup(for: record.id, attemptID: attemptToRetire)
                    recordUserError("Original item is no longer in Photos, so Shrinkroll kept the compressed copy safe and cleared this pending decision.")
                    startNextQueuedJobIfIdle()
                }
            }
        } catch {
            recordUserError(
                "Recovery verification failed: \(error.localizedDescription)",
                technicalDetails: [SafetyGuards.diagnosticSummary(for: error)]
            )
        }
    }

    func openRecoverySheet() { activeSheet = .recovery(items: recoveryItems) }
    func openFirstPendingDecision() async { if let first = pendingDecisionItems.first { await openPendingDecision(first) } }
    func openPendingDecision(_ record: QueueItemRecord) async {
        switch record.state {
        case let .readyForDeletePrompt(receipt):
            let gen = libraryLoadGeneration
            let meta = expectedMetadata(for: record.job)
            let hasRevisionProof = (record.job.source.sourceRevisionFingerprint?.isEmpty == false)
            let origOK: Bool
            if isDemoMode {
                origOK = true
            } else if hasRevisionProof {
                origOK = await photoLibrary.isAssetMatchingRevision(assetID: receipt.originalAssetID, expected: record.job.source)
            } else {
                origOK = await photoLibrary.assetExists(id: receipt.originalAssetID)
            }
            if let fresh = await fetchInspection(for: record.job, savedID: receipt.savedAssetID, metaOverride: meta) {
                let origExists = isDemoMode ? true : await photoLibrary.assetExists(id: receipt.originalAssetID)
                let savedExists = isDemoMode ? true : await photoLibrary.assetExists(id: receipt.savedAssetID)
                guard isDemoMode || SafetyGuards.canPublishInspection(
                    capturedGeneration: gen,
                    currentGeneration: libraryLoadGeneration,
                    originalExists: origExists,
                    savedExists: savedExists
                ) else { return }
                let effectiveSource = effectiveVerificationSource(for: record.job, meta: meta)
                let outcome = PostSaveVerifier.verify(source: effectiveSource, saved: fresh.descriptor, expectation: record.job.expectation)
                if origOK, case let .passed(freshReceipt) = outcome, freshReceipt == receipt {
                    lastInspectionBySavedID[receipt.savedAssetID] = fresh
                    lastInspectionGenerationBySavedID[receipt.savedAssetID] = gen
                    activeSheet = .verification(receipt: receipt, inspection: fresh, capturedGeneration: gen)
                } else {
                    let attemptToRetire = queue.items[receipt.originalAssetID]?.activeAttemptID
                    try? queue.markDeleteDeclined(for: receipt.originalAssetID)
                    finishDecisionCleanup(for: receipt.originalAssetID, attemptID: attemptToRetire)
                    recordUserError("Saved copy or original changed in Photos and no longer matches its verification receipt. Original was kept untouched.")
                    startNextQueuedJobIfIdle()
                }
            } else {
                guard isDemoMode || gen == libraryLoadGeneration else { return }
                let attemptToRetire = queue.items[receipt.originalAssetID]?.activeAttemptID
                try? queue.markDeleteDeclined(for: receipt.originalAssetID)
                finishDecisionCleanup(for: receipt.originalAssetID, attemptID: attemptToRetire)
                recordUserError("Saved copy is no longer available in Photos. Original was kept untouched.")
                startNextQueuedJobIfIdle()
            }
        case let .verificationFailed(savedID, reasons):
            let originalExists: Bool
            if isDemoMode {
                originalExists = true
            } else {
                originalExists = await photoLibrary.assetExists(id: record.id)
            }
            guard originalExists else {
                let attemptToRetire = queue.items[record.id]?.activeAttemptID
                try? queue.resolveDefectiveCopy(for: record.id, requeue: false)
                finishDecisionCleanup(for: record.id, attemptID: attemptToRetire)
                recordUserError("The original item is no longer in Photos, so Shrinkroll kept the compressed copy safe and cleared this pending decision.")
                startNextQueuedJobIfIdle()
                return
            }
            activeSheet = .defectiveCopy(savedAssetID: savedID, originalAssetID: record.id, reasons: reasons)
        default: break
        }
    }
    func openComparisonForVerification(
        receipt: VerifiedSaveReceipt,
        inspection: SavedAssetInspection,
        capturedGeneration: UInt64
    ) async {
        if !isDemoMode {
            guard capturedGeneration == libraryLoadGeneration else {
                lastInspectionBySavedID.removeValue(forKey: receipt.savedAssetID)
                lastInspectionGenerationBySavedID.removeValue(forKey: receipt.savedAssetID)
                if let record = queue.items[receipt.originalAssetID] {
                    await openPendingDecision(record)
                } else {
                    activeSheet = nil
                }
                return
            }
        }
        let d = verificationDetails(for: receipt, inspection: inspection)
        let urls = await loadComparisonURLs(originalID: receipt.originalAssetID, savedID: receipt.savedAssetID, kind: d.kind)
        if !isDemoMode {
            let origExists = await photoLibrary.assetExists(id: receipt.originalAssetID)
            let savedExists = await photoLibrary.assetExists(id: receipt.savedAssetID)
            guard SafetyGuards.canPublishInspection(
                capturedGeneration: capturedGeneration,
                currentGeneration: libraryLoadGeneration,
                originalExists: origExists,
                savedExists: savedExists
            ) else {
                AppSystemHelpers.cleanupTempCompareURL(urls.original)
                AppSystemHelpers.cleanupTempCompareURL(urls.saved)
                lastInspectionBySavedID.removeValue(forKey: receipt.savedAssetID)
                lastInspectionGenerationBySavedID.removeValue(forKey: receipt.savedAssetID)
                return
            }
        }
        lastInspectionBySavedID[receipt.savedAssetID] = inspection
        lastInspectionGenerationBySavedID[receipt.savedAssetID] = capturedGeneration
        activeSheet = .preview(
            originalURL: urls.original, savedURL: urls.saved,
            originalBytes: d.originalBytes, outputBytes: d.outputBytes,
            kind: d.kind, label: d.title,
            wasHDRPreserved: inspection.colorPreserved,
            outputIsHDR: inspection.outputIsHDR,
            outputHDRTransfer: inspection.hdrTransferFunction,
            expectedHDR: d.expectedHDR,
            sourceHDRTransfer: d.sourceHDRTransfer,
            isDemoSample: isDemoMode, receipt: receipt
        )
    }
    func returnToVerification(for receipt: VerifiedSaveReceipt) {
        if let cached = lastInspectionBySavedID[receipt.savedAssetID],
           let cachedGen = lastInspectionGenerationBySavedID[receipt.savedAssetID],
           isDemoMode || SafetyGuards.canReuseCachedInspection(
               cachedGeneration: cachedGen,
               currentGeneration: libraryLoadGeneration,
               originalAssetID: receipt.originalAssetID,
               savedAssetID: receipt.savedAssetID,
               validLibraryAssetIDs: validLibraryAssetIDs
           )
        {
            activeSheet = .verification(receipt: receipt, inspection: cached, capturedGeneration: cachedGen)
        } else if isDemoMode, let cached = lastInspectionBySavedID[receipt.savedAssetID] {
            activeSheet = .verification(receipt: receipt, inspection: cached, capturedGeneration: libraryLoadGeneration)
        } else if let record = queue.items[receipt.originalAssetID] {
            Task { await openPendingDecision(record) }
        } else {
            activeSheet = nil
        }
    }
}
