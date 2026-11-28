import Foundation

enum PlaylistOrderError: LocalizedError {
    case changed, saving

    var errorDescription: String? {
        switch self {
        case .changed: L10n.string("ui.playlists.order.changed")
        case .saving: L10n.string("ui.playlists.order.saving")
        }
    }
}

struct PlaylistOrderTrack: Identifiable {
    let id: Int
    let song: Song?
}

@MainActor
struct PlaylistOrdering {
    let api: NeteaseAPI
    let library: LibraryStore
    private let userID: Int?

    init(api: NeteaseAPI, library: LibraryStore) {
        self.api = api
        self.library = library
        userID = library.playlistOrderUserID
    }

    private func currentUserID() throws -> Int {
        guard let userID, library.playlistOrderUserID == userID else { throw APIError.notLoggedIn }
        return userID
    }

    func playlists() async throws -> [Playlist] {
        let all = try await api.allUserPlaylists(userID: currentUserID())
        _ = try currentUserID()
        // The first playlist is Liked Songs, which has its own fixed library entry.
        guard let first = all.first, first.id == library.likedPlaylistID else { throw PlaylistOrderError.changed }
        return Array(all.dropFirst())
    }

    func savePlaylists(originalIDs: [Int], ordered: [Playlist]) async throws {
        try await withSave {
            let current = try await playlists().map(\.id)
            let desired = ordered.map(\.id)
            if try Self.needsUpdate(current: current, original: originalIDs, desired: desired) {
                guard let liked = library.likedPlaylistID else { throw PlaylistOrderError.changed }
                try await api.updatePlaylistOrder(ids: [liked] + desired) {
                    let latest = try await playlists().map(\.id)
                    return try Self.needsUpdate(current: latest, original: originalIDs, desired: desired)
                }
            }
            _ = try currentUserID()
            await library.applyPlaylistOrder(ordered)
        }
    }

    func tracks(in playlistID: Int) async throws -> [PlaylistOrderTrack] {
        let playlist = try await ownedPlaylist(id: playlistID, limit: nil)
        let songs = Dictionary(playlist.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try Self.trackIDs(in: playlist).map { PlaylistOrderTrack(id: $0, song: songs[$0]) }
    }

    func saveTracks(in playlistID: Int, originalIDs: [Int], ordered: [PlaylistOrderTrack],
                    didSave: (Playlist) async -> Void) async throws {
        try await withSave {
            var playlist = try await ownedPlaylist(id: playlistID, limit: 100)
            let current = try Self.trackIDs(in: playlist)
            let desired = ordered.map(\.id)
            if try Self.needsUpdate(current: current, original: originalIDs, desired: desired) {
                try await api.updateTrackOrder(playlistID: playlistID, ids: desired)
            }
            _ = try currentUserID()
            playlist.trackIDs = desired.map { TrackReference(id: $0) }
            playlist.tracks = ordered.compactMap(\.song)
            await didSave(playlist)
        }
    }

    private func withSave(_ operation: () async throws -> Void) async throws {
        guard !library.isSavingPlaylistOrder else { throw PlaylistOrderError.saving }
        library.isSavingPlaylistOrder = true
        defer { library.isSavingPlaylistOrder = false }
        try await operation()
    }

    private func ownedPlaylist(id: Int, limit: Int?) async throws -> Playlist {
        _ = try currentUserID()
        let playlist = try await api.playlist(id: id, trackLimit: limit)
        _ = try currentUserID()
        guard playlist.id == id, library.canDelete(playlist) else { throw PlaylistOrderError.changed }
        return playlist
    }

    static func trackIDs(in playlist: Playlist) throws -> [Int] {
        let ids = playlist.trackIDs.isEmpty ? playlist.tracks.map(\.id) : playlist.trackIDs.map(\.id)
        guard ids.count >= playlist.trackCount, Set(ids).count == ids.count else { throw APIError.invalidResponse }
        return ids
    }

    // Preserve unseen tracks, detect concurrent edits, and accept a retry after a lost response.
    static func needsUpdate(current: [Int], original: [Int], desired: [Int]) throws -> Bool {
        guard desired.count == original.count, Set(desired) == Set(original) else { throw PlaylistOrderError.changed }
        if current == desired { return false }
        guard current == original else { throw PlaylistOrderError.changed }
        return true
    }
}
