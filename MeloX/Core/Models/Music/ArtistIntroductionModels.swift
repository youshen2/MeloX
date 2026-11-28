import Foundation

struct ArtistIntroduction: Decodable, Sendable {
    let briefDesc: String?
    let introduction: [ArtistIntroductionSection]

    enum CodingKeys: String, CodingKey {
        case briefDesc, introduction
    }

    init(
        briefDesc: String? = nil,
        introduction: [ArtistIntroductionSection] = []
    ) {
        self.briefDesc = briefDesc
        self.introduction = introduction
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        briefDesc = try container.decodeIfPresent(String.self, forKey: .briefDesc)
        introduction =
            try container.decodeIfPresent(
                [ArtistIntroductionSection].self,
                forKey: .introduction
            ) ?? []
    }
}

struct ArtistIntroductionSection: Decodable, Identifiable, Sendable {
    let title: String
    let body: String

    var id: String {
        "\(title)-\(body.prefix(24))"
    }

    enum CodingKeys: String, CodingKey {
        case title = "ti"
        case body = "txt"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try container.decodeIfPresent(String.self, forKey: .title) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        body = (try container.decodeIfPresent(String.self, forKey: .body) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ArtistHeadInfo: Sendable {
    let id: Int
    let name: String?
    let coverURLString: String?
    let avatarURLString: String?
    let briefDesc: String?
    let musicSize: Int?
    let albumSize: Int?
    let mvSize: Int?
    let aliases: [String]
    let identifyDescription: String?

    var avatarURL: URL? {
        makeArtworkURL(from: avatarURLString ?? coverURLString)
    }

    var heroArtworkURL: URL? {
        makeArtworkURL(from: coverURLString ?? avatarURLString, dimension: 1_200)
    }
}

struct ArtistHeadInfoResponse: Decodable {
    let code: Int
    let data: ArtistHeadInfoData?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case code, data, message, msg
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        code = try container.decodeIfPresent(Int.self, forKey: .code) ?? 200
        data = try? container.decodeIfPresent(ArtistHeadInfoData.self, forKey: .data)
        message =
            try container.decodeIfPresent(String.self, forKey: .message)
            ?? container.decodeIfPresent(String.self, forKey: .msg)
    }
}

struct ArtistHeadInfoData: Decodable {
    let artist: ArtistHeadInfoArtist?
    let identify: ArtistHeadInfoIdentify?
}

struct ArtistHeadInfoArtist: Decodable {
    let id: Int?
    let name: String?
    let cover: String?
    let avatar: String?
    let briefDesc: String?
    let musicSize: Int?
    let albumSize: Int?
    let mvSize: Int?
    let alias: [String]?
}

struct ArtistHeadInfoIdentify: Decodable {
    let imageDesc: String?
}
