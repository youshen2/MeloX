import SwiftUI

struct SongWikiSheet: View {
    let song: Song

    @Namespace private var navigationNamespace

    var body: some View {
        NavigationStack {
            SongDetailView(song: song, showsDismissButton: true)
                .musicDestinations(in: navigationNamespace)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
