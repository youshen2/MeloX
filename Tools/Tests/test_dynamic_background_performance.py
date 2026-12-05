"""Regression tests for dynamic background optimizations:
- Precomputed FlowingLightMotionField channel equivalence (iOS + macOS)
- iOS AppleMusicBackdropShader CPU uniform precomputation
- macOS DesktopAppleMusicBackdropShader R(-2θ) + R(-θ)t algebraic equivalence
- macOS DesktopAppleMusicWarpField 65x65x33 16-bit sRGB GPU texture generation
- iOS SharedPlaybackAudioSpectrum consumer gating (skips DSP when inactive)

Uses only Python and the Swift command-line tools; no simulator, network or account.
"""

from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]

IOS_BACKGROUND_HARNESS = r"""
import AVFoundation
import Foundation

func assertApprox(_ lhs: Double, _ rhs: Double, tol: Double = 1e-6, _ msg: String = "", line: UInt = #line) {
    precondition(abs(lhs - rhs) <= tol, "Line \(line): \(msg) (\(lhs) vs \(rhs))")
}

func referenceMotionValue(songID: Int, phase: Double, channel: Int) -> Double {
    let seed = UInt64(bitPattern: Int64(songID))
    func random(_ ch: Int) -> Double {
        var value = seed &+ UInt64(truncatingIfNeeded: ch) &* 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(value & 0x001F_FFFF_FFFF_FFFF) / Double(0x001F_FFFF_FFFF_FFFF)
    }
    let f1 = 0.42 + random(channel * 7) * 0.24
    let f2 = 0.83 + random(channel * 7 + 1) * 0.38
    let f3 = 1.37 + random(channel * 7 + 2) * 0.54
    let p1 = random(channel * 7 + 3) * .pi * 2
    let p2 = random(channel * 7 + 4) * .pi * 2
    let p3 = random(channel * 7 + 5) * .pi * 2
    return sin(phase * f1 + p1) * 0.54 + sin(phase * f2 + p2) * 0.29 + cos(phase * f3 + p3) * 0.17
}

@main struct Runner {
    static func main() {
        // 1. FlowingLightMotionField precomputed channels match reference bit-for-bit.
        for songID in [0, 42, 1_987_654_321] {
            let field = FlowingLightMotionField(songID: songID)
            for channel in 0..<15 {
                for phase in [0.0, 1.25, 37.8] {
                    assertApprox(
                        field.value(at: phase, channel: channel),
                        referenceMotionValue(songID: songID, phase: phase, channel: channel),
                        tol: 1e-12,
                        "FlowingLightMotionField song=\(songID) ch=\(channel)"
                    )
                }
            }
        }

        // 2. AppleMusicBackdropShader precomputed uniforms match direct formulas.
        let spectrum = PlaybackAudioSpectrumSnapshot(low: 0.6, mid: 0.3, high: 0.8, overall: 0.5)
        let u = AppleMusicBackdropShader.frameUniforms(
            time: 123.45,
            spectrum: spectrum,
            saturation: 1.0,
            motionIntensity: 1.2
        )
        let eff = 123.45 * 1.2
        assertApprox(Double(u.cos0), cos(-eff * 2 * .pi / 120.0), tol: 1e-5)
        assertApprox(Double(u.sin0), sin(-eff * 2 * .pi / 120.0), tol: 1e-5)
        assertApprox(Double(u.cos1), cos(-eff * 2 * .pi / 70.0), tol: 1e-5)
        assertApprox(Double(u.sin1), sin(-eff * 2 * .pi / 70.0), tol: 1e-5)
        assertApprox(Double(u.cos2), cos(-eff * 2 * .pi / 90.0), tol: 1e-5)
        assertApprox(Double(u.sin2), sin(-eff * 2 * .pi / 90.0), tol: 1e-5)
        let expectedScale = 1.0 + pow(0.6 * 0.9 + 0.3 * 0.1, 2.0) * 0.33
        assertApprox(Double(u.inverseAudioScale), 1.0 / expectedScale, tol: 1e-5)
        assertApprox(Double(u.contrast), 1.0 + 0.6 * 0.076, tol: 1e-5)
        assertApprox(Double(u.effectiveSaturation), 1.0 + 0.8 * 0.166, tol: 1e-5)
        assertApprox(Double(u.warpMix), (sin(123.45 / 3.5) + 1.0) * 0.5, tol: 1e-5)

        // 3. SharedPlaybackAudioSpectrum gating skips DSP when inactive.
        let shared = SharedPlaybackAudioSpectrum()
        precondition(!shared.isEnabled, "Spectrum analysis must default to disabled")
        let analyzer = PlaybackAudioSpectrumAnalyzer(sharedSpectrum: shared)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
        buffer.frameLength = 1024
        for ch in 0..<2 {
            let ptr = buffer.floatChannelData![ch]
            for i in 0..<1024 { ptr[i] = 0.8 * sin(Float(i) * 0.05) }
        }
        analyzer.process(buffer: buffer)
        precondition(shared.snapshot() == .zero, "Disabled spectrum analyzer must not publish samples")

        shared.setEnabled(true)
        for _ in 0..<15 { analyzer.process(buffer: buffer) }
        precondition(shared.snapshot().overall > 0, "Enabled spectrum analyzer should publish non-zero energy")

        shared.setEnabled(false)
        precondition(shared.snapshot() == .zero, "Disabling spectrum analyzer must clear published snapshot")

        print("PASS: iOS motion field, backdrop uniforms, and spectrum DSP gating")
    }
}
"""

MACOS_BACKGROUND_HARNESS = r"""
import CoreGraphics
import Foundation

func assertApprox(_ lhs: Double, _ rhs: Double, tol: Double = 1e-5, _ msg: String = "", line: UInt = #line) {
    precondition(abs(lhs - rhs) <= tol, "Line \(line): \(msg) (\(lhs) vs \(rhs))")
}

func inverseRotate(_ p: SIMD2<Double>, cos c: Double, sin s: Double) -> SIMD2<Double> {
    SIMD2(p.x * c + p.y * s, p.y * c - p.x * s)
}

@main struct Runner {
    static func main() {
        // 1. DesktopFlowingLightMotionField determinism & boundedness.
        let fA = DesktopFlowingLightMotionField(songID: 2026)
        let fB = DesktopFlowingLightMotionField(songID: 2026)
        precondition(fA == fB)
        for ch in 0..<13 {
            let v = fA.value(at: 4.5, channel: ch)
            precondition(v >= -1.01 && v <= 1.01)
            assertApprox(v, fB.value(at: 4.5, channel: ch), tol: 1e-12)
        }

        // 2. Algebraic equivalence: R(-θ)(R(-θ)p - t) == R(-2θ)p - R(-θ)t.
        let time = 87.65
        let intensity = 1.1
        let speed = 0.5 / intensity
        let transforms = DesktopAppleMusicBackdropShader.layerTransforms(at: time, motionIntensity: intensity)
        let size = SIMD2<Double>(1440, 900)
        let side = max(size.x, size.y)
        let p = SIMD2<Double>(210, -145)

        func refUV(period: Double, t: SIMD2<Double>, denom: Double) -> SIMD2<Double> {
            let a = time.truncatingRemainder(dividingBy: period * speed) * 2 * .pi / (period * speed)
            let c = cos(a), s = sin(a)
            let step1 = inverseRotate(p, cos: c, sin: s) - t * size.x * 0.5
            let step2 = inverseRotate(step1, cos: c, sin: s)
            return step2 / denom + SIMD2(repeating: 0.5)
        }

        let ref0 = refUV(period: 120, t: .zero, denom: hypot(size.x, size.y))
        let opt0 = inverseRotate(p, cos: Double(transforms.cos2Theta0), sin: Double(transforms.sin2Theta0)) / hypot(size.x, size.y) + SIMD2(repeating: 0.5)
        assertApprox(opt0.x, ref0.x, tol: 1e-4, "layer 0 U")
        assertApprox(opt0.y, ref0.y, tol: 1e-4, "layer 0 V")

        let ref1 = refUV(period: 90, t: SIMD2(-0.5, -0.7), denom: side)
        let opt1 = (inverseRotate(p, cos: Double(transforms.cos2Theta1), sin: Double(transforms.sin2Theta1)) - SIMD2(Double(transforms.rotatedOffset1X), Double(transforms.rotatedOffset1Y)) * size.x * 0.5) / side + SIMD2(repeating: 0.5)
        assertApprox(opt1.x, ref1.x, tol: 1e-4, "layer 1 U")
        assertApprox(opt1.y, ref1.y, tol: 1e-4, "layer 1 V")

        let ref2 = refUV(period: 70, t: SIMD2(-0.95, 0.7), denom: side)
        let opt2 = (inverseRotate(p, cos: Double(transforms.cos2Theta2), sin: Double(transforms.sin2Theta2)) - SIMD2(Double(transforms.rotatedOffset2X), Double(transforms.rotatedOffset2Y)) * size.x * 0.5) / side + SIMD2(repeating: 0.5)
        assertApprox(opt2.x, ref2.x, tol: 1e-4, "layer 2 U")
        assertApprox(opt2.y, ref2.y, tol: 1e-4, "layer 2 V")

        // 3. DesktopAppleMusicWarpField 65x65x33 16-bit sRGB GPU texture generation.
        let identityField = DesktopAppleMusicWarpField.identity
        precondition(identityField.texture.width == 2 && identityField.texture.height == 2)
        precondition(identityField.texture.bitsPerComponent == 16)
        precondition(identityField.texture.colorSpace?.name == CGColorSpace.sRGB)

        let mesh = DesktopAppleMusicPinchMeshStore.mesh(at: 0)
        let built = DesktopAppleMusicWarpFieldCache.makeField(for: mesh)
        precondition(built.dimension == 65 && built.phaseCount == 33)
        precondition(built.texture.width == 65 && built.texture.height == 65 * 33)
        precondition(built.texture.bitsPerComponent == 16)
        precondition(built.texture.colorSpace?.name == CGColorSpace.sRGB)

        print("PASS: macOS motion field, single-rotation layer math, and 65x65x33 GPU warp texture")
    }
}
"""


class DynamicBackgroundPerformanceTests(unittest.TestCase):
    def _compile_and_run(self, sources, harness_code):
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory) / "Harness.swift"
            harness.write_text(harness_code)
            executable = Path(directory) / "regression"
            cmd = [
                "xcrun", "swiftc", "-swift-version", "5",
                "-O", "-parse-as-library",
                "-default-isolation", "MainActor",
                *[str(path) for path in sources],
                str(harness),
                "-o", str(executable),
            ]
            build = subprocess.run(cmd, capture_output=True, text=True)
            self.assertEqual(build.returncode, 0, build.stderr)
            run = subprocess.run([str(executable)], capture_output=True, text=True, timeout=20)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            print(run.stdout.strip())

    def test_ios_dynamic_background_optimizations(self):
        self._compile_and_run(
            [
                ROOT / "MeloX/Core/Playback/Analysis/PlaybackAudioSpectrum.swift",
                ROOT / "MeloX/Features/Player/NowPlaying/FlowingLightMotionField.swift",
                ROOT / "MeloX/Features/Player/NowPlaying/AppleMusicBackdrop/AppleMusicBackdropShader.swift",
            ],
            IOS_BACKGROUND_HARNESS,
        )

    def test_macos_dynamic_background_optimizations(self):
        self._compile_and_run(
            [
                ROOT / "MeloXDesktop/Features/Player/Background/DesktopFlowingLightMotionField.swift",
                ROOT / "MeloXDesktop/Features/Player/Background/AppleMusicBackdrop/DesktopAppleMusicPinchMesh.swift",
                ROOT / "MeloXDesktop/Features/Player/Background/AppleMusicBackdrop/DesktopAppleMusicWarpField.swift",
                ROOT / "MeloXDesktop/Features/Player/Background/AppleMusicBackdrop/DesktopAppleMusicBackdropShader.swift",
            ],
            MACOS_BACKGROUND_HARNESS,
        )


if __name__ == "__main__":
    unittest.main()
