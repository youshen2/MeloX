import AppKit
import SwiftUI

/// What the menu bar item currently presents.
private enum MenuBarLyricsContent: Equatable {
    case lyric(LyricLine)
    case text(String)
    case icon

    /// Identity used for the line-change transition.
    var transitionKey: String {
        switch self {
        case let .lyric(line): "lyric-\(line.time)-\(line.text)"
        case let .text(text): "text-\(text)"
        case .icon: "icon"
        }
    }

    var isLyric: Bool {
        if case .lyric = self { return true }
        return false
    }
}

/// The current lyric line as it appears inside the menu bar status item.
///
/// - The item keeps a fixed width while there is something to show, so the
///   neighbouring menu bar icons don't shift with every line.
/// - A new line enters word by word (`LyricWordEntrance`) and the previous
///   line leaves upward.
/// - Timed lines reuse `SynchronizedLyricText`, the renderer behind the main
///   lyrics view, so the sweep and glow match it exactly.
/// - Lines wider than the item scroll horizontally: timed lines keep the word
///   being sung in view, line-level lyrics travel evenly across the line.
struct DesktopMenuBarLyricsView: View {
    static let horizontalPadding: CGFloat = 6
    static let iconItemWidth: CGFloat = 26
    /// Extra width so Core Text never wraps a line we measured as one line.
    private static let measurementSlack: CGFloat = 4
    /// Sizes used when a romanization line shares the menu bar height.
    private static let stackedPrimaryMaximumFontSize: CGFloat = 12
    private static let minimumRomanizationFontSize: CGFloat = 8
    /// Gap between the lyric and its romanization. Negative on purpose: the
    /// romanization line box carries unused ascender space above its
    /// lowercase letters, so the lines can overlap slightly without the
    /// glyphs touching, leaving room for larger text in the narrow bar.
    fileprivate static let romanizationSpacing: CGFloat = -2
    private static let maximumRomanizationFontSize: CGFloat = 9.5

    let model: DesktopAppModel
    /// Per-display metrics; the overlay on a taller menu bar draws larger.
    let overlayMetrics: DesktopMenuBarLyricsOverlayMetrics
    let onWidthChange: (CGFloat) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The current line position. Kept in state and only replaced when it
    /// changes, so the item re-renders per line rather than per clock tick.
    @State private var position = LyricPlaybackPosition(
        highlightedLyricID: nil,
        activeLyricIDs: [],
        nextTransitionTime: nil
    )

    private var preferences: MenuBarLyricsPreferences {
        model.settings.menuBarLyrics
    }

    private var lyrics: [LyricLine] {
        model.lyrics.lyrics
    }

    private var advanceTime: TimeInterval {
        model.settings.effectiveLyricsAdvanceTime(for: lyrics)
    }

    private var content: MenuBarLyricsContent {
        guard let song = model.player.currentSong else { return .icon }
        if preferences.hidesWhenPaused && !model.player.isPlaying {
            return .icon
        }
        if let id = position.highlightedLyricID,
           let line = lyrics.first(where: { $0.id == id }),
           !line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            return .lyric(line.menuBarPrimary)
        }
        if preferences.showsSongWhenIdle {
            let artist = song.artistText
            return .text(artist.isEmpty ? song.name : "\(song.name) — \(artist)")
        }
        return .icon
    }

    private var frameAlignment: Alignment {
        preferences.alignment == .center ? .center : .leading
    }

    private var horizontalAlignment: HorizontalAlignment {
        preferences.alignment == .center ? .center : .leading
    }

    /// Text scale for this display's menu bar (1 on a standard bar).
    private var textScale: CGFloat {
        overlayMetrics.textScale
    }

    /// The preferred lyric size, scaled for this display's menu bar.
    private var baseFontSize: CGFloat {
        CGFloat(preferences.fontSize) * textScale
    }

    private var contentWidth: CGFloat {
        preferences.maximumWidth - Self.horizontalPadding * 2
    }

    var body: some View {
        let content = content
        let isIcon = content == .icon
        let width = isIcon
            ? Self.iconItemWidth - Self.horizontalPadding * 2
            : contentWidth

        ZStack(alignment: isIcon ? .center : frameAlignment) {
            contentView(content, visibleWidth: width)
                .id(content.transitionKey)
                .transition(transition(for: content))
        }
        .frame(width: width, alignment: isIcon ? .center : frameAlignment)
        .frame(maxHeight: .infinity)
        .clipped()
        .padding(.horizontal, Self.horizontalPadding)
        .animation(lineAnimation, value: content.transitionKey)
        .environment(model.player)
        .environment(model.settings)
        .environment(
            \.effectiveLyricsRefreshRate,
            model.settings.lyricsRefreshRate
        )
        .background {
            // Reading `progress` here instead of in this body keeps the
            // 100 ms clock samples from rebuilding the lyric views.
            MenuBarLyricPositionTracker(
                player: model.player,
                lyrics: lyrics,
                advanceTime: advanceTime
            ) { newPosition in
                if newPosition != position {
                    position = newPosition
                }
            }
        }
        .onChange(of: width + Self.horizontalPadding * 2, initial: true) { _, itemWidth in
            onWidthChange(itemWidth)
        }
    }

    // MARK: - Transitions

    /// Lyric lines bring their own word-by-word entrance, so they appear
    /// without a view transition. Everything leaves upward, the direction
    /// the main lyrics view scrolls.
    private func transition(for content: MenuBarLyricsContent) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let removal = AnyTransition.move(edge: .top).combined(with: .opacity)
        let slideIn = AnyTransition.move(edge: .bottom).combined(with: .opacity)
        let insertion: AnyTransition
        if case .lyric = content {
            insertion = .identity
        } else {
            insertion = slideIn
        }
        return .asymmetric(insertion: insertion, removal: removal)
    }

    private var lineAnimation: Animation {
        reduceMotion
            ? .easeInOut(duration: 0.2)
            : .snappy(duration: 0.38, extraBounce: 0.1)
    }

    // MARK: - Content

    @ViewBuilder
    private func contentView(
        _ content: MenuBarLyricsContent,
        visibleWidth: CGFloat
    ) -> some View {
        switch content {
        case let .lyric(line):
            lyricView(line, visibleWidth: visibleWidth)
        case let .text(text):
            Text(text)
                .font(.system(
                    size: baseFontSize,
                    weight: preferences.fontWeight.swiftUIWeight
                ))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: visibleWidth, alignment: frameAlignment)
        case .icon:
            Image(systemName: "music.note")
                .font(.system(size: 14 * textScale, weight: .medium))
                .foregroundStyle(.primary)
        }
    }

    private func lyricView(
        _ line: LyricLine,
        visibleWidth: CGFloat
    ) -> some View {
        let metrics = metrics(for: line)
        let lineEnd = position.nextTransitionTime
        return MenuBarMarquee(
            visibleWidth: visibleWidth,
            alignment: frameAlignment,
            isPlaying: model.player.isPlaying,
            offset: { contentWidth in
                marqueeOffset(
                    for: line,
                    metrics: metrics,
                    visibleWidth: visibleWidth,
                    contentWidth: contentWidth,
                    lineEnd: lineEnd
                )
            }
        ) {
            lineText(line, metrics: metrics)
        }
    }

    /// The lyric with its romanization in the lyrics page's ruby layout,
    /// each reading under the word it annotates.
    @ViewBuilder
    private func lineText(
        _ line: LyricLine,
        metrics: LineMetrics
    ) -> some View {
        if metrics.showsRomanization {
            // The ruby layout follows the menu bar's own sweep decision, not
            // only the global word-by-word setting: without a sweep the line
            // is laid out the same way but drawn untimed.
            let sweeps = usesTimedRendering(for: line)
            MenuBarSynchronizedLyricLine(
                line: sweeps ? line : line.withoutTiming,
                fontSize: metrics.primaryFontSize,
                romanization: .init(fontSize: metrics.romanizationFontSize),
                fontWeight: preferences.fontWeight,
                usesPseudoTiming: sweeps && usesPseudoTiming,
                entranceStartTime:
                    model.player.estimatedProgress()
                        + model.settings.wordByWordLyricsAdvanceTime,
                isPlaying: model.player.isPlaying,
                animatesEntrance: !reduceMotion
            )
            // Sung words lift upward; nudge the block down slightly so a
            // lifted line reads as centred in the menu bar.
            .offset(y: 0.5)
        } else {
            lineView(line, fontSize: metrics.primaryFontSize)
                .offset(y: 1)
        }
    }

    @ViewBuilder
    private func lineView(
        _ line: LyricLine,
        fontSize: CGFloat
    ) -> some View {
        if usesTimedRendering(for: line) {
            MenuBarSynchronizedLyricLine(
                line: line,
                fontSize: fontSize,
                romanization: nil,
                fontWeight: preferences.fontWeight,
                usesPseudoTiming: usesPseudoTiming,
                entranceStartTime:
                    model.player.estimatedProgress()
                        + model.settings.wordByWordLyricsAdvanceTime,
                isPlaying: model.player.isPlaying,
                animatesEntrance: !reduceMotion
            )
        } else {
            MenuBarPlainLyricLine(
                text: line.text,
                fontSize: fontSize,
                fontWeight: preferences.fontWeight,
                animatesEntrance: !reduceMotion
            )
        }
    }

    private var usesPseudoTiming: Bool {
        model.settings.lyricsPseudoWordByWord
            && !lyrics.contains(where: \.isSyllableSynced)
    }

    private func usesTimedRendering(for line: LyricLine) -> Bool {
        guard preferences.usesWordSweep else { return false }
        if line.isSyllableSynced {
            return model.settings.lyricsWordByWord
        }
        return usesPseudoTiming
    }

    // MARK: - Measuring

    fileprivate struct LineMetrics {
        let primaryFontSize: CGFloat
        let romanizationFontSize: CGFloat
        let showsRomanization: Bool
        /// Width of the primary text alone, for the sung-position scroll.
        let primaryWidth: CGFloat
        let primaryFont: NSFont
    }

    private func showsRomanization(for line: LyricLine) -> Bool {
        guard preferences.showsRomanization,
              model.settings.lyricsRomanizationEnabled,
              let romanization = line.romanization,
              !romanization.trimmingCharacters(in: .whitespaces).isEmpty else {
            return false
        }
        // Sources repeat Latin-script lines (English lyrics) as their own
        // "romanization"; a second copy of the same words adds nothing.
        return Self.comparable(romanization) != Self.comparable(line.text)
    }

    private static func comparable(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    private func metrics(for line: LyricLine) -> LineMetrics {
        let showsRomanization = showsRomanization(for: line)
        let primarySize = showsRomanization
            ? min(baseFontSize, Self.stackedPrimaryMaximumFontSize * textScale)
            : baseFontSize
        let primaryFont = NSFont.systemFont(
            ofSize: primarySize,
            weight: preferences.fontWeight.appKitWeight
        )
        return LineMetrics(
            primaryFontSize: primarySize,
            romanizationFontSize: romanizationFontSize(forPrimary: primarySize),
            showsRomanization: showsRomanization,
            primaryWidth: Self.rawWidth(line.text, font: primaryFont),
            primaryFont: primaryFont
        )
    }

    /// Same proportion as the lyrics page (its romanization scale, or the
    /// Apple Music profile's coefficient), kept readable at menu bar size.
    private func romanizationFontSize(forPrimary primarySize: CGFloat) -> CGFloat {
        let ratio = model.settings.appleMusicLyricsMotionProfile == nil
            ? CGFloat(model.settings.lyricsRomanizationFontScale)
            : 0.46
        return min(
            max(primarySize * ratio, Self.minimumRomanizationFontSize * textScale),
            Self.maximumRomanizationFontSize * textScale
        )
    }

    fileprivate static func rawWidth(_ text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    // MARK: - Horizontal scrolling

    private func marqueeOffset(
        for line: LyricLine,
        metrics: LineMetrics,
        visibleWidth: CGFloat,
        contentWidth: CGFloat,
        lineEnd: TimeInterval?
    ) -> CGFloat {
        let overflow = max(contentWidth - visibleWidth, 0)
        guard overflow > 0 else { return 0 }
        let time = model.player.estimatedProgress() + advanceTime

        if line.isSyllableSynced,
           let first = line.syllables.first,
           let last = line.syllables.last,
           last.endTime > first.startTime {
            // Scroll evenly across the sung span. Tracking the exact sung
            // position makes the speed jump with every syllable (lurching
            // on short ones, stalling on long notes), which reads as a low
            // frame rate; an even pace still stays roughly with the singing.
            let progress = clamp(
                (time - first.startTime) / (last.endTime - first.startTime),
                0,
                1
            )
            return overflow * CGFloat(Self.smoothstep(progress))
        }

        let end = lineEnd ?? line.time + (line.duration ?? 5)
        let duration = max(end - line.time, 0.5)
        let leadingPause = min(0.8, duration * 0.2)
        let trailingHold = min(0.8, duration * 0.2)
        let travelTime = max(duration - leadingPause - trailingHold, 0.3)
        let progress = clamp(
            (time - line.time - leadingPause) / travelTime,
            0,
            1
        )
        return overflow * CGFloat(Self.smoothstep(progress))
    }

    /// Eases the scroll in and out so it doesn't start or stop abruptly.
    private static func smoothstep(_ x: Double) -> Double {
        x * x * (3 - 2 * x)
    }

    private func clamp<T: Comparable>(_ value: T, _ lower: T, _ upper: T) -> T {
        min(max(value, lower), upper)
    }
}

// MARK: - Line views

/// A timed line drawn by `SynchronizedLyricText`.
///
/// The entrance start is captured once, when the line first appears, so the
/// words rise in from that moment no matter where in the line playback is.
private struct MenuBarSynchronizedLyricLine: View {
    struct Romanization {
        let fontSize: CGFloat
    }

    let line: LyricLine
    let fontSize: CGFloat
    let romanization: Romanization?
    let fontWeight: LyricsFontWeight
    let usesPseudoTiming: Bool
    let isPlaying: Bool
    let animatesEntrance: Bool

    @Environment(PlayerStore.self) private var player
    @Environment(AppSettings.self) private var settings

    /// Wall-clock start of the entrance for lines drawn without timing.
    @State private var appearDate = Date()
    @State private var untimedEntranceFinished = false
    @State private var entranceStartTime: TimeInterval
    /// Turned off once the line has been sung and its glow has faded, so a
    /// finished line stops redrawing until the next one arrives.
    @State private var isRenderingActive = true
    /// A line first shown while paused (after a seek, or at launch) skips
    /// the entrance; otherwise resuming would hide and replay it.
    @State private var appearedWhilePlaying: Bool

    init(
        line: LyricLine,
        fontSize: CGFloat,
        romanization: Romanization?,
        fontWeight: LyricsFontWeight,
        usesPseudoTiming: Bool,
        entranceStartTime: TimeInterval,
        isPlaying: Bool,
        animatesEntrance: Bool
    ) {
        self.line = line
        self.fontSize = fontSize
        self.romanization = romanization
        self.fontWeight = fontWeight
        self.usesPseudoTiming = usesPseudoTiming
        self.isPlaying = isPlaying
        self.animatesEntrance = animatesEntrance
        _entranceStartTime = State(initialValue: entranceStartTime)
        _appearedWhilePlaying = State(initialValue: isPlaying)
    }

    /// Entrance for untimed lines, run on a wall clock from `appearDate`.
    private static let untimedEntrance = LyricWordEntrance(startTime: 0, distance: 9)

    /// Untimed lines are drawn statically by `SynchronizedLyricText`; for
    /// their entrance a short-lived timeline supplies the clock instead.
    private var animatesUntimedEntrance: Bool {
        animatesEntrance && !isTimedLine && !untimedEntranceFinished
    }

    private var isTimedLine: Bool {
        (settings.lyricsWordByWord && line.isSyllableSynced) || usesPseudoTiming
    }

    @ViewBuilder
    var body: some View {
        if animatesUntimedEntrance {
            TimelineView(.animation) { context in
                lyricText(
                    untimedEntranceTime:
                        context.date.timeIntervalSince(appearDate)
                )
            }
            .task {
                try? await Task.sleep(
                    for: .seconds(Self.untimedEntrance.endTime + 0.05)
                )
                untimedEntranceFinished = true
            }
        } else {
            lyricText(untimedEntranceTime: nil)
        }
    }

    private func lyricText(untimedEntranceTime: TimeInterval?) -> some View {
        SynchronizedLyricText(
            line: line,
            isPlaybackLine: true,
            usesPseudoTiming: usesPseudoTiming,
            allowsUnplayedBlur: false,
            fontSize: fontSize,
            romanizationFontSize: romanization?.fontSize,
            fontWeight: fontWeight,
            primaryColor: .primary,
            showsTranslation: false,
            showsRomanization: romanization != nil,
            usesRomanizationReadingAlignment: settings.lyricsRomanizationReadingAlignment,
            includesTranslation: false,
            includesRomanization: romanization != nil,
            reservesAnnotationSpace: romanization != nil,
            annotationAffectsLayout: romanization != nil,
            // No layout width: a constrained width makes the timed text
            // builder insert its own line breaks. The line is laid out at
            // its natural width and scrolled by `MenuBarMarquee` instead.
            layoutWidth: nil,
            wordEntrance: untimedEntranceTime == nil
                ? wordEntrance
                : Self.untimedEntrance,
            untimedEntranceTime: untimedEntranceTime,
            annotationSpacingOverride: romanization == nil
                ? nil
                : DesktopMenuBarLyricsView.romanizationSpacing
        )
        .fixedSize()
        .environment(\.lyricsRenderingIsActive, isRenderingActive)
        // A seek within the line changes neither the line nor `isPlaying`,
        // so the seek revision restarts the deadline from the new position.
        .task(id: RenderingDeadline(
            isPlaying: isPlaying,
            seekRevision: player.seekRevision
        )) {
            guard let finishTime else { return }
            let now = player.estimatedProgress()
                + settings.wordByWordLyricsAdvanceTime
            let remaining = finishTime - now
            if remaining > 0 {
                // Seeking back into the sung interval resumes drawing.
                isRenderingActive = true
            }
            guard isPlaying else { return }
            if remaining > 0 {
                try? await Task.sleep(for: .seconds(remaining))
            }
            guard !Task.isCancelled else { return }
            isRenderingActive = false
        }
    }

    private struct RenderingDeadline: Hashable {
        let isPlaying: Bool
        let seekRevision: Int
    }

    /// Renderer time after which nothing on this line animates any more:
    /// the last syllable (lyric or romanization) plus the glow tail.
    private var finishTime: TimeInterval? {
        let ends = (line.syllables + line.romanizationSyllables).map(\.endTime)
        let lastEnd = ends.max() ?? line.duration.map { line.time + $0 }
        return lastEnd.map { $0 + LyricGlowTextRenderer.glowTailDuration + 0.1 }
    }

    private var wordEntrance: LyricWordEntrance? {
        guard animatesEntrance, isPlaying, appearedWhilePlaying else {
            return nil
        }
        return LyricWordEntrance(startTime: entranceStartTime, distance: 9)
    }
}

/// An untimed line. It has no playback-driven timeline of its own, so the
/// entrance runs as a SwiftUI animation of the renderer's clock.
private struct MenuBarPlainLyricLine: View {
    let text: String
    let fontSize: CGFloat
    let fontWeight: LyricsFontWeight
    let animatesEntrance: Bool

    private static let entrance = LyricWordEntrance(startTime: 0, distance: 9)

    @State private var entranceTime: TimeInterval = 0

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: fontWeight.swiftUIWeight))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .fixedSize()
            .textRenderer(
                MenuBarEntranceTextRenderer(
                    time: animatesEntrance
                        ? entranceTime
                        : Self.entrance.endTime,
                    entrance: Self.entrance
                )
            )
            .onAppear {
                guard animatesEntrance else { return }
                withAnimation(.linear(duration: Self.entrance.endTime)) {
                    entranceTime = Self.entrance.endTime
                }
            }
    }
}

/// Draws plain text glyph by glyph with `LyricWordEntrance`.
private struct MenuBarEntranceTextRenderer: TextRenderer {
    var time: TimeInterval
    let entrance: LyricWordEntrance

    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let glyphCount = layout.reduce(0) { lineTotal, line in
            lineTotal + line.reduce(0) { $0 + $1.count }
        }
        var index = 0
        for line in layout {
            for run in line {
                for glyph in run {
                    var glyphContext = context
                    entrance.apply(
                        runIndex: index,
                        runCount: glyphCount,
                        at: time,
                        to: &glyphContext
                    )
                    glyphContext.draw(glyph)
                    index += 1
                }
            }
        }
    }
}

/// Clips content to the item and scrolls it horizontally when its rendered
/// width exceeds the item. The width is measured from layout rather than
/// estimated, so a line is never wrapped and never scrolls when it fits.
private struct MenuBarMarquee<Content: View>: View {
    let visibleWidth: CGFloat
    let alignment: Alignment
    let isPlaying: Bool
    let offset: (CGFloat) -> CGFloat
    @ViewBuilder let content: Content

    @Environment(\.effectiveLyricsRefreshRate) private var refreshRate
    @State private var contentWidth: CGFloat = 0

    private var overflows: Bool {
        contentWidth - visibleWidth > 0.5
    }

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: refreshRate.minimumInterval,
                paused: !isPlaying || !overflows
            )
        ) { _ in
            content
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.width
                } action: { width in
                    contentWidth = width
                }
                .offset(x: overflows ? -offset(contentWidth) : 0)
        }
        .frame(width: visibleWidth, alignment: overflows ? .leading : alignment)
    }
}

/// Follows the playback clock and reports the lyric position only when it
/// changes. Lives in its own view so the clock's observation invalidates
/// this empty view, not the menu bar lyric.
private struct MenuBarLyricPositionTracker: View {
    let player: PlayerStore
    let lyrics: [LyricLine]
    let advanceTime: TimeInterval
    let onChange: (LyricPlaybackPosition) -> Void

    var body: some View {
        Color.clear
            .onChange(of: player.progress, initial: true) { _, _ in
                report()
            }
            .onChange(of: lyrics, initial: false) { _, _ in
                report()
            }
    }

    private func report() {
        onChange(
            LyricPlaybackTimeline.position(
                at: player.estimatedProgress() + advanceTime,
                in: lyrics
            )
        )
    }
}


/// Metrics of the display an overlay sits on.
@MainActor
@Observable
final class DesktopMenuBarLyricsOverlayMetrics {
    var textScale: CGFloat = 1
}

private extension LyricLine {
    /// The lead vocal alone. The menu bar holds a single line, so a
    /// background vocal stacked above or below would push the lyric off
    /// centre and spill out of the bar, and a duet singer's alignment has
    /// no second column to move to.
    var menuBarPrimary: LyricLine {
        guard backgroundVocal != nil || agent != nil else { return self }
        return LyricLine(
            time: time,
            duration: duration,
            text: text,
            syllables: syllables,
            romanization: romanization,
            romanizationSyllables: romanizationSyllables,
            translation: translation
        )
    }

    /// The same line with its word timing removed, for drawing it untimed.
    var withoutTiming: LyricLine {
        LyricLine(
            time: time,
            duration: duration,
            text: text,
            romanization: romanization,
            translation: translation,
            agent: agent,
            backgroundVocal: backgroundVocal
        )
    }
}
