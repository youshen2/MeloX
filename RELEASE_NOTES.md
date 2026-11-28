# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 增加了「本地音乐」，可批量导入音频离线播放，也可扫描文件夹及其子目录，在原位置播放歌曲。再次扫描可更新曲库，支持按歌名、歌手或专辑搜索
- 增加了本地歌词，可读取音频内嵌歌词或手动指定歌词文件，扫描的歌曲还会自动匹配同目录的同名歌词。LRC 随播放逐行高亮，TTML 支持逐词同步，TXT 可滚动阅读
- 增加了自定义歌词源，支持通过 HTTPS 地址模板获取 LRC、TTML 或 JSON 歌词，并在歌词设置中切换来源
- 增加了音乐源插件，可在通用设置中导入、配置和启用 .meisource 插件，搜索时可切换到内置的 QQ 音乐或 iTunes 试听源
- 增加了歌单手动排序，可拖动调整音乐库中的歌单或自建歌单中的歌曲顺序，保存后同步到网易云音乐
- 增加了 melox:// 跳转链接，可直接打开歌曲、歌单、专辑或歌手详情，例如 melox://song/186016
- 增加了 iPad 原生侧栏和宽窗口底部播放条。侧栏可直接访问搜索、音乐库分类和账号，播放条可直接打开歌词或队列（感谢 @wobuhui666）
- 增加了 iPad 歌单、榜单和专辑详情页的分栏布局，封面和简介并排显示，下方展示整宽歌曲列表（感谢 @wobuhui666）
- 增加了适配 iPad 窗口宽度的卡片布局，首页推荐和音乐库网格随窗口调整，发现页的推荐竖卡与下方歌单网格对齐（感谢 @wobuhui666）
- 增加了 iPad 全屏播放器对分屏和窗口旋转的适配，封面、歌词与队列随可用空间调整（感谢 @wobuhui666）
- 增加了「一起听」的本机随机播放、单曲循环和列表循环选项（感谢 @Ranco7）
- 增加了「混合播放」设置，开启后可同时听到音乐和其他 App 的声音（感谢 @Ranco7）
- 增加了「搜索」标签的快捷输入功能，再次点按即可直接输入关键词
- 修改了制作团队与歌手详情页的 UI，使其更贴合 Apple Music
- 修复了快速拖动播放进度条时反复缓冲、播放卡顿的问题
- 修复了 iOS「音乐」与「发现」内容重复的问题。「音乐」提供新歌与新碟，「发现」保留分类歌单和排行榜
- 修复了深色播放器中歌词分享按钮的文字和图标不可见的问题
- 修复了「一起听」切歌后进度跳回、本机播放操作偶尔未同步，以及更新歌单时重复执行旧播放指令的问题（感谢 @Ranco7）
- 修复了播放地址暂时获取失败时立即提示歌曲不可播放的问题，现在会先自动重试（感谢 @Ranco7）

### English

- Added Local Music. Import audio files for offline playback or scan a folder and its subfolders to play tracks in place. Rescan to update the library, or search it by title, artist, or album
- Added local lyrics. Scanned tracks can use a matching lyrics file, and any local track can use embedded lyrics or a file you choose. LRC highlights by line, TTML supports word timing, and plain-text lyrics can be scrolled
- Added custom lyrics sources that fetch LRC, TTML, or JSON lyrics using HTTPS URL templates. Switch sources in Lyrics settings
- Added music source plugins. Import, configure, and enable .meisource files in General settings, or select the built-in QQ Music or iTunes Previews source in Search
- Added manual ordering for library playlists and tracks in playlists you created. Drag to reorder, then save to sync with NetEase Cloud Music
- Added melox:// links to open songs, playlists, albums, and artists directly, such as melox://song/186016
- Added a native iPad sidebar with shortcuts to Search, library categories, and the account. The playback bar in wide windows opens lyrics or the queue directly (thanks to @wobuhui666)
- Added a split header on iPad playlist, chart, and album pages, with artwork beside the description and a full-width track list below (thanks to @wobuhui666)
- Added adaptive layouts for iPad Home recommendations and library grids. Portrait recommendation cards on Discover align with the playlist grid as the window changes width (thanks to @wobuhui666)
- Added iPad player layouts for Split View and rotation. Artwork, lyrics, and the queue resize to fit the available space (thanks to @wobuhui666)
- Added local shuffle, repeat-one, and repeat-all options to Listen Together (thanks to @Ranco7)
- Added a Mix playback setting to play music alongside audio from other apps (thanks to @Ranco7)
- Added a shortcut to start typing by tapping the Search tab again
- Updated the song credits and artist pages to more closely match the design of Apple Music
- Fixed repeated buffering and playback stutter when scrubbing quickly
- Fixed Music and Discover showing the same content on iOS. Music now features new songs and albums, while Discover offers playlists by category and charts
- Fixed the missing label and icon on the lyrics share button in the dark player
- Fixed Listen Together jumping back after a track change, occasionally missing local playback commands, and replaying old commands after playlist updates (thanks to @Ranco7)
- Fixed songs being reported as unavailable after a temporary playback URL failure. The player now retries first (thanks to @Ranco7)

## macOS

### 简体中文

- 增加了音乐库侧栏的「本地音乐」，可批量导入音频离线播放，也可扫描文件夹及其子目录，在原位置播放歌曲。再次扫描可更新曲库
- 增加了本地歌词，可读取音频内嵌歌词或手动指定歌词文件，扫描的歌曲还会自动匹配同目录的同名歌词。LRC 随播放逐行高亮，TTML 支持逐词同步，TXT 可滚动阅读
- 增加了自定义歌词源，支持通过 HTTPS 地址模板获取 LRC、TTML 或 JSON 歌词，并在歌词设置中切换来源
- 增加了音乐源插件，可在通用设置中导入、配置和启用 .meisource 插件，搜索时可切换到内置的 QQ 音乐或 iTunes 试听源
- 增加了歌单手动排序，可拖动调整音乐库中的歌单或自建歌单中的歌曲顺序，保存后同步到网易云音乐
- 增加了 melox:// 跳转链接，可直接打开歌曲、歌单、专辑或歌手详情，例如 melox://song/186016
- 增加了收藏歌曲搜索，支持按歌名、歌手或专辑查找，并播放全部匹配歌曲（感谢 @BAOXIAOPAI）
- 增加了歌单内每首歌曲的封面（感谢 @hellomyonly55）
- 增加了悬浮歌词的位置锁定、鼠标穿透和播放控制，重新打开时会恢复窗口位置和大小（感谢 @hellomyonly55）
- 修复了快速拖动播放进度条时反复缓冲、播放卡顿的问题
- 修复了搜索页顶部搜索框与听歌识曲按钮的背景连在一起的问题
- 修复了从歌单内点播歌曲时只将已加载歌曲加入队列的问题（感谢 @hellomyonly55）
- 修复了进入歌单详情页后底部播放条被遮挡的问题（感谢 @hellomyonly55）
- 修复了 AutoMix 切歌后歌名、封面和歌词仍停留在上一首的问题（感谢 @hellomyonly55）
- 修复了播放设置窗口较窄时说明文字横向溢出的问题（感谢 @hellomyonly55）

### English

- Added Local Music to the library sidebar. Import audio files for offline playback or scan a folder and its subfolders to play tracks in place. Rescan to update the library
- Added local lyrics. Scanned tracks can use a matching lyrics file, and any local track can use embedded lyrics or a file you choose. LRC highlights by line, TTML supports word timing, and plain-text lyrics can be scrolled
- Added custom lyrics sources that fetch LRC, TTML, or JSON lyrics using HTTPS URL templates. Switch sources in Lyrics settings
- Added music source plugins. Import, configure, and enable .meisource files in General settings, or select the built-in QQ Music or iTunes Previews source in Search
- Added manual ordering for library playlists and tracks in playlists you created. Drag to reorder, then save to sync with NetEase Cloud Music
- Added melox:// links to open songs, playlists, albums, and artists directly, such as melox://song/186016
- Added search across Liked Songs by title, artist, or album, with an option to play all matches (thanks to @BAOXIAOPAI)
- Added artwork for individual tracks in playlists (thanks to @hellomyonly55)
- Added position locking, click-through, and playback controls to Floating Lyrics. Reopening the window restores its position and size (thanks to @hellomyonly55)
- Fixed repeated buffering and playback stutter when scrubbing quickly
- Fixed the search field and music recognition button sharing a stretched toolbar background on the Search page
- Fixed playlist playback queuing only the tracks already loaded (thanks to @hellomyonly55)
- Fixed the bottom playback bar being obscured on playlist detail pages (thanks to @hellomyonly55)
- Fixed the title, artwork, and lyrics staying on the previous track after an AutoMix transition (thanks to @hellomyonly55)
- Fixed text overflowing horizontally in narrow Playback settings windows (thanks to @hellomyonly55)
