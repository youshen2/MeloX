import SwiftUI
import UIKit

struct PlaylistDetailView: View {
    let id: Int
    private let initialPlaylist: Playlist
    private let prefersToplistLayout: Bool

    @Environment(NeteaseAPI.self) private var api
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerStore.self) private var player
    @Environment(DownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.setTabViewBottomAccessorySuppressed)
    private var setTabViewBottomAccessorySuppressed

    @State private var playlist: Playlist?
    @State private var showsOrder = false
    @State private var contentAccountToken: String?
    @State private var contentRevision: Int?
    @State private var contentLoadID = UUID()
    @State private var pendingRemoval: Song?
    @State private var isRemovingTrack = false
    @State private var removalError: String?

    @State private var phase: LoadingPhase = .loading
    @State private var reloadToken = 0
    @State private var artworkPalette: ArtworkDetailPalette?
    @State private var blurredBackdropImage: CGImage?
    @State private var searchQuery = ""
    @State private var loadedTrackOffset = 0
    @State private var isLoadingMoreTracks = false
    @State private var loadMoreTracksError: String?
    @State private var playbackErrorMessage: String?
    @State private var playRequestID: UUID?
    @State private var queueFillTask: Task<Void, Never>?
    @State private var trackLocator = MusicCollectionTrackLocator()
    @State private var songToLocate: Int?
    @State private var locateErrorMessage: String?
    @State private var downloadCoordinator =
        MusicCollectionDownloadCoordinator()

    private let trackPageSize = 100

    init(playlist context: PlaylistRouteContext) {
        let cachedAssets = ArtworkAccentColorProvider.cachedDetailAssets(
            for: context.coverURLString.flatMap(URL.init(string:))
        )
        id = context.id
        initialPlaylist = context.playlistSummary
        prefersToplistLayout = false
        _artworkPalette = State(initialValue: cachedAssets?.palette)
        _blurredBackdropImage = State(
            initialValue: cachedAssets?.blurredBackdropImage
        )
    }

    init(toplist context: PlaylistRouteContext) {
        let cachedAssets = ArtworkAccentColorProvider.cachedDetailAssets(
            for: context.coverURLString.flatMap(URL.init(string:))
        )
        id = context.id
        initialPlaylist = context.playlistSummary
        prefersToplistLayout = true
        _artworkPalette = State(initialValue: cachedAssets?.palette)
        _blurredBackdropImage = State(
            initialValue: cachedAssets?.blurredBackdropImage
        )
    }

    var body: some View {
        ScrollViewReader { proxy in
            PlaylistDetailContent(
                playlist: displayedPlaylist,
                toplistSummary: prefersToplistLayout ? initialPlaylist : nil,
                palette: resolvedPalette,
                blurredBackdropImage: settings.usesPlaylistArtworkColors ? blurredBackdropImage : nil,
                searchQuery: searchQuery,
                isLoading: isInitialLoading,
                failureMessage: initialFailureMessage,
                hasMoreTracks: hasMoreTracks && songToLocate == nil,
                loadedTrackOffset: loadedTrackOffset,
                isLoadingMoreTracks: isLoadingMoreTracks,
                loadMoreTracksError: loadMoreTracksError,
                isPreparingPlayback: playRequestID != nil,
                downloadCoordinator:
                    downloadsEnabled
                        ? downloadCoordinator
                        : nil,
                onRetry: { reloadToken += 1 },
                onRefresh: { await load() },
                onLoadMore: { await loadMoreTracks() },
                onPlayAll: { shuffled in
                    await playAll(shuffled: shuffled)
                },
                onPlaySong: { song in await playAll(shuffled: false, startingAt: song) },
                onRemoveSong: library.canDelete(displayedPlaylist)
                    && !isLoadingMoreTracks && songToLocate == nil
                    ? { pendingRemoval = $0 }
                    : nil,
                highlightedSongID: trackLocator.highlightedSongID
            )
            .task(id: songToLocate) {
                if let songToLocate { await locateSong(songToLocate) }
            }
            .task(id: trackLocator.request) {
                await trackLocator.scroll(using: proxy, reduceMotion: accessibilityReduceMotion)
            }
        }
        .sheet(isPresented: $showsOrder) {
            PlaylistTrackOrderView(playlistID: id, api: api, library: library) { updated in
                guard self.playlist?.id == updated.id else { return }
                self.playlist = updated
                loadedTrackOffset = updated.trackIDs.count
                loadMoreTracksError = nil
                await persistContent()
            }
        }
        .disabled(isRemovingTrack)
        .alert("ui.collection.locate_failed", isPresented: Binding(
            get: { locateErrorMessage != nil },
            set: { if !$0 { locateErrorMessage = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { locateErrorMessage = nil }
        } message: {
            Text(locateErrorMessage ?? "")
        }
        .confirmationDialog(
            "ui.playlists.remove_song",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { song in
            Button("ui.playlists.remove_song", role: .destructive) {
                Task { await removeSong(song) }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { song in
            Text(L10n.format("ui.playlists.remove_song.message", song.name))
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { removalError != nil },
            set: { if !$0 { removalError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { removalError = nil }
        } message: {
            Text(removalError ?? "")
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchQuery,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: Text(
                prefersToplistLayout
                    ? L10n.string("ui.toplists.search_prompt")
                    : L10n.string("ui.playlists.search_prompt")
            )
        )
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(interfaceColorScheme, for: .navigationBar, .tabBar)
        .toolbar {
            if downloadsEnabled,
               downloadCoordinator.isSelecting {
                downloadSelectionToolbar
            } else {
                playlistToolbar(for: displayedPlaylist)
            }
        }
        .toolbarVisibility(
            downloadsEnabled
                && downloadCoordinator.isSelecting
                ? .hidden
                : .automatic,
            for: .tabBar
        )
        .environment(\.colorScheme, interfaceColorScheme)
        .onAppear {
            updateTabViewBottomAccessoryVisibility()
        }
        .onChange(of: downloadCoordinator.isSelecting) {
            updateTabViewBottomAccessoryVisibility()
        }
        .onChange(of: downloadsEnabled) { _, isEnabled in
            if !isEnabled {
                downloadCoordinator.finishSelection()
            }
            updateTabViewBottomAccessoryVisibility()
        }
        .onDisappear {
            setTabViewBottomAccessorySuppressed(false)
        }
        .onChange(of: downloadableSongIDs) { _, songIDs in
            guard downloadCoordinator.isSelecting else { return }
            downloadCoordinator.retainSelection(in: Set(songIDs))
        }
        .task(id: reloadToken) {
            guard playlist == nil else { return }
            await load(waitingForNavigationTransition: true)
        }
        .onChange(of: library.playlistContentRevisions[id, default: 0]) { _, _ in
            guard !isRemovingTrack else { return }
            Task { await load() }
        }
        .task(id: settings.usesPlaylistArtworkColors ? artworkURL : nil) {
            guard settings.usesPlaylistArtworkColors else { return }
            let transitionDelay = navigationTransitionDelay()
            defer { transitionDelay.cancel() }

            let loadedAssets = await ArtworkAccentColorProvider.shared.detailAssets(
                for: artworkURL,
                fallbackPrefersDarkAppearance: systemColorScheme == .dark
            )
            guard !Task.isCancelled else { return }
            let backdropAlreadyResolved = blurredBackdropImage != nil
                || loadedAssets.blurredBackdropImage == nil
            if artworkPalette == loadedAssets.palette,
               backdropAlreadyResolved {
                return
            }
            do {
                try await transitionDelay.value
            } catch {
                return
            }
            withAnimation(artworkTransitionAnimation) {
                artworkPalette = loadedAssets.palette
                blurredBackdropImage = loadedAssets.blurredBackdropImage
            }
        }
        .alert(
            "ui.library.error.title",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        library.clearError()
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
        .alert(
            "ui.downloads.prepare_failed",
            isPresented: Binding(
                get: {
                    downloadsEnabled
                        && downloadCoordinator.errorMessage != nil
                },
                set: { isPresented in
                    if !isPresented {
                        downloadCoordinator.clearError()
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                downloadCoordinator.clearError()
            }
        } message: {
            Text(
                downloadCoordinator.errorMessage
                    ?? L10n.format("ui.music_collection.load_songs_failed", collectionTitle)
            )
        }
        .alert(
            "ui.library.play_all_failed",
            isPresented: Binding(
                get: { playbackErrorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        playbackErrorMessage = nil
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                playbackErrorMessage = nil
            }
        } message: {
            Text(playbackErrorMessage ?? L10n.string("ui.playlists.load_complete_failed"))
        }
    }

    private var displayedPlaylist: Playlist {
        playlist ?? initialPlaylist
    }

    private var downloadsEnabled: Bool {
        settings.isContentFeatureEnabled(.downloads)
    }

    private var artworkURL: URL? {
        // A refreshed empty cover must not fall back to the route's stale image.
        playlist.map { $0.artworkURL } ?? initialPlaylist.artworkURL
    }

    private var collectionTitle: String {
        prefersToplistLayout
            ? L10n.string("ui.toplists.title")
            : L10n.string("ui.common.playlist")
    }

    private var resolvedPalette: ArtworkDetailPalette {
        if settings.usesPlaylistArtworkColors, let artworkPalette { return artworkPalette }
        return .fallback(prefersDarkAppearance: systemColorScheme == .dark)
    }

    private var interfaceColorScheme: ColorScheme {
        resolvedPalette.colorScheme
    }

    private var artworkTransitionAnimation: Animation? {
        accessibilityReduceMotion ? nil : .easeOut(duration: 0.18)
    }

    private var isInitialLoading: Bool {
        guard playlist == nil else { return false }
        if case .loading = phase {
            return true
        }
        return false
    }

    private var initialFailureMessage: String? {
        guard playlist == nil, case .failed(let message) = phase else { return nil }
        return message
    }

    private var hasMoreTracks: Bool {
        guard case .loaded = phase,
              let playlist,
              !playlist.trackIDs.isEmpty else {
            return false
        }
        return loadedTrackOffset < playlist.trackIDs.count
    }

    private var downloadableSongIDs: [Int] {
        guard downloadsEnabled,
              let playlist else { return [] }
        let unavailableSongIDs = Set(downloads.downloads.map(\.id))
            .union(downloads.activeDownloads.keys)
        return MusicCollectionDownloadCoordinator.songIDs(
            in: playlist
        )
        .filter { !unavailableSongIDs.contains($0) }
    }

    private func updateTabViewBottomAccessoryVisibility() {
        setTabViewBottomAccessorySuppressed(
            downloadsEnabled
                && downloadCoordinator.isSelecting
        )
    }

    @ToolbarContentBuilder
    private func playlistToolbar(for playlist: Playlist) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if songToLocate != nil {
                ProgressView()
                    .accessibilityLabel("ui.collection.locating_playing")
            }
            if downloadsEnabled,
               downloadCoordinator.isPreparing {
                ProgressView()
                    .accessibilityLabel(
                        L10n.format(
                            "ui.downloads.preparing_song_count",
                            downloadCoordinator.preparingSongCount
                        )
                    )
            }

            Menu {
                NeteaseShareMenuContent(resource: .playlist(playlist))
            } label: {
                MusicToolbarSymbol(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel(L10n.format("ui.common.share_named", collectionTitle))
            .accessibilityIdentifier("collection-toolbar-share")

            Menu {
                if library.canDelete(playlist), playlist.trackCount > 1 {
                    Button("ui.playlists.order.tracks", systemImage: "arrow.up.arrow.down") { showsOrder = true }
                        .disabled(isLoadingMoreTracks || songToLocate != nil)
                }
                Button("ui.collection.locate_playing", systemImage: "scope") {
                    songToLocate = currentSongID
                }
                .disabled(currentSongID == nil || songToLocate != nil || isLoadingMoreTracks)
                Divider()

                if downloadsEnabled {
                    MusicCollectionDownloadMenuContent(
                        coordinator: downloadCoordinator,
                        downloadableSongCount:
                            downloadableSongIDs.count,
                        onDownloadAll: { quality in
                            startDownloadAll(quality: quality)
                        }
                    )

                    Divider()
                }

                Button {
                    library.toggle(playlist: playlist)
                } label: {
                    Label(
                        library.contains(playlist: playlist)
                            ? L10n.string("ui.common.unfavorite")
                            : L10n.string("ui.playlists.favorite"),
                        systemImage: library.contains(playlist: playlist) ? "checkmark" : "plus"
                    )
                }

                Button {
                    Task { await load() }
                } label: {
                    Label("ui.common.refresh", systemImage: "arrow.clockwise")
                }
            } label: {
                MusicToolbarSymbol(systemName: "ellipsis")
            }
            .accessibilityLabel("ui.common.more")
            .accessibilityIdentifier("collection-toolbar-more")
        }
        .sharedBackgroundVisibility(.visible)
    }

    @ToolbarContentBuilder
    private var downloadSelectionToolbar: some ToolbarContent {
        MusicCollectionDownloadSelectionToolbar(
            coordinator: downloadCoordinator,
            downloadableSongIDs: downloadableSongIDs,
            onDownloadSelection: { quality in
                startSelectedDownloads(quality: quality)
            }
        )
    }

    private func startDownloadAll(quality: MusicQuality) {
        guard downloadsEnabled,
              let playlist else { return }
        Task {
            await downloadCoordinator.downloadAll(
                in: playlist,
                quality: quality,
                api: api,
                downloads: downloads
            )
        }
    }

    private func startSelectedDownloads(quality: MusicQuality) {
        guard downloadsEnabled,
              let playlist else { return }
        Task {
            await downloadCoordinator.downloadSelection(
                in: playlist,
                quality: quality,
                api: api,
                downloads: downloads
            )
        }
    }

    private var currentSongID: Int? {
        guard case .loaded = phase,
              let song = player.currentSong, let playlist,
              playlist.tracks.contains(where: { $0.id == song.id })
                || playlist.trackIDs.contains(where: { $0.id == song.id }),
              !filterMusicCollectionTracks([song], query: searchQuery).isEmpty else { return nil }
        return song.id
    }

    private func locateSong(_ songID: Int) async {
        defer { songToLocate = nil }
        locateErrorMessage = nil
        guard var playlist else { return }
        let loadID = contentLoadID

        do {
            if !playlist.tracks.contains(where: { $0.id == songID }),
               let index = playlist.trackIDs.firstIndex(where: { $0.id == songID }) {
                let endOffset = max(
                    loadedTrackOffset,
                    min((index / trackPageSize + 1) * trackPageSize, playlist.trackIDs.count)
                )
                playlist.tracks = try await api.songDetailsCollection(
                    ids: playlist.trackIDs.prefix(endOffset).map(\.id),
                    prefetched: playlist.tracks
                )
                try Task.checkCancellation()
                guard contentLoadID == loadID else { return }
                self.playlist = playlist
                loadedTrackOffset = endOffset
                loadMoreTracksError = nil
                await persistContent()
            }
            guard playlist.tracks.contains(where: { $0.id == songID }) else {
                locateErrorMessage = L10n.string("ui.collection.locate_unavailable")
                return
            }
            guard filterMusicCollectionTracks(playlist.tracks, query: searchQuery)
                .contains(where: { $0.id == songID }) else { return }
            trackLocator.locate(songID)
        } catch is CancellationError {
            return
        } catch {
            locateErrorMessage = error.localizedDescription
        }
    }

    private func load(
        waitingForNavigationTransition: Bool = false
    ) async {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled, id == MeloXDesignPreview.toplist.id {
            playlist = MeloXDesignPreview.toplist
            loadedTrackOffset = MeloXDesignPreview.toplist.tracks.count
            phase = .loaded
            return
        }
        #endif
        let accountToken = settings.cookie
        let revision = library.playlistContentRevisions[id, default: 0]
        let loadID = UUID()
        contentLoadID = loadID
        songToLocate = nil
        trackLocator.reset()
        locateErrorMessage = nil
        let transitionDelay = navigationTransitionDelay(
            isEnabled: waitingForNavigationTransition
        )
        defer { transitionDelay.cancel() }

        if playlist == nil,
           let snapshot: PlaylistContentSnapshot = await api.pageContentCache.value(
               for: PlaylistContentSnapshot.cacheKey(id: id)
           ) {
            guard contentLoadID == loadID, accountToken == settings.cookie,
                  revision == library.playlistContentRevisions[id, default: 0] else { return }
            playlist = snapshot.playlist
            contentRevision = revision
            contentAccountToken = accountToken
            loadedTrackOffset = snapshot.loadedTrackOffset
            phase = .loaded
        }
        if playlist == nil {
            phase = .loading
        }
        loadMoreTracksError = nil
        do {
            let requestedTrackLimit = max(trackPageSize, loadedTrackOffset)
            let loadedPlaylist = try await api.playlist(
                id: id,
                trackLimit: requestedTrackLimit
            )
            guard loadedPlaylist.trackCount == 0 || !loadedPlaylist.tracks.isEmpty else {
                throw APIError.invalidResponse
            }
            try await transitionDelay.value
            guard contentLoadID == loadID, accountToken == settings.cookie,
                  revision == library.playlistContentRevisions[id, default: 0] else { return }
            playlist = loadedPlaylist
            contentRevision = revision
            contentAccountToken = accountToken
            loadedTrackOffset = min(
                requestedTrackLimit,
                loadedPlaylist.trackIDs.count
            )
            phase = .loaded
            await persistContent()
        } catch is CancellationError {
            return
        } catch {
            guard contentLoadID == loadID, accountToken == settings.cookie,
                  revision == library.playlistContentRevisions[id, default: 0] else { return }
            if playlist == nil {
                phase = .failed(error.localizedDescription)
            } else {
                phase = .loaded
                loadMoreTracksError = error.localizedDescription
            }
        }
    }

    private func removeSong(_ song: Song) async {
        guard let playlist, !isLoadingMoreTracks, songToLocate == nil else { return }
        let accountToken = settings.cookie
        isRemovingTrack = true
        defer { isRemovingTrack = false }
        do {
            try await library.remove(song: song, from: playlist)
            guard accountToken == settings.cookie else { return }
            // This detail is a value copy, independent of the sidebar summary.
            // Remove once locally even if the following detail request fails.
            if var updated = self.playlist,
               updated.tracks.contains(where: { $0.id == song.id }) || updated.trackIDs.contains(where: { $0.id == song.id }) {
                if let index = updated.removeSong(id: song.id), index < loadedTrackOffset {
                    loadedTrackOffset = max(0, loadedTrackOffset - 1)
                }
                self.playlist = updated
                contentRevision = nil // never persist old artwork after a write
            }
            await load()
            if loadMoreTracksError != nil {
                removalError = loadMoreTracksError
            }
        } catch {
            guard accountToken == settings.cookie else { return }
            removalError = error.localizedDescription
        }
    }

    private func loadMoreTracks() async {
        guard let currentPlaylist = playlist,
              !isLoadingMoreTracks,
              !isRemovingTrack,
              songToLocate == nil,
              loadedTrackOffset < currentPlaylist.trackIDs.count else {
            return
        }

        let loadID = contentLoadID
        let requestedOffset = loadedTrackOffset
        let trackIDs = currentPlaylist.trackIDs.map(\.id)
        isLoadingMoreTracks = true
        loadMoreTracksError = nil
        defer {
            isLoadingMoreTracks = false
        }

        do {
            let page = try await api.songDetailsPage(
                ids: trackIDs,
                offset: requestedOffset,
                limit: trackPageSize
            )
            try Task.checkCancellation()
            guard loadID == contentLoadID, playlist?.id == currentPlaylist.id,
                  loadedTrackOffset == requestedOffset else {
                return
            }

            var updatedPlaylist = playlist ?? currentPlaylist
            var loadedIDs = Set(updatedPlaylist.tracks.map(\.id))
            updatedPlaylist.tracks.append(
                contentsOf: page.songs.filter {
                    loadedIDs.insert($0.id).inserted
                }
            )
            playlist = updatedPlaylist
            loadedTrackOffset = page.nextOffset
            await persistContent()
        } catch is CancellationError {
            return
        } catch {
            loadMoreTracksError = error.localizedDescription
        }
    }

    private func persistContent() async {
        guard let playlist, contentAccountToken == settings.cookie,
              contentRevision == library.playlistContentRevisions[id, default: 0] else { return }
        await api.pageContentCache.store(
            PlaylistContentSnapshot(playlist: playlist, loadedTrackOffset: loadedTrackOffset),
            for: PlaylistContentSnapshot.cacheKey(id: id)
        )
    }

    private func playAll(shuffled: Bool, startingAt song: Song? = nil) async {
        guard let currentPlaylist = playlist else { return }

        // A newer tap supersedes this one: it owns the queue, and this call must
        // not touch the fill task or the error alert afterwards.
        let request = UUID()
        playRequestID = request
        playbackErrorMessage = nil
        defer { if playRequestID == request { playRequestID = nil } }

        let trackIDs = currentPlaylist.trackIDs.map(\.id)
        let loadedSongs = currentPlaylist.tracks

        // Nothing in memory to start from: fetch before playing, as before.
        guard !trackIDs.isEmpty, !loadedSongs.isEmpty else {
            await playFullyFetchedCollection(
                trackIDs: trackIDs,
                currentPlaylist: currentPlaylist,
                shuffled: shuffled,
                startingAt: song,
                request: request
            )
            return
        }

        // Start from the pages already loaded so the tap is not held behind the
        // rest of a large playlist; the remainder is appended in the background.
        let playlistID = currentPlaylist.id
        let generation: Int?
        if let song {
            generation = await player.play(song, in: loadedSongs, sourceID: currentPlaylist.id)
        } else {
            generation = await player.playAll(loadedSongs, sourceID: currentPlaylist.id, shuffled: shuffled)
        }
        // Only the generation matters here: it is claimed in tap order, so a
        // newer tap that already claimed makes this one stale. A newer tap that
        // has not claimed yet is superseded when it does, and if it fails this
        // fill still completes the queue that is playing.
        guard let generation,
              player.isCurrentQueueGeneration(generation) else { return }

        queueFillTask?.cancel()
        queueFillTask = Task { @MainActor in
            do {
                let songs = try await api.songDetailsCollection(
                    ids: trackIDs,
                    prefetched: loadedSongs
                )
                try Task.checkCancellation()
                // The full collection is in hand: cache it even when the queue
                // fill below is dropped, so the next tap does not refetch it.
                storeFullyLoadedTracks(songs, for: playlistID)
                await persistContent()
                // A newer queue won the race: the fill belongs to a playlist the
                // user already left, so drop it rather than mutate their queue.
                await player.appendQueueRemainder(
                    songs,
                    alreadyLoaded: loadedSongs,
                    generation: generation
                )
            } catch {
                // Playback already started on the loaded pages, so a failed fill
                // only leaves the queue short. Raising the play-all alert over a
                // song that is playing fine would be worse than the gap.
                return
            }
        }
    }

    private func playFullyFetchedCollection(
        trackIDs: [Int],
        currentPlaylist: Playlist,
        shuffled: Bool,
        startingAt song: Song?,
        request: UUID
    ) async {
        do {
            // A playlist whose detail response embeds `tracks` without `trackIds`
            // has nothing to fetch: play what is already there.
            let songs = trackIDs.isEmpty
                ? currentPlaylist.tracks
                : try await api.songDetailsCollection(
                    ids: trackIDs,
                    prefetched: currentPlaylist.tracks
                )
            try Task.checkCancellation()
            guard playlist?.id == currentPlaylist.id else { return }
            // The full collection is in hand: cache it even when a newer tap
            // takes the queue, so the next tap does not refetch it.
            if !trackIDs.isEmpty {
                storeFullyLoadedTracks(songs, for: currentPlaylist.id)
                await persistContent()
            }

            // `playRequestID` belongs to the phase before a generation is
            // claimed: a newer tap must win before either fetch calls `play`.
            guard playRequestID == request else { return }
            if let song {
                await player.play(song, in: songs, sourceID: currentPlaylist.id)
            } else {
                await player.playAll(songs, sourceID: currentPlaylist.id, shuffled: shuffled)
            }
        } catch is CancellationError {
            return
        } catch {
            guard playRequestID == request else { return }
            playbackErrorMessage = error.localizedDescription
        }
    }

    /// Folds a fully fetched collection back into the view state so the next
    /// tap is served from memory instead of re-requesting every missing batch.
    private func storeFullyLoadedTracks(_ songs: [Song], for playlistID: Int) {
        // Re-read the live playlist: `loadMoreTracks` / `locateSong` may have
        // appended pages or removed tracks while the fetch was in flight.
        guard var latest = playlist,
              latest.id == playlistID,
              !latest.trackIDs.isEmpty else { return }

        var songsByID = Dictionary(
            songs.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for track in latest.tracks where songsByID[track.id] == nil {
            songsByID[track.id] = track
        }

        var ordered = latest.trackIDs.compactMap { songsByID[$0.id] }
        let orderedIDs = Set(ordered.map(\.id))
        ordered.append(
            contentsOf: latest.tracks.filter { !orderedIDs.contains($0.id) }
        )

        latest.tracks = ordered
        playlist = latest
        loadedTrackOffset = latest.trackIDs.count
        loadMoreTracksError = nil
    }

    private func navigationTransitionDelay(
        isEnabled: Bool = true
    ) -> Task<Void, Error> {
        Task {
            guard isEnabled else { return }
            try await Task.sleep(
                for: MusicNavigationTransitionTiming.settleDelay
            )
        }
    }
}
