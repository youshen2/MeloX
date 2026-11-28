import SwiftUI

struct LibraryPlaylistOrderView: View {
    @State private var ordering: PlaylistOrdering

    init(api: NeteaseAPI, library: LibraryStore) {
        _ordering = State(initialValue: PlaylistOrdering(api: api, library: library))
    }

    var body: some View {
        PlaylistOrderSheet(title: "ui.playlists.order.library", load: ordering.playlists,
                           save: ordering.savePlaylists) { playlist in
            VStack(alignment: .leading) {
                Text(verbatim: playlist.name)
                if let creator = playlist.creator {
                    Text(verbatim: creator.nickname).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PlaylistTrackOrderView: View {
    @State private var ordering: PlaylistOrdering
    let playlistID: Int
    let didSave: (Playlist) async -> Void

    init(playlistID: Int, api: NeteaseAPI, library: LibraryStore, didSave: @escaping (Playlist) async -> Void) {
        self.playlistID = playlistID
        self.didSave = didSave
        _ordering = State(initialValue: PlaylistOrdering(api: api, library: library))
    }

    var body: some View {
        PlaylistOrderSheet(title: "ui.playlists.order.tracks") {
            try await ordering.tracks(in: playlistID)
        } save: { originalIDs, ordered in
            try await ordering.saveTracks(in: playlistID, originalIDs: originalIDs, ordered: ordered, didSave: didSave)
        } row: { track in
            VStack(alignment: .leading) {
                Text(verbatim: track.song?.name ?? "#\(track.id)")
                if let song = track.song {
                    Text(verbatim: song.artistText).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
