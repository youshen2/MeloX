import AppKit
import SwiftUI

struct DesktopTrackSelection {
    private(set) var ids: Set<Int> = []
    private var anchor: (index: Int, id: Int)?

    mutating func selectOnly(at index: Int, id: Int) {
        ids = [id]
        anchor = (index, id)
    }

    mutating func select(at index: Int, in songs: [Song], modifiers: NSEvent.ModifierFlags) {
        guard songs.indices.contains(index) else { return }
        let id = songs[index].id
        if modifiers.contains(.shift) {
            let start: Int
            if let anchor, songs.indices.contains(anchor.index), songs[anchor.index].id == anchor.id {
                start = anchor.index
            } else if let anchor, let fallback = songs.firstIndex(where: { $0.id == anchor.id }) {
                start = fallback
            } else {
                selectOnly(at: index, id: id)
                return
            }
            let range = songs[min(start, index)...max(start, index)].map(\.id)
            if modifiers.contains(.command) {
                ids.formUnion(range)
            } else {
                ids = Set(range)
            }
        } else if modifiers.contains(.command) {
            ids.formSymmetricDifference([id])
            anchor = ids.isEmpty ? nil : (index, id)
        } else {
            selectOnly(at: index, id: id)
        }
    }

    mutating func clear() {
        self = Self()
    }

    func selected(in songs: [Song]) -> [Song] {
        var remaining = ids
        return songs.filter { remaining.remove($0.id) != nil }
    }

    func targets(for song: Song, in songs: [Song]) -> [Song] {
        guard ids.contains(song.id) else { return [song] }
        let visible = selected(in: songs)
        return visible.count > 1 && visible.contains(where: { $0.id == song.id }) ? visible : [song]
    }
}

struct DesktopTrackRow: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let song: Song
    let index: Int
    let songs: [Song]
    @Binding var selection: DesktopTrackSelection
    var sourceID: Int?
    var showsArtwork = false
    var albumArtworkURL: URL? = nil
    // Default to compact metadata with artwork; collections can opt in.
    var showsAlbumColumn: Bool? = nil
    var displayNumber: String?
    var onRemoveSongs: (([Song]) -> Void)?
    var onUnlikeSongs: (([Song]) -> Void)?
    var onPlaySong: ((Song) async -> Void)?
    var isHighlighted = false
    var onDeleteFromCloud: (() -> Void)?

    @State private var isHovered = false
    @State private var showsPlaylistCreation = false
    @State private var playlistError: String?

    @FocusState private var rowFocused: Bool

    private var isSelected: Bool { selection.ids.contains(song.id) }

    private var isCurrent: Bool {
        model.player.currentSong?.id == song.id
    }

    var body: some View {
        HStack(spacing: 0) {
            trackContent
            if let onDeleteFromCloud {
                Button("ui.cloud.delete", systemImage: "trash", role: .destructive, action: onDeleteFromCloud)
                    .labelStyle(.iconOnly)
                    .help(L10n.string("ui.cloud.delete"))
                    .buttonStyle(.plain)
                    .padding(.trailing, 8)
            }
        }
        .background(
            isHighlighted
                ? Color.accentColor.opacity(0.16)
                : isSelected ? Color.primary.opacity(0.08)
                : isHovered ? Color.primary.opacity(0.045) : .clear,
            in: .rect(cornerRadius: 8)
        )
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .animation(
            reduceMotion ? nil : .easeOut(duration: 0.16),
            value: isHovered
        )
        .sheet(isPresented: $showsPlaylistCreation) {
            PlaylistCreationSheet { name, isPrivate in
                try await model.library.createPlaylist(name: name, isPrivate: isPrivate)
            }
        }
        .alert("ui.playlists.add_failed", isPresented: Binding(
            get: { playlistError != nil },
            set: { if !$0 { playlistError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { playlistError = nil }
        } message: {
            Text(playlistError ?? "")
        }
    }

    private var trackContent: some View {
        HStack(spacing: 12) {
            if showsArtwork {
                DesktopArtworkView(url: song.album?.artworkURL(dimension: 160) ?? albumArtworkURL, cornerRadius: 6)
                    .frame(width: 42, height: 42)
                    .scaleEffect(isHovered ? 1.025 : 1)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }

            Button(action: startPlayback) {
                ZStack {
                    if isHovered || isCurrent {
                        Image(
                            systemName: isCurrent && model.player.isPlaying
                                ? "waveform"
                                : "play.fill"
                        )
                        .foregroundStyle(isCurrent ? .red : .primary)
                    } else {
                        Text(displayNumber ?? L10n.integer(index + 1))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 36, height: showsArtwork ? 54 : 46)
                .contentShape(.rect)
                .pointerStyle(.link)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: 0.14),
                    value: isHovered
                )
            }
            .buttonStyle(.plain)
            .help(L10n.format("ui.common.play_named", song.name))

            VStack(alignment: .leading, spacing: 2) {
                song.markedTitle
                    .font(.system(size: 13.5, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? .red : .primary)
                    .lineLimit(1)
                    .allowsHitTesting(false)
                DesktopMusicCredits(artists: song.artists, linksEnabled: !song.isPodcastProgram)
                    .font(.system(size: 11.5))
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            if showsAlbumColumn ?? !showsArtwork {
                DesktopMusicCredits(album: song.album, linksEnabled: !song.isPodcastProgram)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .frame(maxWidth: 180, alignment: .leading)
            }

            Text(song.durationText)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
                .allowsHitTesting(false)

            songMenu
                .opacity(isHovered || isCurrent || isSelected ? 1 : 0.16)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: showsArtwork ? 54 : 46)
        .background {
            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: selectRow)
                .simultaneousGesture(TapGesture(count: 2).onEnded { startPlayback() })
        }
        .focusable()
        .focusEffectDisabled()
        .focused($rowFocused)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onKeyPress(.delete) {
            let targets = selection.selected(in: songs)
            guard !targets.isEmpty, let action = onRemoveSongs ?? onUnlikeSongs else { return .ignored }
            action(targets)
            return .handled
        }
        .contextMenu { songMenuContent }
    }

    private func selectRow() {
        selection.select(at: index, in: songs, modifiers: NSEvent.modifierFlags)
        rowFocused = true
    }

    private func startPlayback() {
        selection.selectOnly(at: index, id: song.id)
        rowFocused = true
        Task { await playSong() }
    }

    private func playSong() async {
        if let onPlaySong {
            await onPlaySong(song)
        } else {
            await model.player.play(song, in: songs, sourceID: sourceID)
        }
    }

    private var songMenu: some View {
        Menu {
            songMenuContent
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private var songMenuContent: some View {
        Button("ui.player.play_next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            Task { await model.player.playNext(song) }
        }
        Button("ui.player.add_to_queue", systemImage: "text.badge.plus") {
            model.player.addToPlaybackQueue(song)
        }

        Menu("ui.playlists.add_to", systemImage: "text.badge.plus") {
            Button("ui.playlists.create.title", systemImage: "plus") { showsPlaylistCreation = true }
                .disabled(!model.library.isLoggedIn)
            Divider()
            if model.library.ownedPlaylists.isEmpty {
                Text("ui.playlists.none_available")
            } else {
                ForEach(model.library.ownedPlaylists) { playlist in
                    Button(playlist.name) {
                        Task {
                            do {
                                try await model.library.add(song: song, to: playlist)
                            } catch {
                                playlistError = error.localizedDescription
                            }
                        }
                    }
                }
            }
        }

        let targets = selection.targets(for: song, in: songs)
        if let onRemoveSongs {
            let title: LocalizedStringKey = targets.count > 1
                ? "ui.playlists.remove_selected" : "ui.playlists.remove_song"
            Button(title, systemImage: "minus.circle", role: .destructive) {
                onRemoveSongs(targets)
            }
        }

        Divider()
        if let onUnlikeSongs, targets.count > 1 {
            Button("ui.song.unlike_selected", systemImage: "star.slash", role: .destructive) {
                onUnlikeSongs(targets)
            }
        } else {
            Button(
                model.library.contains(song: song)
                    ? L10n.string("ui.song.unlike")
                    : L10n.string("ui.song.like"),
                systemImage: model.library.contains(song: song) ? "star.fill" : "star"
            ) {
                model.library.toggle(song: song)
            }
        }
        Button("ui.common.download", systemImage: "arrow.down.circle") {
            model.downloads.start(song, quality: model.settings.quality)
        }

        Divider()
        Button("ui.song.view_information", systemImage: "info.circle") {
            model.ui.navigate(to: .song(song.id))
        }
        if let artist = song.artists.first {
            Button("ui.artist.go_to_generic", systemImage: "music.mic") {
                model.ui.navigate(to: .artist(artist.id))
            }
        }
        if let album = song.album {
            Button("ui.common.album", systemImage: "square.stack") {
                model.ui.navigate(to: .album(album.id))
            }
        }

        if let url = URL(string: "https://music.163.com/#/song?id=\(song.id)") {
            ShareLink(item: url) {
                Label("ui.common.share", systemImage: "square.and.arrow.up")
            }
        }
    }
}
