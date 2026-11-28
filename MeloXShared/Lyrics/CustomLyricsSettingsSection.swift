import SwiftUI

struct CustomLyricsSettingsSection: View {
    @Bindable var settings: AppSettings
    @State private var editing: CustomLyricsSource?

    var body: some View {
        Section("ui.lyrics.source.custom") {
            ForEach(settings.customLyrics.sources) { source in
                HStack {
                    Button {
                        settings.customLyrics.selectedID = source.id
                        settings.lyricsSourcePreference = .custom
                    } label: {
                        HStack {
                            Text(source.name)
                            if settings.lyricsSourcePreference == .custom, settings.customLyrics.selected?.id == source.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Button("ui.custom_lyrics.edit", systemImage: "pencil") { editing = source }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            Button("ui.custom_lyrics.add", systemImage: "plus") { editing = CustomLyricsSource() }
        }
        .sheet(item: $editing) { source in
            CustomLyricsEditor(original: source, settings: settings)
        }
    }
}

private struct CustomLyricsEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: CustomLyricsSource
    let settings: AppSettings

    init(original: CustomLyricsSource, settings: AppSettings) {
        _draft = State(initialValue: original)
        self.settings = settings
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("ui.custom_lyrics.name", text: $draft.name)
                Section {
                    TextField("ui.custom_lyrics.url", text: $draft.template, axis: .vertical)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                } footer: { Text("ui.custom_lyrics.format") }
                if settings.customLyrics.sources.contains(where: { $0.id == draft.id }) {
                    Button("ui.custom_lyrics.remove", role: .destructive) {
                        settings.customLyrics.sources.removeAll { $0.id == draft.id }
                        if settings.customLyrics.sources.isEmpty, settings.lyricsSourcePreference == .custom {
                            settings.lyricsSourcePreference = .automatic
                        }
                        dismiss()
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("ui.lyrics.source.custom")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("ui.common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("ui.common.done") {
                        if let index = settings.customLyrics.sources.firstIndex(where: { $0.id == draft.id }) {
                            settings.customLyrics.sources[index] = draft
                        } else {
                            settings.customLyrics.sources.append(draft)
                        }
                        settings.customLyrics.selectedID = draft.id
                        settings.lyricsSourcePreference = .custom
                        dismiss()
                    }
                    .disabled(!draft.isValid)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 300)
        #endif
    }
}
