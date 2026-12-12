import Foundation

nonisolated struct LocalLibraryFacet: Identifiable, Equatable, Sendable {
    var id: String
    var label: String
    var count: Int
}
nonisolated struct LocalLibraryColumnSelection: Equatable, Sendable {
    var decades = Set<String>()
    var artists = Set<String>()
    var albums = Set<String>()
}
nonisolated enum LocalLibraryBrowse {
    enum Facet: Equatable, Sendable { case decade, genre, albumArtist, album }
    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func value(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
    private static func decade(_ track: LocalTrack) -> Int? {
        guard let year = track.year, (1000...9999).contains(year) else { return nil }
        return year / 10 * 10
    }
    static func key(_ track: LocalTrack, facet: Facet) -> String {
        switch facet {
        case .decade: return decade(track).map { "decade:\($0)" } ?? "unknown:decade"
        case .genre: return value(track.genre).map { "v:" + normalized($0) } ?? "unknown:genre"
        case .albumArtist: return (value(track.albumArtist) ?? value(track.artist)).map { "v:" + normalized($0) } ?? "unknown:artist"
        case .album:
            let artist = key(track, facet: .albumArtist)
            let album = value(track.album).map(normalized) ?? "unknown:" + track.folderID.uuidString + "/" + (track.relativePath as NSString).deletingLastPathComponent
            return "\(artist.utf8.count):\(artist)\(album.utf8.count):\(album)"
        }
    }
    static func facets(_ tracks: [LocalTrack], field: Facet) -> [LocalLibraryFacet] {
        Dictionary(grouping: tracks, by: { key($0, facet: field) }).map { id, rows in
            let track = rows.min { $0.playbackID < $1.playbackID }!
            let label: String
            switch field {
            case .decade: label = decade(track).map { "\($0)年代" } ?? "未知年代"
            case .genre: label = value(track.genre) ?? "未知流派"
            case .albumArtist: label = (value(track.albumArtist) ?? value(track.artist)) ?? "未知专辑艺术家"
            case .album: label = (value(track.album) ?? "未知专辑") + " · " + ((value(track.albumArtist) ?? value(track.artist)) ?? "未知艺人")
            }
            return LocalLibraryFacet(id: id, label: label, count: rows.count)
        }.sorted {
            if field == .decade {
                if $0.id == "unknown:decade" { return false }
                if $1.id == "unknown:decade" { return true }
            }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
    }
    static func search(_ tracks: [LocalTrack], query: String) -> [LocalTrack] {
        let words = normalized(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return tracks }
        return tracks.filter { track in
            let text = normalized([track.title, track.artist ?? "", track.albumArtist ?? "", track.album ?? "", track.genre ?? "", track.format, track.year.map(String.init) ?? ""].joined(separator: " "))
            return words.allSatisfy { text.contains($0) }
        }
    }
    static func filter(_ tracks: [LocalTrack], selections: Set<String>, field: Facet) -> [LocalTrack] {
        selections.isEmpty ? tracks : tracks.filter { selections.contains(key($0, facet: field)) }
    }
    static func filter(_ tracks: [LocalTrack], selection: LocalLibraryColumnSelection) -> [LocalTrack] {
        filter(filter(filter(tracks, selections: selection.decades, field: .decade), selections: selection.artists, field: .albumArtist), selections: selection.albums, field: .album)
    }
    static func reconcile(_ selection: LocalLibraryColumnSelection, in tracks: [LocalTrack]) -> LocalLibraryColumnSelection {
        var result = selection
        result.decades.formIntersection(Set(facets(tracks, field: .decade).map(\.id)))
        let decades = filter(tracks, selections: result.decades, field: .decade)
        result.artists.formIntersection(Set(facets(decades, field: .albumArtist).map(\.id)))
        let artists = filter(decades, selections: result.artists, field: .albumArtist)
        result.albums.formIntersection(Set(facets(artists, field: .album).map(\.id)))
        return result
    }
}
