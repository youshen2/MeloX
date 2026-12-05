import CoreGraphics
import Foundation

/// Scroll geometry changes every frame. Keeping it outside Observation lets
/// motion code sample the latest positions without invalidating the entire
/// lyrics view on every scroll tick.
@MainActor
final class AppleMusicLyricsGeometryCache {
    var frames: [LyricLine.ID: CGRect] = [:]
    var layoutHeights: [LyricLine.ID: CGFloat] = [:]
    var annotationHeights: [LyricLine.ID: CGFloat] = [:]
    var interludeFrames: [LyricInterlude.ID: CGRect] = [:]
    private var frameWaiters: [LyricLine.ID: [UUID: () -> Void]] = [:]

    func notifyFrameUpdated(for id: LyricLine.ID) {
        guard let waiters = frameWaiters.removeValue(forKey: id) else {
            return
        }
        for waiter in waiters.values {
            waiter()
        }
    }

    /// Suspends until the next geometry update for `id` arrives or `timeout`
    /// elapses, avoiding fixed 16ms polling stalls before cascade animations.
    func waitForFrameUpdate(
        for id: LyricLine.ID,
        timeout: Duration = .milliseconds(24)
    ) async {
        guard !Task.isCancelled else { return }
        let token = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                var resumed = false
                let resumeOnce: @MainActor () -> Void = { [weak self] in
                    guard !resumed else { return }
                    resumed = true
                    self?.removeFrameWaiter(id: id, token: token)
                    continuation.resume()
                }
                frameWaiters[id, default: [:]][token] = resumeOnce
                Task { @MainActor in
                    try? await Task.sleep(for: timeout)
                    resumeOnce()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelFrameWaiter(id: id, token: token)
            }
        }
    }

    func remove(_ id: LyricLine.ID) {
        frames.removeValue(forKey: id)
        layoutHeights.removeValue(forKey: id)
        annotationHeights.removeValue(forKey: id)
        notifyFrameUpdated(for: id)
    }

    func removeInterlude(_ id: LyricInterlude.ID) {
        interludeFrames.removeValue(forKey: id)
    }

    func removeAll() {
        frames.removeAll(keepingCapacity: true)
        layoutHeights.removeAll(keepingCapacity: true)
        annotationHeights.removeAll(keepingCapacity: true)
        interludeFrames.removeAll(keepingCapacity: true)
        let pending = frameWaiters
        frameWaiters.removeAll(keepingCapacity: true)
        for waiters in pending.values {
            for waiter in waiters.values {
                waiter()
            }
        }
    }

    private func removeFrameWaiter(id: LyricLine.ID, token: UUID) {
        frameWaiters[id]?.removeValue(forKey: token)
        if frameWaiters[id]?.isEmpty == true {
            frameWaiters.removeValue(forKey: id)
        }
    }

    private func cancelFrameWaiter(id: LyricLine.ID, token: UUID) {
        let waiter = frameWaiters[id]?.removeValue(forKey: token)
        if frameWaiters[id]?.isEmpty == true {
            frameWaiters.removeValue(forKey: id)
        }
        waiter?()
    }
}
