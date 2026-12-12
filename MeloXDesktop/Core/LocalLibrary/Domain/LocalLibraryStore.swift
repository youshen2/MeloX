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

/// Implementations read individual committed tracks and save statistics without
/// diffing a full catalogue. Other persistence backends keep their full state.
nonisolated protocol LocalPlaybackTrackPersistence: LocalLibraryPersistence {
    func fetchPlaybackTrack(_ playbackID: Int64, revision: Int) async throws -> LocalTrack?
    func savePlaybackChange(track: LocalTrack?, userContent: LocalLibraryUserContent?,
                            replacingRevision: Int, schemaVersion: Int) async throws
}

actor LocalLibraryStore {
    static let playbackIDs = Int64(Int.min / 2)..<Int64(Int.min / 4)
    private let persistence: any LocalLibraryPersistence
    private var state: LocalLibraryState
    private var writing = false
    private var writers: [CheckedContinuation<Void, Never>] = []
    private var activeTrash = Set<UUID>()
    private var playbackCatalog: PlaybackCatalog?
    private var backgroundPlaybackIDs: Set<Int>?
    private var fullCatalogJobs = 0

    private struct PlaybackCatalog {
        let order: [UUID]
        let activePlaybackIDs: Set<Int64>
        var queued: [Int64: LocalTrack]
        let reader: any LocalPlaybackTrackPersistence
    }

    private init(persistence: any LocalLibraryPersistence, state: LocalLibraryState) {
        self.persistence = persistence
        self.state = state
    }
    static func open(persistence: any LocalLibraryPersistence) async throws -> LocalLibraryStore {
        let state = try await persistence.load()
        try validate(state)
        return LocalLibraryStore(persistence: persistence, state: state)
    }
    func snapshot() async -> LocalLibraryState {
        guard playbackCatalog != nil else { return state }
        await acquireWriter()
        defer { releaseWriter() }
        do {
            let full = try await materializedState()
            if backgroundPlaybackIDs == nil || fullCatalogJobs > 0 { installFullState(full) }
            return full
        }
        catch {
            // Keep the queue and bookmarks usable during a transient storage
            // failure. All write paths independently require a successful read.
            var recovery = state
            if let catalog = playbackCatalog {
                let byID = Dictionary(uniqueKeysWithValues: catalog.queued.values.map { ($0.id, $0) })
                recovery.tracks = catalog.order.compactMap { byID[$0] }
            }
            recovery.readOnlyReason = "曲库读取失败：" + error.localizedDescription
            return recovery
        }
    }

    private func materializedState() async throws -> LocalLibraryState {
        guard let catalog = playbackCatalog else { return state }
        var full = try await persistence.load()
        guard full.revision == state.revision, full.tracks.count == catalog.order.count,
              full.readOnlyReason == nil else { throw LocalLibraryError.conflict }
        if !zip(full.tracks, catalog.order).allSatisfy({ $0.0.id == $0.1 }) {
            let indices = Dictionary(uniqueKeysWithValues: full.tracks.indices.map { (full.tracks[$0].id, $0) })
            full.tracks = try catalog.order.map {
                guard let index = indices[$0] else { throw LocalLibraryError.conflict }
                return full.tracks[index]
            }
        }
        return full
    }

    func setBackgroundPlayback(_ background: Bool, retainingPlaybackIDs ids: Set<Int> = []) async {
        await acquireWriter()
        defer { releaseWriter() }
        backgroundPlaybackIDs = background ? ids : nil
        if background, fullCatalogJobs == 0 { compactIfNeeded(retaining: ids) }
    }

    // A scan or cloud write may cross a window transition and access several
    // complete snapshots. Restore the requested residency once the last job ends.
    func beginFullCatalogJob() { fullCatalogJobs += 1 }

    func endFullCatalogJob() async {
        fullCatalogJobs -= 1
        await releaseInactiveCatalog()
    }

    func releaseInactiveCatalog() async {
        await acquireWriter()
        defer { releaseWriter() }
        if fullCatalogJobs == 0, let ids = backgroundPlaybackIDs { compactIfNeeded(retaining: ids) }
    }

    private func compactIfNeeded(retaining retainedPlaybackIDs: Set<Int>) {
        guard playbackCatalog == nil, state.readOnlyReason == nil, state.tracks.count >= 64,
              let reader = persistence as? any LocalPlaybackTrackPersistence else { return }
        var queued: [Int64: LocalTrack] = [:]
        var order: [UUID] = []
        var activePlaybackIDs = Set<Int64>()
        order.reserveCapacity(state.tracks.count)
        activePlaybackIDs.reserveCapacity(state.tracks.count)
        for track in state.tracks {
            order.append(track.id)
            activePlaybackIDs.insert(track.playbackID)
            if retainedPlaybackIDs.contains(Int(track.playbackID)) {
                queued[track.playbackID] = track
            }
        }
        playbackCatalog = PlaybackCatalog(order: order, activePlaybackIDs: activePlaybackIDs, queued: queued, reader: reader)
        state.tracks = []
    }

    private func installFullState(_ full: LocalLibraryState) {
        state = full
        playbackCatalog = nil
    }

    private func activeTrack(_ playbackID: Int64) async throws -> LocalTrack? {
        guard let catalog = playbackCatalog else { return state.tracks.first { $0.playbackID == playbackID } }
        guard catalog.activePlaybackIDs.contains(playbackID) else { return nil }
        if let cached = catalog.queued[playbackID] { return cached }
        return try await catalog.reader.fetchPlaybackTrack(playbackID, revision: state.revision)
    }

    func playbackTrack(_ playbackID: Int64, includingRemoved: Bool = true) async throws -> LocalTrack? {
        let removed = includingRemoved ? state.userContent.removals.first { $0.track.playbackID == playbackID }?.track : nil
        guard let catalog = playbackCatalog else { return state.tracks.first { $0.playbackID == playbackID } ?? removed }
        if let cached = catalog.queued[playbackID] { return cached }
        guard catalog.activePlaybackIDs.contains(playbackID) else { return removed }
        // An uncached database read must see the same committed revision as
        // the store. Cached queue sources remain available during a write or
        // full-catalogue restoration.
        await acquireWriter()
        defer { releaseWriter() }
        if let active = try await activeTrack(playbackID) { return active }
        return includingRemoved ? state.userContent.removals.first { $0.track.playbackID == playbackID }?.track : nil
    }

    func playbackFolder(_ id: UUID) -> LocalLibraryFolder? { state.folders.first { $0.id == id } }

    // Acquire before taking the snapshot. Waiting on an already-built replacement
    // would overwrite a writer that committed while this actor was suspended.
    private func acquireWriter() async {
        if writing { await withCheckedContinuation { writers.append($0) } }
        else { writing = true }
    }
    private func releaseWriter() {
        if writers.isEmpty { writing = false }
        else { writers.removeFirst().resume() }
    }
    private func mutate<Result: Sendable>(_ body: (inout LocalLibraryState) throws -> Result) async throws -> Result {
        await acquireWriter()
        defer {
            if fullCatalogJobs == 0, let ids = backgroundPlaybackIDs { compactIfNeeded(retaining: ids) }
            releaseWriter()
        }
        if let reason = state.readOnlyReason { throw LocalLibraryError.recoveryRequired(reason) }
        let previous = try await materializedState()
        if playbackCatalog != nil { installFullState(previous) }
        var next = previous
        let result = try body(&next)
        guard next != previous else { return result }
        next.revision = previous.revision + 1
        try Self.validate(next)
        try await persistence.save(next, replacing: previous)
        installFullState(next)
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
        await acquireWriter()
        defer { releaseWriter() }
        if let reason = state.readOnlyReason { throw LocalLibraryError.recoveryRequired(reason) }
        guard played || skipped else { return }
        let live = state.tracks.firstIndex { $0.playbackID == id }
        var next = state
        var changedTrack: LocalTrack?
        let track: LocalTrack?
        if let live { track = state.tracks[live] }
        else { track = try await activeTrack(id) }
        if let track {
            var updated = track
            try update(&updated)
            if updated != track {
                if let live { next.tracks[live] = updated }
                changedTrack = updated
            }
        } else if let removed = state.userContent.removals.firstIndex(where: { $0.track.playbackID == id }) {
            var updated = state.userContent.removals[removed].track
            try update(&updated)
            next.userContent.removals[removed].track = updated
        } else {
            return
        }
        guard changedTrack != nil || next.userContent != state.userContent else { return }
        // Only playback counters and timestamps can change here. All IDs, paths and
        // relationships are from the previously validated state.
        next.revision += 1
        try await persistPlaybackChange(next, track: changedTrack)
        state = next
        if let changedTrack, playbackCatalog?.queued[id] != nil { playbackCatalog?.queued[id] = changedTrack }

        func update(_ track: inout LocalTrack) throws {
            if played {
                guard track.playCount < Int.max else { throw LocalLibraryError.invalidState }
                track.playCount += 1
                track.lastPlayedAt = date
            }
            if skipped {
                guard track.skipCount < Int.max else { throw LocalLibraryError.invalidState }
                track.skipCount += 1
            }
        }
    }
    private func persistPlaybackChange(_ next: LocalLibraryState, track: LocalTrack?) async throws {
        if let indexed = persistence as? any LocalPlaybackTrackPersistence {
            let content = state.userContent == next.userContent ? nil : next.userContent
            try await indexed.savePlaybackChange(track: track, userContent: content,
                                                 replacingRevision: state.revision, schemaVersion: state.schemaVersion)
        } else {
            try await persistence.save(next, replacing: state)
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
