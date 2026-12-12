import SwiftUI

struct SongCreditsHeaderView: View {
    @Environment(PlayerStore.self) private var player

    let song: Song

    var body: some View {
        VStack(spacing: 0) {
            ArtworkImage(url: song.album?.artworkURL, cornerRadius: 14)
                .frame(width: 216, height: 216)
                .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
                .accessibilityLabel(
                    L10n.format("ui.song.artwork_accessibility", song.name)
                )

            song.markedTitle
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, 20)
                .padding(.horizontal, 20)

            if let metadataLine {
                Text(metadataLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.top, 6)
                    .padding(.horizontal, 20)
            }

            Button {
                handlePlayTap()
            } label: {
                Label(
                    isPlayingCurrentSong
                        ? L10n.string("ui.common.pause")
                        : L10n.string("ui.common.play"),
                    systemImage: isPlayingCurrentSong ? "pause.fill" : "play.fill"
                )
                .font(.headline)
                .frame(minWidth: 196, minHeight: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .padding(.top, 18)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var isCurrentSong: Bool {
        player.currentSong?.id == song.id
    }

    private var isPlayingCurrentSong: Bool {
        isCurrentSong && player.isPlaying
    }

    private var metadataLine: String? {
        var components: [String] = []
        let artistText = song.artistText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artistText.isEmpty {
            components.append(artistText)
        }
        if let albumName = song.album?.name.trimmingCharacters(in: .whitespacesAndNewlines),
           !albumName.isEmpty {
            components.append(albumName)
        }
        if let publishTime = song.publishTime ?? song.album?.publishTime,
           publishTime > 0 {
            let date = Date(timeIntervalSince1970: publishTime / 1_000)
            let formattedDate = date.formatted(
                Date.FormatStyle(date: .long, time: .omitted).locale(L10n.locale)
            )
            components.append(formattedDate)
        }
        guard !components.isEmpty else { return nil }
        return L10n.joined(
            components,
            separatorKey: "ui.common.metadata_separator"
        )
    }

    private func handlePlayTap() {
        if isCurrentSong {
            player.togglePlayback()
        } else {
            Task { await player.play(song, in: [song]) }
        }
    }
}
