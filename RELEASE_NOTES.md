# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 歌词设置支持添加和切换自定义 HTTPS 歌词源，按歌曲信息请求 LRC、TTML 或 JSON 歌词
- 设置中可导入、启停和配置 .meisource 音乐插件；搜索页新增 QQ 音乐和 iTunes 试听源，支持将搜索结果加入播放队列
- 修复歌词分享按钮在播放器深色背景下文字和图标不可见的问题
- 拖动播放进度条时实时预览时间，松手后定位一次，减少快速拖动造成的重复缓冲
- 在搜索页再次点按搜索标签可聚焦输入框，直接输入关键词
- 音乐库新增本地音乐，可批量导入音频文件、读取歌曲信息并离线播放
- 支持通过 melox://song/歌曲ID 跳转到歌曲详情，也支持 playlist、album 和 artist 链接
- iPad 新增 Apple Music 风格的原生侧栏和完整底部播放条，优化歌单、榜单、专辑和发现页布局，采用横向信息头、整宽歌曲表及对齐的推荐卡片和网格，并适配旋转与可调整大小的窗口（感谢 @wobuhui666）
- 一起听支持本机随机播放、单曲循环和列表循环，修复自动切歌与进度同步问题，并新增“混合播放”设置，开启后可与其他 App 同时播放声音（感谢 @Ranco7）

### English

- Add and switch custom HTTPS lyrics sources that use track metadata to retrieve timed LRC, TTML, or JSON lyrics
- Import, enable, and configure .meisource plugins in Settings and play search results from QQ Music and iTunes Previews
- Restored the text and icon on the lyrics sharing button in the dark player interface
- Preview the playback time while dragging and seek on release to avoid repeated buffering
- Tap the Search tab again to focus the search field and type a new query
- Import audio files into Local Music, browse their metadata, and play them offline
- Open songs with melox://song/ID and use playlist, album, or artist links to open the corresponding detail page
- Added an Apple Music-inspired native sidebar and full bottom playback bar on iPad, refined playlist, chart, album, and Discovery layouts with horizontal collection headers, full-width track tables, and aligned recommendation cards and grids, and improved support for rotated and resizable windows (thanks to @wobuhui666)
- Together Listening now supports local shuffle, single-track repeat, and playlist repeat, fixes automatic track changes and progress synchronization, and adds a Mix with Other Apps setting (thanks to @Ranco7)

## macOS

### 简体中文

- 歌词设置支持添加和切换自定义 HTTPS 歌词源，按歌曲信息请求 LRC、TTML 或 JSON 歌词
- 设置中可导入、启停和配置 .meisource 音乐插件；搜索页新增 QQ 音乐和 iTunes 试听源，支持将搜索结果加入播放队列
- 拖动播放进度条时实时预览时间，松手后定位一次，减少快速拖动造成的重复缓冲
- 搜索页改用原生工具栏搜索框，修复搜索框与听歌识曲按钮背景连成一片的问题
- 音乐库新增本地音乐，可批量导入音频文件、读取歌曲信息并离线播放
- 支持通过 melox://song/歌曲ID 跳转到歌曲详情，也支持 playlist、album 和 artist 链接
- 收藏歌曲支持按歌名、歌手和专辑搜索，会先加载完整收藏列表，搜索结果也可直接播放全部（感谢 @BAOXIAOPAI）
- 完善悬浮歌词窗口的拖动、锁定与解锁、位置大小保存和鼠标穿透，并支持播放控制与窗口复用（感谢 @hellomyonly55）
- 从歌单歌曲开始播放时现在会建立完整播放队列，并显示歌曲封面、歌手和专辑信息（感谢 @hellomyonly55）
- 修复了进入歌单详情页时底部播放条被导航内容遮挡的问题，队列和歌词侧面板也会保留可用空间（感谢 @hellomyonly55）
- 修复了 AutoMix 切换到下一首时歌名、封面和歌词仍显示上一首的问题（感谢 @hellomyonly55）
- 修复了播放设置窗口横向内容溢出的问题，说明文字会在有限宽度内换行（感谢 @hellomyonly55）

### English

- Add and switch custom HTTPS lyrics sources that use track metadata to retrieve timed LRC, TTML, or JSON lyrics
- Import, enable, and configure .meisource plugins in Settings and play search results from QQ Music and iTunes Previews
- Preview the playback time while dragging and seek on release to avoid repeated buffering
- The Search page uses the native toolbar search field to keep it visually separate from music recognition
- Import audio files into Local Music, browse their metadata, and play them offline
- Open songs with melox://song/ID and use playlist, album, or artist links to open the corresponding detail page
- Added keyword search to Liked Songs by title, artist, and album; the full collection is loaded before filtering, and filtered results can be played together (thanks to @BAOXIAOPAI)
- Improved floating lyrics with reliable dragging, lock and unlock controls, saved position and size, click-through lyrics, playback controls, and window reuse (thanks to @hellomyonly55)
- Playlist playback now builds the complete queue and shows artwork, artist, and album information for each song (thanks to @hellomyonly55)
- Fixed the bottom playback bar being covered by navigation content on playlist detail pages, while keeping room for the queue and lyrics side panels (thanks to @hellomyonly55)
- Fixed AutoMix showing the previous song's title, artwork, or lyrics after handing off to the next track (thanks to @hellomyonly55)
- Fixed horizontal overflow in Playback settings by constraining the form width and allowing explanatory text to wrap (thanks to @hellomyonly55)
