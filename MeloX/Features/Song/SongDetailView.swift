import SwiftUI

struct SongDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NeteaseAPI.self) private var api
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings

    let showsDismissButton: Bool

    @State private var song: Song
    @State private var lyricPayload: NeteaseLyricPayload?
    @State private var parsedLyrics: [LyricLine] = []
    @State private var isLoadingLyrics = false
    @State private var wiki: SongWiki?
    @State private var artistAvatars: [Int: URL] = [:]
    @State private var presentedSheet: SongDetailSheet?

    init(song: Song, showsDismissButton: Bool = false) {
        self.showsDismissButton = showsDismissButton
        _song = State(initialValue: song)
    }

    var body: some View {
        List {
            heroSection
            lyricsRowSection
            creditsSections
            albumSection
            if let wiki, !wiki.isEmpty {
                SongWikiSections(wiki: wiki)
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await loadAllData()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDismissButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("ui.song.wiki.close")
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                moreMenu
            }
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .comments(let selectedSong):
                SongCommentsSheet(song: selectedSong)
            case .addToPlaylist(let selectedSong):
                AddToPlaylistSheet(song: selectedSong)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .task(id: song.id) {
            await loadAllData()
        }
        .alert(
            "ui.error.favorite_failed",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { if !$0 { library.clearError() } }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
    }

    private var heroSection: some View {
        Section {
            SongCreditsHeaderView(song: song)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
    }

    private var lyricsRowSection: some View {
        Section {
            NavigationLink {
                SongLyricsReaderView(
                    song: song,
                    lyrics: parsedLyrics,
                    isPureMusic: lyricPayload?.isPureMusic == true,
                    isLoading: isLoadingLyrics
                )
            } label: {
                Label("ui.song.credits.view_lyrics", systemImage: "quote.bubble")
                    .font(.body)
            }
        }
    }

    @ViewBuilder
    private var creditsSections: some View {
        ForEach(creditSections) { section in
            Section {
                ForEach(section.people) { person in
                    SongCreditRowView(person: person)
                }
            } header: {
                Text(section.title)
                    .font(.headline)
                    .textCase(nil)
            }
        }
    }

    @ViewBuilder
    private var albumSection: some View {
        if let album = song.album {
            Section {
                NavigationLink(value: MusicRoute.album(album)) {
                    HStack(spacing: 12) {
                        ArtworkImage(url: album.artworkURL, cornerRadius: 8)
                            .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            album.markedTitle
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            if let publishTime = song.publishTime ?? album.publishTime,
                               publishTime > 0 {
                                Text(
                                    Date(timeIntervalSince1970: publishTime / 1_000),
                                    format: .dateTime.year().month().day()
                                )
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .musicMatchedTransitionSource(for: MusicRoute.album(album))
            } header: {
                Text("ui.common.album")
                    .font(.headline)
                    .textCase(nil)
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            if !song.isPodcastProgram {
                Button {
                    library.toggle(song: song)
                } label: {
                    Label(
                        library.contains(song: song)
                            ? L10n.string("ui.song.unlike")
                            : L10n.string("ui.song.like"),
                        systemImage: library.contains(song: song) ? "star.fill" : "star"
                    )
                }
            }

            Button {
                Task { await player.playNext(song) }
            } label: {
                Label(
                    "ui.player.play_next",
                    systemImage: "text.line.first.and.arrowtriangle.forward"
                )
            }

            Button {
                presentedSheet = .addToPlaylist(song)
            } label: {
                Label("ui.playlists.add_to", systemImage: "text.badge.plus")
            }

            if settings.isContentFeatureEnabled(.downloads) {
                downloadMenuContent
            }

            Divider()

            Button {
                presentedSheet = .comments(song)
            } label: {
                Label("ui.comments.view", systemImage: "bubble.left.and.bubble.right")
            }

            if let album = song.album {
                NavigationLink(value: MusicRoute.album(album)) {
                    Label(
                        L10n.format("ui.album.go_to", album.name),
                        systemImage: "square.stack"
                    )
                }
            }

            Divider()

            Menu {
                NeteaseShareMenuContent(resource: .song(song))
            } label: {
                Label("ui.song.share", systemImage: "square.and.arrow.up")
            }
        } label: {
            MusicToolbarSymbol(systemName: "ellipsis")
        }
        .accessibilityLabel("ui.common.more")
    }

    @ViewBuilder
    private var downloadMenuContent: some View {
        if downloads.isDownloading(songID: song.id) {
            Button {
                downloads.cancel(songID: song.id)
            } label: {
                Label("ui.downloads.cancel", systemImage: "xmark.circle")
            }
        } else if downloads.contains(songID: song.id) {
            Button(role: .destructive) {
                downloads.remove(songID: song.id)
            } label: {
                Label("ui.downloads.delete", systemImage: "trash")
            }
        } else {
            Menu {
                ForEach(MusicQuality.allCases) { quality in
                    Button(quality.title) {
                        downloads.start(song, quality: quality)
                    }
                }
            } label: {
                Label("ui.downloads.download_song", systemImage: "arrow.down.circle")
            }
        }
    }

    private var creditSections: [SongCreditSection] {
        SongCreditsBuilder.build(
            song: song,
            lyricPayload: lyricPayload,
            wiki: wiki,
            artistAvatars: artistAvatars
        )
    }

    private func loadAllData() async {
        let currentSongID = song.id
        isLoadingLyrics = true

        async let detailTask: Song? = try? api.songDetails(ids: [currentSongID]).first
        async let lyricsTask: NeteaseLyricPayload? = try? api.neteaseLyrics(id: currentSongID)
        async let wikiTask: SongWiki? = try? api.songWiki(id: currentSongID)

        if let detailedSong = await detailTask {
            guard !Task.isCancelled else { return }
            song = detailedSong
        }

        if let loadedPayload = await lyricsTask {
            guard !Task.isCancelled else { return }
            lyricPayload = loadedPayload
            parsedLyrics = LyricParser.parse(
                yrc: loadedPayload.yrc ?? "",
                lrc: loadedPayload.lrc ?? "",
                translatedYRC: loadedPayload.translatedYRC ?? "",
                translatedLRC: loadedPayload.translatedLRC ?? "",
                romanizedYRC: loadedPayload.romanizedYRC ?? "",
                romanizedLRC: loadedPayload.romanizedLRC ?? ""
            )
        }
        isLoadingLyrics = false

        if let loadedWiki = await wikiTask {
            guard !Task.isCancelled else { return }
            wiki = loadedWiki
        }

        await loadArtistAvatars()
    }

    private func loadArtistAvatars() async {
        let artistsNeedingAvatar = song.artists
            .filter { $0.id > 0 && $0.artworkURL == nil && artistAvatars[$0.id] == nil }
            .prefix(5)
        guard !artistsNeedingAvatar.isEmpty else { return }

        await withTaskGroup(of: (Int, URL?).self) { group in
            for artist in artistsNeedingAvatar {
                group.addTask {
                    let headInfo = try? await api.artistHeadInfo(id: artist.id)
                    return (artist.id, headInfo?.avatarURL)
                }
            }
            for await (artistID, url) in group {
                guard !Task.isCancelled else { return }
                if let url {
                    artistAvatars[artistID] = url
                }
            }
        }
    }
}

private enum SongDetailSheet: Identifiable {
    case comments(Song)
    case addToPlaylist(Song)

    var id: String {
        switch self {
        case .comments(let song):
            "comments-\(song.id)"
        case .addToPlaylist(let song):
            "add-to-playlist-\(song.id)"
        }
    }
}
