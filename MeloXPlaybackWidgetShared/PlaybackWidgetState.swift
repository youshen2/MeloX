import Foundation

nonisolated struct PlaybackWidgetState: Codable, Equatable, Sendable {
    var songID: Int?
    var title = ""
    var artist = ""
    var isPlaying = false
    var isLoading = false
    var isLiked = false
    var canLike = false
    var canPlayNext = false
    var errorMessage: String?
    var language = "system"
    var artworkData: Data?
    var backgroundRed = 0.22
    var backgroundGreen = 0.16
    var backgroundBlue = 0.19

    static let empty = Self()
    static let kind = "MeloXPlaybackWidget"
    static let nowPlayingURL = URL(string: "melox://now-playing")!

    static func isNowPlayingURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "melox"
            && url.host?.lowercased() == "now-playing"
            && (url.path.isEmpty || url.path == "/")
            && url.query == nil
    }
}
