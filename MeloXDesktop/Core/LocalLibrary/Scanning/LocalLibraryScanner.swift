import Foundation

nonisolated struct LocalLibraryScanProgress: Sendable {
    let completed: Int
    let total: Int
    let fileName: String
}
nonisolated struct LocalLibraryScanReport: Sendable {
    var discovered = 0
    var updated = 0
    var unchanged = 0
    var issues: [LocalLibraryIssue] = []
    var cancelled = false
    var offline = false
}

actor LocalLibraryScanner {
    private let store: LocalLibraryStore
    private let reader: any LocalMetadataReading
    private let artwork: LocalLibraryArtworkCache
    private var active = Set<UUID>()
    static let metadataVersion = 2

    init(store: LocalLibraryStore, reader: any LocalMetadataReading, artworkDirectory: URL) {
        self.store = store; self.reader = reader
        self.artwork = LocalLibraryArtworkCache(directory: artworkDirectory)
    }
    func addFolder(_ url: URL, kind: LocalFolderKind = .referenced) async throws -> LocalLibraryFolder {
        let access = LocalLibraryFolderAccess(url)
        defer { withExtendedLifetime(access) {} }
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        let existing = await store.snapshot().folders.first { $0.fileURL.resolvingSymlinksInPath().standardizedFileURL == canonical }
        let readOnly = existing?.isReadOnly ?? true
        let bookmark = kind == .managed ? nil : try LocalLibraryFolderAccess.bookmark(url, readOnly: readOnly)
        let folder = LocalLibraryFolder(id: existing?.id ?? UUID(), fileURL: canonical, bookmarkData: bookmark, kind: kind, isReadOnly: readOnly)
        try await store.register(folder)
        return folder
    }
    /// Roots are scanned serially; each root's changed files are read concurrently with a fixed limit.
    func scanAll(concurrency: Int = 4,
                 progress: (@Sendable (LocalLibraryScanProgress) async -> Void)? = nil) async throws -> [LocalLibraryScanReport] {
        await store.beginFullCatalogJob()
        do {
            let reports = try await scanFolders(concurrency: concurrency, progress: progress)
            await store.endFullCatalogJob()
            return reports
        } catch {
            await store.endFullCatalogJob()
            throw error
        }
    }
    private func scanFolders(concurrency: Int, progress: (@Sendable (LocalLibraryScanProgress) async -> Void)?) async throws -> [LocalLibraryScanReport] {
        var reports: [LocalLibraryScanReport] = []
        for folder in await store.snapshot().folders {
            try Task.checkCancellation()
            reports.append(try await scan(folder.id, concurrency: concurrency, progress: progress))
        }
        if !Task.isCancelled, active.isEmpty {
            let state = await store.snapshot()
            _ = try? artwork.collectGarbage(state: state)
        }
        return reports
    }
    func scan(_ folderID: UUID, concurrency: Int = 4, force: Bool = false,
              progress: (@Sendable (LocalLibraryScanProgress) async -> Void)? = nil) async throws -> LocalLibraryScanReport {
        guard active.insert(folderID).inserted else { throw LocalLibraryError.scanAlreadyRunning }
        defer { active.remove(folderID) }
        await LocalLibraryTrashService.recover(store: store)
        let state = await store.snapshot()
        guard let folder = state.folders.first(where: { $0.id == folderID }) else { throw LocalLibraryError.invalidState }
        var report = LocalLibraryScanReport()
        let access: LocalLibraryFolderAccess
        let enumeration: LocalEnumeration
        do { access = try LocalLibraryFolderAccess.resolve(folder) }
        catch {
            report.offline = true
            report.issues = [LocalLibraryIssue(path: folder.fileURL.path, message: error.localizedDescription)]
            try await store.finishScan(folderID: folderID, seen: [], complete: false, offline: true, issues: report.issues)
            return report
        }
        defer { withExtendedLifetime(access) {} }
        if access.bookmarkWasStale || access.url.standardizedFileURL != folder.fileURL.standardizedFileURL {
            var updated = folder
            updated.fileURL = access.url
            if folder.kind == .referenced { updated.bookmarkData = try LocalLibraryFolderAccess.bookmark(access.url, readOnly: folder.isReadOnly) }
            try await store.register(updated)
        }
        do {
            let task = Task.detached(priority: .utility) { try LocalLibraryFiles.enumerate(access.url) }
            enumeration = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
        catch is CancellationError { report.cancelled = true; return report }
        catch {
            report.offline = true
            report.issues = [LocalLibraryIssue(path: folder.fileURL.path, message: error.localizedDescription)]
            try await store.finishScan(folderID: folderID, seen: [], complete: false, offline: true, issues: report.issues)
            return report
        }
        report.discovered = enumeration.candidates.count
        report.issues = enumeration.issues
        let existing = state.tracks.filter { $0.folderID == folderID }
        let byPath = Dictionary(existing.map { ($0.relativePath, $0) }, uniquingKeysWith: { a, _ in a })
        let byIdentity = Dictionary(grouping: existing.filter { $0.fingerprint.identity != nil }, by: { $0.fingerprint.identity! })
        let paths = Set(enumeration.candidates.map(\.relativePath))
        let exclusions = LocalLibraryExclusions(state.userContent.removals)
        let ownedElsewhere = Set(state.tracks.filter { $0.folderID != folderID }.map { $0.fileURL.standardizedFileURL.path })
        var usedIDs = Set(state.tracks.map(\.playbackID) + state.userContent.removals.map { $0.track.playbackID })
        let baseline = Set(existing.map(\.id))
        // A stat/sidecar failure is still evidence that this path exists.
        let failedPaths = Set(enumeration.issues.map(\.path))
        var seen = Set(existing.filter { failedPaths.contains($0.fileURL.path) }.map(\.id))
        var pending: [(LocalFileCandidate, LocalTrack)] = []
        for file in enumeration.candidates {
            try Task.checkCancellation()
            if exclusions.contains(path: file.url.path, fingerprint: file.fingerprint) {
                report.unchanged += 1; continue
            }
            if ownedElsewhere.contains(file.url.path) { report.unchanged += 1; continue }
            let moved: LocalTrack?
            if let identity = file.fingerprint.identity, let matches = byIdentity[identity], matches.count == 1,
               matches[0].fingerprint == file.fingerprint, !paths.contains(matches[0].relativePath), !seen.contains(matches[0].id) { moved = matches[0] }
            else { moved = nil }
            let atPath = byPath[file.relativePath]
            let replaced = atPath?.fingerprint.identity != nil && file.fingerprint.identity != nil && atPath?.fingerprint.identity != file.fingerprint.identity
            let old = replaced ? nil : (atPath ?? moved)
            if let old, state.userContent.pendingTrash.contains(old.id) { seen.insert(old.id); report.unchanged += 1; continue }
            var playbackID = old?.playbackID ?? Int64.random(in: LocalLibraryStore.playbackIDs)
            if old == nil {
                while usedIDs.contains(playbackID) { playbackID = Int64.random(in: LocalLibraryStore.playbackIDs) }
                usedIDs.insert(playbackID)
            }
            if let old { seen.insert(old.id) }
            // Bookmark URLs and persisted URLs can spell ';' differently. Compare canonical paths,
            // not URL encoding, when deciding whether the same file needs a tag read.
            if !force, let old, old.fingerprint == file.fingerprint, old.sidecarFingerprint == file.sidecarFingerprint,
               old.relativePath == file.relativePath, old.fileURL.standardizedFileURL.path == file.url.path, old.metadataVersion == Self.metadataVersion {
                report.unchanged += 1; continue
            }
            let placeholder = LocalAudioMetadata(title: file.url.deletingPathExtension().lastPathComponent,
                duration: 0, format: file.url.pathExtension.uppercased(), containerFormat: file.url.pathExtension.uppercased(), isPlayable: false)
            let base = old ?? LocalTrack(id: UUID(), playbackID: playbackID, folderID: folderID,
                relativePath: file.relativePath, fileURL: file.url, fingerprint: file.fingerprint,
                metadata: placeholder, dateAdded: Date())
            pending.append((file, base))
        }
        let reader = self.reader
        let artwork = self.artwork
        let local = (try? access.url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) ?? true
        let limit = min(max(concurrency, 1), local ? 8 : 2)
        var completed = report.unchanged
        var lastProgress = Date.distantPast
        var batch: [LocalTrack] = []
        var lastCommit = Date()
        do {
            try await withThrowingTaskGroup(of: ReadResult.self) { group in
                var next = 0
                func enqueue(_ index: Int) {
                    let (file, base) = pending[index]
                    group.addTask { await Self.read(file, base: base, reader: reader, artwork: artwork) }
                }
                for index in 0..<min(limit, pending.count) { enqueue(index); next += 1 }
                while let result = try await group.next() {
                    try Task.checkCancellation()
                    completed += 1
                    switch result {
                    case .track(let track): batch.append(track); seen.insert(track.id)
                    case .issue(let issue): report.issues.append(issue)
                    }
                    if batch.count >= 512 || (!batch.isEmpty && Date().timeIntervalSince(lastCommit) >= 1) {
                        try await store.apply(batch, folderID: folderID)
                        report.updated += batch.count; batch.removeAll(keepingCapacity: true); lastCommit = Date()
                    }
                    if Date().timeIntervalSince(lastProgress) >= 0.5 {
                        await progress?(LocalLibraryScanProgress(completed: completed, total: report.discovered, fileName: "正在读取标签"))
                        lastProgress = Date()
                    }
                    if next < pending.count { enqueue(next); next += 1 }
                }
                if !batch.isEmpty { try await store.apply(batch, folderID: folderID); report.updated += batch.count; batch.removeAll() }
            }
        } catch is CancellationError { report.cancelled = true }
        catch {
            // A failed database commit must not be converted into a successful scan.
            try? await store.finishScan(folderID: folderID, seen: seen, complete: false, offline: false,
                issues: report.issues + [LocalLibraryIssue(path: folder.fileURL.path, message: error.localizedDescription)])
            throw error
        }
        try await store.finishScan(folderID: folderID, seen: seen, complete: !report.cancelled && enumeration.complete,
                                   offline: false, issues: report.issues, baseline: baseline)
        await progress?(LocalLibraryScanProgress(completed: completed, total: report.discovered, fileName: report.cancelled ? "扫描已取消" : "扫描完成"))
        return report
    }
    private enum ReadResult: Sendable { case track(LocalTrack), issue(LocalLibraryIssue) }
    private nonisolated static func read(_ file: LocalFileCandidate, base: LocalTrack,
        reader: any LocalMetadataReading, artwork: LocalLibraryArtworkCache) async -> ReadResult {
        do {
            try Task.checkCancellation()
            let read = try await reader.read(file.url)
            try Task.checkCancellation()
            guard try LocalLibraryFiles.fingerprint(file.url) == file.fingerprint else { throw LocalLibraryError.fileChanged }
            var track = base
            track.fileURL = file.url; track.relativePath = file.relativePath; track.fingerprint = file.fingerprint
            track.metadata = read.metadata; track.metadataVersion = metadataVersion; track.availability = .available
            track.sidecarFingerprint = file.sidecarFingerprint
            var cover: LocalLibraryArtwork?
            if let data = read.embeddedArtwork { cover = try? artwork.save(data) }
            if cover == nil, let url = file.sidecarURL {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                if (values.fileSize ?? Int.max) <= 32_000_000 { cover = try artwork.save(Data(contentsOf: url)) }
            }
            track.artworkHash = cover?.hash; track.artworkURL = cover?.thumbnailURL
            return .track(track)
        } catch { return .issue(LocalLibraryIssue(path: file.url.path, message: error.localizedDescription)) }
    }
}
