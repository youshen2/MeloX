import SwiftUI

enum AppleMusicBackdropShader {
    nonisolated struct FrameUniforms: Equatable, Sendable {
        let cos0: Float
        let sin0: Float
        let cos1: Float
        let sin1: Float
        let cos2: Float
        let sin2: Float
        let inverseAudioScale: Float
        let contrast: Float
        let effectiveSaturation: Float
        let warpMix: Float
    }

    nonisolated static func frameUniforms(
        time: TimeInterval,
        spectrum: PlaybackAudioSpectrumSnapshot,
        saturation: Double,
        motionIntensity: Double
    ) -> FrameUniforms {
        let clampedTime = time.isFinite ? time : 0
        let effectiveTime = clampedTime * max(motionIntensity, 0)

        func cosSin(period: Double) -> (Float, Float) {
            let phase = effectiveTime.truncatingRemainder(dividingBy: period)
            let angle = -phase * (2 * .pi / period)
            return (Float(cos(angle)), Float(sin(angle)))
        }

        let (cos0, sin0) = cosSin(period: 120)
        let (cos1, sin1) = cosSin(period: 70)
        let (cos2, sin2) = cosSin(period: 90)

        let blendedLowMid = Double(spectrum.low) * 0.9 + Double(spectrum.mid) * 0.1
        let audioScale = 1.0 + blendedLowMid * blendedLowMid * 0.33
        let inverseAudioScale = Float(1.0 / max(audioScale, 0.001))
        let contrast = Float(1.0 + Double(spectrum.low) * 0.076)
        let effectiveSaturation = Float(saturation + Double(spectrum.high) * 0.166)

        let warpPeriod = 2 * .pi * 3.5
        let warpPhase = clampedTime.truncatingRemainder(dividingBy: warpPeriod) / 3.5
        let warpMix = Float((sin(warpPhase) + 1.0) * 0.5)

        return FrameUniforms(
            cos0: cos0,
            sin0: sin0,
            cos1: cos1,
            sin1: sin1,
            cos2: cos2,
            sin2: sin2,
            inverseAudioScale: inverseAudioScale,
            contrast: contrast,
            effectiveSaturation: effectiveSaturation,
            warpMix: warpMix
        )
    }

    static func combined(
        artwork: Image,
        size: CGSize,
        time: TimeInterval,
        spectrum: PlaybackAudioSpectrumSnapshot,
        saturation: Double,
        blackScrimAlpha: Double,
        motionIntensity: Double,
        pinchMix: Float,
        meshIndex: Int
    ) -> Shader {
        let uniforms = frameUniforms(
            time: time,
            spectrum: spectrum,
            saturation: saturation,
            motionIntensity: motionIntensity
        )
        return ShaderLibrary.appleMusicBackdropCombined(
            .float2(size),
            .image(artwork),
            .float4(uniforms.cos0, uniforms.sin0, uniforms.cos1, uniforms.sin1),
            .float2(uniforms.cos2, uniforms.sin2),
            .float4(
                uniforms.inverseAudioScale,
                uniforms.contrast,
                uniforms.effectiveSaturation,
                uniforms.warpMix
            ),
            .float4(
                Float(blackScrimAlpha),
                pinchMix,
                Float(meshIndex),
                0
            )
        )
    }
}
