import SwiftUI

struct SongLyricsReaderView: View {
    @Environment(PlayerStore.self) private var player

    let song: Song
    let lyrics: [LyricLine]
    let isPureMusic: Bool
    let isLoading: Bool

    var body: some View {
        Group {
            if isLoading && lyrics.isEmpty {
                ProgressView("ui.song.credits.lyrics_loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if isPureMusic && lyrics.isEmpty {
                ContentUnavailableView(
                    "ui.song.credits.pure_music",
                    systemImage: "music.note"
                )
            } else if lyrics.isEmpty {
                ContentUnavailableView(
                    "ui.song.credits.lyrics_unavailable",
                    systemImage: "quote.bubble"
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(lyrics) { line in
                            Button {
                                jumpToLine(line)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(line.text)
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)

                                    if let translation = line.translation,
                                       !translation.isEmpty {
                                        Text(translation)
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(song.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func jumpToLine(_ line: LyricLine) {
        if player.currentSong?.id == song.id {
            player.seek(to: line.time)
        } else {
            Task {
                await player.play(song, in: [song])
                if line.time > 0 {
                    player.seek(to: line.time)
                }
            }
        }
    }
}
