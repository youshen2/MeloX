"""Run the desktop library against delayed reads and simulated second-device edits."""
from pathlib import Path
import subprocess
import tempfile
import unittest

CORE = Path(__file__).resolve().parents[2] / "MeloXDesktop/Core"
HARNESS = r'''
import Foundation
enum APIError: Error { case notLoggedIn, invalidResponse }
enum Feature { case podcasts, listeningHistory }
final class AppSettings {
    var cookie = "first"
    func clearAccount() { cookie = "" }
    func isContentFeatureEnabled(_ f: Feature) -> Bool { true }
}
typealias MusicSourceTrackID = Int
typealias PodcastPlaybackMetadata = Int
enum L10n {
    static func format(_ args: Any...) -> String { "error" }
    static func string(_ s: String) -> String { s }
    static func joined(_ a: [String], separatorKey: String) -> String { a.joined() }
}
struct Podcast { let id: Int; var isSubscribed = false }
struct AccountProfile { let id: Int; let nickname = "test" }
struct AccountDetail { let profile: AccountProfile }
struct Page { let podcasts: [Podcast] = []; let totalCount: Int? = nil; let hasMore = false }
func song(_ id: Int) -> Song { Song(id: id, name: String(id), artists: []) }
@MainActor final class NeteaseAPI {
    var ids = Array(1...105)
    var cancelLoaders = false
    var cancelled = Set<String>()
    func checkLoader(_ name: String) throws {
        if cancelLoaders {
            cancelled.insert(name)
            throw CancellationError()
        }
    }
    var reads = 0, writes = [Bool]()
    var offline = false, hold = false, holdWrite = false, holdPage = false
    var albums, snapshot, write, page, collection: CheckedContinuation<Void, Never>?
    func accountProfile() async throws -> AccountProfile {
        if offline { throw URLError(.timedOut) }
        return AccountProfile(id: 1)
    }
    func userDetail(userID: Int) async throws -> AccountDetail { AccountDetail(profile: try await accountProfile()) }
    func userPlaylists(userID: Int) async throws -> [Playlist] { [Playlist(id: 7, name: "Likes")] }
    func subscribedAlbums() async throws -> [Album] {
        try checkLoader("albums")
        await withCheckedContinuation { albums = $0 }
        return []
    }
    func subscribedArtists() async throws -> [Artist] { try checkLoader("artists"); return [] }
    func recentSongs() async throws -> [Song] { try checkLoader("history"); return [] }
    func subscribedPodcasts(limit: Int) async throws -> Page { try checkLoader("podcasts"); return Page() }
    func likedSongs(userID: Int, likedPlaylistID: Int?, limit: Int) async throws -> (ids: [Int], songs: [Song]) {
        precondition(likedPlaylistID == 7 && limit == 100)
        reads += 1
        let result = ids
        if hold { await withCheckedContinuation { snapshot = $0 } }
        if offline { throw APIError.invalidResponse }
        return (result, result.prefix(limit).map(song))
    }
    func setSongLiked(id: Int, isLiked: Bool) async throws {
        writes.append(isLiked)
        if holdWrite { await withCheckedContinuation { write = $0 } }
        if offline { throw APIError.invalidResponse }
    }
    func songDetailsCollection(ids: [Int], prefetched: [Song]) async throws -> [Song] {
        await withCheckedContinuation { collection = $0 }
        return ids.map(song)
    }
    func songDetailsPage(ids: [Int], offset: Int, limit: Int) async throws -> SongCollectionPage {
        if holdPage { await withCheckedContinuation { page = $0 } }
        if offline { throw APIError.invalidResponse }
        return SongCollectionPage(songs: ids.dropFirst(offset).map(song), nextOffset: ids.count, totalCount: ids.count)
    }
}
extension LibraryStore {
    func waitForWrite(_ id: Int) async {
        while favoriteWrites[id] != nil { await Task.yield() }
    }
}
@main struct Checks {
    @MainActor static func main() async throws {
        let api = NeteaseAPI(), settings = AppSettings()
        var clock = Date(timeIntervalSince1970: 1000)
        let store = LibraryStore(api: api, settings: settings, now: { clock })
        precondition(store.accountDisplayName == "ui.settings.account.loading")
        api.offline = true
        await store.refreshFavorites()
        precondition(store.isLoggedIn && store.favoritesError != nil)
        precondition(store.accountDisplayName == "ui.settings.account.unavailable")
        api.offline = false
        let bootstrap = Task { await store.refreshFavorites() }
        while store.favoriteSongs.isEmpty || api.albums == nil { await Task.yield() }
        precondition(store.favoriteSongs.count == 100 && store.contains(song: song(105)))
        precondition(store.favoritesError == nil && store.accountDisplayName == "test")
        api.albums!.resume()
        await bootstrap.value
        clock.addTimeInterval(29)
        await store.refreshFavorites()
        precondition(api.reads == 1)
        clock.addTimeInterval(1)
        api.holdPage = true
        let page = Task { await store.loadMoreFavoriteSongs() }
        while api.page == nil { await Task.yield() }
        api.ids = [111] + Array(2...105)
        await store.refreshFavorites()
        api.page!.resume()
        await page.value
        precondition(store.favoriteSongs.count == 100 && !store.contains(song: song(1)))
        api.holdPage = false
        await store.loadMoreFavoriteSongs()
        precondition(store.favoriteSongs.map(\.id) == api.ids)
        final class Flag: @unchecked Sendable { var fired = false }
        let flag = Flag()
        withObservationTracking {
            _ = store.favoriteSongs
            _ = store.contains(song: song(111))
            _ = store.favoriteSongsNextOffset
        } onChange: {
            MainActor.assumeIsolated { flag.fired = true }
        }
        await store.refreshFavorites(force: true)
        precondition(api.reads == 3 && !flag.fired)
        clock.addTimeInterval(30)
        api.hold = true
        let reload = Task { await store.refreshFavorites() }
        while api.snapshot == nil { await Task.yield() }
        let concurrent = Task { await store.refreshFavorites() }
        await Task.yield()
        reload.cancel()
        api.holdWrite = true
        store.toggle(song: song(112))
        while api.write == nil { await Task.yield() }
        api.snapshot!.resume()
        await reload.value
        await concurrent.value
        precondition(api.reads == 4)
        precondition(store.favoriteSongs.first?.id == 112 && store.contains(song: song(112)))
        store.toggle(song: song(112))
        api.holdWrite = false
        api.write!.resume()
        while api.writes.count < 2 { await Task.yield() }
        precondition(api.writes == [true, false] && !store.contains(song: song(112)))
        api.offline = true
        api.hold = false
        await store.refreshFavorites(force: true)
        precondition(store.favoriteRefreshError != nil && store.favoriteSongs.map(\.id) == api.ids)
        store.toggle(song: song(113))
        while store.operationErrorMessage == nil { await Task.yield() }
        precondition(!store.contains(song: song(113)))
        store.clearOperationError()
        api.write = nil
        api.holdWrite = true
        let before = api.writes.count
        store.toggle(song: song(114))
        while api.write == nil { await Task.yield() }
        store.toggle(song: song(114))
        api.holdWrite = false
        api.write!.resume()
        await store.waitForWrite(114)
        precondition(Array(api.writes.dropFirst(before)) == [true, false])
        precondition(store.operationErrorMessage != nil && !store.contains(song: song(114)))
        api.offline = false
        precondition(api.reads == 5)
        api.ids = []
        await store.refreshFavorites()
        precondition(store.favoriteRefreshError == nil && store.favoriteSongTotalCount == 0)
        precondition(api.reads == 6)
        clock.addTimeInterval(29)
        await store.refreshFavorites()
        precondition(api.reads == 6)
        api.cancelLoaders = true
        await store.refresh(force: true)
        precondition(api.reads == 7 && store.phase == .loaded && store.errorMessage == nil)
        precondition(api.cancelled == ["albums", "artists", "history", "podcasts"])
        for count in [104, 100] {
            api.ids = Array(1...105)
            await store.refreshFavorites(force: true)
            api.offline = true
            await store.loadMoreFavoriteSongs()
            let failure = store.favoriteSongsLoadMoreError
            precondition(failure != nil)
            api.offline = false
            api.ids = Array(1...count)
            await store.refreshFavorites(force: true)
            precondition(!store.isLoadingMoreFavoriteSongs && store.favoriteSongTotalCount == count)
            if count > 100 {
                precondition(store.hasMoreFavoriteSongs && store.favoriteSongsLoadMoreError == failure)
                await store.loadMoreFavoriteSongs()
            }
            precondition(!store.hasMoreFavoriteSongs && store.favoriteSongsLoadMoreError == nil)
            precondition(store.favoriteSongs.map(\.id) == api.ids)
        }
        api.ids = Array(1...105)
        await store.refreshFavorites(force: true)
        api.page = nil
        api.holdPage = true
        let search = Task { await store.loadRemainingFavoriteSongs() }
        while api.page == nil { await Task.yield() }
        api.ids = Array(1...104) + [106]
        await store.refreshFavorites(force: true)
        precondition(store.favoriteSongsNextOffset == 100 && store.hasMoreFavoriteSongs)
        api.holdPage = false
        api.page!.resume()
        await search.value
        precondition(!store.hasMoreFavoriteSongs && store.favoriteSongs.map(\.id) == api.ids)

        let playback = Task { try await store.favoriteSongsForPlayback() }
        while api.collection == nil { await Task.yield() }
        store.toggle(song: song(106))
        api.collection!.resume()
        let queue = try await playback.value
        precondition(queue.map(\.id) == api.ids)
        precondition(store.favoriteSongs.map(\.id) == Array(1...104) && store.favoriteSongsNextOffset == 104)

        api.collection = nil
        let oldAccount = Task { try await store.favoriteSongsForPlayback() }
        while api.collection == nil { await Task.yield() }
        clock.addTimeInterval(30)
        api.hold = true
        api.snapshot = nil
        api.ids = [111]
        let stale = Task { await store.refreshFavorites() }
        while api.snapshot == nil { await Task.yield() }
        settings.clearAccount()
        store.clearAccountData()
        precondition(store.accountDisplayName == "ui.desktop.sidebar.not_signed_in")
        api.collection!.resume()
        do { _ = try await oldAccount.value; fatalError("Playback survived logout") }
        catch is CancellationError {}
        api.snapshot!.resume()
        await stale.value
        precondition(store.favoriteSongs.isEmpty && !store.contains(song: song(111)))
    }
}
'''


TRANSPORT = r'''
import Foundation
struct AppSettings { let cookie = "" }
enum APIError: Error {
    case emptyResponse(statusCode: Int), invalidResponse, requestEncoding, server(statusCode: Int, message: String)
}
struct NOSLBSResponse: Decodable { let upload: [String] }
enum CloudUploadError: Error { case noUploadServer }

final class Fixture: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replies: [(String, String)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (path, json) = Fixture.replies.removeFirst()
        let url = request.url!
        precondition(url.path == path, "expected \(path), saw \(url.path)")
        client!.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200,
            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: Data(json.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
@MainActor final class NeteaseAPI {
    let client: NeteaseDirectClient
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        client = NeteaseDirectClient(settings: AppSettings(), session: URLSession(configuration: config))
    }
    // METHODS
}
@main struct Checks {
    @MainActor static func main() async throws {
        let api = NeteaseAPI()
        let list = "/eapi/v6/playlist/detail", detail = "/weapi/v3/song/detail"
        let likes = "/eapi/song/like/get"
        func read(_ replies: [(String, String)], _ ids: [Int], _ songs: [Int]) async throws {
            Fixture.replies = replies
            let result = try await api.likedSongs(userID: 1, likedPlaylistID: 7, limit: 100)
            precondition(Fixture.replies.isEmpty && result.ids == ids && result.songs.map(\.id) == songs)
        }
        try await read([(list, #"{"playlist":{"trackCount":0}}"#)], [], [])
        try await read([(list, #"{"playlist":{"trackCount":2,"trackIds":[{"id":2},{"id":1}],"tracks":[{"id":1},{"id":2}]}}"#)], [2,1], [2,1])
        try await read([(list, #"{"playlist":{"trackCount":3,"trackIds":[{"id":2},{"id":1},{"id":3}],"tracks":[{"id":1}]}}"#),
                        (detail, #"{"songs":[{"id":2}]}"#)], [2,1,3], [2,1])
        try await read([(list, #"{"playlist":{"trackCount":1}}"#), (likes, #"{"code":200,"ids":[4]}"#),
                        (detail, ""), (detail, ""), (detail, ""),
                        ("/eapi/v3/song/detail", #"{"songs":[{"id":4}]}"#)], [4], [4])
        try await read([(list, #"{"code":403}"#), (likes, #"{"code":200,"ids":[]}"#)], [], [])
        let cancelled = Task {
            return try await api.songDetailsCollection(ids: [5])
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; fatalError() } catch is CancellationError {}
    }
}
'''


class Favorites(unittest.TestCase):
    def test_transport(self):
        api = (CORE / "Networking/NeteaseAPI.swift").read_text()
        responses = (CORE / "Models/Networking/APIResponses.swift").read_text()
        methods = "".join(api[api.index("    func " + a + "("):api.index(b)] for a, b in [
            ("playlist", "    func album("), ("songDetails", "    func audioMatches("),
            ("songDetailsPage", "    func songComments("), ("likedSongs", "    func userPlaylists("),
            ("validate", "    private func securePlaybackURL(")])
        models = HARNESS[HARNESS.index("typealias"):HARNESS.index("struct Podcast")]
        for name in ("PlaylistDetailResponse", "SongDetailResponse", "LikedSongsResponse"):
            start = responses.index("struct " + name + ":")
            models += responses[start:responses.index("\n}", start) + 2] + "\n"
        self.run_swift(models + TRANSPORT.replace("// METHODS", methods),
                       CORE / "Networking/NeteaseDirectClient.swift")

    def test_refresh(self):
        source = (CORE / "Library/LibraryStore.swift").read_text()
        store = (source[:source.index("    func loadMoreSubscribedPodcasts(")]
                 + source[source.index("    func toggle(song:"):source.index("    func toggle(playlist:")]
                 + source[source.index("    func clearAccountData()"):source.index("    private func setLocalAlbum")]
                 + source[source.index("    private func normalizedSubscribedPodcasts("):source.index("private enum LibraryOperationError")])
        self.run_swift(store + HARNESS)

    def run_swift(self, source, *extra):
        models = [CORE / "Models/Music" / (name + ".swift")
                  for name in ("MusicModels", "SongAudioAvailability", "SongCollectionPage")]
        with tempfile.TemporaryDirectory() as tmp:
            swift, exe = Path(tmp) / "Checks.swift", Path(tmp) / "Checks"
            swift.write_text(source)
            subprocess.run(["swiftc", "-parse-as-library", "-swift-version", "5", "-default-isolation",
                            "MainActor", *models, *extra, swift, "-o", exe], check=True)
            subprocess.run([exe], check=True, timeout=10)


if __name__ == "__main__":
    unittest.main()
