import Foundation

nonisolated struct LocalPlaybackEvent: Sendable {
    enum Kind: String, Sendable { case played, skipped }
    var sessionID: UUID
    var playbackID: Int64
    var kind: Kind
    var date: Date
    var key: String { sessionID.uuidString + ":" + kind.rawValue }
}

/// Counts listened time from clock intervals. Seeking and paused time do not count as listening.
nonisolated struct LocalPlaybackStatistics {
    private struct Session {
        var id = UUID()
        var track: Int64
        var duration: Double
        var position: Double
        var date: Date
        var rate = 0.0
        var listened = 0.0
        var counted = false
    }
    private var session: Session?
    mutating func begin(_ track: Int64, duration: Double, position: Double, at date: Date) {
        guard LocalLibraryStore.playbackIDs.contains(track) else { session = nil; return }
        if session?.track == track { resetClock(position: position, at: date); return }
        session = Session(track: track, duration: duration, position: position, date: date)
    }
    mutating func resetClock(position: Double, at date: Date) {
        session?.position = position; session?.date = date; session?.rate = 0
    }
    mutating func sample(position: Double, rate: Double, at date: Date, discontinuity: Bool) -> [LocalPlaybackEvent] {
        guard var current = session else { return [] }
        let elapsed = date.timeIntervalSince(current.date)
        let delta = position - current.position
        if !discontinuity, current.rate > 0, elapsed > 0, elapsed < 5, delta > 0, delta <= elapsed * 2 + 0.5 {
            current.listened += min(delta, elapsed * current.rate)
        }
        current.date = date; current.position = position; current.rate = rate
        var events: [LocalPlaybackEvent] = []
        let threshold = min(30, current.duration / 2)
        if !current.counted, threshold > 0, current.listened >= threshold {
            current.counted = true
            events = [LocalPlaybackEvent(sessionID: current.id, playbackID: current.track, kind: .played, date: date)]
        }
        session = current
        return events
    }
    mutating func finish(manuallySkipped: Bool, at date: Date) -> [LocalPlaybackEvent] {
        defer { session = nil }
        guard let current = session, manuallySkipped, current.listened > 0,
              current.duration > 0, current.position < current.duration * 0.9 else { return [] }
        return [LocalPlaybackEvent(sessionID: current.id, playbackID: current.track, kind: .skipped, date: date)]
    }
}
