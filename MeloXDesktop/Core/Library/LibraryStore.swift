import Foundation
import Observation

@MainActor
@Observable
final class LibraryStore {
    private(set) var profile: AccountProfile?
    private(set) var accountDetail: AccountDetail?
    private(set) var favoriteSongs: [Song] = []
    private(set) var favoritePlaylists: [Playlist] = []
    private(set) var favoriteAlbums: [Album] = []
    private(set) var favoriteArtists: [Artist] = []
    private(set) var subscribedPodcasts: [Podcast] = []
    private(set) var recentSongs: [Song] = []
    private(set) var likedPlaylistID: Int?
    private(set) var favoriteSongTotalCount = 0
    private(set) var favoriteSongsNextOffset = 0
    private(set) var isLoadingMoreFavoriteSongs = false
    private(set) var favoriteSongsLoadMoreError: String?
    private(set) var subscribedPodcastTotalCount = 0
    private(set) var subscribedPodcastsNextOffset = 0
    private(set) var hasMoreSubscribedPodcasts = false
    private(set) var isLoadingMoreSubscribedPodcasts = false
    private(set) var subscribedPodcastsLoadMoreError: String?
    private(set) var phase: LoadingPhase = .loaded
    private(set) var errorMessage: String?
    private(set) var operationErrorMessage: String?

    @ObservationIgnored
    private let api: NeteaseAPI

    @ObservationIgnored
    private let settings: AppSettings

    @ObservationIgnored
    private var loadedCookie: String?

    @ObservationIgnored
    private var refreshTask: Task<Void, Never>?

    @ObservationIgnored
    private var favoriteSongIDs: [Int] = []

    private var favoriteSongIDSet: Set<Int> = []

    @ObservationIgnored
    private let favoriteSongPageSize = 100

    @ObservationIgnored
    private var favoriteSongPageLoadTask: Task<Void, Never>?

    @ObservationIgnored
    private var favoriteSongPageLoadID: UUID?

    @ObservationIgnored
    private let subscribedPodcastPageSize = 50

    @ObservationIgnored
    private var subscribedPodcastPageLoadTask: Task<Void, Never>?

    @ObservationIgnored
    private var subscribedPodcastPageLoadID: UUID?

    @ObservationIgnored private let favoritesRefreshCooldown: TimeInterval
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lastFavoritesRefreshAt: Date?

    init(
        api: NeteaseAPI,
        settings: AppSettings,
        favoritesRefreshCooldown: TimeInterval = 30,
        now: @escaping () -> Date = Date.init
    ) {
        self.favoritesRefreshCooldown = favoritesRefreshCooldown
        self.now = now
        self.api = api
        self.settings = settings
    }

    var isLoggedIn: Bool {
        !settings.cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var accountDisplayName: String {
        guard isLoggedIn else { return L10n.string("ui.desktop.sidebar.not_signed_in") }
        if let profile { return profile.nickname }
        if case .failed = phase { return L10n.string("ui.settings.account.unavailable") }
        return L10n.string("ui.settings.account.loading")
    }

    var favoritesError: String? {
        if case .failed(let message) = phase { return message }
        return favoriteRefreshError
    }

    var ownedPlaylists: [Playlist] {
        guard let userID = profile?.id else { return [] }
        return favoritePlaylists.filter { $0.creator?.userID == userID }
    }

    var hasMoreFavoriteSongs: Bool {
        favoriteSongsNextOffset < favoriteSongTotalCount
    }

    var canStartHeartMode: Bool {
        likedPlaylistID != nil && favoriteSongTotalCount > 0
    }

    func randomHeartModeSeedSongID() -> Int? {
        favoriteSongIDs.randomElement()
    }

    func contains(song: Song) -> Bool {
        favoriteSongIDSet.contains(song.id)
    }

    func contains(playlist: Playlist) -> Bool {
        favoritePlaylists.contains { $0.id == playlist.id }
    }

    func contains(album: Album) -> Bool {
        favoriteAlbums.contains { $0.id == album.id }
    }

    func contains(artist: Artist) -> Bool {
        favoriteArtists.contains { $0.id == artist.id }
    }

    func contains(podcast: Podcast) -> Bool {
        subscribedPodcasts.contains { $0.id == podcast.id }
    }

    func recordRecentlyPlayed(_ song: Song) {
        guard settings.isContentFeatureEnabled(.listeningHistory) else {
            return
        }
        recentSongs.removeAll { $0.id == song.id }
        recentSongs.insert(song, at: 0)
        if recentSongs.count > 100 {
            recentSongs.removeLast(recentSongs.count - 100)
        }
    }

    func canUnsubscribe(_ playlist: Playlist) -> Bool {
        playlist.creator?.userID != profile?.id
    }

    @ObservationIgnored private var accountRevision = UUID()
    private var favoriteRefreshTask: Task<String?, Never>?
    var refreshingFavorites: Bool { favoriteRefreshTask != nil }
    private(set) var favoriteRefreshError: String?
    @ObservationIgnored private var editedDuringRefresh = Set<Int>()
    @ObservationIgnored private var favoriteEditVersions: [Int: Int] = [:]
    @ObservationIgnored private var favoriteWrites: [Int: (desired: Bool, task: Task<Bool, Never>)] = [:]

    private var accountCookie: String {
        settings.cookie.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func checkAccount(_ revision: UUID) throws {
        try Task.checkCancellation()
        guard revision == accountRevision, loadedCookie == accountCookie else {
            throw CancellationError()
        }
    }

    func refresh(force: Bool = false) async {
        let cookie = accountCookie
        guard !cookie.isEmpty else {
            clearAccountData()
            return
        }
        if loadedCookie == cookie, let refreshTask {
            await refreshTask.value
            return
        }
        guard force || loadedCookie != cookie || phase != .loaded || profile == nil else { return }
        if loadedCookie != cookie {
            clearRemoteContent()
            loadedCookie = cookie
        }
        let revision = accountRevision
        // A window changing sections must not cancel the shared bootstrap.
        let task = Task { await self.loadLibrary(revision) }
        refreshTask = task
        await task.value
        if revision == accountRevision { refreshTask = nil }
    }

    private func loadLibrary(_ revision: UUID) async {
        guard revision == accountRevision, loadedCookie == accountCookie else { return }
        phase = .loading
        errorMessage = nil
        favoriteSongsLoadMoreError = nil
        subscribedPodcastsLoadMoreError = nil

        do {
            let loadedProfile = try await api.accountProfile()
            try checkAccount(revision)
            profile = loadedProfile

            async let details: Void = loadAccountDetail(loadedProfile.id, revision)
            async let albums = loadAlbums(revision)
            async let artists = loadArtists(revision)
            async let podcasts = loadPodcasts(revision)
            async let history = loadHistory(revision)
            var failures: [String] = []
            do {
                let playlists = try await api.userPlaylists(userID: loadedProfile.id)
                try checkAccount(revision)
                likedPlaylistID = playlists.first?.id
                favoritePlaylists = Array(playlists.dropFirst())
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failures.append(L10n.format("ui.library.error.playlists", error.localizedDescription))
            }
            try checkAccount(revision)
            if let failure = await loadFavorites(loadedProfile.id, revision) {
                failures.append(failure)
            }
            let others = await [albums, artists, podcasts, history]
            await details
            try checkAccount(revision)
            failures += others.compactMap { $0 }
            if !failures.isEmpty {
                errorMessage = L10n.format("ui.library.error.partial", failures.joined(separator: "\n"))
            }
            phase = .loaded
        } catch {
            guard revision == accountRevision, loadedCookie == accountCookie else { return }
            if error is CancellationError {
                phase = .loaded
            } else if case APIError.notLoggedIn = error {
                settings.clearAccount()
                clearAccountData()
            } else if profile == nil {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                errorMessage = L10n.format("ui.library.error.account_refresh", error.localizedDescription)
            }
        }
    }

    private func loadAccountDetail(_ id: Int, _ revision: UUID) async {
        guard let detail = try? await api.userDetail(userID: id),
              revision == accountRevision, loadedCookie == accountCookie, !Task.isCancelled else { return }
        accountDetail = detail
        profile = detail.profile
    }

    private func loadAlbums(_ revision: UUID) async -> String? {
        do {
            let result = try await api.subscribedAlbums()
            try checkAccount(revision)
            favoriteAlbums = result
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return L10n.format("ui.desktop.library.error.favorite_albums", error.localizedDescription)
        }
    }

    private func loadArtists(_ revision: UUID) async -> String? {
        do {
            let result = try await api.subscribedArtists()
            try checkAccount(revision)
            favoriteArtists = result
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return L10n.format("ui.desktop.library.error.favorite_artists", error.localizedDescription)
        }
    }

    private func loadHistory(_ revision: UUID) async -> String? {
        guard settings.isContentFeatureEnabled(.listeningHistory) else { return nil }
        do {
            let result = try await api.recentSongs()
            try checkAccount(revision)
            recentSongs = result
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return L10n.format("ui.library.error.history", error.localizedDescription)
        }
    }

    private func loadPodcasts(_ revision: UUID) async -> String? {
        guard settings.isContentFeatureEnabled(.podcasts) else { return nil }
        do {
            let page = try await api.subscribedPodcasts(limit: subscribedPodcastPageSize)
            try checkAccount(revision)
            subscribedPodcasts = normalizedSubscribedPodcasts(page.podcasts)
            subscribedPodcastTotalCount = max(page.totalCount ?? subscribedPodcasts.count, subscribedPodcasts.count)
            subscribedPodcastsNextOffset = page.podcasts.count
            hasMoreSubscribedPodcasts = page.hasMore
            subscribedPodcastsLoadMoreError = nil
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return L10n.format("ui.library.error.subscribed_podcasts", error.localizedDescription)
        }
    }

    func refreshFavorites(force: Bool = false) async {
        guard isLoggedIn else { return }
        guard loadedCookie == accountCookie, let profile else {
            await refresh()
            return
        }
        guard refreshTask == nil || lastFavoritesRefreshAt != nil || favoriteRefreshError != nil else { return }
        if !force, favoriteRefreshError == nil, let last = lastFavoritesRefreshAt,
           now().timeIntervalSince(last) < favoritesRefreshCooldown {
            return
        }
        _ = await loadFavorites(profile.id, accountRevision)
    }

    private func loadFavorites(_ userID: Int, _ revision: UUID) async -> String? {
        if let favoriteRefreshTask { return await favoriteRefreshTask.value }
        editedDuringRefresh = Set(favoriteWrites.keys)
        let task = Task { await self.fetchFavorites(userID, revision) }
        favoriteRefreshTask = task
        let failure = await task.value
        if revision == accountRevision {
            favoriteRefreshTask = nil
            editedDuringRefresh.removeAll()
        }
        return failure
    }

    private func fetchFavorites(_ userID: Int, _ revision: UUID) async -> String? {
        do {
            try checkAccount(revision)
            let result = try await api.likedSongs(
                userID: userID, likedPlaylistID: likedPlaylistID, limit: favoriteSongPageSize
            )
            try checkAccount(revision)
            lastFavoritesRefreshAt = now()
            // Keep local edits and already displayed pages, in the server's new order.
            let edited = editedDuringRefresh
            let additions = favoriteSongs.filter { edited.contains($0.id) }.map(\.id)
            let ids = additions + result.ids.filter { !edited.contains($0) }
            var known = Dictionary(favoriteSongs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for song in result.songs where !edited.contains(song.id) { known[song.id] = song }
            var offset = additions.count + result.ids.prefix(favoriteSongPageSize).filter { !edited.contains($0) }.count
            while offset < ids.count, known[ids[offset]] != nil { offset += 1 }
            let visible = ids.prefix(offset).compactMap { known[$0] }
            if ids == favoriteSongIDs, visible == favoriteSongs, offset == favoriteSongsNextOffset {
                if favoriteRefreshError != nil { favoriteRefreshError = nil }
                return nil
            }
            favoriteSongIDs = ids
            favoriteSongIDSet = Set(ids)
            favoriteSongTotalCount = ids.count
            favoriteSongs = visible
            favoriteSongsNextOffset = offset
            if offset >= ids.count { favoriteSongsLoadMoreError = nil }
            favoriteRefreshError = nil
            return nil
        } catch {
            guard revision == accountRevision, loadedCookie == accountCookie,
                  !(error is CancellationError) else { return nil }
            favoriteRefreshError = L10n.format("ui.library.error.favorite_songs", error.localizedDescription)
            return favoriteRefreshError
        }
    }

    @ObservationIgnored private var browsingVisible = true

    func setBrowsingVisible(_ visible: Bool) {
        browsingVisible = visible
        guard !visible, favoriteSongsNextOffset > favoriteSongPageSize else { return }
        let firstPage = Set(favoriteSongIDs.prefix(favoriteSongPageSize))
        favoriteSongs = favoriteSongs.filter { firstPage.contains($0.id) }
        favoriteSongsNextOffset = firstPage.count
    }

    func loadMoreFavoriteSongs() async {
        guard !Task.isCancelled, browsingVisible else { return }
        if let favoriteSongPageLoadTask {
            await favoriteSongPageLoadTask.value
            return
        }

        guard hasMoreFavoriteSongs else { return }

        let requestedOffset = favoriteSongsNextOffset
        let requestedIDs = favoriteSongIDs
        let loadID = UUID()
        let loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.loadFavoriteSongsPage(
                ids: requestedIDs,
                offset: requestedOffset
            )
        }
        favoriteSongPageLoadID = loadID
        favoriteSongPageLoadTask = loadTask

        await loadTask.value

        guard favoriteSongPageLoadID == loadID else { return }
        favoriteSongPageLoadTask = nil
        favoriteSongPageLoadID = nil
    }

    func loadFavoriteSongForLocation(_ songID: Int) async -> Bool {
        if favoriteSongs.contains(where: { $0.id == songID }) { return true }
        let requestedIDs = favoriteSongIDs
        guard let index = requestedIDs.firstIndex(of: songID) else { return false }

        while favoriteSongsNextOffset <= index, hasMoreFavoriteSongs {
            guard !Task.isCancelled else { return false }
            let previousOffset = favoriteSongsNextOffset
            await loadMoreFavoriteSongs()
            guard !Task.isCancelled,
                  favoriteSongIDs == requestedIDs,
                  favoriteSongsNextOffset > previousOffset else { return false }
        }
        return favoriteSongs.contains(where: { $0.id == songID })
    }

    func loadRemainingFavoriteSongs() async {
        while hasMoreFavoriteSongs {
            guard !Task.isCancelled else { return }
            let previousOffset = favoriteSongsNextOffset
            let previousIDs = favoriteSongIDs
            await loadMoreFavoriteSongs()
            guard favoriteSongsNextOffset > previousOffset
                || (favoriteSongIDs != previousIDs && browsingVisible && favoriteSongsLoadMoreError == nil)
            else { return }
        }
    }

    func favoriteSongsForPlayback() async throws -> [Song] {
        let revision = accountRevision
        if let favoriteSongPageLoadTask {
            await favoriteSongPageLoadTask.value
        }
        try checkAccount(revision)

        let requestedIDs = favoriteSongIDs
        let songs = try await api.songDetailsCollection(
            ids: requestedIDs,
            prefetched: favoriteSongs
        )
        try checkAccount(revision)
        if browsingVisible, favoriteSongIDs == requestedIDs {
            favoriteSongs = songs
            favoriteSongsNextOffset = requestedIDs.count
            favoriteSongsLoadMoreError = nil
        }
        return songs
    }

    private func loadFavoriteSongsPage(
        ids requestedIDs: [Int],
        offset requestedOffset: Int
    ) async {
        guard !Task.isCancelled else { return }
        let revision = accountRevision
        isLoadingMoreFavoriteSongs = true
        favoriteSongsLoadMoreError = nil
        defer { if revision == accountRevision { isLoadingMoreFavoriteSongs = false } }

        do {
            let page = try await api.songDetailsPage(
                ids: requestedIDs,
                offset: requestedOffset,
                limit: favoriteSongPageSize
            )
            try checkAccount(revision)
            guard browsingVisible, favoriteSongIDs == requestedIDs,
                  favoriteSongsNextOffset == requestedOffset else {
                return
            }

            var loadedIDs = Set(favoriteSongs.map(\.id))
            favoriteSongs.append(
                contentsOf: page.songs.filter {
                    loadedIDs.insert($0.id).inserted
                }
            )
            favoriteSongsNextOffset = page.nextOffset
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, accountRevision == revision, favoriteSongIDs == requestedIDs else { return }
            favoriteSongsLoadMoreError = error.localizedDescription
        }
    }

    func loadMoreSubscribedPodcasts() async {
        guard settings.isContentFeatureEnabled(.podcasts) else { return }
        if let subscribedPodcastPageLoadTask {
            await subscribedPodcastPageLoadTask.value
            return
        }

        guard hasMoreSubscribedPodcasts else { return }

        let requestedOffset = subscribedPodcastsNextOffset
        let loadID = UUID()
        let loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.loadSubscribedPodcastPage(
                offset: requestedOffset
            )
        }
        subscribedPodcastPageLoadID = loadID
        subscribedPodcastPageLoadTask = loadTask

        await loadTask.value

        guard subscribedPodcastPageLoadID == loadID else { return }
        subscribedPodcastPageLoadTask = nil
        subscribedPodcastPageLoadID = nil
    }

    func loadRemainingSubscribedPodcasts() async {
        while hasMoreSubscribedPodcasts {
            guard !Task.isCancelled else { return }
            let previousOffset = subscribedPodcastsNextOffset
            await loadMoreSubscribedPodcasts()
            guard subscribedPodcastsNextOffset > previousOffset else {
                return
            }
        }
    }

    private func loadSubscribedPodcastPage(
        offset requestedOffset: Int
    ) async {
        isLoadingMoreSubscribedPodcasts = true
        subscribedPodcastsLoadMoreError = nil
        defer { isLoadingMoreSubscribedPodcasts = false }

        do {
            let page = try await api.subscribedPodcasts(
                offset: requestedOffset,
                limit: subscribedPodcastPageSize
            )
            try Task.checkCancellation()
            guard subscribedPodcastsNextOffset == requestedOffset else {
                return
            }

            var loadedIDs = Set(subscribedPodcasts.map(\.id))
            subscribedPodcasts.append(
                contentsOf: normalizedSubscribedPodcasts(
                    page.podcasts
                ).filter {
                    loadedIDs.insert($0.id).inserted
                }
            )
            subscribedPodcastsNextOffset =
                requestedOffset + page.podcasts.count
            subscribedPodcastTotalCount = max(
                page.totalCount ?? subscribedPodcastTotalCount,
                subscribedPodcasts.count
            )
            hasMoreSubscribedPodcasts =
                page.hasMore && !page.podcasts.isEmpty
        } catch is CancellationError {
            return
        } catch {
            subscribedPodcastsLoadMoreError =
                error.localizedDescription
        }
    }

    func toggle(song: Song) {
        guard isLoggedIn else {
            operationErrorMessage = APIError.notLoggedIn.localizedDescription
            return
        }

        favoriteEditVersions[song.id, default: 0] += 1
        _ = writeFavorite(song, isLiked: !contains(song: song))
    }

    func unlike(_ songs: [Song]) async {
        let revision = accountRevision
        guard isLoggedIn, let cookie = loadedCookie, cookie == accountCookie else { return }
        let initialVersions = Dictionary(
            songs.map { ($0.id, favoriteEditVersions[$0.id, default: 0]) },
            uniquingKeysWith: { first, _ in first }
        )
        songLoop: for song in songs {
            guard favoriteEditVersions[song.id, default: 0] == initialVersions[song.id] else { continue }
            while let pending = favoriteWrites[song.id] {
                guard revision == accountRevision, cookie == accountCookie,
                      await pending.task.value else { return }
                guard favoriteEditVersions[song.id, default: 0] == initialVersions[song.id] else {
                    continue songLoop
                }
            }
            guard revision == accountRevision, cookie == accountCookie, !Task.isCancelled else { return }
            guard contains(song: song) else { continue }
            guard await writeFavorite(song, isLiked: false).value else { return }
        }
    }

    private func writeFavorite(_ song: Song, isLiked: Bool) -> Task<Bool, Never> {
        let wasLiked = contains(song: song)
        setLocalSong(song, isLiked: isLiked)
        // One writer per song drains changes to the most recent intent.
        if let pending = favoriteWrites[song.id] {
            favoriteWrites[song.id]?.desired = isLiked
            return pending.task
        }
        let revision = accountRevision
        let cookie = accountCookie
        let task = Task { @MainActor [weak self] in
            guard let self else { return false }
            defer {
                if revision == accountRevision { favoriteWrites[song.id] = nil }
            }
            var confirmed: Bool? = wasLiked
            while revision == accountRevision, cookie == accountCookie,
                  let desired = favoriteWrites[song.id]?.desired, desired != confirmed {
                do {
                    try await api.setSongLiked(id: song.id, isLiked: desired)
                    confirmed = desired
                } catch {
                    guard revision == accountRevision, cookie == accountCookie else { return false }
                    if favoriteWrites[song.id]?.desired == desired {
                        if let confirmed { setLocalSong(song, isLiked: confirmed) }
                        operationErrorMessage = error.localizedDescription
                        return false
                    }
                    confirmed = nil
                }
            }
            return revision == accountRevision && cookie == accountCookie
        }
        favoriteWrites[song.id] = (isLiked, task)
        return task
    }

    func toggle(playlist: Playlist) {
        guard isLoggedIn else {
            operationErrorMessage = APIError.notLoggedIn.localizedDescription
            return
        }

        let wasSubscribed = contains(playlist: playlist)
        guard !wasSubscribed || canUnsubscribe(playlist) else { return }
        if wasSubscribed {
            favoritePlaylists.removeAll { $0.id == playlist.id }
        } else {
            var summary = playlist
            summary.tracks = []
            favoritePlaylists.insert(summary, at: 0)
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.api.setPlaylistSubscribed(
                    id: playlist.id,
                    isSubscribed: !wasSubscribed
                )
            } catch {
                if wasSubscribed {
                    self.favoritePlaylists.insert(playlist, at: 0)
                } else {
                    self.favoritePlaylists.removeAll { $0.id == playlist.id }
                }
                self.operationErrorMessage = error.localizedDescription
            }
        }
    }

    func setAlbumSubscribed(
        _ album: Album,
        isSubscribed: Bool
    ) async throws {
        guard isLoggedIn else { throw APIError.notLoggedIn }

        let previousAlbums = favoriteAlbums
        setLocalAlbum(album, isSubscribed: isSubscribed)
        do {
            try await api.setAlbumSubscribed(
                id: album.id,
                isSubscribed: isSubscribed
            )
        } catch {
            favoriteAlbums = previousAlbums
            throw error
        }
    }

    func setArtistFollowed(_ artist: Artist, isFollowed: Bool) async throws {
        guard isLoggedIn else { throw APIError.notLoggedIn }
        try await api.setArtistFollowed(id: artist.id, isFollowed: isFollowed)
        favoriteArtists.removeAll { $0.id == artist.id }
        if isFollowed {
            favoriteArtists.insert(artist, at: 0)
        }
    }

    func toggle(podcast: Podcast) {
        guard isLoggedIn else {
            operationErrorMessage = APIError.notLoggedIn.localizedDescription
            return
        }

        let desiredState = !contains(podcast: podcast)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.setPodcastSubscribed(
                    podcast,
                    isSubscribed: desiredState
                )
            } catch is CancellationError {
                return
            } catch {
                self.operationErrorMessage = error.localizedDescription
            }
        }
    }

    func setPodcastSubscribed(
        _ podcast: Podcast,
        isSubscribed: Bool
    ) async throws {
        guard isLoggedIn else { throw APIError.notLoggedIn }

        let previousPodcasts = subscribedPodcasts
        let previousTotalCount = subscribedPodcastTotalCount
        let previousNextOffset = subscribedPodcastsNextOffset
        let previousHasMore = hasMoreSubscribedPodcasts
        setLocalPodcast(podcast, isSubscribed: isSubscribed)

        do {
            try await api.setPodcastSubscribed(
                id: podcast.id,
                isSubscribed: isSubscribed
            )
        } catch {
            subscribedPodcasts = previousPodcasts
            subscribedPodcastTotalCount = previousTotalCount
            subscribedPodcastsNextOffset = previousNextOffset
            hasMoreSubscribedPodcasts = previousHasMore
            throw error
        }
    }

    @ObservationIgnored var isSavingPlaylistOrder = false

    var playlistOrderUserID: Int? {
        guard isLoggedIn, loadedCookie == settings.cookie.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return profile?.id
    }

    func applyPlaylistOrder(_ playlists: [Playlist]) async {
        favoritePlaylists = playlists
    }

    func canDelete(_ playlist: Playlist) -> Bool {
        guard isLoggedIn, let userID = profile?.id else { return false }
        return playlist.creator?.userID == userID && playlist.id != likedPlaylistID
    }

    func deletePlaylist(_ playlist: Playlist) async throws {
        guard isLoggedIn else { throw APIError.notLoggedIn }
        guard canDelete(playlist) else { throw LibraryOperationError.playlistIsNotOwned }
        try await api.deletePlaylist(id: playlist.id)
        favoritePlaylists.removeAll { $0.id == playlist.id }
    }

    func createPlaylist(name: String, isPrivate: Bool) async throws {
        guard isLoggedIn, let profile else { throw APIError.notLoggedIn }
        let created = try await api.createPlaylist(name: name, isPrivate: isPrivate)
        let summary = Playlist(
            id: created.id,
            name: created.name,
            coverURLString: created.coverURLString,
            creator: UserSummary(userID: profile.id, nickname: profile.nickname)
        )
        favoritePlaylists.insert(summary, at: 0)
    }

    func remove(songs: [Song], from playlist: Playlist) async throws {
        guard isLoggedIn else { throw APIError.notLoggedIn }
        guard canDelete(playlist) else { throw LibraryOperationError.playlistIsNotOwned }
        let revision = accountRevision
        let ids = songs.map(\.id)
        guard !ids.isEmpty else { return }
        try await api.manipulatePlaylistTracks(ids: ids, playlistID: playlist.id, operation: "del")
        try checkAccount(revision)
        if let index = favoritePlaylists.firstIndex(where: { $0.id == playlist.id }) {
            for id in ids { favoritePlaylists[index].removeSong(id: id) }
        }
    }

    func add(song: Song, to playlist: Playlist) async throws {
        guard isLoggedIn else { throw APIError.notLoggedIn }
        guard playlist.creator?.userID == profile?.id else {
            throw LibraryOperationError.playlistIsNotOwned
        }
        try await api.addSong(id: song.id, toPlaylistID: playlist.id)
    }

    func clearAccountData() {
        loadedCookie = nil
        clearRemoteContent()
        phase = .loaded
        errorMessage = nil
        operationErrorMessage = nil
    }

    func clearError() {
        errorMessage = nil
    }

    func clearOperationError() {
        operationErrorMessage = nil
    }

    private func clearRemoteContent() {
        accountRevision = UUID()
        lastFavoritesRefreshAt = nil
        favoriteRefreshError = nil
        refreshTask?.cancel()
        refreshTask = nil
        favoriteRefreshTask?.cancel()
        favoriteRefreshTask = nil
        editedDuringRefresh.removeAll()
        favoriteWrites.removeAll()
        favoriteEditVersions.removeAll()
        favoriteSongPageLoadTask?.cancel()
        favoriteSongPageLoadTask = nil
        favoriteSongPageLoadID = nil
        subscribedPodcastPageLoadTask?.cancel()
        subscribedPodcastPageLoadTask = nil
        subscribedPodcastPageLoadID = nil
        profile = nil
        accountDetail = nil
        favoriteSongs = []
        favoritePlaylists = []
        favoriteAlbums = []
        favoriteArtists = []
        subscribedPodcasts = []
        recentSongs = []
        likedPlaylistID = nil
        favoriteSongIDs = []
        favoriteSongIDSet = []
        favoriteSongTotalCount = 0
        favoriteSongsNextOffset = 0
        isLoadingMoreFavoriteSongs = false
        favoriteSongsLoadMoreError = nil
        subscribedPodcastTotalCount = 0
        subscribedPodcastsNextOffset = 0
        hasMoreSubscribedPodcasts = false
        isLoadingMoreSubscribedPodcasts = false
        subscribedPodcastsLoadMoreError = nil
    }

    private func setLocalSong(
        _ song: Song,
        isLiked: Bool
    ) {
        if refreshingFavorites { editedDuringRefresh.insert(song.id) }
        if let index = favoriteSongIDs.firstIndex(of: song.id) {
            favoriteSongIDs.remove(at: index)
            if index < favoriteSongsNextOffset {
                favoriteSongsNextOffset -= 1
            }
        }
        favoriteSongIDSet.remove(song.id)
        favoriteSongs.removeAll { $0.id == song.id }

        if isLiked {
            favoriteSongIDs.insert(song.id, at: 0)
            favoriteSongIDSet.insert(song.id)
            favoriteSongs.insert(song, at: 0)
            favoriteSongsNextOffset += 1
        }
        favoriteSongTotalCount = favoriteSongIDs.count
    }

    private func setLocalAlbum(
        _ album: Album,
        isSubscribed: Bool
    ) {
        favoriteAlbums.removeAll { $0.id == album.id }
        if isSubscribed {
            favoriteAlbums.insert(album, at: 0)
        }
    }

    private func setLocalPodcast(
        _ podcast: Podcast,
        isSubscribed: Bool
    ) {
        let wasSubscribed =
            contains(podcast: podcast) || podcast.isSubscribed
        subscribedPodcasts.removeAll { $0.id == podcast.id }

        if isSubscribed {
            var summary = podcast
            summary.isSubscribed = true
            subscribedPodcasts.insert(summary, at: 0)
        }

        if wasSubscribed != isSubscribed {
            subscribedPodcastTotalCount += isSubscribed ? 1 : -1
        }
        subscribedPodcastTotalCount = max(
            subscribedPodcastTotalCount,
            subscribedPodcasts.count
        )
        subscribedPodcastsNextOffset = subscribedPodcasts.count
        hasMoreSubscribedPodcasts =
            subscribedPodcastsNextOffset < subscribedPodcastTotalCount
    }

    private func normalizedSubscribedPodcasts(
        _ podcasts: [Podcast]
    ) -> [Podcast] {
        var identifiers = Set<Int>()
        return podcasts.compactMap { podcast in
            guard podcast.id > 0,
                  identifiers.insert(podcast.id).inserted else {
                return nil
            }
            var subscribedPodcast = podcast
            subscribedPodcast.isSubscribed = true
            return subscribedPodcast
        }
    }
}

private enum LibraryOperationError: LocalizedError {
    case playlistIsNotOwned

    var errorDescription: String? {
        switch self {
        case .playlistIsNotOwned:
            L10n.string("ui.library.error.owned_playlist_only")
        }
    }
}
