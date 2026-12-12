import SwiftUI

struct SongCommentFloorThread: Equatable {
    let parentCommentID: Int64
    var ownerComment: SongComment?
    var comments: [SongComment]
    var hasMore: Bool
    var totalCount: Int
}

struct SongCommentsView: View {
    @Environment(NeteaseAPI.self) private var api

    let song: Song

    @State private var hotComments: [SongComment] = []
    @State private var comments: [SongComment] = []
    @State private var commentCount = 0
    @State private var phase: LoadingPhase = .loading
    @State private var hasMoreComments = false
    @State private var isLoadingMore = false
    @State private var paginationError: String?
    @State private var reloadToken = 0

    @State private var expandedCommentIDs: Set<Int64> = []
    @State private var floorThreads: [Int64: SongCommentFloorThread] = [:]
    @State private var floorLoadingIDs: Set<Int64> = []
    @State private var floorErrorMessages: [Int64: String] = [:]
    @State private var floorTasks: [Int64: Task<Void, Never>] = [:]

    var body: some View {
        List {
            songSummary

            if !hotComments.isEmpty {
                Section("ui.comments.popular") {
                    ForEach(hotComments) { comment in
                        commentItem(comment)
                    }
                }
            }

            latestCommentsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("ui.comments.title")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await loadComments()
        }
        .task(id: reloadToken) {
            await loadComments()
        }
        .onDisappear {
            cancelAllFloors()
        }
    }

    private var songSummary: some View {
        Section {
            HStack(spacing: 12) {
                ArtworkImage(url: song.album?.artworkURL, cornerRadius: 8)
                    .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 3) {
                    song.markedTitle
                        .font(.headline)
                        .lineLimit(1)
                    Text(song.artistText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var latestCommentsSection: some View {
        Section {
            switch phase {
            case .loading where comments.isEmpty:
                HStack {
                    Spacer()
                    ProgressView("ui.comments.loading")
                    Spacer()
                }
            case .failed(let message) where comments.isEmpty:
                VStack(spacing: 12) {
                    Label("ui.comments.load_failed", systemImage: "exclamationmark.bubble")
                        .font(.headline)
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("ui.common.retry") {
                        reloadToken += 1
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            default:
                if comments.isEmpty {
                    ContentUnavailableView("ui.comments.empty", systemImage: "bubble.left")
                } else {
                    ForEach(comments) { comment in
                        commentItem(comment)
                    }
                }
            }

            if hasMoreComments || paginationError != nil {
                loadMoreRow
            }
        } header: {
            Text(
                commentCount > 0
                    ? L10n.format("ui.comments.latest_count", commentCount)
                    : L10n.string("ui.comments.latest")
            )
        }
    }

    private func commentItem(_ comment: SongComment) -> some View {
        SongCommentListItem(
            comment: comment,
            thread: floorThreads[comment.id],
            isLoading: floorLoadingIDs.contains(comment.id),
            error: floorErrorMessages[comment.id],
            isExpanded: expandedCommentIDs.contains(comment.id),
            toggleReplies: { toggleReplies(for: comment.id) },
            loadMore: { loadMoreFloor(parentCommentID: comment.id) }
        )
    }

    private var loadMoreRow: some View {
        Group {
            if let paginationError {
                Button {
                    Task { await loadMoreComments() }
                } label: {
                    VStack(spacing: 4) {
                        Text("ui.comments.reload_more")
                        Text(paginationError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                HStack {
                    Spacer()
                    ProgressView("ui.comments.loading_more")
                    Spacer()
                }
                .task {
                    await loadMoreComments()
                }
            }
        }
    }

    private func loadComments() async {
        phase = .loading
        paginationError = nil
        cancelAllFloors()
        expandedCommentIDs.removeAll()
        floorThreads.removeAll()
        floorErrorMessages.removeAll()

        do {
            let response = try await api.songComments(id: song.id)
            try Task.checkCancellation()
            hotComments = response.hotComments
            comments = response.comments
            commentCount = response.total
            hasMoreComments = response.more && !response.comments.isEmpty
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func loadMoreComments() async {
        guard hasMoreComments, !isLoadingMore else { return }
        isLoadingMore = true
        paginationError = nil
        defer { isLoadingMore = false }

        do {
            let beforeTime = comments.count >= 5_000
                ? Int64(comments.last?.time ?? 0)
                : 0
            let response = try await api.songComments(
                id: song.id,
                offset: comments.count,
                beforeTime: beforeTime
            )
            try Task.checkCancellation()
            let loadedIDs = Set(comments.map(\.id))
            let newComments = response.comments.filter { !loadedIDs.contains($0.id) }
            comments.append(contentsOf: newComments)
            commentCount = response.total
            hasMoreComments = response.more && !newComments.isEmpty
        } catch is CancellationError {
            return
        } catch {
            paginationError = error.localizedDescription
        }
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
        let songID = song.id
        floorTasks[parentCommentID] = Task { @MainActor in
            defer { floorLoadingIDs.remove(parentCommentID) }
            do {
                let response = try await api.songCommentReplies(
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
        let songID = song.id
        let time = Int64(thread.comments.last?.time ?? -1)
        floorTasks[parentCommentID] = Task { @MainActor in
            defer { floorLoadingIDs.remove(parentCommentID) }
            do {
                let response = try await api.songCommentReplies(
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

private struct SongCommentListItem: View {
    let comment: SongComment
    let thread: SongCommentFloorThread?
    let isLoading: Bool
    let error: String?
    let isExpanded: Bool
    let toggleReplies: () -> Void
    let loadMore: () -> Void

    private var replyCount: Int { comment.replyCount }

    var body: some View {
        // Three spacing tiers so the link reads as its own action rather than a
        // third line of the comment: 6pt between the comment's own lines, 8pt
        // from the comment down to the link, 10pt from the link to the separator.
        VStack(alignment: .leading, spacing: 8) {
            SongCommentRow(comment: comment)

            if replyCount > 0 {
                Button(action: toggleReplies) {
                    Text(
                        isExpanded
                            ? L10n.string("ui.comments.collapse_replies")
                            : L10n.format("ui.comments.expand_replies", replyCount)
                    )
                    .font(.caption)
                    .foregroundStyle(.tint)
                }
                .buttonStyle(.plain)
                .padding(.leading, 50)
                .accessibilityHint(
                    L10n.format("ui.comments.open_replies_hint", replyCount)
                )
            }

            if replyCount > 0, isExpanded {
                SongCommentFloorReplies(
                    thread: thread,
                    isLoading: isLoading,
                    error: error,
                    loadMore: loadMore
                )
                .padding(.leading, 50)
            }
        }
        .padding(.vertical, 10)
    }
}

private struct SongCommentFloorReplies: View {
    let thread: SongCommentFloorThread?
    let isLoading: Bool
    let error: String?
    let loadMore: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let thread {
                if thread.comments.isEmpty, !isLoading {
                    Text("ui.comments.replies.empty")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(thread.comments) { reply in
                    SongCommentRow(
                        comment: reply,
                        floorOwnerUserID: thread.ownerComment?.user.id
                    )
                }

                if thread.hasMore {
                    HStack {
                        Spacer()
                        if isLoading {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Button("ui.comments.replies.load_more", action: loadMore)
                                .font(.caption)
                        }
                        Spacer()
                    }
                }
            } else if isLoading {
                HStack {
                    Spacer()
                    ProgressView()
                        .controlSize(.small)
                    Spacer()
                }
            }

            if let error, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SongCommentsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let song: Song

    var body: some View {
        NavigationStack {
            SongCommentsView(song: song)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("ui.comments.close")
                    }
                }
        }
        .presentationDragIndicator(.visible)
    }
}
