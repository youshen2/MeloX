import SwiftUI

extension EnvironmentValues {
    @Entry var lyricRowFocus: CGFloat? = nil
}

/// Drive ink and position from one clock. Keep the prepared text and button
/// outside the display callback even when the active singer changes.
struct LyricRowPresentationTimeline<
    RowContent: View,
    PresentedContent: View
>: View {
    @Environment(\.effectiveLyricsRefreshRate)
    private var effectiveLyricsRefreshRate

    let lyricID: LyricLine.ID
    let focusedLyricID: LyricLine.ID?
    let movementPhase: LyricMovementPhase
    let focusTransition: LyricFocusColorTransition?
    let isActive: Bool
    let independentVocal: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var releaseStart: Date?
    private let rowContent: RowContent
    private let presentation:
        (RowContent, CGFloat, LyricFocusVisualProgress) -> PresentedContent

    init(
        lyricID: LyricLine.ID,
        focusedLyricID: LyricLine.ID?,
        movementPhase: LyricMovementPhase,
        focusTransition: LyricFocusColorTransition?,
        isActive: Bool,
        independentVocal: Bool = false,
        @ViewBuilder rowContent: () -> RowContent,
        @ViewBuilder presentation: @escaping (
            RowContent,
            CGFloat,
            LyricFocusVisualProgress
        ) -> PresentedContent
    ) {
        self.lyricID = lyricID
        self.focusedLyricID = focusedLyricID
        self.movementPhase = movementPhase
        self.focusTransition = focusTransition
        self.isActive = isActive
        self.independentVocal = independentVocal
        self.rowContent = rowContent()
        self.presentation = presentation
    }

    var body: some View {
        let animatesFocus = releaseStart != nil || focusTransition?.includes(lyricID) == true
        let staticFocus = stationaryFocusProgress

        TimelineView(
            .animation(
                minimumInterval:
                    effectiveLyricsRefreshRate.timelineMinimumInterval,
                paused: (!movementPhase.isAnimated && !animatesFocus)
                    || !isActive
            )
        ) { context in
            let movementOffset =
                movementPhase.presentation(at: context.date).offset
            let focus = animatesFocus
                ? animatedFocusProgress(at: context.date)
                : staticFocus
            presentation(rowContent, movementOffset, focus)
                .environment(\.lyricRowFocus, focus.color)
        }
        .onChange(of: independentVocal) { wasActive, active in
            releaseStart = wasActive && !active && isActive && !reduceMotion ? .now : nil
        }
        .task(id: releaseStart) {
            guard let releaseStart else { return }
            do {
                try await Task.sleep(for: .seconds(0.32))
                if self.releaseStart == releaseStart { self.releaseStart = nil }
            } catch { return }
        }
    }

    private var stationaryFocusProgress: LyricFocusVisualProgress {
        let value: CGFloat = lyricID == focusedLyricID ? 1 : 0
        return LyricFocusVisualProgress(color: value, blur: value)
    }

    private func animatedFocusProgress(
        at date: Date
    ) -> LyricFocusVisualProgress {
        let base = stationaryFocusProgress
        let color = focusTransition?.colorProgress(for: lyricID, at: date) ?? base.color
        let blur = focusTransition?.blurProgress(for: lyricID, at: date) ?? base.blur
        // A parallel voice may finish after the focus spring has already
        // settled on its successor. Release it on the same clock as movement.
        guard let releaseStart else {
            return LyricFocusVisualProgress(color: color, blur: blur)
        }
        let t = min(1, max(0, date.timeIntervalSince(releaseStart) / 0.32))
        let remaining = 1 - t * t * (3 - 2 * t)
        return LyricFocusVisualProgress(
            color: max(color, remaining),
            blur: max(blur, remaining)
        )
    }
}
