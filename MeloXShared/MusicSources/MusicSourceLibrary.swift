import Foundation
import Observation

@MainActor
@Observable
final class MusicSourceLibrary {
    static let shared = MusicSourceLibrary()
    private(set) var packages: [MusicSourcePackage] = []
    private(set) var disabled = Set(UserDefaults.standard.stringArray(forKey: "disabledMusicSources") ?? [])
    private let directory = URL.applicationSupportDirectory.appending(path: "MusicSources")
    private(set) var builtInIDs: Set<String> = []

    private init() {
        let bundled = Bundle.main.urls(forResourcesWithExtension: "meisource", subdirectory: nil) ?? []
        packages = bundled.compactMap { try? MusicSourcePackage(url: $0) }
        builtInIDs = Set(packages.map(\.id))
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        packages += files.filter { $0.pathExtension == "meisource" }.compactMap { try? MusicSourcePackage(url: $0) }
        packages.sort { $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending }
    }

    var enabled: [MusicSourcePackage] { packages.filter { !disabled.contains($0.id) } }

    func setEnabled(_ value: Bool, id: String) {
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
        try MusicSourceConfiguration.save([:], for: package)
        try FileManager.default.removeItem(at: file(for: package))
        packages.removeAll { $0.id == package.id }
    }

    func search(_ query: String, in id: String) async throws -> [Song] {
        let package = try package(id: id)
        let page = try await MusicSourceOperation.run("catalog.search", parameters: [
            "type": "track", "query": query, "limit": 50, "offset": 0
        ], package: package)
        guard let items = page["items"] as? [[String: Any]] else { throw MusicSourceError("INVALID_RESPONSE") }
        var seen = Set<String>()
        return items.compactMap { item in
            let track = item["track"] as? [String: Any] ?? item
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
        let response = try await MusicSourceOperation.run("playback.resolve", parameters: [
            "trackId": ref.trackID, "quality": "standard"
        ], package: package)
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
