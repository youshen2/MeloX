import Combine
import Foundation
import SwiftUI

/// Renders the Apple Music backdrop in a single GPU-resident Metal shader pass
/// over a cached, pre-blurred artwork texture and a GPU-cached 16-bit inverse
/// warp texture. Bounded quality tiers render into an opaque `.drawingGroup`
/// surface and rely on Core Animation hardware bilinear upscaling instead of
/// copying frames back through `CIContext`/`CGImage`.
struct DesktopAppleMusicBackdropView: View {
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    let artworkURL: URL?
    let motionIntensity: Double
    let renderQuality: PlayerBackgroundRenderQuality
    let isActive: Bool
    let isPlaying: Bool

    @State private var clock = DesktopAppleMusicBackdropClock()
    @State private var meshIndex =
        DesktopAppleMusicPinchMeshStore.randomIndex()
    @State private var warpField = DesktopAppleMusicWarpField.identity
    @State private var isLowPowerModeEnabled =
        ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermalState =
        ProcessInfo.processInfo.thermalState

    private static let standardRenderDimension: CGFloat = 960
    private static let lowRenderDimension: CGFloat = 640
    private static let lowPowerRenderDimension: CGFloat = 480

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let surfaceSize = renderPointSize(for: size)
            let isDownscaled = surfaceSize.width < size.width - 0.5
                || surfaceSize.height < size.height - 0.5
            let warpTimeScale = meshWarpTimeScale(for: size.width)
            let blackScrimAlpha = scrimAlpha(for: size.width)
            let usesDarkAppearance = colorScheme == .dark

            DesktopAppleMusicBackdropArtwork(
                artworkURL: artworkURL,
                blurRadius: bakedBlurRadius(for: size)
            ) { image in
                TimelineView(
                    .animation(
                        minimumInterval: frameInterval,
                        paused: !isClockRunning
                    )
                ) { context in
                    let shader = DesktopAppleMusicBackdropShader.backdrop(
                        artwork: Image(nsImage: image),
                        size: surfaceSize,
                        time: clock.elapsed(at: context.date),
                        motionIntensity: motionIntensity,
                        meshWarpTimeScale: warpTimeScale,
                        blackScrimAlpha: blackScrimAlpha,
                        usesDarkAppearance: usesDarkAppearance,
                        warpField: warpField
                    )

                    if isDownscaled {
                        Color.white
                            .frame(
                                width: surfaceSize.width,
                                height: surfaceSize.height
                            )
                            .colorEffect(shader)
                            .drawingGroup(opaque: true)
                            .scaleEffect(
                                x: size.width / surfaceSize.width,
                                y: size.height / surfaceSize.height
                            )
                            .frame(width: size.width, height: size.height)
                    } else {
                        Color.white
                            .frame(width: size.width, height: size.height)
                            .colorEffect(shader)
                    }
                }
                .frame(width: size.width, height: size.height)
                // The texture and its slice count must change atomically. Interpolating
                // the shader arguments samples several stacked phases in one frame.
                .transaction { $0.animation = nil }
                .animation(accessibilityReduceMotion ? nil : .easeInOut(duration: 0.35)) { content in
                    content.opacity(warpField.phaseCount > 1 ? 1 : 0)
                }
            }
            .frame(width: size.width, height: size.height)
            .background {
                if let image = ArtworkAccentColorProvider.cachedDetailAssets(for: artworkURL)?.blurredBackdropImage {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .brightness(-0.2)
                } else {
                    Color(white: 0.30)
                }
            }
            .clipped()
        }
        .task(id: meshIndex) {
            let mesh = DesktopAppleMusicPinchMeshStore.mesh(at: meshIndex)
            let field = await DesktopAppleMusicWarpFieldCache.shared.field(for: mesh)
            guard !Task.isCancelled else { return }
            warpField = field
        }
        .onChange(of: isClockRunning, initial: true) { _, isRunning in
            clock.setRunning(isRunning, at: Date())
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: .NSProcessInfoPowerStateDidChange
            )
        ) { _ in
            isLowPowerModeEnabled =
                ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: Notification.Name(
                    "NSProcessInfoThermalStateDidChangeNotification"
                )
            )
        ) { _ in
            thermalState = ProcessInfo.processInfo.thermalState
        }
    }

    private var isClockRunning: Bool {
        warpField.phaseCount > 1
            && isActive
            && scenePhase == .active
            && isPlaying
            && !accessibilityReduceMotion
    }

    private var frameInterval: TimeInterval {
        // The backdrop runs independently of the lyrics display link.
        // Use the full interval for the power-saving tiers.
        if thermalState == .critical || (renderQuality == .automatic && isLowPowerModeEnabled) {
            return 1.0 / 15.0
        }
        if renderQuality == .automatic || renderQuality == .low
            || isLowPowerModeEnabled || thermalState == .serious {
            return 1.0 / 20.0
        }
        if renderQuality == .high {
            return 0.85 / 60.0
        }
        return 0.85 / 30.0
    }

    private func renderPointSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        guard let renderDimension = resolvedRenderDimension else {
            return size
        }
        let scale = max(displayScale, 1)
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        let maximumDimension = max(pixelWidth, pixelHeight)
        guard maximumDimension > renderDimension else {
            return size
        }
        let downscale = renderDimension / maximumDimension
        return CGSize(
            width: max((size.width * downscale).rounded(.up), 1),
            height: max((size.height * downscale).rounded(.up), 1)
        )
    }

    private var resolvedRenderDimension: CGFloat? {
        switch renderQuality {
        case .automatic:
            if isLowPowerModeEnabled
                || thermalState == .critical {
                return Self.lowPowerRenderDimension
            }
            return Self.lowRenderDimension
        case .high:
            return nil
        case .standard:
            return Self.standardRenderDimension
        case .low:
            return Self.lowRenderDimension
        }
    }

    private func scrimAlpha(for width: CGFloat) -> Double {
        let progress = min(max((width - 400) / 400, 0), 1)
        return 0.7 - 0.4 * Double(progress)
    }

    private func meshWarpTimeScale(for width: CGFloat) -> Double {
        let progress = min(max((width - 400) / 400, 0), 1)
        return min(max(10.5 - 9 * Double(progress), 0.1), 10)
    }

    private func blurSigma(for size: CGSize) -> CGFloat {
        let sigma = floor(hypot(size.width, size.height) * 0.045_394_707)
        return min(max(sigma, 4), 2_000)
    }

    /// Quantized blur radius in source pixels so minor window resizes do not
    /// re-bake the artwork texture or trigger spurious crossfades.
    private func bakedBlurRadius(for renderSize: CGSize) -> Double {
        let sourcePixels = isLowPowerModeEnabled
            ? DesktopArtworkBackdropRenderer.lowPowerPixelSize
            : DesktopArtworkBackdropRenderer.standardPixelSize
        let artworkSide = max(renderSize.width, renderSize.height, 1)
        let rawRadius = Double(blurSigma(for: renderSize))
            * Double(sourcePixels)
            / artworkSide
        return max((rawRadius / 4).rounded() * 4, 4)
    }
}
