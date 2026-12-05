import Foundation
import Observation

@MainActor
@Observable
final class MusicSourceLibrary {
    static let shared = MusicSourceLibrary()
    private(set) var packages: [MusicSourcePackage] = []
    private(set) var disabled = Set(UserDefaults.standard.stringArray(forKey: "disabledMusicSources") ?? [])
    private let directory = URL.applicationSupportDirectory.appending(path: "MusicSources")
    private(set) var builtInDigests: Set<String> = []

    private var revisions: [String: UUID] = [:]

    func revision(for package: MusicSourcePackage) throws -> UUID? {
        guard enabled.contains(where: { $0.digest == package.digest }) else { throw MusicSourceError("MISSING_PROVIDER") }
        return revisions[package.id]
    }

    func saveConfiguration(_ values: [String: String], for package: MusicSourcePackage) throws {
        guard try MusicSourceConfiguration.read(package) != values else { return }
        try MusicSourceConfiguration.save(values, for: package)
        revisions[package.id] = UUID()
    }

    func saveSession(_ session: MusicSourceConfiguration.Session, for package: MusicSourcePackage, revision: UUID?) throws {
        guard try self.revision(for: package) == revision else { throw CancellationError() }
        try MusicSourceConfiguration.saveSession(session, for: package)
        revisions[package.id] = UUID()
    }

    private init() {
        let bundled = Bundle.main.urls(forResourcesWithExtension: "meisource", subdirectory: nil) ?? []
        packages = bundled.compactMap { try? MusicSourcePackage(url: $0) }
        builtInDigests = Set(packages.map(\.digest))
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        packages += files.filter { $0.pathExtension == "meisource" }.compactMap { try? MusicSourcePackage(url: $0) }
        packages.sort { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
    }

    var enabled: [MusicSourcePackage] { packages.filter { !disabled.contains($0.id) } }

    func setEnabled(_ value: Bool, id: String) {
        revisions[id] = UUID()
        if value { disabled.remove(id) } else { disabled.insert(id) }
        UserDefaults.standard.set(Array(disabled), forKey: "disabledMusicSources")
    }

    func install(_ package: MusicSourcePackage) throws {
        guard !packages.contains(where: { $0.id == package.id }) else { throw MusicSourceError("ALREADY_INSTALLED") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try package.data.write(to: file(for: package), options: .atomic)
        packages.append(package)
        setEnabled(true, id: package.id)
    }

    func remove(_ package: MusicSourcePackage) throws {
        try MusicSourceConfiguration.saveSession(nil, for: package)
        try MusicSourceConfiguration.save([:], for: package)
        try FileManager.default.removeItem(at: file(for: package))
        packages.removeAll { $0.id == package.id }
    }

    func search(_ query: String, in id: String) async throws -> [Song] {
        let package = try package(id: id)
        let tracks = try await MusicSourceCatalog.tracks(matching: query, in: package)
        var seen = Set<String>()
        return tracks.compactMap { track in
            guard let trackID = track["trackId"] as? String, seen.insert(trackID).inserted,
                  let title = track["title"] as? String else { return nil }
            let ref = MusicSourceTrackID(packageID: package.id, trackID: trackID)
            let names = track["artists"] as? [String] ?? (track["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
            let album = track["album"] as? String ?? (track["album"] as? [String: Any])?["title"] as? String
            let art = (track["artworkUrl"] as? String).flatMap(URL.init(string:)).flatMap { package.manifest.allows($0) ? $0.absoluteString : nil }
            return Song(id: ref.songID, name: title, artists: names.map { Artist(id: ref.songID, name: $0) },
                        album: Album(id: ref.songID, name: album ?? "", picURL: art),
                        durationMS: track["durationMs"] as? Int ?? 0, musicSource: ref)
        }
    }

    func resolve(_ ref: MusicSourceTrackID) async throws -> PlaybackSource {
        let package = try package(id: ref.packageID)
        let operation = try await MusicSourceOperation(package: package)
        let response = try await operation.run("playback.resolve", parameters: [
            "trackId": ref.trackID, "quality": "standard"
        ])
        guard let uri = response["uri"] as? String else { throw MusicSourceError("UNAVAILABLE") }
        let url: URL
        if uri.hasPrefix("asset://") { url = try package.asset(uri) }
        else if let remote = URL(string: uri), package.manifest.allows(remote) { url = remote }
        else { throw MusicSourceError("PERMISSION_DENIED") }
        return PlaybackSource(url: url, bitrate: nil, format: url.pathExtension, headers: response["headers"] as? [String: String] ?? [:])
    }

    private func package(id: String) throws -> MusicSourcePackage {
        guard let package = enabled.first(where: { $0.id == id }) else { throw MusicSourceError("MISSING_PROVIDER") }
        return package
    }

    private func file(for package: MusicSourcePackage) -> URL {
        directory.appending(path: package.digest + ".meisource")
    }
}
