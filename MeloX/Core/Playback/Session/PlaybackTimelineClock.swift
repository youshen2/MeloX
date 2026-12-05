import Foundation

/// Smoothly projects playback time between actual engine samples. Explicit
/// state changes and seeks reanchor immediately, while periodic engine samples
/// suppress sub-buffer quantization jitter so lyrics advance monotonically.
struct PlaybackTimelineClock: Sendable {
    private enum PeriodicDriftMetrics {
        /// AudioStreaming advances `framesState.played` in discrete render
        /// buffer chunks (~23–46ms). Ignoring noise inside this deadband avoids
        /// 10Hz micro-snaps during word-by-word glyph animations.
        static let jitterDeadband: TimeInterval = 0.045
        /// Only discontinuities beyond this window force a hard reanchor during
        /// steady periodic playback.
        static let hardReanchorThreshold: TimeInterval = 0.35
        /// Fraction of positive drift absorbed per periodic sample.
        static let forwardCorrectionGain: Double = 0.25
        /// Lag above which we gently hold the monotonic anchor forward so audio
        /// catches up without ever moving lyrics backwards.
        static let backwardHoldThreshold: TimeInterval = 0.10
        static let backwardHoldGain: Double = 0.25
        static let maximumBackwardHold: TimeInterval = 0.03
    }

    private var anchorPosition: TimeInterval = 0
    private var anchorDate = Date()
    private var playbackRate: Double = 0

    mutating func reanchor(
        to position: TimeInterval,
        rate: Double,
        at date: Date = Date()
    ) {
        anchorPosition = position.isFinite
            ? max(position, 0)
            : 0
        playbackRate = rate.isFinite
            ? max(rate, 0)
            : 0
        anchorDate = date
    }

    mutating func synchronizePeriodic(
        to position: TimeInterval,
        rate: Double,
        at date: Date = Date(),
        duration: TimeInterval
    ) {
        let measured = position.isFinite ? max(position, 0) : 0
        let normalizedRate = rate.isFinite ? max(rate, 0) : 0
        guard normalizedRate > 0,
              playbackRate > 0,
              abs(normalizedRate - playbackRate) < 0.001 else {
            reanchor(to: measured, rate: normalizedRate, at: date)
            return
        }

        let predicted = self.position(at: date, duration: duration)
        let delta = measured - predicted
        if abs(delta) <= PeriodicDriftMetrics.jitterDeadband {
            return
        }
        if abs(delta) > PeriodicDriftMetrics.hardReanchorThreshold {
            reanchor(to: measured, rate: normalizedRate, at: date)
            return
        }

        if delta > 0 {
            let corrected = predicted
                + delta * PeriodicDriftMetrics.forwardCorrectionGain
            reanchor(to: corrected, rate: normalizedRate, at: date)
        } else if -delta > PeriodicDriftMetrics.backwardHoldThreshold {
            // Keep the projected timeline monotonic: briefly hold at the
            // current predicted position instead of stepping lyrics backwards.
            let holdDuration = min(
                (-delta - PeriodicDriftMetrics.backwardHoldThreshold)
                    * PeriodicDriftMetrics.backwardHoldGain,
                PeriodicDriftMetrics.maximumBackwardHold
            )
            anchorPosition = predicted
            playbackRate = normalizedRate
            anchorDate = date.addingTimeInterval(holdDuration)
        }
    }

    func position(
        at date: Date = Date(),
        duration: TimeInterval
    ) -> TimeInterval {
        let elapsed = max(
            date.timeIntervalSince(anchorDate),
            0
        )
        let estimated = max(
            anchorPosition + elapsed * playbackRate,
            0
        )
        guard duration.isFinite, duration > 0 else {
            return estimated
        }
        return min(estimated, duration)
    }
}
