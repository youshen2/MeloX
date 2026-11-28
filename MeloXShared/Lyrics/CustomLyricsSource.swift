import Foundation

struct CustomLyricsSource: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = ""
    var template = ""

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && makeURL(values: [:]) != nil
    }

    func url(for song: LyricsSongMetadata) throws -> URL {
        guard let url = makeURL(values: ["id": String(song.id), "title": song.title, "artist": song.artist,
                                         "album": song.album, "duration": String(song.durationSeconds)]) else {
            throw URLError(.badURL)
        }
        return url
    }

    private func makeURL(values: [String: String]) -> URL? {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = URLComponents(string: template), base.scheme?.lowercased() == "https",
              let host = base.host, !host.isEmpty, !host.contains("{"), !host.contains("}"),
              base.user == nil, base.password == nil, base.fragment == nil else { return nil }
        var expanded = template
        for key in ["id", "title", "artist", "album", "duration"] {
            let value = (values[key] ?? "sample").addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            expanded = expanded.replacingOccurrences(of: "{\(key)}", with: value)
        }
        guard !expanded.contains("{"), !expanded.contains("}"), let url = URL(string: expanded),
              url.host == host else { return nil }
        return url
    }
}

struct CustomLyricsCatalog: Codable, Equatable {
    var sources: [CustomLyricsSource] = []
    var selectedID: UUID?
    var selected: CustomLyricsSource? { sources.first { $0.id == selectedID } ?? sources.first }
}
