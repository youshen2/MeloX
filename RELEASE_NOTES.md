# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 新增小号和中号主屏幕播放小组件，可从上次的队列和进度继续播放，也能切歌和收藏（感谢 @KevinLeeeee323）
- 播放页新增默认启用的 Apple Music（Melisma）背景，色彩随音乐节拍变化，歌词与背景融合显示（感谢 @kmgcc）
- 新增「按日语读音对齐」开关，默认按词语读音对齐罗马音，促音与后续假名一起高亮（感谢 @RichardLiuda）
- 每日推荐会高亮当前歌曲，播放时显示动态波形，暂停时保留高亮并显示暂停图标
- 可在「设置 → 通用 → 外观」关闭歌单背景取色，让歌单跟随应用的浅色或深色外观
- 可在评论下直接展开和收起回复，查看回复对象和原文（感谢 @zeyugao）
- 播放大歌单时先播放已加载的歌曲，再在后台补齐队列，缩短点歌后的等待时间（感谢 @zeyugao）
- 优化了原生歌词中合唱、和声、注音和间奏的显示及长音高亮效果（感谢 @NEORUAA）
- 将 MelismaKit 歌词渲染库更新至 1.2.0（感谢 @kmgcc）
- 听歌识曲可直接切换音源和时长，持续识别时收起波形以显示更多结果（感谢 @zeyugao）
- 播放页的上一首、播放、暂停和下一首按钮采用 MelismaControls，优化了按压反馈和图标切换动画（感谢 @kmgcc）
- 修复了首页私人雷达有时打开错误歌单的问题（感谢 @zeyugao）
- 修复了歌词行标识、时间戳或字位重复时可能发生的崩溃（感谢 @Ranco7）
- 修复了增删歌曲、切换喜欢状态后歌单详情和封面仍显示旧内容的问题（感谢 @Ranco7）
- 添加歌曲时，已收录该曲的歌单会置灰并标注「已添加」，重复添加时会给出明确提示
- 修复了在迷你播放器上左右滑动切歌时误打开播放页的问题
- 修复了选择本地音频或扫描文件夹后文件选择器无法关闭的问题，支持在「文件」App 中用 MeloX 打开并导入音频
- 修复了点击音乐插件源的信息按钮后，插件详情和设置页一起关闭的问题

### English

- Added small and medium Home Screen widgets to resume the saved queue and position, skip tracks and like songs (thanks to @KevinLeeeee323)
- Added the Apple Music (Melisma) player background, enabled by default, with beat-responsive colors and lyrics blended into the background (thanks to @kmgcc)
- Added an option to align romanization by Japanese pronunciation, enabled by default. Timed readings highlight with the original words, keeping a small っ with the following kana (thanks to @RichardLiuda)
- Daily Recommendations highlights the current song with an animated waveform during playback and a pause icon when paused
- Turn off artwork colors under Settings → General → Appearance to make playlists follow the app’s light or dark appearance
- Replies now expand and collapse inline, with the original comment and recipient shown in context (thanks to @zeyugao)
- Large playlists start playing from loaded tracks while the rest of the queue fills in the background (thanks to @zeyugao)
- Improved native lyrics for overlapping vocals, backing lines, pronunciation guides, interludes and sustained notes (thanks to @NEORUAA)
- Updated the MelismaKit lyrics renderer to 1.2.0 (thanks to @kmgcc)
- Song recognition now offers source and duration menus and collapses the waveform to show more continuous recognition results (thanks to @zeyugao)
- Updated the player’s transport buttons with MelismaControls for smoother press feedback and icon transitions (thanks to @kmgcc)
- Fixed the Private Radar shortcut sometimes opening the wrong playlist (thanks to @zeyugao)
- Fixed a potential crash on repeated lyric line IDs, timestamps or character positions (thanks to @Ranco7)
- Fixed stale playlist details and artwork after adding, removing, liking or unliking songs (thanks to @Ranco7)
- Playlists that already contain the song are dimmed and marked as Added. Duplicate attempts now show a clear message
- Fixed swipes on the mini player opening Now Playing while changing tracks
- Fixed the document picker staying open after selecting audio or a folder. Audio files can also be opened in MeloX from Files and imported into the local library
- Fixed an issue where tapping the info button for a music source closed both its details and Settings

## macOS

### 简体中文

- 新增图片和音频磁盘缓存，可分别管理和清理（感谢 @zeyugao）
- 底部播放栏新增 AirPlay 设备选择和加载提示，优化了音量条伸缩动画（感谢 @zeyugao）
- 可在「设置 → 歌词 → 扩展」开启菜单栏歌词，调整宽度、字体和对齐方式，并从菜单控制播放（感谢 @RichardLiuda）
- 新增「按日语读音对齐」开关，默认按词语读音对齐罗马音，促音与后续假名一起高亮（感谢 @RichardLiuda）
- Mac 应用图标支持系统深色外观
- 扩大了列表播放按钮的点击区域，支持多选曲目并从歌单中批量移除（感谢 @ZihaoZhou）
- 可在评论下直接展开和收起回复，查看回复对象和原文（感谢 @zeyugao）
- 加快了曲库加载，支持刷新其他设备上的收藏变更（感谢 @ZihaoZhou）
- 播放大歌单时先播放已加载的歌曲，再在后台补齐队列，缩短点歌后的等待时间（感谢 @zeyugao）
- 优化了原生歌词中合唱、和声、注音和间奏的显示及长音高亮效果（感谢 @NEORUAA）
- 将 MelismaKit 歌词渲染库更新至 1.2.0（感谢 @kmgcc）
- 将听歌识曲移至侧边栏，可直接调整音源和时长，关闭面板后保留原页面（感谢 @zeyugao）
- 菜单栏歌词换行时逐词淡入，开启「减少动态效果」后直接显示（感谢 @RichardLiuda）
- 提前加载下一首网易云歌曲和歌词，修复切歌后歌词再次跳动和滚动时画面撕裂的问题（感谢 @zeyugao）
- 修复了首页私人雷达有时打开错误歌单的问题（感谢 @zeyugao）
- 修复了每日推荐为空时的显示异常，以及窗口缩放时侧边栏按钮闪烁和右栏开关状态不同步的问题（感谢 @zeyugao）
- 修复了歌词行标识、时间戳或字位重复时可能发生的崩溃（感谢 @Ranco7）

### English

- Added separate disk caches for artwork and audio that can be managed and cleared independently (thanks to @zeyugao)
- Added an AirPlay picker and loading indicator to the bottom player and refined the volume slider animation (thanks to @zeyugao)
- Enabled optional menu bar lyrics under Settings → Lyrics → Extensions, with adjustable width, font, alignment and playback controls (thanks to @RichardLiuda)
- Added an option to align romanization by Japanese pronunciation, enabled by default. Timed readings highlight with the original words, keeping a small っ with the following kana (thanks to @RichardLiuda)
- The Mac app icon now supports the system dark appearance
- Enlarged the play button hit area in track lists and added multiple selection and bulk removal from playlists (thanks to @ZihaoZhou)
- Replies now expand and collapse inline, with the original comment and recipient shown in context (thanks to @zeyugao)
- Made the library load faster and added refresh support for songs liked on other devices (thanks to @ZihaoZhou)
- Large playlists start playing from loaded tracks while the rest of the queue fills in the background (thanks to @zeyugao)
- Improved native lyrics for overlapping vocals, backing lines, pronunciation guides, interludes and sustained notes (thanks to @NEORUAA)
- Updated the MelismaKit lyrics renderer to 1.2.0 (thanks to @kmgcc)
- Moved song recognition to the sidebar with source and duration menus. Closing the panel keeps your place (thanks to @zeyugao)
- Menu bar lyrics now fade in word by word on line changes and appear immediately with Reduce Motion (thanks to @RichardLiuda)
- Preloaded the next NetEase track and its lyrics and fixed lyrics jumping after track changes or tearing while scrolling (thanks to @zeyugao)
- Fixed the Private Radar shortcut sometimes opening the wrong playlist (thanks to @zeyugao)
- Fixed empty daily recommendations, sidebar button flicker and the right sidebar toggle falling out of sync when resizing the window (thanks to @zeyugao)
- Fixed a potential crash on repeated lyric line IDs, timestamps or character positions (thanks to @Ranco7)
