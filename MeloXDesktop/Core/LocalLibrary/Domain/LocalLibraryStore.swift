import Foundation

/// Persistence implementations own their contexts. Neither SwiftData models nor C++ handles cross this boundary.
nonisolated protocol LocalLibraryPersistence: Sendable {
    func load() async throws -> LocalLibraryState
    func save(_ state: LocalLibraryState) async throws
    func save(_ state: LocalLibraryState, replacing previous: LocalLibraryState) async throws
}
extension LocalLibraryPersistence {
    func save(_ state: LocalLibraryState, replacing previous: LocalLibraryState) async throws { try await save(state) }
}

actor LocalLibraryStore {
    static let playbackIDs = Int64(Int.min / 2)..<Int64(Int.min / 4)
    private let persistence: any LocalLibraryPersistence
    private var state: LocalLibraryState
    private var writing = false
    private var writers: [CheckedContinuation<Void, Never>] = []
    private var activeTrash = Set<UUID>()

    private init(persistence: any LocalLibraryPersistence, state: LocalLibraryState) {
        self.persistence = persistence
        self.state = state
    }
    static func open(persistence: any LocalLibraryPersistence) async throws -> LocalLibraryStore {
        let state = try await persistence.load()
        try validate(state)
        return LocalLibraryStore(persistence: persistence, state: state)
    }
    func snapshot() -> LocalLibraryState { state }

    // Acquire before taking the snapshot. Waiting on an already-built replacement
    // would overwrite a writer that committed while this actor was suspended.
    private func mutate<Result: Sendable>(_ body: (inout LocalLibraryState) throws -> Result) async throws -> Result {
        if writing { await withCheckedContinuation { writers.append($0) } }
        else { writing = true }
        defer {
            if writers.isEmpty { writing = false }
            else { writers.removeFirst().resume() }
        }
        if let reason = state.readOnlyReason { throw LocalLibraryError.recoveryRequired(reason) }
        var next = state
        let result = try body(&next)
        guard next != state else { return result }
        next.revision = state.revision + 1
        try Self.validate(next)
        try await persistence.save(next, replacing: state)
        state = next
        return result
    }
    func register(_ folder: LocalLibraryFolder) async throws {
        try await mutate { next in
            if let index = next.folders.firstIndex(where: { $0.id == folder.id }) { next.folders[index] = folder }
            else { next.folders.append(folder) }
        }
    }
    func apply(_ candidates: [LocalTrack], folderID: UUID) async throws {
        try await mutate { next in
            guard next.folders.contains(where: { $0.id == folderID }) else { throw LocalLibraryError.invalidState }
            // An atomic replacement at an existing path is a new song. Preserve
            // the old record for recovery, without lending it the new bytes.
            let candidatePaths = Dictionary(candidates.map { ($0.fileURL.standardizedFileURL.path, $0.id) }, uniquingKeysWith: { a, _ in a })
            let replacements = Set(next.tracks.filter { track in !next.userContent.pendingTrash.contains(track.id) && candidatePaths[track.fileURL.standardizedFileURL.path].map { $0 != track.id } == true }.map(\.id))
            for index in next.tracks.indices where replacements.contains(next.tracks[index].id) { next.tracks[index].availability = .missing }
            Self.archive(replacements, trashURLs: [:], in: &next)
            let pendingPaths = Set(next.tracks.filter { next.userContent.pendingTrash.contains($0.id) }.map { $0.fileURL.standardizedFileURL.path })
            let exclusions = LocalLibraryExclusions(next.userContent.removals)
            var positions = Dictionary(next.tracks.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
            for var track in candidates {
                guard track.folderID == folderID else { throw LocalLibraryError.invalidState }
                if next.userContent.pendingTrash.contains(track.id) || pendingPaths.contains(track.fileURL.standardizedFileURL.path)
                    || exclusions.contains(path: track.fileURL.standardizedFileURL.path, fingerprint: track.fingerprint) { continue }
                // The scanner can refresh tags, not user statistics, ratings or overrides.
                if let index = positions[track.id] {
                    let current = next.tracks[index]
                    guard track.playbackID == current.playbackID else { throw LocalLibraryError.invalidState }
                    guard track.revision == current.revision else { throw LocalLibraryError.conflict }
                    track.rating = current.rating; track.playCount = current.playCount; track.skipCount = current.skipCount
                    track.dateAdded = current.dateAdded; track.lastPlayedAt = current.lastPlayedAt
                    track.customArtworkURL = current.customArtworkURL
                    track.revision = current.revision + 1
                    next.tracks[index] = track
                } else { positions[track.id] = next.tracks.count; next.tracks.append(track) }
            }
        }
    }
    func finishScan(folderID: UUID, seen: Set<UUID>, complete: Bool, offline: Bool,
                    issues: [LocalLibraryIssue], baseline: Set<UUID>? = nil) async throws {
        try await mutate { next in
            guard let folder = next.folders.firstIndex(where: { $0.id == folderID }) else { throw LocalLibraryError.invalidState }
            next.folders[folder].isOffline = offline
            if complete { next.folders[folder].lastCompletedScan = Date() }
            for index in next.tracks.indices where next.tracks[index].folderID == folderID {
                if next.userContent.pendingTrash.contains(next.tracks[index].id) { continue }
                if offline { next.tracks[index].availability = .offline }
                else if seen.contains(next.tracks[index].id) { next.tracks[index].availability = .available }
                else if complete, baseline?.contains(next.tracks[index].id) ?? true { next.tracks[index].availability = .missing }
            }
            let root = next.folders[folder].fileURL.standardizedFileURL.path
            let prefix = root == "/" ? root : root + "/"
            next.issues.removeAll { $0.path.hasPrefix(prefix) }
            next.issues.append(contentsOf: issues)
        }
    }
    func importLegacy(_ tracks: [LocalTrack], folders: [LocalLibraryFolder], migrationID: String, complete: Bool = true, issues: [LocalLibraryIssue] = []) async throws {
        try await mutate { next in
            guard !next.completedMigrations.contains(migrationID) else { return }
            for folder in folders where !next.folders.contains(where: { $0.id == folder.id }) { next.folders.append(folder) }
            let exclusions = LocalLibraryExclusions(next.userContent.removals)
            for track in tracks {
                if exclusions.contains(path: track.fileURL.standardizedFileURL.path, fingerprint: track.fingerprint) { continue }
                if let existing = next.tracks.first(where: { $0.playbackID == track.playbackID }) {
                    guard existing.fileURL.standardizedFileURL == track.fileURL.standardizedFileURL else { throw LocalLibraryError.conflict }
                } else { next.tracks.append(track) }
            }
            next.issues.removeAll { $0.message.hasPrefix("旧库迁移：") }
            next.issues.append(contentsOf: issues)
            if complete { next.completedMigrations.append(migrationID) }
        }
    }
    func savePlaylist(_ playlist: LocalSmartPlaylist) async throws {
        try await mutate { next in
            guard playlist.isValid else { throw LocalLibraryError.invalidState }
            if let index = next.smartPlaylists.firstIndex(where: { $0.id == playlist.id }) { next.smartPlaylists[index] = playlist }
            else { next.smartPlaylists.append(playlist) }
        }
    }
    func removePlaylist(_ id: UUID) async throws {
        try await mutate { next in
            next.smartPlaylists.removeAll { $0.id == id }
        }
    }
    func setRating(_ rating: Int, tracks ids: Set<UUID>) async throws {
        try await mutate { next in
            guard (0...5).contains(rating) else { throw LocalLibraryError.invalidState }
            for index in next.tracks.indices where ids.contains(next.tracks[index].id) {
                next.tracks[index].rating = rating
            }
        }
    }
    func recordPlayback(_ id: Int64, played: Bool, skipped: Bool, at date: Date) async throws {
        try await mutate { next in
            if let index = next.tracks.firstIndex(where: { $0.playbackID == id }) {
                guard (!played || next.tracks[index].playCount < Int.max), (!skipped || next.tracks[index].skipCount < Int.max) else { throw LocalLibraryError.invalidState }
                if played { next.tracks[index].playCount += 1; next.tracks[index].lastPlayedAt = date }
                if skipped { next.tracks[index].skipCount += 1 }
            } else if let index = next.userContent.removals.firstIndex(where: { $0.track.playbackID == id }) {
                guard (!played || next.userContent.removals[index].track.playCount < Int.max), (!skipped || next.userContent.removals[index].track.skipCount < Int.max) else { throw LocalLibraryError.invalidState }
                if played { next.userContent.removals[index].track.playCount += 1; next.userContent.removals[index].track.lastPlayedAt = date }
                if skipped { next.userContent.removals[index].track.skipCount += 1 }
            } else { return }
        }
    }
    func setFavorite(_ favorites: Set<LocalLibraryFavorite>, enabled: Bool) async throws {
        try await mutate { next in
            if enabled { next.userContent.favorites.formUnion(favorites) }
            else { next.userContent.favorites.subtract(favorites) }
        }
    }
    func saveManualPlaylist(_ playlist: LocalPlaylist) async throws {
        try await mutate { next in
            guard playlist.isValid else { throw LocalLibraryError.invalidState }
            if let index = next.userContent.playlists.firstIndex(where: { $0.id == playlist.id }) {
                next.userContent.playlists[index] = playlist
            } else { next.userContent.playlists.append(playlist) }
        }
    }
    @discardableResult func addToPlaylist(_ id: UUID, tracks: [UUID]) async throws -> Int {
        return try await mutate { next in
            guard let index = next.userContent.playlists.firstIndex(where: { $0.id == id }) else { throw LocalLibraryError.invalidState }
            let available = Set(next.tracks.map(\.id))
            var included = Set(next.userContent.playlists[index].trackIDs)
            let added = tracks.filter { available.contains($0) && included.insert($0).inserted }
            next.userContent.playlists[index].trackIDs.append(contentsOf: added)
            next.userContent.playlists[index].modifiedAt = Date()
            return added.count
        }
    }
    func removeFromPlaylist(_ id: UUID, tracks: Set<UUID>) async throws {
        try await mutate { next in
            guard let index = next.userContent.playlists.firstIndex(where: { $0.id == id }) else { throw LocalLibraryError.invalidState }
            next.userContent.playlists[index].trackIDs.removeAll { tracks.contains($0) }
            next.userContent.playlists[index].modifiedAt = Date()
        }
    }
    func removeManualPlaylist(_ id: UUID) async throws {
        try await mutate { next in
            next.userContent.playlists.removeAll { $0.id == id }
        }
    }
    func removeFromLibrary(_ ids: Set<UUID>) async throws {
        try await mutate { next in
            guard next.userContent.pendingTrash.isDisjoint(with: ids) else { throw LocalLibraryError.conflict }
            Self.archive(ids, trashURLs: [:], in: &next)
        }
    }
    func restoreRemoved(_ ids: Set<UUID>) async throws {
        try await mutate { next in
            let removals = next.userContent.removals.filter { ids.contains($0.id) && $0.trashURL == nil }
            for removal in removals {
                guard !next.tracks.contains(where: { $0.id == removal.id || $0.fileURL.standardizedFileURL == removal.track.fileURL.standardizedFileURL }) else {
                    throw LocalLibraryError.conflict
                }
                next.tracks.append(removal.track)
            }
            let memberships = removals.flatMap { removal in removal.memberships.map { (removal.id, $0) } }
            for (id, membership) in memberships.sorted(by: { $0.1.position < $1.1.position }) {
                if let index = next.userContent.playlists.firstIndex(where: { $0.id == membership.playlistID }) {
                    next.userContent.playlists[index].trackIDs.insert(id, at: min(membership.position, next.userContent.playlists[index].trackIDs.count))
                }
            }
            next.userContent.removals.removeAll { item in removals.contains { $0.id == item.id } }
        }
    }
    func beginTrash(_ id: UUID) async throws -> LocalTrack {
        guard activeTrash.insert(id).inserted else { throw LocalLibraryError.conflict }
        do { return try await mutate { next in
            guard !next.userContent.pendingTrash.contains(id), let track = next.tracks.first(where: { $0.id == id }) else {
                throw LocalLibraryError.conflict
            }
            next.userContent.pendingTrash.insert(id)
            return track
        } } catch { activeTrash.remove(id); throw error }
    }
    func endTrashOperation(_ id: UUID) { activeTrash.remove(id) }
    func cancelTrash(_ id: UUID) async throws {
        try await mutate { next in
            _ = next.userContent.pendingTrash.remove(id)
        }
        activeTrash.remove(id)
    }
    func finishTrash(_ id: UUID, trashURL: URL) async throws {
        try await mutate { next in
            guard next.userContent.pendingTrash.contains(id) else { throw LocalLibraryError.conflict }
            Self.archive([id], trashURLs: [id: trashURL], in: &next)
            next.userContent.pendingTrash.remove(id)
        }
        activeTrash.remove(id)
    }
    func recoverInterruptedTrash(_ id: UUID, sourceExists: Bool) async throws {
        try await mutate { next in
            guard next.userContent.pendingTrash.contains(id), !activeTrash.contains(id) else { return }
            next.userContent.pendingTrash.remove(id)
            if !sourceExists, let index = next.tracks.firstIndex(where: { $0.id == id }) {
                next.tracks[index].availability = .missing
                let path = next.tracks[index].fileURL.path
                next.issues.removeAll { $0.path == path }
                next.issues.append(.init(path: path, message: "文件移除操作被中断，请检查系统废纸篓；曲目记录已保留。"))
            }
        }
    }
    private static func archive(_ ids: Set<UUID>, trashURLs: [UUID: URL], in next: inout LocalLibraryState) {
        for var track in next.tracks where ids.contains(track.id) {
            let memberships = next.userContent.playlists.compactMap { playlist -> LocalLibraryRemoval.Membership? in
                playlist.trackIDs.firstIndex(of: track.id).map { .init(playlistID: playlist.id, position: $0) }
            }
            if trashURLs[track.id] != nil { track.availability = .missing }
            next.userContent.removals.append(.init(track: track, trashURL: trashURLs[track.id], memberships: memberships))
        }
        next.tracks.removeAll { ids.contains($0.id) }
        for index in next.userContent.playlists.indices { next.userContent.playlists[index].trackIDs.removeAll { ids.contains($0) } }
    }
    nonisolated static func validate(_ state: LocalLibraryState) throws {
        guard state.schemaVersion == 3 else { throw LocalLibraryError.futureSchema }
        let folders = Set(state.folders.map(\.id))
        let trackIDs = Set(state.tracks.map(\.id))
        let content = state.userContent
        guard folders.count == state.folders.count,
              Set(state.tracks.map(\.id)).count == state.tracks.count,
              Set(state.tracks.map(\.playbackID)).count == state.tracks.count,
              Set(state.smartPlaylists.map(\.id)).count == state.smartPlaylists.count,
              state.smartPlaylists.allSatisfy(\.isValid),
              Set(content.playlists.map(\.id)).count == content.playlists.count,
              content.playlists.allSatisfy({ $0.isValid && Set($0.trackIDs).isSubset(of: trackIDs) }),
              content.favorites.allSatisfy({ !$0.key.isEmpty }),
              content.pendingTrash.isSubset(of: trackIDs),
              Set(content.removals.map(\.id)).count == content.removals.count,
              Set(content.removals.map(\.id)).isDisjoint(with: trackIDs),
              content.removals.allSatisfy({ folders.contains($0.track.folderID) }) else { throw LocalLibraryError.invalidState }
        var paths = Set<String>()
        for track in state.tracks {
            let parts = track.relativePath.split(separator: "/", omittingEmptySubsequences: false)
            guard folders.contains(track.folderID), playbackIDs.contains(track.playbackID),
                  !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                  !track.relativePath.contains("\0"), (0...5).contains(track.rating),
                  track.playCount >= 0, track.skipCount >= 0, track.fileSize >= 0,
                  track.duration.isFinite, track.duration >= 0,
                  paths.insert(track.fileURL.standardizedFileURL.path).inserted else { throw LocalLibraryError.invalidState }
        }
    }
}
