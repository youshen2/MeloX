#if os(iOS)
import Foundation
import OSLog

extension NeteaseAPI {
    @available(iOS 26.0, *)
    func animatedArtworkVideoURL(for song: Song) async throws -> URL? {
        guard song.id > 0,
              song.musicSource == nil,
              !song.isPodcastProgram else {
            await AnimatedArtworkDiagnostics.shared.record("Song \(song.id): dynamic lookup skipped; externalSource=\(song.musicSource != nil), podcast=\(song.isPodcastProgram)")
            return nil
        }

        let response: DynamicArtworkResponse = try await client.dynamicArtwork(songID: song.id)
        await AnimatedArtworkDiagnostics.shared.record("Song \(song.id): API code=\(response.code), videoAvailable=\(response.data?.videoPlayUrl?.isEmpty == false)")
        guard response.code == 200 else {
            throw APIError.server(
                statusCode: response.code,
                message: response.message ?? response.msg ?? "Dynamic artwork request failed"
            )
        }
        let logger = Logger(subsystem: "moye.MeloX", category: "AnimatedArtwork")
        logger.notice("Dynamic artwork response for song \(song.id, privacy: .public): video available = \(response.data?.videoPlayUrl?.isEmpty == false, privacy: .public)")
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
    let message: String?
    let msg: String?
    let data: DynamicArtwork?

    nonisolated struct DynamicArtwork: Decodable {
        let videoPlayUrl: String?
    }
}
#endif
