import Foundation
import Darwin

nonisolated final class LocalLibraryFolderAccess: Sendable {
    let url: URL
    private let scoped: Bool
    let bookmarkWasStale: Bool
    init(_ url: URL, bookmarkWasStale: Bool = false) {
        self.url = url; self.bookmarkWasStale = bookmarkWasStale
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }

    static func resolve(_ folder: LocalLibraryFolder) throws -> LocalLibraryFolderAccess {
        guard let data = folder.bookmarkData else {
            guard folder.kind == .managed else { throw LocalLibraryError.missingPermission }
            return LocalLibraryFolderAccess(folder.fileURL)
        }
        var stale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
        #else
        let options: URL.BookmarkResolutionOptions = .withoutUI
        #endif
        let url = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        return LocalLibraryFolderAccess(url, bookmarkWasStale: stale)
    }
    static func bookmark(_ url: URL, readOnly: Bool = true) throws -> Data {
        #if os(macOS)
        let options: URL.BookmarkCreationOptions = readOnly ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withSecurityScope]
        #else
        let options: URL.BookmarkCreationOptions = .minimalBookmark
        #endif
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}
nonisolated struct LocalFileCandidate: Sendable {
    var url: URL
    var relativePath: String
    var fingerprint: LocalFileFingerprint
    var sidecarURL: URL?
    var sidecarFingerprint: String?
}
nonisolated struct LocalEnumeration: Sendable {
    var candidates: [LocalFileCandidate]
    var issues: [LocalLibraryIssue]
    var complete = true
}
nonisolated enum LocalLibraryFiles {
    static func contains(_ file: URL, in root: URL) -> Bool {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let parts = file.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return parts.count > base.count && parts.starts(with: base)
    }
    static let audioExtensions: Set<String> = ["flac", "alac", "m4a", "mp4", "mp3", "ogg", "opus", "wav", "aif", "aiff", "ape", "wv"]
    static func fingerprint(_ url: URL) throws -> LocalFileFingerprint {
        var info = stat()
        let result = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return fstatat(AT_FDCWD, path, &info, 0)
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1_000_000_000)
        let identity = info.st_ino == 0 ? nil : "\(info.st_dev):\(info.st_ino)"
        return LocalFileFingerprint(size: info.st_size, modifiedAt: modified, identity: identity)
    }
    static func enumerate(_ root: URL) throws -> LocalEnumeration {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LocalLibraryError.missingPermission
        }
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        var issues: [LocalLibraryIssue] = []
        var complete = true
        var candidates: [LocalFileCandidate] = []
        var seen = Set<String>()
        var imagesByDirectory: [String: [String: URL]] = [:]
        guard let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { url, error in
                complete = false
                issues.append(LocalLibraryIssue(path: url.path, message: error.localizedDescription)); return true
            }) else { throw LocalLibraryError.missingPermission }
        while let url = files.nextObject() as? URL {
            try Task.checkCancellation()
            let ext = url.pathExtension.lowercased()
            guard audioExtensions.contains(ext) else { continue }
            do {
                let file = url.resolvingSymlinksInPath().standardizedFileURL
                let parts = file.pathComponents
                guard parts.count > base.pathComponents.count, Array(parts.prefix(base.pathComponents.count)) == base.pathComponents else {
                    throw LocalLibraryError.outsideFolder
                }
                guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true, seen.insert(file.path).inserted else { continue }
                let parent = file.deletingLastPathComponent()
                if imagesByDirectory[parent.path] == nil {
                    let entries = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
                    imagesByDirectory[parent.path] = entries.sorted { $0.lastPathComponent < $1.lastPathComponent }
                        .reduce(into: [:]) { result, entry in
                            let key = entry.lastPathComponent.lowercased()
                            if result[key] == nil { result[key] = entry }
                        }
                }
                let basename = file.deletingPathExtension().lastPathComponent.lowercased()
                let names = [basename + ".jpg", basename + ".jpeg", basename + ".png", "cover.jpg", "cover.jpeg", "cover.png", "folder.jpg", "folder.png", "front.png", "front.jpg"]
                let sidecar = names.compactMap { imagesByDirectory[parent.path]?[$0] }.first { candidate in
                    let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL.pathComponents
                    return resolved.count > base.pathComponents.count && Array(resolved.prefix(base.pathComponents.count)) == base.pathComponents
                }
                let sidecarFingerprint = try sidecar.map { url -> String in
                    let fingerprint = try self.fingerprint(url)
                    return "\(url.lastPathComponent):\(fingerprint.size):\(fingerprint.modifiedAt.timeIntervalSince1970)"
                }
                candidates.append(LocalFileCandidate(url: file,
                    relativePath: parts.dropFirst(base.pathComponents.count).joined(separator: "/"),
                    fingerprint: try fingerprint(file), sidecarURL: sidecar, sidecarFingerprint: sidecarFingerprint))
            } catch { issues.append(LocalLibraryIssue(path: url.path, message: error.localizedDescription)) }
        }
        return LocalEnumeration(candidates: candidates.sorted { $0.relativePath < $1.relativePath }, issues: issues, complete: complete)
    }
}
