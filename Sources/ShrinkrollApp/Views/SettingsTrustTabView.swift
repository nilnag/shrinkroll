import ShrinkrollCore
import SwiftUI

struct SettingsTrustTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var showConfirmEmptiedDialog = false

    private static let sourceURL = URL(string: "https://github.com/nilnag/shrinkroll")
    private static let issuesURL = URL(string: "https://github.com/nilnag/shrinkroll/issues")
    private static let securityURL = URL(string: "https://github.com/nilnag/shrinkroll/security")
    private static let privacyURL = URL(string: "https://nilnag.github.io/shrinkroll/privacy.html")
    private static let supportURL = URL(string: "https://nilnag.github.io/shrinkroll/support.html")
    private static let mailURL = URL(string: "mailto:nilnag@stevenhay.com")
    private static let glovebookURL = URL(string: "https://nilnag.github.io/glovebook/")
    private static let studioURL = URL(string: "https://nilnag.github.io/")
    private static let appStoreID: String? = nil
    private static var appStoreReviewURL: URL? {
        guard let id = appStoreID, !id.isEmpty else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(id)?action=write-review")
    }

    var body: some View {
        NavigationStack {
            List {
                savingsAndStorageSection
                encodingDefaultsSection(bindable: Bindable(viewModel))
                portabilityAndMetadataSection
                privacySummarySection
                openSourceAndSupportSection
                ratingSection
                moreAppsSection
            }
            .listStyle(.insetGrouped)
            .frame(maxWidth: horizontalSizeClass == .regular ? 860 : .infinity)
            .frame(maxWidth: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Settings & Trust")
            .navigationBarTitleDisplayMode(dynamicTypeSize.isAccessibilitySize ? .inline : .large)
            .confirmationDialog(
                "Mark Pending Savings as Confirmed?",
                isPresented: $showConfirmEmptiedDialog,
                titleVisibility: .visible
            ) {
                Button("Confirm Emptied Recently Deleted") {
                    viewModel.confirmEmptiedRecentlyDeleted()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This moves \(DecimalByteFormatter.format(viewModel.ledger.pendingBytes)) from Pending to Confirmed after you empty Recently Deleted in Photos.")
            }
        }
    }

    private var savingsAndStorageSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        savingsMetricCard(
                            title: "Pending",
                            value: DecimalByteFormatter.format(viewModel.ledger.pendingBytes),
                            tint: ShrinkrollPalette.cautionAccent
                        )
                        savingsMetricCard(
                            title: "Confirmed",
                            value: DecimalByteFormatter.format(viewModel.ledger.confirmedBytes),
                            tint: ShrinkrollPalette.jadeAccent
                        )
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 12) {
                        savingsMetricCard(
                            title: "Pending",
                            value: DecimalByteFormatter.format(viewModel.ledger.pendingBytes),
                            tint: ShrinkrollPalette.cautionAccent
                        )
                        savingsMetricCard(
                            title: "Confirmed",
                            value: DecimalByteFormatter.format(viewModel.ledger.confirmedBytes),
                            tint: ShrinkrollPalette.jadeAccent
                        )
                    }
                }

                Text(viewModel.ledger.formattedPendingSummary(using: DecimalByteFormatter.format))
                    .font(.footnote)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            if viewModel.ledger.pendingBytes > 0 {
                Button {
                    showConfirmEmptiedDialog = true
                } label: {
                    Label("I Emptied Recently Deleted", systemImage: "checkmark.circle")
                        .foregroundStyle(ShrinkrollPalette.jadeAccent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .tint(ShrinkrollPalette.jadeAccent)
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "iphone.gen3")
                    .foregroundStyle(ShrinkrollPalette.jadeAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("100% On-Device Storage & Processing")
                        .font(.subheadline.weight(.medium))
                    Text("All scanning, similarity grouping, and video or photo encoding run strictly on this device with zero Nil Nag servers, zero accounts, and zero background cloud sync.")
                        .font(.footnote)
                        .foregroundStyle(ShrinkrollPalette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        } header: {
            Text("Storage Savings & On-Device Status")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }

    private func savingsMetricCard(title: String, value: String, tint: Color) -> some View {
        let highContrast = colorSchemeContrast == .increased
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(highContrast ? 0.0 : 0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(highContrast ? 0.68 : 0.32), lineWidth: highContrast ? 1.5 : 1)
        )
    }

    private func encodingDefaultsSection(bindable: Bindable<AppViewModel>) -> some View {
        Section {
            Picker("Default Codec", selection: bindable.defaultCodec) {
                ForEach(VideoCodec.allCases, id: \.self) { codec in
                    Text(codec.displayName).tag(codec)
                }
            }
            .frame(minHeight: 44)

            Toggle(isOn: bindable.preserveGPS) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preserve GPS / Location Metadata")
                    Text("Applies to Save & Free Space library copies. Share Copy always defaults to Location removed with an inline 1-tap toggle.")
                        .font(.footnote)
                        .foregroundStyle(ShrinkrollPalette.mutedText)
                }
            }
            .tint(ShrinkrollPalette.jadeButton)
            .frame(minHeight: 44)
        } header: {
            Text("Compression Defaults")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        } footer: {
            Text("HEVC keeps HDR video and produces smaller files. H.264 offers broader legacy compatibility and converts HDR to SDR.")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }

    private var portabilityAndMetadataSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "square.and.arrow.up.on.square")
                    .foregroundStyle(ShrinkrollPalette.jadeAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Data Export & Portability")
                        .font(.subheadline.weight(.semibold))
                    Text("Outputs write directly to Apple Photos or the system Share Sheet in standard HEVC/H.264 MP4/MOV and HEIC/JPEG formats—zero proprietary vault, zero account, and zero lock-in.")
                        .font(.footnote)
                        .foregroundStyle(ShrinkrollPalette.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)

            metadataRow(label: "Creation Date", status: "Preserved", preserved: true)
            metadataRow(
                label: "GPS Location (Library Save)",
                status: viewModel.preserveGPS ? "Preserved (ON)" : "Stripped (OFF)",
                preserved: viewModel.preserveGPS
            )
            metadataRow(label: "GPS Location (Share Copy)", status: "Location removed by default (1-tap override)", preserved: true)
            metadataRow(label: "Favorites", status: "Preserved", preserved: true)
            metadataRow(label: "User-Created Albums", status: "Preserved", preserved: true)
            metadataRow(label: "Captions (iOS 27+)", status: "Preserved", preserved: true)
            metadataRow(label: "Captions (iOS 17–26)", status: "Not carried over — no public write API", preserved: false)
            metadataRow(label: "Shared Album Links", status: "Not carried over", preserved: false)
            metadataRow(label: "Non-Destructive Edit Stacks", status: "Not carried over (current edits baked in)", preserved: false)
        } header: {
            Text("Data Export & Metadata Preservation")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        } footer: {
            Text("Shrinkroll verifies every saved copy in Photos before offering to move the original to Recently Deleted.")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }

    private func metadataRow(label: String, status: String, preserved: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: preserved ? "checkmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(preserved ? ShrinkrollPalette.jadeAccent : ShrinkrollPalette.cautionAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(ShrinkrollPalette.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(status)")
    }

    private var privacySummarySection: some View {
        Section {
            LabeledContent("Privacy Label", value: "Data Not Collected")
            LabeledContent("Analytics & Ad SDKs", value: "Zero")
            LabeledContent("Accounts & Servers", value: "None")
            Text("PrivacyInfo.xcprivacy declares tracking false and lists only local preferences (CA92.1), local temp file timestamps (C617.1), and free-disk-space pre-checks (E174.1).")
                .font(.footnote)
                .foregroundStyle(ShrinkrollPalette.mutedText)
                .fixedSize(horizontal: false, vertical: true)

            if let privacyURL = Self.privacyURL {
                Link(destination: privacyURL) {
                    Label("Privacy Policy", systemImage: "hand.raised")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        } header: {
            Text("Privacy Summary")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }

    private var openSourceAndSupportSection: some View {
        Section {
            LabeledContent("License", value: "GNU AGPL-3.0")

            if let sourceURL = Self.sourceURL {
                Link(destination: sourceURL) {
                    LabeledContent("Source Code", value: "github.com/nilnag/shrinkroll")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let issuesURL = Self.issuesURL {
                Link(destination: issuesURL) {
                    LabeledContent("GitHub Issues", value: "github.com/nilnag/shrinkroll/issues")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let securityURL = Self.securityURL {
                Link(destination: securityURL) {
                    LabeledContent("Private Vulnerability Reporting", value: "github.com/nilnag/shrinkroll/security")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let supportURL = Self.supportURL {
                Link(destination: supportURL) {
                    Label("Support Documentation", systemImage: "questionmark.circle")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let mailURL = Self.mailURL {
                Link(destination: mailURL) {
                    LabeledContent("Support Email", value: "nilnag@stevenhay.com")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        } header: {
            Text("Open Source & Support")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }

    private var ratingSection: some View {
        Section {
            if let reviewURL = Self.appStoreReviewURL {
                Link(destination: reviewURL) {
                    Label("Rate on the App Store", systemImage: "star")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "star")
                        .foregroundStyle(ShrinkrollPalette.mutedText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rate on the App Store")
                            .font(.subheadline.weight(.medium))
                        Text("Available after App Store launch")
                            .font(.footnote)
                            .foregroundStyle(ShrinkrollPalette.mutedText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Rate on the App Store: Available after App Store launch")
            }
        } footer: {
            Text("One quiet link—never repeat modal prompts.")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }

    private var moreAppsSection: some View {
        Section {
            if let glovebookURL = Self.glovebookURL {
                Link(destination: glovebookURL) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "book.closed.fill")
                            .font(.title3)
                            .foregroundStyle(ShrinkrollPalette.jadeAccent)
                            .frame(width: 32, height: 32)
                            .background(
                                ShrinkrollPalette.jadeAccent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text("Glovebook")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                StatusBadgePill(text: "Nil Nag", tint: ShrinkrollPalette.jadeAccent)
                            }
                            Text("Local-first vehicle maintenance, fuel efficiency, and service logbook.")
                                .font(.footnote)
                                .foregroundStyle(ShrinkrollPalette.mutedText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ShrinkrollPalette.terracottaAccent)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .padding(.vertical, 2)
                }
            }

            if let studioURL = Self.studioURL {
                Link(destination: studioURL) {
                    LabeledContent("Nil Nag Studio", value: "nilnag.github.io")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        } header: {
            Text("More Apps by Nil Nag")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        } footer: {
            Text("Listed offline with zero network calls or tracking.")
                .foregroundStyle(ShrinkrollPalette.mutedText)
        }
    }
}
