import SwiftUI

struct ArtistDetailView: View {
    let id: Int

    @Environment(NeteaseAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    @State private var artist: Artist?
    @State private var headInfo: ArtistHeadInfo?
    @State private var isFollowed = false
    @State private var isChangingFollowState = false
    @State private var followError: String?
    @State private var songs: [Song] = []
    @State private var albums: [Album] = []
    @State private var phase: LoadingPhase = .loading
    @State private var reloadToken = 0
    @State private var artworkPalette: ArtworkDetailPalette?
    @State private var blurredBackdropImage: CGImage?
    @State private var showsArtistInfo = false

    var body: some View {
        Group {
            switch phase {
            case .loading where artist == nil:
                ProgressView("ui.artist.loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message) where artist == nil:
                ConnectionUnavailableView(message: message) {
                    reloadToken += 1
                }
            default:
                if let artist {
                    ArtistDetailContent(
                        artist: artist,
                        heroArtworkURL: heroArtworkURL,
                        songs: songs,
                        albums: albums,
                        palette: resolvedPalette,
                        blurredBackdropImage: blurredBackdropImage,
                        isFollowed: isFollowed,
                        isChangingFollowState: isChangingFollowState,
                        canFollow: library.isLoggedIn,
                        isPlayingArtist: isPlayingArtist,
                        onShowInfo: { showsArtistInfo = true },
                        onPlay: handlePlayTap,
                        onToggleFollow: {
                            Task { await toggleFollow(artist) }
                        },
                        onRefresh: { await load() }
                    )
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(interfaceColorScheme, for: .navigationBar, .tabBar)
        .toolbar {
            if let artist {
                artistToolbar(for: artist)
            }
        }
        .environment(\.colorScheme, interfaceColorScheme)
        .sheet(isPresented: $showsArtistInfo) {
            if let artist {
                ArtistInfoSheet(artist: artist, headInfo: headInfo)
            }
        }
        .alert("ui.desktop.artist.follow_failed", isPresented: Binding(
            get: { followError != nil },
            set: { if !$0 { followError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { followError = nil }
        } message: {
            Text(followError ?? "")
        }
        .task(id: reloadToken) {
            guard artist == nil else { return }
            await load()
        }
        .task(id: heroArtworkURL) {
            await loadArtworkAssets()
        }
    }

    private var heroArtworkURL: URL? {
        headInfo?.avatarURL
            ?? headInfo?.heroArtworkURL
            ?? artist?.artworkURL
            ?? artist?.heroArtworkURL
    }

    private var resolvedPalette: ArtworkDetailPalette {
        artworkPalette
            ?? .fallback(prefersDarkAppearance: systemColorScheme == .dark)
    }

    private var interfaceColorScheme: ColorScheme {
        artist == nil ? systemColorScheme : resolvedPalette.colorScheme
    }

    private var artworkTransitionAnimation: Animation? {
        accessibilityReduceMotion ? nil : .easeOut(duration: 0.20)
    }

    private var isPlayingArtist: Bool {
        guard player.isPlaying, let current = player.currentSong else {
            return false
        }
        return songs.contains(where: { $0.id == current.id })
    }

    @ToolbarContentBuilder
    private func artistToolbar(for artist: Artist) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let shareURL = URL(string: "https://music.163.com/artist?id=\(artist.id)") {
                ShareLink(item: shareURL) {
                    MusicToolbarSymbol(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("ui.artist.share")
            }

            Menu {
                Button {
                    showsArtistInfo = true
                } label: {
                    Label("ui.artist.info.title", systemImage: "info.circle")
                }

                Button {
                    Task { await toggleFollow(artist) }
                } label: {
                    Label(
                        isFollowed
                            ? L10n.string("ui.desktop.artist.following")
                            : L10n.string("ui.desktop.artist.follow"),
                        systemImage: isFollowed ? "star.fill" : "star"
                    )
                }
                .disabled(isChangingFollowState || !library.isLoggedIn)

                Divider()

                Button {
                    Task { await player.playAll(songs, sourceID: artist.id) }
                } label: {
                    Label("ui.artist.play_popular_songs", systemImage: "play.fill")
                }
                .disabled(songs.isEmpty)

                Button {
                    Task { await player.playAll(songs, sourceID: artist.id, shuffled: true) }
                } label: {
                    Label("ui.player.shuffle", systemImage: "shuffle")
                }
                .disabled(songs.isEmpty)

                Divider()

                Button {
                    Task { await load() }
                } label: {
                    Label("ui.common.refresh", systemImage: "arrow.clockwise")
                }
            } label: {
                MusicToolbarSymbol(systemName: "ellipsis")
            }
            .accessibilityLabel("ui.common.more")
        }
        .sharedBackgroundVisibility(.visible)
    }

    private func handlePlayTap() {
        if isPlayingArtist {
            player.togglePlayback()
        } else if let artist {
            Task { await player.playAll(songs, sourceID: artist.id) }
        }
    }

    private func toggleFollow(_ artist: Artist) async {
        guard !isChangingFollowState else { return }
        let previous = isFollowed
        isFollowed.toggle()
        isChangingFollowState = true
        defer { isChangingFollowState = false }
        do {
            try await library.setArtistFollowed(artist, isFollowed: isFollowed)
        } catch {
            isFollowed = previous
            followError = error.localizedDescription
        }
    }

    private func load() async {
        if artist == nil {
            phase = .loading
        }
        do {
            async let artistTask = api.artist(id: id)
            async let headInfoTask: ArtistHeadInfo? = try? api.artistHeadInfo(id: id)

            let (loadedArtist, loadedSongs, loadedAlbums) = try await artistTask
            let loadedHeadInfo = await headInfoTask
            try Task.checkCancellation()

            artist = loadedArtist
            headInfo = loadedHeadInfo
            songs = loadedSongs
            albums = loadedAlbums
            isFollowed = loadedArtist.isFollowed || library.contains(artist: loadedArtist)
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            if artist == nil {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func loadArtworkAssets() async {
        guard let url = heroArtworkURL else { return }
        if let cached = ArtworkAccentColorProvider.cachedDetailAssets(for: url) {
            artworkPalette = cached.palette
            blurredBackdropImage = cached.blurredBackdropImage
            return
        }
        let loadedAssets = await ArtworkAccentColorProvider.shared.detailAssets(
            for: url,
            fallbackPrefersDarkAppearance: systemColorScheme == .dark
        )
        guard !Task.isCancelled else { return }
        withAnimation(artworkTransitionAnimation) {
            artworkPalette = loadedAssets.palette
            blurredBackdropImage = loadedAssets.blurredBackdropImage
        }
    }
}
