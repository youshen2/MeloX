import SwiftUI

struct ArtistTopSongsSection: View {
    let artist: Artist
    let songs: [Song]
    let palette: ArtworkDetailPalette
    let blurredBackdropImage: CGImage?
    let horizontalPadding: CGFloat

    private var previewSongs: [Song] {
        Array(songs.prefix(8))
    }

    var body: some View {
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink {
                    ArtistTopSongsView(
                        artist: artist,
                        songs: songs,
                        palette: palette,
                        blurredBackdropImage: blurredBackdropImage
                    )
                } label: {
                    HStack(spacing: 6) {
                        Text("ui.artist.top_songs")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, horizontalPadding)

                LazyVStack(spacing: 0) {
                    ForEach(previewSongs) { song in
                        ArtistTopSongRow(
                            song: song,
                            songs: songs,
                            sourceID: artist.id,
                            horizontalPadding: horizontalPadding
                        )

                        if song.id != previewSongs.last?.id {
                            Divider()
                                .overlay(Color.primary.opacity(0.12))
                                .padding(.leading, horizontalPadding + 62)
                                .padding(.trailing, horizontalPadding)
                        }
                    }
                }
            }
        }
    }
}

struct ArtistTopSongRow: View {
    let song: Song
    let songs: [Song]
    let sourceID: Int
    let horizontalPadding: CGFloat

    @Environment(\.openMusicRoute) private var openMusicRoute
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings

    @State private var presentedSheet: ArtistSongSheet?

    private var isCurrentSong: Bool {
        player.currentSong?.id == song.id
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if isCurrentSong {
                    player.togglePlayback()
                } else {
                    Task {
                        await player.play(song, in: songs, sourceID: sourceID)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    ArtworkImage(url: song.album?.artworkURL, cornerRadius: 8)
                        .frame(width: 50, height: 50)

                    VStack(alignment: .leading, spacing: 3) {
                        song.markedTitle
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let subtitleText {
                            Text(subtitleText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if settings.isContentFeatureEnabled(.downloads) {
                if downloads.isDownloading(songID: song.id) {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityLabel("ui.downloads.downloading")
                } else if downloads.contains(songID: song.id) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("ui.downloads.downloaded")
                }
            }

            Menu {
                Button {
                    Task { await player.playNext(song) }
                } label: {
                    Label(
                        "ui.player.play_next",
                        systemImage: "text.line.first.and.arrowtriangle.forward"
                    )
                }

                if settings.isContentFeatureEnabled(.downloads) {
                    downloadActions
                }

                Button {
                    openMusicRoute(.song(song))
                } label: {
                    Label("ui.song.credits.title", systemImage: "info.circle")
                }

                Button {
                    library.toggle(song: song)
                } label: {
                    Label(
                        library.contains(song: song)
                            ? L10n.string("ui.song.unlike")
                            : L10n.string("ui.song.like"),
                        systemImage: library.contains(song: song) ? "heart.slash" : "heart"
                    )
                }

                Button {
                    presentedSheet = .comments(song)
                } label: {
                    Label("ui.comments.title", systemImage: "bubble.left.and.bubble.right")
                }

                Button {
                    presentedSheet = .addToPlaylist(song)
                } label: {
                    Label("ui.playlists.add_to", systemImage: "text.badge.plus")
                }

                if let album = song.album {
                    Button {
                        openMusicRoute(.album(album))
                    } label: {
                        Label(
                            L10n.format("ui.album.go_to", album.name),
                            systemImage: "square.stack"
                        )
                    }
                }

                Menu {
                    NeteaseShareMenuContent(resource: .song(song))
                } label: {
                    Label("ui.common.share", systemImage: "square.and.arrow.up")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(L10n.format("ui.song.more_actions", song.name))
        }
        .padding(.leading, horizontalPadding)
        .padding(.trailing, max(horizontalPadding - 10, 4))
        .padding(.vertical, 7)
        .background(isCurrentSong ? Color.primary.opacity(0.10) : .clear)
        .musicMatchedTransitionSource(for: .song(song))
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
    }

    @ViewBuilder
    private var downloadActions: some View {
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

    private var subtitleText: String? {
        var components: [String] = []
        if let albumName = song.album?.name.trimmingCharacters(in: .whitespacesAndNewlines),
           !albumName.isEmpty {
            components.append(albumName)
        }
        if let publishTime = song.publishTime ?? song.album?.publishTime,
           publishTime > 0 {
            let year = Calendar.current.component(
                .year,
                from: Date(timeIntervalSince1970: publishTime / 1_000)
            )
            components.append(L10n.format("ui.common.year", year))
        }
        if components.isEmpty {
            let artistText = song.artistText.trimmingCharacters(in: .whitespacesAndNewlines)
            return artistText.isEmpty ? nil : artistText
        }
        return L10n.joined(
            components,
            separatorKey: "ui.common.metadata_separator"
        )
    }
}

struct ArtistTopSongsView: View {
    let artist: Artist
    let songs: [Song]
    let palette: ArtworkDetailPalette
    let blurredBackdropImage: CGImage?

    var body: some View {
        ZStack {
            MusicCollectionArtworkBackdrop(
                blurredArtworkImage: blurredBackdropImage,
                palette: palette
            )

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(songs) { song in
                        ArtistTopSongRow(
                            song: song,
                            songs: songs,
                            sourceID: artist.id,
                            horizontalPadding: 16
                        )

                        if song.id != songs.last?.id {
                            Divider()
                                .overlay(Color.primary.opacity(0.12))
                                .padding(.leading, 78)
                                .padding(.trailing, 16)
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.primary)
        .environment(\.colorScheme, palette.colorScheme)
        .toolbarColorScheme(palette.colorScheme, for: .navigationBar, .tabBar)
        .navigationTitle("ui.artist.top_songs")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private enum ArtistSongSheet: Identifiable {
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
