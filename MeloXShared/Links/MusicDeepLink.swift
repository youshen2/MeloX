import Foundation

struct MusicDeepLink: Equatable {
    enum Resource: String {
        case song, playlist, album, artist
    }

    let resource: Resource
    let id: Int

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "melox",
              let resource = Resource(rawValue: url.host?.lowercased() ?? ""),
              url.pathComponents.count == 2,
              let id = Int(url.lastPathComponent), id > 0 else { return nil }
        self.resource = resource
        self.id = id
    }
}
