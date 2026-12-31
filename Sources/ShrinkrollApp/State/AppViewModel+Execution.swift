import Foundation
import Photos
import ShrinkrollCore
import SwiftUI
import UIKit

@MainActor
extension AppViewModel {
    func launchAttempt(
        assetID: String,
        intent: VideoCompressionIntent = .saveAndFreeSpace,
        estBytes: Int64,
        status: String,
        idleDisabled: Bool,
        freeSpaceFailureShareContext: InterruptedShareCopyContext? = nil,
        work: @escaping @MainActor (UUID) async -> Void
    ) {
        guard !isEncoding else { return }
        discardReadyShareCopy(resetIncludeLocation: intent != .shareCopy)
        #if DEBUG
        if isDemoMode {
            if intent == .shareCopy {
                let preset = workflowPresets.shareCopyPreset
                let codec = defaultCodec
                let includeLoc = shareCopyIncludeLocation
                let title = videos.first(where: { $0.id == assetID }).map(videoDisplayTitle) ?? "Coastal Trail 4K HDR"
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let item = try? await DemoFixtures.makeVerifiedDemoShareCopyItem(
                        assetID: assetID,
                        title: title,
                        preset: preset,
                        codec: codec,
                        includeLocation: includeLoc
                    ) {
                        self.presentVerifiedShareCopy(item)
                    }
                }
            } else {
                activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable)
            }
            return
        }
        #endif
        if let err = AppSystemHelpers.freeSpaceError(estimatedOutputBytes: estBytes) {
            if let shareCtx = freeSpaceFailureShareContext {
                inFlightShareCopy = nil
                retryableShareCopyFailure = shareCtx
                recordUserError(
                    err,
                    technicalDetails: ["FreeSpaceGuard.insufficient(estimatedOutputBytes: \(estBytes))"],
                    retryTarget: .shareCopy(videoID: shareCtx.assetID)
                )
            } else {
                recordUserError(
                    err,
                    technicalDetails: ["FreeSpaceGuard.insufficient(estimatedOutputBytes: \(estBytes))"]
                )
            }
            return
        }
        let aid = UUID(); activeAttemptID = aid; activeEncodingAssetID = assetID; isEncoding = true; activeProgress = 0; activeStatusMessage = status
        if idleDisabled { UIApplication.shared.isIdleTimerDisabled = true }; activeEncodeTask = Task { @MainActor in await work(aid) }
    }

    func startShareCopyCompression(
        assetID: String,
        title: String,
        preset: CompressionPreset,
        codec: VideoCodec,
        includeLocation: Bool,
        trimRange: TrimRange?,
        allowNetwork: Bool,
        confirmedWarnings: Set<MediaWarning>,
        preloadedVideo: VideoAssetItem?,
        resolvedLocalURL: URL?,
        resolvedSourceFingerprint: String?,
        reviewedRevisionFingerprint: String?
    ) {
        let normalizedPreset = VideoCompressionIntent.shareCopy.normalizedPreset(preset)
        let preloaded = preloadedVideo ?? videos.first(where: { $0.id == assetID })
        let shareContext = InterruptedShareCopyContext(
            assetID: assetID,
            title: title,
            preset: normalizedPreset,
            codec: codec,
            includeLocation: includeLocation,
            trimRange: trimRange,
            confirmedWarnings: confirmedWarnings,
            preloadedVideo: preloaded
        )
        interruptedShareCopy = nil
        inFlightShareCopy = shareContext
        let estBytes = normalizedPreset.targetCapBytes ?? 10_000_000
        launchAttempt(
            assetID: assetID,
            intent: .shareCopy,
            estBytes: estBytes,
            status: "Preparing Share Copy…",
            idleDisabled: true,
            freeSpaceFailureShareContext: shareContext
        ) { [weak self] aid in
            await self?.runShareCopyPrepare(
                attemptID: aid,
                context: shareContext,
                allowNetwork: allowNetwork,
                preResolvedURL: resolvedLocalURL,
                resolvedSourceFingerprint: resolvedSourceFingerprint,
                reviewedRevisionFingerprint: reviewedRevisionFingerprint
            )
        }
        if !isEncoding {
            inFlightShareCopy = nil
        }
    }

    func startVideoCompression(
        assetID: String, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool,
        trimRange: TrimRange?, allowNetwork: Bool, confirmedWarnings: Set<MediaWarning>,
        preloadedVideo: VideoAssetItem? = nil,
        resolvedLocalURL: URL?, resolvedSourceFingerprint: String? = nil,
        reviewedRevisionFingerprint: String? = nil,
        resumedQueueAssetID: String? = nil
    ) {
        let preloaded = preloadedVideo ?? videos.first(where: { $0.id == assetID })
        let knownBytes = preloaded?.knownByteSize ?? queue.items[assetID]?.job.source.originalBytes
        launchAttempt(assetID: assetID, estBytes: preset.targetCapBytes ?? max(5_000_000, (knownBytes ?? 100_000_000) / 3), status: "Preparing video…", idleDisabled: true) { [weak self] aid in
            await self?.runVideoPrepare(
                attemptID: aid, assetID: assetID, preloadedVideo: preloaded,
                preset: preset, codec: codec, preserveGPS: preserveGPS,
                trimRange: trimRange, allowNetwork: allowNetwork,
                confirmedWarnings: confirmedWarnings,
                preResolvedURL: resolvedLocalURL,
                resolvedSourceFingerprint: resolvedSourceFingerprint,
                reviewedRevisionFingerprint: reviewedRevisionFingerprint,
                resumedQueueAssetID: resumedQueueAssetID
            )
        }
    }

    func startPhotoCompression(
        assetID: String, preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool,
        allowNetwork: Bool,
        confirmedWarnings: Set<MediaWarning> = [],
        reviewedRevisionFingerprint: String? = nil,
        resumedQueueAssetID: String? = nil
    ) {
        let preloaded = photos.first(where: { $0.id == assetID })
        let knownBytes = preloaded?.knownByteSize ?? queue.items[assetID]?.job.source.originalBytes
        launchAttempt(assetID: assetID, estBytes: max(500_000, (knownBytes ?? 4_000_000) / 3), status: "Preparing photo…", idleDisabled: false) { [weak self] aid in
            await self?.runPhotoPrepare(
                attemptID: aid, assetID: assetID, preloadedPhoto: preloaded,
                preset: preset, codec: codec, preserveGPS: preserveGPS,
                allowNetwork: allowNetwork,
                confirmedWarnings: confirmedWarnings,
                reviewedRevisionFingerprint: reviewedRevisionFingerprint,
                resumedQueueAssetID: resumedQueueAssetID
            )
        }
    }

    func startNextQueuedJobIfIdle() {
        guard !isEncoding, let next = queue.orderedItems.first(where: { $0.state == .queued }) else { return }
        launchAttempt(assetID: next.id, estBytes: next.job.expectation.targetCapBytes ?? max(5_000_000, next.job.source.originalBytes / 3), status: "Resuming queued item…", idleDisabled: next.job.source.kind == .video) { [weak self] aid in
            await self?.runQueuedRecord(attemptID: aid, record: next)
        }
    }

    func finishAttemptIfCurrent(_ aid: UUID) {
        guard activeAttemptID == aid else { return }
        activeAttemptID = nil; activeImageRequestID = nil; activeEncodeTask = nil
        inFlightShareCopy = nil
        if !isCancelling { activeEncodingAssetID = nil; isEncoding = false; UIApplication.shared.isIdleTimerDisabled = false }
    }

    func isCurrent(_ aid: UUID) -> Bool { activeAttemptID == aid && !Task.isCancelled }

    func routeExistingQueueRecordIfActive(assetID: String) -> Bool {
        if unpairedJournalEntries.contains(where: { $0.originalAssetID == assetID }) {
            recordUserError("An earlier compressed copy for this item has an unresolved recovery record. Check Photos and reconcile the saved copy before compressing it again.")
            return true
        }
        guard let record = queue.items[assetID] else { return false }
        switch record.state {
        case .readyForDeletePrompt, .verificationFailed:
            Task { await openPendingDecision(record) }; return true
        case .interruptedDuringSave, .interruptedBetweenSaveAndDelete:
            openRecoverySheet(); return true
        case .interruptedForRestart:
            try? queue.restartInterrupted(for: assetID); persistQueue(); startNextQueuedJobIfIdle(); return true
        case .queued, .encoding, .savingToPhotos, .verifyingSavedAsset:
            recordUserError("This item already has an active or pending compression job.")
            return true
        case .idle, .scanning, .completed, .deleteDeclined, .saveFailed:
            return false
        }
    }

    func resolveVideo(id: String, allowNetwork: Bool, expectedFingerprint: String? = nil, attemptID: UUID) async throws -> URL {
        try await photoLibrary.resolveLocalVideoURL(assetID: id, allowNetwork: allowNetwork, expectedFingerprint: expectedFingerprint) { [weak self] rid in
            Task { @MainActor in if self?.activeAttemptID == attemptID { self?.activeImageRequestID = rid } }
        }
    }

    func resolveVideoWithRevision(id: String, allowNetwork: Bool, expectedFingerprint: String? = nil, attemptID: UUID) async throws -> (url: URL, revisionFingerprint: String) {
        try await photoLibrary.resolveLocalVideoURLWithRevision(assetID: id, allowNetwork: allowNetwork, expectedFingerprint: expectedFingerprint) { [weak self] rid in
            Task { @MainActor in if self?.activeAttemptID == attemptID { self?.activeImageRequestID = rid } }
        }
    }

    func resolveImage(id: String, allowNetwork: Bool, expectedFingerprint: String? = nil, attemptID: UUID) async throws -> Data {
        try await photoLibrary.resolveLocalImageData(assetID: id, allowNetwork: allowNetwork, expectedFingerprint: expectedFingerprint) { [weak self] rid in
            Task { @MainActor in if self?.activeAttemptID == attemptID { self?.activeImageRequestID = rid } }
        }
    }

    func enqueueChecked(_ job: CompressionJobSpec, replacingPausedID: String? = nil) -> QueueItemRecord? {
        let enq = SafetyGuards.enqueueReplacingPausedIfNeeded(
            queue: &queue,
            job: job,
            replacingPausedID: replacingPausedID
        )
        guard (enq == .enqueued || enq == .reEnqueued), let rec = queue.items[job.originalAssetID] else {
            recordUserError(
                enq == .ignoredAlreadyInFlight
                    ? "This item already has an active or pending compression job."
                    : "Invalid compression job specification.",
                technicalDetails: [enq == .ignoredAlreadyInFlight ? "ignoredAlreadyInFlight" : "rejectedInvalidJob"]
            )
            return nil
        }
        persistQueue(); return rec
    }

    func cancelInFlightWork(status: String, endBgTask: Bool) {
        guard !isCancelling else { if endBgTask { endBackgroundTaskIfNeeded() }; return }
        let activeID = activeEncodingAssetID, reqID = activeImageRequestID
        let taskToAwait = activeEncodeTask
        isCancelling = true
        taskToAwait?.cancel(); activeEncodeTask = nil; activeAttemptID = nil; activeImageRequestID = nil; activeStatusMessage = status
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let reqID { await self.photoLibrary.cancelImageRequest(reqID) }
            await self.videoEngine.cancelCurrentAndWait()
            if let taskToAwait { await taskToAwait.value }
            if let activeID, let state = self.queue.items[activeID]?.state {
                switch state {
                case .encoding:
                    try? self.queue.transition(activeID, to: .interruptedForRestart)
                    self.persistQueue()
                    self.refreshRecoveryItems()
                case let .savingToPhotos(pid):
                    try? self.queue.transition(activeID, to: .interruptedDuringSave(placeholderAssetID: pid))
                    self.persistQueue()
                    self.refreshRecoveryItems()
                default:
                    break
                }
            }
            self.isCancelling = false; self.isEncoding = false; self.activeEncodingAssetID = nil; UIApplication.shared.isIdleTimerDisabled = false
            if endBgTask { self.endBackgroundTaskIfNeeded() }
        }
    }

    func runVideoPrepare(
        attemptID: UUID, assetID: String, preloadedVideo: VideoAssetItem?,
        preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool,
        trimRange: TrimRange?, allowNetwork: Bool, confirmedWarnings: Set<MediaWarning>,
        preResolvedURL: URL?, resolvedSourceFingerprint: String?,
        reviewedRevisionFingerprint: String?, resumedQueueAssetID: String?
    ) async {
        defer { finishAttemptIfCurrent(attemptID) }
        let video: VideoAssetItem
        if let loaded = preloadedVideo ?? videos.first(where: { $0.id == assetID }) {
            if preResolvedURL == nil {
                let liveFP = await photoLibrary.currentRevisionFingerprint(assetID: loaded.id)
                guard isCurrent(attemptID) else { return }
                guard let liveFP else {
                    recordUserError("The selected video is no longer available in Photos.", technicalDetails: ["assetNotFound"])
                    return
                }
                if liveFP != loaded.sourceRevisionFingerprint {
                    guard let refreshed = await photoLibrary.fetchVideoItem(assetID: assetID) else {
                        guard isCurrent(attemptID) else { return }
                        recordUserError("The selected video is no longer available in Photos.", technicalDetails: ["assetNotFound"])
                        return
                    }
                    guard isCurrent(attemptID) else { return }
                    video = refreshed
                } else {
                    video = loaded
                }
            } else {
                video = loaded
            }
        } else if let fetched = await photoLibrary.fetchVideoItem(assetID: assetID) {
            guard isCurrent(attemptID) else { return }
            video = fetched
        } else {
            guard isCurrent(attemptID) else { return }
            recordUserError("The selected video is no longer available in Photos.", technicalDetails: ["assetNotFound"])
            return
        }

        do {
            if preResolvedURL != nil {
                let liveFingerprint = await photoLibrary.currentRevisionFingerprint(assetID: video.id)
                guard isCurrent(attemptID) else { return }
                guard SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: resolvedSourceFingerprint,
                    currentFingerprint: liveFingerprint
                ), SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: resolvedSourceFingerprint,
                    currentFingerprint: video.sourceRevisionFingerprint
                ) else {
                    recordUserError(
                        "Video changed in Photos while waiting for confirmation. Please try again.",
                        technicalDetails: ["revisionDriftBeforeVideoPrepare"]
                    )
                    return
                }
            }

            var liveDescriptor = video.descriptor
            liveDescriptor.isOnCellular = isOnCellular
            switch SafetyGuards.evaluatePostConfirmationEligibility(
                descriptor: liveDescriptor,
                codec: codec,
                allowNetwork: allowNetwork,
                confirmedWarnings: confirmedWarnings,
                reviewedRevisionFingerprint: reviewedRevisionFingerprint,
                currentRevisionFingerprint: video.sourceRevisionFingerprint
            ) {
            case .proceed:
                break
            case let .ineligible(reason):
                recordUserError(reason, technicalDetails: ["ineligibleMedia"])
                return
            case let .requiresReconfirmation(warnings, revisionChanged):
                activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                    id: video.id, title: videoDisplayTitle(video), kind: .video,
                    preset: preset, codec: codec, preserveGPS: preserveGPS,
                    originalBytes: video.knownByteSize, warnings: warnings,
                    trimRange: trimRange,
                    confirmedWarnings: revisionChanged ? [] : confirmedWarnings,
                    resolvedLocalURL: nil, resolvedSourceFingerprint: nil,
                    reviewedRevisionFingerprint: video.sourceRevisionFingerprint,
                    resumedQueueAssetID: resumedQueueAssetID
                ))
                return
            }

            activeStatusMessage = allowNetwork ? "Downloading from iCloud…" : "Reading local video…"
            let sourceURL: URL
            let resolvedFP: String
            if let preResolvedURL {
                sourceURL = preResolvedURL
                resolvedFP = resolvedSourceFingerprint ?? ""
            } else {
                let resolved = try await resolveVideoWithRevision(
                    id: video.id,
                    allowNetwork: allowNetwork,
                    expectedFingerprint: video.sourceRevisionFingerprint,
                    attemptID: attemptID
                )
                sourceURL = resolved.url
                resolvedFP = resolved.revisionFingerprint
            }
            guard isCurrent(attemptID) else { return }
            var working = video
            if video.isInCloud || !video.hasVerifiedTrackCounts {
                activeStatusMessage = "Inspecting downloaded video…"
                let probeExpectedFP = preResolvedURL != nil ? (resolvedSourceFingerprint ?? "") : resolvedFP
                working = try await photoLibrary.probeResolvedVideo(
                    url: sourceURL,
                    asset: video,
                    expectedFingerprint: probeExpectedFP
                )
                guard isCurrent(attemptID) else { return }
                if let idx = videos.firstIndex(where: { $0.id == working.id }) { videos[idx] = working }
                var d = working.descriptor; d.isOnCellular = isOnCellular; let elig = MediaEligibility.evaluate(d, codec: codec)
                guard elig.canCompress else {
                    recordUserError(elig.skipReasons.first?.explanation ?? "This video cannot be compressed.", technicalDetails: ["ineligibleAfterProbe"])
                    return
                }
                let newWarnings = elig.warnings.filter { $0 != .inCloudRequiresDownload && $0 != .inCloudCellularDownload && !confirmedWarnings.contains($0) }
                if !newWarnings.isEmpty {
                    activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                        id: working.id, title: videoDisplayTitle(working), kind: .video,
                        preset: preset, codec: codec, preserveGPS: preserveGPS,
                        originalBytes: working.knownByteSize, warnings: newWarnings,
                        trimRange: trimRange, confirmedWarnings: confirmedWarnings,
                        resolvedLocalURL: sourceURL,
                        resolvedSourceFingerprint: working.sourceRevisionFingerprint,
                        reviewedRevisionFingerprint: working.sourceRevisionFingerprint,
                        resumedQueueAssetID: resumedQueueAssetID
                    )); return
                }
            } else {
                guard SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: video.sourceRevisionFingerprint,
                    currentFingerprint: resolvedFP
                ) else {
                    recordUserError(
                        "Video changed in Photos while preparing compression. Please try again.",
                        technicalDetails: ["revisionMismatchOnResolve"]
                    )
                    return
                }
            }
            switch SafetyGuards.evaluateCapRequirement(
                preset: preset,
                knownByteSize: working.knownByteSize,
                durationSeconds: working.durationSeconds,
                hasAudio: working.audioTrackCount > 0,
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
                    id: working.id, title: videoDisplayTitle(working),
                    sourceDuration: working.durationSeconds, maxDurationSeconds: maxDur,
                    targetCapBytes: target, preset: preset,
                    codec: codec, preserveGPS: preserveGPS,
                    confirmedWarnings: confirmedWarnings,
                    resolvedLocalURL: sourceURL,
                    resolvedSourceFingerprint: working.sourceRevisionFingerprint,
                    resolvedVideo: working,
                    resumedQueueAssetID: resumedQueueAssetID
                ))
                return
            }
            guard let source = working.makeSourceDescriptor() else {
                recordUserError("Could not verify source video tracks and size.", technicalDetails: ["unverifiedSourceVideoDescriptor"])
                return
            }
            guard let record = enqueueChecked(
                CompressionJobSpec(
                    preset: preset, codec: codec, source: source,
                    expectation: EncodeExpectation(trimRange: trimRange, targetCapBytes: preset.targetCapBytes, preserveGPS: preserveGPS, verifyCaption: isCaptionVerificationAvailable)
                ),
                replacingPausedID: resumedQueueAssetID
            ) else { return }
            try await executeVideoJob(attemptID: attemptID, record: record, sourceURL: sourceURL, video: working)
        } catch ShrinkrollServiceError.inCloudRequiresDownload where !allowNetwork {
            guard isCurrent(attemptID) else { return }
            cellularStatus = await photoLibrary.checkCellularStatus()
            var d = video.descriptor; d.isInCloud = true; d.isOnCellular = (cellularStatus == .cellular)
            var warnings = MediaEligibility.evaluate(d, codec: codec).warnings.filter { !confirmedWarnings.contains($0) }
            if !warnings.contains(.inCloudRequiresDownload) { warnings.append(.inCloudRequiresDownload) }
            if (cellularStatus == .cellular || cellularStatus == .unknown), !warnings.contains(.inCloudCellularDownload) { warnings.append(.inCloudCellularDownload) }
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                id: video.id, title: videoDisplayTitle(video), kind: .video,
                preset: preset, codec: codec, preserveGPS: preserveGPS,
                originalBytes: video.knownByteSize, warnings: warnings,
                trimRange: trimRange, confirmedWarnings: confirmedWarnings,
                reviewedRevisionFingerprint: video.sourceRevisionFingerprint,
                resumedQueueAssetID: resumedQueueAssetID
            ))
        } catch is CancellationError { return }
        catch {
            if isCurrent(attemptID) {
                failJob(video.id, error.localizedDescription, diagnostic: SafetyGuards.diagnosticSummary(for: error), attemptID: attemptID)
            }
        }
    }

    func runPhotoPrepare(
        attemptID: UUID, assetID: String, preloadedPhoto: PhotoAssetItem?,
        preset: CompressionPreset, codec: VideoCodec, preserveGPS: Bool,
        allowNetwork: Bool, confirmedWarnings: Set<MediaWarning>,
        reviewedRevisionFingerprint: String?, resumedQueueAssetID: String?
    ) async {
        defer { finishAttemptIfCurrent(attemptID) }
        let photo: PhotoAssetItem
        if let loaded = preloadedPhoto ?? photos.first(where: { $0.id == assetID }) {
            let liveFP = await photoLibrary.currentRevisionFingerprint(assetID: loaded.id)
            guard isCurrent(attemptID) else { return }
            guard let liveFP else {
                recordUserError("The selected photo is no longer available in Photos.", technicalDetails: ["assetNotFound"])
                return
            }
            if liveFP != loaded.sourceRevisionFingerprint {
                guard let refreshed = await photoLibrary.fetchPhotoItem(assetID: assetID) else {
                    guard isCurrent(attemptID) else { return }
                    recordUserError("The selected photo is no longer available in Photos.", technicalDetails: ["assetNotFound"])
                    return
                }
                guard isCurrent(attemptID) else { return }
                photo = refreshed
            } else {
                photo = loaded
            }
        } else if let fetched = await photoLibrary.fetchPhotoItem(assetID: assetID) {
            guard isCurrent(attemptID) else { return }
            photo = fetched
        } else {
            guard isCurrent(attemptID) else { return }
            recordUserError("The selected photo is no longer available in Photos.", technicalDetails: ["assetNotFound"])
            return
        }

        var liveDescriptor = photo.descriptor
        liveDescriptor.isOnCellular = isOnCellular
        switch SafetyGuards.evaluatePostConfirmationEligibility(
            descriptor: liveDescriptor,
            codec: codec,
            allowNetwork: allowNetwork,
            confirmedWarnings: confirmedWarnings,
            reviewedRevisionFingerprint: reviewedRevisionFingerprint,
            currentRevisionFingerprint: photo.sourceRevisionFingerprint
        ) {
        case .proceed:
            break
        case let .ineligible(reason):
            recordUserError(reason, technicalDetails: ["ineligibleMedia"])
            return
        case let .requiresReconfirmation(warnings, revisionChanged):
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                id: photo.id, title: photoDisplayTitle(photo), kind: .photo,
                preset: preset, codec: codec, preserveGPS: preserveGPS,
                originalBytes: photo.knownByteSize, warnings: warnings, trimRange: nil,
                confirmedWarnings: revisionChanged ? [] : confirmedWarnings,
                reviewedRevisionFingerprint: photo.sourceRevisionFingerprint,
                resumedQueueAssetID: resumedQueueAssetID
            ))
            return
        }

        do {
            activeStatusMessage = allowNetwork ? "Downloading photo from iCloud…" : "Reading local photo…"
            let data = try await resolveImage(
                id: photo.id,
                allowNetwork: allowNetwork,
                expectedFingerprint: photo.sourceRevisionFingerprint,
                attemptID: attemptID
            ); guard isCurrent(attemptID) else { return }
            let source = photo.makeSourceDescriptor() ?? SourceMediaDescriptor(
                assetID: photo.id, kind: .photo, originalBytes: max(1, Int64(data.count)),
                durationSeconds: nil, videoTrackCount: 0, audioTrackCount: 0,
                creationDate: PhotoLibraryActor.sanitizeDate(photo.creationDate),
                location: photo.location.flatMap { $0.isValid ? $0 : nil },
                caption: photo.caption.flatMap { $0.isEmpty ? nil : $0 },
                modificationDate: PhotoLibraryActor.sanitizeDate(photo.modificationDate),
                pixelWidth: photo.pixelWidth > 0 ? photo.pixelWidth : nil,
                pixelHeight: photo.pixelHeight > 0 ? photo.pixelHeight : nil,
                sourceRevisionFingerprint: photo.sourceRevisionFingerprint,
                isFavorite: photo.isFavorite,
                userAlbumIDs: photo.userAlbumIDs,
                isHDR: photo.descriptor.isHDR,
                hdrTransferFunction: nil
            )
            guard let record = enqueueChecked(
                CompressionJobSpec(preset: preset, codec: codec, source: source, expectation: EncodeExpectation(preserveGPS: preserveGPS, verifyCaption: isCaptionVerificationAvailable)),
                replacingPausedID: resumedQueueAssetID
            ) else { return }
            try await executePhotoJob(attemptID: attemptID, record: record, imageData: data, photo: photo)
        } catch ShrinkrollServiceError.inCloudRequiresDownload where !allowNetwork {
            guard isCurrent(attemptID) else { return }
            cellularStatus = await photoLibrary.checkCellularStatus()
            var d = photo.descriptor; d.isInCloud = true; d.isOnCellular = (cellularStatus == .cellular)
            var warnings = MediaEligibility.evaluate(d, codec: codec).warnings.filter { !confirmedWarnings.contains($0) }
            if !warnings.contains(.inCloudRequiresDownload) { warnings.append(.inCloudRequiresDownload) }
            if (cellularStatus == .cellular || cellularStatus == .unknown), !warnings.contains(.inCloudCellularDownload) { warnings.append(.inCloudCellularDownload) }
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                id: photo.id, title: photoDisplayTitle(photo), kind: .photo,
                preset: preset, codec: codec, preserveGPS: preserveGPS,
                originalBytes: photo.knownByteSize, warnings: warnings, trimRange: nil,
                confirmedWarnings: confirmedWarnings,
                reviewedRevisionFingerprint: photo.sourceRevisionFingerprint,
                resumedQueueAssetID: resumedQueueAssetID
            ))
        } catch is CancellationError { return }
        catch {
            if isCurrent(attemptID) {
                failJob(photo.id, error.localizedDescription, diagnostic: SafetyGuards.diagnosticSummary(for: error), attemptID: attemptID)
            }
        }
    }

    func runQueuedRecord(attemptID: UUID, record: QueueItemRecord) async {
        var hasMore = false; defer { finishAttemptIfCurrent(attemptID); if hasMore { startNextQueuedJobIfIdle() } }
        do {
            if record.job.source.kind == .video {
                let video: VideoAssetItem? = if let loaded = videos.first(where: { $0.id == record.id }) {
                    loaded
                } else {
                    await photoLibrary.fetchVideoItem(assetID: record.id)
                }
                guard isCurrent(attemptID) else { return }
                guard let video else {
                    failJob(record.id, "The queued video is no longer available in Photos.", diagnostic: "assetNotFound", attemptID: attemptID)
                    return
                }
                var d = video.descriptor; d.isOnCellular = isOnCellular
                let elig = MediaEligibility.evaluate(d, codec: record.job.codec)
                guard elig.canCompress else {
                    failJob(record.id, elig.skipReasons.first?.explanation ?? "This video is no longer eligible for compression.", diagnostic: "ineligibleMedia", attemptID: attemptID)
                    return
                }
                if elig.requiresConfirmationBeforeEncode {
                    try? queue.transition(record.id, to: .encoding(progress: 0))
                    try? queue.transition(record.id, to: .interruptedForRestart)
                    persistQueue()
                    activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                        id: video.id, title: videoDisplayTitle(video), kind: .video,
                        preset: record.job.preset, codec: record.job.codec,
                        preserveGPS: record.job.expectation.preserveGPS,
                        originalBytes: video.knownByteSize ?? record.job.source.originalBytes,
                        warnings: elig.warnings, trimRange: record.job.expectation.trimRange,
                        reviewedRevisionFingerprint: video.sourceRevisionFingerprint,
                        resumedQueueAssetID: record.id
                    ))
                    return
                }
                let effectiveDuration = video.durationSeconds > 0 ? video.durationSeconds : (record.job.source.durationSeconds ?? 0)
                let hasAudio = (video.hasVerifiedTrackCounts ? video.audioTrackCount : record.job.source.audioTrackCount) > 0
                switch SafetyGuards.evaluateCapRequirement(
                    preset: record.job.preset,
                    knownByteSize: video.knownByteSize ?? record.job.source.originalBytes,
                    durationSeconds: effectiveDuration,
                    hasAudio: hasAudio,
                    trimRange: record.job.expectation.trimRange
                ) {
                case .proceed:
                    break
                case .alreadyWithinCap:
                    failJob(
                        record.id,
                        "This video is already within the \(record.job.preset.displayName) cap.",
                        diagnostic: "alreadyWithinCap(preset: \(record.job.preset.rawValue))",
                        attemptID: attemptID
                    )
                    return
                case let .requiresTrim(maxDur, target):
                    try? queue.transition(record.id, to: .encoding(progress: 0))
                    try? queue.transition(record.id, to: .interruptedForRestart)
                    persistQueue()
                    activeSheet = .trim(TrimPromptContext(
                        id: video.id, title: videoDisplayTitle(video),
                        sourceDuration: effectiveDuration, maxDurationSeconds: maxDur,
                        targetCapBytes: target, preset: record.job.preset,
                        codec: record.job.codec, preserveGPS: record.job.expectation.preserveGPS,
                        resolvedSourceFingerprint: video.sourceRevisionFingerprint,
                        resolvedVideo: video,
                        resumedQueueAssetID: record.id
                    ))
                    return
                }
                let url = try await resolveVideo(
                    id: record.id, allowNetwork: false,
                    expectedFingerprint: record.job.source.sourceRevisionFingerprint,
                    attemptID: attemptID
                ); guard isCurrent(attemptID) else { return }
                try await executeVideoJob(attemptID: attemptID, record: record, sourceURL: url, video: video)
            } else {
                let photo: PhotoAssetItem? = if let loaded = photos.first(where: { $0.id == record.id }) {
                    loaded
                } else {
                    await photoLibrary.fetchPhotoItem(assetID: record.id)
                }
                guard isCurrent(attemptID) else { return }
                guard let photo else {
                    failJob(record.id, "The queued photo is no longer available in Photos.", diagnostic: "assetNotFound", attemptID: attemptID)
                    return
                }
                var d = photo.descriptor; d.isOnCellular = isOnCellular
                let elig = MediaEligibility.evaluate(d, codec: record.job.codec)
                guard elig.canCompress else {
                    failJob(record.id, elig.skipReasons.first?.explanation ?? "This photo is no longer eligible for compression.", diagnostic: "ineligibleMedia", attemptID: attemptID)
                    return
                }
                if elig.requiresConfirmationBeforeEncode {
                    try? queue.transition(record.id, to: .encoding(progress: 0))
                    try? queue.transition(record.id, to: .interruptedForRestart)
                    persistQueue()
                    activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                        id: photo.id, title: photoDisplayTitle(photo), kind: .photo,
                        preset: record.job.preset, codec: record.job.codec,
                        preserveGPS: record.job.expectation.preserveGPS,
                        originalBytes: photo.knownByteSize ?? record.job.source.originalBytes,
                        warnings: elig.warnings, trimRange: nil,
                        reviewedRevisionFingerprint: photo.sourceRevisionFingerprint,
                        resumedQueueAssetID: record.id
                    ))
                    return
                }
                let data = try await resolveImage(
                    id: record.id, allowNetwork: false,
                    expectedFingerprint: record.job.source.sourceRevisionFingerprint,
                    attemptID: attemptID
                ); guard isCurrent(attemptID) else { return }
                try await executePhotoJob(attemptID: attemptID, record: record, imageData: data, photo: photo)
            }
            let stoppedOnFailure: Bool = switch queue.items[record.id]?.state {
            case .saveFailed, .interruptedDuringSave: true
            default: false
            }
            hasMore = isCurrent(attemptID) && !stoppedOnFailure && queue.orderedItems.contains { $0.state == .queued }
        } catch ShrinkrollServiceError.inCloudRequiresDownload {
            if isCurrent(attemptID) {
                failJob(record.id, "Item is now in iCloud. Tap Compress to confirm download.", diagnostic: "ShrinkrollServiceError.inCloudRequiresDownload", attemptID: attemptID)
            }
        } catch is CancellationError { return }
        catch {
            if isCurrent(attemptID) {
                failJob(record.id, error.localizedDescription, diagnostic: SafetyGuards.diagnosticSummary(for: error), attemptID: attemptID)
            }
        }
    }

    func executeVideoJob(attemptID: UUID, record: QueueItemRecord, sourceURL: URL, video: VideoAssetItem?) async throws {
        let job = record.job; try queue.transition(record.id, to: .encoding(progress: 0)); persistQueue()
        var tempURL: URL?; var outputBytes: Int64 = 0; defer { if let url = tempURL { try? FileManager.default.removeItem(at: url) } }
        for await event in await videoEngine.compressVideo(sourceURL: sourceURL, preset: job.preset, codec: job.codec, sourceBytes: job.source.originalBytes, trimRange: job.expectation.trimRange, preserveGPS: job.expectation.preserveGPS) {
            if case let .finished(url, bytes, _) = event {
                await videoEngine.claimFinishedExport(url)
                guard isCurrent(attemptID) else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                tempURL = url
                outputBytes = bytes
                continue
            }
            guard isCurrent(attemptID) else { return }
            switch event {
            case let .progress(f): activeProgress = f; activeStatusMessage = "Encoding on device (\(Int((f * 100).rounded()))%)…"; try queue.transition(record.id, to: .encoding(progress: f))
            case .retrying: activeStatusMessage = "Refining bitrate to fit preset cap…"
            case .finished: break
            case .alreadyWithinCap:
                failJob(record.id, "This video is already within the \(job.preset.displayName) cap.", diagnostic: "alreadyWithinCap(preset: \(job.preset.rawValue))", attemptID: attemptID)
                return
            case let .notSmallerThanOriginal(a, s):
                failJob(
                    record.id,
                    "Compressed file (\(DecimalByteFormatter.format(a))) was not smaller than original (\(DecimalByteFormatter.format(s))).",
                    diagnostic: SafetyGuards.diagnosticCode(for: .notSmallerThanOriginal(outputBytes: a, originalBytes: s)),
                    attemptID: attemptID
                )
                return
            case let .exceededCap(a, c):
                failJob(
                    record.id,
                    "Encoded copy (\(DecimalByteFormatter.format(a))) exceeded \(DecimalByteFormatter.format(c)). Try trimming.",
                    diagnostic: SafetyGuards.diagnosticCode(for: .exceededTargetCap(actualBytes: a, targetCapBytes: c)),
                    attemptID: attemptID
                )
                return
            case let .insufficientSpace(r, a):
                let spaceErr = ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: r, availableBytes: a)
                failJob(record.id, spaceErr.localizedDescription, diagnostic: SafetyGuards.diagnosticSummary(for: spaceErr), attemptID: attemptID)
                return
            case .cancelled: try? queue.transition(record.id, to: .interruptedForRestart); persistQueue(); return
            case let .failed(reason, diagnosticCode):
                failJob(record.id, reason, diagnostic: diagnosticCode, attemptID: attemptID)
                return
            }
        }
        guard isCurrent(attemptID), let fileURL = tempURL, outputBytes > 0 else { return }
        let meta = expectedMetadata(for: job, videoOverride: video, photoOverride: nil)
        try await saveAndVerify(attemptID: attemptID, fileURL: fileURL, job: job, isFavorite: meta.fav, userAlbumIDs: meta.albums, expectedHDR: meta.hdr, expectedHDRTransfer: meta.hdrTransfer)
    }

    func executePhotoJob(attemptID: UUID, record: QueueItemRecord, imageData: Data, photo: PhotoAssetItem?) async throws {
        let job = record.job; try queue.transition(record.id, to: .encoding(progress: 0.3)); persistQueue()
        activeProgress = 0.3; activeStatusMessage = "Compressing photo on device…"
        var tempURL: URL?; defer { if let url = tempURL { try? FileManager.default.removeItem(at: url) } }
        let compressed = try await photoEngine.compressPhoto(imageData: imageData, targetMaxLongEdge: 2560, quality: 0.78, preserveGPS: job.expectation.preserveGPS)
        tempURL = compressed.fileURL; guard isCurrent(attemptID) else { return }
        guard compressed.outputBytes > 0, compressed.outputBytes < job.source.originalBytes else {
            failJob(
                record.id,
                "Compressed file (\(DecimalByteFormatter.format(compressed.outputBytes))) was not smaller than original (\(DecimalByteFormatter.format(job.source.originalBytes))).",
                diagnostic: SafetyGuards.diagnosticCode(for: .notSmallerThanOriginal(outputBytes: compressed.outputBytes, originalBytes: job.source.originalBytes)),
                attemptID: attemptID
            )
            return
        }
        let meta = expectedMetadata(for: job, videoOverride: nil, photoOverride: photo)
        try await saveAndVerify(attemptID: attemptID, fileURL: compressed.fileURL, job: job, isFavorite: meta.fav, userAlbumIDs: meta.albums, expectedHDR: false, expectedHDRTransfer: nil)
    }

    func saveAndVerify(attemptID: UUID, fileURL: URL, job: CompressionJobSpec, isFavorite: Bool, userAlbumIDs: [String], expectedHDR: Bool, expectedHDRTransfer: String?) async throws {
        guard isCurrent(attemptID) else { return }
        let originalID = job.originalAssetID; activeStatusMessage = "Saving verified copy to Photos…"
        try queue.setActiveAttemptID(attemptID, for: originalID)
        try queue.transition(originalID, to: .savingToPhotos(placeholderAssetID: nil)); try persistQueueOrThrow()
        let request = SaveToPhotosRequest(fileURL: fileURL, kind: job.source.kind, creationDate: job.source.creationDate, location: job.source.location, preserveGPS: job.expectation.preserveGPS, isFavorite: isFavorite, userAlbumIDs: userAlbumIDs, caption: job.source.caption)

        let saveResult: (savedAssetID: String, journalError: String?)
        do {
            saveResult = try await photoLibrary.saveToPhotos(request, attemptID: attemptID, originalAssetID: originalID, journal: placeholderJournal)
        } catch ShrinkrollServiceError.ambiguousSave(let msg) {
            try? queue.transition(originalID, to: .interruptedDuringSave(placeholderAssetID: nil))
            persistQueue()
            refreshRecoveryItems()
            recordUserError(msg, technicalDetails: ["ShrinkrollServiceError.ambiguousSave"])
            return
        } catch {
            // Reconcile out of `.savingToPhotos` even if this attempt was cancelled during import.
            let reason: String
            if case ShrinkrollServiceError.userCancelled = error {
                reason = "Saving to Photos was cancelled."
            } else {
                reason = error.localizedDescription
            }
            let didMarkFailed = (try? queue.markSaveFailed(for: originalID, reason: reason)) != nil
            let scopedTarget: ErrorBannerRetryTarget = (didMarkFailed && !originalID.isEmpty)
                ? .batchQueue(itemIDs: [originalID])
                : .none
            do {
                try SafetyGuards.persistQueueThenRetireJournal(
                    queue: queue,
                    queueStore: queueStore,
                    journal: placeholderJournal,
                    originalAssetID: originalID,
                    attemptID: attemptID
                )
                journalPlaceholders.removeValue(forKey: originalID)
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
            if isCurrent(attemptID) {
                recordUserError(
                    reason,
                    technicalDetails: [SafetyGuards.diagnosticSummary(for: error)],
                    retryTarget: scopedTarget
                )
            }
            return
        }

        let savedAssetID = saveResult.savedAssetID
        try queue.transition(originalID, to: .verifyingSavedAsset(savedAssetID: savedAssetID))
        let persistedAfterSave: Bool
        do {
            try persistQueueOrThrow()
            persistedAfterSave = true
        } catch {
            persistedAfterSave = false
            recordUserError(
                "Failed to save queue state: \(error.localizedDescription)",
                technicalDetails: ["queuePersistenceFailed", SafetyGuards.diagnosticSummary(for: error)]
            )
        }
        if saveResult.journalError != nil && !persistedAfterSave {
            nonDurableSavedIDs.insert(savedAssetID)
            recordUserError(
                "Could not persist saved-copy recovery record. Original deletion is blocked until queue state saves cleanly.",
                technicalDetails: ["journalAndQueuePersistenceFailed"]
            )
        } else if let journalError = saveResult.journalError {
            recordUserError(journalError, technicalDetails: ["placeholderJournalWriteFailed"])
        }

        // If cancelled during Photos commit, do NOT run verification in the cancelled task; park cleanly for independent recovery.
        guard isCurrent(attemptID) else {
            try? queue.transition(originalID, to: .interruptedBetweenSaveAndDelete(savedAssetID: savedAssetID, originalAssetID: originalID, receipt: nil))
            persistQueue(); refreshRecoveryItems()
            return
        }

        activeStatusMessage = "Verifying saved copy…"
        let gen = libraryLoadGeneration
        let inspection = await photoLibrary.fetchSavedAssetInspection(
            assetID: savedAssetID, kind: job.source.kind,
            expectedFavorite: isFavorite, expectedAlbumIDs: userAlbumIDs,
            expectedHDR: expectedHDR, expectedHDRTransfer: expectedHDRTransfer
        )

        // If cancelled while inspecting the saved copy, never feed a cancelled/nil inspection to verifyAndAdvance.
        guard isCurrent(attemptID) else {
            try? queue.transition(originalID, to: .interruptedBetweenSaveAndDelete(savedAssetID: savedAssetID, originalAssetID: originalID, receipt: nil))
            persistQueue(); refreshRecoveryItems()
            return
        }

        let outcome = try queue.verifyAndAdvance(
            for: originalID,
            saved: inspection?.descriptor,
            effectiveFavorite: isFavorite,
            effectiveUserAlbumIDs: userAlbumIDs
        )
        do {
            try persistQueueOrThrow()
            nonDurableSavedIDs.remove(savedAssetID)
        } catch {
            if saveResult.journalError != nil {
                nonDurableSavedIDs.insert(savedAssetID)
            }
            recordUserError(
                "Failed to save queue state: \(error.localizedDescription)",
                technicalDetails: ["queuePersistenceFailed", SafetyGuards.diagnosticSummary(for: error)]
            )
        }
        refreshRecoveryItems()
        switch outcome {
        case let .passed(receipt):
            if let inspection {
                let origExists = await photoLibrary.assetExists(id: originalID)
                let savedExists = await photoLibrary.assetExists(id: receipt.savedAssetID)
                guard SafetyGuards.canPublishInspection(
                    capturedGeneration: gen,
                    currentGeneration: libraryLoadGeneration,
                    originalExists: origExists,
                    savedExists: savedExists
                ) else { return }
                lastInspectionBySavedID[receipt.savedAssetID] = inspection
                lastInspectionGenerationBySavedID[receipt.savedAssetID] = gen
                if isCurrent(attemptID) {
                    activeProgress = 1.0; activeStatusMessage = nil
                    if activeSheet == nil { activeSheet = .verification(receipt: receipt, inspection: inspection, capturedGeneration: gen) }
                }
            }
        case let .failed(reasons):
            if isCurrent(attemptID) { activeStatusMessage = nil; activeSheet = .defectiveCopy(savedAssetID: savedAssetID, originalAssetID: originalID, reasons: reasons) }
        }
    }

    func runShareCopyPrepare(
        attemptID: UUID,
        context: InterruptedShareCopyContext,
        allowNetwork: Bool,
        preResolvedURL: URL?,
        resolvedSourceFingerprint: String?,
        reviewedRevisionFingerprint: String?
    ) async {
        defer { finishAttemptIfCurrent(attemptID) }
        guard let targetCapBytes = context.preset.targetCapBytes else {
            failShareCopy(context, "Share Copy supports Chat 10 MB and Email 25 MB caps only.", diagnostics: ["invalidShareCopyPreset(\(context.preset.rawValue))"])
            return
        }

        let video: VideoAssetItem
        if let loaded = context.preloadedVideo ?? videos.first(where: { $0.id == context.assetID }) {
            if preResolvedURL == nil {
                let liveFP = await photoLibrary.currentRevisionFingerprint(assetID: loaded.id)
                guard isCurrent(attemptID) else { return }
                guard let liveFP else {
                    failShareCopy(context, "The selected video is no longer available in Photos.", diagnostics: ["assetNotFound"])
                    return
                }
                if liveFP != loaded.sourceRevisionFingerprint {
                    guard let refreshed = await photoLibrary.fetchVideoItem(assetID: context.assetID) else {
                        guard isCurrent(attemptID) else { return }
                        failShareCopy(context, "The selected video is no longer available in Photos.", diagnostics: ["assetNotFound"])
                        return
                    }
                    guard isCurrent(attemptID) else { return }
                    video = refreshed
                } else {
                    video = loaded
                }
            } else {
                video = loaded
            }
        } else if let fetched = await photoLibrary.fetchVideoItem(assetID: context.assetID) {
            guard isCurrent(attemptID) else { return }
            video = fetched
        } else {
            guard isCurrent(attemptID) else { return }
            failShareCopy(context, "The selected video is no longer available in Photos.", diagnostics: ["assetNotFound"])
            return
        }

        do {
            if preResolvedURL != nil {
                let liveFingerprint = await photoLibrary.currentRevisionFingerprint(assetID: video.id)
                guard isCurrent(attemptID) else { return }
                guard SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: resolvedSourceFingerprint,
                    currentFingerprint: liveFingerprint
                ), SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: resolvedSourceFingerprint,
                    currentFingerprint: video.sourceRevisionFingerprint
                ) else {
                    failShareCopy(context, "Video changed in Photos while waiting for confirmation. Please try again.", diagnostics: ["revisionDriftBeforeShareCopy"])
                    return
                }
            }

            var liveDescriptor = video.descriptor
            liveDescriptor.isOnCellular = isOnCellular
            let eligibility = MediaEligibility.evaluate(liveDescriptor, codec: context.codec)
            guard eligibility.canCompress else {
                failShareCopy(context, eligibility.skipReasons.first?.explanation ?? "This video cannot be compressed.", diagnostics: ["ineligibleMedia"])
                return
            }
            let shareWarnings = eligibility.warnings.filter { warning in
                if warning == .editedOriginalWillBeReplaced || warning == .rawPlusJpegPair { return false }
                if allowNetwork,
                   (warning == .inCloudRequiresDownload || warning == .inCloudCellularDownload),
                   context.confirmedWarnings.contains(warning)
                {
                    return false
                }
                return !context.confirmedWarnings.contains(warning)
            }
            let revisionChanged = reviewedRevisionFingerprint.map { !$0.isEmpty && $0 != video.sourceRevisionFingerprint } ?? false
            if revisionChanged || !shareWarnings.isEmpty {
                inFlightShareCopy = nil
                activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                    id: video.id, title: videoDisplayTitle(video), kind: .video,
                    intent: .shareCopy,
                    preset: context.preset, codec: context.codec, preserveGPS: context.includeLocation,
                    originalBytes: video.knownByteSize,
                    warnings: shareWarnings.isEmpty ? eligibility.warnings.filter { $0 != .editedOriginalWillBeReplaced && $0 != .rawPlusJpegPair } : shareWarnings,
                    trimRange: context.trimRange,
                    confirmedWarnings: revisionChanged ? [] : context.confirmedWarnings,
                    resolvedLocalURL: nil, resolvedSourceFingerprint: nil,
                    reviewedRevisionFingerprint: video.sourceRevisionFingerprint
                ))
                return
            }

            activeStatusMessage = allowNetwork ? "Downloading from iCloud…" : "Reading local video…"
            let sourceURL: URL
            let resolvedFP: String
            if let preResolvedURL {
                sourceURL = preResolvedURL
                resolvedFP = resolvedSourceFingerprint ?? ""
            } else {
                let resolved = try await resolveVideoWithRevision(
                    id: video.id,
                    allowNetwork: allowNetwork,
                    expectedFingerprint: video.sourceRevisionFingerprint,
                    attemptID: attemptID
                )
                sourceURL = resolved.url
                resolvedFP = resolved.revisionFingerprint
            }
            guard isCurrent(attemptID) else { return }

            var working = video
            if video.isInCloud || !video.hasVerifiedTrackCounts {
                activeStatusMessage = "Inspecting downloaded video…"
                let probeExpectedFP = preResolvedURL != nil ? (resolvedSourceFingerprint ?? "") : resolvedFP
                working = try await photoLibrary.probeResolvedVideo(
                    url: sourceURL,
                    asset: video,
                    expectedFingerprint: probeExpectedFP
                )
                guard isCurrent(attemptID) else { return }
                if let idx = videos.firstIndex(where: { $0.id == working.id }) { videos[idx] = working }
                var d = working.descriptor; d.isOnCellular = isOnCellular
                let postElig = MediaEligibility.evaluate(d, codec: context.codec)
                guard postElig.canCompress else {
                    failShareCopy(context, postElig.skipReasons.first?.explanation ?? "This video cannot be compressed.", diagnostics: ["ineligibleAfterProbe"])
                    return
                }
                let postWarnings = postElig.warnings.filter {
                    $0 != .inCloudRequiresDownload
                        && $0 != .inCloudCellularDownload
                        && $0 != .editedOriginalWillBeReplaced
                        && $0 != .rawPlusJpegPair
                        && !context.confirmedWarnings.contains($0)
                }
                if !postWarnings.isEmpty {
                    inFlightShareCopy = nil
                    activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                        id: working.id, title: videoDisplayTitle(working), kind: .video,
                        intent: .shareCopy,
                        preset: context.preset, codec: context.codec, preserveGPS: context.includeLocation,
                        originalBytes: working.knownByteSize, warnings: postWarnings,
                        trimRange: context.trimRange, confirmedWarnings: context.confirmedWarnings,
                        resolvedLocalURL: sourceURL,
                        resolvedSourceFingerprint: working.sourceRevisionFingerprint,
                        reviewedRevisionFingerprint: working.sourceRevisionFingerprint
                    ))
                    return
                }
            } else {
                guard SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: video.sourceRevisionFingerprint,
                    currentFingerprint: resolvedFP
                ) else {
                    failShareCopy(context, "Video changed in Photos while preparing Share Copy. Please try again.", diagnostics: ["revisionMismatchOnResolve"])
                    return
                }
            }

            if case let .presentTrimSheet(maxDur, target, _, exceededBytes) = SafetyGuards.evaluateShareCopyFeasibility(
                preset: context.preset,
                knownByteSize: working.knownByteSize,
                durationSeconds: working.durationSeconds,
                hasAudio: working.audioTrackCount > 0,
                trimRange: context.trimRange
            ) {
                inFlightShareCopy = nil
                activeSheet = .trim(TrimPromptContext(
                    id: working.id, title: videoDisplayTitle(working),
                    intent: .shareCopy,
                    sourceDuration: working.durationSeconds, maxDurationSeconds: maxDur,
                    targetCapBytes: target, preset: context.preset,
                    codec: context.codec, preserveGPS: context.includeLocation,
                    confirmedWarnings: context.confirmedWarnings,
                    resolvedLocalURL: sourceURL,
                    resolvedSourceFingerprint: working.sourceRevisionFingerprint,
                    resolvedVideo: working,
                    exceededActualBytes: exceededBytes
                ))
                return
            }

            let attemptedDuration = context.trimRange?.durationSeconds ?? working.durationSeconds
            var exportedTempURL: URL?
            for await event in await videoEngine.compressVideo(
                sourceURL: sourceURL,
                preset: context.preset,
                codec: context.codec,
                sourceBytes: working.knownByteSize ?? 0,
                trimRange: context.trimRange,
                preserveGPS: context.includeLocation,
                enforceSmallerThanSource: false,
                fallbackLocation: context.includeLocation ? working.location : nil,
                tempFilePrefix: "shrinkroll-share-"
            ) {
                if case let .finished(url, _, _) = event {
                    await videoEngine.claimFinishedExport(url)
                    guard isCurrent(attemptID) else {
                        try? FileManager.default.removeItem(at: url)
                        return
                    }
                    exportedTempURL = url
                    continue
                }
                guard isCurrent(attemptID) else { return }
                switch event {
                case let .progress(f):
                    activeProgress = f
                    activeStatusMessage = "Encoding Share Copy (\(Int((f * 100).rounded()))%)…"
                case .retrying:
                    activeStatusMessage = "Refining bitrate to fit \(context.preset.displayName) cap…"
                case .finished, .alreadyWithinCap, .notSmallerThanOriginal:
                    break
                case let .exceededCap(actual, cap):
                    inFlightShareCopy = nil
                    if case let .presentTrimSheet(maxDur, target, _, exceededBytes) = SafetyGuards.evaluateShareCopyExceededCap(
                        preset: context.preset,
                        sourceDurationSeconds: working.durationSeconds,
                        attemptedDurationSeconds: attemptedDuration,
                        hasAudio: working.audioTrackCount > 0,
                        actualBytes: actual,
                        targetCapBytes: cap
                    ) {
                        activeSheet = .trim(TrimPromptContext(
                            id: working.id, title: videoDisplayTitle(working),
                            intent: .shareCopy,
                            sourceDuration: working.durationSeconds, maxDurationSeconds: maxDur,
                            targetCapBytes: target, preset: context.preset,
                            codec: context.codec, preserveGPS: context.includeLocation,
                            confirmedWarnings: context.confirmedWarnings,
                            resolvedLocalURL: sourceURL,
                            resolvedSourceFingerprint: working.sourceRevisionFingerprint,
                            resolvedVideo: working,
                            exceededActualBytes: exceededBytes
                        ))
                    }
                    return
                case let .insufficientSpace(req, avail):
                    failShareCopy(
                        context,
                        ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: req, availableBytes: avail).localizedDescription,
                        diagnostics: ["insufficientDiskSpace(requiredBytes: \(req), availableBytes: \(avail))"]
                    )
                    return
                case .cancelled:
                    return
                case let .failed(reason, diagnosticCode):
                    failShareCopy(context, reason, diagnostics: [diagnosticCode])
                    return
                }
            }

            guard isCurrent(attemptID), let finalTempURL = exportedTempURL else {
                if let stray = exportedTempURL { try? FileManager.default.removeItem(at: stray) }
                return
            }

            activeStatusMessage = "Verifying Share Copy…"
            let sourceInspection = await VideoCompressionEngine.inspectShareCopyTempFile(at: sourceURL)
            let sourceHasLocation = (working.location != nil)
                || sourceInspection.hasLocationMetadata
                || sourceInspection.locationMetadataReadFailed
            let verification = await VideoCompressionEngine.verifyShareCopyTempFile(
                at: finalTempURL,
                assetID: working.id,
                sourceDurationSeconds: working.durationSeconds,
                sourceVideoTrackCount: max(1, working.videoTrackCount),
                sourceAudioTrackCount: working.audioTrackCount,
                sourceHasLocation: sourceHasLocation,
                targetCapBytes: targetCapBytes,
                includeLocation: context.includeLocation,
                trimRange: context.trimRange
            )
            guard isCurrent(attemptID) else {
                try? FileManager.default.removeItem(at: finalTempURL)
                return
            }

            switch verification {
            case let .passed(shareReceipt):
                inFlightShareCopy = nil
                interruptedShareCopy = nil
                activeProgress = 1.0
                activeStatusMessage = nil
                presentVerifiedShareCopy(ReadyShareCopyItem(
                    id: UUID(),
                    assetID: working.id,
                    title: videoDisplayTitle(working),
                    fileURL: finalTempURL,
                    outputBytes: shareReceipt.outputBytes,
                    targetCapBytes: shareReceipt.targetCapBytes,
                    preset: context.preset,
                    codec: context.codec,
                    includeLocation: shareReceipt.includeLocation,
                    wasTrimmed: shareReceipt.wasTrimmed
                ))
            case let .failed(reasons):
                try? FileManager.default.removeItem(at: finalTempURL)
                failShareCopy(
                    context,
                    "Temporary Share Copy did not pass pre-share verification. Your original video in Photos was untouched.",
                    diagnostics: reasons.map(SafetyGuards.diagnosticCode)
                )
            }
        } catch ShrinkrollServiceError.inCloudRequiresDownload where !allowNetwork {
            guard isCurrent(attemptID) else { return }
            inFlightShareCopy = nil
            cellularStatus = await photoLibrary.checkCellularStatus()
            var d = video.descriptor; d.isInCloud = true; d.isOnCellular = (cellularStatus == .cellular)
            var warnings = MediaEligibility.evaluate(d, codec: context.codec).warnings.filter {
                $0 != .editedOriginalWillBeReplaced && $0 != .rawPlusJpegPair && !context.confirmedWarnings.contains($0)
            }
            if !warnings.contains(.inCloudRequiresDownload) { warnings.append(.inCloudRequiresDownload) }
            if (cellularStatus == .cellular || cellularStatus == .unknown), !warnings.contains(.inCloudCellularDownload) {
                warnings.append(.inCloudCellularDownload)
            }
            activeSheet = .preEncodeConfirm(PendingEncodeConfirmation(
                id: video.id, title: videoDisplayTitle(video), kind: .video,
                intent: .shareCopy,
                preset: context.preset, codec: context.codec, preserveGPS: context.includeLocation,
                originalBytes: video.knownByteSize, warnings: warnings,
                trimRange: context.trimRange, confirmedWarnings: context.confirmedWarnings,
                reviewedRevisionFingerprint: video.sourceRevisionFingerprint
            ))
        } catch is CancellationError {
            return
        } catch {
            if isCurrent(attemptID) {
                failShareCopy(context, error.localizedDescription, diagnostics: [SafetyGuards.diagnosticSummary(for: error)])
            }
        }
    }

    private func failShareCopy(_ context: InterruptedShareCopyContext, _ message: String, diagnostics: [String]) {
        inFlightShareCopy = nil
        retryableShareCopyFailure = context
        recordUserError(message, technicalDetails: diagnostics, retryTarget: .shareCopy(videoID: context.assetID))
    }
}
