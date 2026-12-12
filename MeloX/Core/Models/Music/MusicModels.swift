import CryptoKit
import Foundation

nonisolated func makeArtworkURL(from source: String?, dimension: Int = 1_024) -> URL? {
    guard var source = source?.trimmingCharacters(in: .whitespacesAndNewlines),
          !source.isEmpty else { return nil }

    if source.hasPrefix("//") {
        source = "https:\(source)"
    } else if !source.contains("://") {
        source = "https://\(source)"
    }
    guard var components = URLComponents(string: source) else { return nil }
    if components.scheme?.lowercased() == "http" {
        components.scheme = "https"
    }
    // 分类歌单的 coverImgUrl 常带有多段 imageView / watermark 查询参数，
    // 再追加 param 会让网易云图片服务拒绝处理。路径本身就是原始封面，
    // 统一移除服务端返回的处理链后请求固定尺寸即可。
    components.query = nil
    components.queryItems = [
        URLQueryItem(name: "param", value: "\(dimension)y\(dimension)")
    ]
    return components.url
}

nonisolated func makeArtworkURL(fromNeteasePicID picID: Int64?, dimension: Int = 1_024) -> URL? {
    guard let picID, picID > 0 else { return nil }

    let source = Array(String(picID).utf8)
    let magic = Array("3go8&$8*3*3h0k(2)2".utf8)
    let encrypted = Data(
        source.enumerated().map { index, byte in
            byte ^ magic[index % magic.count]
        }
    )
    let digest = Data(Insecure.MD5.hash(data: encrypted))
    let encodedID = digest.base64EncodedString()
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "+", with: "-")
    return makeArtworkURL(
        from: "https://p1.music.126.net/\(encodedID)/\(picID).jpg",
        dimension: dimension
    )
}

nonisolated struct Artist: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let picURL: String?
    let avatarURL: String?
    let aliases: [String]
    let isFollowed: Bool
    let briefDesc: String?
    let musicSize: Int?
    let albumSize: Int?
    let mvSize: Int?

    var artworkURL: URL? {
        // 与参考项目一致，歌手头像优先使用正方形的 img1v1Url。
        // 部分详情响应里的 picUrl 是横向封面或已经失效的旧地址。
        makeArtworkURL(from: avatarURL ?? picURL)
    }

    var heroArtworkURL: URL? {
        makeArtworkURL(from: picURL ?? avatarURL, dimension: 1_200)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, alias, picUrl, img1v1Url
        case isFollowed = "followed"
        case briefDesc, musicSize, albumSize, mvSize
    }

    init(
        id: Int,
        name: String,
        picURL: String? = nil,
        avatarURL: String? = nil,
        aliases: [String] = [],
        isFollowed: Bool = false,
        briefDesc: String? = nil,
        musicSize: Int? = nil,
        albumSize: Int? = nil,
        mvSize: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.picURL = picURL
        self.avatarURL = avatarURL
        self.aliases = aliases
        self.isFollowed = isFollowed
        self.briefDesc = briefDesc
        self.musicSize = musicSize
        self.albumSize = albumSize
        self.mvSize = mvSize
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? L10n.string("ui.metadata.unknown_artist")
        picURL = try container.decodeIfPresent(String.self, forKey: .picUrl)
        avatarURL = try container.decodeIfPresent(String.self, forKey: .img1v1Url)
        aliases = try container.decodeIfPresent([String].self, forKey: .alias) ?? []
        isFollowed = try container.decodeIfPresent(
            Bool.self,
            forKey: .isFollowed
        ) ?? false
        briefDesc = try container.decodeIfPresent(String.self, forKey: .briefDesc)
        musicSize = try container.decodeIfPresent(Int.self, forKey: .musicSize)
        albumSize = try container.decodeIfPresent(Int.self, forKey: .albumSize)
        mvSize = try container.decodeIfPresent(Int.self, forKey: .mvSize)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(picURL, forKey: .picUrl)
        try container.encodeIfPresent(avatarURL, forKey: .img1v1Url)
        try container.encode(aliases, forKey: .alias)
        try container.encode(isFollowed, forKey: .isFollowed)
        try container.encodeIfPresent(briefDesc, forKey: .briefDesc)
        try container.encodeIfPresent(musicSize, forKey: .musicSize)
        try container.encodeIfPresent(albumSize, forKey: .albumSize)
        try container.encodeIfPresent(mvSize, forKey: .mvSize)
    }
}

nonisolated struct Album: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let picURL: String?
    let picID: Int64?
    let artists: [Artist]
    let publishTime: Double?
    let size: Int?
    let type: String?
    var mark: Int?
    let albumDescription: String?

    var artworkURL: URL? {
        artworkURL(dimension: 1_024)
    }

    func artworkURL(dimension: Int) -> URL? {
        makeArtworkURL(from: picURL, dimension: dimension)
            ?? makeArtworkURL(fromNeteasePicID: picID, dimension: dimension)
    }

    var artistText: String {
        L10n.joined(
            artists.map(\.name),
            separatorKey: "ui.common.artist_separator"
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, name, picUrl, blurPicUrl, artists, artist
        case pic, picStr = "pic_str", picId, picIdStr = "picId_str"
        case publishTime, size, type, description, mark
    }

    init(
        id: Int,
        name: String,
        picURL: String? = nil,
        picID: Int64? = nil,
        artists: [Artist] = [],
        publishTime: Double? = nil,
        size: Int? = nil,
        type: String? = nil,
        albumDescription: String? = nil
    ) {
        self.id = id
        self.name = name
        self.picURL = picURL
        self.picID = picID
        self.artists = artists
        self.publishTime = publishTime
        self.size = size
        self.type = type
        self.albumDescription = albumDescription
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? L10n.string("ui.metadata.unknown_album")
        picURL = try container.decodeIfPresent(String.self, forKey: .picUrl)
            ?? container.decodeIfPresent(String.self, forKey: .blurPicUrl)
        picID = try Self.decodePicID(from: container)
        if let decodedArtists = try container.decodeIfPresent([Artist].self, forKey: .artists) {
            artists = decodedArtists
        } else if let artist = try container.decodeIfPresent(Artist.self, forKey: .artist) {
            artists = [artist]
        } else {
            artists = []
        }
        publishTime = try container.decodeIfPresent(Double.self, forKey: .publishTime)
        size = try container.decodeIfPresent(Int.self, forKey: .size)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        mark = try container.decodeIfPresent(Int.self, forKey: .mark)
        albumDescription = try container.decodeIfPresent(String.self, forKey: .description)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(picURL, forKey: .picUrl)
        try container.encodeIfPresent(picID, forKey: .pic)
        try container.encode(artists, forKey: .artists)
        try container.encodeIfPresent(publishTime, forKey: .publishTime)
        try container.encodeIfPresent(size, forKey: .size)
        try container.encodeIfPresent(type, forKey: .type)
        try container.encodeIfPresent(mark, forKey: .mark)
        try container.encodeIfPresent(albumDescription, forKey: .description)
    }

    private static func decodePicID(
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> Int64? {
        for key in [CodingKeys.pic, .picId] {
            if let value = try? container.decode(Int64.self, forKey: key) {
                return value
            }
            if let value = try? container.decode(String.self, forKey: key),
               let parsed = Int64(value) {
                return parsed
            }
        }
        for key in [CodingKeys.picStr, .picIdStr] {
            if let value = try? container.decode(String.self, forKey: key),
               let parsed = Int64(value) {
                return parsed
            }
        }
        return nil
    }
}

nonisolated struct Song: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let artists: [Artist]
    let album: Album?
    let durationMS: Int
    let trackNumber: Int?
    let disc: String?
    var isCloudUpload = false
    var mark: Int?
    let fee: Int?
    let aliases: [String]
    let popularity: Int?
    let publishTime: Double?
    let copyright: Int?
    let musicVideoID: Int?
    let musicSource: MusicSourceTrackID?
    let podcastMetadata: PodcastPlaybackMetadata?
    let audioAvailability: SongAudioAvailability

    var artistText: String {
        L10n.joined(
            artists.map(\.name),
            separatorKey: "ui.common.artist_separator"
        )
    }

    var durationText: String {
        let totalSeconds = durationMS / 1_000
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    var isPodcastProgram: Bool {
        podcastMetadata != nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, ar, artists, al, album, dt, duration, no, cd, fee, mark
        case aliases = "alia"
        case popularity = "pop"
        case publishTime, copyright
        case musicVideoID = "mv"
        case pc, cloudUpload = "_meloxCloudUpload"
        case musicSource = "_meloxMusicSource"
        case podcastMetadata = "_meloxPodcastMetadata"
    }

    init(
        id: Int,
        name: String,
        artists: [Artist],
        album: Album? = nil,
        durationMS: Int = 0,
        trackNumber: Int? = nil,
        disc: String? = nil,
        fee: Int? = nil,
        aliases: [String] = [],
        popularity: Int? = nil,
        publishTime: Double? = nil,
        copyright: Int? = nil,
        musicVideoID: Int? = nil,
        musicSource: MusicSourceTrackID? = nil,
        podcastMetadata: PodcastPlaybackMetadata? = nil,
        audioAvailability: SongAudioAvailability = .unknown
    ) {
        self.id = id
        self.name = name
        self.artists = artists
        self.album = album
        self.durationMS = durationMS
        self.trackNumber = trackNumber
        self.disc = disc
        self.fee = fee
        self.aliases = aliases
        self.popularity = popularity
        self.publishTime = publishTime
        self.copyright = copyright
        self.musicVideoID = musicVideoID
        self.musicSource = musicSource
        self.podcastMetadata = podcastMetadata
        self.audioAvailability = audioAvailability
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? L10n.string("ui.metadata.unknown_song")
        artists = try container.decodeIfPresent([Artist].self, forKey: .ar)
            ?? container.decodeIfPresent([Artist].self, forKey: .artists)
            ?? []
        album = try container.decodeIfPresent(Album.self, forKey: .al)
            ?? container.decodeIfPresent(Album.self, forKey: .album)
        durationMS = try container.decodeIfPresent(Int.self, forKey: .dt)
            ?? container.decodeIfPresent(Int.self, forKey: .duration)
            ?? 0
        trackNumber = try container.decodeIfPresent(Int.self, forKey: .no)
        disc = try container.decodeIfPresent(String.self, forKey: .cd)
        isCloudUpload = try container.decodeIfPresent(Bool.self, forKey: .cloudUpload)
            ?? (disc == nil && container.contains(.pc) && !container.decodeNil(forKey: .pc))
        mark = try container.decodeIfPresent(Int.self, forKey: .mark)
        fee = try container.decodeIfPresent(Int.self, forKey: .fee)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
        popularity = try container.decodeIfPresent(Int.self, forKey: .popularity)
        publishTime = try container.decodeIfPresent(Double.self, forKey: .publishTime)
        copyright = try container.decodeIfPresent(Int.self, forKey: .copyright)
        musicVideoID = try container.decodeIfPresent(Int.self, forKey: .musicVideoID)
        musicSource = try container.decodeIfPresent(MusicSourceTrackID.self, forKey: .musicSource)
        podcastMetadata = try container.decodeIfPresent(
            PodcastPlaybackMetadata.self,
            forKey: .podcastMetadata
        )
        audioAvailability = try SongAudioAvailability(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(artists, forKey: .ar)
        try container.encodeIfPresent(album, forKey: .al)
        try container.encode(durationMS, forKey: .dt)
        try container.encodeIfPresent(trackNumber, forKey: .no)
        try container.encodeIfPresent(disc, forKey: .cd)
        if isCloudUpload { try container.encode(true, forKey: .cloudUpload) }
        try container.encodeIfPresent(mark, forKey: .mark)
        try container.encodeIfPresent(fee, forKey: .fee)
        try container.encode(aliases, forKey: .aliases)
        try container.encodeIfPresent(popularity, forKey: .popularity)
        try container.encodeIfPresent(publishTime, forKey: .publishTime)
        try container.encodeIfPresent(copyright, forKey: .copyright)
        try container.encodeIfPresent(musicVideoID, forKey: .musicVideoID)
        try container.encodeIfPresent(
            podcastMetadata,
            forKey: .podcastMetadata
        )
        try container.encodeIfPresent(musicSource, forKey: .musicSource)
        try audioAvailability.encode(to: encoder)
    }
}

struct UserSummary: Codable, Hashable {
    let userID: Int
    let nickname: String

    enum CodingKeys: String, CodingKey {
        case userID = "userId"
        case nickname
    }

    init(
        userID: Int = 0,
        nickname: String = L10n.string("ui.service.netease")
    ) {
        self.userID = userID
        self.nickname = nickname
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userID = try container.decodeIfPresent(Int.self, forKey: .userID) ?? 0
        nickname = try container.decodeIfPresent(String.self, forKey: .nickname)
            ?? L10n.string("ui.service.netease")
    }
}

struct TrackReference: Codable, Hashable {
    let id: Int
}

struct Playlist: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let coverURLString: String?
    let playlistDescription: String?
    var trackCount: Int
    let playCount: Int
    let updateFrequency: String?
    let toplistType: String?
    let copywriter: String?
    let creator: UserSummary?
    var tracks: [Song]
    var trackIDs: [TrackReference]
    let subscribed: Bool

    var artworkURL: URL? {
        makeArtworkURL(from: coverURLString)
    }

    @discardableResult
    mutating func removeSong(id songID: Int) -> Int? {
        let index = trackIDs.firstIndex { $0.id == songID }
        tracks.removeAll { $0.id == songID }
        trackIDs.removeAll { $0.id == songID }
        trackCount = max(trackCount - 1, 0)
        return index
    }

    var isOfficialToplist: Bool {
        !(toplistType?.isEmpty ?? true)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, coverImgUrl, picUrl, description, trackCount, playCount
        case updateFrequency, copywriter, creator, tracks, trackIds, subscribed
        case toplistType = "ToplistType"
    }

    init(
        id: Int,
        name: String,
        coverURLString: String? = nil,
        playlistDescription: String? = nil,
        trackCount: Int = 0,
        playCount: Int = 0,
        updateFrequency: String? = nil,
        toplistType: String? = nil,
        copywriter: String? = nil,
        creator: UserSummary? = nil,
        tracks: [Song] = [],
        trackIDs: [TrackReference] = [],
        subscribed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.coverURLString = coverURLString
        self.playlistDescription = playlistDescription
        self.trackCount = trackCount
        self.playCount = playCount
        self.updateFrequency = updateFrequency
        self.toplistType = toplistType
        self.copywriter = copywriter
        self.creator = creator
        self.tracks = tracks
        self.trackIDs = trackIDs
        self.subscribed = subscribed
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id) ?? 0
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? L10n.string("ui.metadata.unknown_playlist")
        coverURLString = try container.decodeIfPresent(String.self, forKey: .coverImgUrl)
            ?? container.decodeIfPresent(String.self, forKey: .picUrl)
        playlistDescription = try container.decodeIfPresent(String.self, forKey: .description)
        trackCount = try container.decodeIfPresent(Int.self, forKey: .trackCount) ?? 0
        playCount = try container.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        updateFrequency = try container.decodeIfPresent(String.self, forKey: .updateFrequency)
        toplistType = try container.decodeIfPresent(String.self, forKey: .toplistType)
        copywriter = try container.decodeIfPresent(String.self, forKey: .copywriter)
        creator = try container.decodeIfPresent(UserSummary.self, forKey: .creator)
        tracks = try container.decodeIfPresent([Song].self, forKey: .tracks) ?? []
        trackIDs = try container.decodeIfPresent([TrackReference].self, forKey: .trackIds) ?? []
        subscribed = try container.decodeIfPresent(Bool.self, forKey: .subscribed) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(coverURLString, forKey: .coverImgUrl)
        try container.encodeIfPresent(playlistDescription, forKey: .description)
        try container.encode(trackCount, forKey: .trackCount)
        try container.encode(playCount, forKey: .playCount)
        try container.encodeIfPresent(updateFrequency, forKey: .updateFrequency)
        try container.encodeIfPresent(toplistType, forKey: .toplistType)
        try container.encodeIfPresent(copywriter, forKey: .copywriter)
        try container.encodeIfPresent(creator, forKey: .creator)
        try container.encode(tracks, forKey: .tracks)
        try container.encode(trackIDs, forKey: .trackIds)
        try container.encode(subscribed, forKey: .subscribed)
    }
}

enum LoadingPhase: Equatable {
    case loading
    case loaded
    case failed(String)
}
