import SwiftUI

struct DesktopPlaybackControls: View {
    @Environment(DesktopAppModel.self) private var model
    var prominent = false
    var tint: Color = .primary
    var prominentWidth: CGFloat = 320
    var prominentEdgeInset: CGFloat = 0
    var prominentScale: CGFloat = 1
    var secondaryTintOpacity = 0.58

    private var controlScale: CGFloat {
        prominent ? max(prominentScale, 1) : 1
    }

    var body: some View {
        Group {
            if prominent {
                prominentControls
            } else {
                compactControls
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
    }

    private var prominentControls: some View {
        HStack(spacing: 0) {
            shuffleButton
                .frame(width: 28 * controlScale)
            Spacer(minLength: 0)
            previousButton
                .frame(width: 36 * controlScale)
            Spacer(minLength: 0)
            playButton
                .frame(width: 48 * controlScale)
            Spacer(minLength: 0)
            nextButton
                .frame(width: 36 * controlScale)
            Spacer(minLength: 0)
            repeatButton
                .frame(width: 28 * controlScale)
        }
        .padding(.horizontal, prominentEdgeInset)
        .frame(width: prominentWidth)
    }

    private var compactControls: some View {
        HStack(spacing: 0) {
            shuffleButton.frame(width: 28, height: 28)
            previousButton.frame(width: 28, height: 28)
            playButton.frame(width: 36, height: 36)
            nextButton.frame(width: 28, height: 28)
            repeatButton.frame(width: 28, height: 28)
        }
        .frame(width: 148, height: 36)
    }

    private var shuffleButton: some View {
        Button {
            model.player.toggleShuffle()
        } label: {
            Image(systemName: "shuffle")
                .font(
                    .system(
                        size: (prominent ? 16 : 11) * controlScale,
                        weight: .semibold
                    )
                )
                .foregroundStyle(
                    model.player.isShuffled
                        ? .red
                        : tint.opacity(secondaryTintOpacity)
                )
        }
        .help(
            model.player.isShuffled
                ? L10n.string("ui.player.shuffle_off")
                : L10n.string("ui.player.shuffle_on")
        )
    }

    private var previousButton: some View {
        Button {
            Task { await model.player.previous() }
        } label: {
            Image(systemName: "backward.fill")
                .font(
                    .system(
                        size: (prominent ? 24 : 13) * controlScale,
                        weight: .semibold
                    )
                )
        }
        .help(L10n.string("ui.player.previous"))
    }

    private var playButton: some View {
        Button {
            model.player.togglePlayback()
        } label: {
            // The glyph stays in the layout and the spinner is overlaid, so the
            // button keeps the glyph's size and the symbol transition. Swapping
            // the whole branch would make the row shrink to the spinner.
            // Pressing during a load does not cancel: Desktop `togglePlayback`
            // resolves to play whenever `isLoading`, so it is a no-op on an
            // autoplay load and turns a restore load into playback.
            Image(systemName: model.player.isPlaying ? "pause.fill" : "play.fill")
                .font(
                    .system(
                        size: (prominent ? 30 : 19) * controlScale,
                        weight: .semibold
                    )
                )
                .contentTransition(
                    .symbolEffect(
                        .replace,
                        options: .speed(DesktopPlayerMotion.playbackSymbolSpeed)
                    )
                )
                .opacity(model.player.isLoading ? 0 : 1)
                .overlay {
                    if model.player.isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(controlScale)
                    }
                }
                // A transparent glyph would shrink the hit area to the spinner.
                .contentShape(Rectangle())
        }
        .keyboardShortcut(
            DesktopPlaybackKeyboardShortcuts.togglePlayback
        )
        .help(
            model.player.isLoading
                ? L10n.string("ui.downloads.preparing")
                : model.player.isPlaying
                    ? L10n.string("ui.desktop.player.pause_space")
                    : L10n.string("ui.desktop.player.play_space")
        )
    }

    private var nextButton: some View {
        Button {
            Task { await model.player.next() }
        } label: {
            Image(systemName: "forward.fill")
                .font(
                    .system(
                        size: (prominent ? 24 : 13) * controlScale,
                        weight: .semibold
                    )
                )
        }
        .disabled(!model.player.canPlayNext)
        .help(L10n.string("ui.player.next"))
    }

    private var repeatButton: some View {
        Button {
            model.player.cycleRepeatMode()
        } label: {
            Image(systemName: model.player.repeatMode.systemImage)
                .font(
                    .system(
                        size: (prominent ? 16 : 11) * controlScale,
                        weight: .semibold
                    )
                )
                .foregroundStyle(
                    model.player.repeatMode == .off
                        ? tint.opacity(secondaryTintOpacity)
                        : .red
                )
        }
        .help(model.player.repeatMode.accessibilityTitle)
    }
}

struct DesktopPlaybackProgress: View {
    @State private var scrub = PlaybackScrub()
    @Environment(DesktopAppModel.self) private var model
    var tint: Color = .primary
    var showsTimes = true

    var body: some View {
        VStack(spacing: 0) {
            Slider(
                value: scrub.binding(for: model.player, maximum: max(model.player.duration, 1)),
                in: 0...max(model.player.duration, 1),
                onEditingChanged: { scrub.editing($0, player: model.player) }
            )
            .tint(tint)
            .controlSize(.mini)

            if showsTimes {
                HStack {
                    Text(format(scrub.position(for: model.player)))
                    Spacer()
                    Text("−\(format(max(model.player.duration - scrub.position(for: model.player), 0)))")
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(tint.opacity(0.60))
                .padding(.top, 10)
            }
        }
    }

    private func format(_ time: TimeInterval) -> String {
        guard time.isFinite else { return "0:00" }
        let seconds = max(Int(time), 0)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct DesktopVolumeControl: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tint: Color = .primary
    @Binding var isExpanded: Bool
    @State private var volumeAnimationTrigger = 0
    @State private var isDraggingVolume = false
    @State private var isHoveringVolume = false

    var body: some View {
        if model.playbackVolume.isControlVisible {
            surfacedControl
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(.capsule)
                .onHover { hovering in
                    isHoveringVolume = hovering
                    guard !hovering, !isDraggingVolume, isExpanded else { return }
                    isExpanded = false
                }
                .animation(
                    reduceMotion
                        ? nil
                        : DesktopPlayerMotion.volume,
                    value: isExpanded
                )
        }
    }

    private var surfacedControl: some View {
        controlContent
            .frame(
                width: DesktopBottomPlayerMetrics.trailingControlWidth
                    + (isExpanded ? expansionWidth : 0),
                alignment: .trailing
            )
            .background {
                Group {
                    if #available(macOS 26.0, *) {
                        Color.clear.glassEffect(
                            isExpanded ? .regular.interactive() : .identity,
                            in: .capsule
                        )
                    } else {
                        Capsule().fill(tint.opacity(isExpanded ? 0.08 : 0))
                    }
                }
                .padding(.horizontal, isExpanded ? -1.5 : 0)
            }
    }

    // The slider replaces the lyrics, queue and AirPlay buttons and their gaps.
    private let trackSpacing: CGFloat = 14
    private let expandedLeadingInset: CGFloat = 15
    private let buttonInset: CGFloat = 9

    private var expansionWidth: CGFloat {
        3 * (DesktopBottomPlayerMetrics.trailingControlWidth
            + DesktopBottomPlayerMetrics.trailingControlSpacing)
    }

    private var trackWidth: CGFloat {
        expansionWidth - trackSpacing - (expandedLeadingInset - buttonInset)
    }

    private var controlContent: some View {
        HStack(spacing: isExpanded ? trackSpacing : 0) {
            // Grow from the speaker without translating the track past it.
            volumeTrack
                .scaleEffect(x: isExpanded ? 1 : 0, y: 1, anchor: .trailing)
                .frame(width: isExpanded ? trackWidth : 0, alignment: .trailing)
                .clipped()
                .animation(reduceMotion ? nil : DesktopPlayerMotion.volume, value: isExpanded)
                .opacity(isExpanded ? 1 : 0)
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: isExpanded ? 0.16 : 0.08),
                    value: isExpanded
                )
                .allowsHitTesting(isExpanded)
                .accessibilityHidden(!isExpanded)
                .disabled(!isExpanded)

            Button {
                handleVolumeButton()
            } label: {
                Image(systemName: volumeSymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(
                        .bounce,
                        options: reduceMotion ? .nonRepeating : .default,
                        value: volumeAnimationTrigger
                    )
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(
                isExpanded
                    ? L10n.string("ui.desktop.player.toggle_mute")
                    : L10n.string("ui.desktop.player.show_volume")
            )
        }
        .padding(.leading, isExpanded ? expandedLeadingInset : buttonInset)
        .padding(.trailing, buttonInset)
        .frame(height: isExpanded ? 40 : 36)
        .contentShape(.capsule)
    }

    private var volumeTrack: some View {
        let volume = model.playbackVolume
        return Rectangle()
            .fill(tint.opacity(0.25))
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(tint)
                    .frame(width: trackWidth * volume.volume)
            }
            .frame(width: trackWidth, height: 8)
            .clipShape(.capsule)
            .frame(height: 28)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDraggingVolume = true
                        volume.setVolume(min(max(value.location.x / trackWidth, 0), 1))
                    }
                    .onEnded { _ in
                        isDraggingVolume = false
                        if !isHoveringVolume { isExpanded = false }
                    }
            )
            .accessibilityRepresentation {
                Slider(
                    value: Binding(get: { volume.volume }, set: { volume.setVolume($0) }),
                    in: 0...1
                )
                .accessibilityLabel("ui.player.volume")
            }
            .help(L10n.string("ui.player.volume"))
    }

    private func handleVolumeButton() {
        guard isExpanded else {
            isExpanded = true
            return
        }

        model.playbackVolume.toggleMuted()
        volumeAnimationTrigger += 1
    }

    private var volumeSymbol: String {
        switch model.playbackVolume.volume {
        case ...0.001: "speaker.slash.fill"
        case ..<0.35: "speaker.wave.1.fill"
        case ..<0.7: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}
