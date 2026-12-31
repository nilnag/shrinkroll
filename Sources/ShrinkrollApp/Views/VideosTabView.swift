import ShrinkrollCore
import SwiftUI
import UIKit

struct VideosTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var isBatchSelecting = false
    @State private var selectedVideoIDs: Set<String> = []
    @State private var isQueueExpanded = false

    private var usesRegularGrid: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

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
            .background(
                ActivityShareHostView(request: viewModel.activeShareSheetRequest) { completedRequest, completed in
                    viewModel.clearActiveShareSheetRequest(matching: completedRequest.token)
                    viewModel.handleShareSheetCompletion(
                        itemID: completedRequest.itemID,
                        completed: completed,
                        requestToken: completedRequest.token
                    )
                }
            )
            .toolbar {
                if viewModel.authState == .authorized || viewModel.authState == .limited {
                    if viewModel.selectedVideoIntent == .saveAndFreeSpace {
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
                    .foregroundStyle(ShrinkrollPalette.terracottaAccent)
                    .padding(.top, 36)
                    .accessibilityHidden(true)

                Text(isDenied ? "Photos Access Needed" : "Compress Videos On Device")
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)

                Text(
                    isDenied
                        ? "Allow Photos access in Settings so Shrinkroll can inspect video sizes locally, share compact copies, and save verified replacements."
                        : "Shrinkroll works 100% locally on your device. Share size-capped video copies without altering originals, or verify replacements before moving originals to Recently Deleted."
                )
                .font(.body)
                .foregroundStyle(ShrinkrollPalette.mutedText)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

                if isDenied {
                    Button {
                        viewModel.openSystemSettings()
                    } label: {
                        Text("Open Settings")
                            .foregroundStyle(Color.white)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.terracottaButton)
                } else {
                    Button {
                        Task { await viewModel.requestPhotosAccess() }
                    } label: {
                        Text("Allow Photos Access")
                            .foregroundStyle(Color.white)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.terracottaButton)
                }
            }
            .frame(maxWidth: 560)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var authorizedContent: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    CompressionStatusBannersView()

                    if let readyItem = viewModel.readyShareCopy {
                        readyToShareCard(readyItem)
                    }

                    intentAndPresetCard

                    if isBatchSelecting && viewModel.selectedVideoIntent == .saveAndFreeSpace {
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
                                tint: ShrinkrollPalette.jadeAccent
                            )
                        }
                        Text("\(viewModel.sortedVideosLargestFirst.count)")
                            .font(.subheadline)
                            .foregroundStyle(ShrinkrollPalette.mutedText)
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
                    } else if usesRegularGrid {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 360), spacing: 14)],
                            alignment: .leading,
                            spacing: 14
                        ) {
                            ForEach(viewModel.sortedVideosLargestFirst) { video in
                                videoRow(video)
                            }
                        }
                    } else {
                        ForEach(viewModel.sortedVideosLargestFirst) { video in
                            videoRow(video)
                        }
                    }

                    #if DEBUG
                    if viewModel.demoScrollVideosToBottom {
                        Color.clear
                            .frame(height: 1)
                            .id("videos-bottom-anchor")
                    }
                    #endif
                }
                .frame(maxWidth: usesRegularGrid ? 980 : .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            #if DEBUG
            .task(id: viewModel.readyShareCopy?.id) {
                await performDemoBottomScrollAndPresentIfNeeded(scrollProxy: scrollProxy)
            }
            .onChange(of: viewModel.readyShareCopy?.id) { _, newID in
                guard newID != nil, viewModel.demoScrollVideosToBottom else { return }
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    scrollProxy.scrollTo("videos-bottom-anchor", anchor: .bottom)
                }
            }
            #endif
        }
    }

    #if DEBUG
    @MainActor
    private func performDemoBottomScrollAndPresentIfNeeded(scrollProxy: ScrollViewProxy) async {
        guard viewModel.demoScrollVideosToBottom,
              !viewModel.videos.isEmpty,
              viewModel.readyShareCopy != nil
        else {
            return
        }
        func jumpToBottom() {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                scrollProxy.scrollTo("videos-bottom-anchor", anchor: .bottom)
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        jumpToBottom()
        try? await Task.sleep(for: .milliseconds(80))
        jumpToBottom()
        try? await Task.sleep(for: .milliseconds(80))
        jumpToBottom()
        try? await Task.sleep(for: .milliseconds(100))
        viewModel.presentStagedDemoShareSheetIfNeeded()
    }
    #endif

    private func readyToShareCard(_ item: ReadyShareCopyItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Ready to share", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShrinkrollPalette.jadeAccent)
                        .fixedSize(horizontal: false, vertical: true)
                    StatusBadgePill(
                        text: item.locationStatusLabel,
                        tint: item.includeLocation ? ShrinkrollPalette.cautionAccent : ShrinkrollPalette.jadeAccent,
                        systemImage: item.includeLocation ? "location.fill" : "location.slash.fill"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Label("Ready to share", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ShrinkrollPalette.jadeAccent)
                    Spacer()
                    StatusBadgePill(
                        text: item.locationStatusLabel,
                        tint: item.includeLocation ? ShrinkrollPalette.cautionAccent : ShrinkrollPalette.jadeAccent,
                        systemImage: item.includeLocation ? "location.fill" : "location.slash.fill"
                    )
                }
            }

            Text("\(item.title) • \(DecimalByteFormatter.format(item.outputBytes)) (\(item.preset.displayName))")
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)

            Text("Original untouched in Photos. Temporary copy is verified playable and cap-compliant.")
                .font(.caption)
                .foregroundStyle(ShrinkrollPalette.mutedText)
                .fixedSize(horizontal: false, vertical: true)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    shareReadyButtons
                }
            } else {
                HStack(spacing: 10) {
                    shareReadyButtons
                }
            }
        }
        .padding(14)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShrinkrollPalette.jadeAccent.opacity(0.42), lineWidth: 1.5)
        )
    }

    @ViewBuilder
    private var shareReadyButtons: some View {
        Button {
            viewModel.shareReadyCopyAgain()
        } label: {
            Label("Share Again", systemImage: "square.and.arrow.up")
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(ShrinkrollPalette.terracottaButton)

        Button(role: .destructive) {
            viewModel.discardReadyShareCopy()
        } label: {
            Text("Done (Discard Temp Copy)")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(ShrinkrollPalette.mutedText)
    }

    private var activeQueueCard: some View {
        DisclosureGroup(isExpanded: $isQueueExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(viewModel.activeQueueItems) { record in
                    HStack(spacing: 10) {
                        Image(systemName: record.job.source.kind == .video ? "film" : "photo")
                            .foregroundStyle(ShrinkrollPalette.terracottaAccent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(queueItemTitle(record))
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                            Text("\(record.job.preset.displayName) • \(DecimalByteFormatter.format(record.job.source.originalBytes))")
                                .font(.caption2)
                                .foregroundStyle(ShrinkrollPalette.mutedText)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 4)
                        StatusBadgePill(
                            text: AppSystemHelpers.queueStateLabel(for: record.state),
                            tint: ShrinkrollPalette.jadeAccent
                        )
                    }
                    .padding(.vertical, 2)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle")
                    .foregroundStyle(ShrinkrollPalette.terracottaAccent)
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
                    .foregroundStyle(Color.white)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(ShrinkrollPalette.terracottaButton)
            .disabled(selectedVideoIDs.isEmpty || viewModel.isEncoding)
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
        )
    }

    private var intentAndPresetCard: some View {
        let intentBinding = Binding<VideoCompressionIntent>(
            get: { viewModel.selectedVideoIntent },
            set: { newIntent in
                if newIntent == .shareCopy {
                    isBatchSelecting = false
                    selectedVideoIDs.removeAll()
                }
                if reduceMotion {
                    viewModel.setVideoIntent(newIntent)
                } else {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        viewModel.setVideoIntent(newIntent)
                    }
                }
            }
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Video Workflow")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                StatusBadgePill(text: viewModel.defaultCodec.displayName, tint: ShrinkrollPalette.terracottaAccent)
            }

            Picker("Video Workflow", selection: intentBinding) {
                ForEach(VideoCompressionIntent.allCases, id: \.self) { intent in
                    Text(intent.displayName).tag(intent)
                }
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.isEncoding)

            Text(
                viewModel.selectedVideoIntent == .shareCopy
                    ? "Exports a verified temporary copy straight to the Share Sheet. Your original in Photos stays untouched."
                    : "Saves a compressed copy to Photos, verifies playability and metadata locally, then offers 30-day Recently Deleted cleanup."
            )
            .font(.footnote)
            .foregroundStyle(ShrinkrollPalette.mutedText)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Compression Presets")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ShrinkrollPalette.mutedText)

            let availablePresets = viewModel.selectedVideoIntent.availablePresets
            let presetColumns = dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible())]
                : [GridItem(.adaptive(minimum: 140), spacing: 8)]
            LazyVGrid(columns: presetColumns, spacing: 8) {
                ForEach(availablePresets, id: \.self) { preset in
                    let isSelected = viewModel.selectedPreset == preset
                    let highContrast = colorSchemeContrast == .increased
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
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? Color.white : ShrinkrollPalette.terracottaAccent)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                isSelected
                                    ? ShrinkrollPalette.terracottaButton
                                    : ShrinkrollPalette.terracottaAccent.opacity(highContrast ? 0.0 : 0.10),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        isSelected
                                            ? ShrinkrollPalette.terracottaButton
                                            : ShrinkrollPalette.terracottaAccent.opacity(highContrast ? 0.68 : 0.28),
                                        lineWidth: highContrast && !isSelected ? 1.5 : 1
                                    )
                            )
                    }
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                }
            }

            Text(presetDetailText(viewModel.selectedPreset))
                .font(.footnote)
                .foregroundStyle(ShrinkrollPalette.mutedText)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.selectedVideoIntent == .shareCopy {
                shareCopyLocationControl
            }
        }
        .padding(14)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
        )
    }

    private var shareCopyLocationControl: some View {
        let included = viewModel.shareCopyIncludeLocation
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    StatusBadgePill(
                        text: included ? "Location included" : "Location removed",
                        tint: included ? ShrinkrollPalette.cautionAccent : ShrinkrollPalette.jadeAccent,
                        systemImage: included ? "location.fill" : "location.slash.fill"
                    )
                    .fixedSize(horizontal: false, vertical: true)

                    Button {
                        viewModel.toggleShareCopyLocation()
                    } label: {
                        Text(included ? "Remove Location" : "Include Location")
                            .font(.footnote.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(ShrinkrollPalette.terracottaAccent)
                    .accessibilityLabel(included ? "Location included. Double-tap to switch to Location removed." : "Location removed. Double-tap to switch to Location included.")
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 10) {
                    StatusBadgePill(
                        text: included ? "Location included" : "Location removed",
                        tint: included ? ShrinkrollPalette.cautionAccent : ShrinkrollPalette.jadeAccent,
                        systemImage: included ? "location.fill" : "location.slash.fill"
                    )
                    Spacer(minLength: 4)
                    Button {
                        viewModel.toggleShareCopyLocation()
                    } label: {
                        Text(included ? "Remove Location" : "Include Location")
                            .font(.footnote.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(ShrinkrollPalette.terracottaAccent)
                    .accessibilityLabel(included ? "Location included. Double-tap to switch to Location removed." : "Location removed. Double-tap to switch to Location included.")
                }
            }
            Text("Share Copy strips GPS coordinates by default even when library Preserve GPS is on.")
                .font(.caption)
                .foregroundStyle(ShrinkrollPalette.mutedText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func videoRow(_ video: VideoAssetItem) -> some View {
        let eligibility = viewModel.eligibility(for: video)
        let sizeText = video.knownByteSize.map { DecimalByteFormatter.format($0) }
            ?? (video.isInCloud ? "In iCloud — size unknown" : "Size unavailable")
        let isSelected = selectedVideoIDs.contains(video.id)
        let isShareCopy = viewModel.selectedVideoIntent == .shareCopy

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AssetThumbnailView(assetID: video.id, fallbackSymbol: "video.fill")

                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.videoDisplayTitle(video))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)

                    Text("\(sizeText) • \(formatDuration(video.durationSeconds))")
                        .font(.footnote)
                        .foregroundStyle(ShrinkrollPalette.mutedText)
                        .monospacedDigit()

                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 6) {
                            videoRowBadges(video: video, eligibility: eligibility, isShareCopy: isShareCopy)
                        }
                    } else {
                        HStack(spacing: 6) {
                            videoRowBadges(video: video, eligibility: eligibility, isShareCopy: isShareCopy)
                        }
                    }
                }

                Spacer(minLength: 4)
            }

            if let skip = eligibility.skipReasons.first {
                Text(skip.explanation)
                    .font(.caption)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isBatchSelecting && !isShareCopy {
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
                .tint(isSelected ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.terracottaAccent)
            } else {
                Button {
                    viewModel.prepareVideoCompression(video)
                } label: {
                    Label(
                        isShareCopy
                            ? "Share \(viewModel.selectedPreset.displayName) Copy"
                            : "Compress with \(viewModel.selectedPreset.displayName)",
                        systemImage: isShareCopy ? "square.and.arrow.up" : "arrow.down.right.and.arrow.up.left"
                    )
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.terracottaButton)
                .disabled(viewModel.isEncoding)
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isSelected ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.border,
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(videoAccessibilityLabel(video: video, sizeText: sizeText, eligibility: eligibility))
    }

    @ViewBuilder
    private func videoRowBadges(
        video: VideoAssetItem,
        eligibility: MediaEligibilityResult,
        isShareCopy: Bool
    ) -> some View {
        if video.isHDR {
            StatusBadgePill(text: "HDR", tint: ShrinkrollPalette.terracottaAccent)
        }
        if let skip = eligibility.skipReasons.first {
            StatusBadgePill(text: skip.badgeText, tint: ShrinkrollPalette.cautionAccent)
        } else if let warning = eligibility.warnings.first,
                  !(isShareCopy && (warning == .editedOriginalWillBeReplaced || warning == .rawPlusJpegPair))
        {
            StatusBadgePill(text: warning.title, tint: ShrinkrollPalette.cautionAccent)
        }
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
            return "Targets ≤ 10.0 MB decimal (10,000,000 bytes) with 92% safety headroom and post-encode verification."
        case .email25MB:
            return "Targets ≤ 25.0 MB decimal (25,000,000 bytes) for email attachments with post-encode verification."
        case .balanced1080p:
            return "Balances sharp 1080p quality with substantial library file-size savings."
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

/// Persistent UIKit host mounted outside lazy containers so `UIActivityViewController` presents reliably
/// even when scrolled deep inside `LazyVStack` or on the initial window-attachment tick, across iPhone sheets and iPadOS popovers.
@MainActor
private final class ActivitySharePresenterViewController: UIViewController {
    var pendingRequest: ShareSheetPresentationRequest?
    var onComplete: (@MainActor (ShareSheetPresentationRequest, Bool) -> Void)?
    private(set) var lastPresentedToken: UUID?
    private weak var activeActivityController: UIActivityViewController?
    private var deferredRetryScheduled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentIfNeeded()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent != nil {
            presentIfNeeded()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        presentIfNeeded()
    }

    func configure(
        request: ShareSheetPresentationRequest?,
        onComplete: @escaping @MainActor (ShareSheetPresentationRequest, Bool) -> Void
    ) {
        self.pendingRequest = request
        self.onComplete = onComplete
        presentIfNeeded()
    }

    func presentIfNeeded() {
        guard let request = pendingRequest,
              request.token != lastPresentedToken
        else {
            return
        }
        guard isViewLoaded,
              let window = view.window,
              activeActivityController == nil
        else {
            return
        }
        if isHierarchyBusyPresentingOrDismissing(in: window) {
            scheduleDeferredPresentationRetry()
            return
        }
        guard FileManager.default.fileExists(atPath: request.fileURL.path) else {
            lastPresentedToken = request.token
            pendingRequest = nil
            let callback = onComplete
            Task { @MainActor in
                callback?(request, false)
            }
            return
        }

        let activityVC = UIActivityViewController(activityItems: [request.fileURL], applicationActivities: nil)
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = view
            let bounds = view.bounds
            popover.sourceRect = CGRect(
                x: bounds.width > 0 ? bounds.midX : 1,
                y: bounds.height > 0 ? bounds.midY : 1,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = [.up, .down]
        }

        lastPresentedToken = request.token
        activeActivityController = activityVC
        let capturedRequest = request
        activityVC.completionWithItemsHandler = { [weak self] _, completed, _, _ in
            Task { @MainActor in
                if self?.pendingRequest?.token == capturedRequest.token {
                    self?.pendingRequest = nil
                }
                self?.activeActivityController = nil
                self?.onComplete?(capturedRequest, completed)
            }
        }
        present(activityVC, animated: true)
    }

    private func isHierarchyBusyPresentingOrDismissing(in window: UIWindow) -> Bool {
        var cursor: UIViewController? = self
        while let current = cursor {
            if current.isBeingPresented || current.isBeingDismissed || current.presentedViewController != nil {
                return true
            }
            cursor = current.parent
        }
        return window.rootViewController?.presentedViewController != nil
    }

    private func scheduleDeferredPresentationRetry() {
        guard !deferredRetryScheduled else { return }
        deferredRetryScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self else { return }
            self.deferredRetryScheduled = false
            self.presentIfNeeded()
        }
    }
}

private struct ActivityShareHostView: UIViewControllerRepresentable {
    let request: ShareSheetPresentationRequest?
    let onComplete: @MainActor (ShareSheetPresentationRequest, Bool) -> Void

    func makeUIViewController(context: Context) -> ActivitySharePresenterViewController {
        let controller = ActivitySharePresenterViewController()
        controller.configure(request: request, onComplete: onComplete)
        return controller
    }

    func updateUIViewController(_ uiViewController: ActivitySharePresenterViewController, context: Context) {
        uiViewController.configure(request: request, onComplete: onComplete)
    }
}
