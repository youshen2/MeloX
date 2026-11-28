import SwiftUI
import UniformTypeIdentifiers

struct LocalMusicView: View {
    let player: PlayerStore
    var query = ""
    @State private var tracks: [LocalMusicTrack] = []
    @State private var importing = false
    @State private var busy = false
    @State private var errorMessage: String?

    private var filtered: [Song] {
        tracks.map(\.song).filter { song in
            query.isEmpty || [song.name, song.artistText, song.album?.name ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        let songs = filtered
        List(songs) { song in
            Button {
                Task { await player.play(song, in: songs) }
            } label: {
                VStack(alignment: .leading) {
                    Text(song.name)
                    if !song.artistText.isEmpty {
                        Text(song.artistText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("ui.local_music.remove", systemImage: "trash", role: .destructive) {
                    Task {
                        do { try await LocalMusicLibrary.shared.remove(song.id) }
                        catch { errorMessage = error.localizedDescription }
                        await reload()
                    }
                }
            }
        }
        .overlay {
            if busy { ProgressView() }
            else if tracks.isEmpty {
                ContentUnavailableView("ui.local_music.title", systemImage: "music.note",
                                       description: Text("ui.local_music.empty"))
            } else if songs.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .toolbar {
            Button("ui.local_music.import", systemImage: "plus") { importing = true }
                .disabled(busy)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            Task {
                busy = true
                defer { busy = false }
                do {
                    for url in try result.get() {
                        do { try await LocalMusicLibrary.shared.importFile(url) }
                        catch { errorMessage = url.lastPathComponent + " · " + error.localizedDescription }
                    }
                } catch { errorMessage = error.localizedDescription }
                await reload()
            }
        }
        .task { await reload() }
        .alert("ui.error.operation_failed.title", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("ui.common.ok") {} } message: { Text(errorMessage ?? "") }
    }

    private func reload() async {
        do { tracks = try await LocalMusicLibrary.shared.tracks() }
        catch { errorMessage = error.localizedDescription }
    }
}
