import SwiftUI

struct MusicSourceSearchResults: View {
    let packageID: String
    let query: String
    let player: PlayerStore
    @State private var songs: [Song] = []
    @State private var loading = false
    @State private var failure: String?

    var body: some View {
        List(songs) { song in
            Button {
                Task { await player.play(song, in: songs) }
            } label: {
                VStack(alignment: .leading) {
                    Text(song.name)
                    Text(song.artistText).font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
        }
        .overlay {
            if loading { ProgressView() }
            else if let failure {
                ContentUnavailableView("ui.search.failed", systemImage: "exclamationmark.magnifyingglass", description: Text(failure))
            } else if songs.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .task(id: [packageID, query]) {
            songs = []
            failure = nil
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            loading = !term.isEmpty
            guard loading else { return }
            do {
                try await Task.sleep(for: .milliseconds(300))
                let results = try await MusicSourceLibrary.shared.search(term, in: packageID)
                try Task.checkCancellation()
                songs = results
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            loading = false
        }
    }
}
