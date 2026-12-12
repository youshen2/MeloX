import Foundation

extension NeteaseAPI {
    func recordRecentPlayback(songID: Int, sourceID: Int) async throws {
        let logs = try playbackLog("startplay", [
            "id": String(songID), "type": "song",
            "mainsite": "1", "mainsiteWeb": "1", "content": "id=\(sourceID)"
        ])
        let response: APIStatusResponse = try await client.eapi(
            "/api/feedback/weblog",
            data: ["logs": logs],
            authenticated: true,
            domain: "https://clientlog.music.163.com",
            cookieOS: "osx"
        )
        try validate(responseCode: response.code, message: response.message)
    }

    // The duration event follows @neteaseapireborn/api/module/scrobble.js.
    func recordPlaybackDuration(songID: Int, sourceID: Int, time: Int) async throws {
        guard time > 0 else { return }
        let logs = try playbackLog("play", [
            "download": 0, "end": "playend", "id": songID,
            "sourceId": sourceID, "time": time, "type": "song",
            "wifi": 0, "source": "list", "mainsite": 1, "content": ""
        ])
        let response: APIStatusResponse = try await client.weapi(
            "/api/feedback/weblog", data: ["logs": logs], retryEmptyResponse: false
        )
        try validate(responseCode: response.code, message: response.message)
    }

    private func playbackLog(_ action: String, _ fields: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: [["action": action, "json": fields]])
        return String(decoding: data, as: UTF8.self)
    }
}
