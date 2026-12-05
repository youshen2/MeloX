"""Regression tests for lyrics playback clock smoothing, vsync-safe refresh
intervals, bidirectional cascade planning, and continuous emphasis envelopes.

Uses only Python and the Swift command-line tools; no simulator, network or account.
"""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]

COMMON_HARNESS = r"""
import Foundation

func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", line: UInt = #line) {
    precondition(lhs == rhs, "Line \(line): \(message) (\(lhs) != \(rhs))")
}

func assertApprox(_ lhs: Double, _ rhs: Double, tolerance: Double = 1e-6, _ message: String = "", line: UInt = #line) {
    precondition(abs(lhs - rhs) <= tolerance, "Line \(line): \(message) (\(lhs) vs \(rhs), tol \(tolerance))")
}

func testPlaybackClock() {
    var clock = PlaybackTimelineClock()
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    // Initial anchor while playing.
    clock.reanchor(to: 10.0, rate: 1.0, at: t0)
    assertApprox(clock.position(at: t0.addingTimeInterval(0.1), duration: 200), 10.1, tolerance: 1e-9, "exact linear projection")

    // Small ±35ms chunk quantization jitter must be ignored so lyrics don't snap at 10Hz.
    clock.synchronizePeriodic(to: 10.065, rate: 1.0, at: t0.addingTimeInterval(0.1), duration: 200)
    assertApprox(clock.position(at: t0.addingTimeInterval(0.1), duration: 200), 10.1, tolerance: 1e-9, "small negative chunk jitter suppressed")

    clock.synchronizePeriodic(to: 10.235, rate: 1.0, at: t0.addingTimeInterval(0.2), duration: 200)
    assertApprox(clock.position(at: t0.addingTimeInterval(0.2), duration: 200), 10.2, tolerance: 1e-9, "small positive chunk jitter suppressed")

    // Stale backward sample (-120ms, inside discontinuity threshold) must remain strictly monotonic.
    clock.synchronizePeriodic(to: 10.18, rate: 1.0, at: t0.addingTimeInterval(0.3), duration: 200)
    assertApprox(clock.position(at: t0.addingTimeInterval(0.3), duration: 200), 10.3, tolerance: 1e-9, "stale periodic sample never steps backwards")

    // Moderate positive drift (+100ms) blends smoothly (25%) rather than hard-snapping.
    clock.reanchor(to: 10.0, rate: 1.0, at: t0)
    clock.synchronizePeriodic(to: 10.50, rate: 1.0, at: t0.addingTimeInterval(0.4), duration: 200)
    let blended = clock.position(at: t0.addingTimeInterval(0.4), duration: 200)
    assertApprox(blended, 10.425, tolerance: 1e-6, "moderate positive drift blends smoothly by 25%")

    // Large discontinuity (>0.35s) reanchors immediately.
    clock.synchronizePeriodic(to: 42.0, rate: 1.0, at: t0.addingTimeInterval(0.5), duration: 200)
    assertApprox(clock.position(at: t0.addingTimeInterval(0.5), duration: 200), 42.0, tolerance: 1e-9, "large discontinuity reanchors immediately")

    // Rate transition (playing -> paused -> playing) reanchors cleanly.
    clock.synchronizePeriodic(to: 42.5, rate: 0.0, at: t0.addingTimeInterval(1.0), duration: 200)
    assertApprox(clock.position(at: t0.addingTimeInterval(2.0), duration: 200), 42.5, tolerance: 1e-9, "paused rate freezes projection")
    clock.synchronizePeriodic(to: 42.5, rate: 1.0, at: t0.addingTimeInterval(2.0), duration: 200)
    assertApprox(clock.position(at: t0.addingTimeInterval(2.25), duration: 200), 42.75, tolerance: 1e-9, "resumed rate projects cleanly")
}

func testRefreshRates() {
    assertEqual(LyricsRefreshRate.fps120.timelineMinimumInterval, nil, "120 FPS locks directly to ProMotion display link")
    for rate in [LyricsRefreshRate.fps90, .fps60, .fps30] {
        guard let interval = rate.timelineMinimumInterval else {
            fatalError("Expected non-nil interval for \(rate)")
        }
        precondition(interval > 0 && interval < rate.minimumInterval,
                     "Interval \(interval) must stay slightly under 1/\(rate.rawValue) to avoid vsync beat skipping")
    }
}
"""

IOS_MAIN = r"""
@main struct Runner {
    static func main() {
        testPlaybackClock()
        testRefreshRates()

        let mounted = Array(0..<12)

        // Forward tap-seek with origin mounted: passed lines above origin don't consume stagger.
        let forward = AppleMusicLyricsLinePositionPlanner.plan(
            mountedIDsInLyricOrder: mounted,
            currentViewportIDs: Set(2...7),
            targetViewportIDs: Set(4...10),
            animationOriginID: 4,
            contentOffsetDelta: 120
        )
        let forwardByID = Dictionary(uniqueKeysWithValues: forward.map { ($0.id, $0) })
        assertEqual(forwardByID[2]?.order, 0, "passed row above origin")
        assertEqual(forwardByID[4]?.order, 0, "origin row moves immediately")
        assertEqual(forwardByID[5]?.order, 1, "first following row")
        assertApprox(forwardByID[5]?.delay ?? -1, 0.0, "order 1 has 0 delay")
        assertEqual(forwardByID[6]?.order, 2, "second following row")
        assertApprox(forwardByID[6]?.delay ?? -1, 0.05, "order 2 has 50ms delay")
        assertApprox(forwardByID[7]?.delay ?? -1, 0.10, "order 3 has 100ms delay")

        // Reverse tap-seek with origin mounted: must cascade ALL participating rows bottom-to-top.
        let reverse = AppleMusicLyricsLinePositionPlanner.plan(
            mountedIDsInLyricOrder: mounted,
            currentViewportIDs: Set(4...10),
            targetViewportIDs: Set(2...7),
            animationOriginID: 6,
            contentOffsetDelta: -120
        )
        let reverseByID = Dictionary(uniqueKeysWithValues: reverse.map { ($0.id, $0) })
        assertEqual(reverseByID[10]?.order, 0, "bottom-most visible row leads reverse cascade")
        assertEqual(reverseByID[9]?.order, 1, "second from bottom")
        assertApprox(reverseByID[9]?.delay ?? -1, 0.0, "reverse order 1 delay")
        assertEqual(reverseByID[8]?.order, 2, "third from bottom")
        assertApprox(reverseByID[8]?.delay ?? -1, 0.025, "reverse order 2 delay (25ms)")
        assertEqual(reverseByID[6]?.order, 4, "origin row participates in bottom-to-top wave")
        assertApprox(reverseByID[6]?.delay ?? -1, 0.075, "origin row reverse delay")
        assertEqual(reverseByID[2]?.order, 8, "top-most visible row trails reverse cascade")

        print("PASS: iOS clock smoothing, refresh cadence, and bidirectional cascade planner")
    }
}
"""

MACOS_MAIN = r"""
nonisolated struct AppleMusicLyricsMotionProfile {
    let forwardCascadeDelay: TimeInterval
    let reverseCascadeDelay: TimeInterval
    static let macOS26_6 = Self(forwardCascadeDelay: 0.05, reverseCascadeDelay: 0.025)
}

@main struct Runner {
    static func main() {
        testPlaybackClock()
        testRefreshRates()

        let mounted = Array(0..<12)

        let forward = AppleMusicLyricsLinePositionPlanner.plan(
            mountedIDsInLyricOrder: mounted,
            currentViewportIDs: Set(2...7),
            targetViewportIDs: Set(4...10),
            animationOriginID: 4,
            contentOffsetDelta: 120
        )
        let forwardByID = Dictionary(uniqueKeysWithValues: forward.map { ($0.id, $0) })
        assertEqual(forwardByID[4]?.order, 0)
        assertEqual(forwardByID[5]?.order, 1)
        assertApprox(forwardByID[6]?.delay ?? -1, 0.05)

        // Reverse tap-seek on macOS must also cascade bottom-to-top even when animationOriginID is passed.
        let reverse = AppleMusicLyricsLinePositionPlanner.plan(
            mountedIDsInLyricOrder: mounted,
            currentViewportIDs: Set(4...10),
            targetViewportIDs: Set(2...7),
            animationOriginID: 6,
            contentOffsetDelta: -120
        )
        let reverseByID = Dictionary(uniqueKeysWithValues: reverse.map { ($0.id, $0) })
        assertEqual(reverseByID[10]?.order, 0, "bottom-most row leads macOS reverse cascade")
        assertEqual(reverseByID[8]?.order, 2, "rows below previous focus stagger instead of all getting order 0")
        assertApprox(reverseByID[8]?.delay ?? -1, 0.025)
        assertEqual(reverseByID[2]?.order, 8)

        print("PASS: macOS clock smoothing, refresh cadence, and bidirectional cascade planner")
    }
}
"""

MELISMA_MOTION_HARNESS = r"""
import Foundation

public enum LyricsProfile { case upstream, currentPlayer }

@main struct Runner {
    static func main() {
        let env = EmphasisEnvelope(
            start: 10.0,
            duration: 2.0,
            characters: 4,
            anchorCharacters: 4,
            isLast: false,
            isBackground: false,
            lineEnd: 12.5
        )
        let samples = (0...200).map { step -> EmphasisSample in
            let t = 9.6 + Double(step) * (2.4 / 200.0)
            return env.sample(t, character: 0, fontSize: 32, radiusScale: 1)
        }
        var maxScaleSecondDiff = 0.0
        var maxFloatSecondDiff = 0.0
        for i in 1..<(samples.count - 1) {
            let sDiff = abs(samples[i + 1].scale - 2.0 * samples[i].scale + samples[i - 1].scale)
            let fDiff = abs(samples[i + 1].floatY - 2.0 * samples[i].floatY + samples[i - 1].floatY)
            if sDiff > maxScaleSecondDiff { maxScaleSecondDiff = sDiff }
            if fDiff > maxFloatSecondDiff { maxFloatSecondDiff = fDiff }
        }
        precondition(maxScaleSecondDiff < 0.005, "Emphasis scale must be smooth (maxScaleSecondDiff=\(maxScaleSecondDiff))")
        precondition(maxFloatSecondDiff < 0.05, "Emphasis floatY must be smooth (maxFloatSecondDiff=\(maxFloatSecondDiff))")
        print("PASS: MobileMelismaKit EmphasisEnvelope continuous curve smoothness")
    }
}
"""


class LyricsSmoothnessAndCascadeTests(unittest.TestCase):
    def _compile_and_run(self, sources, harness_code, extra_flags=()):
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory) / "Harness.swift"
            harness.write_text(harness_code)
            executable = Path(directory) / "regression"
            cmd = [
                "xcrun", "swiftc", "-swift-version", "5",
                "-O", "-parse-as-library",
                *extra_flags,
                *[str(path) for path in sources],
                str(harness),
                "-o", str(executable),
            ]
            build = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(executable)], capture_output=True, text=True, timeout=15)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            print(run.stdout.strip())

    def test_ios_clock_refresh_and_planner(self):
        self._compile_and_run(
            [
                ROOT / "MeloX/Core/Playback/Session/PlaybackTimelineClock.swift",
                ROOT / "MeloX/Core/Settings/Lyrics/LyricsRefreshRate.swift",
                ROOT / "MeloX/Core/Lyrics/AppleMusicLyricsLinePositionPlanner.swift",
            ],
            COMMON_HARNESS + IOS_MAIN,
            extra_flags=("-default-isolation", "MainActor"),
        )

    def test_macos_clock_refresh_and_planner(self):
        self._compile_and_run(
            [
                ROOT / "MeloXDesktop/Core/Playback/Session/PlaybackTimelineClock.swift",
                ROOT / "MeloXDesktop/Core/Settings/Lyrics/LyricsRefreshRate.swift",
                ROOT / "MeloXDesktop/Core/Lyrics/AppleMusicLyricsLinePositionPlanner.swift",
            ],
            COMMON_HARNESS + MACOS_MAIN,
            extra_flags=("-default-isolation", "MainActor"),
        )

    def test_melisma_continuous_emphasis_envelope(self):
        self._compile_and_run(
            [
                ROOT / "vendor/MeloXLyricsRenderer/Sources/MobileMelismaKit/Motion.swift",
            ],
            MELISMA_MOTION_HARNESS,
        )


if __name__ == "__main__":
    unittest.main()
