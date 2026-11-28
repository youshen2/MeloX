import Nuke
import NukeUI
import SwiftUI
import UIKit

struct ArtistDetailHeroView: View {
    let artist: Artist
    let heroArtworkURL: URL?
    let palette: ArtworkDetailPalette
    let songs: [Song]
    let isFollowed: Bool
    let isChangingFollowState: Bool
    let canFollow: Bool
    let isPlayingArtist: Bool
    let onShowInfo: () -> Void
    let onPlay: () -> Void
    let onToggleFollow: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    var body: some View {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let heroHeight: CGFloat = isPad ? 500 : 456

        ZStack(alignment: .bottom) {
            portraitLayer(height: heroHeight)

            LinearGradient(
                colors: [
                    Color.black.opacity(0.32),
                    .clear,
                ],
                startPoint: .top,
                endPoint: .center
            )
            .frame(height: 150)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.28),
                    .init(color: palette.backgroundColor.opacity(0.45), location: 0.56),
                    .init(color: palette.backgroundColor.opacity(0.88), location: 0.80),
                    .init(color: palette.backgroundColor, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 18) {
                Text(artist.name)
                    .font(.system(size: isPad ? 52 : 42, weight: .black))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .foregroundStyle(.primary)
                    .shadow(
                        color: palette.prefersDarkAppearance
                            ? .black.opacity(0.35)
                            : .clear,
                        radius: 12,
                        y: 4
                    )
                    .padding(.horizontal, 24)

                actionButtons
            }
            .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    private func portraitLayer(height: CGFloat) -> some View {
        GeometryReader { proxy in
            if let heroArtworkURL {
                LazyImage(
                    request: ImageRequest(url: heroArtworkURL),
                    transaction: Transaction(
                        animation: accessibilityReduceMotion ? nil : .easeOut(duration: 0.22)
                    )
                ) { state in
                    if let image = state.image {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(
                                width: proxy.size.width,
                                height: height,
                                alignment: .top
                            )
                            .clipped()
                    } else {
                        palette.backgroundColor
                    }
                }
            } else {
                palette.backgroundColor
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private var actionButtons: some View {
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 20) {
                Button(action: onShowInfo) {
                    Image(systemName: "info")
                        .font(.title3.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .accessibilityLabel("ui.artist.info.title")

                Button(action: onPlay) {
                    Image(systemName: isPlayingArtist ? "pause.fill" : "play.fill")
                        .font(.title.weight(.bold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .tint(primaryActionBackground)
                .foregroundStyle(primaryActionForeground)
                .disabled(songs.isEmpty)
                .accessibilityLabel("ui.artist.play_popular_songs")

                Button(action: onToggleFollow) {
                    Image(systemName: isFollowed ? "star.fill" : "star")
                        .font(.title3.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .disabled(isChangingFollowState || !canFollow)
                .accessibilityLabel(
                    isFollowed
                        ? L10n.string("ui.desktop.artist.following")
                        : L10n.string("ui.desktop.artist.follow")
                )
            }
        }
    }

    private var primaryActionBackground: Color {
        colorScheme == .dark ? .white : .black
    }

    private var primaryActionForeground: Color {
        colorScheme == .dark ? .black : .white
    }
}
