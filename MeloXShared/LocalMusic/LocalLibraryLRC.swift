import Foundation

/// Adapts local LRC input before the existing lyric parser runs. Positive LRC
/// offset advances lyrics (the timestamp becomes timestamp - offset).
nonisolated enum LocalLibraryLRC {
    private static let offset = try! NSRegularExpression(pattern: #"(?im)^\s*\[offset\s*:\s*([+-]?\d+)\s*\]\s*$"#)
    private static let timestamps = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:[\.:]\d+)?)\]"#)
    static func applyingOffset(to text: String) -> String {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        guard let match = offset.matches(in: text, range: range).last,
              let milliseconds = Int64(source.substring(with: match.range(at: 1))), milliseconds != 0 else { return text }
        let result = NSMutableString(string: text)
        for match in timestamps.matches(in: text, range: range).reversed() {
            guard let minutes = Double(source.substring(with: match.range(at: 1))),
                  let seconds = Double(source.substring(with: match.range(at: 2)).replacingOccurrences(of: ":", with: ".")) else { continue }
            let adjusted = max(0, minutes * 60 + seconds - Double(milliseconds) / 1000)
            guard adjusted.isFinite else { continue }
            let locale = Locale(identifier: "en_US_POSIX")
            let minute = String(format: "%.0f", locale: locale, floor(adjusted / 60))
            let renderedSeconds = String(format: "%.3f", locale: locale, adjusted.truncatingRemainder(dividingBy: 60))
            let stamp = "[" + minute + ":" + (renderedSeconds.count == 5 ? "0" + renderedSeconds : renderedSeconds) + "]"
            result.replaceCharacters(in: match.range, with: stamp)
        }
        return result as String
    }
    static func plainText(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?im)^\s*\[(?:ar|al|ti|by|offset|length|re|ve)\s*:[^\]]*\]\s*$"#,
                                  with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
