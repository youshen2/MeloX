import SwiftUI

enum LyricsRefreshRate: Int, CaseIterable, Identifiable {
    case fps30 = 30
    case fps60 = 60
    case fps90 = 90
    case fps120 = 120

    static let defaultValue = LyricsRefreshRate.fps60
    static let lowPowerValue = LyricsRefreshRate.fps30

    var id: Int { rawValue }

    var title: String {
        "\(rawValue) FPS"
    }

    var minimumInterval: TimeInterval {
        1.0 / Double(rawValue)
    }

    /// Vsync-safe interval for `TimelineView(.animation(minimumInterval:))`.
    /// Passing an exact `1 / fps` causes SwiftUI to skip display beats whenever
    /// actual frame timestamps arrive microseconds early. `nil` locks 120 FPS
    /// to the display's native ProMotion cadence, while lower caps leave enough
    /// headroom to hit exact integer divisors of 60/120Hz without beat-skipping.
    var timelineMinimumInterval: TimeInterval? {
        switch self {
        case .fps120:
            nil
        case .fps90:
            0.9 / Double(rawValue)
        case .fps60, .fps30:
            0.85 / Double(rawValue)
        }
    }
}

private struct EffectiveLyricsRefreshRateKey: EnvironmentKey {
    static let defaultValue = LyricsRefreshRate.defaultValue
}

private struct LyricsRenderingIsActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var effectiveLyricsRefreshRate: LyricsRefreshRate {
        get { self[EffectiveLyricsRefreshRateKey.self] }
        set { self[EffectiveLyricsRefreshRateKey.self] = newValue }
    }

    var lyricsRenderingIsActive: Bool {
        get { self[LyricsRenderingIsActiveKey.self] }
        set { self[LyricsRenderingIsActiveKey.self] = newValue }
    }
}
