import Foundation
import UniformTypeIdentifiers

extension LocalMusicLibrary {
    // A rescan refreshes changed metadata and keeps queue references to existing files valid.
    func scan(_ selectedFolder: URL) async throws {
        guard !scanInProgress else { throw CocoaError(.fileLocking) }
        scanInProgress = true
        defer { scanInProgress = false }

        let access = LocalMusicFolderAccess(selectedFolder)
        defer { withExtendedLifetime(access) {} }
        let base = selectedFolder.resolvingSymlinksInPath().standardizedFileURL
        var roots = try folders.urls()
        let folderID = roots.first { $0.value.resolvingSymlinksInPath().standardizedFileURL.path == base.path }?.key ?? UUID()
        try folders.save(selectedFolder, id: folderID)
        roots[folderID] = base

        var indexed: [String: LocalMusicTrack] = [:]
        for track in try tracks() {
            if let location = track.location, let root = roots[location.folderID] {
                indexed[root.resolvingSymlinksInPath().appending(path: location.relativePath).standardizedFileURL.path] = track
            }
        }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentTypeKey, .contentModificationDateKey, .fileSizeKey]
        var firstError: Error?
        guard let files = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in
                if firstError == nil { firstError = error }
                return true
            }
        ) else { throw CocoaError(.fileReadNoPermission) }

        while let url = files.nextObject() as? URL {
            try Task.checkCancellation()
            do {
                let values = try url.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.contentType?.conforms(to: .audio) == true else { continue }
                let file = url.resolvingSymlinksInPath().standardizedFileURL
                let existing = indexed.removeValue(forKey: file.path)
                let relativePath = file.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
                let location = LocalMusicLocation(folderID: folderID, relativePath: relativePath,
                                                  modified: values.contentModificationDate, byteCount: values.fileSize)
                if existing?.location == location { continue }
                let track = try await Self.readMetadata(
                    at: url, fallbackTitle: url.deletingPathExtension().lastPathComponent,
                    id: existing?.id ?? Int.random(in: Self.identifiers), location: location
                )
                let directory = folder(track.id)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                do { try save(track, in: directory) }
                catch {
                    if existing == nil { try? FileManager.default.removeItem(at: directory) }
                    throw error
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        // A partially unreadable directory must not make its tracks disappear.
        if let firstError { throw firstError }
        for track in indexed.values where track.location?.folderID == folderID {
            try remove(track.id)
        }
    }
}
