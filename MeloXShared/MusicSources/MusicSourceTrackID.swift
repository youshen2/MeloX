import CryptoKit
import Foundation

nonisolated struct MusicSourceTrackID: Codable, Hashable {
    let packageID: String
    let trackID: String

    var songID: Int {
        let digest = SHA256.hash(data: Data((packageID + "\u{0}" + trackID).utf8))
        let prefix = digest.prefix(7).reduce(0) { ($0 << 8) | Int($1) }
        return -1 - prefix
    }
}
