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
                .tint(ShrinkrollPalette.slate)
                .task { await viewModel.bootstrapIfNeeded() }
                .onChange(of: scenePhase) { _, newPhase in
                    viewModel.handleScenePhaseChange(newPhase)
                }
        }
    }
}

private struct RootTabView: View {
    @Environment(AppViewModel.self) private var viewModel

    var body: some View {
        @Bindable var bindable = viewModel
        TabView(selection: $bindable.activeTab) {
            VideosTabView()
                .tabItem { Label("Videos", systemImage: "film.stack") }
                .tag(0)

            PhotosTabView()
                .tabItem { Label("Photos", systemImage: "photo.on.rectangle.angled") }
                .tag(1)

            SettingsTrustTabView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(2)
        }
        .sheet(item: $bindable.activeSheet) { sheet in
            CompressionSheetsRouter(sheet: sheet)
                .environment(viewModel)
        }
    }
}

enum PhotosSegment: String, CaseIterable, Identifiable, Sendable {
    case triage
    case similarAndScreenshots
    case largePhotos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .triage: return "Triage"
        case .similarAndScreenshots: return "Similar & Screenshots"
        case .largePhotos: return "Large Photos"
        }
    }
}

struct PendingEncodeConfirmation: Identifiable, Sendable {
    let id: String
    let title: String
    let kind: MediaKind
    let preset: CompressionPreset
    let codec: VideoCodec
    let originalBytes: Int64?
    let warnings: [MediaWarning]
    let trimRange: TrimRange?
}

struct TrimPromptContext: Identifiable, Sendable {
    let id: String
    let title: String
    let sourceDuration: TimeInterval
    let maxDurationSeconds: TimeInterval
    let targetCapBytes: Int64
    let preset: CompressionPreset
}

struct PreviewComparisonContext: Identifiable, Sendable {
    let id: String
    let title: String
    let originalURL: URL?
    let compressedURL: URL?
    let originalBytes: Int64
    let compressedBytes: Int64
    let presetLabel: String
    let isSamplePreview: Bool
}

struct PostSaveVerificationContext: Identifiable, Sendable {
    let id: String
    let title: String
    let receipt: VerifiedSaveReceipt
    let originalBytes: Int64
    let outputBytes: Int64
    let hasAudio: Bool
    let hadCreationDate: Bool
    let preserveGPS: Bool
    let hadLocation: Bool
    let hadAlbumsOrFavorite: Bool
    let captionVerifiedOnOS: Bool
}

enum ActiveCompressionSheet: Identifiable, Sendable {
    case confirmEncode(PendingEncodeConfirmation)
    case trimRequired(TrimPromptContext)
    case preview(PreviewComparisonContext)
    case postSaveVerification(PostSaveVerificationContext)
    case recovery

    var id: String {
        switch self {
        case let .confirmEncode(ctx): return "confirm:\(ctx.id)"
        case let .trimRequired(ctx): return "trim:\(ctx.id)"
        case let .preview(ctx): return "preview:\(ctx.id)"
        case let .postSaveVerification(ctx): return "verify:\(ctx.id)"
        case .recovery: return "recovery"
        }
    }
}

enum ShrinkrollPalette {
    /// Nil Nag calm slate (#1f4e68) with Light, Dark, and Increase Contrast variants.
    static let slate = Color(
        uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return high
                    ? UIColor(red: 143 / 255, green: 208 / 255, blue: 239 / 255, alpha: 1)
                    : UIColor(red: 100 / 255, green: 173 / 255, blue: 209 / 255, alpha: 1)
            }
            return high
                ? UIColor(red: 18 / 255, green: 53 / 255, blue: 72 / 255, alpha: 1)
                : UIColor(red: 31 / 255, green: 78 / 255, blue: 104 / 255, alpha: 1)
        }
    )

    /// Nil Nag alpine pine (#205a42) with Light, Dark, and Increase Contrast variants.
    static let pine = Color(
        uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return high
                    ? UIColor(red: 130 / 255, green: 212 / 255, blue: 176 / 255, alpha: 1)
                    : UIColor(red: 82 / 255, green: 176 / 255, blue: 136 / 255, alpha: 1)
            }
            return high
                ? UIColor(red: 19 / 255, green: 61 / 255, blue: 43 / 255, alpha: 1)
                : UIColor(red: 32 / 255, green: 90 / 255, blue: 66 / 255, alpha: 1)
        }
    )

    static let caution = Color(
        uiColor: UIColor { traits in
            let high = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return high
                    ? UIColor(red: 245 / 255, green: 198 / 255, blue: 120 / 255, alpha: 1)
                    : UIColor(red: 230 / 255, green: 169 / 255, blue: 76 / 255, alpha: 1)
            }
            return high
                ? UIColor(red: 102 / 255, green: 61 / 255, blue: 0 / 255, alpha: 1)
                : UIColor(red: 138 / 255, green: 83 / 255, blue: 0 / 255, alpha: 1)
        }
    )

    static let surface = Color(uiColor: .secondarySystemGroupedBackground)

    static let border = Color(
        uiColor: UIColor { traits in
            let alpha: CGFloat = traits.accessibilityContrast == .high ? 0.55 : 0.18
            return UIColor.separator.withAlphaComponent(alpha)
        }
    )
}

struct StatusBadgePill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }
}

struct CalmBannerView: View {
    let systemImage: String
    let title: String
    let message: String
    let tint: Color
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    .font(.title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .tint(tint)
                    .frame(minHeight: 44)
            }
        }
        .padding(12)
        .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.3), lineWidth: 1)
        )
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
                        colors: [ShrinkrollPalette.slate.opacity(0.24), ShrinkrollPalette.pine.opacity(0.24)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: fallbackSymbol)
                        .font(.title3)
                        .foregroundStyle(ShrinkrollPalette.slate)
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
    @MainActor
    static func activeWindowScene() -> UIWindowScene? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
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
        if case let .insufficient(req, avail, _) = FreeSpaceGuard.evaluate(
            availableBytes: available,
            estimatedOutputBytes: estimatedOutputBytes
        ) {
            return ShrinkrollServiceError.insufficientDiskSpace(
                requiredBytes: req,
                availableBytes: avail
            ).localizedDescription
        }
        return nil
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
        let activeSheet: ActiveCompressionSheet?
    }

    static func makeSnapshot(screen: String?, captionOSAvailable: Bool) -> Snapshot {
        let base = Date(timeIntervalSince1970: 1_766_500_000)
        let coord = Coordinate2D(latitude: 37.7749, longitude: -122.4194)
        func vid(_ id: String, _ dt: TimeInterval, _ dur: TimeInterval, _ bytes: Int64?, _ hdr: Bool, _ desc: MediaDescriptor) -> VideoAssetItem {
            VideoAssetItem(id: id, creationDate: base.addingTimeInterval(dt), durationSeconds: dur, pixelWidth: 3840, pixelHeight: 2160, knownByteSize: bytes, isInCloud: desc.isInCloud, isHDR: hdr, audioTrackCount: max(1, desc.audioTrackCount), videoTrackCount: 1, descriptor: desc, location: coord, caption: nil, isFavorite: id == "demo-v1", userAlbumIDs: [])
        }
        func pic(_ id: String, _ month: String, _ dt: TimeInterval, _ bytes: Int64, _ shot: Bool, _ live: Bool = false) -> PhotoAssetItem {
            PhotoAssetItem(id: id, monthKey: month, creationDate: base.addingTimeInterval(dt), pixelWidth: 4032, pixelHeight: 3024, knownByteSize: bytes, isInCloud: false, isScreenshot: shot, descriptor: MediaDescriptor(isLivePhoto: live), location: nil, caption: nil, isFavorite: false, userAlbumIDs: [])
        }
        let videos = [
            vid("demo-v1", 0, 142, 1_480_000_000, true, MediaDescriptor(audioTrackCount: 1, isHDR: true)),
            vid("demo-v2", -86_400, 68, 842_000_000, true, MediaDescriptor(isEdited: true, audioTrackCount: 2, isHDR: true)),
            vid("demo-v3", -172_800, 95, nil, false, MediaDescriptor(audioTrackCount: 1, isInCloud: true)),
            vid("demo-v4", -259_200, 34, 312_000_000, false, MediaDescriptor(isSlowMotion: true, audioTrackCount: 1)),
            vid("demo-v5", -345_600, 48, 420_000_000, true, MediaDescriptor(isCinematic: true, audioTrackCount: 1, isHDR: true)),
            vid("demo-v6", -432_000, 22, 265_000_000, true, MediaDescriptor(isSpatialVideo: true, audioTrackCount: 1, isHDR: true)),
            vid("demo-v7", -518_400, 3, 18_400_000, false, MediaDescriptor(isLivePhoto: true, audioTrackCount: 1))
        ]
        let p1 = pic("demo-p1", "2026-12", 0, 12_400_000, false)
        let p2 = pic("demo-p2", "2026-12", -40, 11_800_000, false)
        let p3 = pic("demo-p3", "2026-11", -2_592_000, 3_900_000, true)
        let p4 = pic("demo-p4", "2026-10", -5_184_000, 8_200_000, false, true)
        let photos = [p1, p2, p3, p4]
        let groups = [SimilarPhotoGroup(keeperID: p1.id, duplicateIDs: [p2.id], items: [p1, p2])]
        let ledger = SavingsLedger(pendingBytes: 1_840_000_000, confirmedBytes: 4_320_000_000)

        let tab: Int
        let seg: PhotosSegment = .triage
        let sheet: ActiveCompressionSheet?
        switch screen {
        case "hero":
            tab = 0
            sheet = .preview(PreviewComparisonContext(id: "demo-hero", title: "Coastal Trail 4K HDR", originalURL: nil, compressedURL: nil, originalBytes: 842_000_000, compressedBytes: 118_400_000, presetLabel: CompressionPreset.balanced1080p.displayName, isSamplePreview: true))
        case "trust": tab = 2; sheet = nil
        case "triage": tab = 1; sheet = nil
        case "verified": tab = 0; sheet = makeVerifiedSheet(captionOSAvailable: captionOSAvailable)
        default: tab = 0; sheet = nil
        }
        return Snapshot(videos: videos, photos: photos, similarGroups: groups, ledger: ledger, activeTab: tab, photosSegment: seg, activeSheet: sheet)
    }

    static func makeVerifiedSheet(captionOSAvailable: Bool) -> ActiveCompressionSheet? {
        let date = Date(timeIntervalSince1970: 1_766_500_000)
        let coord = Coordinate2D(latitude: 37.7749, longitude: -122.4194)
        let src = SourceMediaDescriptor(assetID: "demo-v1", kind: .video, originalBytes: 842_000_000, durationSeconds: 142, videoTrackCount: 1, audioTrackCount: 1, creationDate: date, location: coord, caption: nil)
        let saved = SavedAssetDescriptor(assetID: "demo-v1-out", existsLocally: true, isPlayableOrDecodable: true, outputBytes: 118_400_000, durationSeconds: 142, videoTrackCount: 1, playableAudioTrackCount: 1, creationDate: date, location: coord, caption: nil)
        guard case let .passed(receipt) = PostSaveVerifier.verify(source: src, saved: saved, expectation: EncodeExpectation(preserveGPS: true, verifyCaption: false)) else { return nil }
        return .postSaveVerification(PostSaveVerificationContext(id: receipt.savedAssetID, title: "Coastal Trail 4K HDR", receipt: receipt, originalBytes: src.originalBytes, outputBytes: saved.outputBytes, hasAudio: true, hadCreationDate: true, preserveGPS: true, hadLocation: true, hadAlbumsOrFavorite: true, captionVerifiedOnOS: captionOSAvailable))
    }
}
#endif
