import AppIntents

enum PlaybackWidgetAction: String, AppEnum {
    case togglePlayback
    case previous
    case next
    case toggleFavorite

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Playback action" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [
            .togglePlayback: "Play or pause",
            .previous: "Previous song",
            .next: "Next song",
            .toggleFavorite: "Like or unlike"
        ]
    }
}

/// AudioPlaybackIntent routes the command to the app process, including a cold launch.
/// The extension never creates a second audio engine or reads account credentials.
struct PlaybackWidgetIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Playback controls"
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Action") var action: PlaybackWidgetAction
    @Parameter(title: "Song") var songID: Int

    init() {
        action = .togglePlayback
        songID = 0
    }

    init(_ action: PlaybackWidgetAction, songID: Int = 0) {
        self.action = action
        self.songID = songID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if MELOX_APP
        await PlaybackRuntime.shared.widget.perform(action, songID: songID)
        #endif
        return .result()
    }
}
