import SwiftUI

nonisolated struct LyricTimingTextAttribute: TextAttribute, Hashable, Sendable {
    let startTime: TimeInterval
    let endTime: TimeInterval
    let syllableStartTime: TimeInterval
    let syllableEndTime: TimeInterval
    let characterIndex: Int
    let characterCount: Int
    let wordStartTime: TimeInterval
    let wordEndTime: TimeInterval
    let wordCharacterIndex: Int
    let wordCharacterCount: Int
    let usesWordTimingForLongTone: Bool
    let isWhitespace: Bool
}

struct LyricFocusOpacityEndpoints: Equatable, Sendable {
    let deselected: Double
    let selected: Double
    let selectedUpcoming: Double

    func relativeUpcomingOpacity(at progress: Double) -> Double {
        let progress = Self.unit(progress)
        let outer = deselected + (selected - deselected) * progress
        let upcoming = deselected
            + (selectedUpcoming - deselected) * progress
        guard outer > 0 else { return 0 }
        return Self.unit(upcoming / outer)
    }

    private static func unit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

/// Renders timed lyric runs in the coordinates supplied by SwiftUI.
/// Each glyph keeps its unplayed style while the played style is revealed
/// horizontally across it. Long tones use a staggered per-character emphasis
/// envelope: every glyph expands around its own center, blooms, then settles
/// while the following glyphs enter the same animation. Glow and text stay
/// composited through all transforms.
struct LyricGlowTextRenderer: TextRenderer {
    struct Style: Equatable, Sendable {
        let glowRadius: CGFloat
        let glowOpacity: Double
        let glowsLongSyllablesOnly: Bool
        let longSyllableDetectionMode:
            LyricsLongSyllableDetectionMode
        let longSyllableDurationThreshold: TimeInterval
        let unplayedOpacity: Double
        let focusOpacityEndpoints: LyricFocusOpacityEndpoints?
        let maximumUnplayedBlurRadius: CGFloat
        let playedRise: CGFloat
        let maximumLongSyllableScale: CGFloat
        let longSyllableExpansionPadding: CGFloat
        let highlightGradientWidth: CGFloat
        let lineProgressionGradientFeather: CGFloat?
        let highlightGradientReduction: CGFloat
        let lineFinishProgressAnimationDuration: TimeInterval?
        let liftMode: LyricsLiftMode

        fileprivate var drawsGlow: Bool {
            glowRadius > 0 && glowOpacity > 0
        }
    }

    struct LayoutConfiguration: Equatable, Sendable {
        let width: CGFloat?
        let centersLines: Bool
        let trailsLines: Bool
        let trailingVisualOverflow: CGFloat

        init(
            width: CGFloat?,
            centersLines: Bool,
            trailsLines: Bool = false,
            trailingVisualOverflow: CGFloat = 0
        ) {
            self.width = width
            self.centersLines = centersLines
            self.trailsLines = trailsLines
            self.trailingVisualOverflow = trailingVisualOverflow
        }

        fileprivate var constrainedWidth: CGFloat? {
            guard let width, width.isFinite, width > 0 else { return nil }
            return width
        }
    }

    static let glowTailDuration: TimeInterval = 0.55

    var playbackTime: TimeInterval
    let style: Style
    let layoutConfiguration: LayoutConfiguration
    let appliesTimingEffects: Bool
    var timingEffectsStrength: Double
    /// Optional staggered entrance for a newly shown line. `nil` draws
    /// every run in place, which is what the lyrics views use.
    var entrance: LyricWordEntrance? = nil

    var animatableData: AnimatablePair<Double, Double> {
        get {
            AnimatablePair(
                playbackTime,
                timingEffectsStrength
            )
        }
        set {
            playbackTime = newValue.first
            timingEffectsStrength = newValue.second
        }
    }

    var displayPadding: EdgeInsets {
        let padding = style.glowRadius * Metrics.displayPaddingMultiplier
        let expansionPadding = max(style.longSyllableExpansionPadding, 0)
        return EdgeInsets(
            top: padding + max(style.playedRise, 0) + expansionPadding,
            leading: padding + expansionPadding,
            bottom: padding + expansionPadding,
            trailing:
                padding
                + expansionPadding
                + max(layoutConfiguration.trailingVisualOverflow, 0)
        )
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let effectsStrength = effectiveTimingEffectsStrength
        if layoutConfiguration.centersLines {
            // TextRenderer offsets drawing by its leading display padding.
            // Left-aligned lyrics have their own inset, but centered Skyline
            // lyrics need that rasterization-only padding removed so the
            // visible glyph bounds stay on the SwiftUI layout center.
            context.translateBy(x: -displayPadding.leading, y: 0)
        }

        let entranceRunCount = entrance == nil ? 0 : layout.lyricRunCount
        var entranceRunIndex = 0
        let drawingScale = LyricLineFitting.drawingScale(
            for: layout,
            constrainedWidth: layoutConfiguration.constrainedWidth,
            trailingSafety: style.longSyllableExpansionPadding
        )
        let trailingEdge = layoutConfiguration.trailsLines
            ? layout.lazy.map { $0.typographicBounds.rect.maxX }.max()
            : nil
        let gradientCache = RevealGradientCache(
            reduction: resolvedHighlightGradientReduction
        )
        for line in layout {
            var lineContext = context
            if let trailingEdge {
                let scale = drawingScale ?? 1
                let bounds = line.typographicBounds.rect
                let overflow = line.last?[LyricRubyPlacementTextAttribute.self]?.horizontalOffset ?? 0
                lineContext.concatenate(CGAffineTransform(
                    a: scale, b: 0, c: 0, d: scale,
                    tx: trailingEdge - (bounds.maxX + overflow) * scale,
                    ty: bounds.midY * (1 - scale)
                ))
            } else if let transform = LyricLineFitting.drawingTransform(
                for: line,
                scale: drawingScale,
                centersLine: layoutConfiguration.centersLines
            ) {
                lineContext.concatenate(transform)
            }

            if effectsStrength > 0,
               style.lineProgressionGradientFeather != nil {
                drawAppleMusicLine(
                    line,
                    effectsStrength: effectsStrength,
                    entranceRunIndex: &entranceRunIndex,
                    entranceRunCount: entranceRunCount,
                    in: &lineContext
                )
            } else {
                drawRuns(
                    in: line,
                    effectsStrength: effectsStrength,
                    gradientCache: gradientCache,
                    entranceRunIndex: &entranceRunIndex,
                    entranceRunCount: entranceRunCount,
                    context: &lineContext
                )
            }
        }
    }

    private func drawRuns(
        in line: Text.Layout.Line,
        effectsStrength: Double,
        gradientCache: RevealGradientCache,
        entranceRunIndex: inout Int,
        entranceRunCount: Int,
        context: inout GraphicsContext
    ) {
        let lineBounds = line.typographicBounds.rect
        let rubyCenters = LyricRubyRunPlacement.centers(of: line)
        for run in line {
            var runContext = context
            applyRubyOffset(for: run, centers: rubyCenters, to: &runContext)
            applyEntrance(
                runIndex: &entranceRunIndex,
                runCount: entranceRunCount,
                to: &runContext
            )
            if effectsStrength > 0 {
                draw(
                    run,
                    lineBounds: lineBounds,
                    effectsStrength: effectsStrength,
                    gradientCache: gradientCache,
                    in: &runContext
                )
            } else {
                runContext.draw(
                    run,
                    options: .disablesSubpixelQuantization
                )
            }
        }
    }

    /// LyricsX owns one progression gradient per visual line. Syllable and
    /// glyph layers may still lift or expand independently, but they all share
    /// this single reveal front. Drawing a separate feather for every glyph is
    /// visibly different, especially for CJK lyrics with one run per glyph.
    private func drawAppleMusicLine(
        _ line: Text.Layout.Line,
        effectsStrength: Double,
        entranceRunIndex: inout Int,
        entranceRunCount: Int,
        in context: inout GraphicsContext
    ) {
        let lineBounds = line.typographicBounds.rect
        let lineRevealMask = appleMusicLineRevealMask(for: line)
        let rubyCenters = LyricRubyRunPlacement.centers(of: line)
        for run in line {
            guard let timing = run[LyricTimingTextAttribute.self] else {
                var runContext = context
                applyRubyOffset(for: run, centers: rubyCenters, to: &runContext)
                applyEntrance(
                    runIndex: &entranceRunIndex,
                    runCount: entranceRunCount,
                    to: &runContext
                )
                runContext.draw(run, options: .disablesSubpixelQuantization)
                continue
            }

            let state = visualState(for: timing)
            let bounds = run.typographicBounds.rect
            var runContext = context
            applyRubyOffset(for: run, centers: rubyCenters, to: &runContext)
            applyEntrance(
                runIndex: &entranceRunIndex,
                runCount: entranceRunCount,
                to: &runContext
            )
            applyGlyphTransform(
                to: &runContext,
                runBounds: bounds,
                lineBounds: lineBounds,
                layoutDirection: run.layoutDirection,
                state: state,
                effectsStrength: effectsStrength
            )

            let revealState = appleMusicRunRevealState(
                for: bounds,
                lineRevealMask: lineRevealMask
            )
            let glowStrength = state.glowStrength * effectsStrength
            drawRunWithRevealState(
                run,
                revealState: revealState,
                unplayedBlurRadius:
                    state.unplayedBlurRadius * CGFloat(effectsStrength),
                effectsStrength: effectsStrength,
                glowStrength: glowStrength,
                accent: state.emphasis.envelope * effectsStrength,
                in: &runContext
            )
        }
    }

    private func appleMusicRunRevealState(
        for bounds: CGRect,
        lineRevealMask: RevealMask?
    ) -> RunRevealState {
        guard let lineRevealMask,
              bounds.width.isFinite,
              bounds.width > 0 else {
            return .unplayed
        }
        if lineRevealMask.layoutDirection == .rightToLeft {
            if lineRevealMask.frontX - lineRevealMask.featherWidth >= bounds.maxX {
                return .unplayed
            }
            if lineRevealMask.frontX <= bounds.minX {
                return .fullyRevealed
            }
            return .partial(lineRevealMask)
        } else {
            if lineRevealMask.frontX + lineRevealMask.featherWidth <= bounds.minX {
                return .unplayed
            }
            if lineRevealMask.frontX >= bounds.maxX {
                return .fullyRevealed
            }
            return .partial(lineRevealMask)
        }
    }

    private func applyEntrance(
        runIndex: inout Int,
        runCount: Int,
        to context: inout GraphicsContext
    ) {
        defer { runIndex += 1 }
        entrance?.apply(
            runIndex: runIndex,
            runCount: runCount,
            at: playbackTime,
            to: &context
        )
    }

    private func applyRubyOffset(
        for run: Text.Layout.Run,
        centers: LyricRubyRunPlacement.Centers,
        to context: inout GraphicsContext
    ) {
        let horizontalOffset = LyricRubyRunPlacement.horizontalOffset(
            for: run,
            centers: centers
        )
        guard horizontalOffset != 0 else { return }
        context.translateBy(x: horizontalOffset, y: 0)
    }

    private func appleMusicLineRevealMask(
        for line: Text.Layout.Line
    ) -> RevealMask? {
        var direction: LayoutDirection?
        var frontX: CGFloat = 0
        for run in line {
            guard let timing = run[LyricTimingTextAttribute.self],
                  !timing.isWhitespace else { continue }
            if direction == nil {
                guard playbackTime >= timing.startTime else { return nil }
                direction = run.layoutDirection
            }
            let bounds = run.typographicBounds.rect
            guard bounds.width.isFinite, bounds.width > 0 else { continue }
            if playbackTime < timing.startTime {
                break
            }
            if playbackTime >= timing.endTime {
                frontX = direction == .rightToLeft
                    ? bounds.minX
                    : bounds.maxX
                continue
            }

            let duration = timing.endTime - timing.startTime
            let progress = duration > 0
                ? unitProgress(
                    (playbackTime - timing.startTime) / duration
                )
                : 1
            frontX = direction == .rightToLeft
                ? bounds.maxX - bounds.width * CGFloat(progress)
                : bounds.minX + bounds.width * CGFloat(progress)
            break
        }

        guard let direction else { return nil }
        let featherWidth = max(
            style.lineProgressionGradientFeather
                ?? Metrics.minimumRevealFeatherWidth,
            Metrics.minimumRevealFeatherWidth
        )
        return RevealMask(
            frontX: frontX,
            featherWidth: featherWidth,
            gradient: Self.makeHighlightGradient(
                reduction: 0,
                layoutDirection: direction
            ),
            layoutDirection: direction
        )
    }

    private func revealState(
        for run: Text.Layout.Run,
        timing: LyricTimingTextAttribute,
        gradientCache: RevealGradientCache
    ) -> RunRevealState {
        guard !timing.isWhitespace,
              playbackTime >= timing.startTime else {
            return .unplayed
        }

        let bounds = run.typographicBounds.rect
        guard bounds.width.isFinite,
              bounds.width > 0 else {
            return .unplayed
        }

        let progress = LyricHighlightRevealProgress.progress(
            playbackTime: playbackTime,
            timing: timing,
            detectionMode: style.longSyllableDetectionMode,
            durationThreshold: style.longSyllableDurationThreshold,
            lineFinishProgressAnimationDuration:
                style.lineFinishProgressAnimationDuration
        )
        guard progress > 0 else { return .unplayed }
        if progress >= 1 {
            return .fullyRevealed
        }

        let gradientWidth = style.highlightGradientWidth.isFinite
            ? max(style.highlightGradientWidth, 0.1)
            : Metrics.defaultHighlightGradientWidth
        let featherWidth: CGFloat
        if let fixedFeather = style.lineProgressionGradientFeather,
           fixedFeather.isFinite,
           fixedFeather > 0 {
            featherWidth = max(
                fixedFeather,
                Metrics.minimumRevealFeatherWidth
            )
        } else {
            featherWidth = max(
                bounds.width * gradientWidth,
                Metrics.minimumRevealFeatherWidth
            )
        }
        let direction = run.layoutDirection
        let frontX: CGFloat
        if direction == .rightToLeft {
            frontX = bounds.maxX + featherWidth
                - (bounds.width + featherWidth) * CGFloat(progress)
        } else {
            frontX = bounds.minX - featherWidth
                + (bounds.width + featherWidth) * CGFloat(progress)
        }

        return .partial(
            RevealMask(
                frontX: frontX,
                featherWidth: featherWidth,
                gradient: gradientCache.gradient(for: direction),
                layoutDirection: direction
            )
        )
    }

    private var resolvedHighlightGradientReduction: Double {
        let reduction = style.highlightGradientReduction.isFinite
            ? min(max(style.highlightGradientReduction, 0), 1)
            : Metrics.defaultHighlightGradientReduction
        return Double(reduction)
    }

    private static func makeHighlightGradient(
        reduction: Double,
        layoutDirection: LayoutDirection
    ) -> Gradient {
        let reduction = min(max(reduction, 0), 1)
        let stopCount = Metrics.highlightGradientStopCount
        let stops = (0...stopCount).map { index in
            let location = Double(index) / Double(stopCount)
            let distanceFromFront = layoutDirection == .rightToLeft
                ? 1 - location
                : location
            let remainingHighlight = 1 - distanceFromFront
            let opacity = remainingHighlight
                * (1 - reduction * distanceFromFront)

            return Gradient.Stop(
                color: .white.opacity(opacity),
                location: CGFloat(location)
            )
        }
        return Gradient(stops: stops)
    }

    private func draw(
        _ run: Text.Layout.Run,
        lineBounds: CGRect,
        effectsStrength: Double,
        gradientCache: RevealGradientCache,
        in context: inout GraphicsContext
    ) {
        guard let timing = run[LyricTimingTextAttribute.self] else {
            context.draw(run, options: .disablesSubpixelQuantization)
            return
        }

        let state = visualState(for: timing)
        let bounds = run.typographicBounds.rect
        var runContext = context
        applyGlyphTransform(
            to: &runContext,
            runBounds: bounds,
            lineBounds: lineBounds,
            layoutDirection: run.layoutDirection,
            state: state,
            effectsStrength: effectsStrength
        )

        let revealState = revealState(
            for: run,
            timing: timing,
            gradientCache: gradientCache
        )
        drawRunWithRevealState(
            run,
            revealState: revealState,
            unplayedBlurRadius:
                state.unplayedBlurRadius * CGFloat(effectsStrength),
            effectsStrength: effectsStrength,
            glowStrength: state.glowStrength * effectsStrength,
            accent: state.emphasis.envelope * effectsStrength,
            in: &runContext
        )
    }

    private func drawRunWithRevealState(
        _ run: Text.Layout.Run,
        revealState: RunRevealState,
        unplayedBlurRadius: CGFloat,
        effectsStrength: Double,
        glowStrength: Double,
        accent: Double,
        in context: inout GraphicsContext
    ) {
        func highlightedInk() -> GraphicsContext {
            var ink = context
            guard accent > 0, style.maximumLongSyllableScale > 1 else { return ink }
            // Only the revealed glyph receives EDR. Keep the shadow and
            // unplayed ink in the original color space.
            let gain = 1 + 0.18 * min(accent, 1)
            let multiplier: Color
            if #available(iOS 26, macOS 26, *) {
                multiplier = Color.white.exposureAdjust(log2(gain)).headroom(1.18)
            } else {
                multiplier = Color(.sRGBLinear, white: gain)
            }
            ink.addFilter(.colorMultiply(multiplier), options: .linearColor)
            return ink
        }

        switch revealState {
        case .unplayed:
            drawUnplayed(
                run,
                blurRadius: unplayedBlurRadius,
                effectsStrength: effectsStrength,
                in: &context
            )
        case .fullyRevealed:
            if glowStrength > 0 {
                drawFullGlow(
                    for: run,
                    strength: glowStrength,
                    in: &context
                )
            }
            let ink = highlightedInk()
            ink.draw(run, options: .disablesSubpixelQuantization)
        case let .partial(revealMask):
            drawUnplayed(
                run,
                blurRadius: unplayedBlurRadius,
                effectsStrength: effectsStrength,
                in: &context
            )
            if glowStrength > 0 {
                drawPartialGlow(
                    for: run,
                    revealMask: revealMask,
                    strength: glowStrength,
                    in: &context
                )
            }
            var textContext = highlightedInk()
            drawRevealed(
                run,
                revealMask: revealMask,
                in: &textContext
            )
        }
    }

    private func visualState(
        for timing: LyricTimingTextAttribute
    ) -> RunVisualState {
        let rawProgress = playedProgress(for: timing)
        let emphasis = LyricLongToneEmphasis.state(
            playbackTime: playbackTime,
            timing: timing,
            detectionMode: style.longSyllableDetectionMode,
            durationThreshold: style.longSyllableDurationThreshold
        )
        let glowStrength: Double
        if style.drawsGlow, emphasis.isLongTone {
            glowStrength = emphasis.envelope * emphasis.glowAmount
        } else if style.drawsGlow,
                  !style.glowsLongSyllablesOnly,
                  rawProgress > 0 {
            glowStrength = ordinaryGlowStrength(
                for: timing,
                rawProgress: rawProgress
            )
        } else {
            glowStrength = 0
        }

        return RunVisualState(
            liftProgress: liftProgress(for: timing),
            expansionScale: 1
                + (max(style.maximumLongSyllableScale, 1) - 1)
                    * CGFloat(
                        emphasis.envelope
                            * emphasis.expansionAmount
                    ),
            emphasis: emphasis,
            unplayedBlurRadius: unplayedBlurRadius(for: timing),
            glowStrength: glowStrength
        )
    }

    private func liftProgress(
        for timing: LyricTimingTextAttribute
    ) -> Double {
        let liftStartTime = style.liftMode == .word
            ? timing.wordStartTime
            : timing.startTime
        return LyricLongToneEmphasis.liftProgress(elapsed: playbackTime - liftStartTime)
    }

    private func expansionOffset(
        layoutDirection: LayoutDirection,
        bounds: CGRect,
        emphasis: LyricLongToneEmphasis.State
    ) -> CGSize {
        emphasis.expansionOffset(
            layoutDirection: layoutDirection,
            glyphBounds: bounds
        )
    }

    private func drawUnplayed(
        _ run: Text.Layout.Run,
        blurRadius: CGFloat,
        effectsStrength: Double,
        in context: inout GraphicsContext
    ) {
        var unplayedContext = context
        if let endpoints = style.focusOpacityEndpoints {
            unplayedContext.opacity *= endpoints.relativeUpcomingOpacity(
                at: effectsStrength
            )
        } else {
            let unplayedOpacity = min(
                max(style.unplayedOpacity, 0),
                1
            )
            unplayedContext.opacity *=
                1 - (1 - unplayedOpacity) * effectsStrength
        }
        if blurRadius > 0 {
            unplayedContext.addFilter(.blur(radius: blurRadius))
        }
        unplayedContext.draw(run, options: .disablesSubpixelQuantization)
    }

    private func applyGlyphTransform(
        to context: inout GraphicsContext,
        runBounds: CGRect,
        lineBounds: CGRect,
        layoutDirection: LayoutDirection,
        state: RunVisualState,
        effectsStrength: Double
    ) {
        let verticalOffset =
            liftOffset(at: state.liftProgress)
            * CGFloat(effectsStrength)
        let expansionScale = max(
            1
                + (state.expansionScale - 1)
                    * CGFloat(effectsStrength),
            1
        )
        let referenceHeight =
            lineBounds.height.isFinite && lineBounds.height > 0
                ? lineBounds.height
                : runBounds.height
        let referenceBounds = CGRect(
            x: runBounds.minX,
            y: lineBounds.minY,
            width: runBounds.width,
            height: referenceHeight
        )
        let rawExpansionOffset = expansionOffset(
            layoutDirection: layoutDirection,
            bounds: referenceBounds,
            emphasis: state.emphasis
        )
        let expansionOffset = CGSize(
            width: rawExpansionOffset.width * CGFloat(effectsStrength),
            height: rawExpansionOffset.height * CGFloat(effectsStrength)
        )
        let totalOffsetY = verticalOffset + expansionOffset.height
        guard expansionScale != 1
                || expansionOffset.width != 0
                || totalOffsetY != 0 else {
            return
        }

        let anchorY = lineBounds.midY.isFinite
            ? lineBounds.midY
            : runBounds.midY
        let anchor = CGPoint(x: runBounds.midX, y: anchorY)
        context.concatenate(
            CGAffineTransform(
                a: expansionScale,
                b: 0,
                c: 0,
                d: expansionScale,
                tx: anchor.x * (1 - expansionScale) + expansionOffset.width,
                ty: anchor.y * (1 - expansionScale) + totalOffsetY
            )
        )
    }

    private func liftOffset(
        at progress: Double
    ) -> CGFloat {
        -max(style.playedRise, 0)
            * CGFloat(unitProgress(progress))
    }

    private func drawFullGlow(
        for run: Text.Layout.Run,
        strength: Double,
        in context: inout GraphicsContext
    ) {
        let baseOpacity = style.glowOpacity * strength

        drawFullGlowLayer(
            for: run,
            radius: style.glowRadius
                * Metrics.outerGlowRadiusMultiplier,
            opacity: min(baseOpacity * Metrics.outerGlowOpacityMultiplier, 1),
            in: &context
        )
        drawFullGlowLayer(
            for: run,
            radius: style.glowRadius
                * Metrics.innerGlowRadiusMultiplier,
            opacity: min(baseOpacity, 1),
            in: &context
        )
    }

    private func drawFullGlowLayer(
        for run: Text.Layout.Run,
        radius: CGFloat,
        opacity: Double,
        in context: inout GraphicsContext
    ) {
        guard radius > 0, opacity > 0 else { return }

        var glowContext = context
        glowContext.opacity *= opacity
        glowContext.blendMode = .plusLighter
        glowContext.addFilter(.blur(radius: radius))
        glowContext.draw(run, options: .disablesSubpixelQuantization)
    }

    private func drawPartialGlow(
        for run: Text.Layout.Run,
        revealMask: RevealMask,
        strength: Double,
        in context: inout GraphicsContext
    ) {
        let baseOpacity = style.glowOpacity * strength

        drawPartialGlowLayer(
            for: run,
            revealMask: revealMask,
            radius: style.glowRadius
                * Metrics.outerGlowRadiusMultiplier,
            opacity: min(baseOpacity * Metrics.outerGlowOpacityMultiplier, 1),
            in: &context
        )
        drawPartialGlowLayer(
            for: run,
            revealMask: revealMask,
            radius: style.glowRadius
                * Metrics.innerGlowRadiusMultiplier,
            opacity: min(baseOpacity, 1),
            in: &context
        )
    }

    private func drawPartialGlowLayer(
        for run: Text.Layout.Run,
        revealMask: RevealMask,
        radius: CGFloat,
        opacity: Double,
        in context: inout GraphicsContext
    ) {
        guard radius > 0, opacity > 0 else { return }

        var glowContext = context
        glowContext.opacity *= opacity
        glowContext.blendMode = .plusLighter
        glowContext.addFilter(.blur(radius: radius))
        glowContext.drawLayer { layer in
            drawRevealed(
                run,
                revealMask: revealMask,
                in: &layer
            )
        }
    }

    private func drawRevealed(
        _ run: Text.Layout.Run,
        revealMask: RevealMask,
        in context: inout GraphicsContext
    ) {
        let bounds = run.typographicBounds.rect
        guard bounds.width > 0, bounds.height > 0 else { return }

        let startPoint: CGPoint
        let endPoint: CGPoint

        if revealMask.layoutDirection == .rightToLeft {
            startPoint = CGPoint(
                x: revealMask.frontX - revealMask.featherWidth,
                y: bounds.midY
            )
            endPoint = CGPoint(
                x: revealMask.frontX,
                y: bounds.midY
            )
        } else {
            startPoint = CGPoint(
                x: revealMask.frontX,
                y: bounds.midY
            )
            endPoint = CGPoint(
                x: revealMask.frontX + revealMask.featherWidth,
                y: bounds.midY
            )
        }

        context.clipToLayer { maskContext in
            maskContext.fill(
                Path(bounds),
                with: .linearGradient(
                    revealMask.gradient,
                    startPoint: startPoint,
                    endPoint: endPoint
                )
            )
        }
        context.draw(run, options: .disablesSubpixelQuantization)
    }

    private func unplayedBlurRadius(
        for timing: LyricTimingTextAttribute
    ) -> CGFloat {
        guard style.maximumUnplayedBlurRadius > 0,
              playbackTime < timing.startTime else {
            return 0
        }

        let leadTime = timing.startTime - playbackTime
        let distance = smootherStep(
            leadTime / Metrics.unplayedBlurLeadDuration
        )
        let blurFraction = Metrics.minimumUnplayedBlurFraction
            + (1 - Metrics.minimumUnplayedBlurFraction) * distance
        return style.maximumUnplayedBlurRadius * CGFloat(blurFraction)
    }

    private func playedProgress(
        for timing: LyricTimingTextAttribute
    ) -> Double {
        guard playbackTime >= timing.startTime else { return 0 }
        guard playbackTime < timing.endTime else { return 1 }

        let duration = timing.endTime - timing.startTime
        guard duration > 0 else { return 1 }
        return unitProgress((playbackTime - timing.startTime) / duration)
    }

    private func ordinaryGlowStrength(
        for timing: LyricTimingTextAttribute,
        rawProgress: Double
    ) -> Double {
        if playbackTime <= timing.endTime {
            let attack = smootherStep(
                rawProgress / Metrics.glowAttackProgress
            )
            let breath = Metrics.minimumGlowStrength
                + (1 - Metrics.minimumGlowStrength)
                    * sin(.pi * rawProgress)
            return attack
                * breath
                * Metrics.ordinaryGlowStrengthMultiplier
        }

        let tailProgress = (playbackTime - timing.endTime)
            / Self.glowTailDuration
        guard tailProgress < 1 else { return 0 }
        return (1 - smootherStep(tailProgress))
            * Metrics.minimumGlowStrength
            * Metrics.ordinaryGlowStrengthMultiplier
    }

    private func smootherStep(_ value: Double) -> Double {
        let progress = unitProgress(value)
        return progress * progress * progress
            * (progress * (progress * 6 - 15) + 10)
    }

    private func unitProgress(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }

    private var effectiveTimingEffectsStrength: Double {
        guard appliesTimingEffects else { return 0 }
        return unitProgress(timingEffectsStrength)
    }
}

private extension LyricGlowTextRenderer {
    enum RunRevealState {
        case unplayed
        case fullyRevealed
        case partial(RevealMask)
    }

    struct RevealGradientCache {
        let reduction: Double
        let leftToRight: Gradient

        init(reduction: Double) {
            self.reduction = reduction
            leftToRight = LyricGlowTextRenderer.makeHighlightGradient(
                reduction: reduction,
                layoutDirection: .leftToRight
            )
        }

        func gradient(for layoutDirection: LayoutDirection) -> Gradient {
            switch layoutDirection {
            case .leftToRight:
                leftToRight
            case .rightToLeft:
                LyricGlowTextRenderer.makeHighlightGradient(
                    reduction: reduction,
                    layoutDirection: .rightToLeft
                )
            @unknown default:
                leftToRight
            }
        }
    }

    struct RevealMask {
        let frontX: CGFloat
        let featherWidth: CGFloat
        let gradient: Gradient
        let layoutDirection: LayoutDirection
    }

    struct RunVisualState {
        let liftProgress: Double
        let expansionScale: CGFloat
        let emphasis: LyricLongToneEmphasis.State
        let unplayedBlurRadius: CGFloat
        let glowStrength: Double
    }

    enum Metrics {
        static let displayPaddingMultiplier: CGFloat = 6
        static let unplayedBlurLeadDuration: TimeInterval = 2.4
        static let minimumUnplayedBlurFraction = 0.12
        static let glowAttackProgress = 0.24
        static let minimumGlowStrength = 0.82
        static let ordinaryGlowStrengthMultiplier = 0.55
        static let outerGlowRadiusMultiplier: CGFloat = 1
        static let outerGlowOpacityMultiplier = 0.55
        static let innerGlowRadiusMultiplier: CGFloat = 0.35
        static let defaultHighlightGradientWidth: CGFloat = 0.7
        static let defaultHighlightGradientReduction: CGFloat = 0.65
        static let highlightGradientStopCount = 8
        static let minimumRevealFeatherWidth: CGFloat = 2
    }
}
