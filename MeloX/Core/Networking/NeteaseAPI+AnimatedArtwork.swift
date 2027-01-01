#if os(iOS)
import Foundation

extension NeteaseAPI {
    @available(iOS 26.0, *)
    func animatedArtworkVideoURL(for song: Song) async throws -> URL? {
        guard song.id > 0,
              song.musicSource == nil,
              !song.isPodcastProgram else { return nil }

        let response: DynamicArtworkResponse = try await client.dynamicArtwork(songID: song.id)
        guard response.code == 200 else {
            throw APIError.server(
                statusCode: response.code,
                message: "Dynamic artwork request failed"
            )
        }
        guard let source = response.data?.videoPlayUrl,
              !source.isEmpty,
              var components = URLComponents(string: source),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              components.host != nil else { return nil }
        components.scheme = "https"
        return components.url
    }
}

private nonisolated struct DynamicArtworkResponse: Decodable {
    let code: Int
    let data: DynamicArtwork?

    nonisolated struct DynamicArtwork: Decodable {
        let videoPlayUrl: String?
    }
}
#endif
