import SwiftUI

struct SongWikiView: View {
    let song: Song

    var body: some View {
        SongDetailView(song: song)
    }
}
