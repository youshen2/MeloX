import UIKit

/// Keeps a lock-screen favorite request alive if playback is paused and the app is backgrounded.
@MainActor
final class SongFavoriteWrite {
    var desired: Bool
    var task: Task<Void, Never>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    init(desired: Bool) {
        self.desired = desired
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Song favorite") { [weak self] in
            self?.finish()
        }
    }

    func finish() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
