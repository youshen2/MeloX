import SwiftUI

enum DesktopArtistCatalogKind: Hashable {
    case albums
    case songs

    var title: String {
        switch self {
        case .albums: L10n.string("ui.desktop.artist.all_albums")
        case .songs: L10n.string("ui.desktop.artist.all_songs")
        }
    }

    var searchPrompt: String {
        switch self {
        case .albums: L10n.string("ui.desktop.artist.search_albums")
        case .songs: L10n.string("ui.desktop.artist.search_songs")
        }
    }

    var systemImage: String {
        switch self {
        case .albums: "square.stack"
        case .songs: "music.note.list"
        }
    }
}

struct DesktopArtistCatalogView: View {
    @Environment(DesktopAppModel.self) private var model

    let artistID: Int
    let artistName: String
    let kind: DesktopArtistCatalogKind

    @State private var albums: [Album] = []
    @State private var albumPages = DesktopArtistCatalogPages()
    @State private var songs: [Song] = []
    @State private var songPages = DesktopArtistCatalogPages()
    @State private var searchQuery = ""
    @State private var pageRequest = 0
    @State private var requestedOffset = 0

    private let columns = [GridItem(.adaptive(minimum: 145, maximum: 205), spacing: 20)]

    private var keyword: String { searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !keyword.isEmpty }
    private var nextOffset: Int { kind == .albums ? albumPages.nextOffset : songPages.nextOffset }
    private var hasMore: Bool { kind == .albums ? albumPages.hasMore : songPages.hasMore }
    private var isLoading: Bool { kind == .albums ? albumPages.isLoading : songPages.isLoading }
    private var errorMessage: String? { kind == .albums ? albumPages.errorMessage : songPages.errorMessage }

    var body: some View {
        ScrollView(.vertical) {
            catalogContent
        }
        .contentMargins(.bottom, 48, for: .scrollContent)
        .navigationTitle(kind.title)
        .searchable(text: $searchQuery, placement: .toolbar, prompt: Text(kind.searchPrompt))
        .task(id: LoadRequest(isSearching: isSearching, pageRequest: pageRequest)) {
            guard isSearching || nextOffset == requestedOffset else { return }
            await loadPages(all: isSearching)
        }
    }

    private var catalogContent: some View {
        let visibleAlbums = albums.filter { $0.matchesArtistCatalogSearch(keyword) }
        let visibleSongs = songs.filter { $0.matchesArtistCatalogSearch(keyword) }

        return VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.title)
                    .font(.largeTitle.bold())
                Text(artistName)
                    .foregroundStyle(.secondary)
            }

            if isSearching {
                DesktopArtistSearchStatus(
                    hasMore: hasMore, errorMessage: errorMessage,
                    isEmpty: visibleAlbums.isEmpty && visibleSongs.isEmpty,
                    retry: requestNextPage
                )
            }

            switch kind {
            case .albums:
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
            case .songs:
                DesktopCollectionTrackList(
                    songs: visibleSongs, sourceID: artistID, showsArtwork: true,
                    onPlaySong: { song in
                        await model.player.play(song, in: visibleSongs, sourceID: artistID, inListedOrder: isSearching)
                    }
                )
            }

            if !isSearching && hasMore {
                DesktopCollectionPaginationFooter(
                    isLoading: isLoading || nextOffset == 0,
                    failureMessage: errorMessage,
                    loadingTitle: L10n.string("ui.common.loading_more"),
                    action: { requestNextPage() }
                )
                .onScrollVisibilityChange { isVisible in
                    guard isVisible, nextOffset > 0, errorMessage == nil else { return }
                    requestNextPage()
                }
                .id(nextOffset)
            } else if !isSearching, albums.isEmpty, songs.isEmpty {
                ContentUnavailableView(
                    L10n.string("ui.desktop.artist.catalog_empty"),
                    systemImage: kind.systemImage
                )
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 30)
    }

    private func requestNextPage() {
        guard !isLoading else { return }
        requestedOffset = nextOffset
        pageRequest += 1
    }

    private func loadPages(all: Bool) async {
        switch kind {
        case .albums:
            await albumPages.load(all: all, append: { albums.append(contentsOf: $0) }) { offset, limit in
                try await model.api.artistAlbums(id: artistID, offset: offset, limit: limit)
            }
        case .songs:
            await songPages.load(all: all, append: { songs.append(contentsOf: $0) }) { offset, limit in
                try await model.api.artistSongs(id: artistID, offset: offset, limit: limit)
            }
        }
    }

    private func play(_ album: Album) {
        Task {
            guard let detail = try? await model.api.album(id: album.id) else { return }
            await model.player.playAll(detail.1, sourceID: album.id)
        }
    }

    private struct LoadRequest: Equatable {
        let isSearching: Bool
        let pageRequest: Int
    }
}

struct DesktopArtistSearchStatus: View {
    let hasMore: Bool
    let errorMessage: String?
    let isEmpty: Bool
    let retry: () -> Void

    var body: some View {
        if hasMore {
            DesktopCollectionPaginationFooter(
                isLoading: true, failureMessage: errorMessage,
                loadingTitle: L10n.string("ui.desktop.artist.search_loading"),
                action: { retry() }
            )
        } else if isEmpty {
            Text("ui.desktop.collection.search_empty")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
    }
}

extension Album {
    func matchesArtistCatalogSearch(_ keyword: String) -> Bool {
        keyword.isEmpty || name.localizedStandardContains(keyword)
            || artistText.localizedStandardContains(keyword)
    }
}

extension Song {
    func matchesArtistCatalogSearch(_ keyword: String) -> Bool {
        keyword.isEmpty || name.localizedStandardContains(keyword)
            || artistText.localizedStandardContains(keyword)
            || album?.name.localizedStandardContains(keyword) == true
            || aliases.contains { $0.localizedStandardContains(keyword) }
    }
}
