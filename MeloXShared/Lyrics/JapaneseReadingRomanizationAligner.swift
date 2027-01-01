import Foundation

/// Places service-supplied romanization syllables under Japanese lyric text by
/// comparing them with the system dictionary's reading of each word.
///
/// The romanization text itself is never rewritten: the dictionary readings are
/// only used to decide which syllables belong to which characters. Words whose
/// sung reading differs from the dictionary (for example 運命 sung as
/// "sadame") are absorbed as long as their neighbours still match; otherwise the
/// whole line is rejected and callers fall back to their previous alignment.
nonisolated enum JapaneseReadingRomanizationAligner {
    struct Group: Equatable {
        /// Character offsets (in `Character` units) inside the original text.
        let range: Range<Int>
        let tokens: [String]
    }

    static func groups(
        text: String,
        tokens: [String]
    ) -> [Group]? {
        let characters = Array(text)
        guard !characters.isEmpty,
              !tokens.isEmpty,
              characters.contains(where: isKana) else {
            return nil
        }

        let annotations = furiganaRanges(in: characters)
        let annotatedIndices = Set(annotations.flatMap { Array($0) })
        let segments = dictionarySegments(
            characters: characters,
            annotations: annotations
        )
        guard segments.contains(where: { !$0.readings.isEmpty }),
              let coarseGroups = alignSegments(
                  segments,
                  tokens: tokens,
                  characterCount: characters.count
              ) else {
            // Short kana-only phrases can lack a dictionary reading. Match
            // their syllables directly so っ stays with the following kana.
            guard characters.allSatisfy(isKana) else { return nil }
            return refine(
                Group(range: characters.indices, tokens: tokens),
                characters: characters,
                annotatedIndices: annotatedIndices
            )
        }

        return movingSokuonForward(coarseGroups, characters: characters)
            .flatMap { group in
                refine(
                    group,
                    characters: characters,
                    annotatedIndices: annotatedIndices
                ) ?? [group]
            }
    }

    /// The dictionary keeps っ with the word before it (強がっ + て), but it is
    /// sung as the start of the next syllable ("tte"). Move it forward when
    /// the next group's romanization starts with a doubled consonant.
    private static func movingSokuonForward(
        _ groups: [Group],
        characters: [Character]
    ) -> [Group] {
        var result = groups
        for index in result.indices.dropLast() {
            let current = result[index]
            let next = result[index + 1]
            guard current.range.count > 1,
                  "っッ".contains(characters[current.range.upperBound - 1]),
                  let firstToken = next.tokens.first,
                  startsWithDoubledConsonant(firstToken) else {
                continue
            }
            result[index] = Group(
                range: current.range.lowerBound..<(current.range.upperBound - 1),
                tokens: current.tokens
            )
            result[index + 1] = Group(
                range: (next.range.lowerBound - 1)..<next.range.upperBound,
                tokens: next.tokens
            )
        }
        return result
    }

    private static func startsWithDoubledConsonant(_ token: String) -> Bool {
        let letters = Array(token.lowercased().filter(\.isLetter))
        guard letters.count >= 2 else { return false }
        if letters[0] == "t", letters[1] == "c" { return true }
        return letters[0] == letters[1] && !"aiueon".contains(letters[0])
    }

    /// Token offsets of each group, in the order the groups were returned.
    static func tokenRanges(of groups: [Group]) -> [Range<Int>] {
        var lowerBound = 0
        return groups.map { group in
            defer { lowerBound += group.tokens.count }
            return lowerBound..<(lowerBound + group.tokens.count)
        }
    }

    // MARK: - Dictionary segmentation

    private struct Segment {
        var range: Range<Int>
        /// Canonical readings. Empty for whitespace and punctuation.
        var readings: [String]
        var containsKanji: Bool
    }

    /// Inline furigana such as 耳(みみ): a run of kana in parentheses right
    /// after a kanji. It restates the reading of that kanji, so it must not
    /// be read as another word nor take romanization of its own.
    private static func furiganaRanges(
        in characters: [Character]
    ) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var index = 1
        while index < characters.count {
            guard "(（".contains(characters[index]),
                  isKanji(characters[index - 1]) else {
                index += 1
                continue
            }
            var closing = index + 1
            while closing < characters.count, isKana(characters[closing]) {
                closing += 1
            }
            if closing > index + 1,
               closing < characters.count,
               ")）".contains(characters[closing]) {
                result.append(index..<(closing + 1))
                index = closing + 1
            } else {
                index += 1
            }
        }
        return result
    }

    private static func dictionarySegments(
        characters: [Character],
        annotations: [Range<Int>]
    ) -> [Segment] {
        // Tokenize the text without furigana, then map back to the original
        // offsets. Furigana is left between words as unread text, or inside
        // the word it annotates.
        let annotated = Set(annotations.flatMap { Array($0) })
        let originalIndices = characters.indices.filter {
            !annotated.contains($0)
        }
        let strippedCharacters = originalIndices.map { characters[$0] }
        let text = String(strippedCharacters)
        guard !strippedCharacters.isEmpty else { return [] }

        // Map UTF-16 offsets (used by CFStringTokenizer) to Character offsets.
        var characterIndexByUTF16Offset: [Int] = []
        characterIndexByUTF16Offset.reserveCapacity(text.utf16.count + 1)
        for (index, character) in strippedCharacters.enumerated() {
            for _ in 0..<character.utf16.count {
                characterIndexByUTF16Offset.append(index)
            }
        }
        characterIndexByUTF16Offset.append(strippedCharacters.count)

        func characterIndex(utf16Offset: Int) -> Int {
            characterIndexByUTF16Offset[
                min(max(utf16Offset, 0), characterIndexByUTF16Offset.count - 1)
            ]
        }

        let string = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            text as CFString,
            CFRangeMake(0, string.length),
            kCFStringTokenizerUnitWordBoundary,
            Locale(identifier: "ja_JP") as CFLocale
        ) else {
            return []
        }

        var segments: [Segment] = []
        var cursor = 0
        func appendUnreadSegment(upTo upperBound: Int) {
            guard cursor < upperBound else { return }
            segments.append(
                Segment(
                    range: cursor..<upperBound,
                    readings: [],
                    containsKanji: false
                )
            )
        }

        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let strippedLowerBound = characterIndex(
                utf16Offset: tokenRange.location
            )
            let strippedUpperBound = characterIndex(
                utf16Offset: tokenRange.location + tokenRange.length
            )
            guard strippedLowerBound < strippedUpperBound else { continue }
            let lowerBound = originalIndices[strippedLowerBound]
            let upperBound = originalIndices[strippedUpperBound - 1] + 1
            guard lowerBound >= cursor else { continue }
            appendUnreadSegment(upTo: lowerBound)

            let tokenText = String(
                strippedCharacters[strippedLowerBound..<strippedUpperBound]
            )
            let transcription = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer,
                kCFStringTokenizerAttributeLatinTranscription
            ) as? String
            var tokenReadings = readings(
                for: tokenText,
                transcription: transcription
            )
            if let annotatedReading = furiganaReading(
                of: lowerBound..<upperBound,
                characters: characters,
                annotations: annotations
            ), !tokenReadings.contains(annotatedReading) {
                tokenReadings.append(annotatedReading)
            }
            segments.append(
                Segment(
                    range: lowerBound..<upperBound,
                    readings: tokenReadings,
                    containsKanji: tokenText.contains(where: isKanji)
                )
            )
            cursor = upperBound
        }
        appendUnreadSegment(upTo: characters.count)
        return segments
    }

    /// The word's reading with its kanji replaced by the furigana written
    /// inside it or right after it. Nil when the word carries no furigana or
    /// keeps a kanji without one.
    private static func furiganaReading(
        of range: Range<Int>,
        characters: [Character],
        annotations: [Range<Int>]
    ) -> String? {
        let relevant = annotations.filter {
            $0.lowerBound > range.lowerBound
                && $0.lowerBound <= range.upperBound
        }
        guard let lastAnnotation = relevant.last else { return nil }
        let upperBound = max(range.upperBound, lastAnnotation.upperBound)

        var kana: [Character] = []
        var index = range.lowerBound
        var annotationIndex = 0
        while index < upperBound {
            if annotationIndex < relevant.count,
               relevant[annotationIndex].lowerBound == index {
                let annotation = relevant[annotationIndex]
                while let last = kana.last, isKanji(last) {
                    kana.removeLast()
                }
                kana.append(
                    contentsOf: characters[
                        (annotation.lowerBound + 1)..<(annotation.upperBound - 1)
                    ]
                )
                index = annotation.upperBound
                annotationIndex += 1
                continue
            }
            kana.append(characters[index])
            index += 1
        }
        guard !kana.contains(where: isKanji),
              let latin = String(kana).applyingTransform(
                  .toLatin,
                  reverse: false
              ) else {
            return nil
        }
        let reading = canonical(latin)
        return reading.isEmpty ? nil : reading
    }

    private static func readings(
        for text: String,
        transcription: String?
    ) -> [String] {
        var result: [String] = []
        if let transcription {
            let reading = canonical(transcription)
            if !reading.isEmpty { result.append(reading) }
        }
        if result.isEmpty,
           text.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.alphanumerics.contains($0) }) {
            let reading = canonical(text)
            if !reading.isEmpty { result.append(reading) }
        }
        if let particle = particleReadings[text] {
            for reading in particle where !result.contains(reading) {
                result.append(reading)
            }
        }
        return result
    }

    /// は, へ and を are sung as "wa", "e" and "o" when used as particles.
    private static let particleReadings: [String: [String]] = [
        "は": ["ha", "wa"],
        "へ": ["he", "e"],
        "を": ["o"],
    ]

    // MARK: - Coarse alignment

    private static let maximumMergedSegments = 3
    private static let maximumTokensPerGroup = 16
    private static let maximumWildcardTokens = 6
    private static let wildcardCost = 2.5
    private static let mergeCost = 0.05

    private enum Step {
        case unread(segment: Int)
        case matched(segments: Range<Int>, tokens: Range<Int>, isWildcard: Bool)
    }

    private static func alignSegments(
        _ segments: [Segment],
        tokens: [String],
        characterCount: Int
    ) -> [Group]? {
        let segmentCount = segments.count
        let tokenCount = tokens.count
        let infinity = Double.infinity

        var cost = Array(
            repeating: Array(repeating: infinity, count: tokenCount + 1),
            count: segmentCount + 1
        )
        var wildcards = Array(
            repeating: Array(repeating: 0, count: tokenCount + 1),
            count: segmentCount + 1
        )
        var previous: [[(Int, Int, Step)?]] = Array(
            repeating: Array(repeating: nil, count: tokenCount + 1),
            count: segmentCount + 1
        )
        cost[0][0] = 0

        var tokenReadingCache: [Int: String] = [:]
        func tokenReading(_ range: Range<Int>) -> String {
            let key = range.lowerBound * 1024 + range.count
            if let cached = tokenReadingCache[key] { return cached }
            let reading = canonical(tokens[range].joined())
            tokenReadingCache[key] = reading
            return reading
        }

        let readingSegmentCount = segments.filter { !$0.readings.isEmpty }.count
        let maximumWildcards = max(1, readingSegmentCount / 3)

        func relax(
            from origin: (Int, Int),
            to target: (Int, Int),
            addedCost: Double,
            addsWildcard: Bool,
            step: Step
        ) {
            let base = cost[origin.0][origin.1]
            let wildcardCount = wildcards[origin.0][origin.1]
                + (addsWildcard ? 1 : 0)
            guard wildcardCount <= maximumWildcards else { return }
            let candidate = base + addedCost
            if candidate < cost[target.0][target.1] - 1e-9 {
                cost[target.0][target.1] = candidate
                wildcards[target.0][target.1] = wildcardCount
                previous[target.0][target.1] = (origin.0, origin.1, step)
            }
        }

        for segmentIndex in 0..<segmentCount {
            for tokenIndex in 0...tokenCount
            where cost[segmentIndex][tokenIndex].isFinite {
                let segment = segments[segmentIndex]
                if segment.readings.isEmpty {
                    relax(
                        from: (segmentIndex, tokenIndex),
                        to: (segmentIndex + 1, tokenIndex),
                        addedCost: 0,
                        addsWildcard: false,
                        step: .unread(segment: segmentIndex)
                    )
                    continue
                }
                guard tokenIndex < tokenCount else { continue }

                // Exact or near-exact dictionary matches, optionally merging
                // a few dictionary words into one romanization group.
                var mergedReadings: [String] = [""]
                var mergedUpperBound = segmentIndex
                var mergedWordCount = 0
                while mergedUpperBound < segmentCount,
                      mergedWordCount < maximumMergedSegments {
                    let next = segments[mergedUpperBound]
                    mergedUpperBound += 1
                    guard !next.readings.isEmpty else {
                        continue
                    }
                    mergedWordCount += 1
                    mergedReadings = combine(mergedReadings, next.readings)

                    let maximumTokens = min(
                        maximumTokensPerGroup,
                        tokenCount - tokenIndex
                    )
                    for consumed in 1...maximumTokens {
                        let tokenRange = tokenIndex..<(tokenIndex + consumed)
                        let sung = tokenReading(tokenRange)
                        let distance = mergedReadings
                            .map { editDistance($0, sung) }
                            .min() ?? .max
                        let length = mergedReadings.map(\.count).max() ?? 0
                        guard distance <= tolerance(forLength: length) else {
                            continue
                        }
                        relax(
                            from: (segmentIndex, tokenIndex),
                            to: (mergedUpperBound, tokenIndex + consumed),
                            addedCost: Double(distance)
                                + mergeCost * Double(mergedWordCount - 1),
                            addsWildcard: false,
                            step: .matched(
                                segments: segmentIndex..<mergedUpperBound,
                                tokens: tokenRange,
                                isWildcard: false
                            )
                        )
                    }
                }

                // Kanji words may be sung with a reading the dictionary does
                // not know. Let them absorb syllables when neighbours anchor.
                if segment.containsKanji {
                    let maximumTokens = min(
                        maximumWildcardTokens,
                        tokenCount - tokenIndex
                    )
                    for consumed in 1...maximumTokens {
                        let tokenRange = tokenIndex..<(tokenIndex + consumed)
                        relax(
                            from: (segmentIndex, tokenIndex),
                            to: (segmentIndex + 1, tokenIndex + consumed),
                            addedCost: wildcardCost,
                            addsWildcard: true,
                            step: .matched(
                                segments: segmentIndex..<(segmentIndex + 1),
                                tokens: tokenRange,
                                isWildcard: true
                            )
                        )
                    }
                }
            }
        }

        guard cost[segmentCount][tokenCount].isFinite else { return nil }

        var steps: [Step] = []
        var position = (segmentCount, tokenCount)
        while position != (0, 0) {
            guard let link = previous[position.0][position.1] else {
                return nil
            }
            steps.append(link.2)
            position = (link.0, link.1)
        }
        steps.reverse()

        // A line made only of guesses carries no dictionary evidence.
        guard steps.contains(where: {
            if case .matched(_, _, false) = $0 { return true }
            return false
        }) else {
            return nil
        }

        var groups: [Group] = []
        var pendingLeadingRange: Range<Int>?
        for step in steps {
            switch step {
            case .unread(let segmentIndex):
                let range = segments[segmentIndex].range
                if let last = groups.last {
                    groups[groups.count - 1] = Group(
                        range: last.range.lowerBound..<range.upperBound,
                        tokens: last.tokens
                    )
                } else if let pending = pendingLeadingRange {
                    pendingLeadingRange = pending.lowerBound..<range.upperBound
                } else {
                    pendingLeadingRange = range
                }
            case .matched(let segmentRange, let tokenRange, _):
                let lowerBound = pendingLeadingRange?.lowerBound
                    ?? segments[segmentRange.lowerBound].range.lowerBound
                pendingLeadingRange = nil
                groups.append(
                    Group(
                        range: lowerBound..<segments[segmentRange.upperBound - 1]
                            .range.upperBound,
                        tokens: Array(tokens[tokenRange])
                    )
                )
            }
        }
        guard pendingLeadingRange == nil,
              groups.first?.range.lowerBound == 0,
              groups.last?.range.upperBound == characterCount else {
            return nil
        }
        return groups
    }

    private static func tolerance(forLength length: Int) -> Int {
        length <= 3 ? 1 : Int((Double(length) * 0.3).rounded(.down))
    }

    private static func combine(
        _ prefixes: [String],
        _ suffixes: [String]
    ) -> [String] {
        var result: [String] = []
        for prefix in prefixes {
            for suffix in suffixes {
                let value = canonical(prefix + suffix)
                if !result.contains(value) { result.append(value) }
            }
        }
        return Array(result.prefix(8))
    }

    // MARK: - Fine alignment inside a word

    private enum PieceKind {
        case kanji
        case kana
    }

    private struct Piece {
        var range: Range<Int>
        var kind: PieceKind
    }

    /// Splits a word such as 吼え ("ho e") into 吼/"ho" and え/"e" when its
    /// kana can be matched exactly. Returns nil when no confident split exists.
    private static func refine(
        _ group: Group,
        characters: [Character],
        annotatedIndices: Set<Int>
    ) -> [Group]? {
        guard group.range.count > 1, group.tokens.count > 1 else {
            return nil
        }

        var pieces: [Piece] = []
        for index in group.range {
            let character = characters[index]
            if annotatedIndices.contains(index) {
                // Furigana stays with the kanji it annotates.
                guard let last = pieces.last,
                      last.range.upperBound == index else {
                    return nil
                }
                pieces[pieces.count - 1].range =
                    last.range.lowerBound..<(index + 1)
            } else if isKanji(character) {
                if let last = pieces.last,
                   last.kind == .kanji,
                   last.range.upperBound == index {
                    pieces[pieces.count - 1].range =
                        last.range.lowerBound..<(index + 1)
                } else {
                    pieces.append(Piece(range: index..<(index + 1), kind: .kanji))
                }
            } else if isKana(character) {
                if let last = pieces.last,
                   last.kind == .kana,
                   last.range.upperBound == index,
                   (isAttachingKana(character) && !isSokuon(character))
                    || characters[last.range].allSatisfy(isSokuon) {
                    // Small kana attach to the kana before them, except っ:
                    // it is sung as the start of the next syllable ("tte"),
                    // so it opens a piece of its own that the next kana joins.
                    pieces[pieces.count - 1].range =
                        last.range.lowerBound..<(index + 1)
                } else {
                    pieces.append(Piece(range: index..<(index + 1), kind: .kana))
                }
            } else if let last = pieces.last, last.range.upperBound == index {
                // Whitespace and punctuation ride along with the previous piece.
                pieces[pieces.count - 1].range =
                    last.range.lowerBound..<(index + 1)
            } else {
                return nil
            }
        }
        guard pieces.count > 1 else { return nil }

        let tokens = group.tokens
        var failed: Set<Int> = []
        func match(_ pieceIndex: Int, _ tokenIndex: Int) -> [Group]? {
            if pieceIndex == pieces.count {
                return tokenIndex == tokens.count ? [] : nil
            }
            guard tokenIndex < tokens.count else { return nil }
            let key = pieceIndex * 1024 + tokenIndex
            guard !failed.contains(key) else { return nil }

            let piece = pieces[pieceIndex]
            let remainingPieces = pieces.count - pieceIndex - 1
            let maximumTokens = tokens.count - tokenIndex - remainingPieces
            if maximumTokens >= 1 {
                switch piece.kind {
                case .kanji:
                    for consumed in 1...maximumTokens {
                        if let rest = match(pieceIndex + 1, tokenIndex + consumed) {
                            return [
                                Group(
                                    range: piece.range,
                                    tokens: Array(tokens[tokenIndex..<(tokenIndex + consumed)])
                                ),
                            ] + rest
                        }
                    }
                case .kana:
                    let kana = String(characters[piece.range])
                        .filter { !$0.isWhitespace }
                    let readings = kanaReadings(kana)
                    for consumed in 1...min(2, maximumTokens) {
                        let sung = canonical(
                            tokens[tokenIndex..<(tokenIndex + consumed)].joined()
                        )
                        guard readings.contains(sung),
                              let rest = match(pieceIndex + 1, tokenIndex + consumed) else {
                            continue
                        }
                        return [
                            Group(
                                range: piece.range,
                                tokens: Array(tokens[tokenIndex..<(tokenIndex + consumed)])
                            ),
                        ] + rest
                    }
                }
            }
            failed.insert(key)
            return nil
        }
        return match(0, 0)
    }

    private static func kanaReadings(_ kana: String) -> [String] {
        var result: [String] = []
        if let latin = kana.applyingTransform(.toLatin, reverse: false) {
            let reading = canonical(latin)
            if !reading.isEmpty { result.append(reading) }
        }
        result.append(contentsOf: particleReadings[kana] ?? [])
        return result
    }

    // MARK: - Text helpers

    /// Normalizes romanization spellings so Hepburn, Kunrei and long-vowel
    /// variants of the same reading compare equal.
    static func canonical(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).lowercased()
        var letters = String(folded.unicodeScalars.filter {
            $0.value >= 0x61 && $0.value <= 0x7A
        }.map(Character.init))

        let replacements: [(String, String)] = [
            ("shi", "si"), ("sh", "sy"),
            ("chi", "ti"), ("ch", "ty"),
            ("tsu", "tu"),
            ("fu", "hu"),
            ("ji", "zi"), ("j", "zy"),
            ("dzu", "zu"), ("du", "zu"), ("di", "zi"),
            ("wo", "o"),
            ("mb", "nb"), ("mp", "np"), ("mm", "nm"),
        ]
        for (source, target) in replacements {
            letters = letters.replacingOccurrences(of: source, with: target)
        }

        var result: [Character] = []
        result.reserveCapacity(letters.count)
        for character in letters {
            if let last = result.last {
                // Long vowels: ou/oo → o, uu → u, aa → a, ii → i, ee → e.
                if last == character, "aiueo".contains(character) { continue }
                if last == "o", character == "u" { continue }
                // Geminates and the moraic n: tt → t, nn → n.
                if last == character, !"aiueo".contains(character) { continue }
            }
            result.append(character)
        }
        return String(result)
    }

    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let lhs = Array(lhs.utf8)
        let rhs = Array(rhs.utf8)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previousRow = Array(0...rhs.count)
        var currentRow = Array(repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            currentRow[0] = i
            for j in 1...rhs.count {
                currentRow[j] = min(
                    previousRow[j] + 1,
                    currentRow[j - 1] + 1,
                    previousRow[j - 1] + (lhs[i - 1] == rhs[j - 1] ? 0 : 1)
                )
            }
            swap(&previousRow, &currentRow)
        }
        return previousRow[rhs.count]
    }

    private static func isKana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x3041...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F:
                true
            default:
                false
            }
        }
    }

    /// Small kana, the prolonged sound mark and the sokuon join the previous
    /// mora instead of forming their own.
    private static func isSokuon(_ character: Character) -> Bool {
        character == "っ" || character == "ッ"
    }

    private static func isAttachingKana(_ character: Character) -> Bool {
        "ぁぃぅぇぉゃゅょゎっァィゥェォャュョヮッー".contains(character)
    }

    private static func isKanji(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3005, 0x3007,
                 0x3400...0x4DBF,
                 0x4E00...0x9FFF,
                 0xF900...0xFAFF,
                 0x20000...0x2FA1F:
                true
            default:
                false
            }
        }
    }
}
