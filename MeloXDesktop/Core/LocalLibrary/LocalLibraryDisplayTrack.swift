import Foundation

extension LocalTrack {
    nonisolated var displayTrack: LocalMusicTrack {
        LocalMusicTrack(id: Int(playbackID), title: title, artist: artist, album: album,
            durationMS: Int(duration * 1_000), fileExtension: fileURL.pathExtension,
            location: LocalMusicLocation(folderID: folderID, relativePath: relativePath, modified: fileModifiedAt, byteCount: Int(fileSize)),
            albumArtist: albumArtist, trackNumber: trackNumber, discNumber: discNumber, year: year, genre: genre,
            artworkPath: artworkURL?.path, customArtworkPath: customArtworkURL?.path, addedAt: dateAdded)
    }
}
