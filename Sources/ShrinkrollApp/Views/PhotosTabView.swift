import ShrinkrollCore
import SwiftUI

struct PhotosTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var selectedMonthKey: String?
    @State private var dragOffsetX: CGFloat = 0
    @State private var showDeleteQueuedConfirmation = false
    @State private var pendingTriageDeleteIDs: [String] = []
    @State private var isBatchSelectingPhotos = false
    @State private var selectedPhotoIDs: Set<String> = []
    @State private var showBatchPhotoDisclosure = false
    @State private var pendingBatchPhotoIDs: [String] = []

    private var usesRegularGrid: Bool {
        horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
    }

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
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 48))
                    .foregroundStyle(ShrinkrollPalette.terracottaAccent)
                    .padding(.top, 36)
                    .accessibilityHidden(true)
                Text(isDenied ? "Photos Access Needed" : "Clean & Compress Photos Locally")
                    .font(.title3.weight(.semibold))
                Text("Review photos month by month, spot similar shots on device, and move unwanted photos safely to Recently Deleted.")
                    .font(.body)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button {
                    if isDenied { viewModel.openSystemSettings() }
                    else { Task { await viewModel.requestPhotosAccess() } }
                } label: {
                    Text(isDenied ? "Open Settings" : "Allow Photos Access")
                        .foregroundStyle(Color.white)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.terracottaButton)
            }
            .frame(maxWidth: 560)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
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
            .frame(maxWidth: usesRegularGrid ? 980 : .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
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
                            let highContrast = colorSchemeContrast == .increased
                            Button { selectedMonthKey = month } label: {
                                Text(formatMonthKey(month))
                                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.white : ShrinkrollPalette.terracottaAccent)
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 44)
                                    .background(
                                        isSelected
                                            ? ShrinkrollPalette.terracottaButton
                                            : ShrinkrollPalette.terracottaAccent.opacity(highContrast ? 0.0 : 0.10),
                                        in: Capsule()
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(
                                            isSelected
                                                ? Color.clear
                                                : ShrinkrollPalette.terracottaAccent.opacity(highContrast ? 0.68 : 0.0),
                                            lineWidth: highContrast && !isSelected ? 1.5 : 0
                                        )
                                    )
                            }
                            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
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
                    .tint(ShrinkrollPalette.terracottaAccent)
                    .accessibilityLabel("Undo last triage decision")

                    Button { viewModel.performTriage(.keep, inMonth: activeMonth) } label: {
                        Label("Keep", systemImage: "checkmark").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.jadeButton)
                    .disabled(current == nil)
                    .accessibilityLabel("Keep photo")
                }

                Text("Items move to Photos Recently Deleted (30 days) — nothing is erased immediately.")
                    .font(.footnote)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)

                if queuedCount > 0 {
                    Button(role: .destructive) {
                        pendingTriageDeleteIDs = viewModel.triageModel.queuedAssetIDs
                        showDeleteQueuedConfirmation = true
                    } label: {
                        Label("Move \(queuedCount) Queued to Recently Deleted", systemImage: "trash.circle")
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.dangerButton)
                }
            }
            .frame(maxWidth: usesRegularGrid ? 640 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func triageCard(item: TriageItem, photo: PhotoAssetItem?, activeMonth: String?) -> some View {
        let sizeText = item.byteSize.map { DecimalByteFormatter.format($0) }
            ?? (photo?.isInCloud == true ? "In iCloud — size unknown" : "Size unavailable")
        let remaining = viewModel.triageModel.remainingCount(inMonth: activeMonth)
        let thumbHeight: CGFloat = usesRegularGrid ? 300 : 220

        return VStack(alignment: .leading, spacing: 12) {
            AssetThumbnailView(
                assetID: item.id,
                fallbackSymbol: item.isScreenshot ? "iphone" : "photo.fill",
                size: CGSize(width: usesRegularGrid ? 420 : 280, height: thumbHeight)
            )
            .overlay(alignment: .topTrailing) {
                if item.isScreenshot {
                    StatusBadgePill(text: "Screenshot", tint: ShrinkrollPalette.terracottaAccent)
                        .background(ShrinkrollPalette.surface, in: Capsule())
                        .padding(10)
                }
            }
            .frame(maxWidth: .infinity)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(photo.map { viewModel.photoDisplayTitle($0) } ?? "Photo").font(.headline)
                    Text("\(sizeText) • \(remaining) left in month")
                        .font(.footnote)
                        .foregroundStyle(ShrinkrollPalette.mutedText)
                        .monospacedDigit()
                }
                Spacer()
                if dragOffsetX <= -40 { StatusBadgePill(text: "Queue", tint: ShrinkrollPalette.cautionAccent) }
                else if dragOffsetX >= 40 { StatusBadgePill(text: "Keep", tint: ShrinkrollPalette.jadeAccent) }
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
                .tint(ShrinkrollPalette.terracottaAccent)
                .disabled(viewModel.isScanningSimilar)
            }

            if viewModel.similarGroups.isEmpty {
                CalmBannerView(
                    systemImage: "square.stack.3d.up",
                    title: "On-Device Similarity Scan",
                    message: "Tap Scan to group near-identical photos locally using Apple Vision feature prints. Tap Keep This One on any sibling to override the chosen keeper.",
                    tint: ShrinkrollPalette.terracottaAccent
                )
            } else {
                ForEach(viewModel.similarGroups) { similarGroupCard($0) }
            }

            Divider()

            HStack {
                Text("Screenshots").font(.headline)
                Spacer()
                Text("\(viewModel.screenshotPhotos.count)").font(.subheadline).foregroundStyle(ShrinkrollPalette.mutedText).monospacedDigit()
            }

            if viewModel.screenshotPhotos.isEmpty {
                Text("No screenshots found in your visible library.").font(.footnote).foregroundStyle(ShrinkrollPalette.mutedText)
            } else if usesRegularGrid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], spacing: 12) {
                    ForEach(viewModel.screenshotPhotos.prefix(20)) { shot in
                        screenshotRow(shot)
                    }
                }
            } else {
                ForEach(viewModel.screenshotPhotos.prefix(20)) { shot in
                    screenshotRow(shot)
                }
            }
        }
    }

    private func screenshotRow(_ shot: PhotoAssetItem) -> some View {
        let isQueued = viewModel.triageModel.decisions[shot.id] == .queueForRecentlyDeleted
        return HStack(spacing: 12) {
            AssetThumbnailView(assetID: shot.id, fallbackSymbol: "iphone", size: CGSize(width: 52, height: 52))
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.photoDisplayTitle(shot)).font(.subheadline.weight(.medium))
                Text(shot.knownByteSize.map { DecimalByteFormatter.format($0) } ?? (shot.isInCloud ? "In iCloud — size unknown" : "Size unavailable"))
                    .font(.caption)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .monospacedDigit()
            }
            Spacer()
            Button {
                viewModel.performTriage(isQueued ? .keep : .queueForRecentlyDeleted, itemID: shot.id, inMonth: nil)
            } label: {
                Text(isQueued ? "Queued" : "Queue")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(isQueued ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.cautionAccent)
        }
        .padding(10)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
    }

    private func similarGroupCard(_ group: SimilarPhotoGroup) -> some View {
        let duplicates = group.items.filter { $0.id != group.keeperID }
        let reclaimable = duplicates.reduce(Int64(0)) { $0 + ($1.knownByteSize ?? 0) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                StatusBadgePill(text: "Keeper", tint: ShrinkrollPalette.jadeAccent, systemImage: "checkmark.seal.fill")
                Text("\(group.duplicateIDs.count) similar • ~\(DecimalByteFormatter.format(reclaimable))")
                    .font(.footnote)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .monospacedDigit()
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(group.items) { member in
                        let isKeeper = member.id == group.keeperID
                        let isQueued = viewModel.triageModel.decisions[member.id] == .queueForRecentlyDeleted
                        VStack(spacing: 6) {
                            ZStack(alignment: .topTrailing) {
                                AssetThumbnailView(
                                    assetID: member.id,
                                    fallbackSymbol: isKeeper ? "star.fill" : "photo",
                                    size: CGSize(width: 96, height: 96)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(
                                            isKeeper ? ShrinkrollPalette.jadeAccent : Color.clear,
                                            lineWidth: 2
                                        )
                                )
                                if isQueued && !isKeeper {
                                    StatusBadgePill(text: "Queued", tint: ShrinkrollPalette.cautionAccent)
                                        .background(ShrinkrollPalette.surface, in: Capsule())
                                        .padding(4)
                                }
                            }

                            Text(member.knownByteSize.map { DecimalByteFormatter.format($0) } ?? "iCloud")
                                .font(.caption2)
                                .foregroundStyle(ShrinkrollPalette.mutedText)
                                .monospacedDigit()

                            if isKeeper {
                                StatusBadgePill(text: "Keeper", tint: ShrinkrollPalette.jadeAccent, systemImage: "checkmark")
                                    .frame(minHeight: 44)
                            } else {
                                Button {
                                    viewModel.selectSimilarGroupKeeper(member.id, in: group.id)
                                } label: {
                                    Text("Keep This One")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                                .tint(ShrinkrollPalette.terracottaAccent)
                                .accessibilityLabel("Keep This One, \(viewModel.photoDisplayTitle(member))")
                            }
                        }
                        .frame(minWidth: 112)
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
                            .foregroundStyle(Color.white)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ShrinkrollPalette.terracottaButton)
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
            } else if usesRegularGrid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 12)], spacing: 12) {
                    ForEach(viewModel.largePhotosSorted.prefix(50)) { photo in
                        largePhotoRow(photo)
                    }
                }
            } else {
                ForEach(viewModel.largePhotosSorted.prefix(50)) { photo in
                    largePhotoRow(photo)
                }
            }
        }
    }

    private func largePhotoRow(_ photo: PhotoAssetItem) -> some View {
        let eligibility = viewModel.eligibility(for: photo)
        let sizeText = photo.knownByteSize.map { DecimalByteFormatter.format($0) } ?? (photo.isInCloud ? "In iCloud — size unknown" : "Size unavailable")
        let dimsText = "\(photo.pixelWidth)×\(photo.pixelHeight)"
        let isSelected = selectedPhotoIDs.contains(photo.id)
        return HStack(spacing: 12) {
            AssetThumbnailView(assetID: photo.id, fallbackSymbol: "photo.fill")
            VStack(alignment: .leading, spacing: 4) {
                Text(viewModel.photoDisplayTitle(photo)).font(.subheadline.weight(.semibold))
                Text("\(sizeText) • \(dimsText)")
                    .font(.caption)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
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
                        .foregroundStyle(isSelected ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.terracottaAccent)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(!eligibility.canCompress || viewModel.isEncoding)
                .accessibilityLabel(isSelected ? "Deselect photo" : "Select photo for batch")
            } else {
                Button {
                    viewModel.preparePhotoCompression(photo)
                } label: {
                    Text("Shrink")
                        .foregroundStyle(Color.white)
                        .frame(minHeight: 44)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(ShrinkrollPalette.terracottaButton)
                .disabled(!eligibility.canCompress || viewModel.isEncoding)
            }
        }
        .padding(12)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.border, lineWidth: isSelected ? 1.5 : 1)
        )
    }

    private func formatMonthKey(_ key: String) -> String {
        let parts = key.split(separator: "-")
        guard parts.count == 2, let year = Int(parts[0]), let month = Int(parts[1]), (1...12).contains(month) else {
            return key
        }
        return "\(Calendar.current.shortMonthSymbols[month - 1]) \(year)"
    }
}
