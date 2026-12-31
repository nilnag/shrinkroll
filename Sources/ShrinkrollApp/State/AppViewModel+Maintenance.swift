import Foundation
import Photos
import ShrinkrollCore
import StoreKit
import SwiftUI
import UIKit

@MainActor
extension AppViewModel {
    func startLibraryObserverIfNeeded() {
        guard !isDemoMode, libraryObserverTask == nil else { return }
        libraryObserverTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for await _ in await self.photoLibrary.libraryChangeStream() {
                if Task.isCancelled { break }
                self.similarScanTask?.cancel()
                await self.reloadMediaLibrary()
            }
        }
    }

    func purgeRevokedAssets() async {
        let valid = validLibraryAssetIDs
        let validPhotoIDs = Set(photos.map(\.id))
        thumbnailOrder.removeAll { !valid.contains($0) }
        for k in Array(thumbnailCache.keys) where !valid.contains(k) { thumbnailCache.removeValue(forKey: k) }

        for savedID in Array(lastInspectionBySavedID.keys) where !valid.contains(savedID) {
            if !(await photoLibrary.assetExists(id: savedID)) {
                lastInspectionBySavedID.removeValue(forKey: savedID)
                lastInspectionGenerationBySavedID.removeValue(forKey: savedID)
            }
        }

        similarGroups = AppSystemHelpers.purgeRevokedGroups(similarGroups, validIDs: validPhotoIDs)

        let reconciled = SafetyGuards.reconcileKeeperDependencies(
            bulkDuplicateKeeperByID: bulkDuplicateKeeperByID,
            validPhotoIDs: validPhotoIDs,
            triageDecisions: triageModel.decisions
        )
        bulkDuplicateKeeperByID = reconciled.updatedMap
        if !reconciled.invalidatedDuplicateIDs.isEmpty {
            let invalidatedSet = Set(reconciled.invalidatedDuplicateIDs)
            let filteredDecisions = triageModel.decisions.filter { !invalidatedSet.contains($0.key) }
            triageModel = SwipeTriageModel(items: triageModel.items, decisions: filteredDecisions)
            recordUserError("Removed \(reconciled.invalidatedDuplicateIDs.count) queued duplicate(s) because their keeper photo is no longer available in Photos.")
        }

        func assetStillExists(_ id: String) async -> Bool {
            if valid.contains(id) { return true }
            return await photoLibrary.assetExists(id: id)
        }

        switch activeSheet {
        case let .preEncodeConfirm(c):
            if !(await assetStillExists(c.id)) { activeSheet = nil }
        case let .trim(t):
            if !(await assetStillExists(t.id)) { activeSheet = nil }
        case let .verification(receipt, _, _):
            let origExists = await assetStillExists(receipt.originalAssetID)
            let savedExists = await assetStillExists(receipt.savedAssetID)
            if !origExists || !savedExists {
                activeSheet = nil
                recordUserError("Photos library changed while verification was open. Original was kept untouched.")
            }
        case let .preview(_, _, _, _, _, _, _, _, _, _, _, _, receipt?):
            let origExists = await assetStillExists(receipt.originalAssetID)
            let savedExists = await assetStillExists(receipt.savedAssetID)
            if !origExists || !savedExists {
                activeSheet = nil
                recordUserError("Photos library changed while verification was open. Original was kept untouched.")
            }
        case let .defectiveCopy(savedID, origID, _):
            let origExists = await assetStillExists(origID)
            let savedExists = await assetStillExists(savedID)
            if !origExists || !savedExists { activeSheet = nil }
        default: break
        }
    }

    func pruneStaleDuplicateDependencies() {
        for dupID in Array(bulkDuplicateKeeperByID.keys) where triageModel.decisions[dupID] != .queueForRecentlyDeleted {
            bulkDuplicateKeeperByID.removeValue(forKey: dupID)
        }
    }

    func touchThumbnailLRU(_ id: String) {
        if let idx = thumbnailOrder.firstIndex(of: id) { thumbnailOrder.remove(at: idx) }
        thumbnailOrder.append(id)
    }

    func storeThumbnailLRU(assetID: String, data: Data) {
        if thumbnailCache[assetID] == nil, thumbnailCache.count >= Self.maxThumbnails, !thumbnailOrder.isEmpty {
            thumbnailCache.removeValue(forKey: thumbnailOrder.removeFirst())
        }
        thumbnailCache[assetID] = data
        touchThumbnailLRU(assetID)
    }

    func expectedMetadata(
        for job: CompressionJobSpec,
        videoOverride: VideoAssetItem? = nil,
        photoOverride: PhotoAssetItem? = nil
    ) -> (fav: Bool, albums: [String], hdr: Bool, hdrTransfer: String?) {
        if job.source.sourceRevisionFingerprint != nil {
            let hdr = job.source.kind == .video && job.source.isHDR && job.codec == .hevc
            return (job.source.isFavorite, job.source.userAlbumIDs, hdr, hdr ? job.source.hdrTransferFunction : nil)
        }
        if job.source.kind == .video, let v = videoOverride ?? videos.first(where: { $0.id == job.originalAssetID }) {
            let hdr = v.isHDR && job.codec == .hevc
            return (v.isFavorite || job.source.isFavorite, v.userAlbumIDs.isEmpty ? job.source.userAlbumIDs : v.userAlbumIDs, hdr, hdr ? (v.hdrTransferFunction ?? job.source.hdrTransferFunction) : nil)
        }
        if job.source.kind == .photo, let p = photoOverride ?? photos.first(where: { $0.id == job.originalAssetID }) {
            return (p.isFavorite || job.source.isFavorite, p.userAlbumIDs.isEmpty ? job.source.userAlbumIDs : p.userAlbumIDs, false, nil)
        }
        let hdr = job.source.kind == .video && job.source.isHDR && job.codec == .hevc
        return (job.source.isFavorite, job.source.userAlbumIDs, hdr, hdr ? job.source.hdrTransferFunction : nil)
    }

    func effectiveVerificationSource(
        for job: CompressionJobSpec,
        meta: (fav: Bool, albums: [String], hdr: Bool, hdrTransfer: String?)
    ) -> SourceMediaDescriptor {
        let src = job.source
        return SourceMediaDescriptor(
            assetID: src.assetID,
            kind: src.kind,
            originalBytes: src.originalBytes,
            durationSeconds: src.durationSeconds,
            videoTrackCount: src.videoTrackCount,
            audioTrackCount: src.audioTrackCount,
            creationDate: src.creationDate,
            location: src.location,
            caption: src.caption,
            modificationDate: src.modificationDate,
            pixelWidth: src.pixelWidth,
            pixelHeight: src.pixelHeight,
            sourceRevisionFingerprint: src.sourceRevisionFingerprint,
            isFavorite: meta.fav,
            userAlbumIDs: meta.albums,
            isHDR: src.isHDR,
            hdrTransferFunction: meta.hdrTransfer ?? src.hdrTransferFunction
        )
    }

    func fetchInspection(
        for job: CompressionJobSpec,
        savedID: String,
        metaOverride: (fav: Bool, albums: [String], hdr: Bool, hdrTransfer: String?)? = nil
    ) async -> SavedAssetInspection? {
        let m = metaOverride ?? expectedMetadata(for: job)
        return await photoLibrary.fetchSavedAssetInspection(
            assetID: savedID, kind: job.source.kind,
            expectedFavorite: m.fav, expectedAlbumIDs: m.albums,
            expectedHDR: m.hdr, expectedHDRTransfer: m.hdrTransfer
        )
    }

    func loadComparisonURLs(originalID: String, savedID: String, kind: MediaKind) async -> (original: URL?, saved: URL?) {
        guard !isDemoMode else { return (nil, nil) }
        if kind == .video {
            return (
                try? await photoLibrary.resolveLocalVideoURL(assetID: originalID, allowNetwork: false),
                try? await photoLibrary.resolveLocalVideoURL(assetID: savedID, allowNetwork: false)
            )
        }
        return (
            AppSystemHelpers.writeTempCompareData(try? await photoLibrary.resolveLocalImageData(assetID: originalID, allowNetwork: false)),
            AppSystemHelpers.writeTempCompareData(try? await photoLibrary.resolveLocalImageData(assetID: savedID, allowNetwork: false))
        )
    }

    func verificationDetails(for receipt: VerifiedSaveReceipt, inspection: SavedAssetInspection) -> VerificationDisplayDetails {
        let job = queue.items[receipt.originalAssetID]?.job
        let m = job.map { expectedMetadata(for: $0) } ?? (fav: false, albums: [], hdr: false, hdrTransfer: nil)
        return AppSystemHelpers.verificationDetails(
            for: receipt, inspection: inspection, job: job,
            expectedFavorite: m.fav, expectedAlbums: m.albums, expectedHDR: m.hdr,
            fallbackPreset: workflowPresets.saveAndFreeSpacePreset, captionOSAvailable: isCaptionVerificationAvailable
        )
    }

    func finishDecisionCleanup(for id: String, attemptID: UUID? = nil) {
        do {
            try SafetyGuards.persistQueueThenRetireJournal(
                queue: queue,
                queueStore: queueStore,
                journal: placeholderJournal,
                originalAssetID: id,
                attemptID: attemptID
            )
            if attemptID != nil {
                journalPlaceholders.removeValue(forKey: id)
            }
            nonDurableSavedIDs.removeAll()
        } catch {
            recordUserError(
                "Failed to save queue state: \(error.localizedDescription)",
                technicalDetails: ["queuePersistenceFailed", SafetyGuards.diagnosticSummary(for: error)]
            )
        }
        refreshRecoveryItems()
    }

    func failJob(_ id: String, _ message: String, diagnostic: String, attemptID: UUID? = nil) {
        let attemptToRetire = attemptID ?? queue.items[id]?.activeAttemptID
        let didTransition = (try? queue.markSaveFailed(for: id, reason: message)) != nil
        guard didTransition else {
            recordUserError(message, technicalDetails: [diagnostic], retryTarget: .none)
            return
        }
        let scopedTarget: ErrorBannerRetryTarget = id.isEmpty ? .none : .batchQueue(itemIDs: [id])
        do {
            try SafetyGuards.persistQueueThenRetireJournal(
                queue: queue,
                queueStore: queueStore,
                journal: placeholderJournal,
                originalAssetID: id,
                attemptID: attemptToRetire
            )
            if attemptToRetire != nil {
                journalPlaceholders.removeValue(forKey: id)
            }
            nonDurableSavedIDs.removeAll()
        } catch {
            recordUserError(
                "Failed to save queue state: \(error.localizedDescription)",
                technicalDetails: ["queuePersistenceFailed", SafetyGuards.diagnosticSummary(for: error)],
                retryTarget: scopedTarget
            )
            refreshRecoveryItems()
            return
        }
        refreshRecoveryItems()
        recordUserError(message, technicalDetails: [diagnostic], retryTarget: scopedTarget)
    }

    func refreshRecoveryItems() {
        recoveryItems = queue.orderedItems.filter {
            switch $0.state {
            case .interruptedBetweenSaveAndDelete, .interruptedDuringSave: true
            default: false
            }
        }
    }

    func persistQueue() {
        do {
            try queueStore.save(queue)
            nonDurableSavedIDs.removeAll()
        } catch {
            recordUserError(
                "Failed to save queue state: \(error.localizedDescription)",
                technicalDetails: ["queuePersistenceFailed", SafetyGuards.diagnosticSummary(for: error)]
            )
        }
    }

    func persistQueueOrThrow() throws { try queueStore.save(queue) }

    func persistLedger() {
        do {
            try ledgerStore.save(ledger)
        } catch {
            recordUserError(
                "Failed to save savings ledger: \(error.localizedDescription)",
                technicalDetails: ["ledgerPersistenceFailed", SafetyGuards.diagnosticSummary(for: error)]
            )
        }
    }

    func rebuildTriageModel(from items: [PhotoAssetItem]) {
        let excluded = activeOrUnresolvedQueueIDs
        let triageItems = items.filter { !excluded.contains($0.id) }.map {
            TriageItem(id: $0.id, monthKey: $0.monthKey, byteSize: $0.knownByteSize, isScreenshot: $0.isScreenshot)
        }
        let validIDs = Set(triageItems.map(\.id))
        triageModel = SwipeTriageModel(items: triageItems, decisions: triageModel.decisions.filter { validIDs.contains($0.key) })
    }

    func confirmEmptiedRecentlyDeleted() {
        guard ledger.pendingBytes > 0 else { return }
        ledger.movePendingToConfirmed(ledger.pendingBytes)
        if !isDemoMode { persistLedger() }
    }

    func requestReviewIfEligible(verifiedSavedBytes: Int64, hadErrorOrCancel: Bool) async {
        #if DEBUG
        return
        #else
        guard AppSystemHelpers.foregroundActiveWindowScene() != nil else { return }
        let isProduction: Bool
        if let txResult = try? await AppTransaction.shared, case let .verified(tx) = txResult, tx.environment == .production {
            isProduction = true
        } else {
            isProduction = false
        }
        let isProvisioned = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
        let ctx = ReviewPromptContext(
            isDebugBuild: false,
            isTestFlightOrProvisioned: isProvisioned || !isProduction,
            hasPromptedBefore: defaults.bool(forKey: Self.reviewKey),
            hadErrorOrCancellation: hadErrorOrCancel,
            verifiedSavedBytes: verifiedSavedBytes
        )
        guard ReviewPromptPolicy.evaluate(ctx) == .requestReview else { return }
        // Recheck foreground active scene AFTER awaiting StoreKit so backgrounding never consumes the one-shot review key.
        guard let activeScene = AppSystemHelpers.foregroundActiveWindowScene() else { return }
        AppStore.requestReview(in: activeScene)
        defaults.set(true, forKey: Self.reviewKey)
        #endif
    }

    func videoDisplayTitle(_ v: VideoAssetItem) -> String {
        v.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? "Video Clip"
    }

    func photoDisplayTitle(_ p: PhotoAssetItem) -> String {
        p.creationDate?.formatted(date: .abbreviated, time: .shortened) ?? (p.isScreenshot ? "Screenshot" : "Photo")
    }

    func endBackgroundTaskIfNeeded() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }
}
