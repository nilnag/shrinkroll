import AVKit
import ShrinkrollCore
import SwiftUI
import UIKit

struct CompressionSheetsRouter: View {
    @Environment(AppViewModel.self) private var viewModel
    let sheet: ActiveSheet

    var body: some View {
        switch sheet {
        case let .preEncodeConfirm(c): PreEncodeConfirmationSheet(confirmation: c)
        case let .trim(ctx): TrimRequiredSheet(context: ctx)
        case let .preview(orig, saved, origB, outB, kind, label, hdr, outputIsHDR, outputHDRTransfer, expectedHDR, sourceHDRTransfer, demo, receipt):
            BeforeAfterPreviewSheet(originalURL: orig, savedURL: saved, originalBytes: origB, outputBytes: outB, kind: kind, label: label, wasHDRPreserved: hdr, outputIsHDR: outputIsHDR, outputHDRTransfer: outputHDRTransfer, expectedHDR: expectedHDR, sourceHDRTransfer: sourceHDRTransfer, isDemoSample: demo, receipt: receipt)
        case let .verification(receipt, inspection, capturedGeneration):
            PostSaveVerificationSheet(receipt: receipt, inspection: inspection, capturedGeneration: capturedGeneration)
        case let .defectiveCopy(savedID, origID, reasons): DefectiveCopySheet(savedAssetID: savedID, originalAssetID: origID, reasons: reasons)
        case let .recovery(items): RecoverySheet(initialItems: items)
        }
    }
}

struct PreEncodeConfirmationSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let confirmation: PendingEncodeConfirmation

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(confirmation.title).font(.headline)
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            confirmationBadges
                        }
                    } else {
                        HStack(spacing: 8) {
                            confirmationBadges
                        }
                    }
                    if confirmation.kind == .video && confirmation.intent == .shareCopy {
                        CalmBannerView(
                            systemImage: confirmation.preserveGPS ? "location.fill" : "location.slash.fill",
                            title: confirmation.preserveGPS ? "Location included" : "Location removed",
                            message: "Temporary Share Copy opens in the system Share Sheet. Your original video in Photos remains untouched.",
                            tint: confirmation.preserveGPS ? ShrinkrollPalette.cautionAccent : ShrinkrollPalette.jadeAccent
                        )
                    }
                    if confirmation.kind == .photo {
                        CalmBannerView(
                            systemImage: "photo.badge.checkmark", title: "Photo Compression Details",
                            message: "Photos larger than 2560 px on the longest edge are resized to 2560 px max. HDR gain maps are not carried over into re-encoded still photos.",
                            tint: ShrinkrollPalette.terracottaAccent
                        )
                    }
                    ForEach(confirmation.warnings, id: \.self) { warning in
                        CalmBannerView(systemImage: "exclamationmark.triangle", title: warning.title, message: warning.message, tint: ShrinkrollPalette.cautionAccent)
                    }
                    VStack(spacing: 10) {
                        Button { viewModel.startConfirmPendingEncode(confirmation) } label: {
                            if viewModel.isCheckingConfirmationNetwork {
                                ProgressView().tint(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                            } else {
                                Text(confirmation.intent == .shareCopy ? "Continue & Share Copy" : "Continue & Compress")
                                    .foregroundStyle(Color.white)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                        .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.terracottaButton)
                        .disabled(viewModel.isCheckingConfirmationNetwork)

                        Button(role: .cancel) {
                            viewModel.cancelPendingConfirmation(confirmation.confirmationID)
                            dismiss()
                        } label: {
                            Text("Cancel").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(ShrinkrollPalette.mutedText)
                    }.padding(.top, 8)
                }.padding(16)
            }
            .navigationTitle("Review Before Compressing")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                viewModel.cancelPendingConfirmation(confirmation.confirmationID)
            }
        }
    }

    @ViewBuilder
    private var confirmationBadges: some View {
        if confirmation.kind == .video {
            StatusBadgePill(
                text: confirmation.intent.displayName,
                tint: confirmation.intent == .shareCopy ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.terracottaAccent
            )
        }
        StatusBadgePill(text: confirmation.preset.displayName, tint: ShrinkrollPalette.terracottaAccent)
        if confirmation.kind == .video {
            StatusBadgePill(text: confirmation.codec.displayName, tint: ShrinkrollPalette.jadeAccent)
        }
        if let bytes = confirmation.originalBytes {
            StatusBadgePill(text: DecimalByteFormatter.format(bytes), tint: ShrinkrollPalette.terracottaAccent)
        }
    }
}

struct TrimRequiredSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let context: TrimPromptContext
    @State private var startSeconds: Double = 0
    @State private var endSeconds: Double = 1

    private var allowedSwitches: [CompressionPreset] {
        SafetyGuards.allowedTrimPresetSwitches(intent: context.intent, currentPreset: context.preset)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CalmBannerView(
                        systemImage: "scissors", title: "Clip Exceeds \(context.preset.displayName) Cap",
                        message: context.exceededActualBytes.map {
                            "Encoded copy (\(DecimalByteFormatter.format($0))) exceeded \(DecimalByteFormatter.format(context.targetCapBytes)). Trim to \(formatSeconds(context.maxDurationSeconds)) or shorter to fit cleanly."
                        } ?? "At the 150 kbps minimum quality floor, up to \(formatSeconds(context.maxDurationSeconds)) can fit under \(DecimalByteFormatter.format(context.targetCapBytes)).",
                        tint: ShrinkrollPalette.cautionAccent
                    )
                    if context.intent == .shareCopy {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 8) {
                                shareCopyTrimBadges
                            }
                        } else {
                            HStack(spacing: 8) {
                                shareCopyTrimBadges
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Trim Window: \(formatSeconds(startSeconds)) – \(formatSeconds(endSeconds))")
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                        Slider(value: $startSeconds, in: 0...max(0, context.sourceDuration - 1), step: 1) { Text("Trim Start") }
                            .tint(ShrinkrollPalette.terracottaAccent)
                            .onChange(of: startSeconds) { _, newStart in
                                endSeconds = min(max(newStart + 1, endSeconds), min(context.sourceDuration, newStart + context.maxDurationSeconds))
                            }
                        let minEnd = min(context.sourceDuration, startSeconds + 1)
                        let maxEnd = min(context.sourceDuration, startSeconds + max(1, context.maxDurationSeconds))
                        if maxEnd > minEnd {
                            Slider(value: $endSeconds, in: minEnd...maxEnd, step: 1) { Text("Trim End") }
                                .tint(ShrinkrollPalette.terracottaAccent)
                        }
                    }
                    .padding(12)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Text(
                        context.intent == .shareCopy
                            ? "Shares a trimmed temporary copy while leaving your full-length original video untouched in Photos."
                            : PostSaveVerifier.trimmedWarningMessage
                    )
                    .font(.footnote)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 10) {
                        Button {
                            if let range = TrimRange(startSeconds: startSeconds, endSeconds: endSeconds, sourceDuration: context.sourceDuration) {
                                viewModel.confirmTrimmedVideoCompression(context: context, trimRange: range)
                            }
                        } label: {
                            Text(context.intent == .shareCopy ? "Trim to Fit" : "Compress Trimmed Clip")
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(ShrinkrollPalette.terracottaButton)

                        if allowedSwitches.contains(.email25MB) {
                            Button {
                                viewModel.switchTrimPreset(context: context, to: .email25MB)
                            } label: {
                                Text("Switch to Email 25 MB")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .tint(ShrinkrollPalette.terracottaAccent)
                        }

                        if allowedSwitches.contains(.balanced1080p) {
                            Button {
                                viewModel.switchTrimPreset(context: context, to: .balanced1080p)
                            } label: {
                                Text("Switch to Balanced 1080p Instead")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                            .tint(ShrinkrollPalette.terracottaAccent)
                        }

                        Button(role: .cancel) { dismiss() } label: {
                            Text("Cancel").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(ShrinkrollPalette.mutedText)
                    }
                }.padding(16)
            }
            .navigationTitle("Trim to Fit Cap")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let clamped = TrimRange.clampToMaxDuration(maxDuration: context.maxDurationSeconds, sourceDuration: context.sourceDuration) {
                    startSeconds = clamped.startSeconds; endSeconds = clamped.endSeconds
                }
            }
        }
    }

    @ViewBuilder
    private var shareCopyTrimBadges: some View {
        StatusBadgePill(text: "Share Copy", tint: ShrinkrollPalette.terracottaAccent)
        StatusBadgePill(
            text: context.preserveGPS ? "Location included" : "Location removed",
            tint: context.preserveGPS ? ShrinkrollPalette.cautionAccent : ShrinkrollPalette.jadeAccent,
            systemImage: context.preserveGPS ? "location.fill" : "location.slash.fill"
        )
    }

    private func formatSeconds(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct BeforeAfterPreviewSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let originalURL: URL?; let savedURL: URL?
    let originalBytes: Int64; let outputBytes: Int64
    let kind: MediaKind; let label: String
    let wasHDRPreserved: Bool?; let outputIsHDR: Bool?; let outputHDRTransfer: String?
    let expectedHDR: Bool; let sourceHDRTransfer: String?; let isDemoSample: Bool
    let receipt: VerifiedSaveReceipt?
    @State private var originalPlayer: AVPlayer?; @State private var compressedPlayer: AVPlayer?
    @State private var originalImage: UIImage?; @State private var compressedImage: UIImage?

    private var savedBytes: Int64 { max(0, originalBytes - outputBytes) }
    private var percentSaved: Int { originalBytes > 0 ? Int(((Double(savedBytes) / Double(originalBytes)) * 100).rounded()) : 0 }
    private var paneHeight: CGFloat { horizontalSizeClass == .regular ? 240 : 170 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Text(label).font(.title3.weight(.semibold))
                        Spacer()
                        if isDemoSample { StatusBadgePill(text: "Sample Preview", tint: ShrinkrollPalette.terracottaAccent) }
                        if let hdrInfo = SafetyGuards.hdrDisplayInfo(
                            colorPreserved: wasHDRPreserved,
                            outputIsHDR: outputIsHDR,
                            outputHDRTransfer: outputHDRTransfer,
                            sourceHDRTransfer: sourceHDRTransfer,
                            expectedHDR: expectedHDR
                        ) {
                            let tint: Color = hdrInfo.isPreserved
                                ? ShrinkrollPalette.jadeAccent
                                : (hdrInfo.previewBadge == "SDR Output" ? ShrinkrollPalette.terracottaAccent : ShrinkrollPalette.cautionAccent)
                            StatusBadgePill(text: hdrInfo.previewBadge, tint: tint)
                        }
                    }
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 12) {
                            pane("Before", DecimalByteFormatter.format(originalBytes), ShrinkrollPalette.terracottaAccent, originalPlayer, originalImage)
                            pane("After", DecimalByteFormatter.format(outputBytes), ShrinkrollPalette.jadeAccent, compressedPlayer, compressedImage)
                        }
                    } else {
                        HStack(spacing: 12) {
                            pane("Before", DecimalByteFormatter.format(originalBytes), ShrinkrollPalette.terracottaAccent, originalPlayer, originalImage)
                            pane("After", DecimalByteFormatter.format(outputBytes), ShrinkrollPalette.jadeAccent, compressedPlayer, compressedImage)
                        }
                    }
                    let highContrast = colorSchemeContrast == .increased
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Savings: \(DecimalByteFormatter.format(savedBytes)) (\(percentSaved)% smaller)")
                            .font(.headline).foregroundStyle(ShrinkrollPalette.jadeAccent).monospacedDigit()
                        Text("100% on-device compression • Original remains untouched until you confirm")
                            .font(.footnote).foregroundStyle(ShrinkrollPalette.mutedText)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        ShrinkrollPalette.jadeAccent.opacity(highContrast ? 0.0 : 0.10),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                ShrinkrollPalette.jadeAccent.opacity(highContrast ? 0.68 : 0.32),
                                lineWidth: highContrast ? 1.5 : 1
                            )
                    )
                    Button {
                        if let receipt { viewModel.returnToVerification(for: receipt) } else { dismiss() }
                    } label: {
                        Text(receipt != nil ? "Back to Verification" : "Done")
                            .foregroundStyle(Color.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.terracottaButton)
                }.padding(16)
            }
            .navigationTitle("Compare Original vs. Compressed")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(receipt != nil)
            .onAppear {
                if kind == .video {
                    if let originalURL { originalPlayer = AVPlayer(url: originalURL) }
                    if let savedURL { compressedPlayer = AVPlayer(url: savedURL) }
                } else {
                    if let originalURL { originalImage = UIImage(contentsOfFile: originalURL.path) }
                    if let savedURL { compressedImage = UIImage(contentsOfFile: savedURL.path) }
                }
            }
            .onDisappear {
                originalPlayer?.pause()
                compressedPlayer?.pause()
                AppSystemHelpers.cleanupTempCompareURL(originalURL)
                AppSystemHelpers.cleanupTempCompareURL(savedURL)
            }
        }
    }

    private func pane(_ title: String, _ sizeText: String, _ tint: Color, _ player: AVPlayer?, _ image: UIImage?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let player {
                VideoPlayer(player: player).frame(height: paneHeight).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if let image {
                Image(uiImage: image).resizable().scaledToFill().frame(height: paneHeight).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ZStack {
                    LinearGradient(colors: [tint.opacity(0.26), ShrinkrollPalette.terracottaAccent.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: title == "Before" ? (kind == .video ? "film" : "photo") : "checkmark.seal.fill").font(.largeTitle).foregroundStyle(tint)
                }.frame(height: paneHeight).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(tint)
            Text(sizeText).font(.headline).monospacedDigit()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
    }
}

struct PostSaveVerificationSheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let receipt: VerifiedSaveReceipt
    let inspection: SavedAssetInspection
    let capturedGeneration: UInt64
    @State private var isLoadingCompare = false
    @State private var showTrimmedDeleteSecondConfirm = false
    @State private var isTechDetailsExpanded = false

    var body: some View {
        let details = viewModel.verificationDetails(for: receipt, inspection: inspection)
        let keepBothPrimary = receipt.wasTrimmed || receipt.defaultAction == .keepBoth
        let technicalLines = buildVerificationDiagnostics(details: details)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(details.title).font(.title3.weight(.semibold))
                        if horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize {
                            HStack(spacing: 12) {
                                verificationSummaryPane(
                                    title: "Original",
                                    bytesText: DecimalByteFormatter.format(details.originalBytes),
                                    dimensions: formattedDimensions(width: details.originalPixelWidth, height: details.originalPixelHeight),
                                    tint: ShrinkrollPalette.terracottaAccent
                                )
                                verificationSummaryPane(
                                    title: "Saved Copy",
                                    bytesText: DecimalByteFormatter.format(details.outputBytes),
                                    dimensions: formattedDimensions(width: details.savedPixelWidth, height: details.savedPixelHeight),
                                    tint: ShrinkrollPalette.jadeAccent
                                )
                            }
                            Text("Saves \(DecimalByteFormatter.format(receipt.savedBytes))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ShrinkrollPalette.jadeAccent)
                                .monospacedDigit()
                        } else {
                            Text("\(DecimalByteFormatter.format(details.originalBytes)) → \(DecimalByteFormatter.format(details.outputBytes)) (saves \(DecimalByteFormatter.format(receipt.savedBytes)))")
                                .font(.subheadline.weight(.medium)).foregroundStyle(ShrinkrollPalette.jadeAccent).monospacedDigit()
                            if let origDims = formattedDimensions(width: details.originalPixelWidth, height: details.originalPixelHeight),
                               let savedDims = formattedDimensions(width: details.savedPixelWidth, height: details.savedPixelHeight),
                               origDims != savedDims
                            {
                                Text("\(origDims) → \(savedDims)")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(ShrinkrollPalette.mutedText)
                                    .monospacedDigit()
                            }
                        }
                    }
                    if !details.hasRevisionProof {
                        CalmBannerView(
                            systemImage: "lock.shield",
                            title: "Legacy Record — Keep Both Required",
                            message: "Original revision could not be verified for this legacy record. Keep Both is required.",
                            tint: ShrinkrollPalette.cautionAccent
                        )
                    }
                    if receipt.wasTrimmed {
                        CalmBannerView(
                            systemImage: "scissors",
                            title: "Trimmed Copy — Keep Both Recommended",
                            message: receipt.trimmedFootageWarning ?? PostSaveVerifier.trimmedWarningMessage,
                            tint: ShrinkrollPalette.cautionAccent
                        )
                    }
                    CalmBannerView(
                        systemImage: "icloud.and.arrow.up",
                        title: "Recently Deleted Notice",
                        message: PostSaveVerifier.iCloudDeleteWarningMessage,
                        tint: ShrinkrollPalette.terracottaAccent
                    )

                    VStack(alignment: .leading, spacing: 8) {
                        checkRow(details.kind == .video ? "Saved Copy Re-Fetched & Playable" : "Saved Copy Re-Fetched & Decodable", inspection.descriptor.isPlayableOrDecodable)
                        if details.kind == .video {
                            checkRow("Duration Verified", true)
                            if details.hasAudio { checkRow("Playable Audio Track Verified", true) }
                        }
                        checkRow("Size Smaller & Cap Compliant", true)
                        if details.hadCreationDate { checkRow("Creation Date Preserved", true) }
                        if details.hadLocation { checkRow(details.preserveGPS ? "GPS Location Preserved" : "GPS Location Stripped", true) }
                        if details.hadFavorite { checkRow(inspection.favoriteMatched ? "Favorite Preserved" : "Favorite Not Verified", inspection.favoriteMatched) }
                        if details.hadUserAlbums { checkRow(inspection.albumsMatched ? "Album Membership Preserved" : "Album Membership Partially Restored", inspection.albumsMatched) }
                        if let hdrInfo = SafetyGuards.hdrDisplayInfo(
                            colorPreserved: inspection.colorPreserved,
                            outputIsHDR: inspection.outputIsHDR,
                            outputHDRTransfer: inspection.hdrTransferFunction,
                            sourceHDRTransfer: details.sourceHDRTransfer,
                            expectedHDR: details.expectedHDR
                        ) {
                            checkRow(hdrInfo.verificationRow, hdrInfo.isPreserved)
                        }
                        if details.hadCaption {
                            checkRow(details.captionVerifiedOnOS ? "Caption Verified (iOS 27+)" : "Caption Not Carried Over (iOS 17–26 has no public write API)", details.captionVerifiedOnOS)
                        }

                        Divider().padding(.vertical, 2)

                        DisclosureGroup("Technical Details", isExpanded: $isTechDetailsExpanded) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(technicalLines, id: \.self) { line in
                                    Text(line)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(ShrinkrollPalette.mutedText)
                                }
                            }
                            .padding(.top, 4)
                        }
                        .font(.caption.weight(.semibold))
                        .tint(ShrinkrollPalette.terracottaAccent)
                    }
                    .padding(14)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.jadeAccent.opacity(0.38), lineWidth: 1))

                    Button {
                        isLoadingCompare = true
                        Task {
                            await viewModel.openComparisonForVerification(
                                receipt: receipt,
                                inspection: inspection,
                                capturedGeneration: capturedGeneration
                            )
                            isLoadingCompare = false
                        }
                    } label: {
                        if isLoadingCompare { ProgressView().frame(maxWidth: .infinity, minHeight: 44) }
                        else { Label("Compare Original vs. Compressed", systemImage: "rectangle.split.2x1").frame(maxWidth: .infinity, minHeight: 44) }
                    }
                    .buttonStyle(.bordered).tint(ShrinkrollPalette.terracottaAccent)
                    .disabled(isLoadingCompare || viewModel.isDecisionInFlight)

                    CalmBannerView(
                        systemImage: "clock.badge.checkmark",
                        title: "Pending until Recently Deleted is emptied",
                        message: "Reclaimed space remains pending until you empty Photos Recently Deleted (or after 30 days).",
                        tint: ShrinkrollPalette.cautionAccent
                    )

                    if dynamicTypeSize.isAccessibilitySize {
                        decisionButtons(details: details, keepBothPrimary: keepBothPrimary)
                            .padding(.top, 4)
                    }
                }.padding(16)
            }
            .safeAreaInset(edge: .bottom) {
                if !dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: 0) {
                        Divider()
                        decisionButtons(details: details, keepBothPrimary: keepBothPrimary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                    .background(.bar)
                }
            }
            .navigationTitle("Verify Copy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Decide Later") { viewModel.deferVerificationDecision() }
                        .tint(ShrinkrollPalette.terracottaAccent)
                        .disabled(viewModel.isDecisionInFlight)
                }
            }
            .confirmationDialog(
                "Permanently Lose Trimmed-Out Footage?",
                isPresented: $showTrimmedDeleteSecondConfirm,
                titleVisibility: .visible
            ) {
                Button("Move Full Original to Recently Deleted", role: .destructive) {
                    Task { await viewModel.acceptVerifiedDelete(for: receipt, trimmedDeleteConfirmed: true) }
                }
                Button("Keep Both (Recommended)", role: .cancel) {}
            } message: {
                Text(receipt.trimmedFootageWarning ?? PostSaveVerifier.trimmedWarningMessage)
            }
            .interactiveDismissDisabled(true)
        }
    }

    private func verificationSummaryPane(title: String, bytesText: String, dimensions: String?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(bytesText)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
            if let dimensions {
                Text(dimensions)
                    .font(.caption)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.32), lineWidth: 1))
    }

    private func formattedDimensions(width: Int?, height: Int?) -> String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return "\(width)×\(height)"
    }

    private func buildVerificationDiagnostics(details: VerificationDisplayDetails) -> [String] {
        var lines: [String] = [
            "kind=\(details.kind.rawValue) preset=\"\(details.presetLabel)\" codec=\(details.codecLabel)",
            "bytes: original=\(details.originalBytes) saved=\(details.outputBytes) delta=\(receipt.savedBytes)",
            "gps=\(details.preserveGPS ? "preserved" : "stripped") trimmed=\(receipt.wasTrimmed)",
        ]
        if let srcHDR = details.sourceHDRTransfer {
            lines.append("hdr: source=\(srcHDR) saved=\(inspection.hdrTransferFunction ?? "SDR/none")")
        }
        lines.append("captionAPI=\(details.captionVerifiedOnOS ? "iOS27+" : "unavailable_iOS17_26")")
        return lines
    }

    @ViewBuilder
    private func decisionButtons(details: VerificationDisplayDetails, keepBothPrimary: Bool) -> some View {
        VStack(spacing: 8) {
            if !details.hasRevisionProof {
                Button { viewModel.keepBoth(for: receipt.originalAssetID) } label: {
                    Text("Keep Both (Recommended)").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.jadeButton).disabled(viewModel.isDecisionInFlight)
            } else if keepBothPrimary {
                Button { viewModel.keepBoth(for: receipt.originalAssetID) } label: {
                    Text("Keep Both (Recommended)").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.jadeButton).disabled(viewModel.isDecisionInFlight)

                Button(role: .destructive) {
                    if receipt.wasTrimmed {
                        showTrimmedDeleteSecondConfirm = true
                    } else {
                        Task { await viewModel.acceptVerifiedDelete(for: receipt, trimmedDeleteConfirmed: false) }
                    }
                } label: {
                    Text("Move Original to Recently Deleted").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(ShrinkrollPalette.dangerAccent).disabled(viewModel.isDecisionInFlight)
            } else {
                Button(role: .destructive) {
                    Task { await viewModel.acceptVerifiedDelete(for: receipt, trimmedDeleteConfirmed: false) }
                } label: {
                    Text("Move Original to Recently Deleted").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.jadeButton).disabled(viewModel.isDecisionInFlight)

                Button { viewModel.keepBoth(for: receipt.originalAssetID) } label: {
                    Text("Keep Both").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(ShrinkrollPalette.terracottaAccent).disabled(viewModel.isDecisionInFlight)
            }
        }
    }

    private func checkRow(_ text: String, _ passed: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(passed ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.cautionAccent).accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine)
    }
}

struct DefectiveCopySheet: View {
    @Environment(AppViewModel.self) private var viewModel
    let savedAssetID: String; let originalAssetID: String; let reasons: [VerificationFailureReason]
    @State private var isTechnicalExpanded = false

    private var diagnosticLines: [String] {
        reasons.map(SafetyGuards.diagnosticCode)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    CalmBannerView(
                        systemImage: "shield.checkmark",
                        title: "Original Kept Safe",
                        message: "The compressed copy did not pass post-save verification. Your original file in Photos was not touched.",
                        tint: ShrinkrollPalette.cautionAccent
                    )
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Verification Findings").font(.subheadline.weight(.semibold))
                        ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(ShrinkrollPalette.dangerAccent).accessibilityHidden(true)
                                Text(reasonSummary(reason)).font(.footnote).fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if !diagnosticLines.isEmpty {
                            Divider().padding(.vertical, 2)
                            DisclosureGroup("Technical Details", isExpanded: $isTechnicalExpanded) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(diagnosticLines, id: \.self) { code in
                                        Text(code)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(ShrinkrollPalette.mutedText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Button {
                                        UIPasteboard.general.string = diagnosticLines.joined(separator: "\n")
                                    } label: {
                                        Label("Copy Technical Details", systemImage: "doc.on.doc")
                                            .font(.caption.weight(.semibold))
                                            .frame(minHeight: 44)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(ShrinkrollPalette.terracottaAccent)
                                }
                                .padding(.top, 4)
                            }
                            .font(.caption.weight(.semibold))
                            .tint(ShrinkrollPalette.terracottaAccent)
                        }
                    }
                    .padding(14)
                    .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))

                    CalmBannerView(
                        systemImage: "icloud.and.arrow.up",
                        title: "Recently Deleted Notice",
                        message: PostSaveVerifier.iCloudDeleteWarningMessage,
                        tint: ShrinkrollPalette.terracottaAccent
                    )
                    VStack(spacing: 10) {
                        Button(role: .destructive) { Task { await viewModel.deleteDefectiveCopy(savedID: savedAssetID, originalID: originalAssetID, requeue: false) } } label: {
                            Text("Delete Defective Copy").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.borderedProminent).tint(ShrinkrollPalette.dangerButton).disabled(viewModel.isDecisionInFlight)
                        Button { Task { await viewModel.deleteDefectiveCopy(savedID: savedAssetID, originalID: originalAssetID, requeue: true) } } label: {
                            Text("Delete & Retry").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.borderedProminent).tint(ShrinkrollPalette.terracottaButton).disabled(viewModel.isDecisionInFlight)
                        Button { viewModel.keepDefectiveCopyAndOriginal(originalID: originalAssetID) } label: {
                            Text("Keep Both").frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.bordered).tint(ShrinkrollPalette.terracottaAccent).disabled(viewModel.isDecisionInFlight)
                    }
                }.padding(16)
            }
            .navigationTitle("Verification Failed")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(true)
        }
    }

    private func reasonSummary(_ r: VerificationFailureReason) -> String {
        switch r {
        case .missingSavedAsset: "Saved copy could not be found in Photos."
        case .invalidAssetIdentity: "Saved copy identifier did not match a distinct new asset."
        case .notLocal: "Saved copy is not locally available on device."
        case .notPlayableOrDecodable: "Saved copy is not playable or decodable."
        case .zeroOrNegativeOutput: "Saved copy had zero bytes."
        case let .notSmallerThanOriginal(o, s): "Saved copy (\(DecimalByteFormatter.format(o))) was not smaller than original (\(DecimalByteFormatter.format(s)))."
        case let .exceededTargetCap(a, c): "Saved copy (\(DecimalByteFormatter.format(a))) exceeded cap (\(DecimalByteFormatter.format(c)))."
        case .invalidDuration: "Saved video duration could not be verified."
        case let .durationDrift(a, e): String(format: "Video duration drifted (%.1fs vs expected %.1fs).", a, e)
        case .missingSourceVideoTrack: "Source video track metadata was missing."
        case let .videoTrackCountMismatch(a, e): "Video track count mismatch (\(a) vs expected \(e))."
        case .audioDropped: "Playable audio track was missing from the saved video."
        case .creationDateMismatch: "Creation date did not match the original."
        case .locationMismatch: "GPS location was not preserved as requested."
        case .unexpectedLocationRetained: "GPS location remained present despite strip setting."
        case .captionMismatch: "Caption did not match the original."
        case .favoriteMismatch: "Favorite status was not preserved on the saved copy."
        case .albumMembershipMismatch: "User album membership was not fully restored on the saved copy."
        }
    }
}

struct RecoverySheet: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.dismiss) private var dismiss
    let initialItems: [QueueItemRecord]
    private var displayedItems: [QueueItemRecord] { viewModel.recoveryItems.isEmpty ? initialItems : viewModel.recoveryItems }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("These items were interrupted after saving started. Reconcile each saved copy safely without losing originals.")
                        .font(.footnote).foregroundStyle(ShrinkrollPalette.mutedText)
                    ForEach(displayedItems) { recoveryCard(for: $0) }
                }.padding(16)
            }
            .navigationTitle("Recover Saved Items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { dismiss() } label: { Text("Done").frame(minWidth: 44, minHeight: 44) } } }
        }
    }

    @ViewBuilder private func recoveryCard(for record: QueueItemRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(record.job.preset.displayName).font(.headline)
            Text("Original size: \(DecimalByteFormatter.format(record.job.source.originalBytes))")
                .font(.footnote).foregroundStyle(ShrinkrollPalette.mutedText).monospacedDigit()
            switch record.state {
            case .interruptedDuringSave:
                if viewModel.effectivePlaceholderID(for: record) != nil {
                    Text("Check Photos first so you do not create a duplicate if the save already completed.")
                        .font(.caption).foregroundStyle(ShrinkrollPalette.mutedText).fixedSize(horizontal: false, vertical: true)
                    Button { Task { await viewModel.reverifyRecoveredItem(record) } } label: {
                        Text("Check Photos & Reconcile").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.jadeButton)
                    Button { viewModel.retryInterruptedDuringSave(record) } label: { Text("Retry From Start").frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.bordered).tint(ShrinkrollPalette.terracottaAccent)
                } else {
                    Text("A compressed copy may already exist in Photos. Check your library before retrying from start to avoid duplicates.")
                        .font(.caption).foregroundStyle(ShrinkrollPalette.mutedText).fixedSize(horizontal: false, vertical: true)
                    Button { viewModel.retryInterruptedDuringSave(record) } label: {
                        Text("Retry From Start").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.terracottaButton)
                }
            case .interruptedBetweenSaveAndDelete:
                Button { Task { await viewModel.reverifyRecoveredItem(record) } } label: {
                    Text("Re-Verify & Review").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.jadeButton)
                HStack(spacing: 10) {
                    Button { viewModel.keepBoth(for: record.id) } label: { Text("Keep Both").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                    Button { viewModel.markOriginalAlreadyRemoved(for: record.id) } label: { Text("Original Already Removed").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                }
            case .verificationFailed:
                Button { Task { await viewModel.openPendingDecision(record) } } label: {
                    Text("Review Defective Copy").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.cautionButton)
            case .readyForDeletePrompt:
                Button { Task { await viewModel.openPendingDecision(record) } } label: {
                    Text("Review Verified Copy").foregroundStyle(Color.white).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(ShrinkrollPalette.jadeButton)
            default: EmptyView()
            }
        }
        .padding(14)
        .background(ShrinkrollPalette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ShrinkrollPalette.border, lineWidth: 1))
    }
}
