import AVKit
import ShrinkrollCore
import SwiftUI

struct CompressionSheetsRouter: View {
    @Environment(AppViewModel.self) private var viewModel
    let sheet: ActiveCompressionSheet

    var body: some View {
        switch sheet {
        case let .confirmEncode(confirmation): PreEncodeConfirmationSheet(confirmation: confirmation)
        case let .trimRequired(context): TrimRequiredSheet(context: context)
        case let .preview(context): BeforeAfterPreviewSheet(context: context)
        case let .postSaveVerification(context): PostSaveVerificationSheet(context: context)
        case .recovery: RecoverySheet()
        }
    }
}

struct PreEncodeConfirmationSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    let confirmation: PendingEncodeConfirmation

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(confirmation.title).font(.headline)
                    HStack(spacing: 8) {
                        StatusBadgePill(text: confirmation.preset.displayName, tint: ShrinkrollPalette.slate)
                        StatusBadgePill(text: confirmation.codec.displayName, tint: ShrinkrollPalette.pine)
                        if let bytes = confirmation.originalBytes {
                            StatusBadgePill(text: DecimalByteFormatter.format(bytes), tint: ShrinkrollPalette.slate)
                        }
                    }
                    ForEach(confirmation.warnings, id: \.self) { warning in
                        CalmBannerView(
                            systemImage: "exclamationmark.triangle",
                            title: warning.title,
                            message: warning.message,
                            tint: ShrinkrollPalette.caution
                        )
                    }
                    VStack(spacing: 10) {
                        Button { viewModel.confirmPendingEncode(confirmation) } label: {
                            Text("Continue & Compress").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ShrinkrollPalette.pine)

                        Button("Cancel", role: .cancel) { dismiss() }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .padding(.top, 8)
                }
                .padding(16)
            }
            .navigationTitle("Review Before Compressing")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct TrimRequiredSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    let context: TrimPromptContext

    @State private var startSeconds: Double = 0
    @State private var endSeconds: Double = 1

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CalmBannerView(
                        systemImage: "scissors",
                        title: "Clip Exceeds \(context.preset.displayName) Cap",
                        message: "At the minimum quality floor, up to \(formatSeconds(context.maxDurationSeconds)) can fit under \(DecimalByteFormatter.format(context.targetCapBytes)).",
                        tint: ShrinkrollPalette.caution
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Trim Window: \(formatSeconds(startSeconds)) – \(formatSeconds(endSeconds))")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()

                        let maxStart = max(0, context.sourceDuration - 1)
                        Slider(value: $startSeconds, in: 0...maxStart, step: 1) { Text("Trim Start") }
                            .onChange(of: startSeconds) { _, newStart in
                                let maxEnd = min(context.sourceDuration, newStart + context.maxDurationSeconds)
                                endSeconds = min(max(newStart + 1, endSeconds), maxEnd)
                            }

                        let minEnd = min(context.sourceDuration, startSeconds + 1)
                        let maxEnd = min(context.sourceDuration, startSeconds + max(1, context.maxDurationSeconds))
                        if maxEnd > minEnd {
                            Slider(value: $endSeconds, in: minEnd...maxEnd, step: 1) { Text("Trim End") }
                        }
                    }
                    .padding(12)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Text(PostSaveVerifier.trimmedWarningMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 10) {
                        Button {
                            if let range = TrimRange(startSeconds: startSeconds, endSeconds: endSeconds, sourceDuration: context.sourceDuration),
                               let video = viewModel.videos.first(where: { $0.id == context.id })
                            {
                                dismiss()
                                viewModel.prepareVideoCompression(video, trimRange: range)
                            }
                        } label: {
                            Text("Compress Trimmed Clip").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ShrinkrollPalette.pine)

                        Button {
                            viewModel.selectedPreset = .balanced1080p
                            dismiss()
                        } label: {
                            Text("Switch to Balanced 1080p Instead").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(ShrinkrollPalette.slate)

                        Button("Cancel", role: .cancel) { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Trim to Fit Cap")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let clamped = TrimRange.clampToMaxDuration(maxDuration: context.maxDurationSeconds, sourceDuration: context.sourceDuration) {
                    startSeconds = clamped.startSeconds
                    endSeconds = clamped.endSeconds
                }
            }
        }
    }

    private func formatSeconds(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct BeforeAfterPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let context: PreviewComparisonContext

    @State private var originalPlayer: AVPlayer?
    @State private var compressedPlayer: AVPlayer?

    private var savedBytes: Int64 { max(0, context.originalBytes - context.compressedBytes) }
    private var percentSaved: Int {
        guard context.originalBytes > 0 else { return 0 }
        return Int(((Double(savedBytes) / Double(context.originalBytes)) * 100).rounded())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(context.title).font(.title3.weight(.semibold))
                        Spacer()
                        if context.isSamplePreview {
                            StatusBadgePill(text: "Sample Preview", tint: ShrinkrollPalette.slate)
                        }
                    }

                    HStack(spacing: 12) {
                        comparisonPane(label: "Before", sizeText: DecimalByteFormatter.format(context.originalBytes), tint: ShrinkrollPalette.slate, player: originalPlayer)
                        comparisonPane(label: "After", sizeText: DecimalByteFormatter.format(context.compressedBytes), tint: ShrinkrollPalette.pine, player: compressedPlayer)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Estimated Savings: \(DecimalByteFormatter.format(savedBytes)) (\(percentSaved)% smaller)")
                            .font(.headline)
                            .foregroundStyle(ShrinkrollPalette.pine)
                            .monospacedDigit()
                        Text("Preset: \(context.presetLabel) • 100% on-device encode")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ShrinkrollPalette.pine.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button("Done") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(ShrinkrollPalette.slate)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(16)
            }
            .navigationTitle("Before & After")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let url = context.originalURL { originalPlayer = AVPlayer(url: url) }
                if let url = context.compressedURL { compressedPlayer = AVPlayer(url: url) }
            }
            .onDisappear {
                originalPlayer?.pause()
                compressedPlayer?.pause()
            }
        }
    }

    private func comparisonPane(label: String, sizeText: String, tint: Color, player: AVPlayer?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let player {
                VideoPlayer(player: player)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ZStack {
                    LinearGradient(
                        colors: [tint.opacity(0.28), ShrinkrollPalette.slate.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: label == "Before" ? "film" : "checkmark.seal.fill")
                        .font(.largeTitle)
                        .foregroundStyle(tint)
                }
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(tint)
            Text(sizeText).font(.headline).monospacedDigit()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
    }
}

struct PostSaveVerificationSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    let context: PostSaveVerificationContext

    var body: some View {
        let keepBothPrimary = context.receipt.defaultAction == .keepBoth
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.title).font(.title3.weight(.semibold))
                        Text("\(DecimalByteFormatter.format(context.originalBytes)) → \(DecimalByteFormatter.format(context.outputBytes)) (saves \(DecimalByteFormatter.format(context.receipt.savedBytes)))")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(ShrinkrollPalette.pine)
                            .monospacedDigit()
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        checklistRow("Saved Copy Re-Fetched & Playable")
                        checklistRow("Duration Verified")
                        if context.hasAudio { checklistRow("Playable Audio Track Verified") }
                        checklistRow("Size Smaller & Cap Compliant")
                        if context.hadCreationDate { checklistRow("Creation Date Preserved") }
                        if context.hadLocation {
                            checklistRow(context.preserveGPS ? "GPS Location Preserved" : "GPS Location Stripped")
                        }
                        if context.hadAlbumsOrFavorite { checklistRow("Album Membership & Favorite Preserved") }
                        checklistRow(
                            context.captionVerifiedOnOS
                                ? "Caption Verified (iOS 27+)"
                                : "Caption Note: iOS 17–26 has no public caption write API"
                        )
                    }
                    .padding(14)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.pine.opacity(0.35), lineWidth: 1))

                    if let trimWarning = context.receipt.trimmedFootageWarning {
                        CalmBannerView(systemImage: "scissors", title: "Trimmed Copy — Keep Both Recommended", message: trimWarning, tint: ShrinkrollPalette.caution)
                    }
                    CalmBannerView(systemImage: "icloud.and.arrow.up", title: "Recently Deleted Notice", message: PostSaveVerifier.iCloudDeleteWarningMessage, tint: ShrinkrollPalette.slate)

                    VStack(spacing: 10) {
                        if keepBothPrimary {
                            Button { viewModel.keepBoth(for: context.receipt.originalAssetID) } label: {
                                Text("Keep Both (Recommended)").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ShrinkrollPalette.pine)

                            Button(role: .destructive) { Task { await viewModel.acceptVerifiedDelete(for: context.receipt) } } label: {
                                Text("Move Original to Recently Deleted").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button(role: .destructive) { Task { await viewModel.acceptVerifiedDelete(for: context.receipt) } } label: {
                                Text("Move Original to Recently Deleted").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ShrinkrollPalette.pine)

                            Button { viewModel.keepBoth(for: context.receipt.originalAssetID) } label: {
                                Text("Keep Both").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .tint(ShrinkrollPalette.slate)
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
            .navigationTitle("Post-Save Verification")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func checklistRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(ShrinkrollPalette.pine)
                .accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

struct RecoverySheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("These items were interrupted after saving started. Re-verify the saved copy without re-encoding, or keep both.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    ForEach(viewModel.recoveryItems) { record in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(record.job.preset.displayName).font(.headline)
                            Text("Original size: \(DecimalByteFormatter.format(record.job.source.originalBytes))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)

                            Button { Task { await viewModel.reverifyRecoveredItem(record) } } label: {
                                Text("Re-Verify & Review").frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(ShrinkrollPalette.pine)

                            HStack(spacing: 10) {
                                Button("Keep Both") { viewModel.keepBoth(for: record.id) }
                                    .buttonStyle(.bordered)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                Button("Original Already Removed") { viewModel.markOriginalAlreadyRemoved(for: record.id) }
                                    .buttonStyle(.bordered)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                        .padding(14)
                        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
                    }
                }
                .padding(16)
            }
            .navigationTitle("Recover Saved Items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.frame(minHeight: 44) }
            }
        }
    }
}
