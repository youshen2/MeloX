import Foundation
import MelismaKit
import MelismaModel

extension LyricsDocument {
    @MainActor init(lines: [LyricLine], readingAlignment: Bool) {
        @MainActor func romanizationLayer(for lyric: LyricLine, text: String) -> LyricTextLayer {
            let plain = LyricTextLayer(text: text)
            guard readingAlignment else { return plain }
            let units = LyricRomanizationAligner.units(
                for: lyric, activeSyllables: lyric.syllables, usesReadingAlignment: true
            )
            #if os(iOS)
            let syllables = units.filter(\.hasAuthoredRomanizationTiming).flatMap(\.romanizationSyllables)
            #else
            let syllables = units.flatMap(\.romanizationSyllables)
            #endif
            // Melisma joins word text directly. Keep the source's spaces and
            // fall back to the entire line if the timing covers only part of it.
            var remaining = text[...]
            var words: [LyricWord] = []
            for syllable in syllables {
                let start = remaining.startIndex
                for character in syllable.text where !character.isWhitespace {
                    remaining = remaining.drop(while: \.isWhitespace)
                    guard remaining.first == character else { return plain }
                    remaining = remaining.dropFirst()
                }
                let token = String(text[start..<remaining.startIndex])
                words.append(LyricWord(text: token, range: LyricRange(syllable.startTime, syllable.endTime)))
            }
            guard !words.isEmpty, remaining.allSatisfy(\.isWhitespace) else { return plain }
            return LyricTextLayer(words: words)
        }

        let groups = lines.enumerated().map { index, line in
            let nextStart = index + 1 < lines.count ? lines[index + 1].time : nil
            @MainActor func makeLine(_ lyric: LyricLine, background: Bool = false) -> MelismaKit.LyricLine {
                let end = lyric.syllables.last?.endTime
                    ?? lyric.duration.map { lyric.time + $0 }
                    ?? nextStart
                // An open final line can follow a late duration update without reinstalling the song.
                let range = LyricRange(lyric.time, end.map { max(lyric.time + 0.01, $0) })
                let words = lyric.syllables.map { word in
                    LyricWord(text: word.text, range: LyricRange(word.startTime, word.endTime))
                }
                return MelismaKit.LyricLine(
                    sourceID: background ? "backing-\(index)" : String(index),
                    range: range,
                    words: words.isEmpty ? [LyricWord(text: lyric.text, range: range)] : words,
                    translations: lyric.translation.map { [LyricTextLayer(language: "zh-Hans", text: $0)] } ?? [],
                    romanizations: lyric.romanization.map { [romanizationLayer(for: lyric, text: $0)] } ?? [],
                    isWordTimed: !words.isEmpty,
                    isBackground: background,
                    isDuet: lyric.agent?.alignment == .flipped,
                    agent: lyric.agent?.identifier ?? ""
                )
            }
            let backing = line.backgroundVocal.map { vocal in
                #if os(iOS)
                let row = vocal.lyricLine(parentID: line.id, agent: line.agent)
                #else
                let row = vocal.lyricLine(agent: line.agent)
                #endif
                return makeLine(row, background: true)
            }
            return LyricGroup(main: makeLine(line), background: backing)
        }
        self.init(
            groups: groups,
            declaredTimingMode: lines.contains(where: \.isSyllableSynced) ? .word : .line
        )
    }
}
