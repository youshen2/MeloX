import SwiftUI
import UniformTypeIdentifiers

struct DesktopLibraryView: View {
    @State private var trackSelection = DesktopTrackSelection()
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let section: DesktopSection

    @State private var pendingUnlike: [Song]?
    @State private var showsCreation = false
    @State private var showsOrder = false
    @State private var pendingDeletion: Playlist?
    @State private var isDeletingPlaylist = false
    @State private var deletionError: String?

    @State private var showsImporter = false
    @State private var playbackErrorMessage: String?
    @State private var playRequestID: UUID?
    @State private var trackLocator = DesktopCollectionTrackLocator()
    @State private var songToLocate: Int?
    @State private var locateErrorMessage: String?
    @State private var favoriteSearchText = ""

    private let columns = [
        GridItem(.adaptive(minimum: 145, maximum: 205), spacing: 20)
    ]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(section.title)
                            .font(.system(size: 32, weight: .bold))
                        Spacer()
                        headerActions
                    }

                    if section == .songs, let error = model.library.favoritesError {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error).foregroundStyle(.secondary)
                            Button("ui.common.retry") {
                                Task { await model.library.refreshFavorites(force: true) }
                            }
                            .disabled(model.library.refreshingFavorites)
                        }
                        if !model.library.favoriteSongs.isEmpty { content }
                    } else {
                        content
                    }
                }
                .padding(.horizontal, 34)
                .padding(.vertical, 28)
                .padding(.bottom, section == .songs ? 48 : 0)
            }
            .overlay(alignment: .bottomTrailing) {
                if section == .songs {
                    let title = L10n.string(
                        songToLocate == nil
                            ? "ui.collection.locate_playing"
                            : "ui.collection.locating_playing"
                    )
                    Button(title, systemImage: "scope") {
                        songToLocate = currentSongID
                    }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .disabled(currentSongID == nil || songToLocate != nil)
                    .help(title)
                    .padding(24)
                }
            }
            .task(id: songToLocate) {
                if let songToLocate { await locateSong(songToLocate) }
            }
            .task(id: trackLocator.request) {
                await trackLocator.scroll(using: proxy, reduceMotion: reduceMotion)
            }
        }
        .onChange(of: favoriteSearchQuery) { trackSelection.clear() }
        .onChange(of: section) {
            trackSelection.clear()
            songToLocate = nil
            trackLocator.reset()
            favoriteSearchText = ""
        }
        .toolbar {
            if section == .songs && !model.ui.isNowPlayingPresented {
                let searchField = ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("ui.library.search.prompt", text: $favoriteSearchText)
                            .textFieldStyle(.plain)
                        if !favoriteSearchText.isEmpty {
                            Button {
                                favoriteSearchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L10n.string("ui.library.search.clear"))
                            .accessibilityLabel("ui.library.search.clear")
                        }
                    }
                    .padding(.horizontal, 13)
                    .frame(width: 332, height: 36)
                    .background(.regularMaterial, in: .capsule)
                    .accessibilityElement(children: .contain)
                }
                if #available(macOS 26.0, *) {
                    searchField.sharedBackgroundVisibility(.hidden)
                } else {
                    searchField
                }
            }
        }
        .task(id: shouldLoadFavoriteSearch) {
            guard shouldLoadFavoriteSearch else { return }
            await model.library.loadRemainingFavoriteSongs()
        }
        .desktopLoadingStatus(
            L10n.string("ui.collection.locating_playing"),
            isPresented: songToLocate != nil
        )
        .navigationTitle(section.title)
        .alert("ui.collection.locate_failed", isPresented: Binding(
            get: { locateErrorMessage != nil },
            set: { if !$0 { locateErrorMessage = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { locateErrorMessage = nil }
        } message: {
            Text(locateErrorMessage ?? "")
        }
        .disabled(isDeletingPlaylist)
        .confirmationDialog(
            unlikeTitle,
            isPresented: Binding(
                get: { pendingUnlike != nil },
                set: { if !$0 { pendingUnlike = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingUnlike
        ) { selected in
            Button(unlikeTitle, role: .destructive) {
                trackSelection.clear()
                Task { await model.library.unlike(selected) }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { selected in
            if selected.count == 1, let song = selected.first {
                Text(song.name)
            } else {
                Text(L10n.format("ui.song.unlike_selected.message", L10n.integer(selected.count)))
            }
        }
        .confirmationDialog(
            "ui.playlists.delete.title",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { playlist in
            Button("ui.playlists.delete.action", role: .destructive) {
                Task { await deletePlaylist(playlist) }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { playlist in
            Text(L10n.format("ui.playlists.delete.message", playlist.name))
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { deletionError != nil },
            set: { if !$0 { deletionError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { deletionError = nil }
        } message: {
            Text(deletionError ?? "")
        }

        .task(id: section) {
            if section == .songs {
                await model.library.refreshFavorites()
            } else {
                await model.library.refresh()
            }
            if section == .cloud {
                await model.cloud.refresh()
            }
        }
        .sheet(isPresented: $showsOrder) {
            LibraryPlaylistOrderView(api: model.api, library: model.library)
        }
        .sheet(isPresented: $showsCreation) {
            PlaylistCreationSheet { name, isPrivate in
                try await model.library.createPlaylist(name: name, isPrivate: isPrivate)
            }
        }
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result,
                  let url = urls.first else { return }
            Task {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed { url.stopAccessingSecurityScopedResource() }
                }
                await model.cloud.upload(fileAt: url)
            }
        }
        .alert(
            L10n.string("ui.desktop.collection.play_all_failed"),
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
            Text(playbackErrorMessage ?? L10n.string("ui.desktop.collection.complete_list_failed"))
        }
    }

    private func deletePlaylist(_ playlist: Playlist) async {
        isDeletingPlaylist = true
        defer { isDeletingPlaylist = false }
        do {
            try await model.library.deletePlaylist(playlist)
        } catch {
            deletionError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var headerActions: some View {
        switch section {
        case .songs:
            Group {
                Button(action: { playFavoriteSongs() }) {
                    HStack(spacing: 7) {
                        Label("ui.common.play_all", systemImage: "play.fill")
                        if playRequestID != nil { ProgressView().controlSize(.small) }
                    }
                }
                Button("ui.player.shuffle", systemImage: "shuffle") {
                    playFavoriteSongs(shuffled: true)
                }
            }
            .disabled(
                model.library.favoriteSongs.isEmpty
                    || (!favoriteSearchQuery.isEmpty
                        && (model.library.hasMoreFavoriteSongs
                            || filteredFavoriteSongs.isEmpty))
            )
        case .downloads:
            Button("ui.common.play_all", systemImage: "play.fill") {
                Task { await model.player.playAll(model.downloads.downloadedSongs) }
            }
            .disabled(model.downloads.downloadedSongs.isEmpty)
        case .playlists:
            if model.library.favoritePlaylists.count > 1 {
                Button("ui.playlists.order.library", systemImage: "arrow.up.arrow.down") { showsOrder = true }
            }
            Button("ui.playlists.create.title", systemImage: "plus") { showsCreation = true }
                .disabled(!model.library.isLoggedIn)
        case .cloud:
            Button("ui.cloud.upload_music", systemImage: "plus") { showsImporter = true }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var content: some View {
        if isAwaitingInitialContent {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 340)
        } else {
            switch section {
            case .recent:
                songList(model.library.recentSongs)
            case .songs:
                favoriteSongList
            case .downloads:
                songList(model.downloads.downloadedSongs)
            case .cloud:
                cloudList
            case .playlists:
                playlistGrid
            case .artists:
                artistGrid
            case .albums:
                albumGrid
            case .podcasts:
                podcastGrid
            default:
                EmptyView()
            }
        }
    }

    private var favoriteSongList: some View {
        VStack(spacing: 0) {
            if !favoriteSearchQuery.isEmpty {
                Text(L10n.format(
                    "ui.library.search.results",
                    L10n.integer(filteredFavoriteSongs.count)
                ))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)
            }

            if !favoriteSearchQuery.isEmpty,
               filteredFavoriteSongs.isEmpty,
               !model.library.hasMoreFavoriteSongs {
                ContentUnavailableView(
                    "ui.library.search.empty.title",
                    systemImage: "magnifyingglass",
                    description: Text("ui.library.search.empty.description")
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            } else if !favoriteSearchQuery.isEmpty {
                if !filteredFavoriteSongs.isEmpty {
                    songList(filteredFavoriteSongs)
                }
            } else {
                songList(
                    model.library.favoriteSongs,
                    loadMoreToken: model.library.hasMoreFavoriteSongs
                        ? model.library.favoriteSongsNextOffset
                        : nil,
                    onLoadMore: {
                        await model.library.loadMoreFavoriteSongs()
                    }
                )
            }

            if model.library.hasMoreFavoriteSongs {
                DesktopCollectionPaginationFooter(
                    isLoading: model.library.isLoadingMoreFavoriteSongs
                        || (shouldLoadFavoriteSearch
                            && model.library.favoriteSongsLoadMoreError == nil),
                    failureMessage:
                        model.library.favoriteSongsLoadMoreError,
                    loadingTitle: L10n.string(
                        favoriteSearchQuery.isEmpty
                            ? "ui.common.loading_more_songs"
                            : "ui.library.search.loading"
                    )
                ) {
                    if favoriteSearchQuery.isEmpty {
                        await model.library.loadMoreFavoriteSongs()
                    } else {
                        await model.library.loadRemainingFavoriteSongs()
                    }
                }
            }
        }
    }

    private var unlikeTitle: LocalizedStringKey {
        (pendingUnlike?.count ?? 0) > 1 ? "ui.song.unlike_selected" : "ui.song.unlike"
    }

    private var favoriteSearchQuery: String {
        favoriteSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shouldLoadFavoriteSearch: Bool {
        section == .songs && !favoriteSearchQuery.isEmpty
            && model.library.hasMoreFavoriteSongs
    }

    private var filteredFavoriteSongs: [Song] {
        guard !favoriteSearchQuery.isEmpty else {
            return model.library.favoriteSongs
        }
        return model.library.favoriteSongs.filter { song in
            FavoriteSongSearch.matches(
                query: favoriteSearchQuery,
                title: song.markedName,
                artist: song.artistText,
                album: song.album?.name
            )
        }
    }

    private var isAwaitingInitialContent: Bool {
        switch section {
        case .recent:
            model.library.phase == .loading
                && model.library.recentSongs.isEmpty
        case .songs:
            model.library.favoriteSongs.isEmpty
                && (model.library.phase == .loading || model.library.refreshingFavorites)
        case .playlists:
            model.library.phase == .loading
                && model.library.favoritePlaylists.isEmpty
        case .artists:
            model.library.phase == .loading && model.library.favoriteArtists.isEmpty
        case .albums:
            model.library.phase == .loading
                && model.library.favoriteAlbums.isEmpty
        case .podcasts:
            model.library.phase == .loading
                && model.library.subscribedPodcasts.isEmpty
        case .cloud:
            (model.cloud.phase == .loading || model.cloud.isUploading)
                && model.cloud.items.isEmpty
        default:
            false
        }
    }

    @ViewBuilder
    private func songList(
        _ songs: [Song],
        loadMoreToken: Int? = nil,
        onLoadMore: (() async -> Void)? = nil
    ) -> some View {
        if songs.isEmpty {
            libraryEmptyView
        } else {
            LazyVStack(spacing: 2) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    let row = DesktopTrackRow(
                        song: song,
                        index: index,
                        songs: songs,
                        selection: $trackSelection,
                        showsArtwork: true,
                        onUnlikeSongs: section == .songs ? { pendingUnlike = $0 } : nil,
                        onPlaySong: section == .songs ? { song in playFavoriteSongs(startingAt: song) } : nil,
                        isHighlighted: section == .songs
                            && trackLocator.highlightedSongID == song.id
                    )
                    .id(song.id)

                    if song.id == songs.last?.id,
                       let loadMoreToken,
                       let onLoadMore {
                        row.task(id: loadMoreToken) {
                            await onLoadMore()
                        }
                    } else {
                        row
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var playlistGrid: some View {
        let playlists = model.library.favoritePlaylists
        if playlists.isEmpty {
            libraryEmptyView
        } else {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(playlists) { playlist in
                    DesktopMediaCard(
                        title: playlist.name,
                        subtitle: playlist.creator?.nickname,
                        artworkURL: playlist.artworkURL,
                        playCount: playlist.playCount,
                        showsPlayCount: model.settings.showPlayCount,
                        action: { model.ui.navigate(to: .playlist(playlist.id)) },
                        playAction: { play(playlist) }
                    )
                    .contextMenu {
                        if model.library.canDelete(playlist) {
                            Button("ui.playlists.delete.action", systemImage: "trash", role: .destructive) {
                                pendingDeletion = playlist
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var artistGrid: some View {
        if model.library.favoriteArtists.isEmpty {
            ContentUnavailableView("ui.library.artists.empty", systemImage: "music.mic")
                .frame(maxWidth: .infinity, minHeight: 260)
        } else {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(model.library.favoriteArtists) { artist in
                    DesktopMediaCard(
                        title: artist.name,
                        subtitle: artist.aliases.first,
                        linksTitle: true,
                        artworkURL: artist.artworkURL,
                        isCircular: true,
                        action: { model.ui.navigate(to: .artist(artist.id)) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var albumGrid: some View {
        let albums = model.library.favoriteAlbums
        if albums.isEmpty {
            libraryEmptyView
        } else {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(albums) { album in
                    DesktopMediaCard(
                        title: album.markedName,
                        creditArtists: album.artists,
                        artworkURL: album.artworkURL,
                        action: { model.ui.navigate(to: .album(album.id)) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var podcastGrid: some View {
        let podcasts = model.library.subscribedPodcasts
        if podcasts.isEmpty {
            libraryEmptyView
        } else {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(podcasts) { podcast in
                    let card = DesktopMediaCard(
                        title: podcast.name,
                        subtitle: podcast.subtitle,
                        artworkURL: podcast.artworkURL,
                        action: { model.ui.navigate(to: .podcast(podcast.id)) }
                    )

                    if podcast.id == podcasts.last?.id,
                       model.library.hasMoreSubscribedPodcasts {
                        card.task(
                            id: model.library.subscribedPodcastsNextOffset
                        ) {
                            await model.library.loadMoreSubscribedPodcasts()
                        }
                    } else {
                        card
                    }
                }
            }

            if model.library.hasMoreSubscribedPodcasts {
                DesktopCollectionPaginationFooter(
                    isLoading:
                        model.library.isLoadingMoreSubscribedPodcasts,
                    failureMessage:
                        model.library.subscribedPodcastsLoadMoreError,
                    loadingTitle: L10n.string("ui.podcasts.loading_more")
                ) {
                    await model.library.loadMoreSubscribedPodcasts()
                }
            }
        }
    }

    @ViewBuilder
    private var cloudList: some View {
        if model.cloud.items.isEmpty {
            libraryEmptyView
        } else {
            LazyVStack(spacing: 2) {
                ForEach(Array(model.cloud.items.enumerated()), id: \.element.id) { index, item in
                    DesktopTrackRow(
                        song: item.simpleSong,
                        index: index,
                        songs: model.cloud.songs,
                        selection: $trackSelection,
                        showsArtwork: true,
                        onDeleteFromCloud: { Task { await model.cloud.delete(item) } }
                    )
                    .task { await model.cloud.loadMoreIfNeeded(after: item) }
                }
            }
        }
    }

    private var libraryEmptyView: some View {
        ContentUnavailableView {
            Label(
                model.library.isLoggedIn
                    ? L10n.string("ui.desktop.library.empty")
                    : L10n.string("ui.desktop.library.sign_in_title"),
                systemImage: section.systemImage
            )
        } description: {
            Text(
                model.library.isLoggedIn
                    ? L10n.string("ui.desktop.library.empty.message")
                    : L10n.string("ui.desktop.library.sign_in_message")
            )
        } actions: {
            if !model.library.isLoggedIn {
                Button("ui.common.login") { model.ui.sheet = .login }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 340)
    }

    private func play(_ playlist: Playlist) {
        Task {
            guard let detail = try? await model.api.playlist(
                id: playlist.id,
                trackLimit: nil
            ) else { return }
            await model.player.playAll(detail.tracks, sourceID: playlist.id)
        }
    }

    private var currentSongID: Int? {
        guard let song = model.player.currentSong,
              model.library.contains(song: song) else { return nil }
        return song.id
    }

    private func locateSong(_ songID: Int) async {
        defer { songToLocate = nil }
        locateErrorMessage = nil
        let isLoaded = await model.library.loadFavoriteSongForLocation(songID)
        guard !Task.isCancelled else { return }
        guard isLoaded else {
            locateErrorMessage = model.library.favoriteSongsLoadMoreError
                ?? L10n.string("ui.collection.locate_unavailable")
            return
        }
        trackLocator.locate(songID)
    }

    private func playFavoriteSongs(startingAt song: Song? = nil, shuffled: Bool = false) {
        // A newer tap supersedes this one. Without this the fetch before `play`
        // decides the winner, so a slow first tap would play after a fast second.
        let request = UUID()
        playRequestID = request
        playbackErrorMessage = nil

        Task { @MainActor in
            defer { if playRequestID == request { playRequestID = nil } }
            do {
                let songs: [Song]
                if favoriteSearchQuery.isEmpty {
                    songs = try await model.library.favoriteSongsForPlayback()
                } else {
                    songs = filteredFavoriteSongs
                }
                try Task.checkCancellation()
                guard playRequestID == request else { return }
                let sourceID = model.library.likedPlaylistID
                if let song {
                    await model.player.play(song, in: songs, sourceID: sourceID)
                } else {
                    await model.player.playAll(songs, sourceID: sourceID, shuffled: shuffled)
                }
            } catch is CancellationError {
                return
            } catch {
                guard playRequestID == request else { return }
                playbackErrorMessage = error.localizedDescription
            }
        }
    }
}
