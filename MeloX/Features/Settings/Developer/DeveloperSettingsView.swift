import SwiftUI
#if os(iOS)
import UIKit
#endif

struct DeveloperSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var artworkReportURL: URL?
    @State private var isExportingArtworkReport = false
    @State private var artworkReportError: String?

    var body: some View {
        @Bindable var settings = settings

        Form {
            #if os(iOS)
            if #available(iOS 26.0, *) {
                Section {
                    Button {
                        exportArtworkReport()
                    } label: {
                        Label("ui.settings.developer.artwork.export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(isExportingArtworkReport)
                } footer: {
                    Text("ui.settings.developer.artwork.footer")
                }
            }
            #endif

            Section {
                Toggle(
                    "ui.settings.developer.beatnet_panel",
                    isOn: $settings.beatNetDebugEnabled
                )

                LabeledContent(
                    L10n.string("ui.settings.developer.entry"),
                    value: L10n.string("ui.settings.developer.entry.value")
                )
            } header: {
                Text("ui.settings.developer.debug.section")
            } footer: {
                Text(
                    "ui.settings.developer.debug.footer"
                )
            }
        }
        .navigationTitle("ui.settings.catalog.developer.title")
        .navigationBarTitleDisplayMode(.inline)
        #if os(iOS)
        .sheet(isPresented: Binding(
            get: { artworkReportURL != nil },
            set: { if !$0 { artworkReportURL = nil } }
        )) {
            if let artworkReportURL {
                SystemShareSheet(activityItems: [artworkReportURL])
            }
        }
        .alert("ui.settings.developer.artwork.export_failed", isPresented: Binding(
            get: { artworkReportError != nil },
            set: { if !$0 { artworkReportError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { artworkReportError = nil }
        } message: {
            Text(artworkReportError ?? "")
        }
        #endif
    }

    #if os(iOS)
    @available(iOS 26.0, *)
    private func exportArtworkReport() {
        isExportingArtworkReport = true
        Task {
            defer { isExportingArtworkReport = false }
            await AnimatedArtworkDiagnostics.shared.record(
                "Export: enabled=\(settings.lockScreenFullScreenArtworkEnabled), signedIn=\(!settings.cookie.isEmpty), reduceMotion=\(UIAccessibility.isReduceMotionEnabled), videoAutoplay=\(UIAccessibility.isVideoAutoplayEnabled)"
            )
            do {
                artworkReportURL = try await AnimatedArtworkDiagnostics.shared.export()
            } catch {
                artworkReportError = error.localizedDescription
            }
        }
    }
    #endif
}
