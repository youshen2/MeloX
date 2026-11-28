import SwiftUI
import UniformTypeIdentifiers

struct LocalMusicView: View {
    private enum ImportSelection: Equatable {
        case audio, folder
        case lyrics(Int)

        var types: [UTType] {
            switch self {
            case .audio: [.audio]
            case .folder: [.folder]
            case .lyrics: LocalLyricsDocument.contentTypes
            }
        }
    }

    let player: PlayerStore
    let lyrics: LyricsStore
    var query = ""
    @State private var tracks: [LocalMusicTrack] = []
    @State private var selection = ImportSelection.audio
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
                Button("ui.local_music.import_lyrics", systemImage: "text.bubble") {
                    select(.lyrics(song.id))
                }
                .disabled(busy)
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
            Menu("ui.local_music.add", systemImage: "plus") {
                Button("ui.local_music.scan", systemImage: "folder") { select(.folder) }
                Button("ui.local_music.import", systemImage: "music.note") { select(.audio) }
            }
            .disabled(busy)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: selection.types,
                      allowsMultipleSelection: selection == .audio) { result in
            Task { await handleImport(result) }
        }
        .task { await reload() }
        .alert("ui.error.operation_failed.title", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("ui.common.ok") {} } message: { Text(errorMessage ?? "") }
    }

    private func select(_ selection: ImportSelection) {
        self.selection = selection
        importing = true
    }

    private func handleImport(_ result: Result<[URL], Error>) async {
        busy = true
        defer { busy = false }
        do {
            for url in try result.get() {
                do {
                    switch selection {
                    case .audio: try await LocalMusicLibrary.shared.importFile(url)
                    case .folder:
                        try await LocalMusicLibrary.shared.scan(url)
                        if let id = player.currentSong?.id, LocalMusicLibrary.identifiers.contains(id) {
                            await refreshLyrics(for: id)
                        }
                    case .lyrics(let id):
                        try await LocalMusicLibrary.shared.importLyrics(url, for: id)
                        await refreshLyrics(for: id)
                    }
                } catch { errorMessage = url.lastPathComponent + " · " + error.localizedDescription }
            }
        } catch { errorMessage = error.localizedDescription }
        await reload()
    }

    private func refreshLyrics(for id: Int) async {
        guard let song = player.currentSong, song.id == id else { return }
        await lyrics.load(for: song)
        if player.currentSong?.id == id, lyrics.songID == id {
            player.setNowPlayingLyrics(lyrics.lyrics, for: id)
        }
    }

    private func reload() async {
        do { tracks = try await LocalMusicLibrary.shared.tracks() }
        catch { errorMessage = error.localizedDescription }
    }
}
