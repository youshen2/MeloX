import Foundation

enum TTMLLyricParser {
    static func parse(_ source: String) -> [LyricLine] {
        guard let root = TTMLDocument.parse(source) else { return [] }

        let agents = parseAgents(in: root)
        let translations = parseAuxiliaryTracks(
            named: "translation",
            in: root
        )
        let transliterations = parseAuxiliaryTracks(
            named: "transliteration",
            in: root
        )

        var occurrences: [LyricLine.ID: Int] = [:]
        return root.descendants { $0.localName == "p" }
            .compactMap {
                parseLine(
                    $0,
                    occurrences: &occurrences,
                    agents: agents,
                    translations: translations,
                    transliterations: transliterations
                )
            }
            .sorted { $0.time < $1.time }
    }

    private static func parseLine(
        _ node: TTMLNode,
        occurrences: inout [LyricLine.ID: Int],
        agents: [String: LyricAgent],
        translations: [TrackKey: [AuxiliaryTrack]],
        transliterations: [TrackKey: [AuxiliaryTrack]]
    ) -> LyricLine? {
        guard let start = parseTime(node.attribute("begin")),
              let end = parseTime(node.attribute("end")),
              end >= start else {
            return nil
        }

        let syllables = parseTimedSpans(in: node)
        let fallbackText = node.text(
            excludingRoles: ["x-translation", "x-roman", "x-bg"]
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        let text = syllables.isEmpty
            ? fallbackText
            : syllables.map(\.text).joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let key = node.attribute("key")
        let inlineTranslation = preferredRoleText(
            role: "x-translation",
            in: node
        )
        let translation = inlineTranslation
            ?? key.flatMap { preferredTrack(for: $0, in: translations)?.text }

        let inlineRomanization = preferredRoleText(
            role: "x-roman",
            in: node
        )
        let transliteration = key.flatMap {
            preferredTrack(for: $0, in: transliterations)
        }
        let romanization = inlineRomanization ?? transliteration?.text
        let agent = node.attribute("agent").flatMap { agents[$0] }
        let backgroundVocal = parseBackgroundVocal(
            in: node,
            parentStart: start,
            parentEnd: end,
            translations: translations,
            transliterations: transliterations
        )

        // Two singers can start identical text at the same time. Keep the
        // original ID for the first row and distinguish subsequent voices.
        let signature = LyricLine.fallbackID(time: start, text: text)
        let occurrence = occurrences[signature, default: 0]
        occurrences[signature] = occurrence + 1
        return LyricLine(
            id: occurrence == 0 ? signature : "ttml:\(occurrence):\(signature)",
            time: start,
            duration: end - start,
            text: text,
            syllables: syllables,
            romanization: normalized(romanization),
            romanizationSyllables: transliteration?.syllables ?? [],
            translation: normalized(translation),
            agent: agent,
            backgroundVocal: backgroundVocal
        )
    }

    private static func parseBackgroundVocal(
        in node: TTMLNode,
        parentStart: TimeInterval,
        parentEnd: TimeInterval,
        translations: [TrackKey: [AuxiliaryTrack]],
        transliterations: [TrackKey: [AuxiliaryTrack]]
    ) -> LyricBackgroundVocal? {
        let backgroundEntries = node.contents.enumerated().compactMap {
            index,
            content -> (index: Int, node: TTMLNode)? in
            guard case .child(let child) = content,
                  child.localName == "span",
                  child.hasRole("x-bg") else {
                return nil
            }
            return (index, child)
        }
        guard let firstEntry = backgroundEntries.first else { return nil }

        let syllables = backgroundEntries.flatMap {
            parseTimedSpans(in: $0.node)
        }
        let rawText = syllables.isEmpty
            ? backgroundEntries.map {
                $0.node.text(
                    excludingRoles: ["x-translation", "x-roman"]
                )
            }.joined()
            : syllables.map(\.text).joined()
        guard let text = normalized(rawText) else { return nil }

        let authoredStart = backgroundEntries.compactMap {
            parseTime($0.node.attribute("begin"))
        }.min()
        let authoredEnd = backgroundEntries.compactMap {
            parseTime($0.node.attribute("end"))
        }.max()
        let start = authoredStart
            ?? syllables.first?.startTime
            ?? parentStart
        let end = authoredEnd
            ?? syllables.last?.endTime
            ?? parentEnd
        let firstPrimaryIndex = node.contents.firstIndex { content in
            guard case .child(let child) = content,
                  child.localName == "span" else {
                return false
            }
            return !child.hasRole("x-translation")
                && !child.hasRole("x-roman")
                && !child.hasRole("x-bg")
        }
        let position: LyricBackgroundVocalsPosition = if let firstPrimaryIndex,
            firstEntry.index < firstPrimaryIndex {
            .beforePrimary
        } else {
            .afterPrimary
        }
        let parentKey = node.attribute("key")
        func annotations(_ tracks: [TrackKey: [AuxiliaryTrack]], role: String) -> [AuxiliaryTrack] {
            backgroundEntries.enumerated().compactMap { index, entry in
                if let inline = preferredRoleText(role: role, in: entry.node) {
                    return AuxiliaryTrack(language: nil, text: inline, syllables: [])
                }
                if let key = entry.node.attribute("key"), key != parentKey,
                   let track = preferredTrack(for: key, in: tracks) {
                    return track
                }
                guard let parentKey else { return nil }
                return preferredTrack(for: parentKey, in: tracks, backing: index)
            }
        }
        let translated = annotations(translations, role: "x-translation")
        let romanized = annotations(transliterations, role: "x-roman")

        return LyricBackgroundVocal(
            time: start,
            duration: max(end - start, 0),
            text: text,
            syllables: syllables,
            romanization: normalized(romanized.map(\.text).joined(separator: " ")),
            romanizationSyllables: romanized.flatMap(\.syllables),
            translation: normalized(translated.map(\.text).joined(separator: " ")),
            position: position
        )
    }

    private static func parseAgents(
        in root: TTMLNode
    ) -> [String: LyricAgent] {
        let nodes = root.descendants { $0.localName == "agent" }
        var personIndex = 0
        var result: [String: LyricAgent] = [:]

        for node in nodes {
            guard let identifier = node.attribute("id"),
                  result[identifier] == nil else {
                continue
            }
            let type = node.attribute("type")?.lowercased()
            let kind: LyricAgentKind = type == "group" ? .group : .person
            let alignment: LyricAgentAlignment
            if kind == .group {
                alignment = .normal
            } else {
                alignment = personIndex == 0 ? .normal : .flipped
                personIndex += 1
            }
            let name = node.descendants { $0.localName == "name" }
                .first?
                .text()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            result[identifier] = LyricAgent(
                identifier: identifier,
                displayName: normalized(name) ?? identifier,
                kind: kind,
                alignment: alignment
            )
        }
        return result
    }

    private static func parseAuxiliaryTracks(
        named containerName: String,
        in root: TTMLNode
    ) -> [TrackKey: [AuxiliaryTrack]] {
        var result: [TrackKey: [AuxiliaryTrack]] = [:]
        let containers = root.descendants { $0.localName == containerName }

        for container in containers {
            let inheritedLanguage = container.attribute("lang")
            for textNode in container.descendants(where: {
                $0.localName == "text"
            }) {
                guard let key = textNode.attribute("for") else { continue }
                let language = textNode.attribute("lang") ?? inheritedLanguage
                func append(_ node: TTMLNode, backing: Int?) {
                    let syllables = parseTimedSpans(in: node)
                    let rawText: String
                    if !syllables.isEmpty {
                        rawText = syllables.map(\.text).joined()
                    } else if containerName == "transliteration" {
                        rawText = node.contents.compactMap { content -> String? in
                            switch content {
                            case .text(let text): normalized(text)
                            case .child(let child): normalized(child.text(excludingRoles: ["x-bg"]))
                            }
                        }.joined(separator: " ")
                    } else {
                        rawText = node.text(excludingRoles: backing == nil ? ["x-bg"] : [])
                    }
                    guard let text = normalized(rawText) else { return }
                    let id = TrackKey(line: key, backing: backing)
                    result[id, default: []].append(
                        AuxiliaryTrack(language: language, text: text, syllables: syllables)
                    )
                }

                append(textNode, backing: nil)
                // Empty backing entries still occupy a slot in the metadata.
                let backing = textNode.children.filter { $0.hasRole("x-bg") }
                for (index, voice) in backing.enumerated() {
                    append(voice, backing: index)
                }
            }
        }
        return result
    }

    private static func syllableTiming(in span: TTMLNode) -> (TimeInterval, TimeInterval)? {
        let start = parseTime(span.attribute("begin"))
        let end = parseTime(span.attribute("end"))
        if let start, let end {
            return end >= start ? (start, end) : nil
        }
        guard span.attribute("ruby") == "container" else { return nil }

        // AMLL can put the entire clock on nested readings, one span per kana.
        // The base glyph covers their union and keeps any explicit outer bound.
        var first = TimeInterval.infinity
        var last = -TimeInterval.infinity
        let bases = span.children.filter { child in
            child.attribute("ruby") == "base" || child.attribute("ruby") == "baseContainer"
        }
        for child in span.descendants(where: { $0.attribute("ruby") == "text" }) {
            guard let begin = parseTime(child.attribute("begin")),
                  let finish = parseTime(child.attribute("end")),
                  finish >= begin else { continue }
            first = min(first, begin)
            last = max(last, finish)
        }
        let lower = start ?? bases.lazy.compactMap { parseTime($0.attribute("begin")) }.first ?? first
        let upper = end ?? bases.reversed().lazy.compactMap { parseTime($0.attribute("end")) }.first ?? last
        guard lower.isFinite, upper.isFinite, upper >= lower else { return nil }
        return (lower, upper)
    }

    private static func parseTimedSpans(
        in parent: TTMLNode
    ) -> [LyricSyllable] {
        var result: [LyricSyllable] = []
        let contents = parent.contents

        for index in contents.indices {
            guard case .child(let span) = contents[index],
                  span.localName == "span",
                  !span.hasRole("x-translation"),
                  !span.hasRole("x-roman"),
                  !span.hasRole("x-bg"),
                  let (start, end) = syllableTiming(in: span) else {
                continue
            }

            var text = span.text(
                excludingRoles: ["x-translation", "x-roman", "x-bg"]
            )
            if index + 1 < contents.count,
               case .text(let separator) = contents[index + 1],
               !separator.contains("\n"),
               separator.allSatisfy(\.isWhitespace) {
                text += separator
            }
            guard !text.isEmpty else { continue }
            result.append(
                LyricSyllable(
                    text: text,
                    startTime: start,
                    endTime: end
                )
            )
        }
        return result
    }

    private static func preferredRoleText(
        role: String,
        in node: TTMLNode
    ) -> String? {
        let candidates = node.children
            .filter { $0.localName == "span" && $0.hasRole(role) }
            .map {
                AuxiliaryTrack(
                    language: $0.attribute("lang"),
                    text: $0.text().trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ),
                    syllables: []
                )
            }
            .filter { !$0.text.isEmpty }
        return preferredTrack(in: candidates)?.text
    }

    private static func preferredTrack(
        for key: String,
        in tracks: [TrackKey: [AuxiliaryTrack]],
        backing: Int? = nil
    ) -> AuxiliaryTrack? {
        preferredTrack(in: tracks[TrackKey(line: key, backing: backing)] ?? [])
    }

    private static func preferredTrack(
        in tracks: [AuxiliaryTrack]
    ) -> AuxiliaryTrack? {
        tracks.min { lhs, rhs in
            languagePriority(lhs.language) < languagePriority(rhs.language)
        }
    }

    private static func languagePriority(_ language: String?) -> Int {
        let value = language?.lowercased() ?? ""
        if value.contains("zh-hans") || value.contains("zh_cn") {
            return 0
        }
        if value == "zh" || value.hasPrefix("zh-") {
            return 1
        }
        if value.hasPrefix("en") {
            return 2
        }
        return 3
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return normalized.isEmpty ? nil : normalized
    }

    private static func parseTime(_ value: String?) -> TimeInterval? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasSuffix("ms"),
           let milliseconds = Double(normalized.dropLast(2)) {
            return milliseconds / 1_000
        }
        if normalized.hasSuffix("s"),
           let seconds = Double(normalized.dropLast()) {
            return seconds
        }

        let parts = normalized.split(separator: ":")
        guard !parts.isEmpty else { return nil }
        if parts.count == 1 {
            return Double(parts[0])
        }
        guard let seconds = Double(parts.last!),
              let minutes = Double(parts[parts.count - 2]) else {
            return nil
        }
        let hours = parts.count >= 3
            ? Double(parts[parts.count - 3]) ?? 0
            : 0
        return hours * 3_600 + minutes * 60 + seconds
    }
}

private struct TrackKey: Hashable {
    let line: String
    let backing: Int?
}

private struct AuxiliaryTrack {
    let language: String?
    let text: String
    let syllables: [LyricSyllable]
}
