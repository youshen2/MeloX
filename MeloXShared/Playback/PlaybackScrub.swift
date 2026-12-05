import SwiftUI

@MainActor
@Observable
final class PlaybackScrub {
    private var songID: Int?
    private(set) var preview: TimeInterval?

    func position(for player: PlayerStore) -> TimeInterval {
        if songID == player.currentSong?.id, let preview { return preview }
        return player.progress
    }

    func binding(
        for player: PlayerStore,
        maximum: TimeInterval,
        seeksOutsideDrag: Bool = true
    ) -> Binding<TimeInterval> {
        Binding(get: { min(max(self.position(for: player), 0), maximum) }, set: { value in
            if self.songID != nil {
                self.preview = value
            } else if seeksOutsideDrag {
                // Keyboard and accessibility adjustments can arrive outside a drag.
                player.seek(to: value)
            }
        })
    }

    func editing(_ active: Bool, player: PlayerStore) {
        if active {
            songID = player.currentSong?.id
            preview = nil
        } else {
            if let preview, songID == player.currentSong?.id { player.seek(to: preview) }
            cancel()
        }
    }

    func cancel() {
        songID = nil
        preview = nil
    }
}
