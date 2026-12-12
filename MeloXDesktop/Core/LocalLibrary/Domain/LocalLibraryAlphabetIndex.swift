import Foundation

/// Targets come from the visible, filtered order. Jumping never changes that
/// order, the current selection, or the playback queue.
nonisolated enum LocalLibraryAlphabetIndex {
    struct Item: Hashable, Sendable {
        let id: String
        let title: String
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let letter: String
        let target: Item
        var id: String { letter }
    }

    struct Request: Hashable, Sendable {
        let items: [Item]
    }

    static func entries(for request: Request) -> [Entry] {
        var targets: [String: Item] = [:]
        for item in request.items {
            let letter = initial(for: item.title)
            if targets[letter] == nil { targets[letter] = item }
        }
        // The navigation rail has a fixed order even when the content is sorted
        // differently. Targets still refer to the first visible matching item.
        let letters = ["#"] + (65...90).compactMap { UnicodeScalar($0).map(String.init) }
        return letters.compactMap { letter in
            targets[letter].map { Entry(letter: letter, target: $0) }
        }
    }

    static func initial(for title: String) -> String {
        let latin = title.applyingTransform(.toLatin, reverse: false) ?? title
        let normalized = latin.folding(options: [.diacriticInsensitive, .widthInsensitive],
                                       locale: Locale(identifier: "en_US_POSIX")).uppercased()
        let alphanumeric = CharacterSet.letters.union(.decimalDigits)
        guard let first = normalized.unicodeScalars.first(where: alphanumeric.contains),
              (65...90).contains(first.value) else { return "#" }
        return String(first)
    }
}
