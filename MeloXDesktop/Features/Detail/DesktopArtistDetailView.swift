import SwiftUI

struct DesktopArtistDetailView: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let artistID: Int

    @State private var artist: Artist?
    @State private var songs: [Song] = []
    @State private var albums: [Album] = []
    @State private var albumPages = DesktopArtistCatalogPages()
    @State private var catalogSongs: [Song] = []
    @State private var songPages = DesktopArtistCatalogPages()
    @State private var isFollowed = false
    @State private var isChangingFollowState = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var operationError: String?
    @State private var searchQuery = ""
    @State private var albumRetry = 0
    @State private var songRetry = 0

    private let columns = [
        GridItem(.adaptive(minimum: 145, maximum: 205), spacing: 20)
    ]

    private var keyword: String { searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !keyword.isEmpty }

    var body: some View {
        Group {
            if let artist {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        artistHero(artist)

                        releasesAndSongs(for: artist)
                            .padding(.horizontal, 34)
                            .padding(.bottom, 30)
                    }
                }
                .ignoresSafeArea(edges: .top)
            } else if isLoading {
                DesktopDetailLoadingView(message: L10n.string("ui.artist.loading"))
            } else {
                DesktopDetailErrorView(message: errorMessage ?? L10n.string("ui.error.unknown")) {
                    Task { await load() }
                }
            }
        }
        .navigationTitle(artist?.name ?? L10n.string("ui.common.artist"))
        .searchable(text: $searchQuery, placement: .toolbar, prompt: "ui.desktop.artist.search_prompt")
        .task {
            if artist == nil { await load() }
        }
        .task(id: CatalogRequest(isSearching: isSearching, retry: albumRetry)) {
            guard isSearching || albumPages.nextOffset == 0 else { return }
            await albumPages.load(all: isSearching, append: { albums.append(contentsOf: $0) }) { offset, limit in
                try await model.api.artistAlbums(id: artistID, offset: offset, limit: limit)
            }
        }
        .task(id: CatalogRequest(isSearching: isSearching, retry: songRetry)) {
            guard isSearching else { return }
            await songPages.load(all: true, append: { catalogSongs.append(contentsOf: $0) }) { offset, limit in
                try await model.api.artistSongs(id: artistID, offset: offset, limit: limit)
            }
        }
        .animation(
            reduceMotion ? nil : .smooth(duration: 0.30),
            value: isLoading
        )
        .alert(
            L10n.string("ui.desktop.artist.follow_failed"),
            isPresented: Binding(
                get: { operationError != nil },
                set: { if !$0 { operationError = nil } }
            )
        ) {
            Button("ui.common.ok") { operationError = nil }
        } message: {
            Text(operationError ?? L10n.string("ui.error.netease_operation_incomplete"))
        }
    }

    private func releasesAndSongs(for artist: Artist) -> some View {
        HStack(alignment: .top, spacing: 36) {
            albumSection(for: artist)
            songSection(for: artist)
        }
    }

    private func albumSection(for artist: Artist) -> some View {
        let visibleAlbums = isSearching
            ? albums.filter { $0.matchesArtistCatalogSearch(keyword) }
            : Array(albums.prefix(8))

        return VStack(alignment: .leading, spacing: 12) {
            DesktopSectionHeader(
                title: isSearching ? DesktopArtistCatalogKind.albums.title
                    : L10n.string("ui.desktop.artist.latest_releases"),
                trailingTitle: L10n.string("ui.common.view_all")
            ) {
                model.ui.navigate(to: .artistCatalog(id: artist.id, name: artist.name, kind: .albums))
            }
            if isSearching {
                DesktopArtistSearchStatus(
                    hasMore: albumPages.hasMore, errorMessage: albumPages.errorMessage,
                    isEmpty: visibleAlbums.isEmpty, retry: { albumRetry += 1 }
                )
            } else if albumPages.nextOffset == 0 && albumPages.hasMore {
                DesktopCollectionPaginationFooter(
                    isLoading: true, failureMessage: albumPages.errorMessage,
                    loadingTitle: L10n.string("ui.common.loading"),
                    action: { albumRetry += 1 }
                )
            }
            LazyVGrid(columns: columns, spacing: 22) {
                ForEach(visibleAlbums) { album in
                    DesktopMediaCard(
                        title: album.markedName,
                        creditArtists: album.artists,
                        artworkURL: album.artworkURL,
                        action: { model.ui.navigate(to: .album(album.id)) },
                        playAction: { play(album) }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func songSection(for artist: Artist) -> some View {
        let visibleSongs = isSearching
            ? catalogSongs.filter { $0.matchesArtistCatalogSearch(keyword) }
            : Array(songs.prefix(12))

        return VStack(alignment: .leading, spacing: 12) {
            DesktopSectionHeader(
                title: isSearching ? DesktopArtistCatalogKind.songs.title
                    : L10n.string("ui.artist.popular_songs"),
                trailingTitle: L10n.string("ui.common.view_all")
            ) {
                model.ui.navigate(to: .artistCatalog(id: artist.id, name: artist.name, kind: .songs))
            }
            if isSearching {
                DesktopArtistSearchStatus(
                    hasMore: songPages.hasMore, errorMessage: songPages.errorMessage,
                    isEmpty: visibleSongs.isEmpty, retry: { songRetry += 1 }
                )
            }
            DesktopCollectionTrackList(
                songs: visibleSongs, sourceID: artist.id,
                onPlaySong: { song in
                    await model.player.play(song, in: visibleSongs, sourceID: artist.id, inListedOrder: isSearching)
                }
            )
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func artistHero(_ artist: Artist) -> some View {
        ZStack(alignment: .bottomLeading) {
            DesktopArtworkView(
                url: artist.artworkURL,
                cornerRadius: 0
            )
            .frame(maxWidth: .infinity)
            .frame(height: 380)
            .scaleEffect(1.38)
            .blur(radius: 48)
            .opacity(0.58)

            LinearGradient(
                colors: [
                    Color.black.opacity(0.08),
                    Color.black.opacity(0.18),
                    Color.black.opacity(0.62),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Spacer()
                    DesktopCircularArtworkView(url: artist.artworkURL)
                        .frame(width: 190, height: 190)
                        .shadow(radius: 18, y: 8)
                    Spacer()
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await model.player.playAll(songs, sourceID: artist.id) }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(.red, in: .circle)
                    }
                    .buttonStyle(.plain)

                    Button(
                        isFollowed
                            ? L10n.string("ui.desktop.artist.following")
                            : L10n.string("ui.desktop.artist.follow"),
                        systemImage: isFollowed ? "checkmark" : "plus"
                    ) {
                        toggleFollowState(artist)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .disabled(isChangingFollowState)

                    if let url = URL(
                        string: "https://music.163.com/#/artist?id=\(artist.id)"
                    ) {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                        .help(L10n.string("ui.common.share"))
                    }

                    Text(artist.name)
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.leading, 4)
                }
            }
            .padding(34)
        }
        .frame(height: 380)
        .clipped()
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let detail = try await model.api.artist(id: artistID)
            try Task.checkCancellation()
            artist = detail.artist
            songs = detail.hotSongs
            isFollowed = detail.artist.isFollowed
                || model.library.contains(artist: detail.artist)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private struct CatalogRequest: Equatable {
        let isSearching: Bool
        let retry: Int
    }

    private func toggleFollowState(_ artist: Artist) {
        guard !isChangingFollowState else { return }
        let requested = !isFollowed
        let previous = isFollowed
        isChangingFollowState = true
        isFollowed = requested

        Task {
            defer { isChangingFollowState = false }
            do {
                try await model.library.setArtistFollowed(
                    artist,
                    isFollowed: requested
                )
            } catch {
                isFollowed = previous
                operationError = error.localizedDescription
            }
        }
    }

    private func play(_ album: Album) {
        Task {
            guard let detail = try? await model.api.album(id: album.id) else { return }
            await model.player.playAll(detail.1, sourceID: album.id)
        }
    }
}
