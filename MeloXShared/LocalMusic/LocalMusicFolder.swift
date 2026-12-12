import Foundation

nonisolated struct LocalMusicLocation: Codable, Hashable, Sendable {
    let folderID: UUID
    let relativePath: String
    let modified: Date?
    let byteCount: Int?
}

// PlaybackSource keeps the folder grant alive while the playback deck reads the file.
nonisolated final class LocalMusicFolderAccess: Equatable, Sendable {
    let url: URL
    private let scoped: Bool
    private let retainedAccess: (any Sendable)?

    init(_ url: URL, retaining access: (any Sendable)? = nil) {
        self.url = url
        retainedAccess = access
        scoped = url.startAccessingSecurityScopedResource()
    }

    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }

    static func == (lhs: LocalMusicFolderAccess, rhs: LocalMusicFolderAccess) -> Bool {
        lhs.url == rhs.url
    }
}

nonisolated struct LocalMusicFolders {
    let directory: URL

    func urls() throws -> [UUID: URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var result: [UUID: URL] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            if let id = UUID(uuidString: file.lastPathComponent), let url = try? resolve(id) {
                result[id] = url
            }
        }
        return result
    }

    func save(_ url: URL, id: UUID) throws {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        #else
        let options: URL.BookmarkCreationOptions = .minimalBookmark
        #endif
        let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        try data.write(to: directory.appending(path: id.uuidString), options: .atomic)
    }

    func resolve(_ id: UUID) throws -> URL {
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
        #else
        let options: URL.BookmarkResolutionOptions = .withoutUI
        #endif
        var stale = false
        let data = try Data(contentsOf: directory.appending(path: id.uuidString))
        let url = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale {
            let access = LocalMusicFolderAccess(url)
            try withExtendedLifetime(access) { try save(url, id: id) }
        }
        return url
    }
}
