import AudioToolbox
import AVFoundation
import os
import QuartzCore

/// Band levels for MelismaKit's backdrop, each in `0...1`.
nonisolated struct PlaybackBeatLevels: Equatable, Sendable {
    static let zero = PlaybackBeatLevels()

    var bass: Float = 0
    var lowMid: Float = 0
    var midHigh: Float = 0
    var presence: Float = 0
}

/// Follows individual hits. `PlaybackAudioSpectrumAnalyzer` holds its bands for
/// Music's own backdrop, which leaves a loud song almost level between beats.
///
/// Fed from the render thread, just before the audio is heard, so the work per
/// sample is a few one-pole filters and nothing here allocates or waits.
nonisolated final class PlaybackBeatEnvelope: Sendable {
    private static let windowFrames = 512
    private static let capacity = 96
    private static let staleAfter = 0.5
    /// Covers one display frame, so a short hit is never skipped.
    private static let readSpan = 0.02
    /// Seconds in which the range adapts to a louder or quieter passage.
    private static let adaptationTime: Float = 3

    private struct Window {
        var time = -Double.infinity
        var levels = PlaybackBeatLevels.zero
    }

    private struct State {
        var isEnabled = false
        var windows = [Window](repeating: Window(), count: PlaybackBeatEnvelope.capacity)
        var next = 0

        var sampleRate = 0.0
        var filters = SIMD4<Float>.zero
        var floor = SIMD4<Float>.zero
        var peak = SIMD4<Float>.zero
        var bassAverage: Float = 0
        var hasRange = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setEnabled(_ isEnabled: Bool) {
        state.withLock {
            guard $0.isEnabled != isEnabled else { return }
            $0 = State()
            $0.isEnabled = isEnabled
        }
    }

    /// `latency` is the time between rendering a sample and hearing it.
    func levels(at now: TimeInterval, latency: TimeInterval) -> PlaybackBeatLevels {
        state.withLock { state in
            let target = now - latency
            var latest = Window()
            var bass: Float = 0
            for window in state.windows where window.time <= target {
                if window.time > latest.time { latest = window }
                if window.time > target - Self.readSpan { bass = max(bass, window.levels.bass) }
            }
            guard target - latest.time < Self.staleAfter else { return .zero }
            latest.levels.bass = max(bass, latest.levels.bass)
            return latest.levels
        }
    }

    /// Called on the render thread. Skips a buffer rather than wait for a reader.
    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int, sampleRate: Double, now: TimeInterval) {
        nonisolated(unsafe) let buffers = UnsafeMutableAudioBufferListPointer(list)
        _ = state.withLockIfAvailable { state in
            guard state.isEnabled, frames > 0, sampleRate > 0,
                  let first = buffers.first, let left = first.mData?.assumingMemoryBound(to: Float.self)
            else { return }
            let stride = max(1, Int(first.mNumberChannels))
            guard Int(first.mDataByteSize) >= frames * stride * MemoryLayout<Float>.stride else { return }
            var right = left
            if stride > 1 {
                right = left + 1
            } else if buffers.count > 1, buffers[1].mDataByteSize >= first.mDataByteSize,
                      let data = buffers[1].mData {
                right = data.assumingMemoryBound(to: Float.self)
            }
            if state.sampleRate != sampleRate {
                state.sampleRate = sampleRate
                state.filters = .zero
                state.hasRange = false
            }
            let count = max(1, (frames + Self.windowFrames / 2) / Self.windowFrames)
            for index in 0..<count {
                let range = (frames * index / count)..<(frames * (index + 1) / count)
                let levels = Self.measure(left, right, stride: stride, range: range, state: &state)
                state.windows[state.next] = Window(
                    time: now + Double(range.lowerBound) / sampleRate, levels: levels
                )
                state.next = (state.next + 1) % Self.capacity
            }
        }
    }

    private static func measure(
        _ left: UnsafeMutablePointer<Float>,
        _ right: UnsafeMutablePointer<Float>,
        stride: Int,
        range: Range<Int>,
        state: inout State
    ) -> PlaybackBeatLevels {
        let rate = Float(state.sampleRate)
        func coefficient(_ cutoff: Float) -> Float { 1 - exp(-2 * .pi * cutoff / rate) }
        // Two poles at 110 Hz keep voices out of the bass band.
        let coefficients = SIMD4<Float>(coefficient(110), coefficient(110), coefficient(550), coefficient(2_400))
        var filters = state.filters
        var power = SIMD4<Float>.zero
        for index in range {
            var sample = (left[index * stride] + right[index * stride]) * 0.5
            if !sample.isFinite { sample = 0 }
            filters.x += coefficients.x * (sample - filters.x)
            filters.y += coefficients.y * (filters.x - filters.y)
            filters.z += coefficients.z * (sample - filters.z)
            filters.w += coefficients.w * (sample - filters.w)
            let bands = SIMD4<Float>(
                filters.y, filters.z - filters.y, filters.w - filters.z, sample - filters.w
            )
            power += bands * bands
        }
        state.filters = filters
        power /= Float(range.count)

        let amplitude = power.squareRoot()
        var level = SIMD4<Float>.zero
        for band in 0..<4 { level[band] = log1p(amplitude[band] * 24) / log1p(24) }
        if !state.hasRange {
            state.hasRange = true
            state.floor = level
            state.peak = level
            state.bassAverage = amplitude.x
        }
        let duration = Float(range.count) / rate
        let drift = 1 - exp(-duration / adaptationTime)
        state.floor = pointwiseMin(level, state.floor + (level - state.floor) * drift)
        state.peak = pointwiseMax(level, state.peak + (level - state.peak) * drift)
        // The minimum range keeps quiet passages calm.
        let span = pointwiseMax(state.peak - state.floor, SIMD4(repeating: 0.12))
        let relative = (level - state.floor) / span

        // A held bass note fills the range too. Only its onset counts in full.
        let rise = max(0, amplitude.x - state.bassAverage)
        let onset = min(1, rise / max(0.005, state.bassAverage * 0.7))
        state.bassAverage += (1 - exp(-duration / 0.2)) * (amplitude.x - state.bassAverage)
        // A voice leaks a little into the bass band. It is not a beat.
        let dominance = power.x / max(power.x + power.y, 1e-12)
        let confidence = min(1, max(0, (dominance - 0.08) / 0.17))
        return PlaybackBeatLevels(
            bass: relative.x * (0.4 + 0.6 * onset) * confidence,
            lowMid: relative.y,
            midHigh: relative.z,
            presence: relative.w
        )
    }
}

/// Feeds an envelope with what an audio unit renders. AVAudioEngine's taps hand
/// over about 100 ms at a time, which is far too late for a visible beat.
nonisolated final class PlaybackBeatTap {
    private final class Context {
        let envelope: PlaybackBeatEnvelope
        let sampleRate: Double

        init(envelope: PlaybackBeatEnvelope, sampleRate: Double) {
            self.envelope = envelope
            self.sampleRate = sampleRate
        }
    }

    private static let callback: AURenderCallback = { reference, flags, _, bus, frames, data in
        guard bus == 0, flags.pointee.contains(.unitRenderAction_PostRender), let data else { return noErr }
        let context = Unmanaged<Context>.fromOpaque(reference).takeUnretainedValue()
        context.envelope.process(
            data, frames: Int(frames), sampleRate: context.sampleRate, now: CACurrentMediaTime()
        )
        return noErr
    }

    private let node: AVAudioUnit
    private let context: Context

    init?(node: AVAudioUnit, envelope: PlaybackBeatEnvelope) {
        let format = node.outputFormat(forBus: 0)
        guard format.commonFormat == .pcmFormatFloat32, format.sampleRate > 0 else { return nil }
        self.node = node
        context = Context(envelope: envelope, sampleRate: format.sampleRate)
        guard AudioUnitAddRenderNotify(
            node.audioUnit, Self.callback, Unmanaged.passUnretained(context).toOpaque()
        ) == noErr else { return nil }
    }

    deinit {
        AudioUnitRemoveRenderNotify(
            node.audioUnit, Self.callback, Unmanaged.passUnretained(context).toOpaque()
        )
    }
}
