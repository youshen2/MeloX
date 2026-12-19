@preconcurrency import AVFoundation
import Foundation

enum AudioPlaybackState: Equatable {
    case idle
    case loading
    case paused
    case playing
}

enum AudioPlaybackError: LocalizedError {
    case audioSession(Error)
    case outputFailed(Error)
    case itemFailed(Error?)

    var errorDescription: String? {
        switch self {
        case .audioSession(let error):
            L10n.format("ui.error.playback.enable_failed", error.localizedDescription)
        case .outputFailed(let error):
            L10n.format("ui.error.playback.enable_failed", error.localizedDescription)
        case .itemFailed(let error):
            if let error {
                L10n.format("ui.error.playback.audio_source_failed", error.localizedDescription)
            } else {
                L10n.string("ui.error.playback.audio_source_retry")
            }
        }
    }
}

@MainActor
final class AudioPlaybackEngine {
    var onStateChanged: ((AudioPlaybackState) -> Void)?
    var onPlaybackClockChanged: ((AudioPlaybackClockSample) -> Void)?
    var onDurationChanged: ((TimeInterval) -> Void)?
    var onPlaybackEnded: (() -> Void)?
    var onFailure: ((Error) -> Void)?
    var onAutoMixTransitionBegan: ((Int, AutoMixTransitionPlan) -> Void)?
    var onAutoMixTransitionProgress: ((Double) -> Void)?
    var onAutoMixPlaybackHandoff: ((Int) -> Void)?
    var onAutoMixTransitionCompleted: ((Int) -> Void)?
    var onAutoMixPreparationFailed: ((Int, Error) -> Void)?
    var onInterruptionBegan: ((_ routeDisconnected: Bool) -> Void)?
    var onInterruptionEnded: ((Bool) -> Void)?
    var onOutputDeviceDisconnected: (() -> Void)?

    private(set) var state: AudioPlaybackState = .idle
    private let autoMixController: AutoMixDeckTransitionController
    private var clockTask: Task<Void, Never>?
    private var notificationObservers: [NSObjectProtocol] = []
    private var wantsPlayback = false
    private var pendingSeekTime: TimeInterval?
    private var didReportCurrentItemFailure = false
    private var loadGeneration = 0
    #if os(macOS)
    private var spatialAudioMode: SpatialAudioMode
    #endif

    private var decks: [AudioPlaybackDeck] { autoMixController.decks }
    private var activeDeckIndex: Int { autoMixController.activeDeckIndex }
    private var activeDeck: AudioPlaybackDeck { autoMixController.activeDeck }
    var hasCurrentItem: Bool { activeDeck.hasCurrentItem }
    var currentPlaybackTime: TimeInterval? { activeDeck.currentPlaybackTime }
    var currentPlaybackDuration: TimeInterval? { activeDeck.playbackDuration }
    var expectsPlaybackToContinue: Bool { wantsPlayback }
    var hasPreparedAutoMix: Bool { autoMixController.hasPreparedTransition }
    #if os(iOS)
    var audioSpectrumSnapshot: PlaybackAudioSpectrumSnapshot { activeDeck.spectrumSnapshot }
    #endif

    init(equalizerConfiguration: AudioEqualizerConfiguration, spatialAudioMode: SpatialAudioMode) {
        self.spatialAudioMode = spatialAudioMode
        autoMixController = AutoMixDeckTransitionController(
            equalizerConfiguration: equalizerConfiguration
        )
        for deck in decks { AudioSpatializationPolicy.apply(spatialAudioMode, to: deck) }
        bindDecks()
        bindAutoMixController()
        #if os(iOS)
        installAudioSessionObservers()
        #endif
        clockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) }
                catch { return }
                guard let self else { return }
                guard self.state == .playing else { continue }
                self.publishPlaybackClockSample(origin: .periodic)
                self.publishDurationIfAvailable()
                self.autoMixController.startIfNeeded(wantsPlayback: self.wantsPlayback)
            }
        }
    }

    deinit {
        clockTask?.cancel()
        for observer in notificationObservers { NotificationCenter.default.removeObserver(observer) }
    }

    func load(_ source: PlaybackSource, startAt: TimeInterval = 0, autoplay: Bool) async {
        loadGeneration += 1
        let generation = loadGeneration
        autoMixController.cancel(wantsPlayback: false)
        wantsPlayback = autoplay
        didReportCurrentItemFailure = false
        let target = pendingSeekTime ?? max(startAt, 0)
        pendingSeekTime = nil
        transition(to: .loading)
        do { try AudioPlaybackSessionConfigurator.activate() }
        catch { fail(with: AudioPlaybackError.audioSession(error)); return }
        _ = await activeDeck.load(source, startAt: target, autoplay: autoplay)
        guard generation == loadGeneration else { return }
        publishDurationIfAvailable()
        updateStateFromPlayer(clockOrigin: .activeItemChanged)
    }

    func unload() {
        loadGeneration += 1
        wantsPlayback = false
        pendingSeekTime = nil
        didReportCurrentItemFailure = false
        autoMixController.reset()
        transition(to: .idle)
    }

    func play() {
        wantsPlayback = true
        guard hasCurrentItem else { return }
        do {
            try AudioPlaybackSessionConfigurator.activate()
            activeDeck.play()
            autoMixController.resumeIncomingIfNeeded()
            updateStateFromPlayer()
        } catch { fail(with: AudioPlaybackError.audioSession(error)) }
    }

    func pause() {
        wantsPlayback = false
        autoMixController.pauseAll()
        updateStateFromPlayer()
    }

    func seek(to seconds: TimeInterval) {
        guard hasCurrentItem else { pendingSeekTime = max(seconds, 0); return }
        cancelAutoMix()
        activeDeck.seek(to: seconds)
        updateStateFromPlayer()
    }

    func setVolume(_ volume: Double) { autoMixController.setVolume(volume) }
    func setEqualizerConfiguration(_ configuration: AudioEqualizerConfiguration) {
        for deck in decks { deck.setEqualizerConfiguration(configuration) }
    }
    #if os(macOS)
    func setSpatialAudioMode(_ mode: SpatialAudioMode) {
        spatialAudioMode = mode
        for deck in decks { AudioSpatializationPolicy.apply(mode, to: deck) }
    }
    #endif

    func preload(_ source: PlaybackSource, identifier: Int) async -> UUID? {
        await autoMixController.preload(source, identifier: identifier)
    }

    func cancelPreload() {
        autoMixController.cancelPreload()
    }

    func selectPreloadedItem(_ id: UUID) -> Bool {
        guard autoMixController.selectPreloadedItem(id) else { return false }
        loadGeneration += 1
        pendingSeekTime = nil
        didReportCurrentItemFailure = false
        wantsPlayback = false
        transition(to: .idle)
        return true
    }

    func prepareAutoMix(_ source: PlaybackSource, identifier: Int, plan: AutoMixTransitionPlan) async {
        await autoMixController.prepare(source, identifier: identifier, plan: plan)
        autoMixController.startIfNeeded(wantsPlayback: wantsPlayback)
    }
    func cancelAutoMix() { autoMixController.cancel(wantsPlayback: wantsPlayback) }

    private func bindDecks() {
        for (index, deck) in decks.enumerated() {
            deck.onStateChanged = { [weak self] in
                guard let self else { return }
                if index == self.activeDeckIndex { self.updateStateFromPlayer() }
            }
            deck.onSeekCompleted = { [weak self] in
                guard let self, index == self.activeDeckIndex else { return }
                self.publishPlaybackClockSample(origin: .seekCompleted)
            }
            deck.onEnded = { [weak self] in
                guard let self else { return }
                if self.autoMixController.finishIfOutgoingEnded(at: index, wantsPlayback: self.wantsPlayback) { return }
                if index == self.activeDeckIndex { self.onPlaybackEnded?() }
            }
            deck.onFailure = { [weak self] error in
                guard let self else { return }
                guard index == self.activeDeckIndex else {
                    self.autoMixController.failPrepared(on: index, error: error)
                    return
                }
                if let outputError = error as? AudioPlaybackError, case .outputFailed = outputError {
                    self.fail(with: outputError)
                    self.unload()
                } else {
                    self.fail(with: AudioPlaybackError.itemFailed(error))
                }
            }
        }
    }

    private func bindAutoMixController() {
        autoMixController.onTransitionBegan = { [weak self] identifier, plan in
            self?.onAutoMixTransitionBegan?(identifier, plan)
        }
        autoMixController.onTransitionProgress = { [weak self] in self?.onAutoMixTransitionProgress?($0) }
        autoMixController.onPlaybackHandoff = { [weak self] identifier in
            guard let self else { return }
            self.onAutoMixPlaybackHandoff?(identifier)
            self.publishDurationIfAvailable()
            self.updateStateFromPlayer(clockOrigin: .activeItemChanged)
        }
        autoMixController.onTransitionCompleted = { [weak self] identifier in
            guard let self else { return }
            self.onAutoMixTransitionCompleted?(identifier)
            self.publishDurationIfAvailable()
            self.updateStateFromPlayer(clockOrigin: .activeItemChanged)
        }
        autoMixController.onPreparationFailed = { [weak self] identifier, error in
            self?.onAutoMixPreparationFailed?(identifier, error)
        }
    }

    private func updateStateFromPlayer(clockOrigin: AudioPlaybackClockSample.Origin = .stateChanged) {
        transition(to: activeDeck.state)
        publishPlaybackClockSample(origin: clockOrigin)
    }
    private func publishDurationIfAvailable() {
        if let duration = activeDeck.playbackDuration { onDurationChanged?(duration) }
    }
    private func publishPlaybackClockSample(origin: AudioPlaybackClockSample.Origin) {
        guard let seconds = currentPlaybackTime else { return }
        onPlaybackClockChanged?(AudioPlaybackClockSample(
            position: seconds, rate: Double(activeDeck.rate), sampledAt: Date(), origin: origin
        ))
    }
    private func fail(with error: Error) {
        guard !didReportCurrentItemFailure else { return }
        didReportCurrentItemFailure = true
        wantsPlayback = false
        autoMixController.pauseAll()
        publishPlaybackClockSample(origin: .stateChanged)
        onFailure?(error)
    }
    private func transition(to newState: AudioPlaybackState) {
        guard state != newState else { return }
        state = newState
        onStateChanged?(newState)
    }

}
