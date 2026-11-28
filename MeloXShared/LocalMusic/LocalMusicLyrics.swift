import AVFoundation
import Foundation

extension LocalMusicLibrary {
    func importLyrics(_ url: URL, for id: Int) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let document = try LocalLyricsDocument(contentsOf: url)
        _ = try await document.resolve()
        try JSONEncoder().encode(document).write(to: importedLyricsURL(id), options: .atomic)
    }

    func localLyrics(for id: Int) async throws -> ResolvedLyrics? {
        if let data = try? Data(contentsOf: importedLyricsURL(id)) {
            let document = try JSONDecoder().decode(LocalLyricsDocument.self, from: data)
            return try await document.resolve()
        }
        let audio = try source(for: id)
        defer { withExtendedLifetime(audio) {} }
        if audio.folderAccess != nil {
            for url in sidecars(for: audio.url) {
                try Task.checkCancellation()
                if let document = try? LocalLyricsDocument(contentsOf: url),
                   let lyrics = try? await document.resolve() { return lyrics }
            }
        }
        if let embedded = try await AVURLAsset(url: audio.url).load(.lyrics) {
            return try await LocalLyricsDocument(embedded: embedded).resolve()
        }
        return nil
    }

    private func importedLyricsURL(_ id: Int) -> URL {
        folder(id).appending(path: "lyrics.json")
    }

    private func sidecars(for audio: URL) -> [URL] {
        let directory = audio.deletingLastPathComponent()
        let basename = audio.deletingPathExtension()
        let formats = LocalLyricsDocument.Format.allCases
        // On case-insensitive volumes, direct lookups avoid listing a large music folder for every song.
        if (try? directory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames == false {
            return formats.map { basename.appendingPathExtension($0.rawValue) }
        }
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        let matches = files.filter {
            $0.deletingPathExtension().lastPathComponent == basename.lastPathComponent
        }
        return formats.compactMap { format in
            matches.first { $0.pathExtension.lowercased() == format.rawValue }
        }
    }
}
