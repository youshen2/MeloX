import Foundation

// Keep section summaries and playback order while the projection owns the full rows.
nonisolated struct LocalMusicAlbum: Identifiable, Sendable {
    let id: Int
    let title: String
    let artist: String
    let playbackIDs: [Int]
    let artworkURL: URL?
    let year: Int?
}

nonisolated struct LocalMusicArtist: Identifiable, Sendable {
    let id: Int
    let name: String
    let playbackIDs: [Int]
    let artworkURL: URL?
    let albumCount: Int
}

nonisolated enum LocalMusicCatalog {
    static func albums(_ tracks: [LocalMusicTrack]) -> [LocalMusicAlbum] {
        Dictionary(grouping: tracks, by: \.albumKey).values.map { tracks in
            let ordered = tracks.sorted(by: LocalMusicTrack.albumOrder)
            let first = ordered[0]
            return LocalMusicAlbum(
                id: first.albumID, title: first.albumName, artist: first.albumArtistName,
                playbackIDs: ordered.map(\.id), artworkURL: ordered.lazy.compactMap(\.artworkURL).first,
                year: ordered.compactMap(\.year).min()
            )
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    static func artists(_ tracks: [LocalMusicTrack]) -> [LocalMusicArtist] {
        Dictionary(grouping: tracks, by: \.artistKey).values.map { tracks in
            let sections = albums(tracks)
            return LocalMusicArtist(
                id: tracks[0].artistID, name: tracks[0].artistName, playbackIDs: sections.flatMap(\.playbackIDs),
                artworkURL: sections.lazy.compactMap(\.artworkURL).first, albumCount: sections.count
            )
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}
