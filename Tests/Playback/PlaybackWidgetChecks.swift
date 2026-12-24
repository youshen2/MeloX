import Foundation

// These checks exercise the production queue, persistence and shared widget store
// without requiring iOS networking or an account. Only the Song payload is a fixture.
struct Song: Codable, Equatable {
    let id: Int
    let name: String
}

final class PlaybackCheckDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func data(forKey defaultName: String) -> Data? { values[defaultName] as? Data }
    override func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
    override func removeObject(forKey defaultName: String) { values[defaultName] = nil }
}

@main
struct PlaybackWidgetChecks {
    @MainActor static func main() throws {
        let songs = (1...10).map { Song(id: $0, name: "Track \($0)") }
        let shuffleOrder = [2, 5, 7, 0, 9, 1, 4, 3, 6, 8]
        let defaults = PlaybackCheckDefaults()
        let persistence = PlaybackPersistence(defaults: defaults)
        persistence.save(PlaybackSnapshot(
            queue: songs, currentIndex: 7, progress: 92.375, repeatMode: "all",
            isShuffled: true, shuffledOrder: shuffleOrder, volume: 0.7,
            historySourceID: 123, heartModeEnabled: false, privateRoamingEnabled: false,
            autoplayEnabled: false, autoMixEnabled: false, queueModeIndicator: "shuffle"
        ))

        // A newly created persistence object must recover the eighth track at 1:32,
        // including fractional seconds and the original shuffled continuation.
        let restored = PlaybackPersistence(defaults: defaults).load()!
        precondition(restored.progress == 92.375 && restored.repeatMode == "all")
        precondition(restored.queue == songs && restored.historySourceID == 123)
        var queue = PlaybackQueue()
        queue.restore(songs: restored.queue, currentIndex: restored.currentIndex,
                      isShuffled: restored.isShuffled, shuffledOrder: restored.shuffledOrder)
        precondition(queue.currentSong?.id == 8)
        precondition(queue.persistedShuffleOrder == shuffleOrder)
        precondition(queue.move(by: 1, wraps: true) && queue.currentSong?.id == 1)
        precondition(queue.move(by: -1, wraps: true) && queue.currentSong?.id == 8)
        precondition(queue.move(by: -1, wraps: true) && queue.currentSong?.id == 6)

        // A corrupt/out-of-range snapshot must not make the queue subscript crash.
        queue.restore(songs: songs, currentIndex: 999, isShuffled: true, shuffledOrder: [1, 1])
        precondition(queue.currentIndex == 9 && !queue.isShuffled)
        queue.restore(songs: [], currentIndex: -1, isShuffled: true, shuffledOrder: [])
        precondition(queue.currentSong == nil && !queue.canMove(by: 1, wraps: true))
        defaults.set(Data("invalid".utf8), forKey: "player.playbackSnapshot")
        precondition(persistence.load() == nil)
        persistence.clear()
        precondition(persistence.load() == nil)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeloXWidgetChecks-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = PlaybackWidgetStore(directory: directory)
        let reader = PlaybackWidgetStore(directory: directory)
        precondition(reader.load() == .empty)
        var state = PlaybackWidgetState.empty
        state.songID = 8
        state.title = "第八首"
        state.artist = "Artist"
        state.isLiked = true
        state.artworkData = Data([0, 1, 2, 3])
        try writer.save(state)
        precondition(reader.load() == state)
        try writer.save(.empty)
        precondition(reader.load().artworkData == nil && reader.load().songID == nil)
        try Data("truncated json".utf8).write(to: directory.appendingPathComponent("state.json"))
        precondition(reader.load() == .empty)
        precondition(PlaybackWidgetStore(directory: nil).load() == .empty)
        do {
            try PlaybackWidgetStore(directory: nil).save(state)
            preconditionFailure("Missing app group must be reported to the app")
        } catch {}

        for appID in ["azki.moye.MeloX", "com.example.MeloX"] {
            precondition(PlaybackWidgetStore.appGroupIdentifier(bundleIdentifier: appID)
                         == PlaybackWidgetStore.appGroupIdentifier(bundleIdentifier: appID + ".LyricsWidget"))
        }
        precondition(PlaybackWidgetState.isNowPlayingURL(URL(string: "melox://now-playing")!))
        for invalid in ["https://now-playing", "melox://song/123", "melox://now-playing/123", "melox://now-playing?play=true"] {
            precondition(!PlaybackWidgetState.isNowPlayingURL(URL(string: invalid)!))
        }
        print("Playback widget checks passed: exact resume, queue/shuffle continuity, corrupt data, shared state and routing")
    }
}
