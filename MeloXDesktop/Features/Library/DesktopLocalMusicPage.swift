import SwiftUI

/// App integration stays separate from the reusable view and standalone preview.
struct DesktopLocalMusicPage: View {
    @Environment(DesktopAppModel.self) private var model
    var albumID: Int? = nil
    var artistID: Int? = nil

    var body: some View {
        DesktopLocalLibraryView(nowPlayingID: model.player.currentSong?.id, initialAlbumID: albumID, initialArtistID: artistID,
                              onImportLyrics: { url, id in
            try await LocalMusicLibrary.shared.importLyrics(url, for: id)
            guard let song = model.player.currentSong, song.id == id else { return }
            await model.lyrics.load(for: song)
            if model.player.currentSong?.id == id, model.lyrics.songID == id {
                model.player.setNowPlayingLyrics(model.lyrics.lyrics, for: id)
            }
        }) { tracks, id in
            let songs = tracks.map(\.song)
            guard let first = songs.first(where: { $0.id == id }) ?? songs.first else { return }
            Task { await model.player.play(first, in: songs) }
        }
    }
}
