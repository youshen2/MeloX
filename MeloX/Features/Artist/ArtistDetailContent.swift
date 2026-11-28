import SwiftUI

struct ArtistDetailContent: View {
    let artist: Artist
    let heroArtworkURL: URL?
    let songs: [Song]
    let albums: [Album]
    let palette: ArtworkDetailPalette
    let blurredBackdropImage: CGImage?
    let isFollowed: Bool
    let isChangingFollowState: Bool
    let canFollow: Bool
    let isPlayingArtist: Bool
    let onShowInfo: () -> Void
    let onPlay: () -> Void
    let onToggleFollow: () -> Void
    let onRefresh: () async -> Void

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width >= 600
            let horizontalPadding: CGFloat = isWide ? 28 : 16
            let cardSize: CGFloat = isWide ? 176 : 152

            ZStack {
                MusicCollectionArtworkBackdrop(
                    blurredArtworkImage: blurredBackdropImage,
                    palette: palette
                )

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        ArtistDetailHeroView(
                            artist: artist,
                            heroArtworkURL: heroArtworkURL,
                            palette: palette,
                            songs: songs,
                            isFollowed: isFollowed,
                            isChangingFollowState: isChangingFollowState,
                            canFollow: canFollow,
                            isPlayingArtist: isPlayingArtist,
                            onShowInfo: onShowInfo,
                            onPlay: onPlay,
                            onToggleFollow: onToggleFollow
                        )

                        if let latestAlbum {
                            ArtistLatestReleaseCard(album: latestAlbum)
                                .padding(.horizontal, horizontalPadding)
                        }

                        ArtistTopSongsSection(
                            artist: artist,
                            songs: songs,
                            palette: palette,
                            blurredBackdropImage: blurredBackdropImage,
                            horizontalPadding: horizontalPadding
                        )

                        if !fullAlbums.isEmpty && !singlesAndEPs.isEmpty {
                            ArtistReleasesSection(
                                title: "ui.common.albums",
                                albums: fullAlbums,
                                palette: palette,
                                blurredBackdropImage: blurredBackdropImage,
                                horizontalPadding: horizontalPadding,
                                cardSize: cardSize
                            )

                            ArtistReleasesSection(
                                title: "ui.artist.singles_and_eps",
                                albums: singlesAndEPs,
                                palette: palette,
                                blurredBackdropImage: blurredBackdropImage,
                                horizontalPadding: horizontalPadding,
                                cardSize: cardSize
                            )
                        } else if !albums.isEmpty {
                            ArtistReleasesSection(
                                title: "ui.common.albums",
                                albums: albums,
                                palette: palette,
                                blurredBackdropImage: blurredBackdropImage,
                                horizontalPadding: horizontalPadding,
                                cardSize: cardSize
                            )
                        }
                    }
                    .padding(.bottom, 36)
                }
                .scrollIndicators(.hidden)
                .refreshable {
                    await onRefresh()
                }
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .foregroundStyle(.primary)
    }

    private var latestAlbum: Album? {
        albums.max { lhs, rhs in
            (lhs.publishTime ?? 0) < (rhs.publishTime ?? 0)
        }
    }

    private var fullAlbums: [Album] {
        albums.filter { !isSingleOrEP($0) }
    }

    private var singlesAndEPs: [Album] {
        albums.filter(isSingleOrEP)
    }

    private func isSingleOrEP(_ album: Album) -> Bool {
        let type = album.type?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return type.contains("single") || type.contains("ep") || type.contains("单曲")
    }
}
