import Foundation
import Photos
import ShrinkrollCore
import SwiftUI
import UIKit

@MainActor
extension AppViewModel {
    func launchAttempt(assetID: String, estBytes: Int64, status: String, idleDisabled: Bool, work: @escaping @MainActor (UUID) async -> Void) {
        guard !isEncoding else { return }
        #if DEBUG
        if isDemoMode { activeSheet = DemoFixtures.makeVerifiedSheet(captionOSAvailable: isCaptionVerificationAvailable); return }
        #endif
        if let err = AppSystemHelpers.freeSpaceError(estimatedOutputBytes: estBytes) { lastErrorMessage = err; return }
        let aid = UUID(); activeAttemptID = aid; activeEncodingAssetID = assetID; isEncoding = true; activeProgress = 0; activeStatusMessage = status
        if idleDisabled { UIApplication.shared.isIdleTimerDisabled = true }; activeEncodeTask = Task { @MainActor in await work(aid) }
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
        if !isCancelling { activeEncodingAssetID = nil; isEncoding = false; UIApplication.shared.isIdleTimerDisabled = false }
    }

    func isCurrent(_ aid: UUID) -> Bool { activeAttemptID == aid && !Task.isCancelled }

    func routeExistingQueueRecordIfActive(assetID: String) -> Bool {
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
            lastErrorMessage = enq == .ignoredAlreadyInFlight ? "This item already has an active or pending compression job." : "Invalid compression job specification."; return nil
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
                    lastErrorMessage = "The selected video is no longer available in Photos."
                    return
                }
                if liveFP != loaded.sourceRevisionFingerprint {
                    guard let refreshed = await photoLibrary.fetchVideoItem(assetID: assetID) else {
                        guard isCurrent(attemptID) else { return }
                        lastErrorMessage = "The selected video is no longer available in Photos."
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
            lastErrorMessage = "The selected video is no longer available in Photos."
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
                    lastErrorMessage = "Video changed in Photos while waiting for confirmation. Please try again."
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
                lastErrorMessage = reason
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
                guard elig.canCompress else { lastErrorMessage = elig.skipReasons.first?.explanation ?? "This video cannot be compressed."; return }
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
                if let cap = preset.targetCapBytes, let bytes = working.knownByteSize {
                    if trimRange == nil, BitrateCalculator.isAlreadyWithinCap(sourceBytes: bytes, targetCapBytes: cap) { lastErrorMessage = "This video is already within the \(preset.displayName) cap."; return }
                    if case let .cannotFit(maxDur, target) = BitrateCalculator.calculate(durationSeconds: trimRange?.durationSeconds ?? working.durationSeconds, targetCapBytes: cap, hasAudio: working.audioTrackCount > 0, sourceBytes: bytes) {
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
                        )); return
                    }
                }
            } else {
                guard SafetyGuards.resolvedSourceFingerprintMatches(
                    expectedFingerprint: video.sourceRevisionFingerprint,
                    currentFingerprint: resolvedFP
                ) else {
                    lastErrorMessage = "Video changed in Photos while preparing compression. Please try again."
                    return
                }
            }
            guard let source = working.makeSourceDescriptor() else { lastErrorMessage = "Could not verify source video tracks and size."; return }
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
        catch { if isCurrent(attemptID) { failJob(video.id, error.localizedDescription, attemptID: attemptID) } }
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
                lastErrorMessage = "The selected photo is no longer available in Photos."
                return
            }
            if liveFP != loaded.sourceRevisionFingerprint {
                guard let refreshed = await photoLibrary.fetchPhotoItem(assetID: assetID) else {
                    guard isCurrent(attemptID) else { return }
                    lastErrorMessage = "The selected photo is no longer available in Photos."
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
            lastErrorMessage = "The selected photo is no longer available in Photos."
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
            lastErrorMessage = reason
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
        catch { if isCurrent(attemptID) { failJob(photo.id, error.localizedDescription, attemptID: attemptID) } }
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
                    failJob(record.id, "The queued video is no longer available in Photos.")
                    return
                }
                var d = video.descriptor; d.isOnCellular = isOnCellular
                let elig = MediaEligibility.evaluate(d, codec: record.job.codec)
                guard elig.canCompress else { failJob(record.id, elig.skipReasons.first?.explanation ?? "This video is no longer eligible for compression."); return }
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
                    failJob(record.id, "The queued photo is no longer available in Photos.")
                    return
                }
                var d = photo.descriptor; d.isOnCellular = isOnCellular
                let elig = MediaEligibility.evaluate(d, codec: record.job.codec)
                guard elig.canCompress else { failJob(record.id, elig.skipReasons.first?.explanation ?? "This photo is no longer eligible for compression."); return }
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
            if isCurrent(attemptID) { failJob(record.id, "Item is now in iCloud. Tap Compress to confirm download.") }
        } catch is CancellationError { return }
        catch { if isCurrent(attemptID) { failJob(record.id, error.localizedDescription) } }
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
            case .alreadyWithinCap: failJob(record.id, "This video is already within the \(job.preset.displayName) cap."); return
            case let .notSmallerThanOriginal(a, s): failJob(record.id, "Compressed file (\(DecimalByteFormatter.format(a))) was not smaller than original (\(DecimalByteFormatter.format(s)))."); return
            case let .exceededCap(a, c): failJob(record.id, "Encoded copy (\(DecimalByteFormatter.format(a))) exceeded \(DecimalByteFormatter.format(c)). Try trimming."); return
            case let .insufficientSpace(r, a): failJob(record.id, ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: r, availableBytes: a).localizedDescription); return
            case .cancelled: try? queue.transition(record.id, to: .interruptedForRestart); persistQueue(); return
            case let .failed(reason): failJob(record.id, reason); return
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
            failJob(record.id, "Compressed file (\(DecimalByteFormatter.format(compressed.outputBytes))) was not smaller than original (\(DecimalByteFormatter.format(job.source.originalBytes))).")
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
            lastErrorMessage = msg
            return
        } catch {
            // Reconcile out of `.savingToPhotos` even if this attempt was cancelled during import.
            let reason: String
            if case ShrinkrollServiceError.userCancelled = error {
                reason = "Saving to Photos was cancelled."
            } else {
                reason = error.localizedDescription
            }
            try? queue.markSaveFailed(for: originalID, reason: reason)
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
                lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)"
                refreshRecoveryItems()
                return
            }
            refreshRecoveryItems()
            if isCurrent(attemptID) { lastErrorMessage = reason }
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
            lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)"
        }
        if saveResult.journalError != nil && !persistedAfterSave {
            nonDurableSavedIDs.insert(savedAssetID)
            lastErrorMessage = "Could not persist saved-copy recovery record. Original deletion is blocked until queue state saves cleanly."
        } else if let journalError = saveResult.journalError {
            lastErrorMessage = journalError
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
            lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)"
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
                    if activeSheet == nil { activeSheet = .verification(receipt: receipt, inspection: inspection) }
                }
            }
        case let .failed(reasons):
            if isCurrent(attemptID) { activeStatusMessage = nil; activeSheet = .defectiveCopy(savedAssetID: savedAssetID, originalAssetID: originalID, reasons: reasons) }
        }
    }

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
            lastErrorMessage = "Removed \(reconciled.invalidatedDuplicateIDs.count) queued duplicate(s) because their keeper photo is no longer available in Photos."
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
        case let .verification(receipt, _):
            let origExists = await assetStillExists(receipt.originalAssetID)
            let savedExists = await assetStillExists(receipt.savedAssetID)
            if !origExists || !savedExists {
                activeSheet = nil; lastErrorMessage = "Photos library changed while verification was open. Original was kept untouched."
            }
        case let .preview(_, _, _, _, _, _, _, _, _, receipt?):
            let origExists = await assetStillExists(receipt.originalAssetID)
            let savedExists = await assetStillExists(receipt.savedAssetID)
            if !origExists || !savedExists {
                activeSheet = nil; lastErrorMessage = "Photos library changed while verification was open. Original was kept untouched."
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

    func touchThumbnailLRU(_ id: String) { if let idx = thumbnailOrder.firstIndex(of: id) { thumbnailOrder.remove(at: idx) }; thumbnailOrder.append(id) }
    func storeThumbnailLRU(assetID: String, data: Data) {
        if thumbnailCache[assetID] == nil, thumbnailCache.count >= Self.maxThumbnails, !thumbnailOrder.isEmpty {
            thumbnailCache.removeValue(forKey: thumbnailOrder.removeFirst())
        }
        thumbnailCache[assetID] = data; touchThumbnailLRU(assetID)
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

    func finishDecisionCleanup(for id: String, attemptID: UUID? = nil) {
        do {
            try SafetyGuards.persistQueueThenRetireJournal(
                queue: queue,
                queueStore: queueStore,
                journal: placeholderJournal,
                originalAssetID: id,
                attemptID: attemptID
            )
            journalPlaceholders.removeValue(forKey: id)
            nonDurableSavedIDs.removeAll()
        } catch {
            lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)"
        }
        refreshRecoveryItems()
    }
    func failJob(_ id: String, _ message: String, attemptID: UUID? = nil) {
        let attemptToRetire = attemptID ?? queue.items[id]?.activeAttemptID
        let didTransition = (try? queue.markSaveFailed(for: id, reason: message)) != nil
        guard didTransition else {
            lastErrorMessage = message
            return
        }
        do {
            try SafetyGuards.persistQueueThenRetireJournal(
                queue: queue,
                queueStore: queueStore,
                journal: placeholderJournal,
                originalAssetID: id,
                attemptID: attemptToRetire
            )
            journalPlaceholders.removeValue(forKey: id)
            nonDurableSavedIDs.removeAll()
        } catch {
            lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)"
            refreshRecoveryItems()
            return
        }
        refreshRecoveryItems()
        lastErrorMessage = message
    }
    func refreshRecoveryItems() { recoveryItems = queue.orderedItems.filter { switch $0.state { case .interruptedBetweenSaveAndDelete, .interruptedDuringSave: true; default: false } } }
    func persistQueue() {
        do {
            try queueStore.save(queue)
            nonDurableSavedIDs.removeAll()
        } catch {
            lastErrorMessage = "Failed to save queue state: \(error.localizedDescription)"
        }
    }
    func persistQueueOrThrow() throws { try queueStore.save(queue) }
    func persistLedger() { do { try ledgerStore.save(ledger) } catch { lastErrorMessage = "Failed to save savings ledger: \(error.localizedDescription)" } }
    func rebuildTriageModel(from items: [PhotoAssetItem]) {
        let excluded = activeOrUnresolvedQueueIDs
        let triageItems = items.filter { !excluded.contains($0.id) }.map { TriageItem(id: $0.id, monthKey: $0.monthKey, byteSize: $0.knownByteSize, isScreenshot: $0.isScreenshot) }
        let validIDs = Set(triageItems.map(\.id)); triageModel = SwipeTriageModel(items: triageItems, decisions: triageModel.decisions.filter { validIDs.contains($0.key) })
    }
    func endBackgroundTaskIfNeeded() { guard backgroundTaskID != .invalid else { return }; UIApplication.shared.endBackgroundTask(backgroundTaskID); backgroundTaskID = .invalid }
}
