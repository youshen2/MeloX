import SwiftUI

/// Drives a lyric row's position and focus presentation from one display
/// clock. Rows that are only translating reuse their prebuilt `rowContent`
/// across movement frames instead of rebuilding `SynchronizedLyricText` on
/// every frame of a cascade.
struct LyricRowPresentationTimeline<
    RowContent: View,
    PresentedContent: View
>: View {
    @Environment(\.lyricsRenderingIsActive)
    private var lyricsRenderingIsActive
    @Environment(\.effectiveLyricsRefreshRate)
    private var effectiveLyricsRefreshRate

    let lyricID: LyricLine.ID
    let focusedLyricID: LyricLine.ID?
    let movementPhase: LyricMovementPhase
    let focusTransition: LyricFocusColorTransition?
    private let rowContent: (CGFloat) -> RowContent
    private let presentation:
        (RowContent, CGFloat, LyricFocusVisualProgress) -> PresentedContent

    init(
        lyricID: LyricLine.ID,
        focusedLyricID: LyricLine.ID?,
        movementPhase: LyricMovementPhase,
        focusTransition: LyricFocusColorTransition?,
        @ViewBuilder rowContent: @escaping (CGFloat) -> RowContent,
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
        self.rowContent = rowContent
        self.presentation = presentation
    }

    var body: some View {
        let animatesFocus = focusTransition?.includes(lyricID) == true
        let staticFocus = stationaryFocusProgress
        let cachedRow = animatesFocus ? nil : rowContent(staticFocus.color)

        // Pausing the existing timeline preserves the text's scale, hover,
        // and annotation animation state when a transition starts or settles.
        TimelineView(
            .animation(
                minimumInterval:
                    effectiveLyricsRefreshRate.timelineMinimumInterval,
                paused: (!movementPhase.isAnimated && !animatesFocus)
                    || !lyricsRenderingIsActive
            )
        ) { context in
            let movementOffset =
                movementPhase.presentation(at: context.date).offset
            let focus = animatesFocus
                ? animatedFocusProgress(at: context.date)
                : staticFocus
            presentation(
                cachedRow ?? rowContent(focus.color),
                movementOffset,
                focus
            )
        }
    }

    private var stationaryFocusProgress: LyricFocusVisualProgress {
        let value: CGFloat = lyricID == focusedLyricID ? 1 : 0
        return LyricFocusVisualProgress(color: value, blur: value)
    }

    private func animatedFocusProgress(
        at date: Date
    ) -> LyricFocusVisualProgress {
        guard let focusTransition else {
            return stationaryFocusProgress
        }
        return LyricFocusVisualProgress(
            color: focusTransition.colorProgress(for: lyricID, at: date),
            blur: focusTransition.blurProgress(for: lyricID, at: date)
        )
    }
}
