import SwiftUI

/// Inline links preserve wrapping and truncation for long, multi-artist credits.
struct DesktopMusicCredits: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var artists: [Artist] = []
    var album: Album? = nil
    var linksEnabled = true
    var opensMainWindow = false
    var color: Color = .secondary

    var body: some View {
        Text(credits)
            .environment(\.openURL, OpenURLAction { url in
                guard let link = MusicDeepLink(url) else { return .discarded }
                let route: DesktopRoute
                switch link.resource {
                case .artist: route = .artist(link.id)
                case .album: route = .album(link.id)
                default: return .discarded
                }
                model.ui.isNowPlayingPresented = false
                if model.ui.path.last != route { model.ui.navigate(to: route) }
                if opensMainWindow { openWindow(id: "main") }
                return .handled
            })
    }

    private var credits: AttributedString {
        var result = AttributedString()
        for artist in artists where !artist.name.isEmpty {
            if !result.characters.isEmpty {
                result += AttributedString(L10n.string("ui.common.artist_separator"))
            }
            result += link(artist.name, kind: .artist, id: artist.id)
        }
        if let album, !album.name.isEmpty {
            if !result.characters.isEmpty {
                result += AttributedString(L10n.string("ui.common.title_detail_separator"))
            }
            result += link(album.name, kind: .album, id: album.id)
        }
        result.swiftUI.foregroundColor = color
        return result
    }

    private func link(_ name: String, kind: MusicDeepLink.Resource, id: Int) -> AttributedString {
        var result = AttributedString(name)
        if linksEnabled, id > 0 {
            result.link = URL(string: "melox://\(kind.rawValue)/\(id)")
        }
        return result
    }
}

extension DesktopMusicCredits {
    init(song: Song?, opensMainWindow: Bool = false, color: Color = .secondary) {
        self.init(
            artists: song?.artists ?? [], album: song?.album,
            linksEnabled: song?.isPodcastProgram == false, opensMainWindow: opensMainWindow, color: color
        )
    }
}
