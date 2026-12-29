import SwiftUI
import ShrinkrollCore

@main
struct ShrinkrollApp: App {
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
    }
}

private struct RootTabView: View {
    var body: some View {
        TabView {
            NavigationStack {
                ContentUnavailableView(
                    "Videos",
                    systemImage: "film.stack",
                    description: Text("On-device video compression and verified Photos replacement.")
                )
                .navigationTitle("Shrinkroll")
            }
            .tabItem {
                Label("Videos", systemImage: "film.stack")
            }

            NavigationStack {
                ContentUnavailableView(
                    "Photos",
                    systemImage: "photo.on.rectangle.angled",
                    description: Text("Month-by-month triage and large photo compression.")
                )
                .navigationTitle("Photos")
            }
            .tabItem {
                Label("Photos", systemImage: "photo.on.rectangle.angled")
            }

            NavigationStack {
                List {
                    Section("Privacy & Source") {
                        LabeledContent("Data Collected", value: "None")
                        LabeledContent("License", value: "GNU AGPL-3.0")
                        LabeledContent("Presets", value: "\(CompressionPreset.allCases.count) built-in")
                    }
                }
                .navigationTitle("Settings")
            }
            .tabItem {
                Label("Settings", systemImage: "gearshape")
            }
        }
    }
}
