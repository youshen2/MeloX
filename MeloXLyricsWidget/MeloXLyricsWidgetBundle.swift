import SwiftUI
import WidgetKit

@main
struct MeloXLyricsWidgetBundle: WidgetBundle {
    var body: some Widget {
        PlaybackWidget()
        LyricsLiveActivityWidget()
    }
}
