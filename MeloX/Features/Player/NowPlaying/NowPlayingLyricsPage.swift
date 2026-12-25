import SwiftUI

enum NowPlayingLyricsPresentation: Equatable {
    case portrait
    case landscape
    case tablet
}

struct NowPlayingLyricsPage: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(PlayerStore.self) private var player
    @Environment(LyricsStore.self) private var lyricsStore
    @Environment(AppSettings.self) private var settings

    let song: Song
    let lyrics: [LyricLine]
    let errorMessage: String?
    let highlightedLyricID: LyricLine.ID?
    let isActive: Bool
    let presentation: NowPlayingLyricsPresentation
    let isInterfaceHidden: Bool
    let artworkNamespace: Namespace.ID
    let usesArtworkTransition: Bool
    let showsSongHeader: Bool
    let focusAnchorOffset: CGFloat?
    let onInterfaceInteraction: (() -> Void)?
    let onInterfaceVisibilityChange: ((Bool) -> Void)?
    let onInitialFocusPrepared: (() -> Void)?

    @State private var melismaSharePresentation: LyricSharePresentation?

    init(
        song: Song,
        lyrics: [LyricLine],
        errorMessage: String?,
        highlightedLyricID: LyricLine.ID?,
        isActive: Bool = true,
        presentation: NowPlayingLyricsPresentation = .portrait,
        isInterfaceHidden: Bool = false,
        artworkNamespace: Namespace.ID,
        usesArtworkTransition: Bool = true,
        showsSongHeader: Bool = true,
        focusAnchorOffset: CGFloat? = nil,
        onInterfaceInteraction: (() -> Void)? = nil,
        onInterfaceVisibilityChange: ((Bool) -> Void)? = nil,
        onInitialFocusPrepared: (() -> Void)? = nil
    ) {
        self.song = song
        self.lyrics = lyrics
        self.errorMessage = errorMessage
        self.highlightedLyricID = highlightedLyricID
        self.isActive = isActive
        self.presentation = presentation
        self.isInterfaceHidden = isInterfaceHidden
        self.artworkNamespace = artworkNamespace
        self.usesArtworkTransition = usesArtworkTransition
        self.showsSongHeader = showsSongHeader
        self.focusAnchorOffset = focusAnchorOffset
        self.onInterfaceInteraction = onInterfaceInteraction
        self.onInterfaceVisibilityChange = onInterfaceVisibilityChange
        self.onInitialFocusPrepared = onInitialFocusPrepared
    }

    var body: some View {
        VStack(spacing: lyricsContentSpacing) {
            if presentation == .portrait, showsSongHeader {
                songHeader
            }

            if lyricsStore.songID == song.id, let text = lyricsStore.plainText {
                ScrollView {
                    Text(verbatim: text)
                        .font(.title2.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .onAppear { onInitialFocusPrepared?() }
            } else {
                lyricsStyleContent
                    .id(settings.lyricsStyle)
                    .transition(.opacity)
            }
        }
        .padding(.top, sharedSongHeaderInset)
        .padding(.bottom, portraitContentBottomInset)
        .animation(
            accessibilityReduceMotion ? nil : .smooth(duration: 0.3),
            value: settings.lyricsStyle
        )
    }

    private var songHeader: some View {
        NowPlayingSongHeader(
            song: song,
            artworkNamespace: artworkNamespace,
            usesReferenceLayout: usesReferencePortraitLayout,
            usesArtworkTransition: usesArtworkTransition
        )
    }

    @ViewBuilder
    private var lyricsStyleContent: some View {
        switch settings.lyricsStyle {
        case .appleMusic where settings.usesMelismaRenderer && !lyrics.isEmpty:
            MelismaLyricsPageContent(
                song: song,
                lyrics: lyrics,
                isActive: isActive,
                presentation: presentation,
                isInterfaceHidden: isInterfaceHidden,
                bottomOverlayHeight: appleMusicBottomOverlayHeight,
                reduceMotion: accessibilityReduceMotion,
                onInterfaceVisibilityChange: onInterfaceVisibilityChange,
                onInitialFocusPrepared: onInitialFocusPrepared,
                onShareLyric: { line in
                    melismaSharePresentation = LyricSharePresentation(
                        song: song,
                        lyrics: lyrics,
                        initialLyricID: line.id
                    )
                }
            )
            .equatable()
            .sheet(item: $melismaSharePresentation) { presentation in
                LyricsShareExperienceView(presentation: presentation)
                    .presentationDetents([.large])
            }
        case .appleMusic:
            AppleMusicLyricsView(
                lyrics: lyrics,
                errorMessage: errorMessage,
                highlightedLyricID: highlightedLyricID,
                isActive: isActive,
                isInterfaceHidden: isInterfaceHidden,
                bottomOverlayHeight: appleMusicBottomOverlayHeight,
                focusAnchorOffset: focusAnchorOffset,
                onInterfaceInteraction: onInterfaceInteraction,
                onInterfaceVisibilityChange:
                    onInterfaceVisibilityChange,
                onInitialFocusPrepared: onInitialFocusPrepared
            )
        case .eva:
            EVALyricsView(
                lyrics: lyrics,
                errorMessage: errorMessage,
                highlightedLyricID: highlightedLyricID,
                onToggleInterface: onInterfaceInteraction
            )
        case .textPV:
            TextPVLyricsView(
                lyrics: lyrics,
                errorMessage: errorMessage,
                highlightedLyricID: highlightedLyricID,
                onToggleInterface: onInterfaceInteraction
            )
        }
    }

    private var appleMusicBottomOverlayHeight: CGFloat {
        switch presentation {
        case .portrait:
            NowPlayingBottomControls.overlayHeight
        case .landscape:
            50
        case .tablet:
            0
        }
    }

    private var portraitContentBottomInset: CGFloat {
        guard presentation == .portrait else { return 0 }
        return settings.lyricsStyle == .appleMusic
            ? 12
            : NowPlayingBottomControls.coreHeight
    }

    private var usesReferencePortraitLayout: Bool {
        presentation == .portrait && settings.lyricsStyle == .appleMusic
    }

    private var lyricsContentSpacing: CGFloat {
        guard presentation == .portrait else { return 0 }
        return usesReferencePortraitLayout ? 16 : 18
    }

    private var sharedSongHeaderInset: CGFloat {
        guard presentation == .portrait, !showsSongHeader else {
            return 0
        }
        return NowPlayingSongHeader.referenceHeight
            + lyricsContentSpacing
    }

}

/// Isolates the MelismaKit surface, viewport mask, and additive blend mode from
/// `highlightedLyricID` changes in `NowPlayingLyricsPage` so SwiftUI skips
/// re-evaluating the masked `GeometryReader` subtree on every lyric line switch.
private struct MelismaLyricsPageContent: View, Equatable {
    @Environment(PlayerStore.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.nowPlayingStage) private var stage
    @Environment(\.lyricsPresentationOpacity) private var presentationOpacity

    /// Global position, including the page transition's offset.
    @State private var origin: CGPoint?

    let song: Song
    let lyrics: [LyricLine]
    let isActive: Bool
    let presentation: NowPlayingLyricsPresentation
    let isInterfaceHidden: Bool
    let bottomOverlayHeight: CGFloat
    let reduceMotion: Bool
    let onInterfaceVisibilityChange: ((Bool) -> Void)?
    let onInitialFocusPrepared: (() -> Void)?
    let onShareLyric: (LyricLine) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.song.id == rhs.song.id,
              lhs.isActive == rhs.isActive,
              lhs.presentation == rhs.presentation,
              lhs.isInterfaceHidden == rhs.isInterfaceHidden,
              lhs.bottomOverlayHeight == rhs.bottomOverlayHeight,
              lhs.reduceMotion == rhs.reduceMotion,
              lhs.lyrics.count == rhs.lyrics.count
        else { return false }
        let sameStorage = lhs.lyrics.withUnsafeBufferPointer { a in
            rhs.lyrics.withUnsafeBufferPointer { b in
                a.baseAddress == b.baseAddress
            }
        }
        return sameStorage || lhs.lyrics == rhs.lyrics
    }

    var body: some View {
        GeometryReader { proxy in
            let viewportHeight = max(proxy.size.height, 1)
            let visibleRatio = min(
                1,
                max(0.45, (viewportHeight - bottomOverlayHeight) / viewportHeight)
            )
            let bottomClear: CGFloat = isInterfaceHidden ? 1.0 : visibleRatio
            let bottomOpaque: CGFloat = isInterfaceHidden ? 0.92 : visibleRatio * 0.84
            Group {
                if let stage, usesSharedCanvas {
                    MelismaLyricsSurface(
                        lines: lyrics,
                        player: player,
                        settings: settings,
                        active: isActive,
                        stage: stage,
                        placement: origin.map {
                            StageLyricsPlacement(
                                origin: $0,
                                pageSize: CGSize(width: proxy.size.width, height: viewportHeight),
                                focusY: viewportHeight * 0.075,
                                topFade: viewportHeight * 0.06,
                                bottom: .init(
                                    opaque: viewportHeight * bottomOpaque,
                                    clear: viewportHeight * bottomClear
                                ),
                                opacity: presentationOpacity
                            )
                        },
                        horizontalPadding: presentation == .portrait ? 32 : 20,
                        isInterfaceHidden: isInterfaceHidden,
                        onInterfaceVisibilityChange: onInterfaceVisibilityChange,
                        onShareLyric: onShareLyric
                    )
                    .onGeometryChange(for: CGPoint.self) {
                        $0.frame(in: .global).origin
                    } action: {
                        origin = $0
                    }
                } else {
                    MelismaLyricsSurface(
                        lines: lyrics,
                        player: player,
                        settings: settings,
                        active: isActive,
                        visibleCanvasSize: CGSize(
                            width: proxy.size.width,
                            height: viewportHeight * bottomClear
                        ),
                        horizontalPadding: presentation == .portrait ? 32 : 20,
                        isInterfaceHidden: isInterfaceHidden,
                        onInterfaceVisibilityChange: onInterfaceVisibilityChange,
                        onShareLyric: onShareLyric
                    )
                    .mask(
                        AppleMusicLyricsView.viewportMask(
                            topOpaque: 0.06,
                            bottomOpaque: bottomOpaque,
                            bottomClear: bottomClear
                        )
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 0.28),
                            value: isInterfaceHidden
                        )
                    )
                    .blendMode(.plusLighter)
                }
            }
            .onAppear { onInitialFocusPrepared?() }
        }
        .padding(.horizontal, presentation == .portrait ? -32 : 0)
    }

    /// Only the Melisma backdrop is drawn on the canvas the lyrics can join.
    private var usesSharedCanvas: Bool {
        settings.playerBackgroundStyle == .melisma
    }
}
