import Foundation
import MelismaKit
import MelismaModel

extension LyricsDocument {
    @MainActor init(lines: [LyricLine]) {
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
                    romanizations: lyric.romanization.map { [LyricTextLayer(text: $0)] } ?? [],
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
