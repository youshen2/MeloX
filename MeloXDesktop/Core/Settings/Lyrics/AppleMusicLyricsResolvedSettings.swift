import Foundation

@MainActor
extension AppSettings {
    var appleMusicLyricsMotionProfile: AppleMusicLyricsMotionProfile? {
        appleMusicLyrics.usesAppleMusic26Motion ? .macOS26_6 : nil
    }

    func effectiveAppleMusicLyricsFontSize(for width: CGFloat, compact: Bool) -> CGFloat {
        guard appleMusicLyricsMotionProfile != nil else { return lyricsFontSize }
        return AppleMusicLyricsTypographyProfile.macOS26_6.primaryFontSize(
            for: width.isFinite && width > 0 ? width : 384,
            prettyMode: !compact
        )
    }

    var effectiveAppleMusicLyricsFontWeight: LyricsFontWeight {
        appleMusicLyricsMotionProfile == nil ? lyricsFontWeight : .bold
    }

    var effectiveAppleMusicLyricsLineSpacing: Double {
        appleMusicLyricsMotionProfile?.lineSpacing ?? lyricsLineSpacing
    }

    var effectiveAppleMusicLyricsParagraphSpacing: Double {
        appleMusicLyricsMotionProfile?.paragraphSpacing
            ?? lyricsLineSpacing
    }

    var effectiveAppleMusicLyricsCurrentLineScale: Double {
        appleMusicLyricsMotionProfile == nil ? lyricsCurrentLineScale : 1
    }
}
