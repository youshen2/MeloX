import SwiftUI

private enum DesktopSongDetailTab: String, CaseIterable, Identifiable {
    case details
    case lyrics
    case comments

    var id: Self { self }

    var title: String {
        switch self {
        case .details: L10n.string("ui.song.detail.title")
        case .lyrics: L10n.string("ui.common.lyrics")
        case .comments: L10n.string("ui.comments.title")
        }
    }
}

struct DesktopSongDetailView: View {
    @Environment(DesktopAppModel.self) private var model
    let songID: Int

    @State private var song: Song?
    @State private var lyrics: [LyricLine] = []
    @State private var similarSongs: [Song] = []
    @State private var hotComments: [SongComment] = []
    @State private var comments: [SongComment] = []
    @State private var commentCount = 0
    @State private var selectedTab: DesktopSongDetailTab = .details
    @State private var isLoading = true
    @State private var errorMessage: String?

    @State private var expandedCommentIDs: Set<Int64> = []
    @State private var floorThreads: [Int64: SongCommentFloorThread] = [:]
    @State private var floorLoadingIDs: Set<Int64> = []
    @State private var floorErrorMessages: [Int64: String] = [:]
    @State private var floorTasks: [Int64: Task<Void, Never>] = [:]

    var body: some View {
        Group {
            if let song {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        DesktopCollectionHeader(
                            artworkURL: song.album?.artworkURL,
                            kind: song.isPodcastProgram
                                ? L10n.string("ui.podcasts.episode")
                                : L10n.string("ui.common.songs"),
                            title: song.markedName,
                            artists: song.artists,
                            album: song.album,
                            linksEnabled: !song.isPodcastProgram,
                            metadata: song.durationText,
                            description: song.aliases.isEmpty
                                ? song.podcastMetadata?.programDescription
                                : L10n.joined(
                                    song.aliases,
                                    separatorKey:
                                        "ui.common.metadata_separator"
                                ),
                            songs: [song],
                            sourceID: song.album?.id,
                            isFavorite: model.library.contains(song: song),
                            favoriteAction: { model.library.toggle(song: song) }
                        )

                        Picker("ui.desktop.song.content", selection: $selectedTab) {
                            ForEach(DesktopSongDetailTab.allCases) { tab in
                                Text(tab.title).tag(tab)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 420)

                        tabContent(song)
                    }
                    .padding(.horizontal, 42)
                    .padding(.vertical, 34)
                }
            } else if isLoading {
                DesktopDetailLoadingView(message: L10n.string("ui.song.loading"))
            } else {
                DesktopDetailErrorView(message: errorMessage ?? L10n.string("ui.error.unknown")) {
                    Task { await load() }
                }
            }
        }
        .navigationTitle(song?.name ?? L10n.string("ui.common.songs"))
        .task(id: songID) { await load() }
        .onDisappear { cancelAllFloors() }
    }

    @ViewBuilder
    private func tabContent(_ song: Song) -> some View {
        switch selectedTab {
        case .details:
            VStack(alignment: .leading, spacing: 18) {
                DesktopSectionHeader(title: L10n.string("ui.home.action.similar_songs"))
                DesktopCollectionTrackList(songs: similarSongs, sourceID: song.album?.id)
            }
        case .lyrics:
            if lyrics.isEmpty {
                ContentUnavailableView("ui.desktop.lyrics.unavailable", systemImage: "quote.bubble")
                    .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(lyrics) { line in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(line.text)
                                .font(.system(size: 22, weight: .bold))
                            if let translation = line.translation {
                                Text(translation)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(.rect)
                        .onTapGesture {
                            Task { await model.player.play(song, startAt: line.time) }
                        }
                    }
                }
            }
        case .comments:
            if hotComments.isEmpty, comments.isEmpty {
                ContentUnavailableView("ui.comments.empty", systemImage: "bubble.left")
                    .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !hotComments.isEmpty {
                        commentSectionHeader(L10n.string("ui.comments.popular"))
                        ForEach(hotComments) { comment in
                            commentItem(comment)
                            Divider()
                        }
                    }

                    commentSectionHeader(
                        commentCount > 0
                            ? L10n.format("ui.comments.latest_count", commentCount)
                            : L10n.string("ui.comments.latest")
                    )
                    ForEach(comments) { comment in
                        commentItem(comment)
                        Divider()
                    }
                }
            }
        }
    }

    private func commentSectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 18)
            .padding(.bottom, 6)
    }

    private func commentItem(_ comment: SongComment) -> some View {
        DesktopSongCommentListItem(
            comment: comment,
            thread: floorThreads[comment.id],
            isLoading: floorLoadingIDs.contains(comment.id),
            error: floorErrorMessages[comment.id],
            isExpanded: expandedCommentIDs.contains(comment.id),
            toggleReplies: { toggleReplies(for: comment.id) },
            loadMore: { loadMoreFloor(parentCommentID: comment.id) }
        )
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        cancelAllFloors()
        expandedCommentIDs.removeAll()
        floorThreads.removeAll()
        floorErrorMessages.removeAll()
        hotComments.removeAll()
        comments.removeAll()
        commentCount = 0
        do {
            guard let loadedSong = try await model.api.songDetails(ids: [songID]).first else {
                throw APIError.invalidResponse
            }
            song = loadedSong
            async let loadedLyrics = model.lyrics.fetch(for: loadedSong)
            async let loadedSimilar = model.api.similarSongs(id: songID, limit: 20)
            async let loadedComments = model.api.songComments(id: songID, limit: 40)
            lyrics = (try? await loadedLyrics) ?? []
            similarSongs = (try? await loadedSimilar) ?? []
            if let response = try? await loadedComments {
                hotComments = response.hotComments
                comments = response.comments
                commentCount = response.total
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func toggleReplies(for commentID: Int64) {
        if expandedCommentIDs.contains(commentID) {
            expandedCommentIDs.remove(commentID)
            cancelFloor(parentCommentID: commentID)
        } else {
            expandedCommentIDs.insert(commentID)
            loadFloor(parentCommentID: commentID)
        }
    }

    private func loadFloor(parentCommentID: Int64) {
        guard floorThreads[parentCommentID] == nil,
              !floorLoadingIDs.contains(parentCommentID) else { return }
        floorLoadingIDs.insert(parentCommentID)
        floorErrorMessages[parentCommentID] = nil
        let songID = songID
        floorTasks[parentCommentID] = Task { @MainActor in
            defer { floorLoadingIDs.remove(parentCommentID) }
            do {
                let response = try await model.api.songCommentReplies(
                    songID: songID,
                    parentCommentID: parentCommentID
                )
                try Task.checkCancellation()
                floorThreads[parentCommentID] = SongCommentFloorThread(
                    parentCommentID: parentCommentID,
                    ownerComment: response.data.ownerComment,
                    comments: response.data.comments,
                    hasMore: response.data.hasMore && !response.data.comments.isEmpty,
                    totalCount: response.data.totalCount
                )
            } catch is CancellationError {
                return
            } catch {
                floorErrorMessages[parentCommentID] = error.localizedDescription
            }
        }
    }

    private func loadMoreFloor(parentCommentID: Int64) {
        guard var thread = floorThreads[parentCommentID],
              thread.hasMore,
              !floorLoadingIDs.contains(parentCommentID) else { return }
        floorLoadingIDs.insert(parentCommentID)
        floorErrorMessages[parentCommentID] = nil
        let songID = songID
        let time = Int64(thread.comments.last?.time ?? -1)
        floorTasks[parentCommentID] = Task { @MainActor in
            defer { floorLoadingIDs.remove(parentCommentID) }
            do {
                let response = try await model.api.songCommentReplies(
                    songID: songID,
                    parentCommentID: parentCommentID,
                    time: time
                )
                try Task.checkCancellation()
                guard var current = floorThreads[parentCommentID] else { return }
                let loadedIDs = Set(current.comments.map(\.id))
                let newReplies = response.data.comments.filter {
                    !loadedIDs.contains($0.id)
                }
                current.comments.append(contentsOf: newReplies)
                current.totalCount = response.data.totalCount
                current.hasMore = response.data.hasMore && !newReplies.isEmpty
                floorThreads[parentCommentID] = current
            } catch is CancellationError {
                return
            } catch {
                floorErrorMessages[parentCommentID] = error.localizedDescription
            }
        }
    }

    private func cancelFloor(parentCommentID: Int64) {
        floorTasks[parentCommentID]?.cancel()
        floorTasks[parentCommentID] = nil
        floorLoadingIDs.remove(parentCommentID)
    }

    private func cancelAllFloors() {
        for task in floorTasks.values { task.cancel() }
        floorTasks.removeAll()
        floorLoadingIDs.removeAll()
    }
}
