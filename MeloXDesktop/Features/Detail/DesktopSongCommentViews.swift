import SwiftUI

struct SongCommentFloorThread: Equatable {
    let parentCommentID: Int64
    var ownerComment: SongComment?
    var comments: [SongComment]
    var hasMore: Bool
    var totalCount: Int
}

struct DesktopSongCommentRow: View {
    let comment: SongComment
    /// Set when this row is a reply inside a floor thread. A reply that targets
    /// the floor's own author needs no "replying to" line, because that comment
    /// is already shown above the thread.
    var floorOwnerUserID: Int?

    private var replyingTo: SongCommentReply? {
        guard let reply = comment.replies.first else { return nil }
        if let floorOwnerUserID, reply.user?.id == floorOwnerUserID {
            return nil
        }
        guard !reply.displayContent.isEmpty else { return nil }
        return reply
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            DesktopCircularArtworkView(url: comment.user.artworkURL)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(comment.user.nickname)
                        .font(.subheadline.weight(.medium))
                    Text(commentDateText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let location = comment.ipLocation?.location, !location.isEmpty {
                        Text("· \(location)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if comment.likedCount > 0 {
                        // `Label` leaves a wide gap between the glyph and its
                        // title here, so the pair is laid out explicitly.
                        HStack(spacing: 4) {
                            Image(
                                systemName: comment.isLiked
                                    ? "hand.thumbsup.fill"
                                    : "hand.thumbsup"
                            )
                            Text(
                                comment.likedCount.formatted(
                                    .number.locale(L10n.locale)
                                )
                            )
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }

                Text(comment.displayContent)
                    .textSelection(.enabled)

                if let replyingTo {
                    Text(replyingToText(replyingTo))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var commentDateText: String {
        if let description = comment.timeDescription, !description.isEmpty {
            return description
        }
        guard let time = comment.time else { return "" }
        return Date(timeIntervalSince1970: time / 1_000).formatted(
            .dateTime.year().month().day().locale(L10n.locale)
        )
    }

    private func replyingToText(_ reply: SongCommentReply) -> String {
        L10n.format(
            "ui.comments.replying_to",
            reply.user?.nickname ?? L10n.string("ui.metadata.netease_user"),
            reply.displayContent
        )
    }

    private var accessibilityLabel: String {
        let authorAndContent = L10n.format(
            "ui.accessibility.author_and_content",
            comment.user.nickname,
            comment.displayContent
        )
        guard let replyingTo else { return authorAndContent }
        return authorAndContent + "\n" + replyingToText(replyingTo)
    }
}

struct DesktopSongCommentListItem: View {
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
        // from the comment down to the link, 12pt from the link to the divider.
        VStack(alignment: .leading, spacing: 8) {
            DesktopSongCommentRow(comment: comment)

            if replyCount > 0 {
                Button(action: toggleReplies) {
                    Text(
                        isExpanded
                            ? L10n.string("ui.comments.collapse_replies")
                            : L10n.format("ui.comments.expand_replies", replyCount)
                    )
                    .font(.caption)
                }
                .buttonStyle(.link)
                .padding(.leading, 38)
                .accessibilityHint(
                    L10n.format("ui.comments.open_replies_hint", replyCount)
                )
            }

            if replyCount > 0, isExpanded {
                DesktopSongCommentFloorReplies(
                    thread: thread,
                    isLoading: isLoading,
                    error: error,
                    loadMore: loadMore
                )
                .padding(.leading, 38)
            }
        }
        .padding(.vertical, 12)
    }
}

struct DesktopSongCommentFloorReplies: View {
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
                    DesktopSongCommentRow(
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
                                .buttonStyle(.link)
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
                    .textSelection(.enabled)
            }
        }
    }
}
