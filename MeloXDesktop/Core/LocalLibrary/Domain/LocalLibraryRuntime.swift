#if os(macOS) && canImport(TagLibSwift)
import Foundation

/// One store per app process. Old records are read for migration, never dual-written.
actor LocalLibraryRuntime {
    static let shared = LocalLibraryRuntime()
    nonisolated let legacyRoot: URL
    private var startup: Task<(LocalLibraryStore, LocalLibraryScanner), Error>?
    private var backgroundPlayback = false
    private var retainedPlaybackIDs = Set<Int>()
    private var authorizations: [UUID: LocalLibraryFolder] = [:]
    private var blockedFolders = Set<UUID>()
    private var recordedEvents = Set<String>()
    private var pendingEvents: [LocalPlaybackEvent] = []
    private var recording = false
    private var processingKeys = Set<String>()
    private var retryTask: Task<Void, Never>?
    private(set) var statisticsIssue: String?
    private let injectedOpen: (@Sendable () async throws -> (LocalLibraryStore, LocalLibraryScanner))?

    init(root: URL? = nil, opening: (@Sendable () async throws -> (LocalLibraryStore, LocalLibraryScanner))? = nil) {
        injectedOpen = opening
        #if DEBUG
        let override = ProcessInfo.processInfo.environment["MELOX_LOCAL_LIBRARY_ROOT"].map { URL(fileURLWithPath: $0) }
        #else
        let override: URL? = nil
        #endif
        legacyRoot = root ?? override ?? URL.applicationSupportDirectory.appending(path: "LocalMusic")
    }
    func open() async throws -> (LocalLibraryStore, LocalLibraryScanner) {
        if let injectedOpen { return try await injectedOpen() }
        if startup == nil {
            let root = legacyRoot, authorizations = self.authorizations
            startup = Task {
                let directory = root.appending(path: ".library")
                let store = try await LocalLibraryDatabase.open(at: directory)
                if await store.snapshot().readOnlyReason == nil {
                _ = try await LocalLibraryLegacyMigration.migrate(from: root, into: store,
                    backupDirectory: directory.appending(path: "MigrationBackups"), authorizedFolders: authorizations, needsAuthorization: { id in await self.needsAuthorization(id) })
                await LocalLibraryTrashService.recover(store: store)
                }
                if backgroundPlayback { await store.setBackgroundPlayback(true, retainingPlaybackIDs: retainedPlaybackIDs) }
                return (store, LocalLibraryScanner(store: store, reader: TagLibMetadataReader(), artworkDirectory: directory.appending(path: "Artwork")))
            }
        }
        do { return try await startup!.value }
        catch {
            if case LocalLibraryError.reauthorizationRequired(let id) = error { blockedFolders.insert(id) }
            startup = nil
            throw error
        }
    }
    func setBackgroundPlayback(_ background: Bool, retainingPlaybackIDs ids: Set<Int> = []) async {
        backgroundPlayback = background
        retainedPlaybackIDs = ids
        guard let startup, let (store, _) = try? await startup.value, backgroundPlayback == background else { return }
        await store.setBackgroundPlayback(background, retainingPlaybackIDs: retainedPlaybackIDs)
    }
    private func needsAuthorization(_ id: UUID) { blockedFolders.insert(id) }
    func addFolder(_ url: URL) async throws -> LocalLibraryFolder {
        if let id = blockedFolders.sorted(by: { $0.uuidString < $1.uuidString }).first {
            authorizations[id] = LocalLibraryFolder(id: id, fileURL: url, bookmarkData: try LocalLibraryFolderAccess.bookmark(url))
            startup = nil; blockedFolders.remove(id)
        }
        let (_, scanner) = try await open()
        return try await scanner.addFolder(url)
    }
    func track(_ playbackID: Int) async throws -> LocalTrack? {
        let (store, _) = try await open()
        return try await store.playbackTrack(Int64(playbackID))
    }
    struct SourceInfo: Sendable {
        var url: URL
        var bitrate: Int?
        var access: LocalLibraryFolderAccess
    }
    func sourceInfo(_ playbackID: Int) async throws -> SourceInfo? {
        guard let track = try await track(playbackID) else { return nil }
        guard track.availability == .available else { throw LocalLibraryError.missingPermission }
        let (store, _) = try await open()
        guard let folder = await store.playbackFolder(track.folderID) else { throw LocalLibraryError.invalidState }
        let access = try LocalLibraryFolderAccess.resolve(folder)
        let url = access.url.appending(path: track.relativePath).resolvingSymlinksInPath().standardizedFileURL
        guard LocalLibraryFiles.contains(url, in: access.url) else { throw LocalLibraryError.outsideFolder }
        if let expected = track.fingerprint.identity, let actual = try LocalLibraryFiles.fingerprint(url).identity, expected != actual {
            throw LocalLibraryError.fileChanged
        }
        return SourceInfo(url: url, bitrate: track.bitrate, access: access)
    }
    func authorizeWriting(folderID: UUID, url: URL) async throws {
        let (store, _) = try await open()
        guard var folder = await store.snapshot().folders.first(where: { $0.id == folderID }),
              folder.fileURL.resolvingSymlinksInPath().standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw LocalLibraryError.outsideFolder
        }
        let access = LocalLibraryFolderAccess(url)
        defer { withExtendedLifetime(access) {} }
        folder.bookmarkData = try LocalLibraryFolderAccess.bookmark(url, readOnly: false)
        folder.isReadOnly = false
        try await store.register(folder)
    }
    func record(_ events: [LocalPlaybackEvent]) async {
        for event in events where !recordedEvents.contains(event.key) && !processingKeys.contains(event.key) && !pendingEvents.contains(where: { $0.key == event.key }) {
            pendingEvents.append(event)
        }
        guard !recording else { return }
        recording = true
        defer { recording = false }
        // Each pending event gets one attempt per pass. A failing event must not
        // block unrelated tracks, and persistent storage failures must not spin.
        var failures: [LocalPlaybackEvent] = []
        let batch = pendingEvents
        processingKeys = Set(batch.map(\.key))
        pendingEvents.removeAll()
        for event in batch {
            do {
                let (store, _) = try await open()
                try await store.recordPlayback(event.playbackID, played: event.kind == .played, skipped: event.kind == .skipped, at: event.date)
                recordedEvents.insert(event.key)
            } catch {
                failures.append(event)
                statisticsIssue = "播放统计暂未保存（\(error.localizedDescription)），保留待重试。"
            }
        }
        processingKeys.removeAll()
        pendingEvents.insert(contentsOf: failures, at: 0)
        if pendingEvents.isEmpty { statisticsIssue = nil; retryTask?.cancel(); retryTask = nil }
        else if retryTask == nil {
            retryTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await self?.retryStatistics()
            }
        }
    }
    func retryStatistics() async {
        retryTask?.cancel(); retryTask = nil
        await record([])
    }
}

#endif
