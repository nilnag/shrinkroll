import ShrinkrollCore
import SwiftUI

struct PhotosTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedMonthKey: String?
    @State private var dragOffsetX: CGFloat = 0
    @State private var showDeleteQueuedConfirmation = false
    @State private var pendingTriageDeleteIDs: [String] = []
    @State private var isBatchSelectingPhotos = false
    @State private var selectedPhotoIDs: Set<String> = []
    @State private var showBatchPhotoDisclosure = false
    @State private var pendingBatchPhotoIDs: [String] = []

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
            .toolbar {
                if viewModel.authState == .authorized || viewModel.authState == .limited {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await viewModel.reloadMediaLibrary() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Refresh photo library")
                        .disabled(viewModel.isLoadingLibrary || viewModel.isEncoding)
                    }
                }
            }
            .confirmationDialog(
                "Move Queued Photos to Recently Deleted?",
                isPresented: $showDeleteQueuedConfirmation,
                titleVisibility: .visible
            ) {
                Button("Move \(pendingTriageDeleteIDs.count) Photo(s) to Recently Deleted", role: .destructive) {
                    let exact = pendingTriageDeleteIDs
                    pendingTriageDeleteIDs = []
                    Task { await viewModel.commitQueuedTriageToRecentlyDeleted(exactIDs: exact) }
                }
                Button("Cancel", role: .cancel) {
                    pendingTriageDeleteIDs = []
                }
            } message: {
                Text(PostSaveVerifier.iCloudDeleteWarningMessage)
            }
            .confirmationDialog(
                "Compress \(pendingBatchPhotoIDs.count) Selected Photo(s)?",
                isPresented: $showBatchPhotoDisclosure,
                titleVisibility: .visible
            ) {
                Button("Continue & Queue \(pendingBatchPhotoIDs.count) Photo(s)") {
                    let ordered = pendingBatchPhotoIDs
                    pendingBatchPhotoIDs = []
                    selectedPhotoIDs.removeAll()
                    isBatchSelectingPhotos = false
                    viewModel.prepareBatchPhotoCompression(ordered)
                }
                Button("Cancel", role: .cancel) {
                    pendingBatchPhotoIDs = []
                }
            } message: {
                Text("Photos larger than 2560 px on the longest edge are resized to 2560 px max. HDR gain maps are not carried over into re-encoded still photos.")
            }
        }
    }

    private func authPrompt(isDenied: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48))
                .foregroundStyle(ShrinkrollPalette.slateAccent)
                .accessibilityHidden(true)
            Text(isDenied ? "Photos Access Needed" : "Clean & Compress Photos Locally")
                .font(.title3.weight(.semibold))
            Text("Review photos month by month, spot similar shots on device, and move unwanted photos safely to Recently Deleted.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button {
                if isDenied { viewModel.openSystemSettings() }
                else { Task { await viewModel.requestPhotosAccess() } }
            } label: {
                Text(isDenied ? "Open Settings" : "Allow Photos Access")
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(ShrinkrollPalette.slateButton)
        }
        .padding()
    }

    private func authorizedContent(bindable: Bindable<AppViewModel>) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                CompressionStatusBannersView()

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
                                    .foregroundStyle(isSelected ? Color.white : ShrinkrollPalette.slateAccent)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(
                                        isSelected ? ShrinkrollPalette.slateButton : ShrinkrollPalette.slateAccent.opacity(0.1),
                                        in: Capsule()
                                    )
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
                .tint(ShrinkrollPalette.cautionAccent)
                .disabled(current == nil)
                .accessibilityLabel("Queue for Recently Deleted")

                Button { viewModel.performTriage(.undo, inMonth: activeMonth) } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").frame(minWidth: 72, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(ShrinkrollPalette.slateAccent)
                .accessibilityLabel("Undo last triage decision")

                Button { viewModel.performTriage(.keep, inMonth: activeMonth) } label: {
                    Label("Keep", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.pineButton)
                .disabled(current == nil)
                .accessibilityLabel("Keep photo")
            }

            Text("Items move to Photos Recently Deleted (30 days) — nothing is erased immediately.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if queuedCount > 0 {
                Button(role: .destructive) {
                    pendingTriageDeleteIDs = viewModel.triageModel.queuedAssetIDs
                    showDeleteQueuedConfirmation = true
                } label: {
                    Label("Move \(queuedCount) Queued to Recently Deleted", systemImage: "trash.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.cautionButton)
            }
        }
    }

    private func triageCard(item: TriageItem, photo: PhotoAssetItem?, activeMonth: String?) -> some View {
        let sizeText = item.byteSize.map { DecimalByteFormatter.format($0) }
            ?? (photo?.isInCloud == true ? "In iCloud — size unknown" : "Size unavailable")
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
                    StatusBadgePill(text: "Screenshot", tint: ShrinkrollPalette.slateAccent).padding(10)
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
                if dragOffsetX <= -40 { StatusBadgePill(text: "Queue", tint: ShrinkrollPalette.cautionAccent) }
                else if dragOffsetX >= 40 { StatusBadgePill(text: "Keep", tint: ShrinkrollPalette.pineAccent) }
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
                        Label("Scan", systemImage: "sparkles.rectangle.stack")
                            .frame(minHeight: 44)
                    }
                }
                .buttonStyle(.bordered)
                .tint(ShrinkrollPalette.slateAccent)
                .disabled(viewModel.isScanningSimilar)
            }

            if viewModel.similarGroups.isEmpty {
                CalmBannerView(
                    systemImage: "square.stack.3d.up",
                    title: "On-Device Similarity Scan",
                    message: "Tap Scan to group near-identical photos locally using Apple Vision feature prints.",
                    tint: ShrinkrollPalette.slateAccent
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
                            Text(shot.knownByteSize.map { DecimalByteFormatter.format($0) } ?? (shot.isInCloud ? "In iCloud — size unknown" : "Size unavailable"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            viewModel.performTriage(.queueForRecentlyDeleted, itemID: shot.id, inMonth: nil)
                        } label: {
                            Text("Queue")
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(ShrinkrollPalette.cautionAccent)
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
                StatusBadgePill(text: "Keeper", tint: ShrinkrollPalette.pineAccent)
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
                                .foregroundStyle(isKeeper ? ShrinkrollPalette.pineAccent : .secondary)
                        }
                    }
                }
            }

            Button { viewModel.queueDuplicateIDs(group.duplicateIDs, keeperID: group.keeperID) } label: {
                Label("Queue \(group.duplicateIDs.count) Duplicate(s)", systemImage: "trash")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(ShrinkrollPalette.cautionAccent)
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
    }

    private var largePhotosSection: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Large Photos (Largest First)").font(.headline)
                Spacer()
                if !viewModel.largePhotosSorted.isEmpty {
                    Button {
                        isBatchSelectingPhotos.toggle()
                        if !isBatchSelectingPhotos { selectedPhotoIDs.removeAll() }
                    } label: {
                        Text(isBatchSelectingPhotos ? "Done" : "Select")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .disabled(viewModel.isEncoding)
                }
            }

            if isBatchSelectingPhotos {
                HStack(spacing: 10) {
                    Text("\(selectedPhotoIDs.count) selected")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    Button {
                        let ordered = viewModel.largePhotosSorted
                            .map(\.id)
                            .filter { selectedPhotoIDs.contains($0) }
                        guard !ordered.isEmpty else { return }
                        pendingBatchPhotoIDs = ordered
                        showBatchPhotoDisclosure = true
                    } label: {
                        Text("Queue Selected")
                            .frame(minHeight: 44)
                            .padding(.horizontal, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.pineButton)
                    .disabled(selectedPhotoIDs.isEmpty || viewModel.isEncoding)
                }
                .padding(12)
                .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ShrinkrollPalette.border, lineWidth: 1)
                )
            }

            if viewModel.largePhotosSorted.isEmpty {
                ContentUnavailableView(
                    "No Photos Found",
                    systemImage: "photo",
                    description: Text("Large photos will appear here for on-device HEIC/JPEG compression.")
                )
            } else {
                ForEach(viewModel.largePhotosSorted.prefix(50)) { photo in
                    let eligibility = viewModel.eligibility(for: photo)
                    let sizeText = photo.knownByteSize.map { DecimalByteFormatter.format($0) } ?? (photo.isInCloud ? "In iCloud — size unknown" : "Size unavailable")
                    let isSelected = selectedPhotoIDs.contains(photo.id)
                    HStack(spacing: 12) {
                        AssetThumbnailView(assetID: photo.id, fallbackSymbol: "photo.fill")
                        VStack(alignment: .leading, spacing: 4) {
                            Text(viewModel.photoDisplayTitle(photo)).font(.subheadline.weight(.semibold))
                            Text("\(sizeText) • \(photo.pixelWidth)×\(photo.pixelHeight)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            if let badge = eligibility.primaryBadge {
                                StatusBadgePill(text: badge, tint: ShrinkrollPalette.cautionAccent)
                            }
                        }
                        Spacer()
                        if isBatchSelectingPhotos {
                            Button {
                                if isSelected { selectedPhotoIDs.remove(photo.id) }
                                else { selectedPhotoIDs.insert(photo.id) }
                            } label: {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? ShrinkrollPalette.pineAccent : ShrinkrollPalette.slateAccent)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .disabled(!eligibility.canCompress || viewModel.isEncoding)
                            .accessibilityLabel(isSelected ? "Deselect photo" : "Select photo for batch")
                        } else {
                            Button {
                                viewModel.preparePhotoCompression(photo)
                            } label: {
                                Text("Shrink")
                                    .frame(minHeight: 44)
                                    .padding(.horizontal, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ShrinkrollPalette.pineButton)
                            .disabled(!eligibility.canCompress || viewModel.isEncoding)
                        }
                    }
                    .padding(12)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isSelected ? ShrinkrollPalette.pineAccent : ShrinkrollPalette.border, lineWidth: isSelected ? 1.5 : 1)
                    )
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
