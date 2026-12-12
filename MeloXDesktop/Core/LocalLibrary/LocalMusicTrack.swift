import CryptoKit
import Foundation

/// Stored tags are library metadata; importing never rewrites the user's audio file.
nonisolated struct LocalMusicTrack: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let artist: String?
    let album: String?
    let durationMS: Int
    let fileExtension: String
    let location: LocalMusicLocation?
    var albumArtist: String? = nil
    var trackNumber: Int? = nil
    var discNumber: Int? = nil
    var year: Int? = nil
    var genre: String? = nil
    var artworkPath: String? = nil
    var customArtworkPath: String? = nil
    var addedAt: Date? = nil
    var metadataVersion: Int? = nil

    static let entityIdentifiers = (-3 * (1 << 56) + 1)...(-2 * (1 << 56))
    var artistName: String { Self.clean(artist) ?? "未知歌手" }
    var albumName: String { Self.clean(album) ?? "未知专辑" }
    var albumArtistName: String { Self.clean(albumArtist) ?? artistName }
    var artworkURL: URL? { (customArtworkPath ?? artworkPath).map { URL(fileURLWithPath: $0) } }
    var durationText: String { String(format: "%d:%02d", durationMS / 60_000, durationMS / 1_000 % 60) }

    // A missing album is scoped to its source directory, rather than merging every untagged file.
    var albumKey: String {
        let scope: String
        if Self.clean(album) == nil {
            scope = location.map { $0.folderID.uuidString + "/" + ($0.relativePath as NSString).deletingLastPathComponent } ?? String(id)
        } else { scope = "" }
        return Self.key([albumName, albumArtistName, scope])
    }
    var artistKey: String { Self.key([artistName]) }
    var albumID: Int { Self.entityID(albumKey) }
    var artistID: Int { Self.entityID(artistKey) }

    static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func key(_ parts: [String]) -> String {
        parts.map { let part = normalized($0); return "\(part.utf8.count):\(part)" }.joined()
    }
    static func entityID(_ key: String) -> Int {
        let digest = SHA256.hash(data: Data(key.utf8))
        let value = digest.prefix(7).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return -2 * (1 << 56) - Int(value)
    }
    static func albumOrder(_ lhs: Self, _ rhs: Self) -> Bool {
        if (lhs.discNumber ?? 1) != (rhs.discNumber ?? 1) { return (lhs.discNumber ?? 1) < (rhs.discNumber ?? 1) }
        if (lhs.trackNumber ?? Int.max) != (rhs.trackNumber ?? Int.max) { return (lhs.trackNumber ?? Int.max) < (rhs.trackNumber ?? Int.max) }
        let comparison = lhs.title.localizedStandardCompare(rhs.title)
        return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
    }
}
