import SwiftUI

struct DesktopLibrarySelection: Identifiable {
    enum Scope { case songs, album, artist }
    let id = UUID()
    var scope: Scope
    var title: String
    var tracks: [LocalTrack]
    var ids: Set<UUID> { Set(tracks.map(\.id)) }
    var favoriteKeys: Set<LocalLibraryFavorite> {
        Set(tracks.map { track in
            switch scope {
            case .songs: LocalLibraryFavorite(kind: .song, key: track.id.uuidString)
            case .album: LocalLibraryFavorite(kind: .album, key: track.displayTrack.albumKey)
            case .artist: LocalLibraryFavorite(kind: .artist, key: track.displayTrack.artistKey)
            }
        })
    }
    var objectName: String {
        switch scope { case .songs: "歌曲"; case .album: "专辑"; case .artist: "歌手" }
    }
}

struct DesktopPlaylistDraft: Identifiable {
    var playlist: LocalPlaylist
    var id: UUID { playlist.id }
}

struct DesktopLocalPlaylistEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var playlist: LocalPlaylist
    let save: (LocalPlaylist) async -> Bool
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("本地歌单").font(.title2.bold())
            TextField("歌单名称", text: $playlist.name)
            Text("包含 \(playlist.trackIDs.count) 首歌曲").foregroundStyle(.secondary)
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("保存") {
                    saving = true
                    Task {
                        playlist.name = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        playlist.modifiedAt = Date()
                        if await save(playlist) { dismiss() }
                        saving = false
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(playlist.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 400).disabled(saving).interactiveDismissDisabled(saving)
    }
}

struct DesktopLibraryInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    let selection: DesktopLibrarySelection

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                LocalMusicArtworkView(url: selection.tracks.first?.displayTrack.artworkURL, circular: selection.scope == .artist)
                    .frame(width: 80, height: 80)
                VStack(alignment: .leading, spacing: 6) {
                    Text(selection.title).font(.title2.bold()).lineLimit(2)
                    Text("\(selection.tracks.count) 首歌曲 · \(Set(selection.tracks.map { $0.displayTrack.albumID }).count) 张专辑")
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let track = selection.tracks.first, selection.tracks.count == 1 {
                        LabeledContent("歌手", value: track.artist ?? "未知歌手")
                        LabeledContent("专辑艺术家", value: track.albumArtist ?? track.artist ?? "未知歌手")
                        LabeledContent("专辑", value: track.album ?? "未知专辑")
                        LabeledContent("年代", value: track.year.map(String.init) ?? "—")
                        LabeledContent("流派", value: track.genre ?? "—")
                        LabeledContent("格式", value: track.format)
                        LabeledContent("码率", value: track.bitrate.map { "\($0 / 1000) kbps" } ?? "—")
                        LabeledContent("采样率", value: track.sampleRate.map { "\($0) Hz" } ?? "—")
                        LabeledContent("位深", value: track.bitDepth.map { "\($0) bit" } ?? "—")
                    }
                    LabeledContent("文件大小", value: ByteCountFormatter.string(fromByteCount: selection.tracks.reduce(0) { $0 + $1.fileSize }, countStyle: .file))
                    Divider()
                    ForEach(selection.tracks) { track in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(track.title).font(.headline)
                            Text(track.fileURL.path).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.textSelection(.enabled)
            }
            HStack { Spacer(); Button("完成") { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 580, height: 510)
    }
}

struct DesktopLibraryRemovalSheet: View {
    @Environment(\.dismiss) private var dismiss
    let selection: DesktopLibrarySelection
    let protectedPlaybackID: Int?
    let remove: (Bool) async -> Bool
    @State private var trashFiles = false
    @State private var saving = false
    private var containsCurrent: Bool { selection.tracks.contains { Int($0.playbackID) == protectedPlaybackID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("从曲库移除").font(.title2.bold())
            Text("\(selection.title) · \(selection.tracks.count) 首歌曲 · \(Set(selection.tracks.map { $0.displayTrack.albumID }).count) 张专辑")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(selection.tracks) { track in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                            Text(track.fileURL.path).font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.frame(height: selection.scope == .artist ? 220 : 150)
            Picker("移除方式", selection: $trashFiles) {
                Text("仅从曲库移除，保留文件").tag(false)
                Text("将音频文件移到系统废纸篓").tag(true).disabled(containsCurrent)
            }.pickerStyle(.radioGroup)
            Text(containsCurrent ? "选中包含当前播放文件。切换曲目后可将其移到废纸篓。" :
                    "移除会同步取消本地歌单中的引用；保留文件的曲目可在“已移除曲目”中恢复。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                Button(trashFiles ? "移到废纸篓（\(selection.tracks.count) 首）" : "仅从曲库移除（\(selection.tracks.count) 首）", role: .destructive) {
                    saving = true
                    Task { if await remove(trashFiles) { dismiss() }; saving = false }
                }.disabled(containsCurrent && trashFiles)
            }
        }.padding(24).frame(width: 600).disabled(saving).interactiveDismissDisabled(saving)
    }
}

struct DesktopRemovedTracksSheet: View {
    @Environment(\.dismiss) private var dismiss
    let removals: [LocalLibraryRemoval]
    let restore: (Set<UUID>) async -> Void
    @State private var selection = Set<UUID>()
    @State private var saving = false
    private var restorable: Set<UUID> { Set(removals.filter { $0.trashURL == nil && selection.contains($0.id) }.map(\.id)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("已移除曲目").font(.title2.bold())
            List(removals, selection: $selection) { removal in
                VStack(alignment: .leading, spacing: 3) {
                    Text(removal.track.title)
                    Text(removal.trashURL == nil ? "保留原文件" : "已移到系统废纸篓，请在 Finder 中恢复文件")
                        .font(.caption).foregroundStyle(.secondary)
                }.tag(removal.id)
            }
            HStack {
                Button("恢复所选 \(restorable.count) 首") {
                    saving = true
                    Task { await restore(restorable); selection = []; saving = false }
                }.disabled(restorable.isEmpty || saving)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 600, height: 420)
    }
}
