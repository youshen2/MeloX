import Foundation

struct SongCommentUser: Decodable, Hashable, Identifiable {
    let id: Int
    let nickname: String
    let avatarURLString: String?

    var artworkURL: URL? {
        makeArtworkURL(from: avatarURLString, dimension: 96)
    }

    enum CodingKeys: String, CodingKey {
        case id = "userId"
        case nickname
        case avatarURLString = "avatarUrl"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        nickname = try container.decodeIfPresent(String.self, forKey: .nickname)
            ?? L10n.string("ui.metadata.netease_user")
        avatarURLString = try container.decodeIfPresent(String.self, forKey: .avatarURLString)
    }
}

struct SongCommentReply: Decodable, Hashable {
    let beRepliedCommentId: Int64?
    let user: SongCommentUser?
    let content: String
    let richContent: String?

    enum CodingKeys: String, CodingKey {
        case beRepliedCommentId
        case user, content
        case richContent
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        beRepliedCommentId = try container.decodeIfPresent(
            Int64.self,
            forKey: .beRepliedCommentId
        )
        user = try container.decodeIfPresent(SongCommentUser.self, forKey: .user)
        content = try container.decodeIfPresent(String.self, forKey: .content)
            ?? L10n.string("ui.comments.deleted")
        richContent = try container.decodeIfPresent(
            String.self,
            forKey: .richContent
        )
    }

    var displayContent: String {
        let sanitized = SongCommentTextSanitizer.sanitize(
            richContent ?? content
        )
        return sanitized.isEmpty
            ? SongCommentTextSanitizer.sanitize(content)
            : sanitized
    }
}

struct SongCommentIPLocation: Decodable, Hashable {
    let location: String?
}

struct SongCommentFloorSummary: Decodable, Hashable {
    let replyCount: Int

    enum CodingKeys: String, CodingKey {
        case replyCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        replyCount = try container.decodeIfPresent(Int.self, forKey: .replyCount) ?? 0
    }
}

struct SongComment: Decodable, Hashable, Identifiable {
    let id: Int64
    let user: SongCommentUser
    let content: String
    let richContent: String?
    let time: Double?
    let timeDescription: String?
    let likedCount: Int
    let isLiked: Bool
    let replies: [SongCommentReply]
    let ipLocation: SongCommentIPLocation?
    let floorSummary: SongCommentFloorSummary?

    /// `beReplied` holds what this comment replies *to*, not its own replies, so
    /// it must not stand in for a missing floor summary: a reply would look like
    /// it has replies and expand into an empty thread.
    var replyCount: Int {
        floorSummary?.replyCount ?? 0
    }

    var displayContent: String {
        let sanitized = SongCommentTextSanitizer.sanitize(
            richContent ?? content
        )
        return sanitized.isEmpty
            ? SongCommentTextSanitizer.sanitize(content)
            : sanitized
    }

    enum CodingKeys: String, CodingKey {
        case id = "commentId"
        case user, content, time
        case richContent
        case timeDescription = "timeStr"
        case likedCount
        case isLiked = "liked"
        case replies = "beReplied"
        case ipLocation
        case floorSummary = "showFloorComment"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        user = try container.decode(SongCommentUser.self, forKey: .user)
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        richContent = try container.decodeIfPresent(
            String.self,
            forKey: .richContent
        )
        time = try container.decodeIfPresent(Double.self, forKey: .time)
        timeDescription = try container.decodeIfPresent(String.self, forKey: .timeDescription)
        likedCount = try container.decodeIfPresent(Int.self, forKey: .likedCount) ?? 0
        isLiked = try container.decodeIfPresent(Bool.self, forKey: .isLiked) ?? false
        replies = try container.decodeIfPresent([SongCommentReply].self, forKey: .replies) ?? []
        ipLocation = try container.decodeIfPresent(SongCommentIPLocation.self, forKey: .ipLocation)
        floorSummary = try container.decodeIfPresent(
            SongCommentFloorSummary.self,
            forKey: .floorSummary
        )
    }
}

struct SongCommentFloorResponse: Decodable {
    let code: Int
    let data: SongCommentFloorData
}

struct SongCommentFloorData: Decodable {
    let ownerComment: SongComment?
    let comments: [SongComment]
    let totalCount: Int
    let hasMore: Bool

    enum CodingKeys: String, CodingKey {
        case ownerComment, comments, totalCount, hasMore
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ownerComment = try container.decodeIfPresent(SongComment.self, forKey: .ownerComment)
        comments = try container.decodeIfPresent([SongComment].self, forKey: .comments) ?? []
        totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount) ?? comments.count
        hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
    }
}

struct SongCommentsResponse: Decodable {
    let code: Int
    let hotComments: [SongComment]
    let comments: [SongComment]
    let total: Int
    let more: Bool

    enum CodingKeys: String, CodingKey {
        case code, hotComments, comments, total, more
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decodeIfPresent(Int.self, forKey: .code) ?? 200
        hotComments = try container.decodeIfPresent([SongComment].self, forKey: .hotComments) ?? []
        comments = try container.decodeIfPresent([SongComment].self, forKey: .comments) ?? []
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? comments.count
        more = try container.decodeIfPresent(Bool.self, forKey: .more) ?? false
    }
}

/// NetEase returns comment bodies with inline markup: a `<c0m_cvt>` wrapper for
/// converted text, `<br>` for line breaks and HTML entities. Showing the raw
/// string leaks those tags into the UI.
enum SongCommentTextSanitizer {
    private static let closingCVT = try! NSRegularExpression(
        pattern: "<c0m_cvt\\b[^>]*>.*?</c0m_cvt>|<c0m_cvt\\b[^>]*/>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let lineBreak = try! NSRegularExpression(
        pattern: "<br\\s*/?>",
        options: [.caseInsensitive]
    )
    private static let tags = try! NSRegularExpression(
        pattern: "<[^>]+>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let numericEntity = try! NSRegularExpression(
        pattern: "&#(x?)([0-9a-fA-F]+);",
        options: []
    )
    private static let namedEntities: [String: String] = [
        "&amp;": "&",
        "&lt;": "<",
        "&gt;": ">",
        "&quot;": "\"",
        "&apos;": "'",
        "&nbsp;": " ",
    ]

    static func sanitize(_ text: String) -> String {
        let full = NSRange(text.startIndex..<text.endIndex, in: text)
        let withoutCVT = closingCVT.stringByReplacingMatches(
            in: text,
            range: full,
            withTemplate: ""
        )
        let cvtRange = NSRange(
            withoutCVT.startIndex..<withoutCVT.endIndex,
            in: withoutCVT
        )
        let withBreaks = lineBreak.stringByReplacingMatches(
            in: withoutCVT,
            range: cvtRange,
            withTemplate: "\n"
        )
        let breakRange = NSRange(
            withBreaks.startIndex..<withBreaks.endIndex,
            in: withBreaks
        )
        let stripped = tags.stringByReplacingMatches(
            in: withBreaks,
            range: breakRange,
            withTemplate: ""
        )
        return decodeEntities(stripped)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `CFXMLCreateStringByUnescapingEntities` is unavailable in the iOS SDK, so
    /// the handful of entities NetEase emits are decoded here instead.
    private static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, replacement) in namedEntities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        let range = NSRange(result.startIndex..<result.endIndex, in: result)
        let matches = numericEntity.matches(
            in: result,
            options: [],
            range: range
        )
        guard !matches.isEmpty else { return result }
        var decoded = ""
        var cursor = result.startIndex
        for match in matches {
            guard let matchRange = Range(match.range, in: result),
                  let prefixRange = Range(match.range(at: 1), in: result),
                  let digitsRange = Range(match.range(at: 2), in: result)
            else { continue }
            decoded += result[cursor..<matchRange.lowerBound]
            let digits = String(result[digitsRange])
            let radix = result[prefixRange].isEmpty ? 10 : 16
            if let value = UInt32(digits, radix: radix),
               let scalar = Unicode.Scalar(value) {
                decoded.unicodeScalars.append(scalar)
            } else {
                decoded += result[matchRange]
            }
            cursor = matchRange.upperBound
        }
        decoded += result[cursor...]
        return decoded
    }
}
