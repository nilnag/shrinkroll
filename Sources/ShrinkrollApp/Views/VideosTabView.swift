import ShrinkrollCore
import SwiftUI

struct VideosTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var isBatchSelecting = false
    @State private var selectedVideoIDs: Set<String> = []
    @State private var isQueueExpanded = false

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
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            isBatchSelecting.toggle()
                            if !isBatchSelecting { selectedVideoIDs.removeAll() }
                        } label: {
                            Text(isBatchSelecting ? "Done" : "Select")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .disabled(viewModel.isEncoding)
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await viewModel.reloadMediaLibrary() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(minWidth: 44, minHeight: 44)
                        }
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
                    .foregroundStyle(ShrinkrollPalette.slateAccent)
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
                    Button {
                        viewModel.openSystemSettings()
                    } label: {
                        Text("Open Settings")
                            .frame(minHeight: 44)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.slateButton)
                } else {
                    Button {
                        Task { await viewModel.requestPhotosAccess() }
                    } label: {
                        Text("Allow Photos Access")
                            .frame(minHeight: 44)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.slateButton)
                }
            }
            .padding()
        }
    }

    private var authorizedContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                CompressionStatusBannersView()

                presetSelectorCard

                if isBatchSelecting {
                    batchActionBar
                }

                if viewModel.activeQueueCount > 0 {
                    activeQueueCard
                }

                HStack {
                    Text("Videos (Largest First)")
                        .font(.headline)
                    Spacer()
                    if viewModel.activeQueueCount > 0 {
                        StatusBadgePill(
                            text: "Queue: \(viewModel.activeQueueCount)",
                            tint: ShrinkrollPalette.pineAccent
                        )
                    }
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
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var activeQueueCard: some View {
        DisclosureGroup(isExpanded: $isQueueExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(viewModel.activeQueueItems) { record in
                    HStack(spacing: 10) {
                        Image(systemName: record.job.source.kind == .video ? "film" : "photo")
                            .foregroundStyle(ShrinkrollPalette.slateAccent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(queueItemTitle(record))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            Text("\(record.job.preset.displayName) • \(DecimalByteFormatter.format(record.job.source.originalBytes))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 4)
                        StatusBadgePill(
                            text: AppSystemHelpers.queueStateLabel(for: record.state),
                            tint: ShrinkrollPalette.pineAccent
                        )
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle")
                    .foregroundStyle(ShrinkrollPalette.pineAccent)
                    .accessibilityHidden(true)
                Text("Active Queue (\(viewModel.activeQueueCount))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(minHeight: 44, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
        )
    }

    private func queueItemTitle(_ record: QueueItemRecord) -> String {
        if record.job.source.kind == .video, let v = viewModel.videos.first(where: { $0.id == record.id }) {
            return viewModel.videoDisplayTitle(v)
        }
        if record.job.source.kind == .photo, let p = viewModel.photos.first(where: { $0.id == record.id }) {
            return viewModel.photoDisplayTitle(p)
        }
        return record.job.source.kind == .video ? "Queued Video" : "Queued Photo"
    }

    private var batchActionBar: some View {
        HStack(spacing: 10) {
            Text("\(selectedVideoIDs.count) selected")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            Spacer()
            Button {
                let ordered = viewModel.sortedVideosLargestFirst
                    .map(\.id)
                    .filter { selectedVideoIDs.contains($0) }
                selectedVideoIDs.removeAll()
                isBatchSelecting = false
                viewModel.prepareBatchVideoCompression(ordered)
            } label: {
                Text("Queue Selected")
                    .frame(minHeight: 44)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(ShrinkrollPalette.pineButton)
            .disabled(selectedVideoIDs.isEmpty || viewModel.isEncoding)
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
        )
    }

    private var presetSelectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Compression Presets")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                StatusBadgePill(text: viewModel.defaultCodec.displayName, tint: ShrinkrollPalette.slateAccent)
            }

            let presetColumns = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible())]
                : [GridItem(.adaptive(minimum: 140), spacing: 8)]
            LazyVGrid(columns: presetColumns, spacing: 8) {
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
                            .foregroundStyle(isSelected ? Color.white : ShrinkrollPalette.slateAccent)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                isSelected ? ShrinkrollPalette.slateButton : ShrinkrollPalette.slateAccent.opacity(0.1),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                    }
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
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

    private func videoRow(_ video: VideoAssetItem) -> some View {
        let eligibility = viewModel.eligibility(for: video)
        let sizeText = video.knownByteSize.map { DecimalByteFormatter.format($0) }
            ?? (video.isInCloud ? "In iCloud — size unknown" : "Size unavailable")
        let isSelected = selectedVideoIDs.contains(video.id)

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
                            StatusBadgePill(text: "HDR", tint: ShrinkrollPalette.slateAccent)
                        }
                        if let skip = eligibility.skipReasons.first {
                            StatusBadgePill(text: skip.badgeText, tint: ShrinkrollPalette.cautionAccent)
                        } else if let warning = eligibility.warnings.first {
                            StatusBadgePill(text: warning.title, tint: ShrinkrollPalette.cautionAccent)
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
            } else if isBatchSelecting {
                Button {
                    if isSelected { selectedVideoIDs.remove(video.id) }
                    else { selectedVideoIDs.insert(video.id) }
                } label: {
                    Label(
                        isSelected ? "Selected for Batch" : "Select for Batch",
                        systemImage: isSelected ? "checkmark.circle.fill" : "circle"
                    )
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(isSelected ? ShrinkrollPalette.pineAccent : ShrinkrollPalette.slateAccent)
            } else {
                Button {
                    viewModel.prepareVideoCompression(video)
                } label: {
                    Label(
                        "Compress with \(viewModel.selectedPreset.displayName)",
                        systemImage: "arrow.down.right.and.arrow.up.left"
                    )
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.pineButton)
                .disabled(viewModel.isEncoding)
            }
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? ShrinkrollPalette.pineAccent : ShrinkrollPalette.border, lineWidth: isSelected ? 1.5 : 1)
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
