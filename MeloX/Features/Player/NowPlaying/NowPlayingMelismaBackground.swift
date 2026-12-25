import Combine
import MelismaBackground
import MelismaStage
import SwiftUI
import UIKit

/// Hosts MelismaKit's fluid artwork backdrop with its default look.
struct NowPlayingMelismaBackground: View {
    @Environment(PlayerStore.self) private var player
    @Environment(\.nowPlayingStage) private var stage
    @Environment(\.accessibilityDimFlashingLights)
    private var accessibilityDimFlashingLights
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @Environment(\.scenePhase) private var scenePhase

    let artworkURL: URL?
    let audioResponseEnabled: Bool

    @State private var artwork: CGImage?
    @State private var isLowPowerModeEnabled =
        ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermalState = ProcessInfo.processInfo.thermalState
    @State private var isObservingBeat = false

    var body: some View {
        Group {
            if let stage {
                NowPlayingStageBackdrop(
                    stage: stage,
                    artwork: artwork,
                    backdrop: configuration,
                    frameStride: frameStride,
                    isPlaying: isAnimating,
                    audioEnergyProvider: audioEnergyProvider
                )
            } else {
                MelismaBackdropView(
                    artwork: artwork,
                    configuration: configuration,
                    isPlaying: isAnimating,
                    audioEnergyProvider: audioEnergyProvider
                )
            }
        }
        // The lyrics page forwards the touches meant for the shared canvas.
        .allowsHitTesting(false)
        .task(id: artworkURL) {
            await loadArtwork()
        }
        .onChange(of: usesAudioResponse, initial: true) { _, isNeeded in
            updateBeatObservation(isNeeded)
        }
        .onDisappear {
            updateBeatObservation(false)
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: Notification.Name.NSProcessInfoPowerStateDidChange
            )
            .receive(on: DispatchQueue.main)
        ) { _ in
            isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ProcessInfo.thermalStateDidChangeNotification
            )
            .receive(on: DispatchQueue.main)
        ) { _ in
            thermalState = ProcessInfo.processInfo.thermalState
        }
    }

    private var configuration: BackdropConfiguration {
        var configuration = BackdropConfiguration.standard
        configuration.preferredFramesPerSecond = framesPerSecond
        return configuration
    }

    private var framesPerSecond: Int {
        if thermalState == .critical { return 15 }
        if isLowPowerModeEnabled { return 20 }
        if thermalState == .serious { return 24 }
        return 30
    }

    /// The canvas follows the lyrics' frame rate; the backdrop skips frames.
    private var frameStride: Int {
        max(1, UIScreen.main.maximumFramesPerSecond / framesPerSecond)
    }

    private var isAnimating: Bool {
        player.isPlaying
            && scenePhase == .active
            && !accessibilityReduceMotion
            && !isLuminanceReduced
    }

    private var usesAudioResponse: Bool {
        audioResponseEnabled
            && isAnimating
            && !accessibilityDimFlashingLights
    }

    private var audioEnergyProvider: (@MainActor () -> BackdropAudioEnergy)? {
        guard usesAudioResponse else { return nil }
        let player = player
        return {
            let levels = player.currentBeatLevels
            return BackdropAudioEnergy(
                bass: levels.bass,
                lowMid: levels.lowMid,
                midHigh: levels.midHigh,
                presence: levels.presence
            )
        }
    }

    private func loadArtwork() async {
        guard let artworkURL else {
            artwork = nil
            return
        }
        // Keep the previous cover until the next one is ready to crossfade.
        let image = await AppleMusicBackdropArtworkCache.shared
            .rawImage(for: artworkURL)
        guard !Task.isCancelled else { return }
        artwork = image?.cgImage
    }

    private func updateBeatObservation(_ shouldObserve: Bool) {
        guard shouldObserve != isObservingBeat else { return }
        isObservingBeat = shouldObserve
        if shouldObserve {
            player.beginBeatObservation()
        } else {
            player.endBeatObservation()
        }
    }
}

private struct NowPlayingStageBackdrop: UIViewRepresentable {
    let stage: NowPlayingStage
    let artwork: CGImage?
    let backdrop: BackdropConfiguration
    let frameStride: Int
    let isPlaying: Bool
    let audioEnergyProvider: (@MainActor () -> BackdropAudioEnergy)?

    final class Coordinator {
        let stage: NowPlayingStage
        init(stage: NowPlayingStage) { self.stage = stage }
    }

    func makeCoordinator() -> Coordinator { Coordinator(stage: stage) }

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        let view = stage.mountedView()
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard let view = stage.view, view.superview === container else { return }
        var configuration = view.stageConfiguration
        configuration.backdrop = backdrop
        configuration.backdropFrameStride = frameStride
        configuration.isPlaying = isPlaying
        view.stageConfiguration = configuration
        if view.artwork !== artwork { view.artwork = artwork }
        view.audioEnergyProvider = audioEnergyProvider
    }

    static func dismantleUIView(_ container: UIView, coordinator: Coordinator) {
        // A newer backdrop may already have taken the canvas over.
        guard coordinator.stage.view?.superview === container else { return }
        coordinator.stage.release()
    }
}
