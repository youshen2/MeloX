import SwiftUI

struct MusicReleasesView: View {
    @Environment(NeteaseAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(AppSettings.self) private var settings

    @State private var songs: [Song] = []
    @State private var phase: LoadingPhase = .loading
    @State private var retryCount = 0

    var body: some View {
        List {
            NavigationLink(value: MusicRoute.newAlbums) {
                Label("ui.albums.new.title", systemImage: "opticaldisc")
            }

            Section("ui.music.new_songs") {
                switch phase {
                case .loading:
                    ProgressView("ui.common.loading")
                case .failed(let message):
                    ConnectionUnavailableView(message: message) { retryCount += 1 }
                case .loaded:
                    if songs.isEmpty {
                        ContentUnavailableView("ui.music.no_new_songs", systemImage: "music.note")
                    } else {
                        ForEach(songs) { song in
                            Button {
                                Task { await player.play(song, in: songs) }
                            } label: {
                                TrackRowView(song: song, showsArtwork: true)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .task(id: "\(settings.musicArea)-\(retryCount)") {
            phase = .loading
            await loadSongs()
        }
        .refreshable { await loadSongs() }
    }

    private func loadSongs() async {
        let area = settings.musicArea
        do {
            let loaded = try await api.topSongs(region: HomeMusicRegion(settingValue: area), limit: 100)
            try Task.checkCancellation()
            guard settings.musicArea == area else { return }
            songs = loaded
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, settings.musicArea == area else { return }
            phase = .failed(error.localizedDescription)
        }
    }
}
