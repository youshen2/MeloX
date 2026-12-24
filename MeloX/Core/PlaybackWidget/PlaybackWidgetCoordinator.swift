import Foundation
import ImageIO
import Observation
import OSLog
import UIKit
import WidgetKit

@MainActor
final class PlaybackWidgetCoordinator {
    private static let logger = Logger(subsystem: "MeloX", category: "PlaybackWidget")
    private let player: PlayerStore
    private let library: LibraryStore
    private let settings: AppSettings
    private let store = PlaybackWidgetStore()
    private var published: PlaybackWidgetState
    private var observation: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var artworkRequest: String?
    private var actionTail: Task<Void, Never>?
    private var actionID: UUID?
    private var actionError: String?
    private var actionErrorSongID: Int?
    private var lifecycleObservers: [NSObjectProtocol] = []

    init(player: PlayerStore, library: LibraryStore, settings: AppSettings) {
        self.player = player
        self.library = library
        self.settings = settings
        published = store.load()

        let states = Observations { [weak self] in self?.currentState() }
        observation = Task { [weak self] in
            for await state in states {
                guard !Task.isCancelled, let self else { return }
                guard let state else { continue }
                publish(state)
                prepareArtwork()
            }
        }
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.player.checkpointPlayback() }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.player.checkpointPlayback()
                var state = self.published
                state.isPlaying = false
                state.isLoading = false
                self.publish(state)
            }
        })
    }

    isolated deinit {
        observation?.cancel()
        artworkTask?.cancel()
        for observer in lifecycleObservers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Serialize widget taps, and always consult the real player rather than a
    /// potentially stale widget's play/pause icon. A cold launch resumes playback.
    func perform(_ action: PlaybackWidgetAction, songID: Int) async {
        let previous = actionTail
        let identifier = UUID()
        actionID = identifier
        let task = Task { @MainActor [self] in
            await previous?.value
            actionError = nil
            actionErrorSongID = nil
            player.suppressAutomaticLaunchPlayback = true
            await player.restore(prepareAudio: false)
            switch action {
            case .togglePlayback:
                await player.togglePlaybackFromWidget()
            case .previous:
                player.dismissPlaybackIssue()
                await player.previous()
                // The app can restart the current song instead of moving back.
                // Start audio as well when that happens while paused or cold.
                if !player.isPlaybackRequested, player.playbackIssue == nil {
                    await player.togglePlaybackFromWidget()
                }
            case .next:
                if player.canPlayNext { await player.next() }
            case .toggleFavorite:
                if let song = player.currentSong, song.id == songID {
                    do { try await library.toggleSongFromWidget(song) }
                    catch {
                        actionError = L10n.string("ui.widget.playback.favorite_failed")
                        actionErrorSongID = song.id
                    }
                } else {
                    actionError = L10n.string("ui.widget.playback.song_changed")
                    actionErrorSongID = player.currentSong?.id
                }
            }
            player.checkpointPlayback()
            if let state = currentState() { publish(state) }
            prepareArtwork()
        }
        actionTail = task
        await task.value
        if actionID == identifier { actionTail = nil; actionID = nil }
    }

    private func currentState() -> PlaybackWidgetState? {
        guard player.hasRestoredPlayback else { return nil }
        guard let song = player.currentSong else {
            var state = PlaybackWidgetState.empty
            state.language = settings.appLanguage.rawValue
            return state
        }
        var state = published.songID == song.id ? published : .empty
        state.songID = song.id
        state.title = song.name
        state.artist = song.artistText
        state.isPlaying = player.isPlaybackRequested
        state.isLoading = player.isLoading
        state.canPlayNext = player.canPlayNext
        state.canLike = library.isLoggedIn && song.id > 0
            && song.musicSource == nil && !song.isPodcastProgram
        if library.hasCurrentFavoriteStatus { state.isLiked = library.contains(song: song) }
        if !state.canLike { state.isLiked = false }
        state.errorMessage = (actionErrorSongID == song.id ? actionError : nil)
            ?? (player.playbackIssue == nil ? nil : L10n.string("ui.widget.playback.failed"))
        state.language = settings.appLanguage.rawValue
        return state
    }

    private func publish(_ state: PlaybackWidgetState) {
        guard state != published else { return }
        do {
            try store.save(state)
            published = state
            WidgetCenter.shared.reloadTimelines(ofKind: PlaybackWidgetState.kind)
        } catch {
            Self.logger.error("Unable to share playback widget state: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func prepareArtwork() {
        guard let song = player.currentSong, let url = song.album?.artworkURL else {
            artworkTask?.cancel()
            artworkTask = nil
            artworkRequest = nil
            return
        }
        let request = "\(song.id):\(url.absoluteString)"
        guard request != artworkRequest else { return }
        artworkRequest = request
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            do {
                let source = try await ArtworkDataLoader.data(from: url, preferredPixelSize: 256)
                let artwork = await Task.detached(priority: .utility) {
                    Self.prepareArtworkData(source)
                }.value
                try Task.checkCancellation()
                guard let self, artworkRequest == request, player.currentSong?.id == song.id,
                      let artwork, var state = currentState() else { return }
                state.artworkData = artwork.data
                state.backgroundRed = artwork.red
                state.backgroundGreen = artwork.green
                state.backgroundBlue = artwork.blue
                publish(state)
            } catch {
                // Keep matching cached artwork offline. Allow a later state change to retry.
                if let self, artworkRequest == request { artworkRequest = nil }
            }
        }
    }

    private nonisolated static func prepareArtworkData(_ source: Data) ->
        (data: Data, red: Double, green: Double, blue: Double)? {
        guard let data = ArtworkThumbnailEncoder.jpegData(
            from: source, maximumPixelSize: 256, compressionQuality: 0.78, maximumByteCount: 48_000
        ), let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                bytesPerRow: 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        // Keep a dark background so the white controls remain legible on bright covers.
        return (data, Double(pixel[0]) / 255 * 0.55,
                Double(pixel[1]) / 255 * 0.55, Double(pixel[2]) / 255 * 0.55)
    }
}
