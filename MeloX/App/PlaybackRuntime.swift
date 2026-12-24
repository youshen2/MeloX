import Foundation

/// Shared by SwiftUI and background audio intents. Creating this runtime does not
/// require a window or start playback.
@MainActor
final class PlaybackRuntime {
    static let shared = PlaybackRuntime()

    let settings: AppSettings
    let api: NeteaseAPI
    let library: LibraryStore
    let downloads: DownloadStore
    let lyricsNotifications: LyricsNotificationController
    let player: PlayerStore
    let widget: PlaybackWidgetCoordinator

    private init() {
        let settings = AppSettings()
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled {
            settings.hasCompletedOnboarding = true
            settings.setAppLanguage(.simplifiedChinese)
            settings.lastSelectedTab = .home
            if ProcessInfo.processInfo.environment["MELOX_UI_LIBRARY_HOME"] == "1" {
                settings.setTab(.libraryAlbums, visible: true, in: .home)
            }
        }
        #endif
        let api = NeteaseAPI(settings: settings)
        let library = LibraryStore(api: api, settings: settings)
        let downloads = DownloadStore(api: api, settings: settings)
        let notifications = LyricsNotificationController(preferences: settings.lyricsNotifications)
        let player = PlayerStore(
            api: api, settings: settings, library: library, downloads: downloads,
            lyricsNotificationController: notifications,
            onPlaybackRecorded: { song in library.recordRecentlyPlayed(song) }
        )
        self.settings = settings
        self.api = api
        self.library = library
        self.downloads = downloads
        self.lyricsNotifications = notifications
        self.player = player
        widget = PlaybackWidgetCoordinator(player: player, library: library, settings: settings)
    }
}
