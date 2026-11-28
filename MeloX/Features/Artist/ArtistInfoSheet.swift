import SwiftUI

struct ArtistInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(NeteaseAPI.self) private var api

    let artist: Artist
    let headInfo: ArtistHeadInfo?

    @State private var introduction: ArtistIntroduction?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            List {
                headerSection
                briefSection

                if isLoading && introduction == nil {
                    Section {
                        ProgressView("ui.artist.info.loading")
                            .frame(maxWidth: .infinity)
                    }
                }

                if let sections = introduction?.introduction, !sections.isEmpty {
                    ForEach(sections) { section in
                        if !section.body.isEmpty {
                            Section {
                                Text(section.body)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            } header: {
                                if !section.title.isEmpty {
                                    Text(section.title)
                                        .font(.headline)
                                        .textCase(nil)
                                }
                            }
                        }
                    }
                } else if !isLoading, resolvedBriefDesc == nil {
                    Section {
                        Text("ui.artist.info.empty")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("ui.artist.info.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("ui.common.close")
                }
            }
            .task(id: artist.id) {
                await loadIntroduction()
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var headerSection: some View {
        Section {
            VStack(spacing: 10) {
                ArtworkImage(
                    url: headInfo?.avatarURL ?? artist.artworkURL,
                    cornerRadius: 1_000
                )
                .frame(width: 96, height: 96)

                Text(artist.name)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                let allAliases = artist.aliases.isEmpty
                    ? (headInfo?.aliases ?? [])
                    : artist.aliases
                if !allAliases.isEmpty {
                    Text(
                        L10n.joined(
                            allAliases,
                            separatorKey: "ui.common.artist_separator"
                        )
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                }

                if let statsLine {
                    Text(statsLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var briefSection: some View {
        if let brief = resolvedBriefDesc {
            Section {
                Text(brief)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } header: {
                Text("ui.artist.info.title")
                    .font(.headline)
                    .textCase(nil)
            }
        }
    }

    private var resolvedBriefDesc: String? {
        let candidates = [
            introduction?.briefDesc,
            headInfo?.briefDesc,
            artist.briefDesc,
        ]
        for candidate in candidates {
            if let value = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private var statsLine: String? {
        var items: [String] = []
        if let musicSize = headInfo?.musicSize ?? artist.musicSize, musicSize > 0 {
            items.append(L10n.format("ui.artist.songs_count", musicSize))
        }
        if let albumSize = headInfo?.albumSize ?? artist.albumSize, albumSize > 0 {
            items.append(L10n.format("ui.artist.albums_count", albumSize))
        }
        guard !items.isEmpty else { return nil }
        return L10n.joined(items, separatorKey: "ui.common.metadata_separator")
    }

    private func loadIntroduction() async {
        isLoading = true
        defer { isLoading = false }
        if let loaded = try? await api.artistIntroduction(id: artist.id) {
            guard !Task.isCancelled else { return }
            introduction = loaded
        }
    }
}
