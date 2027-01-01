import Foundation
import OSLog

@MainActor
final class AnimatedArtworkRequest {
    let id: UUID
    private let prepare: @Sendable () async throws -> URL
    private var task: Task<URL?, Never>?
    private var isCancelled = false
    private var isSuspended = false
    private static let logger = Logger(
        subsystem: "moye.MeloX",
        category: "AnimatedArtwork"
    )

    init(id: UUID, prepare: @escaping @Sendable () async throws -> URL) {
        self.id = id
        self.prepare = prepare
    }

    @available(iOS 26.0, *)
    func fileURL() async -> URL? {
        guard !Task.isCancelled, !isCancelled, !isSuspended else { return nil }
        if task == nil {
            task = Task { [prepare] in
                do {
                    let url = try await withThrowingTaskGroup(of: URL.self) { group in
                        group.addTask {
                            try Task.checkCancellation()
                            return try await prepare()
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
                    return url
                } catch {
                    if !Task.isCancelled {
                        Self.logger.error("Artwork video: \(artworkFailure(error), privacy: .public)")
                    }
                    return nil
                }
            }
        }
        guard let pending = task else { return nil }
        let url = await pending.value
        // 挂起后可能已开始新任务，旧回调不能清除或返回新一代的结果。
        guard task == pending, !isCancelled, !isSuspended else { return nil }
        if url == nil { task = nil }
        return Task.isCancelled ? nil : url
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
        #if os(iOS)
        let requestID = id
        Task { await AnimatedArtworkStore.shared.deactivate(requestID: requestID) }
        #endif
    }
}
