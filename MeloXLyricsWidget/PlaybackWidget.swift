import AppIntents
import ImageIO
import SwiftUI
import WidgetKit

struct PlaybackWidgetEntry: TimelineEntry {
    let date: Date
    let state: PlaybackWidgetState
}

struct PlaybackWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlaybackWidgetEntry {
        PlaybackWidgetEntry(date: .now, state: Self.preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (PlaybackWidgetEntry) -> Void) {
        let state = context.isPreview ? Self.preview : PlaybackWidgetStore().load()
        completion(PlaybackWidgetEntry(date: .now, state: state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlaybackWidgetEntry>) -> Void) {
        let entry = PlaybackWidgetEntry(date: .now, state: PlaybackWidgetStore().load())
        // The app requests reloads on track, transport, favorite and artwork changes.
        // No polling or per-second timeline updates are needed.
        completion(Timeline(entries: [entry], policy: .never))
    }

    static var preview: PlaybackWidgetState {
        var state = PlaybackWidgetState.empty
        state.songID = 1
        state.title = "MeloX"
        state.artist = L10n.string("ui.widget.playback.resume")
        state.canLike = true
        state.canPlayNext = true
        return state
    }
}

struct PlaybackWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: PlaybackWidgetState.kind, provider: PlaybackWidgetProvider()) { entry in
            PlaybackWidgetView(state: entry.state)
        }
        .configurationDisplayName(L10n.string("ui.widget.playback.name"))
        .description(L10n.string("ui.widget.playback.description"))
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct PlaybackWidgetView: View {
    let state: PlaybackWidgetState
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var locale: Locale {
        (AppLanguage(rawValue: state.language) ?? .system).locale
    }

    private func text(_ key: String) -> String {
        L10n.string(key, locale: locale)
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 170
            let artworkSize = min(78, max(48, geometry.size.height - 101))
            VStack(spacing: 8) {
                artwork
                    .frame(width: artworkSize, height: artworkSize)
                    .frame(maxWidth: .infinity)
                VStack(spacing: 2) {
                    Text(state.songID == nil ? "MeloX" : state.title)
                        .font(.system(size: compact ? 13 : 14, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                        .opacity(state.errorMessage == nil ? 0.72 : 1)
                }
                .invalidatableContent()

                if let songID = state.songID {
                    HStack(spacing: 0) {
                        control(.toggleFavorite, songID: songID,
                                symbol: state.isLiked ? "heart.fill" : "heart",
                                label: text(state.isLiked ? "ui.common.unfavorite" : "ui.common.favorite"),
                                enabled: state.canLike)
                        control(.togglePlayback, songID: songID,
                                symbol: state.isPlaying ? "pause.fill" : "play.fill",
                                label: text(state.isPlaying ? "ui.player.pause" : "ui.widget.playback.resume"),
                                prominent: true)
                        control(.next, songID: songID, symbol: "forward.end.fill",
                                label: text("ui.player.next"), enabled: state.canPlayNext)
                    }
                    .frame(height: 32)
                } else {
                    Label(text("ui.widget.playback.open"), systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(height: 32)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 12)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .foregroundStyle(renderingMode == .fullColor ? Color.white : Color.primary)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [
                    Color(red: state.backgroundRed + 0.12,
                          green: state.backgroundGreen + 0.12,
                          blue: state.backgroundBlue + 0.12),
                    Color(red: state.backgroundRed * 0.5,
                          green: state.backgroundGreen * 0.5,
                          blue: state.backgroundBlue * 0.5)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
        .widgetURL(PlaybackWidgetState.nowPlayingURL)
    }

    private var subtitle: String {
        if let error = state.errorMessage { return error }
        if state.songID == nil { return text("ui.widget.playback.empty") }
        if state.isLoading { return text("ui.widget.playback.loading") }
        return state.artist
    }

    private var artwork: some View {
        GeometryReader { geometry in
            ZStack {
                Circle()
                    .fill(.black.opacity(0.7))
                Circle()
                    .strokeBorder(.white.opacity(0.08), lineWidth: 6)
                if let data = state.artworkData,
                   let source = CGImageSourceCreateWithData(data as CFData, nil),
                   let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .widgetAccentedRenderingMode(.fullColor)
                        .scaledToFill()
                        .frame(width: geometry.size.width * 0.74, height: geometry.size.height * 0.74)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 5, y: 3)
        .accessibilityLabel(text("ui.widget.playback.open_player"))
    }

    private func control(
        _ action: PlaybackWidgetAction, songID: Int, symbol: String,
        label: String, enabled: Bool = true, prominent: Bool = false
    ) -> some View {
        Button(intent: PlaybackWidgetIntent(action, songID: songID)) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 25 : 19, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

#Preview(as: .systemSmall) {
    PlaybackWidget()
} timeline: {
    PlaybackWidgetEntry(date: .now, state: PlaybackWidgetProvider.preview)
    PlaybackWidgetEntry(date: .now, state: .empty)
}
