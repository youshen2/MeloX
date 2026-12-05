import Foundation

nonisolated struct DesktopFlowingLightMotionField: Equatable, Sendable {
    private static let precomputedChannelCount = 13

    private struct ChannelParameters: Equatable, Sendable {
        let firstFrequency: Double
        let secondFrequency: Double
        let thirdFrequency: Double
        let firstPhase: Double
        let secondPhase: Double
        let thirdPhase: Double
    }

    let songID: Int
    private let seed: UInt64
    private let channels: [ChannelParameters]

    init(songID: Int) {
        self.songID = songID
        let seed = UInt64(bitPattern: Int64(songID))
        self.seed = seed
        self.channels = (0..<Self.precomputedChannelCount).map { channel in
            Self.makeChannelParameters(seed: seed, channel: channel)
        }
    }

    func value(
        at phase: Double,
        channel: Int
    ) -> Double {
        let params: ChannelParameters
        if channels.indices.contains(channel) {
            params = channels[channel]
        } else {
            params = Self.makeChannelParameters(seed: seed, channel: channel)
        }

        return sin(phase * params.firstFrequency + params.firstPhase) * 0.54
            + sin(phase * params.secondFrequency + params.secondPhase) * 0.29
            + cos(phase * params.thirdFrequency + params.thirdPhase) * 0.17
    }

    private static func makeChannelParameters(
        seed: UInt64,
        channel: Int
    ) -> ChannelParameters {
        ChannelParameters(
            firstFrequency: 0.42 + random(seed: seed, channel: channel * 7) * 0.24,
            secondFrequency: 0.83 + random(seed: seed, channel: channel * 7 + 1) * 0.38,
            thirdFrequency: 1.37 + random(seed: seed, channel: channel * 7 + 2) * 0.54,
            firstPhase: random(seed: seed, channel: channel * 7 + 3) * .pi * 2,
            secondPhase: random(seed: seed, channel: channel * 7 + 4) * .pi * 2,
            thirdPhase: random(seed: seed, channel: channel * 7 + 5) * .pi * 2
        )
    }

    private static func random(seed: UInt64, channel: Int) -> Double {
        var value =
            seed
                &+ UInt64(
                    truncatingIfNeeded: channel
                )
                &* 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30))
            &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27))
            &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(
            value & 0x001F_FFFF_FFFF_FFFF
        ) / Double(0x001F_FFFF_FFFF_FFFF)
    }
}
