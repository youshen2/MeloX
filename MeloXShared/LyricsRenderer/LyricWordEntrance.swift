import SwiftUI

/// A staggered entrance for a newly shown lyric line: each text run rises
/// into place and fades in slightly after the one before it.
///
/// Renderers apply it per run before drawing, so the entrance composes with
/// the karaoke sweep instead of replacing it. Times are in the same clock as
/// the renderer's `playbackTime`.
struct LyricWordEntrance: Equatable, Sendable {
    /// Renderer time at which the first run starts to enter.
    let startTime: TimeInterval
    /// How long a single run takes to settle.
    var runDuration: TimeInterval = 0.32
    /// Delay between consecutive runs.
    var stagger: TimeInterval = 0.04
    /// Upper bound on the delay of the last run, so long lines still settle
    /// quickly.
    var maximumSpread: TimeInterval = 0.36
    /// Vertical distance a run travels, in points.
    var distance: CGFloat = 10

    /// Renderer time after which every run is in place.
    var endTime: TimeInterval {
        startTime + maximumSpread + runDuration
    }

    func progress(
        runIndex: Int,
        runCount: Int,
        at time: TimeInterval
    ) -> Double {
        let step = runCount > 1
            ? min(stagger, maximumSpread / Double(runCount - 1))
            : 0
        let elapsed = time - startTime - Double(runIndex) * step
        let linear = min(max(elapsed / max(runDuration, 0.001), 0), 1)
        return 1 - pow(1 - linear, 3)
    }

    func apply(
        runIndex: Int,
        runCount: Int,
        at time: TimeInterval,
        to context: inout GraphicsContext
    ) {
        let progress = progress(
            runIndex: runIndex,
            runCount: runCount,
            at: time
        )
        guard progress < 1 else { return }
        context.translateBy(x: 0, y: distance * CGFloat(1 - progress))
        context.opacity *= progress
    }
}

extension Text.Layout {
    /// Number of runs across all lines, used to space entrance staggering.
    var lyricRunCount: Int {
        reduce(0) { $0 + $1.count }
    }
}
