import SwiftUI

struct DesktopPlaylistDetailView: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let playlistID: Int

    @State private var playlist: Playlist?
    @State private var showsOrder = false
    @State private var pendingRemoval: [Song]?
    @State private var isRemovingTrack = false
    @State private var removalError: String?

    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var loadedTrackOffset = 0
    @State private var isLoadingMoreTracks = false
    @State private var loadMoreTracksError: String?
    @State private var playbackErrorMessage: String?
    @State private var playRequestID: UUID?
    @State private var queueFillTask: Task<Void, Never>?
    @State private var trackLocator = DesktopCollectionTrackLocator()
    @State private var songToLocate: Int?
    @State private var locateErrorMessage: String?

    private let trackPageSize = 100

    var body: some View {
        Group {
            if let playlist {
                ScrollViewReader { proxy in
                    ScrollView {
                        // Keep one lazy container for the track rows so appending
                        // a page does not remeasure nested lazy stacks.
                        VStack(alignment: .leading, spacing: 34) {
                            DesktopCollectionHeader(
                                artworkURL: playlist.artworkURL,
                                kind: playlist.isOfficialToplist
                                    ? L10n.string("ui.category.toplists")
                                    : L10n.string("ui.common.playlist"),
                                title: playlist.name,
                                subtitle: playlist.creator?.nickname,
                                metadata: metadata(for: playlist),
                                description: playlist.playlistDescription,
                                songs: songs,
                                sourceID: playlist.id,
                                isFavorite: model.library.contains(playlist: playlist),
                                favoriteAction: {
                                    model.library.toggle(playlist: playlist)
                                },
                                shareURL: URL(
                                    string: "https://music.163.com/#/playlist?id=\(playlist.id)"
                                ),
                                onPlayAll: { shuffled in
                                    await playAll(shuffled: shuffled)
                                }
                            )

                            Divider()
                            DesktopCollectionTrackList(
                                songs: songs,
                                sourceID: playlist.id,
                                showsArtwork: model.settings.showsCollectionTrackArtwork,
                                footer: hasMoreTracks ? {
                                    AnyView(
                                        DesktopCollectionPaginationFooter(
                                            isLoading: isLoadingMoreTracks,
                                            failureMessage: loadMoreTracksError,
                                            loadToken: songToLocate == nil
                                                ? loadedTrackOffset
                                                : nil
                                        ) {
                                            await loadMoreTracks()
                                        }
                                    )
                                } : nil,
                                onRemoveSongs: model.library.canDelete(playlist)
                                    && !isLoadingMoreTracks && songToLocate == nil
                                    ? { pendingRemoval = $0 }
                                    : nil,
                                onPlaySong: { song in
                                    await playAll(shuffled: false, startingAt: song)
                                },
                                highlightedSongID: trackLocator.highlightedSongID
                            )
                        }
                        .padding(.horizontal, 42)
                        .padding(.vertical, 34)
                    }
                    .contentMargins(.bottom, 48, for: .scrollContent)
                    .overlay(alignment: .bottomTrailing) {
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
                        .disabled(
                            currentSongID == nil || isLoading
                                || isLoadingMoreTracks || songToLocate != nil
                        )
                        .help(title)
                        .padding(24)
                    }
                    .task(id: songToLocate) {
                        if let songToLocate {
                            await locateSong(songToLocate)
                        }
                    }
                    .task(id: trackLocator.request) {
                        await trackLocator.scroll(using: proxy, reduceMotion: reduceMotion)
                    }
                }
            } else if isLoading {
                DesktopDetailLoadingView(message: L10n.string("ui.playlists.loading"))
            } else {
                DesktopDetailErrorView(message: errorMessage ?? L10n.string("ui.error.unknown")) {
                    Task { await load() }
                }
            }
        }
        .desktopLoadingStatus(
            L10n.string("ui.collection.locating_playing"),
            isPresented: songToLocate != nil
        )
        .disabled(isRemovingTrack)
        .confirmationDialog(
            removalTitle,
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { selected in
            Button(removalTitle, role: .destructive) {
                Task { await removeSongs(selected) }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { selected in
            if selected.count == 1, let song = selected.first {
                Text(L10n.format("ui.playlists.remove_song.message", song.name))
            } else {
                Text(L10n.format("ui.playlists.remove_selected.message", L10n.integer(selected.count)))
            }
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { removalError != nil },
            set: { if !$0 { removalError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { removalError = nil }
        } message: {
            Text(removalError ?? "")
        }
        .navigationTitle(playlist?.name ?? L10n.string("ui.common.playlist"))
        .toolbar {
            if let playlist, model.library.canDelete(playlist), playlist.trackCount > 1 {
                Button("ui.playlists.order.tracks", systemImage: "arrow.up.arrow.down") { showsOrder = true }
                    .disabled(isLoading || isLoadingMoreTracks || songToLocate != nil)
            }
        }
        .sheet(isPresented: $showsOrder) {
            PlaylistTrackOrderView(playlistID: playlistID, api: model.api, library: model.library) { updated in
                guard self.playlist?.id == updated.id else { return }
                self.playlist = updated
                songs = updated.tracks
                loadedTrackOffset = updated.trackIDs.count
                loadMoreTracksError = nil
            }
        }
        .task(id: playlistID) { await load() }
        .animation(
            reduceMotion ? nil : .smooth(duration: 0.30),
            value: isLoading
        )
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
            Text(playbackErrorMessage ?? L10n.string("ui.playlists.load_complete_failed"))
        }
        .alert("ui.collection.locate_failed", isPresented: Binding(
            get: { locateErrorMessage != nil },
            set: { if !$0 { locateErrorMessage = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { locateErrorMessage = nil }
        } message: {
            Text(locateErrorMessage ?? "")
        }
    }

    private func metadata(for playlist: Playlist) -> String {
        var parts = [L10n.format("ui.common.song_count", playlist.trackCount)]
        if model.settings.showPlayCount {
            parts.append(L10n.format("ui.common.play_count", playlist.playCount))
        }
        return L10n.joined(
            parts,
            separatorKey: "ui.common.metadata_separator"
        )
    }

    private var hasMoreTracks: Bool {
        guard let playlist, !playlist.trackIDs.isEmpty else {
            return false
        }
        return loadedTrackOffset < playlist.trackIDs.count
    }

    private var currentSongID: Int? {
        guard let id = model.player.currentSong?.id,
              songs.contains(where: { $0.id == id })
                || playlist?.trackIDs.contains(where: { $0.id == id }) == true else {
            return nil
        }
        return id
    }

    private func locateSong(_ songID: Int) async {
        defer { songToLocate = nil }
        locateErrorMessage = nil

        do {
            if !songs.contains(where: { $0.id == songID }),
               let playlist,
               let index = playlist.trackIDs.firstIndex(where: { $0.id == songID }) {
                let endOffset = max(
                    loadedTrackOffset,
                    min((index / trackPageSize + 1) * trackPageSize, playlist.trackIDs.count)
                )
                let loadedSongs = try await model.api.songDetailsCollection(
                    ids: playlist.trackIDs.prefix(endOffset).map(\.id),
                    prefetched: songs
                )
                try Task.checkCancellation()
                guard self.playlist?.id == playlist.id else { return }
                songs = loadedSongs
                loadedTrackOffset = endOffset
                loadMoreTracksError = nil
            }

            guard songs.contains(where: { $0.id == songID }) else {
                locateErrorMessage = L10n.string("ui.collection.locate_unavailable")
                return
            }
            trackLocator.locate(songID)
        } catch is CancellationError {
            return
        } catch {
            locateErrorMessage = error.localizedDescription
        }
    }

    private func load() async {
        songToLocate = nil
        trackLocator.reset()
        locateErrorMessage = nil
        isLoading = true
        errorMessage = nil
        loadedTrackOffset = 0
        loadMoreTracksError = nil
        do {
            let detail = try await model.api.playlist(
                id: playlistID,
                trackLimit: trackPageSize
            )
            try Task.checkCancellation()
            playlist = detail
            songs = detail.tracks
            loadedTrackOffset = min(
                trackPageSize,
                detail.trackIDs.count
            )
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private var removalTitle: LocalizedStringKey {
        (pendingRemoval?.count ?? 0) > 1 ? "ui.playlists.remove_selected" : "ui.playlists.remove_song"
    }

    private func removeSongs(_ selected: [Song]) async {
        guard let playlist, !isLoadingMoreTracks, songToLocate == nil else { return }
        isRemovingTrack = true
        defer { isRemovingTrack = false }
        do {
            try await model.library.remove(songs: selected, from: playlist)
            guard var updated = self.playlist, updated.id == playlist.id else { return }
            let ids = Set(selected.map(\.id))
            let removedInLoadedPrefix = updated.trackIDs.prefix(loadedTrackOffset).filter { ids.contains($0.id) }.count
            for id in ids {
                updated.removeSong(id: id)
            }
            loadedTrackOffset = max(0, loadedTrackOffset - removedInLoadedPrefix)
            self.playlist = updated
            songs.removeAll { ids.contains($0.id) }
        } catch {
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

        let requestedOffset = loadedTrackOffset
        let trackIDs = currentPlaylist.trackIDs.map(\.id)
        isLoadingMoreTracks = true
        loadMoreTracksError = nil
        defer { isLoadingMoreTracks = false }

        do {
            let page = try await model.api.songDetailsPage(
                ids: trackIDs,
                offset: requestedOffset,
                limit: trackPageSize
            )
            try Task.checkCancellation()
            guard playlist?.id == currentPlaylist.id,
                  loadedTrackOffset == requestedOffset else {
                return
            }

            var loadedIDs = Set(songs.map(\.id))
            songs.append(
                contentsOf: page.songs.filter {
                    loadedIDs.insert($0.id).inserted
                }
            )
            loadedTrackOffset = page.nextOffset
        } catch is CancellationError {
            return
        } catch {
            loadMoreTracksError = error.localizedDescription
        }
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

        // Nothing in memory to start from: fetch before playing, as before.
        guard !trackIDs.isEmpty, !songs.isEmpty else {
            await playFullyFetchedCollection(
                trackIDs: trackIDs,
                currentPlaylist: currentPlaylist,
                shuffled: shuffled,
                startingAt: song,
                request: request
            )
            return
        }

        // `songs` holds only the pages loaded for display. Start from those so a
        // row tap is not held behind the rest of a large playlist, then append
        // the remainder in the background.
        let loadedSongs = songs
        let playlistID = currentPlaylist.id
        let generation: Int?
        if let song {
            generation = await model.player.play(
                song,
                in: loadedSongs,
                sourceID: currentPlaylist.id
            )
        } else {
            generation = await model.player.playAll(
                loadedSongs,
                sourceID: currentPlaylist.id,
                shuffled: shuffled
            )
        }
        // Only the generation matters here: it is claimed in tap order, so a
        // newer tap that already claimed makes this one stale. A newer tap that
        // has not claimed yet is superseded when it does, and if it fails this
        // fill still completes the queue that is playing.
        guard let generation,
              model.player.isCurrentQueueGeneration(generation) else { return }

        queueFillTask?.cancel()
        queueFillTask = Task { @MainActor in
            do {
                let completeSongs = try await model.api.songDetailsCollection(
                    ids: trackIDs,
                    prefetched: loadedSongs
                )
                try Task.checkCancellation()
                // The full collection is in hand: cache it even when the queue
                // fill below is dropped, so the next tap does not refetch it.
                storeFullyLoadedTracks(completeSongs, for: playlistID)
                // A newer queue won the race: the fill belongs to a playlist the
                // user already left, so drop it rather than mutate their queue.
                await model.player.appendQueueRemainder(
                    completeSongs,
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

    /// Folds the fully fetched collection back into the view state, re-reading
    /// the live playlist so removals and reorderings made while the fill was in
    /// flight are not overwritten.
    private func storeFullyLoadedTracks(_ completeSongs: [Song], for playlistID: Int) {
        guard let latest = playlist,
              latest.id == playlistID,
              !latest.trackIDs.isEmpty else { return }

        var byID = Dictionary(
            completeSongs.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for track in songs where byID[track.id] == nil {
            byID[track.id] = track
        }

        var ordered = latest.trackIDs.compactMap { byID[$0.id] }
        let orderedIDs = Set(ordered.map(\.id))
        ordered.append(contentsOf: songs.filter { !orderedIDs.contains($0.id) })

        songs = ordered
        loadedTrackOffset = latest.trackIDs.count
        loadMoreTracksError = nil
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
            let completeSongs = trackIDs.isEmpty
                ? songs
                : try await model.api.songDetailsCollection(
                    ids: trackIDs,
                    prefetched: songs
                )
            try Task.checkCancellation()
            guard playlist?.id == currentPlaylist.id else { return }
            // The full collection is in hand: cache it even when a newer tap
            // takes the queue, so the next tap does not refetch it.
            storeFullyLoadedTracks(completeSongs, for: currentPlaylist.id)

            // `playRequestID` belongs to the phase before a generation is
            // claimed: a newer tap must win before either fetch calls `play`.
            guard playRequestID == request else { return }
            if let song {
                await model.player.play(
                    song,
                    in: completeSongs,
                    sourceID: currentPlaylist.id
                )
            } else {
                await model.player.playAll(
                    completeSongs,
                    sourceID: currentPlaylist.id,
                    shuffled: shuffled
                )
            }
        } catch is CancellationError {
            return
        } catch {
            guard playRequestID == request else { return }
            playbackErrorMessage = error.localizedDescription
        }
    }
}
