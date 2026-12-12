import Foundation
import Observation

@MainActor
@Observable
final class FloatingLyricsPreferences {
    static let fontScaleRange = 0.75...1.35
    static let defaultFontScale = 1.0

    private enum Key {
        static let showsPlayerButton = "floatingLyrics.showsPlayerButton"
        static let movesAirPlay = "floatingLyrics.movesAirPlay"
        static let showsTranslation = "floatingLyrics.showsTranslation"
        static let showsNextLine = "floatingLyrics.showsNextLine"
        static let backgroundOpacity = "floatingLyrics.backgroundOpacity"
        static let fontScale = "floatingLyrics.fontScale"
    }

    var showsPlayerButton: Bool {
        didSet { defaults.set(showsPlayerButton, forKey: Key.showsPlayerButton) }
    }

    var movesAirPlay: Bool {
        didSet { defaults.set(movesAirPlay, forKey: Key.movesAirPlay) }
    }

    var usesAirPlaySlot: Bool { !showsPlayerButton && movesAirPlay }

    var showsTranslation: Bool {
        didSet {
            defaults.set(showsTranslation, forKey: Key.showsTranslation)
        }
    }

    var showsNextLine: Bool {
        didSet {
            defaults.set(showsNextLine, forKey: Key.showsNextLine)
        }
    }

    var backgroundOpacity: Double {
        didSet { defaults.set(backgroundOpacity, forKey: Key.backgroundOpacity) }
    }

    var fontScale: Double {
        didSet {
            defaults.set(fontScale, forKey: Key.fontScale)
        }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        backgroundOpacity = defaults.object(forKey: Key.backgroundOpacity) as? Double ?? 1
        showsPlayerButton = defaults.object(forKey: Key.showsPlayerButton) as? Bool ?? true
        movesAirPlay = defaults.bool(forKey: Key.movesAirPlay)
        showsTranslation = defaults.object(
            forKey: Key.showsTranslation
        ) as? Bool ?? true
        showsNextLine = defaults.object(
            forKey: Key.showsNextLine
        ) as? Bool ?? true

        let storedFontScale = defaults.object(
            forKey: Key.fontScale
        ) as? Double ?? Self.defaultFontScale
        fontScale = min(
            max(storedFontScale, Self.fontScaleRange.lowerBound),
            Self.fontScaleRange.upperBound
        )
    }

    func reset() {
        showsPlayerButton = true
        movesAirPlay = false
        showsTranslation = true
        showsNextLine = true
        backgroundOpacity = 1
        fontScale = Self.defaultFontScale
    }
}
