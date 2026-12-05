import Foundation
import MeloXLyricsRenderer
#if os(iOS)
import MobileMelismaKit
#else
import MelismaKit
#endif

extension RendererDocument {
    init(lines: [LyricLine], duration: TimeInterval) {
        let groups = lines.enumerated().map { index, line in
            let nextStart = index + 1 < lines.count ? lines[index + 1].time : duration
            func makeLine(_ lyric: LyricLine, background: Bool = false) -> RendererLine {
                let end = max(lyric.time + 0.01, lyric.duration.map { lyric.time + $0 } ?? nextStart,
                              lyric.syllables.last?.endTime ?? 0)
                let range = RendererRange(lyric.time, end)
                let words = lyric.syllables.enumerated().map { i, word in
                    RendererWord(id: String(i), text: word.text, range: RendererRange(word.startTime, word.endTime))
                }
                return RendererLine(id: "\(index)-\(background)", range: range,
                                    words: words.isEmpty ? [RendererWord(id: "0", text: lyric.text, range: range)] : words,
                                    translations: lyric.translation.map { [RendererAnnotation(language: "zh-Hans", text: $0)] } ?? [],
                                    romanizations: lyric.romanization.map { [RendererAnnotation(language: "", text: $0)] } ?? [],
                                    isWordTimed: !words.isEmpty, isBackground: background,
                                    isDuet: lyric.agent?.alignment == .flipped, agent: lyric.agent?.identifier ?? "")
            }
            let backing = line.backgroundVocal.map { vocal in
                makeLine(LyricLine(time: vocal.time, duration: vocal.duration, text: vocal.text,
                                   syllables: vocal.syllables, translation: vocal.translation, agent: line.agent), background: true)
            }
            return RendererGroup(main: makeLine(line), background: backing)
        }
        self.init(groups: groups, title: "", duration: max(duration, groups.last?.main.range.end ?? 0),
                  diagnostics: [], timingMode: lines.contains(where: \.isSyllableSynced) ? .word : .line)
    }
}
