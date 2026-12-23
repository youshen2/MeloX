import UIKit

/// LyricsX uses Large Title in compact layouts and a fixed face in regular layouts.
struct AppleMusicLyricsTypographyProfile {
    let primaryFontSize: Double
    let regularFontSize: Double
    let weight: LyricsFontWeight

    static let iOS26_6 = Self(
        primaryFontSize: UIFont.preferredFont(forTextStyle: .largeTitle).pointSize,
        regularFontSize: 48,
        weight: .bold
    )
}
