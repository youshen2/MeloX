#if os(iOS)
import CryptoKit
import Foundation
import OSLog

@available(iOS 26.0, *)
actor AnimatedArtworkStore {
    static let shared = AnimatedArtworkStore()
    private static let maximumBytes = 100 * 1_024 * 1_024
    private static let logger = Logger(
        subsystem: "moye.MeloX",
        category: "AnimatedArtwork"
    )

    private let encoder = StaticArtworkVideoEncoder()
    private var activeRequest: UUID?
    private var activeFileURL: URL?
    private var hasRemovedIncompleteFiles = false

    func previewData(from data: Data) async throws -> Data {
        try await encoder.previewData(from: data)
    }

    func identifier(data: Data, videoURL: URL?) -> String {
        var identity = Data("3x4-1440x1920-h264-v2".utf8)
        identity.append(data)
        identity.append(Data((videoURL?.absoluteString ?? "static").utf8))
        return SHA256.hash(data: identity)
            .map { String(format: "%02x", $0) }.joined()
    }

    func prepare(
        data: Data,
        preview: Data,
        key: String,
        videoURL: URL?,
        requestID: UUID
    ) async throws -> URL {
        try Task.checkCancellation()
        activeRequest = requestID
        let directory = try FileManager.default.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ).appendingPathComponent("AnimatedArtworks", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        if !hasRemovedIncompleteFiles {
            hasRemovedIncompleteFiles = true
            let leftovers = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )
            for url in leftovers where ["partial", "download"].contains(url.pathExtension)
                || url.lastPathComponent.hasSuffix(".download.mp4") {
                removeIfPresent(url)
            }
        }
        try Task.checkCancellation()
        let output = directory.appendingPathComponent(key).appendingPathExtension("mp4")
        guard activeRequest == requestID else { throw CancellationError() }
        activeFileURL = output
        if FileManager.default.fileExists(atPath: output.path) {
            do {
                try ArtworkByteLimit.validate(output)
            } catch {
                try FileManager.default.removeItem(at: output)
            }
        }
        if FileManager.default.fileExists(atPath: output.path) {
            try touch(output)
            try trim(directory: directory)
            return output
        }

        let partial = directory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("partial")
        let source = directory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("download")
            .appendingPathExtension("mp4")
        defer {
            removeIfPresent(partial)
            removeIfPresent(source)
        }
        if let videoURL {
            do {
                try await ArtworkDownload.download(videoURL, to: source)
                try Task.checkCancellation()
                guard activeRequest == requestID else { throw CancellationError() }
                try await encoder.normalizeVideo(from: source, to: partial)
                try ArtworkByteLimit.validate(partial)
            } catch {
                try Task.checkCancellation()
                guard activeRequest == requestID else { throw CancellationError() }
                Self.logger.error("Dynamic artwork: \(artworkFailure(error), privacy: .public)")
                removeIfPresent(partial)
                removeIfPresent(source)
                return try await prepare(
                    data: data, preview: preview, key: identifier(data: data, videoURL: nil),
                    videoURL: nil, requestID: requestID
                )
            }
        } else {
            try await encoder.encode(previewData: preview, to: partial)
            try ArtworkByteLimit.validate(partial)
        }
        try Task.checkCancellation()
        guard activeRequest == requestID else { throw CancellationError() }
        // 相同素材可能由不同曲目引用；已经完成的缓存直接复用。
        if !FileManager.default.fileExists(atPath: output.path) {
            try FileManager.default.moveItem(at: partial, to: output)
        }
        try touch(output)
        try trim(directory: directory)
        return output
    }

    func deactivate(requestID: UUID) {
        guard activeRequest == requestID else { return }
        activeRequest = nil
        activeFileURL = nil
    }

    private func touch(_ url: URL) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: url.path
        )
    }

    private func trim(directory: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ).filter {
            $0.pathExtension == "mp4" && !$0.lastPathComponent.hasSuffix(".download.mp4")
        }
        let entries = try files.map { url in
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (url: url, size: values.fileSize ?? 0, date: values.contentModificationDate ?? .distantPast)
        }.sorted { $0.date < $1.date }
        var total = entries.reduce(0) { $0 + $1.size }
        for entry in entries where total > Self.maximumBytes && entry.url != activeFileURL {
            try FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private func removeIfPresent(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Self.logger.error("Failed to remove temporary artwork file")
        }
    }
}
#endif
