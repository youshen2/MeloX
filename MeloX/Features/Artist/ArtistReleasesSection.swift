import SwiftUI

struct ArtistReleasesSection: View {
    let title: LocalizedStringKey
    let albums: [Album]
    let palette: ArtworkDetailPalette
    let blurredBackdropImage: CGImage?
    let horizontalPadding: CGFloat
    let cardSize: CGFloat

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    ArtistAlbumsGridView(
                        title: title,
                        albums: albums,
                        palette: palette,
                        blurredBackdropImage: blurredBackdropImage
                    )
                } label: {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, horizontalPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(albums.prefix(12)) { album in
                            let route = MusicRoute.album(album)
                            NavigationLink(value: route) {
                                MediaCardView(
                                    title: album.markedName,
                                    subtitle: albumSubtitle(album),
                                    artworkURL: album.artworkURL,
                                    artworkSize: cardSize
                                )
                                .frame(width: cardSize, alignment: .topLeading)
                            }
                            .buttonStyle(.plain)
                            .musicMatchedTransitionSource(for: route)
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                }
            }
        }
    }

    private func albumSubtitle(_ album: Album) -> String? {
        if let publishTime = album.publishTime, publishTime > 0 {
            let year = Calendar.current.component(
                .year,
                from: Date(timeIntervalSince1970: publishTime / 1_000)
            )
            return L10n.format("ui.common.year", year)
        }
        return album.type
    }
}

struct ArtistAlbumsGridView: View {
    let title: LocalizedStringKey
    let albums: [Album]
    let palette: ArtworkDetailPalette
    let blurredBackdropImage: CGImage?

    var body: some View {
        GeometryReader { proxy in
            let grid = MediaCardGridLayout(
                containerWidth: proxy.size.width,
                horizontalPadding: 16,
                minimumItemWidth: 150,
                spacing: 16
            )

            ZStack {
                MusicCollectionArtworkBackdrop(
                    blurredArtworkImage: blurredBackdropImage,
                    palette: palette
                )

                ScrollView {
                    LazyVGrid(columns: grid.columns, spacing: 20) {
                        ForEach(albums) { album in
                            let route = MusicRoute.album(album)
                            NavigationLink(value: route) {
                                MediaCardView(
                                    title: album.markedName,
                                    subtitle: albumSubtitle(album),
                                    artworkURL: album.artworkURL,
                                    artworkSize: grid.itemWidth
                                )
                            }
                            .buttonStyle(.plain)
                            .musicMatchedTransitionSource(for: route)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
        }
        .foregroundStyle(.primary)
        .environment(\.colorScheme, palette.colorScheme)
        .toolbarColorScheme(palette.colorScheme, for: .navigationBar, .tabBar)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func albumSubtitle(_ album: Album) -> String? {
        if let publishTime = album.publishTime, publishTime > 0 {
            let year = Calendar.current.component(
                .year,
                from: Date(timeIntervalSince1970: publishTime / 1_000)
            )
            return L10n.format("ui.common.year", year)
        }
        return album.type
    }
}
