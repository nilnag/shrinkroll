import ShrinkrollCore
import SwiftUI

struct PhotosTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedMonthKey: String?
    @State private var dragOffsetX: CGFloat = 0
    @State private var showDeleteQueuedConfirmation = false

    var body: some View {
        NavigationStack {
            Group {
                switch viewModel.authState {
                case .authorized, .limited: authorizedContent(bindable: Bindable(viewModel))
                case .notDetermined: authPrompt(isDenied: false)
                case .denied, .restricted: authPrompt(isDenied: true)
                }
            }
            .navigationTitle("Photos")
            .confirmationDialog(
                "Move Queued Photos to Recently Deleted?",
                isPresented: $showDeleteQueuedConfirmation,
                titleVisibility: .visible
            ) {
                Button("Move \(viewModel.triageModel.queuedAssetIDs.count) Photo(s) to Recently Deleted", role: .destructive) {
                    Task { await viewModel.commitQueuedTriageToRecentlyDeleted() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(PostSaveVerifier.iCloudDeleteWarningMessage)
            }
        }
    }

    private func authPrompt(isDenied: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(ShrinkrollPalette.slate)
                .accessibilityHidden(true)
            Text(isDenied ? "Photos Access Needed" : "Clean & Compress Photos Locally")
                .font(.title3.weight(.semibold))
            Text("Review photos month by month, spot similar shots on device, and move unwanted photos safely to Recently Deleted.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button(isDenied ? "Open Settings" : "Allow Photos Access") {
                if isDenied { viewModel.openSystemSettings() } else { Task { await viewModel.requestPhotosAccess() } }
            }
            .buttonStyle(.borderedProminent)
            .tint(ShrinkrollPalette.slate)
            .frame(minHeight: 44)
        }
        .padding()
    }

    private func authorizedContent(bindable: Bindable<AppViewModel>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if viewModel.authState == .limited {
                    CalmBannerView(
                        systemImage: "photo.badge.plus",
                        title: "Limited Photos Access",
                        message: "Only selected photos are visible to Shrinkroll.",
                        tint: ShrinkrollPalette.slate,
                        actionTitle: "Select More Photos…",
                        action: { viewModel.presentLimitedLibraryPicker() }
                    )
                }

                Picker("Photo Tool", selection: bindable.selectedPhotosSegment) {
                    ForEach(PhotosSegment.allCases) { segment in
                        Text(segment.title).tag(segment)
                    }
                }
                .pickerStyle(.segmented)

                switch viewModel.selectedPhotosSegment {
                case .triage: triageSection
                case .similarAndScreenshots: similarAndScreenshotsSection
                case .largePhotos: largePhotosSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .onAppear {
            if selectedMonthKey == nil { selectedMonthKey = viewModel.triageModel.months.first }
        }
    }

    private var triageSection: some View {
        let months = viewModel.triageModel.months
        let activeMonth = selectedMonthKey.flatMap { months.contains($0) ? $0 : nil } ?? months.first
        let current = viewModel.triageModel.currentItem(inMonth: activeMonth)
        let queuedCount = viewModel.triageModel.queuedAssetIDs.count

        return VStack(alignment: .leading, spacing: 14) {
            if !months.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(months, id: \.self) { month in
                            let isSelected = activeMonth == month
                            Button { selectedMonthKey = month } label: {
                                Text(formatMonthKey(month))
                                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Color.white : ShrinkrollPalette.slate)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(isSelected ? ShrinkrollPalette.slate : ShrinkrollPalette.slate.opacity(0.1), in: Capsule())
                            }
                            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                        }
                    }
                }
            }

            if let item = current {
                triageCard(item: item, photo: viewModel.photos.first { $0.id == item.id }, activeMonth: activeMonth)
            } else {
                ContentUnavailableView(
                    "Month Reviewed",
                    systemImage: "checkmark.circle",
                    description: Text("No undecided photos remain in this month.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }

            HStack(spacing: 10) {
                Button { viewModel.performTriage(.queueForRecentlyDeleted, inMonth: activeMonth) } label: {
                    Label("Queue", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(ShrinkrollPalette.caution)
                .disabled(current == nil)
                .accessibilityLabel("Queue for Recently Deleted")

                Button { viewModel.performTriage(.undo, inMonth: activeMonth) } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").frame(minWidth: 72, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(ShrinkrollPalette.slate)
                .accessibilityLabel("Undo last triage decision")

                Button { viewModel.performTriage(.keep, inMonth: activeMonth) } label: {
                    Label("Keep", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.pine)
                .disabled(current == nil)
                .accessibilityLabel("Keep photo")
            }

            Text("Items move to Photos Recently Deleted (30 days) — nothing is erased immediately.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if queuedCount > 0 {
                Button(role: .destructive) { showDeleteQueuedConfirmation = true } label: {
                    Label("Move \(queuedCount) Queued to Recently Deleted", systemImage: "trash.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.caution)
            }
        }
    }

    private func triageCard(item: TriageItem, photo: PhotoAssetItem?, activeMonth: String?) -> some View {
        let sizeText = item.byteSize.map { DecimalByteFormatter.format($0) } ?? "In iCloud — size unknown"
        let remaining = viewModel.triageModel.remainingCount(inMonth: activeMonth)

        return VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                AssetThumbnailView(
                    assetID: item.id,
                    fallbackSymbol: item.isScreenshot ? "iphone" : "photo.fill",
                    size: CGSize(width: 280, height: 220)
                )
                .frame(maxWidth: .infinity)
                if item.isScreenshot {
                    StatusBadgePill(text: "Screenshot", tint: ShrinkrollPalette.slate).padding(10)
                }
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(photo.map { viewModel.photoDisplayTitle($0) } ?? "Photo").font(.headline)
                    Text("\(sizeText) • \(remaining) left in month")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                if dragOffsetX <= -40 { StatusBadgePill(text: "Queue", tint: ShrinkrollPalette.caution) }
                else if dragOffsetX >= 40 { StatusBadgePill(text: "Keep", tint: ShrinkrollPalette.pine) }
            }
        }
        .padding(14)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
        .offset(x: reduceMotion ? 0 : dragOffsetX)
        .gesture(
            DragGesture(minimumDistance: 16)
                .onChanged { dragOffsetX = $0.translation.width }
                .onEnded { value in
                    dragOffsetX = 0
                    viewModel.handleTriageSwipe(translationX: Double(value.translation.width), inMonth: activeMonth)
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Triage photo, \(sizeText), \(remaining) left in month")
        .accessibilityHint("Use the Queue, Keep, or Undo buttons below, or swipe left to queue and right to keep.")
    }

    private var similarAndScreenshotsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Similar Photo Groups").font(.headline)
                Spacer()
                Button { Task { await viewModel.scanSimilarPhotos() } } label: {
                    if viewModel.isScanningSimilar {
                        ProgressView().frame(minWidth: 44, minHeight: 44)
                    } else {
                        Label("Scan", systemImage: "sparkles.rectangle.stack").frame(minHeight: 44)
                    }
                }
                .buttonStyle(.bordered)
                .tint(ShrinkrollPalette.slate)
                .disabled(viewModel.isScanningSimilar)
            }

            if viewModel.similarGroups.isEmpty {
                CalmBannerView(
                    systemImage: "square.stack.3d.up",
                    title: "On-Device Similarity Scan",
                    message: "Tap Scan to group near-identical photos locally using Apple Vision feature prints.",
                    tint: ShrinkrollPalette.slate
                )
            } else {
                ForEach(viewModel.similarGroups) { similarGroupCard($0) }
            }

            Divider()

            HStack {
                Text("Screenshots").font(.headline)
                Spacer()
                Text("\(viewModel.screenshotPhotos.count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }

            if viewModel.screenshotPhotos.isEmpty {
                Text("No screenshots found in your visible library.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(viewModel.screenshotPhotos.prefix(20)) { shot in
                    HStack(spacing: 12) {
                        AssetThumbnailView(assetID: shot.id, fallbackSymbol: "iphone", size: CGSize(width: 52, height: 52))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(viewModel.photoDisplayTitle(shot)).font(.subheadline.weight(.medium))
                            Text(shot.knownByteSize.map { DecimalByteFormatter.format($0) } ?? "In iCloud — size unknown")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Queue") { viewModel.performTriage(.queueForRecentlyDeleted, itemID: shot.id, inMonth: nil) }
                            .buttonStyle(.bordered)
                            .tint(ShrinkrollPalette.caution)
                            .frame(minHeight: 44)
                    }
                    .padding(10)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private func similarGroupCard(_ group: SimilarPhotoGroup) -> some View {
        let duplicates = group.items.filter { $0.id != group.keeperID }
        let reclaimable = duplicates.reduce(Int64(0)) { $0 + ($1.knownByteSize ?? 0) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                StatusBadgePill(text: "Keeper", tint: ShrinkrollPalette.pine)
                Text("\(group.duplicateIDs.count) similar • ~\(DecimalByteFormatter.format(reclaimable))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(group.items) { member in
                        let isKeeper = member.id == group.keeperID
                        VStack(spacing: 4) {
                            AssetThumbnailView(
                                assetID: member.id,
                                fallbackSymbol: isKeeper ? "star.fill" : "photo",
                                size: CGSize(width: 72, height: 72)
                            )
                            Text(isKeeper ? "Keeper" : (member.knownByteSize.map { DecimalByteFormatter.format($0) } ?? "iCloud"))
                                .font(.caption2.weight(isKeeper ? .semibold : .regular))
                                .foregroundStyle(isKeeper ? ShrinkrollPalette.pine : .secondary)
                        }
                    }
                }
            }

            Button { viewModel.queueDuplicateIDs(group.duplicateIDs) } label: {
                Label("Queue \(group.duplicateIDs.count) Duplicate(s)", systemImage: "trash")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(ShrinkrollPalette.caution)
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
    }

    private var largePhotosSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Large Photos (Largest First)").font(.headline)
            if viewModel.largePhotosSorted.isEmpty {
                ContentUnavailableView("No Photos Found", systemImage: "photo", description: Text("Large photos will appear here for on-device HEIC/JPEG compression."))
            } else {
                ForEach(viewModel.largePhotosSorted.prefix(50)) { photo in
                    let eligibility = viewModel.eligibility(for: photo)
                    let sizeText = photo.knownByteSize.map { DecimalByteFormatter.format($0) } ?? "In iCloud — size unknown"
                    HStack(spacing: 12) {
                        AssetThumbnailView(assetID: photo.id, fallbackSymbol: "photo.fill")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(viewModel.photoDisplayTitle(photo)).font(.subheadline.weight(.semibold))
                            Text("\(sizeText) • \(photo.pixelWidth)×\(photo.pixelHeight)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            if let badge = eligibility.primaryBadge {
                                StatusBadgePill(text: badge, tint: ShrinkrollPalette.caution)
                            }
                        }
                        Spacer()
                        Button("Shrink") { viewModel.preparePhotoCompression(photo) }
                            .buttonStyle(.borderedProminent)
                            .tint(ShrinkrollPalette.pine)
                            .frame(minHeight: 44)
                            .disabled(!eligibility.canCompress || viewModel.isEncoding)
                    }
                    .padding(12)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func formatMonthKey(_ key: String) -> String {
        let parts = key.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month) else {
            return key
        }
        return "\(Calendar.current.shortMonthSymbols[month - 1]) \(year)"
    }
}
