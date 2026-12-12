import SwiftUI

/// Keep transport and seek controls separate from the artwork's expand button.
struct TabletMiniPlayerView: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.layoutDirection) private var layoutDirection

    let artworkTransitionID: String
    let artworkTransitionNamespace: Namespace.ID
    let onExpand: (NowPlayingPage?) -> Void

    @State private var availableWidth: CGFloat = 0
    @State private var scrub = PlaybackScrub()

    var body: some View {
        if let song = player.currentSong {
            HStack(spacing: 16) {
                artworkButton(song: song)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)

                transportControls

                if availableWidth >= 900 {
                    seekControl(song: song)
                        .frame(width: min(availableWidth * 0.24, 280))
                }

                HStack(spacing: 4) {
                    if !song.isPodcastProgram {
                        Button {
                            onExpand(.lyrics)
                        } label: {
                            Image(systemName: "quote.bubble")
                                .font(.system(size: 19))
                                .frame(width: 44, height: 44)
                                .contentShape(.circle)
                        }
                        .accessibilityLabel("ui.settings.lyrics.title")
                        .accessibilityIdentifier("tablet-mini-lyrics")
                    }

                    Button {
                        onExpand(.queue)
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 19))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .accessibilityLabel("ui.player.queue")
                    .accessibilityIdentifier("tablet-mini-queue")
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .frame(maxWidth: 1_280)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) {
                if availableWidth < 900 {
                    progressLine(song: song)
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                availableWidth = width
            }
        }
    }

    private func artworkButton(song: Song) -> some View {
        Button {
            onExpand(nil)
        } label: {
            HStack(spacing: 12) {
                ArtworkImage(url: song.album?.artworkURL, cornerRadius: 8)
                    .frame(width: 46, height: 46)
                    .matchedTransitionSource(
                        id: artworkTransitionID,
                        in: artworkTransitionNamespace
                    )

                VStack(alignment: .leading, spacing: 3) {
                    song.markedTitle
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(song.artistText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .accessibilityLabel(Text(verbatim: song.accessibleName))
        .accessibilityValue(Text(verbatim: song.artistText))
        .accessibilityIdentifier("tablet-mini-open")
    }

    private var transportControls: some View {
        HStack(spacing: 4) {
            Button {
                Task { await player.previous() }
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .accessibilityLabel("ui.player.previous")

            Button(action: player.togglePlayback) {
                Group {
                    if player.isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 24, weight: .semibold))
                            .contentTransition(reducesMotion ? .identity : .symbolEffect(.replace))
                    }
                }
                .frame(width: 48, height: 44)
                .contentShape(.circle)
            }
            .accessibilityLabel(
                player.isPlaying
                    ? L10n.string("ui.player.pause")
                    : L10n.string("ui.common.play")
            )

            Button {
                Task { await player.next() }
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .accessibilityLabel("ui.player.next")
        }
    }

    private func seekControl(song: Song) -> some View {
        let maximum = duration(for: song)
        return VStack(spacing: 0) {
            // Width changes can replace the slider in the middle of a drag.
            Slider(
                value: scrub.binding(for: player, maximum: maximum, seeksOutsideDrag: false),
                in: 0...maximum,
                onEditingChanged: { scrub.editing($0, player: player) }
            )
            .sliderThumbVisibility(.hidden)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in
                scrub.cancel()
            }
            .onDisappear { scrub.cancel() }
            .tint(.primary)
            .accessibilityLabel("ui.player.progress")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: stepProgress(forward: true, maximum: maximum)
                case .decrement: stepProgress(forward: false, maximum: maximum)
                @unknown default: break
                }
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                let forward = (press.key == .rightArrow) == (layoutDirection == .leftToRight)
                stepProgress(forward: forward, maximum: maximum)
                return .handled
            }

            HStack {
                Text(timeString(scrub.position(for: player)))
                Spacer()
                Text("−\(timeString(max(maximum - scrub.position(for: player), 0)))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func stepProgress(forward: Bool, maximum: TimeInterval) {
        let step = max(1, maximum * 0.05)
        player.seek(to: min(maximum, max(0, player.progress + (forward ? step : -step))))
    }

    private func progressLine(song: Song) -> some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.red.opacity(0.7))
                .frame(width: proxy.size.width * min(max(player.progress / duration(for: song), 0), 1))
        }
        .frame(height: 2)
        .padding(.horizontal, 18)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func duration(for song: Song) -> TimeInterval {
        max(player.duration, TimeInterval(song.durationMS) / 1_000, 1)
    }

    private func timeString(_ value: TimeInterval) -> String {
        guard value.isFinite else { return "0:00" }
        let seconds = max(0, Int(value))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
