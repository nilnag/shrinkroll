import ShrinkrollCore
import SwiftUI

struct VideosTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.authState {
                case .authorized, .limited:
                    authorizedContent
                case .notDetermined:
                    authOnboardingView(isDenied: false)
                case .denied, .restricted:
                    authOnboardingView(isDenied: true)
                }
            }
            .navigationTitle("Shrinkroll")
            .toolbar {
                if viewModel.authState == .authorized || viewModel.authState == .limited {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await viewModel.reloadMediaLibrary() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Refresh video library")
                        .disabled(viewModel.isLoadingLibrary || viewModel.isEncoding)
                    }
                }
            }
        }
    }

    private func authOnboardingView(isDenied: Bool) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "film.stack")
                    .font(.system(size: 52))
                    .foregroundStyle(ShrinkrollPalette.slate)
                    .padding(.top, 36)
                    .accessibilityHidden(true)

                Text(isDenied ? "Photos Access Needed" : "Compress Videos On Device")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)

                Text(
                    isDenied
                        ? "Allow Photos access in Settings so Shrinkroll can inspect video sizes locally and save verified compressed copies."
                        : "Shrinkroll works 100% locally on your device. Every compressed video is saved and verified before you ever choose to move the original to Recently Deleted."
                )
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

                if isDenied {
                    Button("Open Settings") {
                        viewModel.openSystemSettings()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.slate)
                    .frame(minHeight: 44)
                } else {
                    Button("Allow Photos Access") {
                        Task { await viewModel.requestPhotosAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.slate)
                    .frame(minHeight: 44)
                }
            }
            .padding()
        }
    }

    private var authorizedContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if viewModel.authState == .limited {
                    CalmBannerView(
                        systemImage: "photo.badge.plus",
                        title: "Limited Photos Access",
                        message: "Shrinkroll only sees the items you selected.",
                        tint: ShrinkrollPalette.slate,
                        actionTitle: "Select More Photos…",
                        action: { viewModel.presentLimitedLibraryPicker() }
                    )
                }

                if let notice = viewModel.lowPowerOrThermalNotice {
                    CalmBannerView(
                        systemImage: "thermometer.medium",
                        title: "Paced Compression Active",
                        message: notice,
                        tint: ShrinkrollPalette.caution
                    )
                }

                if !viewModel.recoveryItems.isEmpty {
                    CalmBannerView(
                        systemImage: "checkmark.shield",
                        title: "Interrupted Save Ready to Verify",
                        message: "\(viewModel.recoveryItems.count) item(s) finished saving before the app closed. Re-verify without re-encoding.",
                        tint: ShrinkrollPalette.pine,
                        actionTitle: "Review & Recover",
                        action: { viewModel.activeSheet = .recovery }
                    )
                }

                if !viewModel.interruptedRestartItems.isEmpty && !viewModel.isEncoding {
                    CalmBannerView(
                        systemImage: "arrow.clockwise.circle",
                        title: "Interrupted Compression",
                        message: "\(viewModel.interruptedRestartItems.count) video(s) paused when the app moved to the background.",
                        tint: ShrinkrollPalette.slate,
                        actionTitle: "Resume",
                        action: { viewModel.resumeInterruptedItems() }
                    )
                }

                if let errorMessage = viewModel.lastErrorMessage {
                    CalmBannerView(
                        systemImage: "exclamationmark.triangle",
                        title: "Action Needed",
                        message: errorMessage,
                        tint: ShrinkrollPalette.caution,
                        actionTitle: "Dismiss",
                        action: { viewModel.lastErrorMessage = nil }
                    )
                }

                presetSelectorCard

                if viewModel.isEncoding {
                    encodingProgressCard
                }

                videoListSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var presetSelectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Compression Preset")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                StatusBadgePill(text: viewModel.defaultCodec.displayName, tint: ShrinkrollPalette.slate)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CompressionPreset.allCases, id: \.self) { preset in
                        let isSelected = viewModel.selectedPreset == preset
                        Button {
                            if reduceMotion {
                                viewModel.selectedPreset = preset
                            } else {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    viewModel.selectedPreset = preset
                                }
                            }
                        } label: {
                            Text(preset.displayName)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.white : ShrinkrollPalette.slate)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(
                                    isSelected ? ShrinkrollPalette.slate : ShrinkrollPalette.slate.opacity(0.1),
                                    in: Capsule()
                                )
                        }
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    }
                }
            }

            Text(presetDetailText(viewModel.selectedPreset))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
        )
    }

    private var encodingProgressCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Compressing On Device", systemImage: "gearshape.2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ShrinkrollPalette.pine)
                Spacer()
                Text("\(Int((viewModel.activeProgress * 100).rounded()))%")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }

            ProgressView(value: min(max(viewModel.activeProgress, 0), 1))
                .tint(ShrinkrollPalette.pine)

            if let status = viewModel.activeStatusMessage {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Button(role: .destructive) {
                viewModel.cancelActiveEncode()
            } label: {
                Text("Cancel")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
        .padding(14)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShrinkrollPalette.pine.opacity(0.35), lineWidth: 1)
        )
    }

    private var videoListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Videos (Largest First)")
                    .font(.headline)
                Spacer()
                Text("\(viewModel.sortedVideosLargestFirst.count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if viewModel.isLoadingLibrary && viewModel.videos.isEmpty {
                ProgressView("Loading library…")
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else if viewModel.sortedVideosLargestFirst.isEmpty {
                ContentUnavailableView(
                    "No Videos Found",
                    systemImage: "film",
                    description: Text("Videos from your Photos library will appear here sorted largest first.")
                )
            } else {
                ForEach(viewModel.sortedVideosLargestFirst) { video in
                    videoRow(video)
                }
            }
        }
    }

    private func videoRow(_ video: VideoAssetItem) -> some View {
        let eligibility = viewModel.eligibility(for: video)
        let sizeText = video.knownByteSize.map { DecimalByteFormatter.format($0) }
            ?? "In iCloud — size unknown"

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AssetThumbnailView(assetID: video.id, fallbackSymbol: "video.fill")

                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.videoDisplayTitle(video))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)

                    Text("\(sizeText) • \(formatDuration(video.durationSeconds))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    HStack(spacing: 6) {
                        if video.isHDR {
                            StatusBadgePill(text: "HDR", tint: ShrinkrollPalette.slate)
                        }
                        if let skip = eligibility.skipReasons.first {
                            StatusBadgePill(text: skip.badgeText, tint: ShrinkrollPalette.caution)
                        } else if let warning = eligibility.warnings.first {
                            StatusBadgePill(text: warning.title, tint: ShrinkrollPalette.caution)
                        }
                    }
                }

                Spacer(minLength: 4)
            }

            if let skip = eligibility.skipReasons.first {
                Text(skip.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button {
                    viewModel.prepareVideoCompression(video)
                } label: {
                    Label("Compress with \(viewModel.selectedPreset.displayName)", systemImage: "arrow.down.right.and.arrow.up.left")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.pine)
                .disabled(viewModel.isEncoding)
            }
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(videoAccessibilityLabel(video: video, sizeText: sizeText, eligibility: eligibility))
    }

    private func videoAccessibilityLabel(
        video: VideoAssetItem,
        sizeText: String,
        eligibility: MediaEligibilityResult
    ) -> String {
        var parts = [
            viewModel.videoDisplayTitle(video),
            sizeText,
            formatDuration(video.durationSeconds)
        ]
        if let badge = eligibility.primaryBadge {
            parts.append(badge)
        }
        return parts.joined(separator: ", ")
    }

    private func presetDetailText(_ preset: CompressionPreset) -> String {
        switch preset {
        case .chat10MB:
            return "Targets under 10.0 MB (decimal) with 92% safety headroom and post-encode size verification."
        case .email25MB:
            return "Targets under 25.0 MB (decimal) for email attachments with post-encode size verification."
        case .balanced1080p:
            return "Balances sharp 1080p quality with substantial file-size savings."
        case .maxSave720p:
            return "Maximum storage savings at 720p while preserving audio and metadata."
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
