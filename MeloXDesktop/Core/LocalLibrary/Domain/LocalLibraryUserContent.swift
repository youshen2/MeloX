import Foundation

nonisolated struct LocalLibraryFavorite: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case song, album, artist }
    var kind: Kind
    var key: String
}

nonisolated struct LocalPlaylist: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var trackIDs: [UUID] = []
    var createdAt = Date()
    var modifiedAt = Date()
    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Set(trackIDs).count == trackIDs.count
    }
}

nonisolated struct LocalLibraryRemoval: Codable, Identifiable, Equatable, Sendable {
    struct Membership: Codable, Equatable, Sendable { var playlistID: UUID; var position: Int }
    var track: LocalTrack
    var removedAt = Date()
    var trashURL: URL?
    var memberships: [Membership] = []
    var id: UUID { track.id }
}

nonisolated struct LocalLibraryUserContent: Codable, Equatable, Sendable {
    var favorites: Set<LocalLibraryFavorite> = []
    var playlists: [LocalPlaylist] = []
    // Retain file identity and playback IDs so removal survives rescans and
    // queued referenced files can finish playing without rebuilding the queue.
    var removals: [LocalLibraryRemoval] = []
    // Write intent before touching a file. Interrupted operations stay visible
    // for recovery rather than silently falling back to permanent deletion.
    var pendingTrash: Set<UUID> = []

    func excludes(path: String, fingerprint: LocalFileFingerprint) -> Bool {
        LocalLibraryExclusions(removals).contains(path: path, fingerprint: fingerprint)
    }
}

/// Built once for each scan/apply batch, rather than walking and normalizing
/// every removed URL for every candidate in a large collection.
nonisolated struct LocalLibraryExclusions: Sendable {
    private var paths: [String: Set<LocalFileFingerprint>] = [:]
    private var identities = Set<LocalFileFingerprint>()
    init(_ removals: [LocalLibraryRemoval]) {
        for removal in removals {
            let track = removal.track
            paths[track.fileURL.standardizedFileURL.path, default: []].insert(track.fingerprint)
            if track.fingerprint.identity != nil { identities.insert(track.fingerprint) }
        }
    }
    func contains(path: String, fingerprint: LocalFileFingerprint) -> Bool {
        paths[path]?.contains(fingerprint) == true || identities.contains(fingerprint)
    }
}
