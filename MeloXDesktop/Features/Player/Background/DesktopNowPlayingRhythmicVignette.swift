import SwiftUI

struct DesktopNowPlayingRhythmicVignette: View {
    let size: CGSize
    let pulse: Double

    var body: some View {
        let clampedPulse = min(max(pulse, 0), 1)
        let radius = hypot(max(size.width, 1), max(size.height, 1)) * 0.50

        RadialGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(
                    color: .black.opacity(0.02 + clampedPulse * 0.05),
                    location: 0.52 - clampedPulse * 0.04
                ),
                .init(
                    color: .black.opacity(0.12 + clampedPulse * 0.15),
                    location: 0.78 - clampedPulse * 0.07
                ),
                .init(
                    color: .black.opacity(0.27 + clampedPulse * 0.24),
                    location: 1
                ),
            ],
            center: .center,
            startRadius: 0,
            endRadius: radius
        )
        .frame(width: size.width, height: size.height)
    }
}
