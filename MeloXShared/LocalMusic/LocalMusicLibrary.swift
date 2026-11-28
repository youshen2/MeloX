import AVFoundation
import Foundation

nonisolated struct LocalMusicTrack: Codable, Identifiable {
    let id: Int
    let title: String
    let artist: String?
    let album: String?
    let durationMS: Int
    let fileExtension: String
}

extension LocalMusicTrack {
    var song: Song {
        Song(id: id, name: title,
             artists: artist.map { [Artist(id: id, name: $0)] } ?? [],
             album: album.map { Album(id: id, name: $0) }, durationMS: durationMS)
    }
}

actor LocalMusicLibrary {
    static let shared = LocalMusicLibrary()
    // Reserve a separate identity range for app-managed files in persisted queues.
    nonisolated static let identifiers = Int.min / 2 ..< Int.min / 4
    private let root = URL.applicationSupportDirectory.appending(path: "LocalMusic")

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
        let asset = AVURLAsset(url: audio)
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let metadata = try await asset.load(.commonMetadata)
        func value(for key: AVMetadataKey) async -> String? {
            let item = AVMetadataItem.metadataItems(from: metadata, withKey: key, keySpace: .common).first
            return try? await item?.load(.stringValue)
        }
        let duration = try await asset.load(.duration).seconds
        let track = LocalMusicTrack(
            id: Int.random(in: Self.identifiers),
            title: await value(for: .commonKeyTitle) ?? url.deletingPathExtension().lastPathComponent,
            artist: await value(for: .commonKeyArtist), album: await value(for: .commonKeyAlbumName),
            durationMS: duration.isFinite ? Int(duration * 1_000) : 0, fileExtension: ext
        )
        try JSONEncoder().encode(track).write(to: staging.appending(path: "track.json"))
        try manager.moveItem(at: staging, to: folder(track.id))
    }

    func remove(_ id: Int) throws {
        try FileManager.default.removeItem(at: folder(id))
    }

    func source(for id: Int) throws -> PlaybackSource {
        let directory = folder(id)
        let ext = try readTrack(in: directory).fileExtension
        let url = directory.appending(path: "audio").appendingPathExtension(ext)
        return PlaybackSource(url: url, bitrate: nil, format: ext)
    }

    private func readTrack(in directory: URL) throws -> LocalMusicTrack {
        try JSONDecoder().decode(LocalMusicTrack.self, from: Data(contentsOf: directory.appending(path: "track.json")))
    }

    private func folder(_ id: Int) -> URL {
        root.appending(path: String(id))
    }
}
