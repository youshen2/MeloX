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
            PlaybackWidgetEntryView(state: entry.state)
        }
        .configurationDisplayName(L10n.string("ui.widget.playback.name"))
        .description(L10n.string("ui.widget.playback.description"))
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct PlaybackWidgetEntryView: View {
    let state: PlaybackWidgetState
    @Environment(\.widgetFamily) private var family

    var body: some View { PlaybackWidgetView(state: state, family: family) }
}

struct PlaybackWidgetView: View {
    let state: PlaybackWidgetState
    let family: WidgetFamily
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var locale: Locale {
        (AppLanguage(rawValue: state.language) ?? .system).locale
    }

    private func text(_ key: String) -> String {
        L10n.string(key, locale: locale)
    }

    var body: some View {
        GeometryReader { geometry in
            if family == .systemMedium {
                mediumContent(size: geometry.size)
            } else {
                smallContent(size: geometry.size)
            }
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

    private func smallContent(size: CGSize) -> some View {
        let artworkSize = min(96, max(56, size.height - 90))
        return VStack(spacing: 8) {
            artwork
                .frame(width: artworkSize, height: artworkSize)
                .frame(maxWidth: .infinity)
            Text(compactInformation)
                .font(.system(size: size.height < 170 ? 13 : 14, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
                .invalidatableContent()
            controls
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
        .frame(width: size.width, height: size.height)
    }

    private var compactInformation: String {
        if let error = state.errorMessage { return error }
        guard state.songID != nil else { return "MeloX" }
        if state.isLoading { return text("ui.widget.playback.loading") }
        let artist = state.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        return artist.isEmpty ? state.title : "\(state.title) - \(artist)"
    }

    private func mediumContent(size: CGSize) -> some View {
        let artworkSize = min(132, max(88, size.height - 32), size.width * 0.39)
        return HStack(spacing: 18) {
            artwork
                .frame(width: artworkSize, height: artworkSize)
            VStack(alignment: .leading, spacing: 0) {
                songInformation(titleSize: 16, artistSize: 12, centered: false)
                Spacer(minLength: 12)
                controls
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .frame(width: size.width, height: size.height)
    }

    private func songInformation(titleSize: CGFloat, artistSize: CGFloat, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: centered ? 2 : 6) {
            Text(state.songID == nil ? "MeloX" : state.title)
                .font(.system(size: titleSize, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            Text(subtitle)
                .font(.system(size: artistSize, weight: .medium))
                .lineLimit(1)
                .opacity(state.errorMessage == nil ? 0.72 : 1)
        }
        .invalidatableContent()
    }

    private var controlHeight: CGFloat { family == .systemMedium ? 44 : 32 }

    @ViewBuilder
    private var controls: some View {
        if let songID = state.songID {
            HStack(spacing: 0) {
                if family == .systemMedium {
                    control(.previous, songID: songID, symbol: "backward.end.fill",
                            label: text("ui.player.previous"))
                } else {
                    favoriteControl(songID: songID)
                }
                control(.togglePlayback, songID: songID,
                        symbol: state.isPlaying ? "pause.fill" : "play.fill",
                        label: text(state.isPlaying ? "ui.player.pause" : "ui.widget.playback.resume"),
                        prominent: true)
                control(.next, songID: songID, symbol: "forward.end.fill",
                        label: text("ui.player.next"), enabled: state.canPlayNext)
                if family == .systemMedium { favoriteControl(songID: songID) }
            }
            .frame(height: controlHeight)
        } else {
            Label(text("ui.widget.playback.open"), systemImage: "play.fill")
                .font(.system(size: 11, weight: .semibold))
                .frame(height: controlHeight)
        }
    }

    private func favoriteControl(songID: Int) -> some View {
        control(.toggleFavorite, songID: songID,
                symbol: state.isLiked ? "heart.fill" : "heart",
                label: text(state.isLiked ? "ui.common.unfavorite" : "ui.common.favorite"),
                enabled: state.canLike)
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
                .widgetAccentedRenderingMode(action == .toggleFavorite ? .fullColor : nil)
                .font(.system(size: prominent ? 25 : 19, weight: .semibold))
                .foregroundStyle(action == .toggleFavorite
                                 ? (state.isLiked ? Color.red : Color.white)
                                 : (renderingMode == .fullColor ? Color.white : Color.primary))
                .frame(maxWidth: .infinity, minHeight: controlHeight)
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

#Preview(as: .systemMedium) {
    PlaybackWidget()
} timeline: {
    PlaybackWidgetEntry(date: .now, state: PlaybackWidgetProvider.preview)
    PlaybackWidgetEntry(date: .now, state: .empty)
}
