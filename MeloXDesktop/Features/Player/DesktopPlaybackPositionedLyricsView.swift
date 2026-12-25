import SwiftUI

/// Resolves the initial playback focus inside the lyrics subtree so the outer
/// player chrome does not observe progress and rebuild open menus every tick.
struct DesktopPlaybackPositionedLyricsView: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var compact = false
    var allowsLyricBlur = true
    var foregroundColor: Color = .primary
    var isActive = true
    var isPresented = true
    var keepsPlaybackFocusSynchronized = false
    var visualScale: CGFloat = 1
    /// Compensates an outer top inset so the focused line stays in Music's
    /// upper-half pretty-mode focus band instead of drifting down with the
    /// padded SwiftUI viewport.
    var focusLift: CGFloat = 0

    private var effectiveVisualScale: CGFloat {
        max(visualScale, 1)
    }

    /// The full player always sits on artwork; panels follow the color scheme.
    private var usesLightInk: Bool {
        !compact || colorScheme == .dark
    }

    var body: some View {
        GeometryReader { geometry in
            lyrics(width: geometry.size.width / effectiveVisualScale)
                .frame(
                    width: geometry.size.width / effectiveVisualScale,
                    height: geometry.size.height / effectiveVisualScale
                )
                .scaleEffect(effectiveVisualScale, anchor: .topLeading)
                .frame(
                    width: geometry.size.width,
                    height: geometry.size.height,
                    alignment: .topLeading
                )
        }
    }

    @ViewBuilder private func lyrics(width: CGFloat) -> some View {
        if model.settings.usesMelismaRenderer, !model.lyrics.lyrics.isEmpty {
            MelismaLyricsSurface(lines: model.lyrics.lyrics, player: model.player, settings: model.settings,
                                 active: isActive && isPresented, usesLightInk: usesLightInk, allowsBlur: allowsLyricBlur,
                                 viewportWidth: width, compact: compact)
                // Dark ink would vanish in an additive blend.
                .blendMode(usesLightInk ? .plusLighter : .normal)
        } else {
            legacyLyrics
        }
    }

    private var legacyLyrics: some View {
        DesktopLyricsScrollView(
            compact: compact,
            allowsLyricBlur: allowsLyricBlur,
            foregroundColor: foregroundColor,
            initialFocusID: model.currentLyricsFocusID,
            isActive: isActive,
            isPresented: isPresented,
            keepsPlaybackFocusSynchronized:
                keepsPlaybackFocusSynchronized,
            visualScale: effectiveVisualScale,
            focusLift: focusLift / effectiveVisualScale
        )
    }
}
