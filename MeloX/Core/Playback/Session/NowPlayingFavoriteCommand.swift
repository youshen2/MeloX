import MediaPlayer
import Observation

@MainActor
final class NowPlayingFavoriteCommand {
    private let command = MPRemoteCommandCenter.shared().likeCommand
    private let library: LibraryStore
    private let settings: AppSettings
    private var songID: Int?
    private var target: Any?
    private var observation: Task<Void, Never>?

    init(library: LibraryStore, settings: AppSettings) {
        self.library = library
        self.settings = settings
        command.isEnabled = false
        command.isActive = false
    }

    isolated deinit {
        observation?.cancel()
        if let target { command.removeTarget(target) }
    }

    func represent(_ item: Song?) {
        let song = item.flatMap { $0.id > 0 && $0.musicSource == nil && !$0.isPodcastProgram ? $0 : nil }
        guard song?.id != songID else { return }
        songID = song?.id
        observation?.cancel()
        if let target { command.removeTarget(target) }
        target = nil
        command.isEnabled = false
        command.isActive = false
        guard let song else { return }

        target = command.addTarget { @Sendable [weak self] event in
            guard let feedback = event as? MPFeedbackCommandEvent else { return .commandFailed }
            let isLiked = !feedback.isNegative
            let handle: @MainActor @Sendable () -> MPRemoteCommandHandlerStatus = { [weak self] in
                self?.setLiked(isLiked, for: song) ?? .noActionableNowPlayingItem
            }
            if Thread.isMainThread { return MainActor.assumeIsolated(handle) }
            return DispatchQueue.main.sync(execute: handle)
        }

        let states = Observations { [library, settings] in
            let enabled = settings.systemFavoriteCommandEnabled && library.hasCurrentFavoriteStatus
            let liked = enabled && library.contains(song: song)
            let title = L10n.string(liked ? "ui.common.unfavorite" : "ui.common.favorite", locale: settings.appLanguage.locale)
            return (enabled: enabled, liked: liked, title: title)
        }
        observation = Task { [weak self] in
            for await state in states {
                guard !Task.isCancelled, let self, self.songID == song.id else { return }
                command.localizedTitle = state.title
                command.localizedShortTitle = state.title
                command.isActive = state.liked
                command.isEnabled = state.enabled
            }
        }
    }

    func setLiked(_ liked: Bool, for song: Song) -> MPRemoteCommandHandlerStatus {
        guard songID == song.id, settings.systemFavoriteCommandEnabled, library.hasCurrentFavoriteStatus else {
            return .noActionableNowPlayingItem
        }
        library.setSongLiked(song, isLiked: liked)
        return .success
    }
}
