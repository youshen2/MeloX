import SwiftUI

enum DesktopAppleMusicBackdropShader {
    nonisolated struct LayerTransforms: Equatable, Sendable {
        let cos2Theta0: Float
        let sin2Theta0: Float
        let cos2Theta1: Float
        let sin2Theta1: Float
        let cos2Theta2: Float
        let sin2Theta2: Float
        let rotatedOffset1X: Float
        let rotatedOffset1Y: Float
        let rotatedOffset2X: Float
        let rotatedOffset2Y: Float
    }

    static func backdrop(
        artwork: Image,
        size: CGSize,
        time: TimeInterval,
        motionIntensity: Double,
        meshWarpTimeScale: Double,
        blackScrimAlpha: Double,
        usesDarkAppearance: Bool,
        warpField: DesktopAppleMusicWarpField
    ) -> Shader {
        let transforms = layerTransforms(
            at: time,
            motionIntensity: motionIntensity
        )
        let weight = Float(meshWeight(at: time, timeScale: meshWarpTimeScale))
        return ShaderLibrary.desktopAppleMusicBackdrop(
            .float2(size),
            .image(artwork),
            .image(Image(decorative: warpField.texture, scale: 1)),
            .float4(
                transforms.cos2Theta0,
                transforms.sin2Theta0,
                transforms.cos2Theta1,
                transforms.sin2Theta1
            ),
            .float4(
                transforms.cos2Theta2,
                transforms.sin2Theta2,
                transforms.rotatedOffset1X,
                transforms.rotatedOffset1Y
            ),
            .float4(
                transforms.rotatedOffset2X,
                transforms.rotatedOffset2Y,
                weight,
                Float(blackScrimAlpha)
            ),
            .float4(
                Float(warpField.dimension),
                Float(warpField.phaseCount),
                usesDarkAppearance ? 1 : 0,
                0
            )
        )
    }

    /// Precomputes `R(-2θ)` and `R(-θ) * translation` once per frame so the
    /// fragment shader performs a single 2×2 inverse rotation per layer instead
    /// of nested double rotations (`R(-θ)(R(-θ)p - t) == R(-2θ)p - R(-θ)t`).
    nonisolated static func layerTransforms(
        at time: TimeInterval,
        motionIntensity: Double
    ) -> LayerTransforms {
        let speed = 0.5 / max(motionIntensity, 0.1)

        func angle(period: Double) -> Double {
            let scaledPeriod = period * speed
            return time.truncatingRemainder(dividingBy: scaledPeriod)
                * 2 * .pi / scaledPeriod
        }

        func inverseRotate(_ x: Double, _ y: Double, angle: Double) -> (Float, Float) {
            let c = cos(angle)
            let s = sin(angle)
            return (Float(x * c + y * s), Float(y * c - x * s))
        }

        let a0 = angle(period: 120.0)
        let a1 = angle(period: 90.0)
        let a2 = angle(period: 70.0)
        let (off1X, off1Y) = inverseRotate(-0.5, -0.7, angle: a1)
        let (off2X, off2Y) = inverseRotate(-0.95, 0.7, angle: a2)

        return LayerTransforms(
            cos2Theta0: Float(cos(2 * a0)),
            sin2Theta0: Float(sin(2 * a0)),
            cos2Theta1: Float(cos(2 * a1)),
            sin2Theta1: Float(sin(2 * a1)),
            cos2Theta2: Float(cos(2 * a2)),
            sin2Theta2: Float(sin(2 * a2)),
            rotatedOffset1X: off1X,
            rotatedOffset1Y: off1Y,
            rotatedOffset2X: off2X,
            rotatedOffset2Y: off2Y
        )
    }

    /// Uniform across the whole frame. Reduce the phase in Double before
    /// uploading it so long playback sessions retain smooth Float steps.
    nonisolated static func meshWeight(at time: TimeInterval, timeScale: Double) -> Double {
        let scale = max(timeScale, 0.1)
        let cycle = time.truncatingRemainder(dividingBy: 2 * scale) / scale
        let phase = cycle < 1 ? abs(cycle - 0.5) : 1 - abs(cycle - 1.5)
        return phase * phase * (3 - 2 * phase)
    }
}
