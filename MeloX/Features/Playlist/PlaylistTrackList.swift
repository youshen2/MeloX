import SwiftUI

struct PlaylistTrackList: View {
    @Environment(AppSettings.self) private var settings
    let tracks: [Song]
    let searchQuery: String
    let sourceID: Int
    let albumArtworkURL: URL?
    var onPlaySong: ((Song) async -> Void)?
    var onRemoveSong: ((Song) -> Void)?
    var downloadSelection: MusicCollectionDownloadCoordinator?
    var highlightedSongID: Int?

    var body: some View {
        let keywords = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = tracks.enumerated().filter { keywords.isEmpty || musicCollectionTrackMatches($0.element, keywords: keywords) }
        let visibleTracks = keywords.isEmpty ? tracks : entries.map(\.element)
        if entries.isEmpty {
            ContentUnavailableView("ui.songs.empty", systemImage: "music.note.list")
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 180)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(entries, id: \.element.id) { index, song in
                    PlaylistTrackRow(
                        song: song,
                        tracks: visibleTracks,
                        sourceID: sourceID,
                        index: index,
                        showsArtwork: settings.showsCollectionTrackArtwork,
                        albumArtworkURL: albumArtworkURL,
                        downloadSelection: downloadSelection,
                        onPlaySong: keywords.isEmpty ? onPlaySong : nil,
                        onRemoveSong: onRemoveSong,
                        isHighlighted: highlightedSongID == song.id
                    )
                    .id(song.id)

                    if index != entries.last?.offset {
                        Divider()
                            .overlay(Color.primary.opacity(0.12))
                            .padding(
                                .leading,
                                (settings.showsCollectionTrackArtwork ? 80 : 72)
                                    + (isSelectingDownloads ? 36 : 0)
                            )
                            .padding(.trailing, 20)
                    }
                }
            }
        }
    }

    private var isSelectingDownloads: Bool {
        downloadSelection?.isSelecting == true
    }
}

private struct PlaylistTrackRow: View {
    let song: Song
    let tracks: [Song]
    let sourceID: Int
    let index: Int
    let showsArtwork: Bool
    let albumArtworkURL: URL?
    let downloadSelection: MusicCollectionDownloadCoordinator?
    let onPlaySong: ((Song) async -> Void)?
    let onRemoveSong: ((Song) -> Void)?
    let isHighlighted: Bool

    @Environment(\.openMusicRoute) private var openMusicRoute
    @Environment(PlayerStore.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(DownloadStore.self) private var downloads
    @Environment(AppSettings.self) private var settings
    @Environment(\.musicCollectionDetailMetrics) private var detailMetrics

    @State private var presentedSheet: PlaylistSongSheet?

    private var isCurrentSong: Bool {
        player.currentSong?.id == song.id
    }

    private var isSelectingDownloads: Bool {
        downloadSelection?.isSelecting == true
    }

    private var isSelectedForDownload: Bool {
        downloadSelection?.selectedSongIDs.contains(song.id) == true
    }

    private var canSelectForDownload: Bool {
        !downloads.contains(songID: song.id)
            && !downloads.isDownloading(songID: song.id)
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: primaryAction) {
                HStack(spacing: 12) {
                    if isSelectingDownloads {
                        Image(
                            systemName: isSelectedForDownload
                                ? "checkmark.circle.fill"
                                : "circle"
                        )
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(
                            canSelectForDownload ? .primary : .tertiary
                        )
                        .frame(width: 24)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                    }

                    if showsArtwork {
                        ArtworkImage(url: song.album?.artworkURL(dimension: 160) ?? albumArtworkURL, cornerRadius: 5)
                            .frame(width: 48, height: 48)
                    }

                    trackNumberOrPlaybackStatus
                        .frame(width: showsArtwork ? 28 : 40)

                    VStack(alignment: .leading, spacing: 3) {
                        song.markedTitle
                            .font(.body)
                            .lineLimit(1)

                        if !usesWideTrackColumns {
                            Text(song.artistText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if usesWideTrackColumns {
                        Text(song.artistText)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .frame(width: detailMetrics.viewport.width * 0.25, alignment: .leading)
                        Text(song.durationText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isSelectingDownloads && !canSelectForDownload)
            .accessibilityLabel(primaryActionAccessibilityLabel)
            .accessibilityValue(primaryActionAccessibilityValue)
            .accessibilityIdentifier("collection-track-\(song.id)")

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

            if !isSelectingDownloads {
                Menu {
                    Button {
                        Task { await player.playNext(song) }
                    } label: {
                        Label(
                            "ui.player.play_next",
                            systemImage:
                                "text.line.first.and.arrowtriangle.forward"
                        )
                    }

                    if settings.isContentFeatureEnabled(.downloads) {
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

                    if let onRemoveSong {
                        Divider()
                        Button("ui.playlists.remove_song", systemImage: "minus.circle", role: .destructive) {
                            onRemoveSong(song)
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
                        .frame(width: 42, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(L10n.format("ui.song.more_actions", song.name))
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.vertical, showsArtwork ? 4 : 11)
        .background(
            isHighlighted ? Color.accentColor.opacity(0.16)
                : isCurrentSong ? Color.primary.opacity(0.10) : .clear
        )
        .musicMatchedTransitionSource(for: .song(song))
        .accessibilityElement(children: .contain)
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
    private var trackNumberOrPlaybackStatus: some View {
        if isCurrentSong && !isSelectingDownloads {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.60), lineWidth: 1.5)

                if player.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption.weight(.bold))
                }
            }
            .frame(width: showsArtwork ? 26 : 32, height: showsArtwork ? 26 : 32)
        } else {
            Text(
                (index + 1).formatted(
                    .number.locale(L10n.locale)
                )
            )
                .font(showsArtwork ? .body.weight(.semibold) : .title3)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private var usesWideTrackColumns: Bool {
        detailMetrics.usesAdaptiveHeader
            && detailMetrics.viewport.width >= 720
            && !detailMetrics.usesAccessibilityText
    }

    private var primaryActionAccessibilityLabel: String {
        L10n.format(
            "ui.accessibility.song_and_artist",
            song.accessibleName,
            song.artistText
        )
    }

    private var primaryActionAccessibilityValue: String {
        guard isSelectingDownloads else {
            return isCurrentSong ? L10n.string("ui.player.now_playing") : ""
        }
        if !canSelectForDownload {
            return downloads.contains(songID: song.id)
                ? L10n.string("ui.downloads.downloaded")
                : L10n.string("ui.downloads.downloading")
        }
        return isSelectedForDownload
            ? L10n.string("ui.common.selected")
            : L10n.string("ui.common.not_selected")
    }

    private func primaryAction() {
        if isSelectingDownloads {
            guard canSelectForDownload else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                downloadSelection?.toggleSelection(songID: song.id)
            }
        } else {
            playOrPause()
        }
    }

    private func playOrPause() {
        if isCurrentSong {
            player.togglePlayback()
        } else if let onPlaySong {
            Task { await onPlaySong(song) }
        } else {
            Task { await player.play(song, in: tracks, sourceID: sourceID) }
        }
    }
}

private enum PlaylistSongSheet: Identifiable {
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
