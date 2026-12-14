import Foundation

struct PlaybackSource: Equatable, Sendable {
    let cacheKey: String?
    let url: URL
    let headers: [String: String]
    let bitrate: Int?
    let format: String?
    let folderAccess: LocalMusicFolderAccess?
    let quality: MusicQuality?

    nonisolated init(
        url: URL,
        bitrate: Int?,
        format: String?,
        quality: MusicQuality? = nil,
        cacheKey: String? = nil,
        headers: [String: String] = [:],
        folderAccess: LocalMusicFolderAccess? = nil
    ) {
        self.folderAccess = folderAccess
        self.headers = headers
        self.cacheKey = cacheKey
        self.url = url
        self.bitrate = bitrate
        self.format = format
        self.quality = quality
    }

    var preferredForwardBufferDuration: TimeInterval {
        guard !url.isFileURL else { return 0 }
        if quality?.prefersExtendedBuffering == true
            || (bitrate ?? 0) >= 1_000_000 {
            return 16
        }
        return 8
    }
}
