import Foundation

extension NeteaseAPI {
    func userPlaylistPage(userID: Int, limit: Int, offset: Int) async throws -> UserPlaylistsResponse {
        let page: UserPlaylistsResponse = try await client.eapi(
            "/api/user/playlist",
            data: ["uid": userID, "limit": limit, "offset": offset, "includeVideo": true],
            authenticated: true
        )
        try validate(responseCode: page.code)
        return page
    }

    func allUserPlaylists(userID: Int) async throws -> [Playlist] {
        var playlists: [Playlist] = []
        var ids: Set<Int> = []
        let limit = 2_000
        while true {
            try Task.checkCancellation()
            let page = try await userPlaylistPage(userID: userID, limit: limit, offset: playlists.count)
            for playlist in page.playlist {
                guard ids.insert(playlist.id).inserted else { throw PlaylistOrderError.changed }
                playlists.append(playlist)
            }
            guard page.more ?? (page.playlist.count == limit) else { return playlists }
            guard !page.playlist.isEmpty else { throw APIError.invalidResponse }
        }
    }

    func updatePlaylistOrder(ids: [Int], stillNeedsUpdate: () async throws -> Bool) async throws {
        // playlist_order_update.js takes the ordered IDs as a JSON array string.
        let path = "/api/playlist/order/update"
        let data = ["ids": try orderJSON(ids)]
        let response: APIStatusResponse
        do {
            response = try await client.weapi(path, data: data, retryEmptyResponse: false)
        } catch APIError.emptyResponse {
            // The write may already have succeeded even when WEAPI returned no body.
            guard try await stillNeedsUpdate() else { return }
            response = try await client.eapi(path, data: data, authenticated: true)
        }
        try validate(responseCode: response.code, message: response.message)
    }

    func updateTrackOrder(playlistID: Int, ids: [Int]) async throws {
        // song_order_update.js uses the unversioned manipulate route with op=update.
        let response: APIStatusResponse = try await client.eapi(
            "/api/playlist/manipulate/tracks",
            data: ["pid": playlistID, "trackIds": try orderJSON(ids), "op": "update"],
            authenticated: true
        )
        try validate(responseCode: response.code, message: response.message)
    }

    private func orderJSON(_ ids: [Int]) throws -> String {
        String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
    }
}
