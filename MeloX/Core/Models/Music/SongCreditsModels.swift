import Foundation

enum SongCreditCategory: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case performingArtists
    case compositionAndLyrics
    case productionAndEngineering

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .performingArtists:
            L10n.string("ui.song.credits.section.performing_artists")
        case .compositionAndLyrics:
            L10n.string("ui.song.credits.section.composition_lyrics")
        case .productionAndEngineering:
            L10n.string("ui.song.credits.section.production")
        }
    }
}

struct SongCreditPerson: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let role: String
    let artistID: Int?
    let avatarURL: URL?

    var monogram: String {
        Self.makeMonogram(for: name)
    }

    private static func makeMonogram(for rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "?" }

        let words = trimmed.split(whereSeparator: {
            $0.isWhitespace || $0 == "-" || $0 == "_" || $0 == "."
        })
        if words.count >= 2 {
            let firstInitial = words.first?.first.map(String.init) ?? ""
            let lastInitial = words.last?.first.map(String.init) ?? ""
            let combined = (firstInitial + lastInitial).uppercased()
            if !combined.isEmpty {
                return combined
            }
        }

        let letters = trimmed.prefix(2)
        if let firstScalar = trimmed.unicodeScalars.first, firstScalar.value > 0x2E80 {
            return String(trimmed.prefix(1))
        }
        return String(letters).uppercased()
    }
}

struct SongCreditSection: Identifiable, Hashable, Sendable {
    let category: SongCreditCategory
    let people: [SongCreditPerson]

    var id: SongCreditCategory { category }
    var title: String { category.title }
}

enum SongCreditsBuilder {
    static func build(
        song: Song,
        lyricPayload: NeteaseLyricPayload?,
        wiki: SongWiki?,
        artistAvatars: [Int: URL] = [:]
    ) -> [SongCreditSection] {
        var artistLookup: [String: (id: Int, name: String, avatarURL: URL?)] = [:]
        for artist in song.artists {
            let key = normalizedKey(artist.name)
            let resolvedAvatar = artistAvatars[artist.id] ?? artist.artworkURL
            artistLookup[key] = (artist.id, artist.name, resolvedAvatar)
        }

        var rawEntries: [ParsedCreditEntry] = []
        if let lyricPayload {
            if let yrc = lyricPayload.yrc, !yrc.isEmpty {
                rawEntries.append(contentsOf: parseYRCCredits(yrc))
            }
            if let lrc = lyricPayload.lrc, !lrc.isEmpty {
                rawEntries.append(contentsOf: parseLRCCredits(lrc))
            }
        }

        if let wiki {
            rawEntries.append(contentsOf: parseWikiCredits(wiki))
        }

        var buckets: [SongCreditCategory: [CreditPersonAccumulator]] = [:]

        func appendPerson(
            name: String,
            role: String,
            category: SongCreditCategory,
            explicitArtistID: Int? = nil
        ) {
            let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedRole = role.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedName.isEmpty, !cleanedRole.isEmpty else { return }

            let key = normalizedKey(cleanedName)
            let matchedArtist = artistLookup[key]
            let resolvedID = explicitArtistID ?? matchedArtist?.id
            let resolvedAvatar = resolvedID.flatMap { artistAvatars[$0] } ?? matchedArtist?.avatarURL
            let displayName = matchedArtist?.name ?? cleanedName

            var list = buckets[category] ?? []
            if let index = list.firstIndex(where: { $0.normalizedName == key }) {
                list[index].appendRole(cleanedRole)
                if list[index].artistID == nil {
                    list[index].artistID = resolvedID
                }
                if list[index].avatarURL == nil {
                    list[index].avatarURL = resolvedAvatar
                }
            } else {
                list.append(
                    CreditPersonAccumulator(
                        normalizedName: key,
                        name: displayName,
                        roles: [cleanedRole],
                        artistID: resolvedID,
                        avatarURL: resolvedAvatar
                    )
                )
            }
            buckets[category] = list
        }

        // Seed performing artists from the song's primary artists first so they
        // always appear at the top of 出演艺人 in artist order.
        for artist in song.artists {
            let avatar = artistAvatars[artist.id] ?? artist.artworkURL
            let key = normalizedKey(artist.name)
            var list = buckets[.performingArtists] ?? []
            if !list.contains(where: { $0.normalizedName == key }) {
                list.append(
                    CreditPersonAccumulator(
                        normalizedName: key,
                        name: artist.name,
                        roles: [],
                        artistID: artist.id,
                        avatarURL: avatar
                    )
                )
                buckets[.performingArtists] = list
            }
        }

        for entry in rawEntries {
            guard let category = classifyRole(entry.role) else { continue }
            for person in entry.people {
                appendPerson(
                    name: person.name,
                    role: entry.role,
                    category: category,
                    explicitArtistID: person.artistID
                )
            }
        }

        let defaultArtistRole = L10n.string("ui.song.credits.role.artist")
        if var performers = buckets[.performingArtists] {
            for index in performers.indices where performers[index].roles.isEmpty {
                performers[index].roles = [defaultArtistRole]
            }
            buckets[.performingArtists] = performers
        }

        return SongCreditCategory.allCases.compactMap { category in
            guard let accumulators = buckets[category], !accumulators.isEmpty else {
                return nil
            }
            let people = accumulators.map { item in
                SongCreditPerson(
                    id: "\(category.rawValue)-\(item.normalizedName)",
                    name: item.name,
                    role: formatRoles(item.roles, category: category),
                    artistID: item.artistID,
                    avatarURL: item.avatarURL
                )
            }
            return SongCreditSection(category: category, people: people)
        }
    }

    private struct ParsedPerson {
        let name: String
        let artistID: Int?
    }

    private struct ParsedCreditEntry {
        let role: String
        let people: [ParsedPerson]
    }

    private struct CreditPersonAccumulator {
        let normalizedName: String
        let name: String
        var roles: [String]
        var artistID: Int?
        var avatarURL: URL?

        mutating func appendRole(_ role: String) {
            let key = role.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            let exists = roles.contains {
                $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == key
            }
            if !exists {
                roles.append(role)
            }
        }
    }

    private static func parseYRCCredits(_ yrc: String) -> [ParsedCreditEntry] {
        var results: [ParsedCreditEntry] = []
        for rawLine in yrc.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
                  let data = trimmed.data(using: .utf8),
                  let line = try? JSONDecoder().decode(YRCCreditLine.self, from: data) else {
                continue
            }

            let fullText = line.items.compactMap(\.text).joined()
            guard let (role, valueText) = splitRoleAndValue(fullText) else {
                continue
            }

            var linkedIDs: [String: Int] = [:]
            for item in line.items {
                guard let name = item.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty,
                      let artistID = extractArtistID(from: item.link) else {
                    continue
                }
                linkedIDs[normalizedKey(name)] = artistID
            }

            let people = splitPeople(valueText).map { name in
                ParsedPerson(name: name, artistID: linkedIDs[normalizedKey(name)])
            }
            if !people.isEmpty {
                results.append(ParsedCreditEntry(role: role, people: people))
            }
        }
        return results
    }

    private static func parseLRCCredits(_ lrc: String) -> [ParsedCreditEntry] {
        var results: [ParsedCreditEntry] = []
        let lines = lrc.components(separatedBy: .newlines)
        // Credits appear near the header (or occasionally the tail) of NetEase LRC files.
        for rawLine in lines.prefix(40) {
            let stripped = stripLRCTimestamps(rawLine)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty,
                  let (role, valueText) = splitRoleAndValue(stripped) else {
                continue
            }
            let people = splitPeople(valueText).map {
                ParsedPerson(name: $0, artistID: nil)
            }
            if !people.isEmpty {
                results.append(ParsedCreditEntry(role: role, people: people))
            }
        }
        return results
    }

    private static func parseWikiCredits(_ wiki: SongWiki) -> [ParsedCreditEntry] {
        var results: [ParsedCreditEntry] = []
        for attribute in wiki.attributes {
            guard classifyRole(attribute.title) != nil else { continue }
            let people = splitPeople(attribute.value).map {
                ParsedPerson(name: $0, artistID: nil)
            }
            if !people.isEmpty {
                results.append(ParsedCreditEntry(role: attribute.title, people: people))
            }
        }
        return results
    }

    private static func stripLRCTimestamps(_ line: String) -> String {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return lrcTimestampRegex.stringByReplacingMatches(
            in: line,
            range: range,
            withTemplate: ""
        )
    }

    private static func splitRoleAndValue(_ text: String) -> (String, String)? {
        guard let separatorRange = text.rangeOfCharacter(from: CharacterSet(charactersIn: ":：")) else {
            return nil
        }
        let role = text[..<separatorRange.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let value = text[separatorRange.upperBound...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !role.isEmpty, role.count <= 28, !value.isEmpty, value.count <= 160 else {
            return nil
        }
        guard classifyRole(role) != nil else {
            return nil
        }
        return (role, value)
    }

    private static func splitPeople(_ rawValue: String) -> [String] {
        rawValue
            .components(separatedBy: CharacterSet(charactersIn: "/、,，;；|"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "-" && $0 != "无" && $0.lowercased() != "none" }
    }

    private static func classifyRole(_ rawRole: String) -> SongCreditCategory? {
        let normalized = rawRole
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        // Check production keywords before composition keywords so "编曲" (arranger)
        // is classified under production rather than matching the single character "曲".
        if productionKeywords.contains(where: { normalized.contains($0) }) {
            return .productionAndEngineering
        }
        if compositionExactKeywords.contains(normalized)
            || compositionKeywords.contains(where: { normalized.contains($0) }) {
            return .compositionAndLyrics
        }
        if performerKeywords.contains(where: { normalized.contains($0) }) {
            return .performingArtists
        }
        return nil
    }

    private static func formatRoles(
        _ roles: [String],
        category: SongCreditCategory
    ) -> String {
        if category == .compositionAndLyrics {
            let lowered = roles.map { $0.lowercased() }
            let hasLyrics = lowered.contains { $0.contains("词") || $0.contains("lyric") }
            let hasMusic = lowered.contains { $0.contains("曲") || $0.contains("compos") || $0 == "music" }
            if hasLyrics && hasMusic && roles.count <= 2 {
                return L10n.string("ui.song.credits.role.songwriter")
            }
        }
        return L10n.joined(roles, separatorKey: "ui.common.compact_list_separator")
    }

    private static func normalizedKey(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private static func extractArtistID(from link: String?) -> Int? {
        guard let link,
              link.localizedCaseInsensitiveContains("artist"),
              let components = URLComponents(string: link),
              let idValue = components.queryItems?.first(where: { $0.name.lowercased() == "id" })?.value,
              let id = Int(idValue),
              id > 0 else {
            return nil
        }
        return id
    }

    private static let lrcTimestampRegex = try! NSRegularExpression(
        pattern: #"\[(?:\d{1,3}:\d{2}(?:[\.:]\d{1,3})?|[a-zA-Z]+:[^\]]*)\]"#
    )

    private static let compositionExactKeywords: Set<String> = [
        "词", "曲", "music",
    ]

    private static let compositionKeywords = [
        "作词", "作曲", "词曲", "填词", "谱曲", "原词", "原曲", "中文词", "英文词",
        "lyric", "compos", "songwriter", "written by", "music by",
    ]

    private static let productionKeywords = [
        "编曲", "制作", "监制", "混音", "母带", "录音", "统筹", "出品", "配唱",
        "和声编写", "弦乐编写", "音频编辑", "人声编辑", "后期", "声乐指导",
        "企划", "发行", "版权", "op", "sp", "arrang", "produc", "mix",
        "master", "record", "engineer", "executive", "edit",
    ]

    private static let performerKeywords = [
        "演唱", "主唱", "领唱", "歌手", "艺人", "和声", "伴唱", "合唱",
        "吉他", "贝斯", "鼓", "钢琴", "键盘", "弦乐", "小提琴", "大提琴",
        "萨克斯", "笛", "古筝", "二胡", "乐器", "演奏", "rap", "feat",
        "vocal", "singer", "perform", "guitar", "bass", "drum", "piano",
        "keyboard", "violin", "cello", "strings", "instrument",
    ]
}

private struct YRCCreditLine: Decodable {
    struct Item: Decodable {
        let text: String?
        let link: String?

        enum CodingKeys: String, CodingKey {
            case text = "tx"
            case link = "li"
        }
    }

    let items: [Item]

    enum CodingKeys: String, CodingKey {
        case items = "c"
    }
}
