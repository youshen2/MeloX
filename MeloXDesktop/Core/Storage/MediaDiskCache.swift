import CryptoKit
import Foundation

nonisolated enum MediaCacheKind: String, CaseIterable {
    case images, audio

    var defaultMB: Int { self == .images ? 500 : 5_000 }
    var optionsMB: [Int] {
        self == .images ? [100, 250, 500, 1_000, 2_000, 5_000, 0]
                        : [500, 1_000, 2_000, 5_000, 10_000, 20_000, 50_000, 0]
    }
    var preference: String { "desktop.cache.\(rawValue).limitMB" }
    var limitMB: Int { UserDefaults.standard.object(forKey: preference) as? Int ?? defaultMB }
    var cache: MediaDiskCache { self == .images ? .images : .audio }
}

// A link keeps the current track seekable even if its cache entry is evicted.
nonisolated final class CachedTrack: Sendable {
    let url: URL
    init(_ url: URL) { self.url = url }
    deinit { try? FileManager.default.removeItem(at: url) }
}

actor MediaDiskCache {
    static let images = MediaDiskCache(.images)
    static let audio = MediaDiskCache(.audio)

    struct Entry: Sendable {
        let url: URL
        let generation: Int
        let limit: Int64
    }

    private struct File {
        let size: Int64
        var lastUse: Date
    }

    private let directory: URL
    private let manager = FileManager.default
    private var files: [URL: File] = [:]
    private var indexed = false
    private var generation = 0
    private var limit: Int64
    private var total: Int64 = 0

    init(_ kind: MediaCacheKind, root: URL = URL.cachesDirectory.appending(path: "MeloX")) {
        directory = root.appending(path: kind.rawValue, directoryHint: .isDirectory)
        limit = Int64(kind.limitMB) * 1_000_000
    }

    private func indexIfNeeded() throws {
        guard !indexed else { return }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            if url.lastPathComponent.hasPrefix(".") {
                // Incomplete writes and playback links left behind by a crash.
                if url.lastPathComponent.hasPrefix(".stream-"),
                   (values.contentModificationDate ?? .distantPast).timeIntervalSinceNow < -86400 {
                    try? manager.removeItem(at: url)
                }
                continue
            }
            let size = Int64(values.fileSize ?? 0)
            // Enumeration can return a URL with a different base (e.g. /var vs /private/var).
            let key = directory.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            files[key] = File(size: size, lastUse: values.contentModificationDate ?? .distantPast)
            total += size
        }
        indexed = true
        try trim()
    }

    func usage() -> Int64 {
        try? indexIfNeeded()
        return total
    }

    func setLimit(_ bytes: Int64) throws {
        limit = bytes
        try indexIfNeeded()
        try trim()
    }

    func clear() throws {
        generation += 1
        try indexIfNeeded()
        for url in Array(files.keys) { try remove(url) }
    }

    private func trim() throws {
        guard limit > 0, total > limit else { return }
        for (url, _) in files.sorted(by: { $0.value.lastUse < $1.value.lastUse }) {
            try remove(url)
            if total <= limit { break }
        }
    }

    private func remove(_ url: URL) throws {
        do { try manager.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile { }
        total -= files.removeValue(forKey: url)?.size ?? 0
    }

    func entry(for key: String, extension suffix: String) -> Entry? {
        do { try indexIfNeeded() } catch { return nil }
        // URLs can exceed NAME_MAX and contain private query parameters.
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = directory.appendingPathComponent(name + "." + suffix, isDirectory: false)
        return Entry(url: url, generation: generation, limit: limit)
    }

    private func touch(_ entry: Entry) -> Bool {
        guard generation == entry.generation, files[entry.url] != nil else { return false }
        let now = Date()
        files[entry.url]?.lastUse = now
        try? manager.setAttributes([.modificationDate: now], ofItemAtPath: entry.url.path)
        return true
    }

    func read(_ entry: Entry) -> Data? {
        guard touch(entry) else { return nil }
        return try? Data(contentsOf: entry.url)
    }

    func track(_ entry: Entry) -> CachedTrack? {
        guard touch(entry) else { return nil }
        let link = directory.appendingPathComponent(".stream-\(UUID())").appendingPathExtension(entry.url.pathExtension)
        do {
            try manager.linkItem(at: entry.url, to: link)
            return CachedTrack(link)
        } catch { return nil }
    }

    func discard(_ entry: Entry) {
        if generation == entry.generation { try? remove(entry.url) }
    }

    func store(_ data: Data, for entry: Entry) {
        install(entry, size: Int64(data.count)) { try data.write(to: entry.url, options: .atomic) }
    }

    func finish(_ temporary: URL, size: Int64, for entry: Entry) {
        defer { try? manager.removeItem(at: temporary) }
        install(entry, size: size) { try manager.moveItem(at: temporary, to: entry.url) }
    }

    private func install(_ entry: Entry, size: Int64, write: () throws -> Void) {
        guard generation == entry.generation, size > 0, limit == 0 || size <= limit else { return }
        if files[entry.url] != nil {
            if manager.fileExists(atPath: entry.url.path) { return }
            total -= files.removeValue(forKey: entry.url)?.size ?? 0
        }
        do {
            try write()
            files[entry.url] = File(size: size, lastUse: Date())
            total += size
            try trim()
        } catch {
            // Storage pressure must never interrupt streaming.
        }
    }
}
