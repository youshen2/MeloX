import SwiftUI
import MelismaKit

struct MelismaLyricsSurface {
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lines: [LyricLine]
    let player: PlayerStore
    let settings: AppSettings
    let active: Bool
    let foreground: Color
    var allowsBlur = true
    var horizontalPadding: Double? = nil
    var isInterfaceHidden = false
    var onInterfaceVisibilityChange: ((Bool) -> Void)? = nil
    var onShareLyric: ((LyricLine) -> Void)? = nil

    final class Coordinator {
        var lines: [LyricLine] = []
        var hasWordTiming = false
        var duration: TimeInterval = 0
        var seekRevision: Int?
        var lyricTapRevision: Int?
        var advance: Double = 0
        var reduceMotion = false
        var player: PlayerStore?
        var hasSeekHandler = false
        #if os(iOS)
        var scrollTracker = LyricsScrollInterfaceVisibilityTracker()
        var isInterfaceHidden = false
        var hideThreshold: CGFloat = 18
        var onInterfaceVisibilityChange: ((Bool) -> Void)?
        var onShareLyric: ((LyricLine) -> Void)?
        var hasUserScrollHandler = false
        var hasLongPressHandler = false
        #endif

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

    #if os(iOS)
    private static func melismaFontWeight(for weight: LyricsFontWeight) -> Double {
        switch weight {
        case .light: -0.2
        case .regular: 0.0
        case .medium: 0.2
        case .semibold: 0.4
        case .bold: 0.6
        case .heavy: 0.8
        }
    }
    #endif

    @MainActor private func update(_ view: LyricsView, state: Coordinator) {
        let becameVisible = active && !view.automaticDisplayUpdates
        if active != view.automaticDisplayUpdates { view.automaticDisplayUpdates = active }
        guard active else { return }

        let color = foreground.resolve(in: environment)
        func ink(_ alpha: Double) -> LyricsColor {
            LyricsColor(Double(color.red), Double(color.green), Double(color.blue), alpha: alpha * Double(color.opacity))
        }
        var config = LyricsConfiguration()
        let profile = settings.appleMusicLyricsMotionProfile
        #if os(iOS)
        // The player already applies the lyric advance to the playback clock.
        // Follow the authored intervals and release each voice when it ends,
        // while bridging brief inter-line breaths (<= 2.0s) so outgoing rows
        // transition directly into the next line instead of shrinking/blurring
        // in place before scrolling away.
        config.timing.enabled = false
        config.timing.bridgeShortGap = 1.8
        config.preserveCompletedHighlight = false
        config.horizontalPadding = horizontalPadding
        config.lineWrapping = .automatic
        config.tapHighlight = true
        config.fontSize = max(20, (settings.effectiveAppleMusicLyricsPrimaryFontSize * 0.92).rounded())
        config.fontWeight = profile != nil ? 0.6 : Self.melismaFontWeight(for: settings.lyricsFontWeight)
        config.translationFontWeight = 0.55
        // Match Apple Music's ~15pt interlude dots (rendered diameter is
        // `fontSize * 0.3 * interludeDotScale * 0.7`) and promote mid-song
        // interludes into the top focus slot.
        config.interludeDotScale = 2.25
        config.motion.focusInterludeSlot = true
        config.alignAnchor = .top
        config.alignPosition = 0.075
        config.springDuration = 0.50
        config.springBounce = 0.34
        config.motion.blurRadius = profile?.nonFocusedBlurRadius ?? settings.lyricsBlurIntensity
        config.motion.maximumBlurRadius = profile?.maximumNonFocusedBlurRadius ?? (2 * settings.lyricsBlurIntensity)
        // Lower overall intensity slightly for `.plusLighter` additive blending
        // and recess non-focused rows to match Apple Music's depth hierarchy.
        config.blendOpacity = 0.88
        config.inactiveRowOpacity = 0.90
        // Give the 4-stage progressive blur ladder enough duration to show
        // visible optical intermediate states on mobile.
        config.motion.blurTransition = 0.40
        #else
        // MelismaKit 0.5.2 only bakes blurred rows while paused. Use its
        // Core Animation raster cache so settled rows can be reused during
        // playback too. Active and transitioning rows remain live.
        config.bakeSettledBlur = false
        config.fpsCap = settings.lyricsRefreshRate.rawValue
        config.fontSize = settings.lyricsFontSize
        config.motion.blurRadius = profile?.nonFocusedBlurRadius ?? settings.lyricsBlurIntensity
        config.motion.maximumBlurRadius = profile?.maximumNonFocusedBlurRadius ?? (2 * settings.lyricsBlurIntensity)
        config.motion.blurTransition = profile?.focusBlurTransitionDuration ?? 0.12
        #endif
        config.showTranslation = settings.lyricsTranslationEnabled
        config.showRomanization = settings.lyricsRomanizationEnabled
        config.lineTimingOnly = !settings.lyricsWordByWord
        config.spring = !reduceMotion
        config.scale = !reduceMotion
        config.blur = allowsBlur && !reduceMotion && config.motion.blurRadius > 0
        config.glow = settings.lyricsGlowEnabled && !reduceMotion
        #if os(iOS)
        config.translationFontSize = config.fontSize * min(settings.lyricsTranslationFontScale * 0.89, 0.58)
        #else
        config.translationFontSize = config.fontSize * settings.lyricsTranslationFontScale
        #endif
        config.palette.mainActive = ink(1)
        #if os(iOS)
        config.palette.mainInactive = ink(0.26)
        config.palette.lineTimingInactive = ink(0.26)
        config.palette.translation = ink(0.26)
        #else
        config.palette.mainInactive = ink(0.58)
        config.palette.lineTimingInactive = ink(0.58)
        config.palette.translation = ink(settings.lyricsTranslationOpacity)
        #endif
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
        state.advance = advance
        state.reduceMotion = reduceMotion
        state.player = player
        #if os(iOS)
        state.hideThreshold = CGFloat(settings.appleMusicLyricsScrollHideThreshold)
        state.isInterfaceHidden = isInterfaceHidden
        state.onInterfaceVisibilityChange = onInterfaceVisibilityChange
        state.onShareLyric = onShareLyric
        let wantsUserScroll = onInterfaceVisibilityChange != nil
        if wantsUserScroll != state.hasUserScrollHandler {
            state.hasUserScrollHandler = wantsUserScroll
            view.onUserScroll = wantsUserScroll ? { [weak state] event in
                guard let state, let onVisibilityChange = state.onInterfaceVisibilityChange else { return }
                switch event.phase {
                case .began:
                    state.scrollTracker.begin(isInterfaceVisible: !state.isInterfaceHidden)
                case .changed:
                    if let shows = state.scrollTracker.update(
                        offsetDelta: CGFloat(event.delta),
                        hideThreshold: state.hideThreshold
                    ) {
                        onVisibilityChange(shows)
                    }
                case .ended:
                    state.scrollTracker.end()
                }
            } : nil
        }
        let wantsLongPress = settings.lyricsLongPressToShare && onShareLyric != nil
        if wantsLongPress != state.hasLongPressHandler {
            state.hasLongPressHandler = wantsLongPress
            view.onLongPress = wantsLongPress ? { [weak state] event in
                guard let state, state.lines.indices.contains(event.groupIndex) else { return }
                let line = state.lines[event.groupIndex]
                guard line.text.count <= LyricsSelectionManager.defaultCharacterLimit else { return }
                state.onShareLyric?(line)
            } : nil
        }
        #endif
        let wantsSeek = settings.lyricsTapToSeek
        if wantsSeek != state.hasSeekHandler {
            state.hasSeekHandler = wantsSeek
            view.onSeek = wantsSeek ? { [weak view, weak state] target in
                guard let state, let player = state.player else { return }
                // Capture playing intent before `player.seek(to:)` transitions the
                // engine into `.loading` (which transiently flips `isPlaying` false).
                let wasPlaying = player.isPlaying || player.isLoading
                player.seek(to: target)
                state.lyricTapRevision = player.seekRevision
                state.seekRevision = player.seekRevision
                let targetTime = max(0, target + state.advance)
                if let view {
                    _ = view.synchronize(
                        time: targetTime,
                        playing: wasPlaying,
                        seek: true,
                        motion: state.reduceMotion ? .immediate : .cascade
                    )
                    if !wasPlaying && !view.bounds.isEmpty {
                        view.render(at: CACurrentMediaTime())
                    }
                }
            } : nil
        }
        let time = max(0, player.estimatedProgress() + advance)
        // Keep the lyric surface in playing presentation during the brief
        // `.loading` seek buffer after tapping a lyric so rows do not briefly
        // unscale/expand and snap back.
        let playing = player.isPlaying || (player.isLoading && state.lyricTapRevision == player.seekRevision)
        let duration = Double(player.currentSong?.durationMS ?? 0) / 1000
        if changed || state.duration != duration {
            state.lines = lines
            state.duration = duration
            view.install(document: LyricsDocument(lines: lines, duration: duration), time: time, playing: playing)
            if !playing && !view.bounds.isEmpty {
                _ = view.synchronize(time: time, playing: false, seek: true, motion: .immediate)
                view.render(at: CACurrentMediaTime())
            }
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
    func makeUIView(context: Context) -> LyricsView { LyricsView(frame: .zero) }
    func updateUIView(_ view: LyricsView, context: Context) { update(view, state: context.coordinator) }
    static func dismantleUIView(_ view: LyricsView, coordinator: Coordinator) { view.releaseRenderingResources() }
}
#else
extension MelismaLyricsSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> LyricsView { LyricsView(frame: .zero) }
    func updateNSView(_ view: LyricsView, context: Context) { update(view, state: context.coordinator) }
    static func dismantleNSView(_ view: LyricsView, coordinator: Coordinator) { view.releaseRenderingResources() }
}
#endif
