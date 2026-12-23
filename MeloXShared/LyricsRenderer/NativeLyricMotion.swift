import QuartzCore

extension LyricPlaybackTimeline {
    /// The viewport may anticipate the next soloist. Vocal intervals stay
    /// independent so a delayed harmony cannot extend the lead across a rest.
    @MainActor static func nativePosition(
        at time: TimeInterval,
        in lines: [LyricLine],
        anticipates: Bool
    ) -> LyricPlaybackPosition {
        guard lines.contains(where: { $0.isSyllableSynced || $0.backgroundVocal != nil }) else {
            return position(at: time, in: lines)
        }
        var active: Set<LyricLine.ID> = []
        var left: Int?
        var right: Int?
        var upcoming: Int?
        var next = TimeInterval.infinity

        func singing(_ start: Double, _ end: Double) -> Bool {
            guard end > start, end > time else { return false }
            if start > time {
                next = min(next, start)
                return false
            }
            next = min(next, end)
            return true
        }

        for (index, line) in lines.enumerated() {
            let following = index + 1 < lines.count ? lines[index + 1].time : .infinity
            let start = line.syllables.first?.startTime ?? line.time
            let end = line.syllables.last?.endTime
                ?? line.duration.map { line.time + $0 } ?? following
            let lead = singing(start, end)
            var backing = false
            if let vocal = line.backgroundVocal {
                let backingEnd = vocal.syllables.last?.endTime
                    ?? vocal.duration.map { vocal.time + $0 } ?? end
                backing = singing(vocal.syllables.first?.startTime ?? vocal.time, backingEnd)
            }
            if lead || backing { active.insert(line.id) }
            // A long backing voice can remain audible under a newer line.
            // Only the most recently started row on each side owns follow,
            // even after that replacement has finished.
            if start <= time || backing {
                let candidate = lead || backing ? index : nil
                if line.agent?.alignment == .flipped {
                    right = candidate
                } else {
                    left = candidate
                }
            } else if upcoming == nil {
                upcoming = index
            }
        }
        let firstActive = [left, right].compactMap { $0 }.min()
        var focus = firstActive ?? upcoming ?? lines.indices.last
        if anticipates, active.count == 1, let index = firstActive,
           index + 1 < lines.count,
           let cue = followCue(from: lines[index], to: lines[index + 1]) {
            if time >= cue {
                focus = index + 1
            } else {
                next = min(next, cue)
            }
        }
        return LyricPlaybackPosition(
            highlightedLyricID: focus.map { lines[$0].id },
            activeLyricIDs: active,
            nextTransitionTime: next.isFinite ? next : nil
        )
    }

    @MainActor private static func followCue(from line: LyricLine, to next: LyricLine) -> Double? {
        guard line.backgroundVocal == nil, next.backgroundVocal == nil,
              let end = line.syllables.last?.endTime,
              let start = next.syllables.first?.startTime,
              start > line.time, end > line.time,
              start >= end || line.agent?.alignment == next.agent?.alignment else { return nil }
        let spring = AppleMusicLyricsDynamicSpring.parameters(sourceDuration: start - end)
        let animation = CASpringAnimation()
        animation.mass = spring.mass
        animation.stiffness = spring.stiffness
        animation.damping = spring.damping
        let cue = max(start - animation.settlingDuration, end - 0.499)
        return cue < min(start, end) ? cue : nil
    }
}
