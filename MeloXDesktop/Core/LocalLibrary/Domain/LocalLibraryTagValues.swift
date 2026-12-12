import Foundation

nonisolated enum LocalLibraryTagValues {
    /// Accept a four-digit year, year-month, full date or ISO timestamp;
    /// never turn an arbitrary prefix of a malformed tag into a year.
    static func year(_ value: String) -> Int? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count >= 4, text.prefix(4).allSatisfy({ $0.isASCII && $0.isNumber }),
              let year = Int(text.prefix(4)), (1000...9999).contains(year) else { return nil }
        if text.count == 4 { return year }
        if text.count > 10 {
            let formatter = ISO8601DateFormatter()
            if formatter.date(from: text) == nil {
                formatter.formatOptions.insert(.withFractionalSeconds)
                guard formatter.date(from: text) != nil else { return nil }
            }
            return year
        }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts[0].count == 4,
              parts.dropFirst().allSatisfy({ $0.count == 2 && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        if parts.count == 3 {
            guard let day = Int(parts[2]) else { return nil }
            let calendar = Calendar(identifier: .gregorian)
            let components = DateComponents(year: year, month: month, day: day)
            guard let date = calendar.date(from: components), calendar.dateComponents([.year, .month, .day], from: date) == components else { return nil }
        }
        return year
    }
}
