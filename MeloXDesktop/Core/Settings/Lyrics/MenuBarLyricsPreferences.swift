import Foundation
import Observation

/// Preferences for the lyric line shown as a menu bar status item.
@MainActor
@Observable
final class MenuBarLyricsPreferences {
    static let maximumWidthRange = 120.0...480.0
    static let fontSizeRange = 11.0...15.0

    static let defaultIsEnabled = false
    static let defaultMaximumWidth = 260.0
    static let defaultFontSize = 13.0
    static let defaultFontWeight = LyricsFontWeight.semibold
    static let defaultUsesWordSweep = true
    static let defaultShowsSongWhenIdle = true
    static let defaultHidesWhenPaused = false
    static let defaultShowsRomanization = false
    static let defaultAlignment = MenuBarLyricsAlignment.leading

    private enum Key {
        static let isEnabled = "menuBarLyrics.isEnabled"
        static let maximumWidth = "menuBarLyrics.maximumWidth"
        static let fontSize = "menuBarLyrics.fontSize"
        static let fontWeight = "menuBarLyrics.fontWeight"
        static let usesWordSweep = "menuBarLyrics.usesWordSweep"
        static let showsSongWhenIdle = "menuBarLyrics.showsSongWhenIdle"
        static let hidesWhenPaused = "menuBarLyrics.hidesWhenPaused"
        static let showsRomanization = "menuBarLyrics.showsRomanization"
        static let alignment = "menuBarLyrics.alignment"
    }

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Key.isEnabled) }
    }

    var maximumWidth: Double {
        didSet { defaults.set(maximumWidth, forKey: Key.maximumWidth) }
    }

    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: Key.fontSize) }
    }

    var fontWeight: LyricsFontWeight {
        didSet { defaults.set(fontWeight.rawValue, forKey: Key.fontWeight) }
    }

    /// Uses the karaoke sweep from the main lyrics view for timed lyrics.
    var usesWordSweep: Bool {
        didSet { defaults.set(usesWordSweep, forKey: Key.usesWordSweep) }
    }

    /// Shows "title — artist" when there is no lyric line to show.
    var showsSongWhenIdle: Bool {
        didSet {
            defaults.set(showsSongWhenIdle, forKey: Key.showsSongWhenIdle)
        }
    }

    /// Collapses the item to an icon while playback is paused.
    var hidesWhenPaused: Bool {
        didSet { defaults.set(hidesWhenPaused, forKey: Key.hidesWhenPaused) }
    }

    /// Adds a small romanization line under the lyric when one exists.
    var showsRomanization: Bool {
        didSet {
            defaults.set(showsRomanization, forKey: Key.showsRomanization)
        }
    }

    /// Where a line shorter than the item sits.
    var alignment: MenuBarLyricsAlignment {
        didSet { defaults.set(alignment.rawValue, forKey: Key.alignment) }
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Key.isEnabled) as? Bool
            ?? Self.defaultIsEnabled
        maximumWidth = Self.clamped(
            defaults.object(forKey: Key.maximumWidth) as? Double
                ?? Self.defaultMaximumWidth,
            to: Self.maximumWidthRange
        )
        fontSize = Self.clamped(
            defaults.object(forKey: Key.fontSize) as? Double
                ?? Self.defaultFontSize,
            to: Self.fontSizeRange
        )
        fontWeight = (defaults.string(forKey: Key.fontWeight))
            .flatMap(LyricsFontWeight.init(rawValue:))
            ?? Self.defaultFontWeight
        usesWordSweep = defaults.object(forKey: Key.usesWordSweep) as? Bool
            ?? Self.defaultUsesWordSweep
        showsSongWhenIdle = defaults.object(
            forKey: Key.showsSongWhenIdle
        ) as? Bool ?? Self.defaultShowsSongWhenIdle
        hidesWhenPaused = defaults.object(
            forKey: Key.hidesWhenPaused
        ) as? Bool ?? Self.defaultHidesWhenPaused
        showsRomanization = defaults.object(
            forKey: Key.showsRomanization
        ) as? Bool ?? Self.defaultShowsRomanization
        alignment = defaults.string(forKey: Key.alignment)
            .flatMap(MenuBarLyricsAlignment.init(rawValue:))
            ?? Self.defaultAlignment
    }

    /// Restores appearance defaults. Whether the item is shown is left alone,
    /// matching how a settings reset treats the floating lyrics window.
    func reset() {
        maximumWidth = Self.defaultMaximumWidth
        fontSize = Self.defaultFontSize
        fontWeight = Self.defaultFontWeight
        usesWordSweep = Self.defaultUsesWordSweep
        showsSongWhenIdle = Self.defaultShowsSongWhenIdle
        hidesWhenPaused = Self.defaultHidesWhenPaused
        showsRomanization = Self.defaultShowsRomanization
        alignment = Self.defaultAlignment
    }

    private static func clamped(
        _ value: Double,
        to range: ClosedRange<Double>
    ) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

enum MenuBarLyricsAlignment: String, CaseIterable, Identifiable {
    case leading
    case center

    var id: String { rawValue }

    var title: String {
        switch self {
        case .leading: L10n.string("ui.desktop.menu_bar_lyrics.alignment.leading")
        case .center: L10n.string("ui.desktop.menu_bar_lyrics.alignment.center")
        }
    }
}
