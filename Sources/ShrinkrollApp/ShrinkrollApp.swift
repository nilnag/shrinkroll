import AVFoundation
import CoreMedia
import CoreVideo
import ShrinkrollCore
import SwiftUI
import UIKit

@main
struct ShrinkrollApp: App {
    @State private var viewModel = AppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(viewModel)
                .tint(ShrinkrollPalette.terracottaAccent)
                .task { await viewModel.bootstrapIfNeeded() }
                .onChange(of: scenePhase) { _, newPhase in viewModel.handleScenePhaseChange(newPhase) }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    viewModel.handleAppTermination()
                }
        }
    }
}

private struct RootTabView: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        @Bindable var bindable = viewModel
        TabView(selection: $bindable.activeTab) {
            VideosTabView().tabItem { Label("Videos", systemImage: "film.stack") }.tag(0)
            PhotosTabView().tabItem { Label("Photos", systemImage: "photo.on.rectangle.angled") }.tag(1)
            SettingsTrustTabView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(2)
        }
        .sheet(item: $bindable.activeSheet) { sheet in
            CompressionSheetsRouter(sheet: sheet).environment(viewModel)
        }
    }
}

enum PhotosSegment: String, CaseIterable, Identifiable, Sendable {
    case triage, similarAndScreenshots, largePhotos
    var id: String { rawValue }
    var title: String {
        switch self {
        case .triage: "Triage"
        case .similarAndScreenshots: "Similar"
        case .largePhotos: "Large Photos"
        }
    }
}

struct PendingEncodeConfirmation: Identifiable, Sendable {
    let id: String
    let title: String
    let kind: MediaKind
    var intent: VideoCompressionIntent = .saveAndFreeSpace
    let preset: CompressionPreset
    let codec: VideoCodec
    let preserveGPS: Bool
    let originalBytes: Int64?
    let warnings: [MediaWarning]
    let trimRange: TrimRange?
    var confirmedWarnings: Set<MediaWarning> = []
    var resolvedLocalURL: URL? = nil
    var resolvedSourceFingerprint: String? = nil
    var reviewedRevisionFingerprint: String? = nil
    var resumedQueueAssetID: String? = nil
    let confirmationID: UUID = UUID()
}

struct TrimPromptContext: Identifiable, Sendable {
    let id: String
    let title: String
    var intent: VideoCompressionIntent = .saveAndFreeSpace
    let sourceDuration: TimeInterval
    let maxDurationSeconds: TimeInterval
    let targetCapBytes: Int64
    let preset: CompressionPreset
    let codec: VideoCodec
    let preserveGPS: Bool
    var confirmedWarnings: Set<MediaWarning> = []
    var resolvedLocalURL: URL? = nil
    var resolvedSourceFingerprint: String? = nil
    var resolvedVideo: VideoAssetItem? = nil
    var resumedQueueAssetID: String? = nil
    var exceededActualBytes: Int64? = nil
    let promptID: UUID = UUID()
}

struct InterruptedShareCopyContext: Sendable, Equatable {
    let assetID: String
    let title: String
    let preset: CompressionPreset
    let codec: VideoCodec
    let includeLocation: Bool
    let trimRange: TrimRange?
    let confirmedWarnings: Set<MediaWarning>
    let preloadedVideo: VideoAssetItem?
}

struct VerificationDisplayDetails: Sendable {
    let title: String
    let kind: MediaKind
    let originalBytes: Int64
    let outputBytes: Int64
    let hasAudio: Bool
    let hadCreationDate: Bool
    let preserveGPS: Bool
    let hadLocation: Bool
    let hadCaption: Bool
    let hadFavorite: Bool
    let hadUserAlbums: Bool
    let captionVerifiedOnOS: Bool
    let presetLabel: String
    let codecLabel: String
    let expectedHDR: Bool
    let sourceHDRTransfer: String?
    let hasRevisionProof: Bool
    let originalPixelWidth: Int?
    let originalPixelHeight: Int?
    let savedPixelWidth: Int?
    let savedPixelHeight: Int?
}

struct BatchQueueBuildResult: Sendable {
    let jobs: [CompressionJobSpec]
    let skippedCount: Int
    let skipReasonSummary: String?
}

enum ActiveSheet: Identifiable, Sendable {
    case preEncodeConfirm(PendingEncodeConfirmation)
    case trim(TrimPromptContext)
    case preview(
        originalURL: URL?, savedURL: URL?, originalBytes: Int64, outputBytes: Int64,
        kind: MediaKind, label: String, wasHDRPreserved: Bool?, outputIsHDR: Bool?,
        outputHDRTransfer: String?, expectedHDR: Bool, sourceHDRTransfer: String?,
        isDemoSample: Bool, receipt: VerifiedSaveReceipt?
    )
    case verification(receipt: VerifiedSaveReceipt, inspection: SavedAssetInspection, capturedGeneration: UInt64)
    case defectiveCopy(savedAssetID: String, originalAssetID: String, reasons: [VerificationFailureReason])
    case recovery(items: [QueueItemRecord])

    var id: String {
        switch self {
        case let .preEncodeConfirm(ctx): "confirm:\(ctx.id):\(ctx.confirmationID.uuidString)"
        case let .trim(ctx): "trim:\(ctx.id):\(ctx.promptID.uuidString)"
        case let .preview(_, _, _, _, _, label, _, _, _, _, _, _, receipt): "preview:\(receipt?.savedAssetID ?? label)"
        case let .verification(receipt, _, _): "verify:\(receipt.savedAssetID)"
        case let .defectiveCopy(savedID, originalID, _): "defective:\(originalID):\(savedID)"
        case .recovery: "recovery"
        }
    }
}

/// Take C Dual-Firing Clay 4-way SwiftUI Token Bridge (`light`, `lightHigh`, `dark`, `darkHigh`)
/// overlaid onto pure native Apple semantic surfaces (`systemGroupedBackground`, `secondarySystemGroupedBackground`).
enum ShrinkrollPalette {
    private static func adaptive(
        light: (CGFloat, CGFloat, CGFloat), lightHigh: (CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat), darkHigh: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            let c = traits.userInterfaceStyle == .dark ? (high ? darkHigh : dark) : (high ? lightHigh : light)
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }

    private static func adaptiveButton(
        normal: (CGFloat, CGFloat, CGFloat),
        highContrast: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.accessibilityContrast == .high ? highContrast : normal
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }

    /// Primary Signature Tint — Fired Terracotta (`#8C3B08`, `#6B2800`, `#F09A4F`, `#FFB878`).
    static let terracottaAccent = adaptive(
        light: (0x8C, 0x3B, 0x08), lightHigh: (0x6B, 0x28, 0x00),
        dark: (0xF0, 0x9A, 0x4F), darkHigh: (0xFF, 0xB8, 0x78)
    )
    /// Verified / Safe — Onyina Jade (`#0D5E43`, `#064A33`, `#53CFA0`, `#70F0BE`).
    static let jadeAccent = adaptive(
        light: (0x0D, 0x5E, 0x43), lightHigh: (0x06, 0x4A, 0x33),
        dark: (0x53, 0xCF, 0xA0), darkHigh: (0x70, 0xF0, 0xBE)
    )
    /// Caution / Pending — Kiln Gold (`#754300`, `#593100`, `#F0BC54`, `#FFD275`).
    static let cautionAccent = adaptive(
        light: (0x75, 0x43, 0x00), lightHigh: (0x59, 0x31, 0x00),
        dark: (0xF0, 0xBC, 0x54), darkHigh: (0xFF, 0xD2, 0x75)
    )
    /// Danger / Destructive — Ember Crimson (`#9C1E19`, `#7A100C`, `#FF857D`, `#FFB8B3`).
    static let dangerAccent = adaptive(
        light: (0x9C, 0x1E, 0x19), lightHigh: (0x7A, 0x10, 0x0C),
        dark: (0xFF, 0x85, 0x7D), darkHigh: (0xFF, 0xB8, 0xB3)
    )
    /// Supporting Muted Caption (`#544840`, `#3A302A`, `#B5AAA0`, `#D8CFC7`).
    static let mutedText = adaptive(
        light: (0x54, 0x48, 0x40), lightHigh: (0x3A, 0x30, 0x2A),
        dark: (0xB5, 0xAA, 0xA0), darkHigh: (0xD8, 0xCF, 0xC7)
    )

    /// Filled CTA button backgrounds paired with `#FFFFFF` labels (`>= 7.65:1` standard, `>= 10.32:1` Increase Contrast).
    static let terracottaButton = adaptiveButton(normal: (0x8C, 0x3B, 0x08), highContrast: (0x6B, 0x28, 0x00))
    static let jadeButton = adaptiveButton(normal: (0x0D, 0x5E, 0x43), highContrast: (0x06, 0x4A, 0x33))
    static let cautionButton = adaptiveButton(normal: (0x75, 0x43, 0x00), highContrast: (0x59, 0x31, 0x00))
    static let dangerButton = adaptiveButton(normal: (0x9C, 0x1E, 0x19), highContrast: (0x7A, 0x10, 0x0C))

    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let border = Color(uiColor: UIColor {
        UIColor.separator.withAlphaComponent($0.accessibilityContrast == .high ? 0.55 : 0.20)
    })
}

struct StatusBadgePill: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let text: String
    let tint: Color
    var systemImage: String? = nil

    var body: some View {
        let highContrast = colorSchemeContrast == .increased
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(highContrast ? 0.0 : 0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(highContrast ? 0.68 : 0.38), lineWidth: highContrast ? 1.5 : 1))
    }
}

struct CalmBannerView: View {
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let systemImage: String
    let title: String
    let message: String
    let tint: Color
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var secondaryActionTitle: String? = nil
    var secondaryActionRole: ButtonRole? = nil
    var secondaryAction: (() -> Void)? = nil
    var technicalDetails: [String] = []
    @State private var isDetailsExpanded = false

    var body: some View {
        let highContrast = colorSchemeContrast == .increased
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: systemImage).foregroundStyle(tint).font(.title3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(message).font(.footnote).foregroundStyle(ShrinkrollPalette.mutedText).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if !technicalDetails.isEmpty {
                DisclosureGroup("Technical Details", isExpanded: $isDetailsExpanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(technicalDetails.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption.monospaced())
                                .foregroundStyle(ShrinkrollPalette.mutedText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            UIPasteboard.general.string = technicalDetails.joined(separator: "\n")
                        } label: {
                            Label("Copy Technical Details", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(tint)
                    }
                    .padding(.top, 4)
                }
                .font(.caption.weight(.semibold))
                .tint(tint)
            }
            if actionTitle != nil || secondaryActionTitle != nil {
                HStack(spacing: 10) {
                    if let actionTitle, let action {
                        Button(action: action) {
                            Text(actionTitle).frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(tint)
                    }
                    if let secondaryActionTitle, let secondaryAction {
                        Button(role: secondaryActionRole, action: secondaryAction) {
                            Text(secondaryActionTitle).frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(secondaryActionRole == .destructive ? ShrinkrollPalette.dangerAccent : ShrinkrollPalette.mutedText)
                    }
                }
            }
        }
        .padding(12)
        .background(tint.opacity(highContrast ? 0.0 : 0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(highContrast ? 0.68 : 0.32), lineWidth: highContrast ? 1.5 : 1)
        )
    }
}

struct CompressionStatusBannersView: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        if viewModel.authState == .limited {
            CalmBannerView(
                systemImage: "photo.badge.plus", title: "Limited Photos Access",
                message: "Shrinkroll only sees the items you selected.", tint: ShrinkrollPalette.terracottaAccent,
                actionTitle: "Select More Photos…", action: { viewModel.presentLimitedLibraryPicker() }
            )
        }
        if let notice = viewModel.lowPowerOrThermalNotice {
            CalmBannerView(systemImage: "thermometer.medium", title: "Paced Compression Active", message: notice, tint: ShrinkrollPalette.cautionAccent)
        }
        if !viewModel.pendingDecisionItems.isEmpty {
            CalmBannerView(
                systemImage: "checkmark.seal", title: "Pending Decisions",
                message: "\(viewModel.pendingDecisionItems.count) saved item(s) waiting for your review before any original is moved.",
                tint: ShrinkrollPalette.jadeAccent, actionTitle: "Review Pending",
                action: { Task { await viewModel.openFirstPendingDecision() } }
            )
        }
        if !viewModel.recoveryItems.isEmpty {
            CalmBannerView(
                systemImage: "checkmark.shield", title: "Interrupted Save Ready to Verify",
                message: "\(viewModel.recoveryItems.count) item(s) finished saving before the app closed. Re-verify without re-encoding.",
                tint: ShrinkrollPalette.jadeAccent, actionTitle: "Review & Recover",
                action: { viewModel.openRecoverySheet() }
            )
        }
        if !viewModel.unpairedJournalEntries.isEmpty {
            CalmBannerView(
                systemImage: "externaldrive.badge.exclamationmark", title: "Saved Copy Recovery Records Preserved",
                message: "\(viewModel.unpairedJournalEntries.count) saved-copy journal record(s) were preserved after a queue read issue. Check Photos before retrying those items.",
                tint: ShrinkrollPalette.cautionAccent
            )
        }
        if let interruptedShare = viewModel.interruptedShareCopy, !viewModel.isEncoding {
            CalmBannerView(
                systemImage: "square.and.arrow.up.trianglebadge.exclamationmark",
                title: "Share Copy Paused",
                message: "Paused when Shrinkroll entered the background (\(interruptedShare.preset.displayName)). Partial temporary file was cleaned up and your Photos library was untouched.",
                tint: ShrinkrollPalette.cautionAccent,
                actionTitle: "Retry",
                action: { viewModel.retryInterruptedShareCopy() },
                secondaryActionTitle: "Cancel",
                secondaryActionRole: .cancel,
                secondaryAction: { viewModel.cancelInterruptedShareCopy() }
            )
        }
        if !viewModel.interruptedRestartItems.isEmpty && !viewModel.isEncoding {
            CalmBannerView(
                systemImage: "arrow.clockwise.circle", title: "Interrupted Compression",
                message: "\(viewModel.interruptedRestartItems.count) item(s) paused or queued. Your originals in Photos remain untouched.",
                tint: ShrinkrollPalette.terracottaAccent,
                actionTitle: "Resume",
                action: { viewModel.resumeInterruptedItems() },
                secondaryActionTitle: "Cancel",
                secondaryActionRole: .destructive,
                secondaryAction: { viewModel.cancelInterruptedItems() }
            )
        }
        if let errorMessage = viewModel.lastErrorMessage {
            let showRetry = viewModel.canRetryLastFailure && !viewModel.isEncoding
            CalmBannerView(
                systemImage: "exclamationmark.triangle",
                title: "Action Needed",
                message: errorMessage,
                tint: ShrinkrollPalette.dangerAccent,
                actionTitle: showRetry ? "Retry" : "Dismiss",
                action: showRetry ? { viewModel.retryFailedItems() } : { viewModel.dismissErrorBanner() },
                secondaryActionTitle: showRetry ? "Dismiss" : nil,
                secondaryActionRole: .cancel,
                secondaryAction: showRetry ? { viewModel.dismissErrorBanner() } : nil,
                technicalDetails: viewModel.lastTechnicalErrorDetails
            )
        }
        if viewModel.isEncoding {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(viewModel.isCancelling ? "Cancelling…" : "Compressing On Device", systemImage: "gearshape.2")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShrinkrollPalette.terracottaAccent)
                    Spacer()
                    Text("\(Int((viewModel.activeProgress * 100).rounded()))%")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                ProgressView(value: min(max(viewModel.activeProgress, 0), 1)).tint(ShrinkrollPalette.terracottaAccent)
                if let status = viewModel.activeStatusMessage {
                    Text(status).font(.footnote).foregroundStyle(ShrinkrollPalette.mutedText)
                }
                Button(role: .destructive) { viewModel.cancelActiveEncode() } label: {
                    Text(viewModel.isCancelling ? "Cancelling…" : "Cancel").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(ShrinkrollPalette.dangerAccent)
                .disabled(viewModel.isCancelling)
            }
            .padding(14)
            .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.terracottaAccent.opacity(0.35), lineWidth: 1))
        }
    }
}

struct AssetThumbnailView: View {
    @Environment(AppViewModel.self) private var viewModel
    let assetID: String
    let fallbackSymbol: String
    var size: CGSize = CGSize(width: 64, height: 64)

    var body: some View {
        Group {
            if let pngData = viewModel.thumbnailCache[assetID], let image = UIImage(data: pngData) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [ShrinkrollPalette.terracottaAccent.opacity(0.22), ShrinkrollPalette.jadeAccent.opacity(0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: fallbackSymbol).font(.title3).foregroundStyle(ShrinkrollPalette.terracottaAccent)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
        .accessibilityHidden(true)
        .task(id: assetID) {
            await viewModel.loadThumbnailIfNeeded(assetID: assetID, maxDimension: Int(max(size.width, size.height) * 2))
        }
    }
}

enum AppSystemHelpers {
    @MainActor static func activeWindowScene() -> UIWindowScene? {
        foregroundActiveWindowScene() ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }
    @MainActor static func foregroundActiveWindowScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    }
    static func deviceConditionNotice() -> String? {
        let info = ProcessInfo.processInfo
        if info.thermalState == .serious || info.thermalState == .critical {
            return "Device is warm. Compression may run slower to protect battery and thermals."
        }
        if info.isLowPowerModeEnabled {
            return "Low Power Mode is on. Video compression will pace gently to save battery."
        }
        return nil
    }
    static func freeSpaceError(estimatedOutputBytes: Int64) -> String? {
        let available = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? 0
        if case let .insufficient(req, avail, _) = FreeSpaceGuard.evaluate(availableBytes: available, estimatedOutputBytes: estimatedOutputBytes) {
            return ShrinkrollServiceError.insufficientDiskSpace(requiredBytes: req, availableBytes: avail).localizedDescription
        }
        return nil
    }
    static func sweepAbandonedTempFiles() {
        let tempDir = FileManager.default.temporaryDirectory
        guard let entries = try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
        for url in entries where url.lastPathComponent.hasPrefix("shrinkroll-") { try? FileManager.default.removeItem(at: url) }
    }
    static func writeTempCompareData(_ data: Data?) -> URL? {
        guard let data, !data.isEmpty else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shrinkroll-compare-\(UUID().uuidString).img")
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }
    static func cleanupTempCompareURL(_ url: URL?) {
        guard let url, url.lastPathComponent.hasPrefix("shrinkroll-compare-") else { return }
        try? FileManager.default.removeItem(at: url)
    }
    static func queueStateLabel(for state: QueueItemState) -> String {
        switch state {
        case .idle: "Idle"
        case .scanning: "Scanning"
        case .queued: "Queued"
        case let .encoding(progress): "Encoding \(Int((progress * 100).rounded()))%"
        case .savingToPhotos: "Saving to Photos"
        case .verifyingSavedAsset: "Verifying"
        case .readyForDeletePrompt: "Ready to Review"
        case .completed: "Completed"
        case .saveFailed: "Failed"
        case .verificationFailed: "Verification Failed"
        case .deleteDeclined: "Original Kept"
        case .interruptedForRestart: "Paused"
        case .interruptedDuringSave, .interruptedBetweenSaveAndDelete: "Needs Recovery"
        }
    }
    static func activeOrUnresolvedIDs(in queue: BatchQueueStateMachine) -> Set<String> {
        var ids: Set<String> = []
        for r in queue.orderedItems {
            switch r.state {
            case .idle, .completed, .deleteDeclined, .saveFailed: break
            case let .verifyingSavedAsset(s), let .verificationFailed(s, _): ids.insert(r.id); ids.insert(s)
            case let .readyForDeletePrompt(rc): ids.insert(r.id); ids.insert(rc.savedAssetID)
            case let .interruptedBetweenSaveAndDelete(s, o, _): ids.insert(r.id); ids.insert(s); ids.insert(o)
            case let .savingToPhotos(p), let .interruptedDuringSave(p): ids.insert(r.id); if let p { ids.insert(p) }
            default: ids.insert(r.id)
            }
        }
        return ids
    }
    static func loadPersistedQueue(
        queueStore: QueuePersistenceStore, journal: PlaceholderJournalStore, supportDir: URL
    ) -> QueueRecoveryLoadResult {
        SafetyGuards.loadQueueWithJournalRecovery(queueStore: queueStore, journal: journal, supportDir: supportDir)
    }
    static func verificationDetails(
        for receipt: VerifiedSaveReceipt, inspection: SavedAssetInspection, job: CompressionJobSpec?,
        expectedFavorite: Bool, expectedAlbums: [String], expectedHDR: Bool,
        fallbackPreset: CompressionPreset, captionOSAvailable: Bool
    ) -> VerificationDisplayDetails {
        if let job {
            return VerificationDisplayDetails(
                title: job.source.kind == .video ? "Compressed Video" : "Compressed Photo", kind: job.source.kind,
                originalBytes: job.source.originalBytes, outputBytes: inspection.descriptor.outputBytes,
                hasAudio: job.source.audioTrackCount > 0, hadCreationDate: job.source.creationDate != nil,
                preserveGPS: job.expectation.preserveGPS, hadLocation: job.source.location != nil,
                hadCaption: (job.source.caption?.isEmpty == false), hadFavorite: expectedFavorite,
                hadUserAlbums: !expectedAlbums.isEmpty, captionVerifiedOnOS: captionOSAvailable,
                presetLabel: job.preset.displayName,
                codecLabel: job.codec.displayName,
                expectedHDR: expectedHDR,
                sourceHDRTransfer: job.source.hdrTransferFunction,
                hasRevisionProof: (job.source.sourceRevisionFingerprint?.isEmpty == false),
                originalPixelWidth: job.source.pixelWidth,
                originalPixelHeight: job.source.pixelHeight,
                savedPixelWidth: inspection.pixelWidth,
                savedPixelHeight: inspection.pixelHeight
            )
        }
        return VerificationDisplayDetails(
            title: "Coastal Trail 4K HDR", kind: .video,
            originalBytes: inspection.descriptor.outputBytes + receipt.savedBytes, outputBytes: inspection.descriptor.outputBytes,
            hasAudio: true, hadCreationDate: true, preserveGPS: true, hadLocation: true, hadCaption: false,
            hadFavorite: true, hadUserAlbums: inspection.albumsMatched, captionVerifiedOnOS: captionOSAvailable,
            presetLabel: fallbackPreset.displayName,
            codecLabel: VideoCodec.hevc.displayName,
            expectedHDR: true,
            sourceHDRTransfer: "HLG",
            hasRevisionProof: true,
            originalPixelWidth: 3840,
            originalPixelHeight: 2160,
            savedPixelWidth: inspection.pixelWidth,
            savedPixelHeight: inspection.pixelHeight
        )
    }
    static func purgeRevokedGroups(_ groups: [SimilarPhotoGroup], validIDs: Set<String>) -> [SimilarPhotoGroup] {
        groups.compactMap { g in
            let rem = g.items.filter { validIDs.contains($0.id) }
            let dups = g.duplicateIDs.filter { validIDs.contains($0) }
            return (validIDs.contains(g.keeperID) && rem.count >= 2 && !dups.isEmpty)
                ? SimilarPhotoGroup(groupID: g.id, keeperID: g.keeperID, duplicateIDs: dups, items: rem)
                : nil
        }
    }
    static func validateTriageCommit(ids: [String], similarGroups: [SimilarPhotoGroup], photos: [PhotoAssetItem]) -> (bytes: Int64, error: String?) {
        let queuedSet = Set(ids)
        for group in similarGroups where !group.duplicateIDs.isEmpty {
            if queuedSet.contains(group.keeperID) && group.duplicateIDs.allSatisfy({ queuedSet.contains($0) }) {
                return (0, "Cannot queue every photo in a similar group. Unqueue the keeper or one duplicate first.")
            }
        }
        let bytes = ids.reduce(Int64(0)) { acc, id in
            let size = photos.first(where: { $0.id == id })?.knownByteSize ?? 0
            let (sum, overflow) = acc.addingReportingOverflow(size)
            return overflow ? Int64.max : sum
        }
        return (bytes, nil)
    }
    static func buildBatchJobs(
        videoIDs: [String], videos: [VideoAssetItem], preset: CompressionPreset,
        codec: VideoCodec, preserveGPS: Bool, isOnCellular: Bool, verifyCaption: Bool
    ) -> BatchQueueBuildResult {
        var jobs: [CompressionJobSpec] = []
        var skipped = 0
        var reasons: Set<String> = []
        for id in videoIDs {
            guard let v = videos.first(where: { $0.id == id }) else {
                skipped += 1; reasons.insert("unavailable"); continue
            }
            if v.isInCloud { skipped += 1; reasons.insert("iCloud"); continue }
            guard let src = v.makeSourceDescriptor() else { skipped += 1; reasons.insert("unverified metadata"); continue }
            var d = v.descriptor; d.isOnCellular = isOnCellular
            let res = MediaEligibility.evaluate(d, codec: codec)
            guard res.canCompress else { skipped += 1; reasons.insert("ineligible"); continue }
            guard !res.requiresConfirmationBeforeEncode else { skipped += 1; reasons.insert("requires confirmation"); continue }
            if let cap = preset.targetCapBytes {
                if BitrateCalculator.isAlreadyWithinCap(sourceBytes: src.originalBytes, targetCapBytes: cap) {
                    skipped += 1; reasons.insert("already within cap"); continue
                }
                if case .cannotFit = BitrateCalculator.calculate(durationSeconds: v.durationSeconds, targetCapBytes: cap, hasAudio: v.audioTrackCount > 0, sourceBytes: src.originalBytes) {
                    skipped += 1; reasons.insert("needs trimming"); continue
                }
            }
            jobs.append(CompressionJobSpec(preset: preset, codec: codec, source: src, expectation: EncodeExpectation(trimRange: nil, targetCapBytes: preset.targetCapBytes, preserveGPS: preserveGPS, verifyCaption: verifyCaption)))
        }
        let summary = reasons.isEmpty ? nil : reasons.sorted().joined(separator: ", ")
        return BatchQueueBuildResult(jobs: jobs, skippedCount: skipped, skipReasonSummary: summary)
    }
    static func buildBatchPhotoJobs(
        photoIDs: [String], photos: [PhotoAssetItem], preset: CompressionPreset,
        codec: VideoCodec, preserveGPS: Bool, isOnCellular: Bool, verifyCaption: Bool
    ) -> BatchQueueBuildResult {
        var jobs: [CompressionJobSpec] = []
        var skipped = 0
        var reasons: Set<String> = []
        for id in photoIDs {
            guard let p = photos.first(where: { $0.id == id }) else {
                skipped += 1; reasons.insert("unavailable"); continue
            }
            if p.isInCloud { skipped += 1; reasons.insert("iCloud"); continue }
            guard let src = p.makeSourceDescriptor() else { skipped += 1; reasons.insert("unknown size"); continue }
            var d = p.descriptor; d.isOnCellular = isOnCellular
            let res = MediaEligibility.evaluate(d, codec: codec)
            guard res.canCompress else { skipped += 1; reasons.insert("ineligible"); continue }
            guard !res.requiresConfirmationBeforeEncode else { skipped += 1; reasons.insert("requires confirmation"); continue }
            jobs.append(CompressionJobSpec(preset: preset, codec: codec, source: src, expectation: EncodeExpectation(trimRange: nil, targetCapBytes: nil, preserveGPS: preserveGPS, verifyCaption: verifyCaption)))
        }
        let summary = reasons.isEmpty ? nil : reasons.sorted().joined(separator: ", ")
        return BatchQueueBuildResult(jobs: jobs, skippedCount: skipped, skipReasonSummary: summary)
    }
}

#if DEBUG
enum DemoFixtures {
    struct Snapshot: Sendable {
        let videos: [VideoAssetItem]
        let photos: [PhotoAssetItem]
        let similarGroups: [SimilarPhotoGroup]
        let ledger: SavingsLedger
        let activeTab: Int
        let photosSegment: PhotosSegment
        let activeSheet: ActiveSheet?
    }

    static func makeSnapshot(screen: String?, scrollBottom: Bool = false, captionOSAvailable: Bool) -> Snapshot {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 17, minute: 26))
            ?? Date(timeIntervalSince1970: 1_798_046_760)
        let coord = Coordinate2D(latitude: 37.7749, longitude: -122.4194)
        func monthKey(for date: Date) -> String {
            let comps = cal.dateComponents([.year, .month], from: date)
            return String(format: "%04d-%02d", comps.year ?? 2026, comps.month ?? 12)
        }
        func vid(_ id: String, _ dt: TimeInterval, _ dur: TimeInterval, _ bytes: Int64?, _ hdr: Bool, _ desc: MediaDescriptor) -> VideoAssetItem {
            VideoAssetItem(
                id: id,
                creationDate: base.addingTimeInterval(dt),
                durationSeconds: dur,
                pixelWidth: 3840,
                pixelHeight: 2160,
                knownByteSize: bytes,
                isInCloud: desc.isInCloud,
                isHDR: hdr,
                audioTrackCount: max(1, desc.audioTrackCount),
                videoTrackCount: 1,
                descriptor: desc,
                location: coord,
                caption: nil,
                isFavorite: id == "demo-v1",
                userAlbumIDs: id == "demo-v1" ? ["demo-album-trips"] : [],
                hasVerifiedTrackCounts: true,
                modificationDate: base.addingTimeInterval(dt),
                sourceRevisionFingerprint: "demo-fp-\(id)",
                hdrTransferFunction: hdr ? "HLG" : nil
            )
        }
        func pic(_ id: String, _ dt: TimeInterval, _ bytes: Int64, _ shot: Bool, _ live: Bool = false) -> PhotoAssetItem {
            let created = base.addingTimeInterval(dt)
            return PhotoAssetItem(
                id: id,
                monthKey: monthKey(for: created),
                creationDate: created,
                pixelWidth: 4032,
                pixelHeight: 3024,
                knownByteSize: bytes,
                isInCloud: false,
                isScreenshot: shot,
                descriptor: MediaDescriptor(isLivePhoto: live),
                location: nil,
                caption: nil,
                isFavorite: false,
                userAlbumIDs: [],
                modificationDate: created,
                sourceRevisionFingerprint: "demo-fp-\(id)"
            )
        }
        var videos = [
            vid("demo-v1", 0, 142, 1_480_000_000, true, MediaDescriptor(audioTrackCount: 1, isHDR: true)),
            vid("demo-v2", -86_400, 95, 684_000_000, true, MediaDescriptor(audioTrackCount: 1, isHDR: true, isInCloud: false)),
            vid("demo-v3", -172_800, 68, nil, true, MediaDescriptor(isEdited: true, audioTrackCount: 2, isHDR: true, isInCloud: true)),
            vid("demo-v4", -259_200, 48, nil, true, MediaDescriptor(isCinematic: true, audioTrackCount: 1, isHDR: true, isInCloud: true)),
            vid("demo-v5", -345_600, 34, nil, false, MediaDescriptor(isSlowMotion: true, audioTrackCount: 1, isInCloud: true)),
            vid("demo-v6", -432_000, 22, nil, true, MediaDescriptor(isSpatialVideo: true, audioTrackCount: 1, isHDR: true, isInCloud: true))
        ]
        if screen == "share_sheet" && scrollBottom {
            for idx in 7...16 {
                let offset = -TimeInterval(idx * 86_400)
                let bytes = Int64(max(80_000_000, 560_000_000 - (idx * 28_000_000)))
                videos.append(vid("demo-v\(idx)", offset, TimeInterval(35 + idx * 4), bytes, idx.isMultiple(of: 2), MediaDescriptor(audioTrackCount: 1, isHDR: idx.isMultiple(of: 2))))
            }
        }
        let p1 = pic("demo-p1", 0, 3_900_000, true)
        let p2 = pic("demo-p2", -40, 12_400_000, false)
        let p3 = pic("demo-p3", -80, 11_800_000, false)
        let p4 = pic("demo-p4", -2_592_000, 6_400_000, true)
        let p5 = pic("demo-p5", -5_184_000, 8_200_000, false, true)
        let photos = [p1, p2, p3, p4, p5]
        let groups = [SimilarPhotoGroup(keeperID: p2.id, duplicateIDs: [p3.id], items: [p2, p3])]
        let ledger = SavingsLedger(pendingBytes: 1_840_000_000, confirmedBytes: 4_320_000_000)
        let tab: Int
        let sheet: ActiveSheet?
        switch screen {
        case "hero":
            tab = 0
            sheet = .preview(originalURL: nil, savedURL: nil, originalBytes: 842_000_000, outputBytes: 118_400_000, kind: .video, label: "Coastal Trail 4K HDR", wasHDRPreserved: true, outputIsHDR: true, outputHDRTransfer: "HLG", expectedHDR: true, sourceHDRTransfer: "HLG", isDemoSample: true, receipt: nil)
        case "trust": tab = 2; sheet = nil
        case "triage": tab = 1; sheet = nil
        case "verified": tab = 0; sheet = makeVerifiedSheet(captionOSAvailable: captionOSAvailable, date: base)
        case "share_sheet", "share_copy_ready": tab = 0; sheet = nil
        default: tab = 0; sheet = nil
        }
        return Snapshot(videos: videos, photos: photos, similarGroups: groups, ledger: ledger, activeTab: tab, photosSegment: .triage, activeSheet: sheet)
    }

    static func makeVerifiedSheet(captionOSAvailable: Bool, date: Date = Date(timeIntervalSince1970: 1_798_046_760)) -> ActiveSheet? {
        let coord = Coordinate2D(latitude: 37.7749, longitude: -122.4194)
        let src = SourceMediaDescriptor(assetID: "demo-v1", kind: .video, originalBytes: 842_000_000, durationSeconds: 142, videoTrackCount: 1, audioTrackCount: 1, creationDate: date, location: coord, caption: nil, pixelWidth: 3840, pixelHeight: 2160, sourceRevisionFingerprint: "demo-fp-v1", isFavorite: true, userAlbumIDs: ["demo-album-trips"], isHDR: true, hdrTransferFunction: "HLG")
        let saved = SavedAssetDescriptor(assetID: "demo-v1-out", existsLocally: true, isPlayableOrDecodable: true, outputBytes: 118_400_000, durationSeconds: 142, videoTrackCount: 1, playableAudioTrackCount: 1, creationDate: date, location: coord, caption: nil, favoriteMatched: true, albumsMatched: true, hdrTransferFunction: "HLG")
        guard case let .passed(receipt) = PostSaveVerifier.verify(source: src, saved: saved, expectation: EncodeExpectation(preserveGPS: true, verifyCaption: captionOSAvailable)) else { return nil }
        return .verification(receipt: receipt, inspection: SavedAssetInspection(descriptor: saved, favoriteMatched: true, albumsMatched: true, colorPreserved: true, outputIsHDR: true, sourceRevisionFingerprint: "demo-saved-fp-v1", hdrTransferFunction: "HLG", pixelWidth: 1920, pixelHeight: 1080), capturedGeneration: 0)
    }

    /// Writes a genuine playable `.mp4` temporary video file via `AVAssetWriter` and verifies it through `VideoCompressionEngine.verifyShareCopyTempFile`.
    static func makeVerifiedDemoShareCopyItem(
        assetID: String,
        title: String,
        preset: CompressionPreset,
        codec: VideoCodec,
        includeLocation: Bool
    ) async throws -> ReadyShareCopyItem {
        let normalizedPreset = VideoCompressionIntent.shareCopy.normalizedPreset(preset)
        let cap = normalizedPreset.targetCapBytes ?? 10_000_000
        let durationSeconds: TimeInterval = 1.0
        let fps = 12
        let width = 320
        let height = 180
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shrinkroll-share-demo-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outURL)

        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        if includeLocation {
            let loc = AVMutableMetadataItem()
            loc.identifier = .quickTimeUserDataLocationISO6709
            loc.value = "+37.7749-122.4194/" as NSString
            writer.metadata = [loc]
        }

        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 350_000],
            ]
        )
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(videoInput)

        let audioInput = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 48_000,
                AVEncoderBitRateKey: 96_000,
            ]
        )
        writer.add(audioInput)

        guard writer.startWriting() else {
            throw writer.error ?? ShrinkrollServiceError.encodeFailed("Failed starting demo video writer.")
        }
        writer.startSession(atSourceTime: .zero)

        let totalFrames = fps
        for frame in 0..<totalFrames {
            while !videoInput.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(2))
            }
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, nil, &pixelBuffer
            )
            guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                writer.cancelWriting()
                throw ShrinkrollServiceError.encodeFailed("Failed allocating demo pixel buffer.")
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let bpr = CVPixelBufferGetBytesPerRow(buffer)
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<height {
                    let row = ptr + y * bpr
                    for x in 0..<width {
                        row[x * 4] = 255
                        row[x * 4 + 1] = UInt8((0x8C &+ frame * 3 &+ x / 4) & 0xFF)
                        row[x * 4 + 2] = UInt8((0x3B &+ y / 3) & 0xFF)
                        row[x * 4 + 3] = 0x1E
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let pts = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            if !adaptor.append(buffer, withPresentationTime: pts) {
                writer.cancelWriting()
                throw writer.error ?? ShrinkrollServiceError.encodeFailed("Failed appending demo video frame.")
            }
        }
        videoInput.markAsFinished()

        let sampleRate = 48_000
        let totalSamples = sampleRate
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc
        ) == noErr, let formatDesc else {
            writer.cancelWriting()
            throw ShrinkrollServiceError.encodeFailed("Failed creating demo audio format description.")
        }

        var pcm = [Int16](repeating: 0, count: totalSamples * 2)
        for i in 0..<totalSamples {
            let amp = Int16(2_400.0 * sin(2.0 * Double.pi * 440.0 * Double(i) / Double(sampleRate)))
            pcm[i * 2] = amp
            pcm[i * 2 + 1] = amp
        }
        let byteLen = pcm.count * MemoryLayout<Int16>.size
        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteLen,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: byteLen, flags: 0, blockBufferOut: &blockBuffer
        ) == kCMBlockBufferNoErr, let blockBuffer else {
            writer.cancelWriting()
            throw ShrinkrollServiceError.encodeFailed("Failed creating demo audio block buffer.")
        }
        _ = pcm.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteLen)
        }
        var sampleBuffer: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: blockBuffer, formatDescription: formatDesc,
            sampleCount: totalSamples, presentationTimeStamp: .zero, packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            writer.cancelWriting()
            throw ShrinkrollServiceError.encodeFailed("Failed creating demo audio sample buffer.")
        }
        while !audioInput.isReadyForMoreMediaData {
            try await Task.sleep(for: .milliseconds(2))
        }
        _ = audioInput.append(sampleBuffer)
        audioInput.markAsFinished()

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: outURL)
            throw writer.error ?? ShrinkrollServiceError.encodeFailed("Demo video writer did not complete.")
        }

        let outcome = await VideoCompressionEngine.verifyShareCopyTempFile(
            at: outURL,
            assetID: assetID,
            sourceDurationSeconds: durationSeconds,
            sourceVideoTrackCount: 1,
            sourceAudioTrackCount: 1,
            sourceHasLocation: true,
            targetCapBytes: cap,
            includeLocation: includeLocation,
            trimRange: nil
        )
        guard case let .passed(receipt) = outcome else {
            try? FileManager.default.removeItem(at: outURL)
            throw ShrinkrollServiceError.encodeFailed("Demo Share Copy temp file failed verification.")
        }
        return ReadyShareCopyItem(
            id: UUID(),
            assetID: assetID,
            title: title,
            fileURL: outURL,
            outputBytes: receipt.outputBytes,
            targetCapBytes: receipt.targetCapBytes,
            preset: normalizedPreset,
            codec: codec,
            includeLocation: receipt.includeLocation,
            wasTrimmed: false
        )
    }
}
#endif
