import AVFoundation
import MediaPlayer
import OSLog
import UIKit

@MainActor
final class NowPlayingSession {
    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((TimeInterval) -> Void)?

    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var nowPlayingInfo: [String: Any] = [:]
    private var artworkTask: Task<Void, Never>?
    private var representedSongID: Int?
    private let settings: AppSettings
    private let api: NeteaseAPI
    private var representedSong: Song?
    private var artworkData: Data?
    private var animatedArtworkTask: Task<Void, Never>?
    private var animatedArtworkRequestID: UUID?
    private var animatedArtworkRequest: AnimatedArtworkRequest?
    private var preparedAnimatedArtwork: Any?
    private var animatedArtworkStopped = false
    private static let logger = Logger(
        subsystem: "moye.MeloX",
        category: "NowPlayingArtwork"
    )

    private var nowPlayingCenter: MPNowPlayingInfoCenter {
        .default()
    }

    private var commandCenter: MPRemoteCommandCenter {
        .shared()
    }

    init(settings: AppSettings, api: NeteaseAPI) {
        self.settings = settings
        self.api = api
        installRemoteCommands()
    }

    deinit {
        artworkTask?.cancel()
        animatedArtworkTask?.cancel()
        #if os(iOS)
        if #available(iOS 26.0, *) {
            let request = animatedArtworkRequest
            Task { @MainActor in request?.cancel() }
        }
        #endif
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }
    }

    func setSong(
        _ song: Song,
        duration: TimeInterval,
        queueIndex: Int,
        queueCount: Int,
        lyricsDisplaySettings: NowPlayingLyricsDisplaySettings
    ) {
        let artworkChanged = representedSongID != song.id
            || representedSong?.album?.artworkURL != song.album?.artworkURL
        let previousArtwork = artworkChanged ? nil : nowPlayingInfo[MPMediaItemPropertyArtwork]
        let previousInfo = nowPlayingInfo
        representedSongID = song.id
        representedSong = song
        if artworkChanged {
            artworkTask?.cancel()
            artworkData = nil
            #if os(iOS)
            if #available(iOS 26.0, *) {
                removeAnimatedArtwork()
                animatedArtworkStopped = false
            }
            #endif
        }
        let metadata = NowPlayingLyricsFormatter.metadata(
            songTitle: song.name,
            songArtist: song.artistText,
            currentLyric: nil,
            settings: lyricsDisplaySettings
        )
        nowPlayingInfo = [
            MPMediaItemPropertyTitle: metadata.title,
            MPMediaItemPropertyArtist: metadata.subtitle,
            MPMediaItemPropertyAlbumTitle:
                song.podcastMetadata?.radioName
                ?? song.album?.name
                ?? "",
            MPMediaItemPropertyPersistentID: NSNumber(value: UInt64(max(song.id, 0))),
            MPMediaItemPropertyPlaybackDuration: max(duration, 0),
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyExternalContentIdentifier:
                song.podcastMetadata.map {
                    "netease:djprogram:\($0.programID)"
                } ?? "netease:song:\(song.id)",
            MPNowPlayingInfoPropertyServiceIdentifier: "netease-cloud-music",
            MPNowPlayingInfoPropertyPlaybackQueueIndex: max(queueIndex, 0),
            MPNowPlayingInfoPropertyPlaybackQueueCount: max(queueCount, 1),
        ]
        nowPlayingInfo[MPMediaItemPropertyArtwork] = previousArtwork
        #if os(iOS)
        if #available(iOS 26.0, *), !artworkChanged {
            nowPlayingInfo[MPNowPlayingInfoProperty3x4AnimatedArtwork] =
                previousInfo[MPNowPlayingInfoProperty3x4AnimatedArtwork]
        }
        #endif
        if let podcast = song.podcastMetadata {
            nowPlayingInfo[MPMediaItemPropertyPodcastTitle] =
                podcast.radioName
            nowPlayingInfo[MPNowPlayingInfoCollectionIdentifier] =
                "netease:djradio:\(podcast.radioID)"
        } else if let albumID = song.album?.id {
            nowPlayingInfo[MPNowPlayingInfoCollectionIdentifier] = "netease:album:\(albumID)"
        }
        nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
        if artworkChanged {
            loadArtwork(from: song.album?.artworkURL, songID: song.id)
        }
    }

    func updateCurrentLyric(
        _ lyric: String?,
        for song: Song,
        lyricsDisplaySettings: NowPlayingLyricsDisplaySettings
    ) {
        guard representedSongID == song.id else { return }

        let metadata = NowPlayingLyricsFormatter.metadata(
            songTitle: song.name,
            songArtist: song.artistText,
            currentLyric: lyric,
            settings: lyricsDisplaySettings
        )
        guard nowPlayingInfo[MPMediaItemPropertyTitle] as? String
                != metadata.title
                || nowPlayingInfo[MPMediaItemPropertyArtist] as? String
                    != metadata.subtitle else {
            return
        }

        nowPlayingInfo[MPMediaItemPropertyTitle] = metadata.title
        nowPlayingInfo[MPMediaItemPropertyArtist] = metadata.subtitle
        nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
    }

    func updatePlayback(
        position: TimeInterval,
        duration: TimeInterval,
        isPlaying: Bool
    ) {
        guard representedSongID != nil else { return }
        #if os(iOS)
        if #available(iOS 26.0, *), isPlaying, animatedArtworkStopped {
            animatedArtworkStopped = false
            animatedArtworkRequest?.resume()
            nowPlayingInfo[MPNowPlayingInfoProperty3x4AnimatedArtwork] = preparedAnimatedArtwork
        }
        #endif
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = max(duration, 0)
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(position, 0)
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        nowPlayingInfo[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
        nowPlayingCenter.playbackState = isPlaying ? .playing : .paused
        commandCenter.playCommand.isEnabled = !isPlaying
        commandCenter.pauseCommand.isEnabled = isPlaying
    }

    func clear() {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            removeAnimatedArtwork()
        }
        #endif
        representedSongID = nil
        representedSong = nil
        artworkData = nil
        artworkTask?.cancel()
        artworkTask = nil
        nowPlayingInfo = [:]
        nowPlayingCenter.nowPlayingInfo = nil
        nowPlayingCenter.playbackState = .stopped
    }

    private func installRemoteCommands() {
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = false
        commandCenter.togglePlayPauseCommand.isEnabled = false
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.stopCommand.isEnabled = false
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.isEnabled = false
        commandCenter.seekForwardCommand.isEnabled = false
        commandCenter.seekBackwardCommand.isEnabled = false
        commandCenter.changePlaybackRateCommand.isEnabled = false
        commandCenter.changeRepeatModeCommand.isEnabled = false
        commandCenter.changeShuffleModeCommand.isEnabled = false

        addTarget(to: commandCenter.playCommand) { [weak self] _ in
            Task { @MainActor in self?.onPlay?() }
            return .success
        }
        addTarget(to: commandCenter.pauseCommand) { [weak self] _ in
            Task { @MainActor in self?.onPause?() }
            return .success
        }
        addTarget(to: commandCenter.nextTrackCommand) { [weak self] _ in
            Task { @MainActor in self?.onNext?() }
            return .success
        }
        addTarget(to: commandCenter.previousTrackCommand) { [weak self] _ in
            Task { @MainActor in self?.onPrevious?() }
            return .success
        }
        addTarget(to: commandCenter.changePlaybackPositionCommand) { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = event.positionTime
            Task { @MainActor in self?.onSeek?(position) }
            return .success
        }
    }

    private func addTarget(
        to command: MPRemoteCommand,
        handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus
    ) {
        let target = command.addTarget(handler: handler)
        commandTargets.append((command, target))
    }

    private func loadArtwork(from url: URL?, songID: Int) {
        guard let url else { return }
        artworkTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                try Task.checkCancellation()
                guard let image = UIImage(data: data),
                      let self,
                      self.representedSongID == songID,
                      self.representedSong?.album?.artworkURL == url else { return }
                self.artworkData = data
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                self.nowPlayingCenter.nowPlayingInfo = self.nowPlayingInfo
                #if os(iOS)
                if #available(iOS 26.0, *) {
                    self.prepareAnimatedArtwork()
                }
                #endif
            } catch {
                // Artwork is optional; metadata and controls remain usable without it.
            }
        }
    }

    #if os(iOS)
    @available(iOS 26.0, *)
    func applyLockScreenArtworkPreference() {
        removeAnimatedArtwork()
        if !animatedArtworkStopped { prepareAnimatedArtwork() }
    }

    @available(iOS 26.0, *)
    func stopAnimatedArtwork() {
        animatedArtworkStopped = true
        animatedArtworkTask?.cancel()
        animatedArtworkTask = nil
        animatedArtworkRequest?.suspend()
        nowPlayingInfo.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
        nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
    }

    @available(iOS 26.0, *)
    private func removeAnimatedArtwork() {
        animatedArtworkTask?.cancel()
        animatedArtworkTask = nil
        animatedArtworkRequest?.cancel()
        animatedArtworkRequest = nil
        preparedAnimatedArtwork = nil
        nowPlayingInfo.removeValue(forKey: MPNowPlayingInfoProperty3x4AnimatedArtwork)
        animatedArtworkRequestID = nil
        if representedSongID != nil {
            nowPlayingCenter.nowPlayingInfo = nowPlayingInfo
        }
    }

    @available(iOS 26.0, *)
    private func prepareAnimatedArtwork() {
        guard settings.lockScreenFullScreenArtworkEnabled,
              !animatedArtworkStopped,
              MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(
                MPNowPlayingInfoProperty3x4AnimatedArtwork
              ),
              let song = representedSong,
              let data = artworkData else { return }
        let requestID = UUID()
        animatedArtworkRequestID = requestID
        animatedArtworkTask = Task { [weak self, api, settings] in
            do {
                var videoURL: URL?
                if !settings.cookie.isEmpty {
                    do {
                        videoURL = try await api.animatedArtworkVideoURL(for: song)
                    } catch {
                        try Task.checkCancellation()
                        Self.logger.error("Failed to resolve dynamic artwork: \(error.localizedDescription, privacy: .public)")
                    }
                }
                let preview = try await AnimatedArtworkStore.shared.previewData(from: data)
                try Task.checkCancellation()
                guard let self,
                      self.animatedArtworkRequestID == requestID,
                      self.settings.lockScreenFullScreenArtworkEnabled,
                      !self.animatedArtworkStopped,
                      let image = UIImage(data: preview) else { return }
                let request = AnimatedArtworkRequest(
                    id: requestID,
                    data: data,
                    videoURL: videoURL
                )
                let artworkHash = AnimatedArtworkStore.identifier(data: data, videoURL: videoURL)
                let artwork = MPMediaItemAnimatedArtwork(
                    artworkID: "\(song.id)-\(artworkHash)",
                    previewImageRequestHandler: { _ in image },
                    videoAssetFileURLRequestHandler: { _ in await request.fileURL() }
                )
                self.animatedArtworkRequest = request
                self.preparedAnimatedArtwork = artwork
                self.nowPlayingInfo[MPNowPlayingInfoProperty3x4AnimatedArtwork] = artwork
                self.nowPlayingCenter.nowPlayingInfo = self.nowPlayingInfo
                self.animatedArtworkTask = nil
            } catch is CancellationError {
                // 切歌和关闭功能会主动取消素材准备。
            } catch {
                Self.logger.error("Failed to prepare Lock Screen artwork: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    #endif
}
