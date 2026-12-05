import Foundation

@MainActor
final class PlayerStore {
    struct Track { let id: Int }
    var currentSong: Track? = Track(id: 1)
    var progress: TimeInterval = 73
    var seeks: [TimeInterval] = []

    func seek(to seconds: TimeInterval) {
        seeks.append(seconds)
        progress = seconds
    }
}

@main
struct TabletMiniPlayerScrubChecks {
    @MainActor static func main() {
        let player = PlayerStore()
        let scrub = PlaybackScrub()
        let slider = scrub.binding(for: player, maximum: 240, seeksOutsideDrag: false)

        // A slider can write its initial value or finish editing as its layout is replaced.
        slider.wrappedValue = 0
        scrub.editing(false, player: player)
        precondition(slider.wrappedValue == 73 && player.seeks.isEmpty)

        scrub.editing(true, player: player)
        slider.wrappedValue = 120
        precondition(slider.wrappedValue == 120 && player.progress == 73)
        scrub.cancel()
        slider.wrappedValue = 0
        scrub.editing(false, player: player)
        precondition(slider.wrappedValue == 73 && player.seeks.isEmpty)

        // An intentional drag to the start is still a valid seek.
        scrub.editing(true, player: player)
        slider.wrappedValue = 12
        slider.wrappedValue = 0
        scrub.editing(false, player: player)
        precondition(player.seeks == [0])
        print("Tablet mini player scrub checks passed")
    }
}
