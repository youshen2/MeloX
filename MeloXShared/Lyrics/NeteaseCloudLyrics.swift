import Foundation

private struct CloudLyricResponse: Decodable {
    let lrc: String?
}

extension NeteaseAPI {
    // Unmatched uploads expose their embedded LRC as a string, not a lyric object.
    func cloudLyrics(songID: Int, userID: Int?) async throws -> ResolvedLyrics? {
        let owner: Int
        if let userID { owner = userID }
        else { owner = try await accountProfile().id }
        let response: CloudLyricResponse = try await client.eapi(
            "/api/cloud/lyric/get",
            data: ["songId": songID, "userId": owner, "lv": "-1", "kv": "-1"],
            authenticated: true
        )
        guard let text = response.lrc, !text.isEmpty else { return nil }
        let parsed = try LocalLyricsDocument(embedded: text).resolve()
        return ResolvedLyrics(
            source: .netease,
            quality: parsed.lines.isEmpty ? .fallback : .neteaseLineSynchronized,
            lines: parsed.lines, isPureMusic: false, plainText: parsed.plainText
        )
    }
}
