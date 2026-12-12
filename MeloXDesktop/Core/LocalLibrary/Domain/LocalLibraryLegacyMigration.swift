import Foundation
import CryptoKit

/// Imports existing metadata and bookmarks without modifying, moving or copying source audio.
nonisolated enum LocalLibraryLegacyMigration {
    private struct LegacyTrack: Decodable {
        struct Location: Decodable { let folderID: UUID; let relativePath: String; let modified: Date?; let byteCount: Int? }
        let id: Int64; let title: String; let artist: String?; let album: String?
        let durationMS: Int; let fileExtension: String; let location: Location?
        let albumArtist: String?; let trackNumber: Int?; let discNumber: Int?; let year: Int?; let genre: String?
        let artworkPath: String?; let customArtworkPath: String?; let addedAt: Date?
    }
    static func migrate(from source: URL, into store: LocalLibraryStore, backupDirectory: URL, authorizedFolders: [UUID: LocalLibraryFolder] = [:], needsAuthorization: (@Sendable (UUID) async -> Void)? = nil) async throws -> Int {
        let migrationID = "localmusic-v1:" + source.standardizedFileURL.path
        if await store.snapshot().completedMigrations.contains(migrationID) { return 0 }
        guard FileManager.default.fileExists(atPath: source.path) else { return 0 }
        let directories = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        var tracks: [LocalTrack] = []
        var folders: [UUID: LocalLibraryFolder] = [:]
        var backup: [String: Data] = [:]
        var issues: [LocalLibraryIssue] = []
        let existing = await store.snapshot()
        var paths = Set<String>()
        let managedID = stableID("managed:" + source.path)
        for directory in directories.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where Int64(directory.lastPathComponent) != nil {
            let record = directory.appending(path: "track.json")
            do {
                let data = try Data(contentsOf: record)
                backup[directory.lastPathComponent + "/track.json"] = data
                let legacy = try JSONDecoder().decode(LegacyTrack.self, from: data)
                guard String(legacy.id) == directory.lastPathComponent else { throw LocalLibraryError.invalidState }
                let folderID: UUID; let relative: String; let file: URL
                let folderAccess: LocalLibraryFolderAccess?
                if let location = legacy.location {
                    folderID = location.folderID; relative = location.relativePath
                    let bookmarkURL = source.appending(path: ".folders/" + folderID.uuidString)
                    let bookmark = try? Data(contentsOf: bookmarkURL)
                    if let bookmark { backup[".folders/" + folderID.uuidString] = bookmark }
                    #if os(macOS)
                    let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
                    #else
                    let options: URL.BookmarkResolutionOptions = .withoutUI
                    #endif
                    var resolvedFolder: LocalLibraryFolder
                    if let authorization = authorizedFolders[folderID] {
                        guard authorization.id == folderID else { throw LocalLibraryError.invalidState }
                        resolvedFolder = authorization
                    } else {
                        var stale = false
                        guard let bookmark, let root = try? URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale) else {
                            throw LocalLibraryError.reauthorizationRequired(folderID)
                        }
                        resolvedFolder = LocalLibraryFolder(id: folderID, fileURL: root, bookmarkData: bookmark)
                    }
                    let resolvedAccess = try LocalLibraryFolderAccess.resolve(resolvedFolder)
                    folderAccess = resolvedAccess
                    resolvedFolder.fileURL = resolvedAccess.url
                    folders[folderID] = resolvedFolder
                    file = resolvedFolder.fileURL.appending(path: relative)
                } else {
                    folderAccess = nil
                    folderID = managedID
                    relative = "\(legacy.id)/audio.\(legacy.fileExtension)"
                    file = source.appending(path: relative)
                    folders[managedID] = LocalLibraryFolder(id: managedID, fileURL: source, kind: .managed)
                }
                defer { withExtendedLifetime(folderAccess) {} }
                let fingerprint = (try? LocalLibraryFiles.fingerprint(file)) ?? LocalFileFingerprint(
                    size: Int64(legacy.location?.byteCount ?? 0), modifiedAt: legacy.location?.modified ?? .distantPast, identity: nil)
                let metadata = LocalAudioMetadata(title: legacy.title, artist: legacy.artist, albumArtist: legacy.albumArtist,
                    album: legacy.album, genre: legacy.genre, year: legacy.year, trackNumber: legacy.trackNumber,
                    discNumber: legacy.discNumber, duration: Double(legacy.durationMS) / 1_000,
                    format: legacy.fileExtension.uppercased(), containerFormat: legacy.fileExtension.uppercased(), isPlayable: false)
                var track = LocalTrack(id: stableID("legacy:\(legacy.id)"), playbackID: legacy.id, folderID: folderID,
                    relativePath: relative, fileURL: file, fingerprint: fingerprint, metadata: metadata,
                    artworkURL: legacy.artworkPath.map { URL(fileURLWithPath: $0) },
                    customArtworkURL: legacy.customArtworkPath.map { URL(fileURLWithPath: $0) }, dateAdded: legacy.addedAt ?? .distantPast)
                // A subsequent TagLib scan enriches migrated fields; playback capability is not invented.
                track.metadataVersion = 0
                if !FileManager.default.fileExists(atPath: file.path) { track.availability = .missing }
                var check = LocalLibraryState()
                check.folders = Array(folders.values); check.tracks = [track]
                try LocalLibraryStore.validate(check)
                guard paths.insert(file.standardizedFileURL.path).inserted,
                      !existing.tracks.contains(where: { $0.id != track.id && $0.fileURL.standardizedFileURL.path == file.standardizedFileURL.path }) else { throw LocalLibraryError.conflict }
                tracks.append(track)
            } catch {
                if case LocalLibraryError.reauthorizationRequired(let id) = error { await needsAuthorization?(id) }
                issues.append(.init(path: record.path, message: "旧库迁移：" + error.localizedDescription))
            }
        }
        // Preserve readable source bytes, including malformed rows, before committing valid rows.
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(backup)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let backupURL = backupDirectory.appending(path: hash + ".json")
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: backupURL.path) { try data.write(to: backupURL, options: .atomic) }
        try await store.importLegacy(tracks, folders: Array(folders.values), migrationID: migrationID, complete: issues.isEmpty, issues: issues)
        return tracks.count
    }
    private static func stableID(_ value: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
}
