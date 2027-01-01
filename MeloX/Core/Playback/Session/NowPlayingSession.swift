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

    private let favoriteCommand: NowPlayingFavoriteCommand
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

    init(settings: AppSettings, api: NeteaseAPI, library: LibraryStore) {
        favoriteCommand = NowPlayingFavoriteCommand(library: library, settings: settings)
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
        favoriteCommand.represent(song)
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
            if canPrepareAnimatedArtwork {
                if let request = animatedArtworkRequest,
                   request.id == animatedArtworkRequestID,
                   let preparedAnimatedArtwork {
                    request.resume()
                    nowPlayingInfo[MPNowPlayingInfoProperty3x4AnimatedArtwork] = preparedAnimatedArtwork
                } else if artworkData == nil, artworkTask == nil, let song = representedSong {
                    loadArtwork(from: song.album?.artworkURL, songID: song.id)
                } else {
                    prepareAnimatedArtwork()
                }
            }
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
        favoriteCommand.represent(nil)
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
        var requestURL = url
        #if os(iOS)
        if settings.lockScreenFullScreenArtworkEnabled,
           url.host?.hasSuffix(".music.126.net") == true,
           let highResolutionURL = makeArtworkURL(from: url.absoluteString, dimension: 2_048) {
            requestURL = highResolutionURL
        }
        #endif
        artworkTask = Task { [weak self, requestURL] in
            defer {
                if !Task.isCancelled { self?.artworkTask = nil }
            }
            do {
                let (data, _) = try await URLSession.shared.data(from: requestURL)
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
        if !animatedArtworkStopped {
            if settings.lockScreenFullScreenArtworkEnabled, let song = representedSong {
                artworkTask?.cancel()
                artworkData = nil
                loadArtwork(from: song.album?.artworkURL, songID: song.id)
            }
        }
    }

    @available(iOS 26.0, *)
    func stopAnimatedArtwork() {
        animatedArtworkStopped = true
        animatedArtworkTask?.cancel()
        animatedArtworkTask = nil
        if animatedArtworkRequest == nil { animatedArtworkRequestID = nil }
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
    private var canPrepareAnimatedArtwork: Bool {
        settings.lockScreenFullScreenArtworkEnabled
            && !animatedArtworkStopped
            && MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.contains(
                MPNowPlayingInfoProperty3x4AnimatedArtwork
            )
    }

    @available(iOS 26.0, *)
    private func prepareAnimatedArtwork() {
        guard canPrepareAnimatedArtwork,
              animatedArtworkTask == nil, animatedArtworkRequest == nil,
              let song = representedSong,
              representedSongID == song.id,
              let data = artworkData else { return }
        let requestID = UUID()
        animatedArtworkRequestID = requestID
        animatedArtworkTask = Task { [weak self, api, settings] in
            defer {
                if self?.animatedArtworkRequestID == requestID {
                    self?.animatedArtworkTask = nil
                }
            }
            do {
                try Task.checkCancellation()
                var videoURL: URL?
                if !settings.cookie.isEmpty {
                    do {
                        videoURL = try await api.animatedArtworkVideoURL(for: song)
                    } catch {
                        try Task.checkCancellation()
                        Self.logger.error("Artwork lookup: \(artworkFailure(error), privacy: .public)")
                    }
                }
                let preview = try await AnimatedArtworkStore.shared.previewData(from: data)
                let artworkHash = await AnimatedArtworkStore.shared.identifier(data: data, videoURL: videoURL)
                try Task.checkCancellation()
                guard let self,
                      self.animatedArtworkRequestID == requestID,
                      self.canPrepareAnimatedArtwork,
                      self.representedSongID == song.id,
                      self.representedSong?.album?.artworkURL == song.album?.artworkURL,
                      let image = UIImage(data: preview) else { return }
                let request = AnimatedArtworkRequest(id: requestID) { [videoURL] in
                    try await AnimatedArtworkStore.shared.prepare(
                        data: data, preview: preview, key: artworkHash,
                        videoURL: videoURL, requestID: requestID
                    )
                }
                let artwork = MPMediaItemAnimatedArtwork(
                    artworkID: "\(song.id)-\(artworkHash)",
                    previewImageRequestHandler: { _ in image },
                    videoAssetFileURLRequestHandler: { _ in await request.fileURL() }
                )
                self.animatedArtworkRequest = request
                self.preparedAnimatedArtwork = artwork
                self.nowPlayingInfo[MPNowPlayingInfoProperty3x4AnimatedArtwork] = artwork
                self.nowPlayingCenter.nowPlayingInfo = self.nowPlayingInfo
            } catch is CancellationError {
                // 切歌和关闭功能会主动取消素材准备。
            } catch {
                Self.logger.error("Artwork preview: \(artworkFailure(error), privacy: .public)")
            }
        }
    }
    #endif
}
