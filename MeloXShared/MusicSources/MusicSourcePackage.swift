import CryptoKit
import Foundation
import ZIPFoundation

struct MusicSourceManifest: Decodable, Identifiable {
    struct Permissions: Decodable {
        let network: [String]
        let storage: Bool?
        let nativeSdks: [String]?
        let effects: [String]?
    }
    struct Field: Decodable, Identifiable {
        let key: String
        let label: String
        let secret: Bool?
        var id: String { key }
    }

    let id: String
    let providerId: String
    let name: String
    let version: String
    let apiVersion: Int
    let entry: String
    let features: [String: [String]]?
    let sessionKeys: [String]?
    let capabilities: [String]
    let permissions: Permissions
    let config: [Field]?

    func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil else { return false }
        return permissions.network.contains { pattern in
            pattern.hasPrefix("*.") ? host.hasSuffix(String(pattern.lowercased().dropFirst())) : host == pattern.lowercased()
        }
    }
}

struct MusicSourcePackage: Identifiable {
    let manifest: MusicSourceManifest
    let data: Data
    let script: String
    let digest: String
    var id: String { manifest.id }

    init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16_777_216 else {
            throw CocoaError(.fileReadTooLarge)
        }
        data = try Data(contentsOf: url)
        let archive = try Archive(data: data, accessMode: .read)
        manifest = try JSONDecoder().decode(MusicSourceManifest.self, from: Self.read("manifest.json", in: archive))
        guard [1, 2].contains(manifest.apiVersion), manifest.entry == "index.js", !manifest.id.isEmpty,
              manifest.capabilities.contains("catalog.search"), manifest.capabilities.contains("playback.resolve"),
              let script = String(data: try Self.read(manifest.entry, in: archive), encoding: .utf8) else {
            throw MusicSourceError("UNSUPPORTED")
        }
        self.script = script
        digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func asset(_ uri: String) throws -> URL {
        let name = String(uri.dropFirst("asset://".count))
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.hasPrefix(".") else {
            throw MusicSourceError("INVALID_RESPONSE")
        }
        let directory = URL.cachesDirectory.appending(path: "MusicSourceAssets").appending(path: digest)
        let file = directory.appending(path: name)
        if !FileManager.default.fileExists(atPath: file.path) {
            let archive = try Archive(data: data, accessMode: .read)
            let bytes = try Self.read("assets/" + name, in: archive)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try bytes.write(to: file, options: .atomic)
        }
        return file
    }

    private static func read(_ path: String, in archive: Archive) throws -> Data {
        guard let entry = archive[path], entry.type == .file, entry.uncompressedSize <= 16_777_216 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var bytes = Data()
        let checksum = try archive.extract(entry) { chunk in
            guard bytes.count + chunk.count <= 16_777_216 else { throw CocoaError(.fileReadTooLarge) }
            bytes.append(chunk)
        }
        guard checksum == entry.checksum else { throw CocoaError(.fileReadCorruptFile) }
        return bytes
    }
}

struct MusicSourceError: LocalizedError {
    let code: String
    init(_ code: String) { self.code = code }
    var errorDescription: String? {
        switch code {
        case "TIMEOUT": L10n.string("ui.sources.error.timeout")
        case "AUTH_EXPIRED": L10n.string("ui.sources.login.expired")
        case "CANCELLED": L10n.string("ui.sources.login.cancelled")
        case "AUTH_REQUIRED": L10n.string("ui.sources.error.auth")
        default: L10n.format("ui.sources.error", code)
        }
    }
}
