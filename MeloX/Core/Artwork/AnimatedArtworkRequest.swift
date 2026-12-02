#if os(iOS)
import Foundation
import OSLog

@MainActor
final class AnimatedArtworkRequest {
    let id: UUID
    private let data: Data
    private let videoURL: URL?
    private var task: Task<URL?, Never>?
    private var isCancelled = false
    private var isSuspended = false
    private static let logger = Logger(
        subsystem: "moye.MeloX",
        category: "AnimatedArtwork"
    )

    init(id: UUID, data: Data, videoURL: URL?) {
        self.id = id
        self.data = data
        self.videoURL = videoURL
    }

    @available(iOS 26.0, *)
    func fileURL() async -> URL? {
        guard !isCancelled, !isSuspended else {
            await AnimatedArtworkDiagnostics.shared.record("Request \(id): video rejected; cancelled=\(isCancelled), suspended=\(isSuspended)")
            return nil
        }
        if task == nil {
            let requestID = id
            task = Task { [data, videoURL] in
                do {
                    let url = try await withThrowingTaskGroup(of: URL.self) { group in
                        group.addTask {
                            try await AnimatedArtworkStore.shared.prepare(
                                data: data,
                                videoURL: videoURL,
                                requestID: requestID
                            )
                        }
                        group.addTask {
                            try await Task.sleep(for: .seconds(25))
                            throw URLError(.timedOut)
                        }
                        defer { group.cancelAll() }
                        guard let url = try await group.next() else {
                            throw URLError(.cannotCreateFile)
                        }
                        return url
                    }
                    try Task.checkCancellation()
                    await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): returning local video")
                    return url
                } catch {
                    await AnimatedArtworkDiagnostics.shared.record("Request \(requestID): video preparation failed: \(AnimatedArtworkDiagnostics.failure(error)); cancelled=\(Task.isCancelled)")
                    if !Task.isCancelled {
                        Self.logger.error("Failed to prepare artwork video: \(error.localizedDescription, privacy: .public)")
                    }
                    return nil
                }
            }
        }
        let url = await task?.value
        return isCancelled || isSuspended ? nil : url
    }

    func suspend() {
        isSuspended = true
        task?.cancel()
        task = nil
    }

    func resume() {
        isSuspended = false
    }

    @available(iOS 26.0, *)
    func cancel() {
        isCancelled = true
        task?.cancel()
        task = nil
        let requestID = id
        Task { await AnimatedArtworkStore.shared.deactivate(requestID: requestID) }
    }
}
#endif
