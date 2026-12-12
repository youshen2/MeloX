import Foundation

nonisolated struct SmartPlaylistRule: Codable, Equatable, Identifiable, Sendable {
    enum Field: String, Codable, CaseIterable, Sendable {
        case genre, year, format, rating, playCount, dateAdded, lastPlayedAt
        var label: String {
            switch self {
            case .genre: "流派"
            case .year: "年份"
            case .format: "格式"
            case .rating: "评分"
            case .playCount: "播放次数"
            case .dateAdded: "添加时间"
            case .lastPlayedAt: "最近播放"
            }
        }
    }
    enum Operation: String, Codable, CaseIterable, Sendable {
        case equals, contains, atLeast, atMost, between, withinDays, olderThanDays, unknown
        var label: String {
            switch self {
            case .equals: "等于"
            case .contains: "包含"
            case .atLeast: "至少"
            case .atMost: "至多"
            case .between: "范围"
            case .withinDays: "最近天数"
            case .olderThanDays: "早于天数"
            case .unknown: "未填写／从未播放"
            }
        }
    }
    var id = UUID()
    var field: Field = .format
    var operation: Operation = .equals
    var text = "FLAC"
    var number = 0
    var upperBound = 5

    static func operations(for field: Field) -> [Operation] {
        switch field {
        case .genre, .format: [.equals, .contains, .unknown]
        case .year: [.equals, .atLeast, .atMost, .between, .unknown]
        case .rating, .playCount: [.equals, .atLeast, .atMost, .between]
        case .dateAdded: [.withinDays, .olderThanDays]
        case .lastPlayedAt: [.withinDays, .olderThanDays, .unknown]
        }
    }
    var isValid: Bool {
        guard Self.operations(for: field).contains(operation) else { return false }
        if operation == .unknown { return true }
        if field == .genre || field == .format { return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard number >= 0, operation != .between || upperBound >= number else { return false }
        if field == .rating { return number <= 5 && (operation != .between || upperBound <= 5) }
        return true
    }
    func matches(_ track: LocalTrack, now: Date) -> Bool {
        guard isValid else { return false }
        switch field {
        case .genre: return matchesText(track.genre)
        case .format: return matchesText(track.format)
        case .year: return matchesNumber(track.year)
        case .rating: return matchesNumber(track.rating)
        case .playCount: return matchesNumber(track.playCount)
        case .dateAdded: return matchesDate(track.dateAdded, now: now)
        case .lastPlayedAt: return matchesDate(track.lastPlayedAt, now: now)
        }
    }
    private func matchesText(_ value: String?) -> Bool {
        let value = value.map(LocalLibraryBrowse.normalized).flatMap { $0.isEmpty ? nil : $0 }
        if operation == .unknown { return value == nil }
        guard let value else { return false }
        let expected = LocalLibraryBrowse.normalized(text)
        return operation == .contains ? value.contains(expected) : value == expected
    }
    private func matchesNumber(_ value: Int?) -> Bool {
        if operation == .unknown { return value == nil }
        guard let value else { return false }
        switch operation {
        case .equals: return value == number
        case .atLeast: return value >= number
        case .atMost: return value <= number
        case .between: return (number...upperBound).contains(value)
        default: return false
        }
    }
    private func matchesDate(_ value: Date?, now: Date) -> Bool {
        if operation == .unknown { return value == nil }
        guard let value else { return false }
        let boundary = now.addingTimeInterval(-Double(number) * 86_400)
        return operation == .withinDays ? (boundary...now).contains(value) : value < boundary
    }
}

nonisolated struct LocalSmartPlaylist: Codable, Identifiable, Equatable, Sendable {
    enum Match: String, Codable, CaseIterable, Sendable { case all, any }
    var id = UUID()
    var name = "新建智能播放列表"
    var match: Match = .all
    var rules = [SmartPlaylistRule()]
    var version = 1
    var modifiedAt = Date()
    var isValid: Bool { version == 1 && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !rules.isEmpty && rules.allSatisfy(\.isValid) }
    func matches(_ track: LocalTrack, now: Date) -> Bool {
        guard isValid else { return false }
        return match == .all ? rules.allSatisfy { $0.matches(track, now: now) } : rules.contains { $0.matches(track, now: now) }
    }
}
