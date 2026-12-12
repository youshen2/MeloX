import SwiftUI

struct SongCommentRow: View {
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
        let text = reply.displayContent
        guard !text.isEmpty else { return nil }
        return reply
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ArtworkImage(url: comment.user.artworkURL, cornerRadius: 1_000)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 8) {
                Text(comment.user.nickname)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                Text(comment.displayContent)
                    .font(.body)
                    .textSelection(.enabled)

                if let replyingTo {
                    Text(replyingToText(replyingTo))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Text(commentDateText)
                        .lineLimit(1)

                    if let location = comment.ipLocation?.location, !location.isEmpty {
                        Text(location)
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
                        .lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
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
