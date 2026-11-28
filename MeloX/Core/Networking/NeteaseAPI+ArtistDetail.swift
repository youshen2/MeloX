import Foundation

extension NeteaseAPI {
    func artistIntroduction(id: Int) async throws -> ArtistIntroduction {
        let path = "/api/artist/introduction"
        let data: [String: Any] = ["id": id]
        do {
            // Mirrors @neteaseapireborn/api/module/artist_desc.js.
            return try await client.weapi(path, data: data)
        } catch is CancellationError {
            throw CancellationError()
        } catch APIError.emptyResponse {
            return try await client.eapi(path, data: data)
        }
    }

    func artistHeadInfo(id: Int) async throws -> ArtistHeadInfo? {
        // Mirrors @neteaseapireborn/api/module/artist_detail.js.
        let response: ArtistHeadInfoResponse = try await client.eapi(
            "/api/artist/head/info/get",
            data: ["id": id]
        )
        try validate(responseCode: response.code, message: response.message)
        guard let payload = response.data?.artist else { return nil }
        return ArtistHeadInfo(
            id: payload.id ?? id,
            name: payload.name,
            coverURLString: payload.cover,
            avatarURLString: payload.avatar,
            briefDesc: payload.briefDesc,
            musicSize: payload.musicSize,
            albumSize: payload.albumSize,
            mvSize: payload.mvSize,
            aliases: payload.alias ?? [],
            identifyDescription: response.data?.identify?.imageDesc
        )
    }
}
