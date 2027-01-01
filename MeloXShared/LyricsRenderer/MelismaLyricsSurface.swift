import SwiftUI
import MelismaKit
#if os(iOS)
import MelismaStage
#endif

struct MelismaLyricsSurface {
    @Environment(\.self) private var environment
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lines: [LyricLine]
    let player: PlayerStore
    let settings: AppSettings
    let active: Bool
    /// Light ink for dark or artwork backdrops, dark ink for light panels.
    var usesLightInk = true
    var allowsBlur = true
    #if os(macOS)
    var viewportWidth: CGFloat
    var compact: Bool
    #else
    /// Region the host mask can reveal, from the top left of the surface.
    var visibleCanvasSize: CGSize? = nil
    /// Draws on the canvas shared with the player backdrop when set.
    var stage: NowPlayingStage? = nil
    /// Position on that canvas. `nil` until the page has been laid out.
    var placement: StageLyricsPlacement? = nil
    #endif
    var horizontalPadding: Double? = nil
    var isInterfaceHidden = false
    var onInterfaceVisibilityChange: ((Bool) -> Void)? = nil
    var onShareLyric: ((LyricLine) -> Void)? = nil

    final class Coordinator {
        var lines: [LyricLine] = []
        var hasWordTiming = false
        var readingAlignment: Bool?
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
        weak var stage: NowPlayingStage?
        weak var stageLyricsView: LyricsView?
        var wasActive = false
        private var canvasTarget: CGRect?
        private var canvasShrinkTask: Task<Void, Never>?

        /// Grows before the mask reveals an area and shrinks once the mask
        /// animation (0.28 s) has covered it, so each toggle resizes once.
        @MainActor func setVisibleCanvas(_ size: CGSize?, on view: LyricsView) {
            let target = size.map { CGRect(origin: .zero, size: $0) }
            guard target != canvasTarget else { return }
            canvasTarget = target
            canvasShrinkTask?.cancel()
            canvasShrinkTask = nil
            guard let target, let current = view.visibleCanvasRect else {
                view.visibleCanvasRect = target
                return
            }
            let covering = current.union(target)
            view.visibleCanvasRect = covering
            guard covering != target else { return }
            canvasShrinkTask = Task { @MainActor [weak view] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                view?.visibleCanvasRect = target
            }
        }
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

    #if os(iOS)
    /// MelismaKit's default ink opacity, scaled by the page transition.
    private static func contentOpacity(_ presentation: Double) -> Double {
        LyricsConfiguration().appearance.contentOpacity * min(1, max(0, presentation))
    }

    @MainActor private func updateShared(
        _ placeholder: StageLyricsPlaceholderView,
        stage: NowPlayingStage,
        state: Coordinator
    ) {
        let view = stage.mountedView().lyricsView
        let isNewView = state.stageLyricsView !== view
        if stage.claimLyrics(for: state) || isNewView {
            // Another page configured this view. Install everything again.
            state.stage = stage
            state.stageLyricsView = view
            state.lines = []
            state.wasActive = false
            state.hasSeekHandler = false
            state.hasUserScrollHandler = false
            state.hasLongPressHandler = false
            view.onLineTap = nil
            view.onUserScroll = nil
            view.onLongPress = nil
        }
        placeholder.lyricsView = view
        if let placement { stage.placeLyrics(placement, animated: active && !reduceMotion) }
        update(view, state: state)
    }
    #endif

    private var sharesCanvas: Bool {
        #if os(iOS)
        stage != nil
        #else
        false
        #endif
    }

    /// Returns whether the page was just revealed, or `nil` while it is hidden.
    @MainActor private func activate(_ view: LyricsView, state: Coordinator) -> Bool? {
        #if os(iOS)
        if sharesCanvas {
            // The lyrics view also drives the backdrop, so it keeps running
            // while its page is hidden and only its ink fades out.
            let becameVisible = active && !state.wasActive
            state.wasActive = active
            if active { return becameVisible }
            let opacity = Self.contentOpacity(placement?.opacity ?? 0)
            if view.configuration.appearance.contentOpacity != opacity {
                view.configuration.appearance.contentOpacity = opacity
            }
            return nil
        }
        #endif
        let becameVisible = active && !view.automaticDisplayUpdates
        if active != view.automaticDisplayUpdates { view.automaticDisplayUpdates = active }
        return active ? becameVisible : nil
    }

    @MainActor private func update(_ view: LyricsView, state: Coordinator) {
        guard let becameVisible = activate(view, state: state) else { return }

        // Start from MelismaKit's defaults. Override only what the user can set
        // in MeloX and what the surrounding layout needs.
        var config = LyricsConfiguration()
        config.behavior.interaction.browseResumeDelay = settings.lyricsFollowDelay
        config.layout.horizontalPadding = horizontalPadding
        #if os(iOS)
        config.typography.fontWeight = Self.melismaFontWeight(for: settings.lyricsFontWeight)
        #else
        config.typography.fontWeight = Self.melismaFontWeight(for: settings.effectiveAppleMusicLyricsFontWeight)
        #endif
        config.effects.isBlurEnabled = allowsBlur
        #if os(macOS)
        if settings.appleMusicLyricsMotionProfile == nil {
            // The slider scales the whole ramp, so rows keep getting softer
            // with distance. Its default value matches MelismaKit's default.
            let scale = settings.lyricsBlurIntensity / AppSettings.defaultLyricsBlurIntensity
            config.effects.blurRadius *= scale
            config.effects.blurRowStep *= scale
            config.effects.maxBlurRadius *= scale
            config.effects.isBlurEnabled = allowsBlur && scale > 0
        }
        config.effects.isGlowEnabled = settings.lyricsGlowEnabled
        #endif
        config.effects.isEmphasisEnabled = settings.lyricsWordByWord
        config.effects.forcesLineTiming = !settings.lyricsWordByWord
        config.content.showsTranslation = settings.lyricsTranslationEnabled
        config.content.showsRomanization = settings.lyricsRomanizationEnabled
        // On a shared canvas MelismaKit blends with the backdrop pixels itself.
        // Otherwise the SwiftUI host applies `.blendMode`.
        view.defersSurfaceBlendToHost = !sharesCanvas
        #if os(iOS)
        if !sharesCanvas { state.setVisibleCanvas(visibleCanvasSize, on: view) }
        let fontSize = settings.melismaLyricsFontSize(regular: environment.horizontalSizeClass == .regular)
        // The song header sits right above, so the focused line stays near the top.
        config.layout.focusPosition = 0.075
        config.layout.focusOffset = 0
        // The page mask already fades both edges and follows the controls.
        config.effects.topEdgeFadeFraction = 0
        config.effects.bottomEdgeFadeFraction = 0
        if sharesCanvas {
            // No mask reaches the shared canvas, so MelismaKit fades the edges.
            stage?.applyGeometry(to: &config)
            config.appearance.contentOpacity = Self.contentOpacity(placement?.opacity ?? 0)
        }
        #else
        let fontSize = settings.effectiveAppleMusicLyricsFontSize(for: viewportWidth, compact: compact)
        #endif
        config.typography.fontSize = fontSize
        config.typography.secondaryFontSize = fontSize * settings.lyricsTranslationFontScale
        // Heavier than MelismaKit's regular, to stay legible at the smaller size.
        config.typography.secondaryFontWeight = .semibold
        // Keep the last lines on screen through an instrumental ending.
        config.behavior.outro.autoHide = false
        var palette = usesLightInk ? LyricsPalette.dark : .light
        #if os(macOS)
        palette.secondary.alpha *= settings.lyricsTranslationOpacity / AppSettings.defaultLyricsTranslationOpacity
        #endif
        config.appearance.palette = palette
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
        let readingAlignment = settings.lyricsRomanizationReadingAlignment
        if changed || view.document == nil || state.readingAlignment != readingAlignment {
            state.readingAlignment = readingAlignment
            state.lines = lines
            state.duration = duration
            view.install(
                document: LyricsDocument(lines: lines, readingAlignment: readingAlignment),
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
    func makeUIView(context: Context) -> UIView {
        stage == nil ? LyricsView(frame: .zero) : StageLyricsPlaceholderView(frame: .zero)
    }

    func updateUIView(_ view: UIView, context: Context) {
        if let stage, let placeholder = view as? StageLyricsPlaceholderView {
            updateShared(placeholder, stage: stage, state: context.coordinator)
        } else if let view = view as? LyricsView {
            update(view, state: context.coordinator)
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        if let view = view as? LyricsView {
            view.releaseRenderingResources()
        } else {
            coordinator.stage?.releaseLyrics(from: coordinator)
        }
    }
}
#else
extension MelismaLyricsSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> LyricsView { LyricsView(frame: .zero) }
    func updateNSView(_ view: LyricsView, context: Context) { update(view, state: context.coordinator) }
    static func dismantleNSView(_ view: LyricsView, coordinator: Coordinator) { view.releaseRenderingResources() }
}
#endif
