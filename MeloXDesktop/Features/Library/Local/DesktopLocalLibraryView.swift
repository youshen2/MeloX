import SwiftUI
import UniformTypeIdentifiers

struct DesktopLocalLibraryView: View {
    private enum Mode: String, CaseIterable { case artists = "歌手", albums = "专辑", songs = "歌曲" }
    private enum Layout: String { case wall, list }
    private typealias Column = DesktopLibraryColumn
    @Environment(DesktopAppModel.self) private var appModel
    @SwiftUI.State private var model = DesktopLibraryModel()
    @AppStorage("localLibrary.v2.mode") private var mode = Mode.artists.rawValue
    @AppStorage("localLibrary.v2.artists.layout") private var artistLayout = Layout.wall.rawValue
    @AppStorage("localLibrary.v2.albums.layout") private var albumLayout = Layout.wall.rawValue
    @AppStorage("localLibrary.v2.songs.layout") private var songLayout = Layout.wall.rawValue
    @AppStorage("localLibrary.v2.artists.ascending") private var artistsAscending = true
    @AppStorage("localLibrary.v2.albums.ascending") private var albumsAscending = true
    @AppStorage("localLibrary.v2.songs.ascending") private var songsAscending = true
    @AppStorage("localLibrary.v2.wallSize") private var savedWallSize = 2
    @AppStorage("localLibrary.v2.columnBrowser") private var showBrowser = true
    @AppStorage("localLibrary.v2.columns") private var savedColumns = "track,title,artist,album,duration,quality,rating,plays"
    @SwiftUI.State private var query = ""
    @SwiftUI.State private var columns = LocalLibraryColumnSelection()
    @SwiftUI.State private var selectedRows = Set<UUID>()
    @AppStorage("localLibrary.v3.source") private var librarySource = "all"
    @SwiftUI.State private var editingPlaylist: LocalSmartPlaylist?
    @SwiftUI.State private var playlistDraft: DesktopPlaylistDraft?
    @SwiftUI.State private var infoSelection: DesktopLibrarySelection?
    @SwiftUI.State private var removalSelection: DesktopLibrarySelection?
    @SwiftUI.State private var showingRemoved = false
    @SwiftUI.State private var artistSongs = false
    @SwiftUI.State private var usePlaylistOrder = true
    @SwiftUI.State private var songSorting = Column.title
    @SwiftUI.State private var detailSorting = Column.track
    @SwiftUI.State private var detailAscending = true
    @SwiftUI.State private var importingAudio = false
    @SwiftUI.State private var importingFolder = false
    @SwiftUI.State private var importingLyrics = false
    @SwiftUI.State private var lyricsID: Int?
    @SwiftUI.State private var albumID: Int?
    @SwiftUI.State private var artistID: Int?
    var nowPlayingID: Int?
    var initialAlbumID: Int?
    var initialArtistID: Int?
    let onImportLyrics: (URL, Int) async throws -> Void
    let onPlay: ([LocalMusicTrack], Int?) -> Void

    private var playlistID: UUID? { librarySource.split(separator: ":").last.flatMap { UUID(uuidString: String($0)) } }
    private var currentPlaylist: LocalSmartPlaylist? {
        librarySource.hasPrefix("smart:") ? model.snapshot.smartPlaylists.first { $0.id == playlistID } : nil
    }
    private var manualPlaylist: LocalPlaylist? {
        librarySource.hasPrefix("manual:") ? model.snapshot.userContent.playlists.first { $0.id == playlistID } : nil
    }
    private var sourceName: String {
        currentPlaylist?.name ?? manualPlaylist?.name ?? (librarySource == "favorites" ? "仅显示收藏" : "所有音乐")
    }
    @SwiftUI.State private var projection = DesktopLibraryProjection()
    @SwiftUI.State private var projectedQuery = ""
    private var rows: [LocalTrack] { projection.rows }
    private var orderedArtists: [LocalMusicArtist] { projection.artists }
    private var orderedAlbums: [LocalMusicAlbum] { projection.albums }
    private var projectionKey: DesktopLibraryProjection.Key {
        .init(revision: model.generation, now: model.now, source: librarySource, mode: mode, query: query,
              columns: columns, albumID: albumID, artistID: artistID, sorting: sorting, ascending: ascending,
              artistsAscending: artistsAscending, albumsAscending: albumsAscending, playlistOrder: usePlaylistOrder)
    }
    private var sorting: Column {
        get { albumID == nil ? songSorting : detailSorting }
        nonmutating set {
            if albumID == nil { songSorting = newValue } else { detailSorting = newValue }
        }
    }
    private var ascending: Bool {
        get { albumID == nil ? songsAscending : detailAscending }
        nonmutating set {
            if albumID == nil { songsAscending = newValue } else { detailAscending = newValue }
        }
    }
    private var visibleColumns: [Column] { Column.allCases.filter { $0 == .title || savedColumns.split(separator: ",").contains(Substring($0.rawValue)) } }
    private var collection: Mode {
        if albumID != nil || artistSongs || mode == Mode.songs.rawValue { return .songs }
        return mode == Mode.artists.rawValue && artistID == nil ? .artists : .albums
    }
    private var indexItems: [LocalLibraryAlphabetIndex.Item] {
        switch collection {
        case .artists: orderedArtists.map { .init(id: "artist:\($0.id)", title: $0.name) }
        case .albums: orderedAlbums.map { .init(id: "album:\($0.id)", title: $0.title) }
        case .songs: rows.map { .init(id: "track:\($0.id)", title: $0.title) }
        }
    }
    private var layout: Binding<String> {
        switch collection {
        case .artists: $artistLayout
        case .albums: $albumLayout
        case .songs: $songLayout
        }
    }
    private var showsList: Bool { layout.wrappedValue == Layout.list.rawValue }
    private var wallSize: Int { min(4, max(1, savedWallSize)) }
    private var wallTileWidth: CGFloat { [110, 150, 205, 280][wallSize - 1] }
    private var wallSizeSelection: Binding<Double> {
        Binding(get: { Double(wallSize) }, set: { savedWallSize = min(4, max(1, Int($0.rounded()))) })
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let reason = model.snapshot.readOnlyReason {
                HStack {
                    Label("只读恢复模式", systemImage: "exclamationmark.triangle")
                    Text("部分记录需要修复，原始数据库已保留。")
                    Spacer()
                    Button("查看详情") { model.error = reason }
                }.font(.callout).padding(.horizontal, 34).padding(.vertical, 10)
                Divider()
            }
            if showBrowser {
                HSplitView {
                    facet("年代", values: projection.decades, selection: $columns.decades)
                    facet("专辑艺术家", values: projection.albumArtists, selection: $columns.artists)
                    facet("专辑", values: projection.albumFacets, selection: $columns.albums)
                }.frame(height: 180)
                Divider()
            }
            if albumID != nil || artistID != nil {
                HStack {
                    Button { albumID = nil; artistID = nil; artistSongs = false } label: { Label("返回曲库", systemImage: "chevron.left") }
                    Text(rows.first.map { albumID != nil ? $0.displayTrack.albumName : $0.displayTrack.artistName } ?? "收藏").font(.headline)
                    Spacer()
                    Button("播放", systemImage: "play.fill") { play(rows) }
                }.padding(.horizontal, 34).padding(.vertical, 16)
            }
            if model.loadState == .loading {
                ProgressView("正在打开本地音乐库…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.loadState == .failed {
                ContentUnavailableView {
                    Label("音乐库未能打开", systemImage: "exclamationmark.triangle")
                } description: { Text(model.loadFailure ?? "请重试。") }
                actions: {
                    Button("重试") { Task { await model.load() } }
                    Button("重新授权音乐文件夹") { importingFolder = true }
                }
            } else if model.snapshot.tracks.isEmpty && !model.busy {
                ContentUnavailableView {
                    Label("建立你的音乐仓库", systemImage: "square.grid.2x2")
                } description: { Text("添加音乐文件夹，按专辑、歌手和标签浏览收藏。") }
                actions: { Button("添加音乐文件夹") { importingFolder = true } }
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if showsList {
                if collection == .songs { trackList } else { collectionList }
            } else { wall }
            Divider()
            HStack(spacing: 10) {
                if model.busy {
                    ProgressView().controlSize(.small)
                    Text(model.activity)
                    if model.isScanning { Button("取消") { model.cancelScan() }.buttonStyle(.plain) }
                } else {
                    Text("\(rows.count) 首歌曲 · \(projection.albums.count) 张专辑")
                    let unavailable = rows.filter { !$0.metadata.isPlayable || $0.availability != .available }.count
                    if unavailable > 0 { Text("\(unavailable) 首暂不可播放") }
                    if !model.snapshot.issues.isEmpty {
                        Button("\(model.snapshot.issues.count) 项扫描问题") {
                            model.error = model.snapshot.issues.map { "\(URL(fileURLWithPath: $0.path).lastPathComponent)：\($0.message)" }.joined(separator: "\n")
                        }.buttonStyle(.plain)
                    }
                }
                Spacer()
                if let issue = model.statisticsIssue { Button("统计待保存", systemImage: "exclamationmark.circle") { model.error = issue }.buttonStyle(.plain) }
                if let notice = model.notice { Text(notice).lineLimit(1).foregroundStyle(.tint) }
                Text(collection == .songs ? "双击歌曲播放" : "点击打开，右键播放").foregroundStyle(.tertiary)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 34).frame(height: 36)
        }
    }
    var body: some View {
        content.background(.background).navigationTitle("本地音乐")
        .searchable(text: $query, placement: .toolbar, prompt: "歌曲、专辑、艺人、流派或格式")
        .toolbar {
            if !appModel.ui.isNowPlayingPresented {
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.flexible)
                    ToolbarItemGroup { libraryImportActions }
                    ToolbarSpacer(.fixed)
                    ToolbarItem {
                        HStack(spacing: 12) { libraryPlaylistControls }
                            .padding(.horizontal, 8).font(.system(size: 17))
                            .buttonStyle(.borderless).menuStyle(.borderlessButton).fixedSize()
                    }
                    ToolbarSpacer(.fixed)
                    ToolbarItem {
                        HStack(spacing: 12) { libraryDisplayControls }
                            .padding(.horizontal, 8).font(.system(size: 17))
                            .buttonStyle(.borderless).menuStyle(.borderlessButton).fixedSize()
                    }
                } else {
                    ToolbarItemGroup {
                        Spacer()
                        libraryImportActions
                        libraryPlaylistControls
                        libraryDisplayControls
                    }
                }
            }
        }
        .task {
            albumID = initialAlbumID; artistID = initialArtistID
            if initialAlbumID != nil { sorting = .track; ascending = true }
            await model.load()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                await model.reload()
            }
        }
        .task(id: projectionKey) {
            let key = projectionKey
            if key.query != projectedQuery {
                do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
            }
            let snapshot = model.snapshot
            let worker = Task.detached(priority: .userInitiated) { DesktopLibraryProjection.make(snapshot: snapshot, key: key) }
            let value = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled else { return }
            projection = value; projectedQuery = key.query
            columns = value.columns
            selectedRows.formIntersection(Set(value.rows.map(\.id)))
        }
        .onChange(of: librarySource) {
            albumID = nil; artistID = nil; artistSongs = false; usePlaylistOrder = true
            if manualPlaylist != nil { mode = Mode.songs.rawValue }
        }
        .fileImporter(isPresented: $importingAudio, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            Task {
                do { await model.importAudio(try result.get()) }
                catch { model.error = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $importingFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            Task {
                do { if let url = try result.get().first { await model.addFolder(url) } }
                catch { model.error = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $importingLyrics, allowedContentTypes: LocalLyricsDocument.contentTypes, allowsMultipleSelection: false) { result in
            Task {
                do { if let id = lyricsID, let url = try result.get().first { try await onImportLyrics(url, id) } }
                catch { model.error = error.localizedDescription }
            }
        }
        .sheet(item: $editingPlaylist) { playlist in
            SmartPlaylistEditor(draft: playlist) { updated in Task { if await model.save(updated) { librarySource = "smart:\(updated.id)" } } }
        }
        .sheet(item: $playlistDraft) { draft in
            DesktopLocalPlaylistEditor(playlist: draft.playlist) { await model.saveManual($0) }
        }
        .sheet(item: $infoSelection) { DesktopLibraryInfoSheet(selection: $0) }
        .sheet(item: $removalSelection) { selection in
            DesktopLibraryRemovalSheet(selection: selection, protectedPlaybackID: appModel.player.currentSong?.id) { trash in
                if trash, selection.tracks.contains(where: { Int($0.playbackID) == appModel.player.currentSong?.id }) {
                    model.error = "选中包含当前播放文件，请先切换曲目，或仅从曲库移除。"; return false
                }
                return await model.remove(selection, trash: trash)
            }
        }
        .sheet(isPresented: $showingRemoved) {
            DesktopRemovedTracksSheet(removals: model.snapshot.userContent.removals) { await model.restore($0) }
        }
        .task(id: model.notice) {
            guard model.notice != nil else { return }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            model.notice = nil
        }
        .alert("操作未完成", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("好") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }

    private var sortAscending: Bool {
        switch collection {
        case .artists: artistsAscending
        case .albums: albumsAscending
        case .songs: ascending
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom, spacing: 24) {
                Text("本地音乐库").font(.system(size: 32, weight: .bold))
                Spacer(minLength: 0)
                Picker("浏览", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                .onChange(of: mode) { albumID = nil; artistID = nil; artistSongs = false }
                Button("切换排序方向", systemImage: sortAscending ? "arrow.up" : "arrow.down") {
                    switch collection {
                    case .artists: artistsAscending.toggle()
                    case .albums: albumsAscending.toggle()
                    case .songs: ascending.toggle()
                    }
                }.labelStyle(.iconOnly).help("切换排序方向")
            }
            if columns != LocalLibraryColumnSelection() {
                HStack {
                    Text("筛选：\(columns.decades.count) 项年代 · \(columns.artists.count) 项专辑艺术家 · \(columns.albums.count) 项专辑")
                    Spacer()
                    Button("清除筛选") { columns = LocalLibraryColumnSelection() }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 34).padding(.top, 28).padding(.bottom, 20)
    }
    private var libraryImportActions: some View {
        Group {
            Button("刷新曲库", systemImage: "arrow.clockwise") { model.scan() }
                .help("增量扫描音乐文件夹").disabled(model.busy)
            Menu("ui.local_music.add", systemImage: "plus") {
                Button("ui.local_music.scan", systemImage: "folder") { importingFolder = true }
                Button("ui.local_music.import", systemImage: "music.note") { importingAudio = true }
            }.disabled(model.busy)
        }.labelStyle(.iconOnly).foregroundStyle(.primary).tint(.primary)
    }
    private var libraryPlaylistControls: some View {
        Group {
            playlistMenu
            Menu {
                Picker("播放列表", selection: $librarySource) {
                    Text("所有音乐").tag("all")
                    Text("仅显示收藏").tag("favorites")
                    if !model.snapshot.userContent.playlists.isEmpty {
                        Section("本地歌单") {
                            ForEach(model.snapshot.userContent.playlists) { Text($0.name).tag("manual:\($0.id)") }
                        }
                    }
                    if !model.snapshot.smartPlaylists.isEmpty {
                        Section("智能歌单") {
                            ForEach(model.snapshot.smartPlaylists) { Text($0.name).tag("smart:\($0.id)") }
                        }
                    }
                }.pickerStyle(.inline)
            } label: { Label("切换播放列表", systemImage: "music.note.list") }
                .help("切换播放列表：\(sourceName)")
                .accessibilityValue(sourceName)
        }.labelStyle(.iconOnly).foregroundStyle(.primary).tint(.primary)
    }
    private var libraryDisplayControls: some View {
        Group {
            Button {
                layout.wrappedValue = showsList ? Layout.wall.rawValue : Layout.list.rawValue
            } label: {
                Label {
                    Text("切换显示方式")
                } icon: {
                    if showsList {
                        Image(systemName: "list.bullet")
                    } else {
                        Image(systemName: "square.grid.2x2")
                    }
                }
            }.accessibilityValue(showsList ? "列表" : "照片墙")
                .help(showsList ? "当前为列表，点击切换为照片墙" : "当前为照片墙，点击切换为列表")
            Toggle(isOn: $showBrowser) {
                Label("多栏浏览器", systemImage: "rectangle.split.3x1")
            }.toggleStyle(.button).help("显示或隐藏多栏浏览器").accessibilityLabel("多栏浏览器")
            columnsMenu.disabled(collection != .songs || !showsList)
        }.labelStyle(.iconOnly).foregroundStyle(.primary).tint(.primary)
    }
    private var playlistMenu: some View {
        Menu {
            Button("新建本地歌单…") { playlistDraft = .init(playlist: LocalPlaylist(name: "新建歌单")) }
            Button("新建智能播放列表…") { editingPlaylist = LocalSmartPlaylist() }
            if let manualPlaylist {
                Divider()
                Button("重命名本地歌单…") { playlistDraft = .init(playlist: manualPlaylist) }
                Button("删除本地歌单", role: .destructive) {
                    Task { await model.deleteManual(manualPlaylist.id); librarySource = "all" }
                }
            }
            if let currentPlaylist {
                Button("编辑智能播放列表…") { editingPlaylist = currentPlaylist }
                Button("删除智能播放列表", role: .destructive) {
                    Task { await model.deletePlaylist(currentPlaylist.id); librarySource = "all" }
                }
            }
            Divider()
            Button("已移除曲目…") { showingRemoved = true }
        } label: { Label("新建智能播放列表", systemImage: "sparkles") }
            .help("新建智能播放列表")
    }
    private var columnsMenu: some View {
        Menu {
            ForEach(Column.allCases.filter { $0 != .title }, id: \.self) { column in
                Toggle(column.label, isOn: Binding(get: { visibleColumns.contains(column) }, set: { visible in
                    var saved = Set(savedColumns.split(separator: ",").map(String.init))
                    if visible { saved.insert(column.rawValue) } else { saved.remove(column.rawValue) }
                    savedColumns = saved.sorted().joined(separator: ",")
                }))
            }
        } label: { Label("自定义歌曲列", systemImage: "list.bullet.rectangle") }.help("自定义歌曲列")
    }
    private func facet(_ title: String, values: [LocalLibraryFacet], selection: Binding<Set<String>>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption.weight(.semibold))
                Spacer()
                Button("全部") { selection.wrappedValue = [] }.buttonStyle(.plain).foregroundStyle(.tint)
            }.padding(.horizontal, 12).padding(.top, 8)
            List(values, selection: selection) { value in
                HStack { Text(value.label).lineLimit(1); Spacer(); Text(String(value.count)).foregroundStyle(.tertiary) }
                    .font(.caption).tag(value.id)
            }.listStyle(.plain)
        }.frame(minWidth: 150)
    }
    private var wall: some View {
        DesktopLibraryIndexedContent(items: indexItems, bottomInset: 64) {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wallTileWidth, maximum: wallTileWidth + 40), spacing: 24)], alignment: .leading, spacing: 25) {
                if collection == .artists {
                    ForEach(orderedArtists) { artist in
                        VStack(alignment: .leading, spacing: 8) {
                            Button { artistID = artist.id } label: {
                                LocalMusicArtworkView(url: artist.artworkURL, circular: true)
                            }.buttonStyle(.plain)
                            Text(artist.name).font(.headline).lineLimit(1)
                            Text("\(artist.albumCount) 张专辑 · \(artist.playbackIDs.count) 首").font(.caption).foregroundStyle(.secondary)
                        }.contextMenu { itemActions(artistSelection(artist)) }
                            .id("artist:\(artist.id)")
                    }
                } else if collection == .albums {
                    ForEach(orderedAlbums) { album in
                        VStack(alignment: .leading, spacing: 7) {
                            Button { albumID = album.id; sorting = .track; ascending = true } label: { LocalMusicArtworkView(url: album.artworkURL) }.buttonStyle(.plain)
                            Text(album.title).font(.headline).lineLimit(1)
                            Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Text("\(album.playbackIDs.count) 首").font(.caption2).foregroundStyle(.tertiary)
                        }.contextMenu { itemActions(albumSelection(album)) }
                            .id("album:\(album.id)")
                    }
                } else {
                    ForEach(rows) { track in songCard(track).id("track:\(track.id)") }
                }
            }.padding(.horizontal, 34).padding(.vertical, 24).padding(.bottom, 60)
        }
        .overlay(alignment: .bottomTrailing) { wallSizeControl.padding(16) }
        }
    }
    private var wallSizeControl: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.grid.3x3").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityHidden(true)
            Slider(value: wallSizeSelection, in: 1...4, step: 1) {
                Text("照片墙大小")
            }.labelsHidden().controlSize(.small).frame(width: 116)
                .accessibilityValue("第 \(wallSize) 档，共 4 档")
                .help("分四档调节照片墙大小")
            Image(systemName: "square.grid.2x2").font(.system(size: 14)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("\(wallSize)/4").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 24)
        }.padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.1), radius: 10, y: 3)
    }
    private var collectionList: some View {
        DesktopLibraryIndexedContent(items: indexItems) {
        List {
            if collection == .artists {
                ForEach(orderedArtists) { artist in
                    Button { artistID = artist.id } label: {
                        HStack(spacing: 14) {
                            LocalMusicArtworkView(url: artist.artworkURL, circular: true).frame(width: 52, height: 52)
                            Text(artist.name).font(.headline).lineLimit(1)
                            Spacer()
                            Text("\(artist.albumCount) 张专辑 · \(artist.playbackIDs.count) 首").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.padding(.vertical, 5).contentShape(.rect)
                    }.buttonStyle(.plain)
                        .contextMenu { itemActions(artistSelection(artist)) }
                        .id("artist:\(artist.id)")
                }
            } else {
                ForEach(orderedAlbums) { album in
                    Button { albumID = album.id; sorting = .track; ascending = true } label: {
                        HStack(spacing: 14) {
                            LocalMusicArtworkView(url: album.artworkURL).frame(width: 52, height: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(album.title).font(.headline).lineLimit(1)
                                Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text([album.year.map(String.init), "\(album.playbackIDs.count) 首"].compactMap { $0 }.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }.padding(.vertical, 5).contentShape(.rect)
                    }.buttonStyle(.plain)
                        .contextMenu { itemActions(albumSelection(album)) }
                        .id("album:\(album.id)")
                }
            }
        }.listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }
    private func songCard(_ track: LocalTrack) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            LocalMusicArtworkView(url: track.displayTrack.artworkURL)
                .overlay(alignment: .bottomTrailing) {
                    Button { play(rows, start: track.id) } label: {
                        Image(systemName: "play.fill").font(.body).padding(10).background(.regularMaterial, in: .circle)
                    }.buttonStyle(.plain).padding(8).help("播放 \(track.title)").accessibilityLabel("播放 \(track.title)")
                }
            Text(track.title).font(.headline).lineLimit(1)
                .foregroundStyle(nowPlayingID == Int(track.playbackID) ? Color.accentColor : .primary)
            Text(track.artist ?? "未知艺术家").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack {
                Text(track.album ?? "未知专辑").lineLimit(1)
                Spacer(minLength: 4)
                Text(track.displayTrack.durationText).monospacedDigit()
            }.font(.caption2).foregroundStyle(.tertiary)
        }.contentShape(.rect)
            .opacity(track.availability == .available && track.metadata.isPlayable ? 1 : 0.5)
            .onTapGesture(count: 2) { play(rows, start: track.id) }
            .contextMenu { trackActions([track.id]) }
            .accessibilityElement(children: .contain)
    }
    private var trackList: some View {
        DesktopLibraryIndexedContent(items: indexItems) {
        GeometryReader { geometry in
            let width = max(geometry.size.width, visibleColumns.reduce(CGFloat(32)) { $0 + $1.width + 12 })
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        ForEach(visibleColumns, id: \.self) { column in
                            Button {
                                usePlaylistOrder = false
                                if sorting == column { ascending.toggle() } else { sorting = column; ascending = true }
                            } label: {
                                HStack(spacing: 4) { Text(column.label); if sorting == column && !(manualPlaylist != nil && usePlaylistOrder) { Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.caption2) } }
                                    .frame(width: column.width, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 10)
                    Divider()
                    List(selection: $selectedRows) {
                        ForEach(rows) { track in
                            HStack(spacing: 12) {
                                ForEach(visibleColumns, id: \.self) { column in
                                    Text(cell(track, column: column)).lineLimit(1).frame(width: column.width, alignment: .leading)
                                        .foregroundStyle(nowPlayingID == Int(track.playbackID) && column == .title ? Color.accentColor : .primary)
                                }
                                Spacer(minLength: 0)
                            }.monospacedDigit().padding(.vertical, 4).contentShape(.rect).tag(track.id)
                                .opacity(track.availability == .available && track.metadata.isPlayable ? 1 : 0.5)
                                .id("track:\(track.id)")
                        }
                    }.listStyle(.inset(alternatesRowBackgrounds: true))
                        .contextMenu(forSelectionType: UUID.self) { ids in
                            trackActions(ids)
                        } primaryAction: { ids in
                            if let id = rows.first(where: { ids.contains($0.id) })?.id { play(rows, start: id) }
                        }
                }.frame(width: width, height: geometry.size.height)
            }
        }
        }
    }
    private func trackActions(_ ids: Set<UUID>) -> some View {
        let tracks = rows.filter { ids.contains($0.id) }
        return itemActions(.init(scope: .songs, title: tracks.count == 1 ? tracks[0].title : "所选 \(tracks.count) 首歌曲", tracks: tracks))
    }
    private func albumSelection(_ album: LocalMusicAlbum) -> DesktopLibrarySelection {
        .init(scope: .album, title: album.title, tracks: projection.tracks(for: album.playbackIDs))
    }
    private func artistSelection(_ artist: LocalMusicArtist) -> DesktopLibrarySelection {
        .init(scope: .artist, title: artist.name, tracks: projection.tracks(for: artist.playbackIDs))
    }
    private func itemActions(_ selection: DesktopLibrarySelection) -> some View {
        Group {
            if !selection.tracks.isEmpty {
                Button("播放所示 \(selection.tracks.count) 首", systemImage: "play.fill") { play(selection.tracks) }
                if selection.scope == .artist {
                    Button("随机播放所示曲目", systemImage: "shuffle") { play(selection.tracks.shuffled()) }
                }
                Button("下一首播放（\(selection.tracks.count) 首）", systemImage: "text.line.first.and.arrowtriangle.forward") { enqueue(selection, next: true) }
                Button("加入播放队列（\(selection.tracks.count) 首）", systemImage: "text.append") { enqueue(selection, next: false) }
                Divider()
                let favorite = selection.favoriteKeys.isSubset(of: model.snapshot.userContent.favorites)
                Button("\(favorite ? "取消收藏" : "收藏")\(selection.objectName)", systemImage: favorite ? "heart.fill" : "heart") {
                    Task { await model.favorite(selection) }
                }.disabled(model.busy)
                if selection.scope != .artist {
                    Menu(selection.scope == .album ? "为所示 \(selection.tracks.count) 首评分" : "评分") {
                        ForEach(0...5, id: \.self) { rating in
                            let matches = selection.tracks.allSatisfy { $0.rating == rating }
                            Button { Task { await model.rate(rating, ids: selection.ids) } } label: {
                                if matches { Label(rating == 0 ? "未评分" : String(repeating: "★", count: rating), systemImage: "checkmark") }
                                else { Text(rating == 0 ? "清除评分" : String(repeating: "★", count: rating)) }
                            }
                        }
                    }.disabled(model.busy)
                }
                Menu("添加到歌单（\(selection.tracks.count) 首）") {
                    Button("新建歌单…", systemImage: "plus") {
                        playlistDraft = .init(playlist: LocalPlaylist(name: selection.scope == .songs ? "新建歌单" : selection.title,
                                                                   trackIDs: selection.tracks.map(\.id)))
                    }
                    if !model.snapshot.userContent.playlists.isEmpty {
                        Divider()
                        ForEach(model.snapshot.userContent.playlists) { playlist in
                            Button(playlist.name) { Task { await model.add(selection.tracks, to: playlist) } }
                        }
                    }
                }.disabled(model.busy)
                Divider()
                if selection.scope == .artist, let first = selection.tracks.first {
                    Button("查看所示专辑", systemImage: "square.stack") {
                        artistID = first.displayTrack.artistID; albumID = nil; artistSongs = false
                    }
                    Button("查看所示歌曲", systemImage: "music.note.list") {
                        artistID = first.displayTrack.artistID; albumID = nil; artistSongs = true
                    }
                }
                Button("显示简介…", systemImage: "info.circle") { infoSelection = selection }
                if selection.scope != .artist {
                    Button("在 Finder 中显示", systemImage: "folder") { model.reveal(selection) }
                }
                if selection.scope == .songs, selection.tracks.count == 1, let track = selection.tracks.first {
                    Button("导入歌词…", systemImage: "text.badge.plus") { lyricsID = Int(track.playbackID); importingLyrics = true }
                }
                Divider()
                if let manualPlaylist {
                    Button("从当前歌单移除（\(selection.tracks.count) 首）", systemImage: "minus.circle", role: .destructive) {
                        Task { await model.removeFromManual(selection.ids, playlist: manualPlaylist) }
                    }.disabled(model.busy)
                }
                Button("从曲库移除（\(selection.tracks.count) 首）…", systemImage: "trash", role: .destructive) {
                    removalSelection = selection
                }.disabled(model.busy)
            }
        }
    }
    private func enqueue(_ selection: DesktopLibrarySelection, next: Bool) {
        let songs = selection.tracks.filter { $0.availability == .available && $0.metadata.isPlayable }.map { $0.displayTrack.song }
        guard !songs.isEmpty else { model.error = "所选歌曲当前无法播放。"; return }
        Task { await appModel.player.addLocalSongsToQueue(songs, playNext: next) }
    }
    private func cell(_ track: LocalTrack, column: Column) -> String { DesktopLibraryProjection.cell(track, column: column) }
    private func play(_ tracks: [LocalTrack], start: UUID? = nil) {
        if let start, let track = tracks.first(where: { $0.id == start }), !track.metadata.isPlayable || track.availability != .available {
            model.error = "该文件当前无法播放，请检查格式、挂载和授权。"; return
        }
        let playable = tracks.filter { $0.metadata.isPlayable && $0.availability == .available }
        guard !playable.isEmpty else { return }
        onPlay(playable.map(\.displayTrack), start.flatMap { id in playable.first { $0.id == id }.map { Int($0.playbackID) } })
    }
}
