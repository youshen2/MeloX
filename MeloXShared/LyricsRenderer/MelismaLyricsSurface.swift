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
    #if os(macOS)
    var viewportWidth: CGFloat
    var compact: Bool
    #endif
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

    private static func melismaFontWeight(for weight: LyricsFontWeight) -> MelismaKit.LyricsFontWeight {
        switch weight {
        case .light: .light
        case .regular: .regular
        case .medium: .medium
        case .semibold: .semibold
        case .bold: .bold
        case .heavy: .heavy
        }
    }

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
        // PlayerStore already applies the user's lyric offset.
        config.behavior.timing.isLeadInEnabled = false
        config.behavior.timing.preservesCompletedParallelHighlight = false
        // MelismaKit 1.1.1 subtracts 100 ms from the sweep clock.
        config.behavior.timing.highlightAdvance = 0.1
        config.behavior.timing.highlightAnticipation = 0
        config.behavior.timing.bridgeShortGap = settings.lyricsWordByWord ? 0 : 1
        config.behavior.timing.backgroundYieldsToNextLine = false
        config.behavior.interaction.browseResumeDelay = settings.lyricsFollowDelay
        config.behavior.outro.autoHide = false
        config.layout.focusOffset = 0
        config.layout.horizontalPadding = horizontalPadding
        config.typography.fontWeight = Self.melismaFontWeight(for: settings.effectiveAppleMusicLyricsFontWeight)
        config.typography.secondaryFontWeight = .semibold
        config.effects.blurRadius = profile?.nonFocusedBlurRadius ?? settings.lyricsBlurIntensity
        config.effects.maxBlurRadius = profile?.maximumNonFocusedBlurRadius ?? (2 * settings.lyricsBlurIntensity)
        config.effects.isBlurEnabled = allowsBlur && !reduceMotion && config.effects.blurRadius > 0
        config.effects.isGlowEnabled = settings.lyricsGlowEnabled && !reduceMotion
        config.effects.isInactiveRowScaleEnabled = !reduceMotion
        config.effects.isEmphasisEnabled = !reduceMotion && settings.lyricsWordByWord
        config.effects.forcesLineTiming = !settings.lyricsWordByWord
        config.motion.isSpringEnabled = !reduceMotion
        config.content.showsTranslation = settings.lyricsTranslationEnabled
        config.content.showsRomanization = settings.lyricsRomanizationEnabled
        #if os(iOS)
        view.defersSurfaceBlendToHost = true
        let fontSize = settings.effectiveAppleMusicLyricsPrimaryFontSize(regular: environment.horizontalSizeClass == .regular)
        config.behavior.interaction.showsTapHighlight = true
        config.layout.interludeDotScale = 2.25
        config.layout.focusPosition = 0.075
        config.appearance.contentOpacity = 0.88
        config.appearance.inactiveRowOpacity = 0.90
        config.effects.blurTransition = 0.40
        let inactive = ink(0.26)
        let secondary = inactive
        #else
        let fontSize = settings.effectiveAppleMusicLyricsFontSize(for: viewportWidth, compact: compact)
        config.effects.blurTransition = profile?.focusBlurTransitionDuration ?? 0.12
        let inactive = ink(0.58)
        let secondary = ink(settings.lyricsTranslationOpacity)
        #endif
        config.typography.fontSize = fontSize
        config.typography.secondaryFontSize = fontSize * settings.lyricsTranslationFontScale
        config.appearance.palette = LyricsPalette(
            mainActive: ink(1),
            mainInactive: inactive,
            lineTimingInactive: inactive,
            secondary: secondary,
            lineTimingSecondary: ink(0.56),
            backgroundActive: ink(0.86),
            backgroundInactive: ink(0.55),
            backgroundKaraoke: ink(0.9)
        )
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
                guard let state, let sourceID = event.sourceID,
                      let index = Int(sourceID), state.lines.indices.contains(index) else { return }
                let line = state.lines[index]
                guard line.text.count <= LyricsSelectionManager.defaultCharacterLimit else { return }
                state.onShareLyric?(line)
            } : nil
        }
        #endif
        let wantsSeek = settings.lyricsTapToSeek
        if wantsSeek != state.hasSeekHandler {
            state.hasSeekHandler = wantsSeek
            view.onLineTap = wantsSeek ? { [weak view, weak state] event in
                let target = event.seekTime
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
        if changed || view.document == nil {
            state.lines = lines
            state.duration = duration
            view.install(
                document: LyricsDocument(lines: lines),
                mediaDuration: duration > 0 ? duration : nil,
                time: time,
                playing: playing
            )
            if !playing && !view.bounds.isEmpty {
                _ = view.synchronize(time: time, playing: false, seek: true, motion: .immediate)
                view.render(at: CACurrentMediaTime())
            }
        } else {
            if state.duration != duration {
                state.duration = duration
                view.setMediaDuration(duration > 0 ? duration : nil)
            }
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
