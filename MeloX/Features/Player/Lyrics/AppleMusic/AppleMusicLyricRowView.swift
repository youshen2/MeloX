import SwiftUI

nonisolated struct AppleMusicLyricGeometryMeasurement: Equatable, Sendable {
    let frame: CGRect
    let layoutHeight: CGFloat
}

/// Equatable lyric row for `AppleMusicLyricsView`. Isolates per-row diffing
/// from sibling rows and keeps `SynchronizedLyricText` outside the per-frame
/// movement timeline whenever the row is not actively transitioning focus.
struct AppleMusicLyricRowView: View, Equatable {
    let line: LyricLine
    let isPlaybackLine: Bool
    let isVisualScaleFocusLine: Bool
    let isActualPlaybackLine: Bool
    let isActiveIndependentVocalLine: Bool
    let isRetainedCascadeLine: Bool
    let isSelected: Bool
    let allowsTap: Bool
    let allowsLongPress: Bool
    let isActive: Bool
    let visualHighlightedLyricID: LyricLine.ID?
    let movementPhase: LyricMovementPhase
    let focusTransition: LyricFocusColorTransition?
    let usesPseudoTiming: Bool
    let fontSize: CGFloat
    let romanizationFontSize: CGFloat
    let fontWeight: LyricsFontWeight
    let duetLayoutEnabled: Bool
    let romanizationEnabled: Bool
    let romanizationReadingAlignment: Bool
    let showsTranslation: Bool
    let showsRomanization: Bool
    let reservesAnnotationSpace: Bool
    let annotationLayoutAnimation: Animation?
    let annotationVisibilityAnimation: Animation?
    let visualScale: CGFloat
    let visualScaleAnimation: Animation?
    let promotedLayoutScale: CGFloat
    let lyricLayoutWidth: CGFloat
    let focusAnchorY: CGFloat
    let hiddenInterfaceProgress: CGFloat
    let distanceBlurScale: CGFloat
    let hiddenInterfaceBlurScale: CGFloat
    let viewportHeight: CGFloat
    let lyricStride: CGFloat
    let activeBlurIntensity: CGFloat
    let focusBlurRadius: CGFloat
    let motionProfile: AppleMusicLyricsMotionProfile?
    let distanceDimAmount: Double
    let dimAmount: Double
    let focusEffectAnimation: Animation?
    let usesIncreasedContrast: Bool
    let accessibilityLabelText: String
    let accessibilityValueText: String
    let accessibilityHintText: String
    let onTap: () -> Void
    let onLongPress: () -> Void
    let onAnnotationHeightChange: (CGFloat) -> Void
    let onGeometryChange: (AppleMusicLyricGeometryMeasurement) -> Void
    let onRowDisappear: () -> Void

    static func == (
        lhs: AppleMusicLyricRowView,
        rhs: AppleMusicLyricRowView
    ) -> Bool {
        lhs.line == rhs.line
            && lhs.isPlaybackLine == rhs.isPlaybackLine
            && lhs.isVisualScaleFocusLine == rhs.isVisualScaleFocusLine
            && lhs.isActualPlaybackLine == rhs.isActualPlaybackLine
            && lhs.isActiveIndependentVocalLine
                == rhs.isActiveIndependentVocalLine
            && lhs.isRetainedCascadeLine == rhs.isRetainedCascadeLine
            && lhs.isSelected == rhs.isSelected
            && lhs.allowsTap == rhs.allowsTap
            && lhs.allowsLongPress == rhs.allowsLongPress
            && lhs.isActive == rhs.isActive
            && lhs.visualHighlightedLyricID == rhs.visualHighlightedLyricID
            && lhs.movementPhase == rhs.movementPhase
            && lhs.focusTransition == rhs.focusTransition
            && lhs.usesPseudoTiming == rhs.usesPseudoTiming
            && lhs.fontSize == rhs.fontSize
            && lhs.romanizationFontSize == rhs.romanizationFontSize
            && lhs.fontWeight == rhs.fontWeight
            && lhs.duetLayoutEnabled == rhs.duetLayoutEnabled
            && lhs.romanizationEnabled == rhs.romanizationEnabled
            && lhs.romanizationReadingAlignment
                == rhs.romanizationReadingAlignment
            && lhs.showsTranslation == rhs.showsTranslation
            && lhs.showsRomanization == rhs.showsRomanization
            && lhs.reservesAnnotationSpace == rhs.reservesAnnotationSpace
            && lhs.annotationLayoutAnimation == rhs.annotationLayoutAnimation
            && lhs.annotationVisibilityAnimation
                == rhs.annotationVisibilityAnimation
            && lhs.visualScale == rhs.visualScale
            && lhs.visualScaleAnimation == rhs.visualScaleAnimation
            && lhs.promotedLayoutScale == rhs.promotedLayoutScale
            && lhs.lyricLayoutWidth == rhs.lyricLayoutWidth
            && lhs.focusAnchorY == rhs.focusAnchorY
            && lhs.hiddenInterfaceProgress == rhs.hiddenInterfaceProgress
            && lhs.distanceBlurScale == rhs.distanceBlurScale
            && lhs.hiddenInterfaceBlurScale == rhs.hiddenInterfaceBlurScale
            && lhs.viewportHeight == rhs.viewportHeight
            && lhs.lyricStride == rhs.lyricStride
            && lhs.activeBlurIntensity == rhs.activeBlurIntensity
            && lhs.focusBlurRadius == rhs.focusBlurRadius
            && lhs.motionProfile == rhs.motionProfile
            && lhs.distanceDimAmount == rhs.distanceDimAmount
            && lhs.dimAmount == rhs.dimAmount
            && lhs.focusEffectAnimation == rhs.focusEffectAnimation
            && lhs.usesIncreasedContrast == rhs.usesIncreasedContrast
            && lhs.accessibilityLabelText == rhs.accessibilityLabelText
            && lhs.accessibilityValueText == rhs.accessibilityValueText
            && lhs.accessibilityHintText == rhs.accessibilityHintText
    }

    var body: some View {
        let baseRow = LyricRowPresentationTimeline(
            lyricID: line.id,
            focusedLyricID: visualHighlightedLyricID,
            movementPhase: movementPhase,
            focusTransition: focusTransition,
            isActive: isActive,
            rowContent: { focusColorProgress in
                lyricRowBody(focusColorProgress: focusColorProgress)
            },
            presentation: { (
                rowContent: LyricPressInteraction<SynchronizedLyricText>,
                movementOffset: CGFloat,
                focusProgress: LyricFocusVisualProgress
            ) in
                applyRowPresentation(
                    to: rowContent,
                    movementOffset: movementOffset,
                    focusProgress: focusProgress
                )
            }
        )

        Group {
            if motionProfile == nil {
                baseRow
                    .blur(
                        radius: isActiveIndependentVocalLine
                            ? 0
                            : focusBlurRadius
                    )
                    .animation(focusEffectAnimation, value: focusBlurRadius)
            } else {
                baseRow
            }
        }
        .onGeometryChange(for: AppleMusicLyricGeometryMeasurement.self) {
            geometry in
            AppleMusicLyricGeometryMeasurement(
                frame: geometry.frame(in: .scrollView(axis: .vertical)),
                layoutHeight: geometry.size.height
            )
        } action: { measurement in
            onGeometryChange(measurement)
        }
        .onDisappear(perform: onRowDisappear)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityValue(accessibilityValueText)
        .accessibilityHint(accessibilityHintText)
        .accessibilityAddTraits(allowsTap ? .isButton : [])
        .accessibilityAction {
            onTap()
        }
    }

    private func applyRowPresentation<Content: View>(
        to rowContent: Content,
        movementOffset: CGFloat,
        focusProgress: LyricFocusVisualProgress
    ) -> some View {
        let isIndependentVocal = isActiveIndependentVocalLine
        let focusAnchorY = self.focusAnchorY
        let hiddenInterfaceProgress = self.hiddenInterfaceProgress
        let distanceBlurScale = self.distanceBlurScale
        let hiddenInterfaceBlurScale = self.hiddenInterfaceBlurScale
        let viewportHeight = self.viewportHeight
        let lyricStride = self.lyricStride
        let activeBlurIntensity = self.activeBlurIntensity
        let motionProfile = self.motionProfile
        let distanceDimAmount = self.distanceDimAmount

        return rowContent
            .opacity(resolvedRowOpacity(focusProgress: focusProgress.color))
            .contentShape(.rect)
            .visualEffect { content, geometry in
                let frame = geometry.frame(
                    in: .scrollView(axis: .vertical)
                )
                let visualMidY = frame.midY + movementOffset
                let distance = AppleMusicLyricsView.lyricVisualDistance(
                    visualMidY: visualMidY,
                    focusAnchorY: focusAnchorY,
                    expandedBottomProgress: hiddenInterfaceProgress
                )
                let activeDistanceBlurScale =
                    distanceBlurScale
                    + (hiddenInterfaceBlurScale - distanceBlurScale)
                        * hiddenInterfaceProgress
                let bottomRevealOpacity =
                    AppleMusicLyricsView.lyricBottomRevealOpacity(
                        frame: frame,
                        movementOffset: movementOffset,
                        viewportHeight: viewportHeight
                    )
                let distanceOpacity: Double =
                    if isIndependentVocal {
                        1
                    } else if motionProfile == nil {
                        AppleMusicLyricsView.lyricOpacity(
                            forPixelDistance: distance,
                            lyricStride: lyricStride,
                            dimAmount: distanceDimAmount,
                            focusProgress: focusProgress.color
                        )
                    } else {
                        1
                    }
                let blurRadius = isIndependentVocal
                    ? 0
                    : AppleMusicLyricsView.lyricDistanceBlurRadius(
                        forPixelDistance: distance,
                        lyricStride: lyricStride,
                        intensity:
                            activeBlurIntensity * activeDistanceBlurScale,
                        focusProgress: focusProgress.blur,
                        motionProfile: motionProfile
                    )
                return content
                    .blur(radius: blurRadius)
                    .opacity(distanceOpacity * bottomRevealOpacity)
                    .offset(y: movementOffset)
            }
    }

    private func resolvedRowOpacity(focusProgress: CGFloat) -> Double {
        if isRetainedCascadeLine {
            return 0
        }
        if isActiveIndependentVocalLine {
            return 1
        }
        if motionProfile == nil {
            return AppleMusicLyricsView.lyricEmphasis(
                focusProgress: focusProgress,
                isBrowsingFocus: false,
                dimAmount: dimAmount
            )
        }
        return AppleMusicLyricsView.appleMusicLyricFocusOpacity(
            focusProgress: focusProgress,
            motionProfile: motionProfile,
            usesIncreasedContrast: usesIncreasedContrast
        )
    }

    private func lyricRowBody(
        focusColorProgress: CGFloat
    ) -> LyricPressInteraction<SynchronizedLyricText> {
        LyricPressInteraction(
            isSelected: isSelected,
            allowsTap: allowsTap,
            allowsLongPress: allowsLongPress,
            onTap: onTap,
            onLongPress: onLongPress
        ) { interactionBackgroundProgress in
            SynchronizedLyricText(
                line: line,
                isPlaybackLine: isPlaybackLine,
                isVocalActive: isActualPlaybackLine,
                isAnimationActive: isActive,
                playbackFocusProgress: focusColorProgress,
                usesPseudoTiming: usesPseudoTiming,
                fontSize: fontSize,
                romanizationFontSize: romanizationFontSize,
                fontWeight: fontWeight,
                alignment: .resolved(
                    for: line,
                    duetLayoutEnabled: duetLayoutEnabled
                ),
                primaryColor: .white,
                showsTranslation: showsTranslation,
                showsRomanization: romanizationEnabled && showsRomanization,
                usesRomanizationReadingAlignment: romanizationReadingAlignment,
                includesRomanization: true,
                reservesAnnotationSpace: reservesAnnotationSpace,
                onAnnotationHeightChange: onAnnotationHeightChange,
                annotationLayoutAnimation: annotationLayoutAnimation,
                annotationVisibilityAnimation: annotationVisibilityAnimation,
                interactionBackgroundOpacity:
                    0.12 * interactionBackgroundProgress,
                visualScale: visualScale,
                visualScaleAnimation: visualScaleAnimation,
                promotedLayoutScale: promotedLayoutScale,
                layoutWidth: lyricLayoutWidth,
                motionProfile: motionProfile,
                suppressesTimedGlyphBlur:
                    motionProfile != nil && usesIncreasedContrast
            )
        }
    }
}
