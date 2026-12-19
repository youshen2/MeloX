import AVKit
import SwiftUI

/// Renders one persistent player above the sidebar's native tab host.
/// The shell aligns it with the content column, independent of navigation.
struct DesktopGlobalBottomPlayer: View {
    @Environment(DesktopAppModel.self) private var model

    var body: some View {
        if model.player.currentSong != nil {
            DesktopBottomPlayer()
                .frame(maxWidth: DesktopBottomPlayerMetrics.outerWidth)
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
    }
}

/// Reserves content space for the single player bar rendered by the app shell.
struct DesktopTabBottomPlayerInset: View {
    @Environment(DesktopAppModel.self) private var model

    var body: some View {
        if model.player.currentSong != nil {
            Color.clear
                .frame(height: insetHeight)
                .accessibilityHidden(true)
        }
    }

    private var insetHeight: CGFloat {
        model.player.playbackIssue == nil
            ? DesktopBottomPlayerMetrics.regularGlobalInsetHeight
            : DesktopBottomPlayerMetrics.issueGlobalInsetHeight
    }
}

struct DesktopBottomPlayer: View {
    @Environment(DesktopAppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVolumeExpanded = false

    var body: some View {
        surfacedPlayer
            .shadow(color: .black.opacity(0.10), radius: 14, y: 7)
    }

    @ViewBuilder
    private var surfacedPlayer: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                playerContent
                    .glassEffect(
                        .regular,
                        in: .rect(cornerRadius: 27)
                    )
            }
        } else {
            playerContent
                .background(
                    .regularMaterial,
                    in: .rect(cornerRadius: 27, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .stroke(.white.opacity(0.42), lineWidth: 0.65)
                }
        }
    }

    private var playerContent: some View {
        VStack(spacing: 0) {
            if let issue = model.player.playbackIssue {
                HStack {
                    Label(issue.message, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                    Spacer()
                    Button("ui.common.retry") { Task { await model.player.retry() } }
                    Button {
                        model.player.dismissPlaybackIssue()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }

            HStack(spacing: 0) {
                DesktopPlaybackControls()
                    .frame(width: DesktopBottomPlayerMetrics.transportWidth)

                Color.clear
                    .frame(width: DesktopBottomPlayerMetrics.clusterSpacing)

                if let song = model.player.currentSong {
                    DesktopBottomMetadataSlot(song: song) {
                        model.ui.isNowPlayingPresented = true
                    }
                    .frame(maxWidth: .infinity)
                }

                Color.clear
                    .frame(width: DesktopBottomPlayerMetrics.clusterSpacing)

                trailingControls
            }
            .padding(.horizontal, DesktopBottomPlayerMetrics.horizontalInset)
            .frame(height: DesktopBottomPlayerMetrics.outerHeight)
        }
    }

    private var trailingControls: some View {
        let spacing = DesktopBottomPlayerMetrics.trailingControlSpacing
        let volumeSlot = DesktopBottomPlayerMetrics.trailingControlWidth + spacing
        let expanded = isVolumeExpanded && model.playbackVolume.isControlVisible

        return ZStack(alignment: .trailing) {
            HStack(spacing: spacing) {
                inspectorButton(
                    .lyrics,
                    systemImage: "quote.bubble",
                    title: L10n.string("ui.desktop.commands.show_lyrics")
                )

                inspectorButton(
                    .queue,
                    systemImage: "list.bullet",
                    title: L10n.string("ui.desktop.commands.show_queue")
                )

                DesktopAirPlayPicker()
                    .frame(width: DesktopBottomPlayerMetrics.trailingControlWidth, height: 36)
                    .help("AirPlay")
            }
            .padding(.trailing, model.playbackVolume.isControlVisible ? volumeSlot : 0)
            .opacity(expanded ? 0 : 1)
            .allowsHitTesting(!expanded)
            .accessibilityHidden(expanded)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: expanded)

            DesktopVolumeControl(isExpanded: $isVolumeExpanded)
        }
        .onChange(of: model.playbackVolume.isControlVisible) { _, visible in
            if !visible { isVolumeExpanded = false }
        }
    }

    private func inspectorButton(
        _ destination: DesktopInspector,
        systemImage: String,
        title: String
    ) -> some View {
        let isSelected = model.ui.inspector == destination

        return Button {
            model.ui.toggleInspector(destination)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isSelected ? Color.red : Color.primary)
                .frame(width: DesktopBottomPlayerMetrics.trailingControlWidth, height: 36)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(
            isSelected
                ? L10n.string("ui.common.selected")
                : L10n.string("ui.common.not_selected")
        )
    }
}

/// Leave the picker on the same default audio route as the sample-buffer
/// renderers, including both decks during an AutoMix transition.
private struct DesktopAirPlayPicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.labelColor, for: .normal)
        picker.setRoutePickerButtonColor(.systemRed, for: .active)
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {}
}
