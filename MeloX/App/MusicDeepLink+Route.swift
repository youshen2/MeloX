extension MusicDeepLink {
    var route: MusicRoute {
        switch resource {
        case .song: .song(Song(id: id, name: "", artists: []))
        case .playlist: .playlist(Playlist(id: id, name: ""))
        case .album: .album(Album(id: id, name: ""))
        case .artist: .artist(id)
        }
    }
}
