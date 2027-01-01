import SwiftUI
import UniformTypeIdentifiers

struct MusicSourceSettingsView: View {
    private let library = MusicSourceLibrary.shared
    @State private var importing = false
    @State private var candidate: MusicSourcePackage?
    #if os(macOS)
    @State private var editing: MusicSourcePackage?
    #endif
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("ui.sources.title") {
                ForEach(library.packages) { package in
                    HStack {
                        Toggle(package.manifest.name, isOn: Binding(
                            get: { !library.disabled.contains(package.id) },
                            set: { library.setEnabled($0, id: package.id) }
                        ))
                        #if os(macOS)
                        Button("ui.sources.configure", systemImage: "info.circle") { editing = package }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                        #else
                        NavigationLink {
                            MusicSourceEditor(package: package)
                        } label: {
                            Label("ui.sources.configure", systemImage: "info.circle")
                        }
                        .navigationLinkIndicatorVisibility(.hidden)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        #endif
                    }
                }
                Button("ui.sources.import", systemImage: "square.and.arrow.down") { importing = true }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("ui.sources.title")
        #if os(macOS)
        .sheet(item: $editing) { package in
            NavigationStack { MusicSourceEditor(package: package) }
                .frame(minWidth: 420, minHeight: 380)
        }
        #endif
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "meisource") ?? .data]) { result in
            do { candidate = try MusicSourcePackage(url: result.get()) }
            catch { errorMessage = error.localizedDescription }
        }
        .confirmationDialog("ui.sources.install", isPresented: Binding(
            get: { candidate != nil }, set: { if !$0 { candidate = nil } }
        ), titleVisibility: .visible, presenting: candidate) { package in
            Button("ui.sources.install") {
                do { try library.install(package) } catch { errorMessage = error.localizedDescription }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { package in
            Text(verbatim: package.manifest.name + " " + package.manifest.version + "\n" + package.manifest.permissions.network.joined(separator: ", "))
        }
        .alert("ui.error.operation_failed.title", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("ui.common.ok") {} } message: { Text(errorMessage ?? "") }
    }
}

private struct MusicSourceEditor: View {
    @Environment(\.dismiss) private var dismiss
    let package: MusicSourcePackage
    @State private var loginMethod: MusicSourceLoginMethod?
    @State private var values: [String: String] = [:]
    @State private var errorMessage: String?

    var body: some View {
        Form {
            LabeledContent("ui.sources.version", value: package.manifest.version)
            if !package.loginMethods.isEmpty {
                MusicSourceAccountSection(package: package, method: $loginMethod)
            }
            Section("ui.sources.network") {
                ForEach(package.manifest.permissions.network, id: \.self) { Text(verbatim: $0) }
            }
            ForEach(package.manifest.config ?? []) { field in
                let binding = Binding(get: { values[field.key] ?? "" }, set: { values[field.key] = $0 })
                if field.secret == true {
                    SecureField(field.label, text: binding)
                } else {
                    TextField(field.label, text: binding)
                }
            }
            if !MusicSourceLibrary.shared.builtInDigests.contains(package.digest) {
                Button("ui.sources.remove", role: .destructive) {
                    do { try MusicSourceLibrary.shared.remove(package); dismiss() }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
        }
        .formStyle(.grouped)
        .navigationTitle(package.manifest.name)
        .sheet(item: $loginMethod) { method in
            MusicSourceSignInView(package: package, method: method) {
                loginMethod = nil
            }
        }
        .toolbar {
            #if os(macOS)
            ToolbarItem(placement: .cancellationAction) { Button("ui.common.cancel") { dismiss() } }
            #endif
            ToolbarItem(placement: .confirmationAction) {
                Button("ui.common.done") {
                    do { try MusicSourceLibrary.shared.saveConfiguration(values, for: package); dismiss() }
                    catch { errorMessage = error.localizedDescription }
                }
            }
        }
        .onAppear {
            do { values = try MusicSourceConfiguration.read(package) }
            catch { errorMessage = error.localizedDescription }
        }
    }
}
