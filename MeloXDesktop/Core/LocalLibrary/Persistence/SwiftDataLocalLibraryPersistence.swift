import Foundation
import SwiftData

@ModelActor
actor SwiftDataLocalLibraryPersistence: LocalLibraryPersistence {
    func load() async throws -> LocalLibraryState {
        var state = LocalLibraryState()
        var problems: [String] = []
        func decode<T: Decodable>(_ type: T.Type, _ data: Data, fallback: T, name: String) -> T {
            do { return try JSONDecoder().decode(type, from: data) }
            catch { problems.append(name + "：" + error.localizedDescription); return fallback }
        }
        let header = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV1.LibraryInfo>()).first
        if let header {
            guard (1...3).contains(header.schemaVersion) else { throw LocalLibraryError.futureSchema }
            state.revision = header.revision
            state.issues = decode([LocalLibraryIssue].self, header.issueData, fallback: [], name: "扫描记录")
            state.completedMigrations = decode([String].self, header.migrationData, fallback: [], name: "迁移记录")
        }
        for record in try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV1.FolderRecord>()) {
            do { state.folders.append(try record.snapshot()) }
            catch { problems.append("文件夹 \(record.id)：" + error.localizedDescription) }
        }
        var ids = Set<UUID>(), playbackIDs = Set<Int64>(), paths = Set<String>()
        let records = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV1.TrackRecord>())
        for record in records {
            do {
                let track = try record.snapshot()
                var check = LocalLibraryState(); check.folders = state.folders; check.tracks = [track]
                try LocalLibraryStore.validate(check)
                guard ids.insert(track.id).inserted, playbackIDs.insert(track.playbackID).inserted,
                      paths.insert(track.fileURL.standardizedFileURL.path).inserted else { throw LocalLibraryError.invalidState }
                state.tracks.append(track)
            } catch { problems.append("曲目 \(record.id)：" + error.localizedDescription) }
        }
        state.tracks.sort { $0.playbackID < $1.playbackID }
        for record in try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV2.SmartPlaylistRecord>()) {
            do {
                let playlist = try JSONDecoder().decode(LocalSmartPlaylist.self, from: record.data)
                guard playlist.isValid else { throw LocalLibraryError.invalidState }
                state.smartPlaylists.append(playlist)
            } catch { problems.append("智能歌单 \(record.id)：" + error.localizedDescription) }
        }
        if let content = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV3.UserContentRecord>()).first {
            state.userContent = decode(LocalLibraryUserContent.self, content.data, fallback: .init(), name: "收藏与本地歌单")
        }
        if (try? LocalLibraryStore.validate(state)) == nil {
            problems.append("收藏或歌单关联中有无效记录")
            // Only sanitize the read-only projection; none of these changes are
            // persisted. Keep the original database available for repair/export.
            let trackIDs = Set(state.tracks.map(\.id)), folderIDs = Set(state.folders.map(\.id))
            state.userContent.playlists = state.userContent.playlists.filter(\.isValid).map { playlist in
                var copy = playlist; copy.trackIDs.removeAll { !trackIDs.contains($0) }; return copy
            }
            state.userContent.favorites = state.userContent.favorites.filter { !$0.key.isEmpty }
            state.userContent.pendingTrash.formIntersection(trackIDs)
            state.userContent.removals.removeAll { trackIDs.contains($0.id) || !folderIDs.contains($0.track.folderID) }
        }
        try LocalLibraryStore.validate(state)
        if !problems.isEmpty {
            state.readOnlyReason = "曲库以只读恢复模式打开，\(problems.count) 项记录需要修复；原始数据库保持不变。\n" + problems.joined(separator: "\n")
        }
        return state
    }
    func save(_ state: LocalLibraryState) async throws {
        try LocalLibraryStore.validate(state)
        try persist(state, previous: nil)
    }
    // The store has already validated this state while holding its writer gate.
    func save(_ state: LocalLibraryState, replacing previous: LocalLibraryState) async throws {
        try persist(state, previous: previous)
    }
    private func persist(_ state: LocalLibraryState, previous: LocalLibraryState?) throws {
        if let reason = state.readOnlyReason { throw LocalLibraryError.recoveryRequired(reason) }
        do {
            try modelContext.transaction {
                let oldTracks = Dictionary((previous?.tracks ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let wanted = Set(state.tracks.map(\.id))
                let changes = state.tracks.filter { oldTracks[$0.id] != $0 }
                let changedIDs = changes.map(\.id)
                let deletedIDs = Set(oldTracks.keys).subtracting(wanted)
                let affected = Array(Set(changedIDs).union(deletedIDs))
                let records = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV1.TrackRecord>(
                    predicate: previous == nil ? nil : #Predicate { affected.contains($0.id) }))
                let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                for record in records where !wanted.contains(record.id) { modelContext.delete(record) }
                for track in changes {
                    if let record = byID[track.id] { record.apply(track) }
                    else { modelContext.insert(LocalLibrarySchemaV1.TrackRecord(track)) }
                }
                let oldFolders = Dictionary((previous?.folders ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                let wantedFolders = Set(state.folders.map(\.id))
                let folderChanges = state.folders.filter { oldFolders[$0.id] != $0 }
                let folderIDs = Array(Set(folderChanges.map(\.id)).union(Set(oldFolders.keys).subtracting(wantedFolders)))
                let folders = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV1.FolderRecord>(
                    predicate: previous == nil ? nil : #Predicate { folderIDs.contains($0.id) }))
                let byFolderID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                for record in folders where !wantedFolders.contains(record.id) { modelContext.delete(record) }
                for folder in folderChanges {
                    if let record = byFolderID[folder.id] { record.apply(folder) }
                    else { modelContext.insert(LocalLibrarySchemaV1.FolderRecord(folder)) }
                }
                let info = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV1.LibraryInfo>()).first ?? LocalLibrarySchemaV1.LibraryInfo()
                if info.modelContext == nil { modelContext.insert(info) }
                info.revision = state.revision
                info.schemaVersion = state.schemaVersion
                if previous?.issues != state.issues { info.issueData = try JSONEncoder().encode(state.issues) }
                if previous?.completedMigrations != state.completedMigrations { info.migrationData = try JSONEncoder().encode(state.completedMigrations) }
                if previous?.smartPlaylists != state.smartPlaylists {
                    let playlists = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV2.SmartPlaylistRecord>())
                    let byID = Dictionary(playlists.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                    let wanted = Set(state.smartPlaylists.map(\.id))
                    for record in playlists where !wanted.contains(record.id) { modelContext.delete(record) }
                    for playlist in state.smartPlaylists {
                        let data = try JSONEncoder().encode(playlist)
                        if let record = byID[playlist.id] { if record.data != data { record.data = data } }
                        else { modelContext.insert(try LocalLibrarySchemaV2.SmartPlaylistRecord(playlist)) }
                    }
                }
                if previous?.userContent != state.userContent {
                    if let content = try modelContext.fetch(FetchDescriptor<LocalLibrarySchemaV3.UserContentRecord>()).first {
                        content.data = try JSONEncoder().encode(state.userContent)
                    } else { modelContext.insert(try LocalLibrarySchemaV3.UserContentRecord(state.userContent)) }
                }
                try modelContext.save()
            }
        } catch { modelContext.rollback(); throw error }
    }
}

nonisolated enum LocalLibraryDatabase {
    static func open(at directory: URL) async throws -> LocalLibraryStore {
        let persistence = try await Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let schema = Schema(versionedSchema: LocalLibrarySchemaV3.self)
            let configuration = ModelConfiguration("MeloXLocalLibrary", schema: schema,
                url: directory.appending(path: "Library.store"), cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, migrationPlan: LocalLibraryMigrationPlan.self, configurations: [configuration])
            return SwiftDataLocalLibraryPersistence(modelContainer: container)
        }.value
        return try await LocalLibraryStore.open(persistence: persistence)
    }
}
