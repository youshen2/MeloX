#if os(iOS)
import CryptoKit
import Foundation
import OSLog

@available(iOS 26.0, *)
actor AnimatedArtworkStore {
    static let shared = AnimatedArtworkStore()
    private static let maximumBytes = 100 * 1_024 * 1_024
    private static let maximumDownloadBytes = 50 * 1_024 * 1_024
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

    nonisolated static func identifier(data: Data, videoURL: URL?) -> String {
        var identity = Data("3x4-1440x1920-h264-v2".utf8)
        identity.append(data)
        identity.append(Data((videoURL?.absoluteString ?? "static").utf8))
        return SHA256.hash(data: identity)
            .map { String(format: "%02x", $0) }.joined()
    }

    func prepare(
        data: Data,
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
        let preview = try await encoder.previewData(from: data)
        try Task.checkCancellation()
        let key = Self.identifier(data: data, videoURL: videoURL)
        let output = directory.appendingPathComponent(key).appendingPathExtension("mp4")
        guard activeRequest == requestID else { throw CancellationError() }
        activeFileURL = output
        if FileManager.default.fileExists(atPath: output.path) {
            await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): cache hit; dynamicSource=\(videoURL != nil)")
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
                try await download(videoURL, to: source)
                await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): dynamic download complete; starting conversion")
                Self.logger.notice("Dynamic artwork downloaded for request \(requestID, privacy: .public)")
                try await encoder.normalizeVideo(from: source, to: partial)
                await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): dynamic conversion complete")
                Self.logger.notice("Dynamic artwork video ready for request \(requestID, privacy: .public)")
            } catch {
                try Task.checkCancellation()
                guard activeRequest == requestID else { throw CancellationError() }
                await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): dynamic failed; using still video: \(AnimatedArtworkDiagnostics.failure(error))")
                Self.logger.error("Dynamic artwork unavailable for request \(requestID, privacy: .public): \(String(describing: error), privacy: .public)")
                removeIfPresent(partial)
                return try await prepare(data: data, videoURL: nil, requestID: requestID)
            }
        } else {
            await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): generating still video")
            try await encoder.encode(previewData: preview, to: partial)
        }
        try Task.checkCancellation()
        guard activeRequest == requestID else { throw CancellationError() }
        let size = try partial.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): output size=\(size) bytes")
        guard size > 0, size <= Self.maximumDownloadBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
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

    private func download(_ url: URL, to destination: URL) async throws {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (temporaryURL, response) = try await URLSession.shared.download(for: request)
        defer { removeIfPresent(temporaryURL) }
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        await AnimatedArtworkDiagnostics.shared.record("Download HTTP status=\(response.statusCode)")
        guard (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let size = try temporaryURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        await AnimatedArtworkDiagnostics.shared.record("Downloaded bytes=\(size), MIME=\(response.mimeType ?? "unknown")")
        guard size > 0, size <= Self.maximumDownloadBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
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
            Self.logger.error("Failed to remove artwork file: \(error.localizedDescription, privacy: .public)")
        }
    }
}
#endif
