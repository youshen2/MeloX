import AVFoundation
import Foundation

extension LocalMusicLibrary {
    func importLyrics(_ url: URL, for id: Int) async throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let document = try LocalLyricsDocument(contentsOf: url)
        _ = try await document.resolve()
        let destination = importedLyricsURL(id, forWriting: true)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(document).write(to: destination, options: .atomic)
    }

    func localLyrics(for id: Int) async throws -> ResolvedLyrics? {
        if let data = try? Data(contentsOf: importedLyricsURL(id)) {
            let document = try JSONDecoder().decode(LocalLyricsDocument.self, from: data)
            return try await document.resolve()
        }
        let audio = try await source(for: id)
        defer { withExtendedLifetime(audio) {} }
        if audio.folderAccess != nil {
            for url in sidecars(for: audio.url) {
                try Task.checkCancellation()
                if let document = try? LocalLyricsDocument(contentsOf: url),
                   let lyrics = try? await document.resolve() { return lyrics }
            }
        }
        #if os(macOS) && canImport(TagLibSwift)
        if let track = try await LocalLibraryRuntime.shared.track(id), let embedded = track.metadata.embeddedLyrics,
           let resolved = try? await LocalLyricsDocument(embedded: embedded).resolve() { return resolved }
        #endif
        if let embedded = try await AVURLAsset(url: audio.url).load(.lyrics) {
            return try await LocalLyricsDocument(embedded: embedded).resolve()
        }
        return nil
    }

    private func importedLyricsURL(_ id: Int, forWriting: Bool = false) -> URL {
        #if os(macOS) && canImport(TagLibSwift)
        let current = root.appending(path: ".lyrics-overrides/\(id).json")
        if forWriting || FileManager.default.fileExists(atPath: current.path) { return current }
        #endif
        return folder(id).appending(path: "lyrics.json")
    }

    private func sidecars(for audio: URL) -> [URL] {
        let directory = audio.deletingLastPathComponent()
        let basename = audio.deletingPathExtension()
        let formats: [LocalLyricsDocument.Format] = [.lrc, .ttml, .txt]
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
