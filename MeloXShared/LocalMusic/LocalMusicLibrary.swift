import AVFoundation
import Foundation

#if !os(macOS)
nonisolated struct LocalMusicTrack: Codable, Identifiable {
    let id: Int
    let title: String
    let artist: String?
    let album: String?
    let durationMS: Int
    let fileExtension: String
    let location: LocalMusicLocation?
}

extension LocalMusicTrack {
    var song: Song {
        Song(id: id, name: title,
             artists: artist.map { [Artist(id: id, name: $0)] } ?? [],
             album: album.map { Album(id: id, name: $0) }, durationMS: durationMS)
    }
}

#else
extension LocalMusicTrack {
    var song: Song {
        Song(id: id, name: title,
             artists: artist.map { [Artist(id: artistID, name: $0)] } ?? [],
             album: album.map { Album(id: albumID, name: $0, picURL: artworkURL?.absoluteString) },
             durationMS: durationMS, trackNumber: trackNumber, disc: discNumber.map(String.init))
    }
}
#endif

actor LocalMusicLibrary {
    static let shared = LocalMusicLibrary()
    // Reserve a separate identity range for app-managed files in persisted queues.
    nonisolated static let identifiers = Int.min / 2 ..< Int.min / 4
    let root: URL
    var scanInProgress = false

    init(root: URL = URL.applicationSupportDirectory.appending(path: "LocalMusic")) {
        self.root = root
    }

    var folders: LocalMusicFolders {
        LocalMusicFolders(directory: root.appending(path: ".folders"))
    }

    func tracks() throws -> [LocalMusicTrack] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folders = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        return try folders.map { try readTrack(in: $0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func importFile(_ url: URL) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let staging = root.appending(path: ".import-" + UUID().uuidString)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        let ext = url.pathExtension.lowercased()
        let audio = staging.appending(path: "audio").appendingPathExtension(ext)
        try manager.copyItem(at: url, to: audio)
        let track = try await Self.readMetadata(
            at: audio, fallbackTitle: url.deletingPathExtension().lastPathComponent,
            id: Int.random(in: Self.identifiers), location: nil
        )
        try save(track, in: staging)
        try manager.moveItem(at: staging, to: folder(track.id))
    }

    static func readMetadata(at url: URL, fallbackTitle: String, id: Int,
                             location: LocalMusicLocation?) async throws -> LocalMusicTrack {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let metadata = try await asset.load(.commonMetadata)
        func value(for key: AVMetadataKey) async -> String? {
            let item = AVMetadataItem.metadataItems(from: metadata, withKey: key, keySpace: .common).first
            return try? await item?.load(.stringValue)
        }
        let duration = try await asset.load(.duration).seconds
        return LocalMusicTrack(
            id: id,
            title: await value(for: .commonKeyTitle) ?? fallbackTitle,
            artist: await value(for: .commonKeyArtist), album: await value(for: .commonKeyAlbumName),
            durationMS: duration.isFinite ? Int(duration * 1_000) : 0, fileExtension: url.pathExtension.lowercased(),
            location: location
        )
    }

    func save(_ track: LocalMusicTrack, in directory: URL) throws {
        try JSONEncoder().encode(track).write(to: directory.appending(path: "track.json"), options: .atomic)
    }

    func remove(_ id: Int) throws {
        try FileManager.default.removeItem(at: folder(id))
    }

    func source(for id: Int) async throws -> PlaybackSource {
        #if os(macOS)
        if let source = try await LocalLibraryRuntime.shared.source(id) { return source }
        #endif
        let directory = folder(id)
        let track = try readTrack(in: directory)
        let ext = track.fileExtension
        if let location = track.location {
            let access = LocalMusicFolderAccess(try folders.resolve(location.folderID))
            return PlaybackSource(url: access.url.appending(path: location.relativePath),
                                  bitrate: nil, format: ext, folderAccess: access)
        }
        let url = directory.appending(path: "audio").appendingPathExtension(ext)
        return PlaybackSource(url: url, bitrate: nil, format: ext)
    }

    private func readTrack(in directory: URL) throws -> LocalMusicTrack {
        try JSONDecoder().decode(LocalMusicTrack.self, from: Data(contentsOf: directory.appending(path: "track.json")))
    }

    func folder(_ id: Int) -> URL {
        root.appending(path: String(id))
    }
}
