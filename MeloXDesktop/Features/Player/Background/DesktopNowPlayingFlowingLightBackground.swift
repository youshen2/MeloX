import Combine
import SwiftUI

struct DesktopNowPlayingFlowingLightBackground: View {
    private static let standardRenderDimension: CGFloat = 512
    private static let lowPowerRenderDimension: CGFloat = 320

    @Environment(\.accessibilityDimFlashingLights)
    private var accessibilityDimFlashingLights
    @Environment(\.accessibilityReduceMotion)
    private var accessibilityReduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.isLuminanceReduced)
    private var isLuminanceReduced
    @Environment(\.scenePhase) private var scenePhase

    let size: CGSize
    let player: PlayerStore
    let palette: ArtworkFlowingLightPalette
    let beatTimeline: PlaybackBeatTimeline?
    let motionIntensity: Double
    let saturation: Double
    let beatEffectsEnabled: Bool
    let renderQuality: PlayerBackgroundRenderQuality
    let isActive: Bool

    @State private var motionField = DesktopFlowingLightMotionField(songID: 0)
    @State private var isLowPowerModeEnabled =
        ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var thermalState =
        ProcessInfo.processInfo.thermalState

    var body: some View {
        let colors = meshColors
        let luminousColor = color(from: palette.luminousRGB)
        let currentSongID = player.currentSong?.id ?? 0
        let activeMotionField = motionField.songID == currentSongID
            ? motionField
            : DesktopFlowingLightMotionField(songID: currentSongID)
        let surfaceSize = renderPointSize(for: size)
        let isDownscaled = surfaceSize.width < size.width - 0.5
            || surfaceSize.height < size.height - 0.5

        TimelineView(
            .animation(
                minimumInterval: frameInterval,
                paused: pausesAnimation
            )
        ) { context in
            let playbackTime = accessibilityReduceMotion
                ? 0
                : player.estimatedProgress(at: context.date)
            let vignettePulse = vignettePulse(at: playbackTime)
            let composedLayers = ZStack {
                MeshGradient(
                    width: ArtworkFlowingLightPalette.gridDimension,
                    height: ArtworkFlowingLightPalette.gridDimension,
                    points: meshPoints(
                        at: playbackTime,
                        motion: activeMotionField
                    ),
                    colors: colors
                )
                .saturation(max(saturation, 0))
                .contrast(1.02)
                .scaleEffect(1.03)

                flowingLightFields(
                    size: surfaceSize,
                    at: playbackTime,
                    motion: activeMotionField,
                    luminousColor: luminousColor,
                    secondaryColor: colors[5]
                )

                DesktopNowPlayingRhythmicVignette(
                    size: surfaceSize,
                    pulse: vignettePulse
                )
            }
            .frame(width: surfaceSize.width, height: surfaceSize.height)
            .clipped()

            if isDownscaled {
                composedLayers
                    .drawingGroup(opaque: true)
                    .scaleEffect(
                        x: size.width / surfaceSize.width,
                        y: size.height / surfaceSize.height
                    )
                    .frame(width: size.width, height: size.height)
            } else {
                composedLayers
                    .drawingGroup(opaque: true)
            }
        }
        .onChange(of: player.currentSong?.id, initial: true) { _, newSongID in
            let id = newSongID ?? 0
            if motionField.songID != id {
                motionField = DesktopFlowingLightMotionField(songID: id)
            }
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

    private var pausesAnimation: Bool {
        accessibilityReduceMotion
            || !isActive
            || isLuminanceReduced
            || scenePhase != .active
            || !player.isPlaying
    }

    private var allowsBeatEffects: Bool {
        beatEffectsEnabled
            && isActive
            && player.isPlaying
            && !accessibilityReduceMotion
            && !accessibilityDimFlashingLights
            && !isLuminanceReduced
            && scenePhase == .active
    }

    private var frameInterval: TimeInterval {
        if thermalState == .critical {
            return 0.85 / 12.0
        }
        if isLowPowerModeEnabled || renderQuality == .low || thermalState == .serious {
            return 0.85 / 15.0
        }
        if allowsBeatEffects || renderQuality == .high {
            return 0.85 / 30.0
        }
        return 0.85 / 20.0
    }

    private var resolvedRenderPixelLimit: CGFloat? {
        switch renderQuality {
        case .automatic:
            if isLowPowerModeEnabled || thermalState == .critical {
                return Self.lowPowerRenderDimension
            }
            return Self.standardRenderDimension
        case .high:
            return nil
        case .standard:
            return Self.standardRenderDimension
        case .low:
            return Self.lowPowerRenderDimension
        }
    }

    private func renderPointSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else {
            return CGSize(width: 1, height: 1)
        }
        guard let pixelLimit = resolvedRenderPixelLimit else {
            return size
        }
        let scale = max(displayScale, 1)
        let longestPixelEdge = max(size.width * scale, size.height * scale)
        guard longestPixelEdge > pixelLimit else {
            return size
        }
        let downscale = pixelLimit / longestPixelEdge
        return CGSize(
            width: max((size.width * downscale).rounded(.up), 1),
            height: max((size.height * downscale).rounded(.up), 1)
        )
    }

    private var meshColors: [Color] {
        palette.displayColorsRGB.map(color(from:))
    }

    private func color(
        from rgb: SIMD3<Double>
    ) -> Color {
        Color(
            red: rgb.x,
            green: rgb.y,
            blue: rgb.z
        )
    }

    private func vignettePulse(
        at playbackTime: TimeInterval
    ) -> Double {
        guard allowsBeatEffects,
              let beatTimeline else {
            return 0
        }
        return beatTimeline.vignettePulse(
            at: playbackTime
        )
    }

    private func meshPoints(
        at playbackTime: TimeInterval,
        motion: DesktopFlowingLightMotionField
    ) -> [SIMD2<Float>] {
        let intensity = min(
            max(motionIntensity, 0),
            1.6
        )
        let travel = min(intensity * 1.25, 1.75)
        let phase =
            playbackTime
                * (0.40 + intensity * 0.15)

        let topX = boundedPoint(
            0.5 + motion.value(at: phase, channel: 0) * 0.14 * travel
        )
        let leftY = boundedPoint(
            0.5 + motion.value(at: phase, channel: 1) * 0.13 * travel
        )
        let centerX = boundedPoint(
            0.5 + motion.value(at: phase, channel: 2) * 0.18 * travel
        )
        let centerY = boundedPoint(
            0.5 + motion.value(at: phase, channel: 3) * 0.18 * travel
        )
        let rightY = boundedPoint(
            0.5 + motion.value(at: phase, channel: 4) * 0.14 * travel
        )
        let bottomX = boundedPoint(
            0.5 + motion.value(at: phase, channel: 5) * 0.15 * travel
        )

        return [
            SIMD2(0, 0),
            SIMD2(topX, 0),
            SIMD2(1, 0),
            SIMD2(0, leftY),
            SIMD2(centerX, centerY),
            SIMD2(1, rightY),
            SIMD2(0, 1),
            SIMD2(bottomX, 1),
            SIMD2(1, 1),
        ]
    }

    private func boundedPoint(_ value: Double) -> Float {
        Float(min(max(value, 0.16), 0.84))
    }

    private func flowingLightFields(
        size: CGSize,
        at playbackTime: TimeInterval,
        motion: DesktopFlowingLightMotionField,
        luminousColor: Color,
        secondaryColor: Color
    ) -> some View {
        let intensity = min(
            max(motionIntensity, 0),
            1.6
        )
        let travel = min(intensity * 2, 2.4)
        let phase =
            playbackTime
                * (0.36 + intensity * 0.12)
        let primaryCenter = unitPoint(
            x: 0.50 + motion.value(at: phase, channel: 6) * 0.30 * travel,
            y: 0.38 + motion.value(at: phase, channel: 7) * 0.22 * travel
        )
        let secondaryCenter = unitPoint(
            x: 0.50 + motion.value(at: phase, channel: 8) * 0.31 * travel,
            y: 0.62 + motion.value(at: phase, channel: 9) * 0.23 * travel
        )
        let shadowCenter = unitPoint(
            x: 0.50 + motion.value(at: phase, channel: 10) * 0.34 * travel,
            y: 0.52 + motion.value(at: phase, channel: 11) * 0.27 * travel
        )
        let breathing =
            1 + motion.value(at: phase, channel: 12) * 0.10

        return DesktopNowPlayingFlowingLightFields(
            size: size,
            primaryCenter: primaryCenter,
            secondaryCenter: secondaryCenter,
            shadowCenter: shadowCenter,
            luminousColor: luminousColor,
            secondaryColor: secondaryColor,
            expansion: breathing
        )
    }

    private func unitPoint(
        x: Double,
        y: Double
    ) -> UnitPoint {
        UnitPoint(
            x: min(max(x, -0.5), 1.5),
            y: min(max(y, -0.5), 1.5)
        )
    }
}
