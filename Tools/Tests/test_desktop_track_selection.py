"""Compile the desktop selection, playlist request and favorite writer with controlled I/O."""
import unittest

if __package__:
    from . import test_desktop_favorites as favorites
    from .test_desktop_playlist_queue import method
else:
    import test_desktop_favorites as favorites
    from test_desktop_playlist_queue import method

CORE = favorites.CORE
MODELS = favorites.HARNESS[:favorites.HARNESS.index("struct Podcast")]
MODELS = "import Foundation\n" + MODELS[MODELS.index("typealias"):]


class DesktopTrackSelectionTests(unittest.TestCase):
    run_swift = favorites.Favorites.run_swift

    def test_radio_selection_skips_unplayable_programs(self):
        path = CORE.parent / "Features/Explore/DesktopDiscoveryView.swift"
        radio = method(path, "struct DesktopRadioView:")
        setup = radio[radio.index("let playablePrograms"):radio.index("if !playablePrograms.isEmpty")]
        rows = method(path, "ForEach(Array(playablePrograms.enumerated())")
        row = (CORE.parent / "Shared/DesktopTrackRow.swift").read_text()
        self.run_swift(MODELS + row.split("struct DesktopTrackRow:", 1)[0] + r'''
struct PodcastProgram {
    let id: Int
    let playbackSong: Song?
    var radio: Self { self }
}
struct Home { let podcastPrograms: [PodcastProgram] }
struct Model { let home: Home }
@main struct Checks {
    static func main() {
        let a = Song(id: 1, name: "A", artists: [])
        let b = Song(id: 2, name: "B", artists: [])
        let model = Model(home: Home(podcastPrograms: [nil, a, nil, b].enumerated().map {
            PodcastProgram(id: $0.offset, playbackSong: $0.element)
        }))
        var trackSelection = DesktopTrackSelection()
        var clicked = [Int]()
        func ForEach<T>(_ items: [T], id: KeyPath<T, Int>, content: (T) -> Void) {
            items.forEach(content)
        }
        func DesktopTrackRow(song: Song, index: Int, songs: [Song],
                             selection: inout DesktopTrackSelection, sourceID: Int, showsArtwork: Bool) {
            precondition(songs.indices.contains(index) && songs[index] == song)
            selection.select(at: index, in: songs, modifiers: [])
            precondition(selection.ids == [song.id])
            clicked.append(song.id)
        }
''' + setup + rows.replace("$trackSelection", "&trackSelection") + r'''
        precondition(clicked == [a.id, b.id])
    }
}
''')

    def test_selection(self):
        row = (CORE.parent / "Shared/DesktopTrackRow.swift").read_text()
        self.run_swift(MODELS + row.split("struct DesktopTrackRow:", 1)[0] + r'''
@main struct Checks {
    static func main() {
        let songs = (1...6).map { Song(id: $0, name: String($0), artists: []) }
        var selection = DesktopTrackSelection()
        func click(_ index: Int, _ flags: NSEvent.ModifierFlags = []) {
            selection.select(at: index, in: songs, modifiers: flags)
        }
        click(1, .shift)
        precondition(selection.ids == [2])
        click(1)
        precondition(selection.ids == [2])
        click(5, .command)
        precondition(selection.ids == [2, 6])
        click(3, [.command, .shift])
        precondition(selection.ids == [2, 4, 5, 6])
        click(4, .shift)
        precondition(selection.ids == [5, 6])
        click(5, .command)
        precondition(selection.ids == [5])
        click(2, .shift)
        precondition(selection.ids == [3, 4, 5, 6])
        click(3)
        precondition(selection.ids == [4])
        click(3, .command)
        precondition(selection.ids.isEmpty)
        click(0, .shift)
        precondition(selection.ids == [1])
        selection.selectOnly(at: 0, id: 99)
        click(2, [.shift, .command])
        precondition(selection.ids == [3])
        click(99, .command)
        precondition(selection.ids == [3])
        selection.select(at: 6, in: songs + [Song(id: 99, name: "99", artists: [])], modifiers: .command)
        let third = songs[2]
        precondition(selection.targets(for: third, in: songs) == [third])
        precondition(selection.targets(for: third, in: [third, third]) == [third])
        click(0, .command)
        precondition(selection.targets(for: third, in: songs + songs).map(\.id) == [1, 3])
        precondition(selection.targets(for: songs[1], in: songs) == [songs[1]])
        selection.clear()
        precondition(selection.ids.isEmpty)
        click(5, .shift)
        precondition(selection.ids == [6])

        let duplicates = [songs[0], songs[1], songs[2], songs[0], songs[3]]
        selection.select(at: 2, in: duplicates, modifiers: [])
        selection.select(at: 3, in: duplicates, modifiers: .shift)
        precondition(selection.ids == [3, 1])
        precondition(selection.selected(in: Array(duplicates[2...3])).map(\.id) == [3, 1])
        // Full-list actions keep the first visible occurrence of each selected ID.
        precondition(selection.selected(in: duplicates).map(\.id) == [1, 3])
        precondition(selection.targets(for: duplicates[3], in: duplicates).map(\.id) == [1, 3])
        selection.select(at: 3, in: duplicates, modifiers: [])
        selection.select(at: 4, in: duplicates, modifiers: .shift)
        precondition(selection.ids == [1, 4])
        click(1, .shift)
        precondition(selection.ids == [1, 2])

        click(1)
        click(2, .command)
        click(2, .command)
        precondition(selection.selected(in: songs) == [songs[1]])
        click(1, .command)
        precondition(selection.selected(in: songs).isEmpty)
    }
}
''')

    def test_playlist_requests(self):
        api = CORE / "Networking/NeteaseAPI.swift"
        management = CORE / "Networking/NeteaseAPI+PlaylistManagement.swift"
        self.run_swift(MODELS + r'''
enum APIError: Error { case server(statusCode: Int, message: String) }
struct APIStatusResponse { let code: Int; let message: String? = nil }
final class Client {
    var codes = [200, 512, 200, 512]
    var requests = [[String]]()
    func eapi(_ path: String, data: [String: Any], authenticated: Bool) async throws -> APIStatusResponse {
        precondition(authenticated && path == "/api/v1/playlist/manipulate/tracks")
        precondition(data["pid"] as? Int == 42 && data["op"] as? String == "del")
        let json = data["trackIds"] as! String
        requests.append(try JSONDecoder().decode([String].self, from: Data(json.utf8)))
        return APIStatusResponse(code: codes.removeFirst())
    }
}
struct NeteaseAPI {
    let client = Client()
''' + method(management, "    func manipulatePlaylistTracks(") + "\n" + method(api, "    func validate(") + r'''
}
@main struct Checks {
    static func main() async throws {
        let api = NeteaseAPI()
        try await api.manipulatePlaylistTracks(ids: [3, 1], playlistID: 42, operation: "del")
        try await api.manipulatePlaylistTracks(ids: [7], playlistID: 42, operation: "del")
        do {
            try await api.manipulatePlaylistTracks(ids: [4, 5], playlistID: 42, operation: "del")
            fatalError("expected 512")
        } catch APIError.server(512, _) {}
        precondition(api.client.requests == [["3", "1"], ["7"], ["7", "7"], ["4", "5"]])
    }
}
''')

    def test_duplicate_playlist_removal(self):
        view = CORE.parent / "Features/Detail/DesktopPlaylistDetailView.swift"
        removal = method(view, "    private func removeSongs(")
        update = removal[removal.index("            let ids ="):removal.index("            self.playlist =")]
        self.run_swift(MODELS + r'''
@main struct Checks {
    static func main() {
        let refs = ([1] + Array(1...101)).map { TrackReference(id: $0) }
        var updated = Playlist(id: 7, name: "Test", trackCount: refs.count, trackIDs: refs)
        var loadedTrackOffset = 100
        let selected = [1, 2].map { Song(id: $0, name: String($0), artists: []) }
''' + update + r'''
        precondition(loadedTrackOffset == 97, "offset = \(loadedTrackOffset)")
        precondition(updated.trackCount == 99, "count = \(updated.trackCount)")
        precondition(updated.trackIDs.map(\.id) == Array(3...101))
    }
}
''')

    def run_batch(self, checks):
        source = (CORE / "Library/LibraryStore.swift").read_text()
        store = (source[:source.index("    func loadMoreSubscribedPodcasts(")]
                 + source[source.index("    func toggle(song:"):source.index("    func toggle(playlist:")]
                 + source[source.index("    func clearAccountData()"):source.index("    private func setLocalAlbum")]
                 + source[source.index("    private func normalizedSubscribedPodcasts("):source.index("private enum LibraryOperationError")])
        harness = favorites.HARNESS.split("@main struct Checks")[0].replace(
            "var reads = 0", "var requested = [Int]()\n    var reads = 0").replace(
            "writes.append(isLiked)", "requested.append(id)\n        writes.append(isLiked)")
        self.run_swift(store + harness + r'''
@main struct Checks {
    @MainActor static func main() async {
        let api = NeteaseAPI(), settings = AppSettings()
        let store = LibraryStore(api: api, settings: settings)
        let bootstrap = Task { await store.refreshFavorites() }
        while store.favoriteSongs.isEmpty || api.albums == nil { await Task.yield() }
        api.albums!.resume()
        await bootstrap.value
''' + checks + r'''
    }
}
''')

    def test_batch_preserves_newer_toggle(self):
        self.run_batch(r'''
        api.holdWrite = true
        let batch = Task { await store.unlike([song(1), song(2)]) }
        while api.write == nil { await Task.yield() }
        precondition(api.requested == [1])
        api.holdWrite = false
        store.toggle(song: song(2))
        while api.requested.count < 2 { await Task.yield() }
        store.toggle(song: song(2))
        while api.requested.count < 3 { await Task.yield() }
        api.write!.resume()
        await batch.value
        precondition(store.contains(song: song(2)), "newer like overwritten")
        precondition(api.requested == [1, 2, 2] && api.writes == [false, false, true])
''')

    def test_batch_unlike(self):
        self.run_batch(r'''
        api.holdWrite = true
        let batch = Task { await store.unlike([3, 999, 3, 1].map(song)) }
        while api.write == nil { await Task.yield() }
        precondition(api.requested == [3] && store.contains(song: song(1)))
        api.holdWrite = false
        api.write!.resume()
        api.write = nil
        await batch.value
        precondition(api.requested == [3, 1] && api.writes == [false, false])
        precondition(!store.contains(song: song(3)) && !store.contains(song: song(1)))

        api.offline = true
        await store.unlike((4...53).map(song))
        precondition(api.requested == [3, 1, 4])
        precondition(store.contains(song: song(4)) && store.operationErrorMessage != nil)
        api.offline = false

        api.holdWrite = true
        store.toggle(song: song(1))
        while api.write == nil { await Task.yield() }
        let pending = Task { await store.unlike([song(1), song(5)]) }
        await Task.yield()
        api.holdWrite = false
        api.write!.resume()
        api.write = nil
        await pending.value
        precondition(api.requested.suffix(3) == [1, 1, 5])
        precondition(api.writes.suffix(3) == [true, false, false])

        settings.cookie = "second"
        await store.unlike([song(8)])
        precondition(store.contains(song: song(8)) && api.requested.last == 5)
        settings.cookie = "first"

        for logout in [false, true] {
            let count = api.requested.count
            api.holdWrite = true
            let interrupted = Task { await store.unlike([song(logout ? 7 : 6), song(8)]) }
            while api.write == nil { await Task.yield() }
            if logout {
                settings.clearAccount()
                store.clearAccountData()
            } else {
                settings.cookie = "second"
            }
            api.write!.resume()
            api.write = nil
            await interrupted.value
            precondition(api.requested.count == count + 1)
            settings.cookie = "first"
        }
        precondition(store.favoriteSongs.isEmpty)
''')


if __name__ == "__main__":
    unittest.main()
