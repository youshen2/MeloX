import Foundation
import Observation
import AppKit

@MainActor @Observable
final class DesktopLibraryModel {
    enum LoadState { case loading, ready, failed }
    private(set) var loadState = LoadState.loading
    private(set) var loadFailure: String?
    private(set) var statisticsIssue: String?
    private(set) var generation = 0
    private(set) var snapshot = LocalLibraryState()
    private(set) var busy = false
    private(set) var activity = ""
    private(set) var now = Date()
    var error: String?
    var notice: String?
    private var store: LocalLibraryStore?
    private var scanner: LocalLibraryScanner?
    private var scanTask: Task<Void, Never>?
    var isScanning: Bool { scanTask != nil }

    func load() async {
        loadState = .loading; loadFailure = nil
        do {
            (store, scanner) = try await LocalLibraryRuntime.shared.open()
            loadState = .ready
            await reload()
            if snapshot.tracks.contains(where: { $0.metadataVersion == 0 }) { scan() }
        } catch { loadState = .failed; loadFailure = error.localizedDescription }
    }
    func reload() async {
        guard let store else { return }
        statisticsIssue = await LocalLibraryRuntime.shared.statisticsIssue
        let state = await store.snapshot()
        if state.revision != snapshot.revision || snapshot.folders.isEmpty || state.readOnlyReason != snapshot.readOnlyReason { snapshot = state; generation += 1 }
        if Date().timeIntervalSince(now) >= 60 { now = Date() }
    }
    func addFolder(_ url: URL) async {
        guard !busy else { return }
        do {
            _ = try await LocalLibraryRuntime.shared.addFolder(url)
            (store, scanner) = try await LocalLibraryRuntime.shared.open()
            loadState = .ready; loadFailure = nil
            await reload()
            scan()
        } catch { self.error = error.localizedDescription }
    }
    func importAudio(_ urls: [URL]) async {
        guard !busy, let scanner else { return }
        busy = true
        activity = "正在导入音乐…"
        do {
            let root = LocalLibraryRuntime.shared.legacyRoot
            _ = try await scanner.addFolder(root, kind: .managed)
            for url in urls { try await LocalMusicLibrary.shared.importFile(url) }
        } catch { self.error = error.localizedDescription }
        busy = false
        scan()
    }
    func scan() {
        guard !busy, let scanner else { return }
        busy = true
        activity = "正在检查音乐文件…"
        scanTask = Task {
            defer { busy = false; activity = ""; scanTask = nil }
            do {
                _ = try await scanner.scanAll { progress in
                    await MainActor.run { self.activity = "已检查 \(progress.completed) / \(progress.total) 首" }
                    await self.reload()
                }
            } catch is CancellationError { }
            catch { self.error = error.localizedDescription }
            await reload()
        }
    }
    func cancelScan() { scanTask?.cancel() }
    func save(_ playlist: LocalSmartPlaylist) async -> Bool {
        guard let store else { error = "曲库尚未就绪，请重试。"; return false }
        do { try await store.savePlaylist(playlist); await reload(); return true }
        catch { self.error = error.localizedDescription; return false }
    }
    func deletePlaylist(_ id: UUID) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do { try await store.removePlaylist(id); await reload() }
        catch { self.error = error.localizedDescription }
    }
    func rate(_ rating: Int, ids: Set<UUID>) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do { try await store.setRating(rating, tracks: ids); await reload() }
        catch { self.error = error.localizedDescription }
    }
    func favorite(_ selection: DesktopLibrarySelection) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do {
            let enabled = !selection.favoriteKeys.isSubset(of: snapshot.userContent.favorites)
            try await store.setFavorite(selection.favoriteKeys, enabled: enabled)
            await reload()
            notice = enabled ? "已收藏\(selection.objectName)" : "已取消收藏\(selection.objectName)"
        } catch { self.error = error.localizedDescription }
    }
    func saveManual(_ playlist: LocalPlaylist) async -> Bool {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return false }
        do {
            if snapshot.userContent.playlists.contains(where: { $0.id != playlist.id && LocalLibraryBrowse.normalized($0.name) == LocalLibraryBrowse.normalized(playlist.name) }) {
                error = "已有同名本地歌单，请换一个名称。"; return false
            }
            try await store.saveManualPlaylist(playlist); await reload(); return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func add(_ tracks: [LocalTrack], to playlist: LocalPlaylist) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do {
            let added = try await store.addToPlaylist(playlist.id, tracks: tracks.map(\.id))
            await reload()
            notice = "已向“\(playlist.name)”添加 \(added) 首，\(tracks.count - added) 首已存在"
        } catch { self.error = error.localizedDescription }
    }
    func removeFromManual(_ ids: Set<UUID>, playlist: LocalPlaylist) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do { try await store.removeFromPlaylist(playlist.id, tracks: ids); await reload() }
        catch { self.error = error.localizedDescription }
    }
    func deleteManual(_ id: UUID) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do { try await store.removeManualPlaylist(id); await reload() }
        catch { self.error = error.localizedDescription }
    }
    func restore(_ ids: Set<UUID>) async {
        guard let store else { error = "曲库尚未就绪，请重试打开曲库。"; return }
        do { try await store.restoreRemoved(ids); await reload() }
        catch { self.error = error.localizedDescription }
    }
    func remove(_ selection: DesktopLibrarySelection, trash: Bool) async -> Bool {
        guard !busy, let store else { error = "请等待当前曲库操作完成。"; return false }
        busy = true
        activity = "正在移除 \(selection.tracks.count) 首歌曲…"
        defer { busy = false; activity = "" }
        do {
            if trash {
                let folderIDs = Set(selection.tracks.map(\.folderID))
                for folder in snapshot.folders where folderIDs.contains(folder.id) && folder.kind == .referenced && folder.isReadOnly {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
                    panel.directoryURL = folder.fileURL
                    panel.message = "要移到废纸篓，请选择音乐文件夹“\(folder.fileURL.lastPathComponent)”以允许修改其中的文件。"
                    panel.prompt = "允许访问此文件夹"
                    let response = await withCheckedContinuation { continuation in panel.begin { continuation.resume(returning: $0) } }
                    guard response == .OK, let url = panel.url else { return false }
                    try await LocalLibraryRuntime.shared.authorizeWriting(folderID: folder.id, url: url)
                }
                let result = await LocalLibraryTrashService.run(store: store, ids: selection.tracks.map(\.id), driver: LocalLibrarySystemTrash())
                await reload()
                notice = "已将 \(result.removed) 首歌曲移到废纸篓"
                if !result.failures.isEmpty { error = "已完成 \(result.removed) 首，其余文件保留：\n" + result.failures.joined(separator: "\n") }
                return result.removed > 0
            }
            try await store.removeFromLibrary(selection.ids)
            await reload()
            notice = "已从曲库移除 \(selection.tracks.count) 首，原文件保留"
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func reveal(_ selection: DesktopLibrarySelection) {
        do {
            let accesses = try selection.tracks.map { track -> (LocalLibraryFolderAccess, URL) in
                guard let folder = snapshot.folders.first(where: { $0.id == track.folderID }) else { throw LocalLibraryError.invalidState }
                let access = try LocalLibraryFolderAccess.resolve(folder)
                return (access, access.url.appending(path: track.relativePath))
            }
            NSWorkspace.shared.activateFileViewerSelecting(accesses.map(\.1))
            withExtendedLifetime(accesses) {}
        } catch { self.error = error.localizedDescription }
    }
}
