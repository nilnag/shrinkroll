import ShrinkrollCore
import SwiftUI

struct SettingsTrustTabView: View {
    @Environment(AppViewModel.self) private var viewModel
    @Environment(\.openURL) private var openURL

    @State private var showConfirmEmptiedDialog = false

    private static let sourceURL = URL(string: "https://github.com/nilnag/shrinkroll")
    private static let privacyURL = URL(string: "https://nilnag.github.io/shrinkroll/privacy.html")
    private static let supportURL = URL(string: "https://nilnag.github.io/shrinkroll/support.html")
    private static let mailURL = URL(string: "mailto:nilnag@stevenhay.com")
    private static let appStoreReviewURL = URL(string: "https://apps.apple.com")

    var body: some View {
        NavigationStack {
            List {
                savingsSection
                encodingDefaultsSection(bindable: Bindable(viewModel))
                metadataPreservationSection
                privacyAndSourceSection
                moreAppsSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Settings & Trust")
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

    private var savingsSection: some View {
        Section("Storage Savings") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    savingsMetricCard(
                        title: "Pending",
                        value: DecimalByteFormatter.format(viewModel.ledger.pendingBytes),
                        tint: ShrinkrollPalette.slateAccent
                    )
                    savingsMetricCard(
                        title: "Confirmed",
                        value: DecimalByteFormatter.format(viewModel.ledger.confirmedBytes),
                        tint: ShrinkrollPalette.pineAccent
                    )
                }

                Text(viewModel.ledger.formattedPendingSummary(using: DecimalByteFormatter.format))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            if viewModel.ledger.pendingBytes > 0 {
                Button {
                    showConfirmEmptiedDialog = true
                } label: {
                    Label("I Emptied Recently Deleted", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .tint(ShrinkrollPalette.pineAccent)
            }
        }
    }

    private func savingsMetricCard(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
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
                    Text("Turn off to strip location coordinates before saving compressed copies for sharing.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(ShrinkrollPalette.pineButton)
            .frame(minHeight: 44)
        } header: {
            Text("Compression Defaults")
        } footer: {
            Text("HEVC keeps HDR video and produces smaller files. H.264 offers broader legacy compatibility and converts HDR to SDR.")
        }
    }

    private var metadataPreservationSection: some View {
        Section {
            metadataRow(label: "Creation Date", status: "Preserved", preserved: true)
            metadataRow(
                label: "GPS Location",
                status: viewModel.preserveGPS ? "Preserved (ON)" : "Stripped (OFF)",
                preserved: viewModel.preserveGPS
            )
            metadataRow(label: "Favorites", status: "Preserved", preserved: true)
            metadataRow(label: "User-Created Albums", status: "Preserved", preserved: true)
            metadataRow(label: "Captions (iOS 27+)", status: "Preserved", preserved: true)
            metadataRow(label: "Captions (iOS 17–26)", status: "Not carried over — no public write API", preserved: false)
            metadataRow(label: "Shared Album Links", status: "Not carried over", preserved: false)
            metadataRow(label: "Non-Destructive Edit Stacks", status: "Not carried over (current edits baked in)", preserved: false)
        } header: {
            Text("Metadata Preservation")
        } footer: {
            Text("Shrinkroll verifies every saved copy in Photos before offering to move the original to Recently Deleted.")
        }
    }

    private func metadataRow(label: String, status: String, preserved: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: preserved ? "checkmark.circle.fill" : "minus.circle.fill")
                .foregroundStyle(preserved ? ShrinkrollPalette.pineAccent : ShrinkrollPalette.cautionAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.subheadline.weight(.medium))
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(status)")
    }

    private var privacyAndSourceSection: some View {
        Section("Privacy & Open Source") {
            LabeledContent("Privacy Label", value: "Data Not Collected")
            LabeledContent("Processing", value: "100% On-Device")
            LabeledContent("Accounts & Servers", value: "None")
            LabeledContent("License", value: "GNU AGPL-3.0")

            if let sourceURL = Self.sourceURL {
                Link(destination: sourceURL) {
                    LabeledContent("Source Code", value: "github.com/nilnag/shrinkroll")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let privacyURL = Self.privacyURL {
                Link(destination: privacyURL) {
                    Text("Privacy Policy")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let supportURL = Self.supportURL {
                Link(destination: supportURL) {
                    Text("Support Documentation")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            if let mailURL = Self.mailURL {
                Link(destination: mailURL) {
                    LabeledContent("Support Email", value: "nilnag@stevenhay.com")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }

            Button {
                if let url = Self.appStoreReviewURL { openURL(url) }
            } label: {
                Label("Rate on the App Store", systemImage: "star")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
    }

    private var moreAppsSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "car.side")
                    .font(.title3)
                    .foregroundStyle(ShrinkrollPalette.slateAccent)
                    .frame(width: 32, height: 32)
                    .background(
                        ShrinkrollPalette.slateAccent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Glovebook")
                            .font(.subheadline.weight(.semibold))
                        StatusBadgePill(text: "Upcoming", tint: ShrinkrollPalette.slateAccent)
                    }
                    Text("Local-first vehicle maintenance and service logbook by Nil Nag.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        } header: {
            Text("More Apps by Nil Nag")
        } footer: {
            Text("Listed offline with zero network calls or tracking.")
        }
    }
}
