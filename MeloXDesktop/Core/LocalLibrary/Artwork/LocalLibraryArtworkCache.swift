import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

nonisolated struct LocalLibraryArtwork: Sendable {
    let hash: String
    let originalURL: URL
    let thumbnailURL: URL
}
nonisolated struct LocalLibraryArtworkCache: Sendable {
    let directory: URL
    func save(_ data: Data) throws -> LocalLibraryArtwork {
        guard data.count <= 32_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let originals = directory.appending(path: "Originals")
        let thumbs = directory.appending(path: "Thumbnails")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        let original = originals.appending(path: hash + ".image")
        let thumbnail = thumbs.appending(path: hash + "-800-v1.jpg")
        // Unique content names and atomic replacement permit concurrent readers/writers.
        if !Self.verifiedOriginals.matches(original, hash: hash) {
            try data.write(to: original, options: .atomic)
            Self.verifiedOriginals.remember(original)
        }
        if !Self.validImage(thumbnail) {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 800,
                kCGImageSourceCreateThumbnailWithTransform: true
            ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            try (output as Data).write(to: thumbnail, options: .atomic)
        }
        return LocalLibraryArtwork(hash: hash, originalURL: original, thumbnailURL: thumbnail)
    }
    private static let verifiedOriginals = VerifiedOriginals()
    private static func validImage(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete else { return false }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil
    }
    // Only files owned by this cache, unreferenced by both active and recoverable
    // tracks, and older than the grace period are eligible. Recent/in-flight
    // scanner output and legacy/custom covers are never touched.
    @discardableResult
    func collectGarbage(state: LocalLibraryState, before cutoff: Date = Date().addingTimeInterval(-7 * 86_400)) throws -> Int {
        guard state.readOnlyReason == nil else { return 0 }
        let referenced = Set((state.tracks + state.userContent.removals.map(\.track)).compactMap(\.artworkHash))
        var removed = 0
        for (subdirectory, suffix) in [("Originals", ".image"), ("Thumbnails", "-800-v1.jpg")] {
            let root = directory.appending(path: subdirectory)
            guard FileManager.default.fileExists(atPath: root.path) else { continue }
            for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isSymbolicLinkKey]) {
                let name = url.lastPathComponent
                guard name.hasSuffix(suffix) else { continue }
                let hash = String(name.dropLast(suffix.count))
                let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .isSymbolicLinkKey])
                guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }), !referenced.contains(hash),
                      values.isSymbolicLink != true, let modified = values.contentModificationDate, modified < cutoff else { continue }
                try FileManager.default.removeItem(at: url)
                removed += 1
            }
        }
        return removed
    }
    nonisolated private final class VerifiedOriginals: @unchecked Sendable {
        private let lock = NSLock()
        private var fingerprints: [URL: LocalFileFingerprint] = [:]
        func remember(_ url: URL) {
            guard let fingerprint = try? LocalLibraryFiles.fingerprint(url) else { return }
            lock.lock(); defer { lock.unlock() }
            fingerprints[url] = fingerprint
        }
        func matches(_ url: URL, hash: String) -> Bool {
            guard let fingerprint = try? LocalLibraryFiles.fingerprint(url) else { return false }
            lock.lock(); let known = fingerprints[url] == fingerprint; lock.unlock()
            if known { return true }
            guard let data = try? Data(contentsOf: url), SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash else { return false }
            remember(url)
            return true
        }
    }

}
