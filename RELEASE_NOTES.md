# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 增加了播放页悬浮窗歌词按钮的显示开关，隐藏后可将投送按钮从音量条右侧移到该位置
- 增加了悬浮窗歌词背景不透明度设置，可将歌词背景调至透明，画中画窗口的实际底色取决于系统
- 增加了歌曲和专辑的 🅴 标志，方便在搜索、曲目列表和播放页区分露骨内容版本
- 修复了网易云音乐登录二维码失效的问题
- 修复了歌曲播放结束或切歌后，听歌时长未正确上报到网易云音乐的问题
- 修复了自上传且未匹配网易云曲库的网盘歌曲无法显示内嵌歌词的问题
- 修复了大歌单随机播放容易重复开场的问题。网易云歌曲按云端顺序播放，起点会避开最近听过的歌曲，收藏歌曲页也可直接随机播放
- 优化了 MelismaKit 歌词的排版和滚动效果，长按歌词可直接分享选中的句子（感谢 @kmgcc）
- iOS 默认开启 MelismaKit 歌词渲染，保留已保存的开关设置

### English

- Added an option to hide the Floating Lyrics button in the player and move AirPlay from the volume slider to its place
- Added a background opacity slider for floating lyrics. The lyrics background can be fully transparent, while the system controls the Picture in Picture window backdrop
- Added an 🅴 badge to distinguish explicit songs and albums in search results, track lists and the player
- Fixed invalid QR codes when signing in to NetEase Cloud Music
- Fixed listening time reporting to NetEase Cloud Music when a track finishes or is skipped
- Fixed missing embedded lyrics for Cloud Drive uploads without a matching NetEase catalog track
- Fixed repetitive openings when shuffling large playlists. NetEase tracks follow the cloud order, starting past recently played songs. Shuffle is also available in Liked Songs
- Improved MelismaKit lyrics layout and scrolling. Touch and hold a line to share it (thanks to @kmgcc)
- MelismaKit is now enabled by default on iOS. Your saved preference is preserved

## macOS

### 简体中文

- 增加了 AirPods 系统空间音频支持，可在 macOS 中选择固定或头部跟踪模式（感谢 @zeyugao）
- 增加了本地音乐库，可按歌手、专辑或歌曲浏览封面墙和列表，扫描 FLAC 等音乐文件，管理收藏、评分、普通歌单和智能歌单，并读取内嵌歌词与同名歌词文件（感谢 @Ultraw）
- 增加了歌曲和专辑的 🅴 标志，方便在搜索、曲目列表和播放页区分露骨内容版本
- 修复了切换栏目时标题栏的侧边栏按钮短暂闪烁的问题（感谢 @zeyugao）
- 修复了网易云音乐登录二维码失效的问题
- 修复了歌曲播放结束或切歌后，听歌时长未正确上报到网易云音乐的问题
- 修复了自上传且未匹配网易云曲库的网盘歌曲无法显示内嵌歌词的问题
- 修复了大歌单随机播放容易重复开场的问题。网易云歌曲按云端顺序播放，起点会避开最近听过的歌曲，收藏歌曲页也可直接随机播放
- 更新了 MelismaKit 歌词渲染库，与 iOS 共用同一版本（感谢 @kmgcc）
- 默认开启 MelismaKit 歌词渲染，保留已保存的开关设置
- 优化了隐藏或最小化主窗口后的内存占用，释放曲库列表和封面缓存，后台继续播放并保存播放统计（感谢 @Ultraw）

### English

- Added support for Spatial Audio on AirPods, with Fixed and Head Tracked modes available in macOS (thanks to @zeyugao)
- Added a local library with artist, album and song grids and lists, FLAC scanning, favorites, ratings, regular and smart playlists, and support for embedded and sidecar lyrics (thanks to @Ultraw)
- Added an 🅴 badge to distinguish explicit songs and albums in search results, track lists and the player
- Fixed the sidebar button briefly flashing in the title bar when switching sections (thanks to @zeyugao)
- Fixed invalid QR codes when signing in to NetEase Cloud Music
- Fixed listening time reporting to NetEase Cloud Music when a track finishes or is skipped
- Fixed missing embedded lyrics for Cloud Drive uploads without a matching NetEase catalog track
- Fixed repetitive openings when shuffling large playlists. NetEase tracks follow the cloud order, starting past recently played songs. Shuffle is also available in Liked Songs
- Updated the MelismaKit lyrics renderer to the version shared with iOS (thanks to @kmgcc)
- MelismaKit is now enabled by default. Your saved preference is preserved
- Reduced memory use when the main window is hidden or minimized by releasing library views and artwork caches while playback and listening statistics continue (thanks to @Ultraw)
