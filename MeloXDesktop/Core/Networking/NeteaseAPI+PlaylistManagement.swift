import Foundation

extension NeteaseAPI {
    func manipulatePlaylistTracks(ids: [Int], playlistID: Int, operation: String) async throws {
        func send(_ ids: [Int]) async throws -> APIStatusResponse {
            let data = try JSONEncoder().encode(ids.map(String.init))
            return try await client.eapi(
                "/api/v1/playlist/manipulate/tracks",
                data: [
                    "op": operation, "pid": playlistID,
                    "trackIds": String(decoding: data, as: UTF8.self), "imme": "true"
                ],
                authenticated: true
            )
        }

        var response = try await send(ids)
        if response.code == 512, ids.count == 1 {
            response = try await send(ids + ids)
        }
        try validate(responseCode: response.code, message: response.message)
    }

    func deletePlaylist(id: Int) async throws {
        // Mirrors @neteaseapireborn/api/module/playlist_delete.js.
        let response: APIStatusResponse = try await client.weapi(
            "/api/playlist/remove",
            data: ["ids": "[\(id)]"]
        )
        try validate(responseCode: response.code, message: response.message)
    }

    func createPlaylist(name: String, isPrivate: Bool) async throws -> Playlist {
        // Mirrors @neteaseapireborn/api/module/playlist_create.js.
        let response: PlaylistCreationResponse = try await client.weapi(
            "/api/playlist/create",
            data: ["name": name, "privacy": isPrivate ? "10" : "0", "type": "NORMAL"]
        )
        try validate(responseCode: response.code, message: response.message)
        guard let playlist = response.playlist, playlist.id > 0 else {
            throw APIError.invalidResponse
        }
        return playlist
    }
}

private struct PlaylistCreationResponse: Decodable {
    let code: Int
    let playlist: Playlist?
    let message: String?
}
