import Foundation

nonisolated enum LocalFileAvailability: String, Codable, Sendable { case available, missing, offline }
nonisolated enum LocalFolderKind: String, Codable, Sendable { case referenced, managed }

nonisolated struct LocalFileFingerprint: Codable, Hashable, Sendable {
    var size: Int64
    var modifiedAt: Date
    var identity: String?
}

nonisolated struct LocalAudioMetadata: Codable, Equatable, Sendable {
    var title: String
    var artist: String?
    var albumArtist: String?
    var album: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var discNumber: Int?
    var duration: Double
    var bitrate: Int?
    var sampleRate: Int?
    var bitDepth: Int?
    var channels: Int?
    var format: String
    var containerFormat: String
    var codec: String?
    var isPlayable: Bool
    var embeddedLyrics: String?
    var isCompilation: Bool = false
}

nonisolated struct LocalTrack: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var playbackID: Int64
    var folderID: UUID
    var relativePath: String
    var fileURL: URL
    var fingerprint: LocalFileFingerprint
    var metadata: LocalAudioMetadata
    var artworkHash: String?
    var artworkURL: URL?
    var customArtworkURL: URL?
    var sidecarFingerprint: String?
    var playCount = 0
    var skipCount = 0
    var rating = 0
    var dateAdded: Date
    var lastPlayedAt: Date?
    var availability = LocalFileAvailability.available
    var metadataVersion = 1
    var revision = 1

    var fileSize: Int64 { fingerprint.size }
    var fileModifiedAt: Date { fingerprint.modifiedAt }
    var title: String { metadata.title }
    var artist: String? { metadata.artist }
    var albumArtist: String? { metadata.albumArtist }
    var album: String? { metadata.album }
    var genre: String? { metadata.genre }
    var year: Int? { metadata.year }
    var trackNumber: Int? { metadata.trackNumber }
    var discNumber: Int? { metadata.discNumber }
    var duration: Double { metadata.duration }
    var bitrate: Int? { metadata.bitrate }
    var sampleRate: Int? { metadata.sampleRate }
    var bitDepth: Int? { metadata.bitDepth }
    var format: String { metadata.format }
}

nonisolated struct LocalLibraryFolder: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var fileURL: URL
    var bookmarkData: Data?
    var kind: LocalFolderKind = .referenced
    var isReadOnly = true
    var isOffline = false
    var lastCompletedScan: Date?
}

nonisolated struct LocalLibraryIssue: Codable, Identifiable, Equatable, Sendable {
    var path: String
    var message: String
    var id: String { path }
}

nonisolated struct LocalLibraryState: Codable, Equatable, Sendable {
    var readOnlyReason: String?
    var schemaVersion = 3
    var revision = 0
    var folders: [LocalLibraryFolder] = []
    var tracks: [LocalTrack] = []
    var issues: [LocalLibraryIssue] = []
    var completedMigrations: [String] = []
    var smartPlaylists: [LocalSmartPlaylist] = []
    var userContent = LocalLibraryUserContent()

    init() {}
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, revision, folders, tracks, issues, completedMigrations, smartPlaylists, userContent
    }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = max(3, try values.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1)
        revision = try values.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        folders = try values.decodeIfPresent([LocalLibraryFolder].self, forKey: .folders) ?? []
        tracks = try values.decodeIfPresent([LocalTrack].self, forKey: .tracks) ?? []
        issues = try values.decodeIfPresent([LocalLibraryIssue].self, forKey: .issues) ?? []
        completedMigrations = try values.decodeIfPresent([String].self, forKey: .completedMigrations) ?? []
        smartPlaylists = try values.decodeIfPresent([LocalSmartPlaylist].self, forKey: .smartPlaylists) ?? []
        userContent = try values.decodeIfPresent(LocalLibraryUserContent.self, forKey: .userContent) ?? .init()
    }
}

nonisolated enum LocalLibraryError: LocalizedError {
    case conflict, invalidState, scanAlreadyRunning, fileChanged, outsideFolder, missingPermission, futureSchema
    case reauthorizationRequired(UUID)
    case recoveryRequired(String)
    var errorDescription: String? {
        switch self {
        case .recoveryRequired(let reason): reason
        case .conflict: "曲库已发生变化，请重试。"
        case .invalidState: "曲库数据不满足身份、评分或路径约束。"
        case .scanAlreadyRunning: "该音乐文件夹正在扫描。"
        case .fileChanged: "文件在读取期间发生变化，已保留原记录。"
        case .outsideFolder: "文件位于授权音乐文件夹之外。"
        case .missingPermission: "音乐文件夹不可访问，请检查挂载和授权。"
        case .reauthorizationRequired: "旧音乐文件夹的授权不能用于当前应用，请重新选择该文件夹。"
        case .futureSchema: "该曲库由较新版本创建，当前版本不会覆盖它。"
        }
    }
}
