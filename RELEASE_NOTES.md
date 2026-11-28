# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 音乐库新增「本地音乐」，可批量导入音频文件，按歌名、歌手或专辑查找并离线播放
- 搜索页可切换 QQ 音乐和 iTunes 试听源。在「设置 → 通用」中可导入 .meisource 插件，配置账号或启停音源
- 歌词设置支持添加和切换自定义 HTTPS 歌词源，可按歌名、歌手、专辑或歌曲 ID 获取 LRC、TTML 和 JSON 歌词
- iPad 新增原生侧栏，搜索和音乐库分类可直接打开，账号入口固定在底部。宽窗口显示完整播放条（感谢 @wobuhui666）
- iPad 歌单、榜单和专辑页改用横向信息头和整宽歌曲列表。首页、发现页和全屏播放器会随窗口宽度和屏幕旋转调整布局（感谢 @wobuhui666）
- 「一起听」支持本机随机播放、单曲循环和列表循环，修复切歌或更新歌单后进度跳回、旧播放指令被重复执行的问题（感谢 @Ranco7）
- 新增「混合播放」设置，开启后可在播放音乐的同时听到其他 App 的声音（感谢 @Ranco7）
- 支持用 melox:// 链接打开歌曲、歌单、专辑和歌手详情，例如 melox://song/186016
- 进入搜索页后，再点一次搜索栏即可调出键盘，直接输入关键词
- 拖动进度条时可预览目标时间，松手后跳转，减少快速拖动时的重复缓冲和卡顿
- 修复深色播放器中歌词分享按钮的文字和图标不可见的问题

### English

- Import multiple audio files into Local Music, find them by title, artist, or album, and play them offline
- Switch between QQ Music and iTunes Previews in Search. Use General settings to import .meisource plugins, configure accounts, or turn sources on or off
- Add and switch custom HTTPS lyrics sources in Lyrics settings. Sources can look up LRC, TTML, or JSON lyrics by title, artist, album, or track ID
- The new iPad sidebar provides direct access to Search and library categories, with the account button pinned at the bottom. Wide windows show the full playback bar (thanks to @wobuhui666)
- Playlists, charts, and albums on iPad now place artwork beside collection details above a full-width track list. Home, Discover, and the full-screen player adapt to window size and rotation (thanks to @wobuhui666)
- Listen Together now supports local shuffle, repeat one, and repeat all. Changing tracks or updating a playlist no longer causes progress to jump back or old playback commands to run again (thanks to @Ranco7)
- Turn on Mix playback to hear music alongside audio from other apps (thanks to @Ranco7)
- Open songs, playlists, albums, and artists with melox:// links, such as melox://song/186016
- Tap the search field again on the Search tab to bring up the keyboard and type a query
- Preview the playback time while dragging the progress bar and seek on release, reducing repeated buffering and stutter
- Fixed the missing label and icon on the lyrics share button in the dark player

## macOS

### 简体中文

- 音乐库侧栏新增「本地音乐」，可批量导入音频文件并离线播放
- 搜索页可切换 QQ 音乐和 iTunes 试听源。在「设置 → 通用」中可导入 .meisource 插件，配置账号或启停音源
- 歌词设置支持添加和切换自定义 HTTPS 歌词源，可按歌名、歌手、专辑或歌曲 ID 获取 LRC、TTML 和 JSON 歌词
- 收藏歌曲支持按歌名、歌手或专辑搜索整个收藏列表，可直接播放全部匹配歌曲（感谢 @BAOXIAOPAI）
- 悬浮歌词窗口可拖动并记住位置和大小，支持锁定、解锁、鼠标穿透和播放控制。再次打开时会复用已有窗口（感谢 @hellomyonly55）
- 支持用 melox:// 链接打开歌曲、歌单、专辑和歌手详情，例如 melox://song/186016
- 拖动进度条时可预览目标时间，松手后跳转，减少快速拖动时的重复缓冲和卡顿
- 从歌单中的任一首歌开始播放时，队列会包含整张歌单，并显示每首歌的封面、歌手和专辑（感谢 @hellomyonly55）
- 修复进入歌单详情页后底部播放条被遮挡的问题，打开队列或歌词侧栏时播放条也保持可见（感谢 @hellomyonly55）
- 修复 AutoMix 切歌后歌名、封面和歌词仍停留在上一首的问题（感谢 @hellomyonly55）
- 搜索页改用原生工具栏搜索框，修复搜索框与听歌识曲按钮背景连在一起的问题
- 修复播放设置窗口较窄时说明文字横向溢出的问题（感谢 @hellomyonly55）

### English

- Import multiple audio files from Local Music in the library sidebar and play them offline
- Switch between QQ Music and iTunes Previews in Search. Use General settings to import .meisource plugins, configure accounts, or turn sources on or off
- Add and switch custom HTTPS lyrics sources in Lyrics settings. Sources can look up LRC, TTML, or JSON lyrics by title, artist, album, or track ID
- Search all of Liked Songs by title, artist, or album and play all matching tracks (thanks to @BAOXIAOPAI)
- Floating Lyrics remembers its window size and position and supports dragging, locking, click-through, and playback controls. Reopening it reuses the existing window (thanks to @hellomyonly55)
- Open songs, playlists, albums, and artists with melox:// links, such as melox://song/186016
- Preview the playback time while dragging the progress bar and seek on release, reducing repeated buffering and stutter
- Starting playback from any track in a playlist queues the entire playlist and shows artwork, artist, and album for each track (thanks to @hellomyonly55)
- Fixed the bottom playback bar being obscured on playlist detail pages, including when the queue or lyrics side panel is open (thanks to @hellomyonly55)
- Fixed the title, artwork, and lyrics staying on the previous track after an AutoMix transition (thanks to @hellomyonly55)
- The Search page now uses a native toolbar search field, fixing the background that stretched between Search and music recognition
- Fixed text overflowing horizontally in narrow Playback settings windows (thanks to @hellomyonly55)
