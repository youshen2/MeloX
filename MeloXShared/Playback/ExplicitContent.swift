import SwiftUI

protocol MarkedMusicTitle {
    var name: String { get }
    var mark: Int? { get }
}

extension Song: MarkedMusicTitle {}
extension Album: MarkedMusicTitle {}

extension MarkedMusicTitle {
    var isExplicit: Bool { (mark ?? 0) & (1 << 20) != 0 }

    // String-only media cards and headers use the Unicode squared E.
    var markedName: String { isExplicit ? "🅴 " + name : name }

    var accessibleName: String {
        isExplicit ? name + " · " + L10n.string("ui.metadata.explicit") : name
    }

    var markedTitle: Text {
        guard isExplicit else { return Text(verbatim: name) }
        let badge = Image(systemName: "e.square.fill")
        return Text("\(badge) \(name)").accessibilityLabel(Text(verbatim: accessibleName))
    }
}

extension NeteaseAPI {
    // Album responses can omit mark. Keep the album's order, disc numbers and artwork.
    func albumTracksWithMarks(_ tracks: [Song]) async throws -> [Song] {
        let missing = tracks.filter { $0.mark == nil }.map(\.id)
        guard !missing.isEmpty else { return tracks }
        do {
            let details = try await songDetailsCollection(ids: missing)
            let marks = Dictionary(details.map { ($0.id, $0.mark) }, uniquingKeysWith: { first, _ in first })
            return tracks.map { song in
                var track = song
                if let mark = marks[song.id] { track.mark = mark }
                return track
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return tracks
        }
    }
}
