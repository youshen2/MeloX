import SwiftUI

struct AddToPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NeteaseAPI.self) private var api
    @Environment(LibraryStore.self) private var library

    let song: Song

    @State private var showsCreation = false
    @State private var addingToPlaylistID: Playlist.ID?
    @State private var errorMessage: String?
    @State private var membership: [Playlist.ID: Bool] = [:]
    @State private var refreshID = UUID()
    @State private var showsAlreadyAdded = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("ui.playlists.add_to")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("ui.playlists.create.title", systemImage: "plus") { showsCreation = true }
                            .disabled(!library.isLoggedIn || addingToPlaylistID != nil)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("ui.common.cancel") {
                            dismiss()
                        }
                    }
                }
        }
        .sheet(isPresented: $showsCreation) {
            PlaylistCreationSheet { name, isPrivate in
                try await library.createPlaylist(name: name, isPrivate: isPrivate)
            }
            .presentationDetents([.medium])
        }
        .interactiveDismissDisabled(addingToPlaylistID != nil)
        .onChange(of: library.profile?.id) { _, _ in
            resetMembership()
        }
        .alert("ui.playlists.already_added_message", isPresented: $showsAlreadyAdded) {
            Button("ui.common.ok", role: .cancel) {}
        }
        .alert(
            "ui.playlists.add_failed",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        errorMessage = nil
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
    }

    @ViewBuilder
    private var content: some View {
        if !library.isLoggedIn {
            ContentUnavailableView(
                "ui.account.login_required",
                systemImage: "person.crop.circle.badge.exclamationmark",
                description: Text("ui.playlists.login_to_add")
            )
        } else if library.phase == .loading, library.ownedPlaylists.isEmpty {
            ProgressView("ui.playlists.loading")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if library.ownedPlaylists.isEmpty {
            ContentUnavailableView {
                Label("ui.playlists.none_available", systemImage: "music.note.list")
            } description: {
                Text(library.errorMessage ?? L10n.string("ui.playlists.create_first"))
            } actions: {
                Button("ui.common.reload") {
                    Task {
                        await library.refresh(force: true)
                    }
                }
            }
        } else {
            List(library.ownedPlaylists) { playlist in
                let added = isAdded(to: playlist)
                Button {
                    Task { await addSong(to: playlist) }
                } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(url: playlist.artworkURL, cornerRadius: 7)
                            .frame(width: 52, height: 52)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name)
                                .lineLimit(1)

                            Text(L10n.format("ui.common.song_count", playlist.trackCount))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if addingToPlaylistID == playlist.id {
                            ProgressView()
                        } else if added {
                            Text("ui.playlists.already_added")
                                .font(.subheadline)
                        }
                    }
                    .contentShape(.rect)
                    .opacity(added ? 0.5 : 1)
                }
                .buttonStyle(.plain)
                .disabled(addingToPlaylistID != nil)
                .task(id: refreshID) {
                    await loadMembership(in: playlist)
                }
                .accessibilityValue(added ? L10n.string("ui.playlists.already_added") : "")
                .accessibilityLabel(
                    L10n.format(
                        "ui.playlists.add_to_accessibility",
                        playlist.name,
                        playlist.trackCount
                    )
                )
            }
            .listStyle(.plain)
            .refreshable {
                await library.refresh(force: true)
                resetMembership()
            }
        }
    }

    private func resetMembership() {
        membership.removeAll()
        refreshID = UUID()
    }

    private func isAdded(to playlist: Playlist) -> Bool {
        if let known = membership[playlist.id] { return known }
        if playlist.id == library.likedPlaylistID, library.hasCurrentFavoriteStatus {
            return library.contains(song: song)
        }
        return playlist.containsTrack(song.id)
    }

    private func loadMembership(in playlist: Playlist) async {
        guard membership[playlist.id] == nil, playlist.trackCount > playlist.trackIDs.count,
              playlist.id != library.likedPlaylistID || !library.hasCurrentFavoriteStatus else { return }
        guard let contains = await fetchMembership(in: playlist), !Task.isCancelled else { return }
        // A duplicate response may have confirmed membership while this request was in flight.
        if membership[playlist.id] == nil { membership[playlist.id] = contains }
    }

    private func fetchMembership(in playlist: Playlist) async -> Bool? {
        // A zero track limit fetches the ID list without downloading song details.
        guard let detail = try? await api.playlist(id: playlist.id, trackLimit: 0),
              detail.trackCount == 0 || !detail.trackIDs.isEmpty else { return nil }
        return detail.containsTrack(song.id)
    }

    private func addSong(to playlist: Playlist) async {
        guard addingToPlaylistID == nil else { return }
        guard !isAdded(to: playlist) else {
            showsAlreadyAdded = true
            return
        }
        addingToPlaylistID = playlist.id
        defer { addingToPlaylistID = nil }

        do {
            try await library.add(song: song, to: playlist)
            dismiss()
        } catch PlaylistTrackError.alreadyAdded {
            membership[playlist.id] = true
            showsAlreadyAdded = true
        } catch let error as APIError {
            // A gateway failure can also return 502. Confirm before reporting a duplicate.
            if case .server(502, _) = error, await fetchMembership(in: playlist) == true {
                membership[playlist.id] = true
                showsAlreadyAdded = true
            } else {
                errorMessage = error.localizedDescription
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension Playlist {
    func containsTrack(_ id: Int) -> Bool {
        trackIDs.contains { $0.id == id } || tracks.contains { $0.id == id }
    }
}
