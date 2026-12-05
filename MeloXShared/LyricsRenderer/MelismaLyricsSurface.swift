import SwiftUI
import MeloXLyricsRenderer
#if os(iOS)
import MobileMelismaKit
#else
import MelismaKit
#endif

struct MelismaLyricsSurface {
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lines: [LyricLine]
    let player: PlayerStore
    let settings: AppSettings
    let active: Bool
    let foreground: Color
    var allowsBlur = true

    final class Coordinator {
        var lines: [LyricLine] = []
        var hasWordTiming = false
        var duration: TimeInterval = 0
        var seekRevision: Int?
        var lyricTapRevision: Int?

        func hasSameLines(as candidate: [LyricLine]) -> Bool {
            guard lines.count == candidate.count else { return false }
            let sameStorage = lines.withUnsafeBufferPointer { lhs in
                candidate.withUnsafeBufferPointer { rhs in
                    lhs.baseAddress == rhs.baseAddress
                }
            }
            if sameStorage { return true }
            return lines == candidate
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private func update(_ view: RendererView, state: Coordinator) {
        let becameVisible = active && !view.automaticDisplayUpdates
        if active != view.automaticDisplayUpdates { view.automaticDisplayUpdates = active }
        guard active else { return }

        let color = foreground.resolve(in: environment)
        func ink(_ alpha: Double) -> RendererColor {
            RendererColor(Double(color.red), Double(color.green), Double(color.blue), alpha: alpha * Double(color.opacity))
        }
        var config = RendererConfiguration()
        #if os(iOS)
        // The player already applies the lyric advance to the playback clock.
        // Follow the authored intervals and release each voice when it ends.
        config.timing.enabled = false
        config.preserveCompletedHighlight = false
        #endif
        config.fontSize = settings.lyricsFontSize
        config.showTranslation = settings.lyricsTranslationEnabled
        config.showRomanization = settings.lyricsRomanizationEnabled
        config.lineTimingOnly = !settings.lyricsWordByWord
        config.spring = !reduceMotion
        config.scale = !reduceMotion
        let profile = settings.appleMusicLyricsMotionProfile
        config.motion.blurRadius = profile?.nonFocusedBlurRadius ?? settings.lyricsBlurIntensity
        config.motion.maximumBlurRadius = profile?.maximumNonFocusedBlurRadius ?? (2 * settings.lyricsBlurIntensity)
        config.motion.blurTransition = profile?.focusBlurTransitionDuration ?? 0.12
        config.blur = allowsBlur && !reduceMotion && config.motion.blurRadius > 0
        config.glow = settings.lyricsGlowEnabled && !reduceMotion
        config.translationFontSize = config.fontSize * settings.lyricsTranslationFontScale
        config.palette.mainActive = ink(1)
        config.palette.mainInactive = ink(0.58)
        config.palette.lineTimingInactive = ink(0.58)
        config.palette.translation = ink(settings.lyricsTranslationOpacity)
        config.palette.lineTimingSubInactive = ink(0.56)
        config.palette.backgroundActive = ink(0.86)
        config.palette.backgroundInactive = ink(0.55)
        config.palette.backgroundKaraoke = ink(0.9)
        if view.configuration != config { view.configuration = config }
        // The renderer interpolates between the player's published clock samples.
        _ = player.progress
        let changed = !state.hasSameLines(as: lines)
        if changed { state.hasWordTiming = lines.contains(where: \.isSyllableSynced) }
        let advance = settings.effectiveLyricsAdvanceTime(hasSyllableSyncedLyrics: state.hasWordTiming)
        view.onSeek = settings.lyricsTapToSeek ? { [weak view] target in
            player.seek(to: target)
            state.lyricTapRevision = player.seekRevision
            state.seekRevision = player.seekRevision
            let targetTime = max(0, target + advance)
            if let view {
                _ = view.synchronize(
                    time: targetTime,
                    playing: player.isPlaying,
                    seek: true,
                    motion: reduceMotion ? .immediate : .cascade
                )
                if !player.isPlaying && !view.bounds.isEmpty {
                    view.render(at: CACurrentMediaTime())
                }
            }
        } : nil
        let time = max(0, player.estimatedProgress() + advance)
        let playing = player.isPlaying
        let duration = Double(player.currentSong?.durationMS ?? 0) / 1000
        if changed || state.duration != duration {
            state.lines = lines
            state.duration = duration
            view.install(document: RendererDocument(lines: lines, duration: duration), time: time, playing: playing)
        } else {
            let seek = becameVisible || state.seekRevision != player.seekRevision
            let lyricTap = !becameVisible && seek && state.lyricTapRevision == player.seekRevision
            _ = view.synchronize(time: time, playing: playing, seek: seek, motion: lyricTap && !reduceMotion ? .cascade : .immediate)
            if seek && !playing && !view.bounds.isEmpty {
                view.render(at: CACurrentMediaTime())
            }
        }
        state.seekRevision = player.seekRevision
    }
}

#if os(iOS)
extension MelismaLyricsSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> RendererView { RendererView(frame: .zero) }
    func updateUIView(_ view: RendererView, context: Context) { update(view, state: context.coordinator) }
    static func dismantleUIView(_ view: RendererView, coordinator: Coordinator) { view.releaseRenderingResources() }
}
#else
extension MelismaLyricsSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> RendererView { RendererView(frame: .zero) }
    func updateNSView(_ view: RendererView, context: Context) { update(view, state: context.coordinator) }
    static func dismantleNSView(_ view: RendererView, coordinator: Coordinator) { view.releaseRenderingResources() }
}
#endif
