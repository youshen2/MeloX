# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 增加了仅含 iPhone 和 iPad 应用的 IPA，可在 CI 构建和 GitHub Release 中与含 Apple Watch 应用的版本按需选择
- 增加了网易云音乐扫码和短信验证码登录，可切换到官方网页继续登录
- 增加了独立的音乐插件源设置，支持 QQ 音乐扫码登录和插件提供的网页登录，搜索与播放可沿用已登录的账号
- 增加了首页、音乐库和底部标签栏的独立显示开关与排序，同一页面可在多处显示，首页的推荐也可隐藏或移动
- 增加了歌单、排行榜和专辑曲目列表的封面展示，封面与序号并排显示，可在通用设置中关闭
- 增加了锁屏全屏封面，可在系统播放设置中开启。支持网易云动态封面，没有动态素材时显示静态封面（感谢 @Hurt-In-Dream）
- 增加了锁屏和控制中心的歌曲收藏按钮，可收藏或取消收藏当前播放的网易云歌曲
- 增加了播放器内的 AirPlay 输出选择，连接 AirPlay 设备时歌词会按系统报告的输出延迟自动对齐
- 增加了对第三方开源歌词库 MelismaKit 的支持，可在歌词外观设置中启用。支持逐字高亮、暂停时查看歌词，以及点按跳转时的逐行跟随动画。开启歌词模糊时，自动换行会同时虚化上一句的原文和翻译
- 增加了播放器外观中的背景渲染画质选项，可在自动、高、标准和低之间选择以平衡观感与续航
- 修复了 iPad 播放器歌词栏边缘裁掉间奏圆点和逐字高亮的问题
- 修复了 iPad 常规宽度下从侧栏或顶部标签打开搜索时页面空白的问题
- 修复了 iPad 底部迷你播放器在旋转屏幕或调整窗口大小时，歌曲可能从头播放的问题
- 修复了私人漫游只播放首批歌曲的问题。播放到队尾或向下浏览队列时会继续获取推荐
- 修复了点击音乐插件源的信息按钮后，详情页可能立即关闭的问题
- 修复了 QQ 音乐插件搜索提示 UNAVAILABLE 的问题。主搜索不可用时，会显示 QQ 音乐搜索建议中的匹配歌曲
- 修复了逐字强调时歌词字体容易抖动，以及点按歌词跳转时有时缺少相邻歌词依次跟随动画的问题
- 优化了歌词滚动与换行动效的流畅度，减少进度同步和逐帧渲染带来的卡顿
- 优化了 Apple Music、流光和模糊封面背景的性能与功耗，预烘焙背景模糊并按系统电量与温控自动调整渲染负载

### English

- Added an iPhone and iPad only IPA to CI builds and GitHub Releases alongside the IPA that includes the Apple Watch app
- Added QR code and SMS sign-in for NetEase Cloud Music, with the official website available as an alternative
- Added dedicated Music Sources settings with QR and web sign-in. Search and playback use the account signed in to each source, including QQ Music
- Added independent visibility and ordering for pages in Home, Library, and the tab bar. Pages can appear in multiple locations, and For You can be moved or hidden on Home
- Added artwork alongside track numbers in playlists, charts, and albums, with an option to hide it in General settings
- Added optional full-screen Lock Screen artwork with animated NetEase covers and a static fallback (thanks to @Hurt-In-Dream)
- Added a Lock Screen and Control Center button to favorite or unfavorite the current NetEase song
- Added an AirPlay route picker to the player and automatic lyric timing compensation for AirPlay output latency
- Added the third-party open-source MelismaKit renderer in Lyrics Appearance, with word-by-word highlighting, lyrics visible while paused, and cascading line motion when tapping a lyric. With lyric blur enabled, the previous line and its translation blur together as playback moves on
- Added a Background Render Quality option in Player Appearance (Automatic, High, Standard, Low) to balance visual detail and battery life
- Fixed clipped interlude dots and word highlights at the edge of the iPad lyrics panel
- Fixed a blank Search page when opened from the sidebar or top tab bar on iPad
- Fixed songs sometimes restarting when rotating an iPad or resizing its window with the mini player visible
- Fixed Personal FM stopping after its first batch. Playing to the end or scrolling down the queue fetches more recommendations
- Fixed music source details sometimes closing immediately after tapping the Info button
- Fixed QQ Music searches failing with UNAVAILABLE. When the main search is unavailable, matching tracks are retrieved from QQ Music search suggestions
- Fixed text jitter during word-by-word emphasis and cases where tapping a lyric to seek skipped the cascading follow animation
- Improved lyrics scrolling and animation smoothness with steadier playback timing and lighter per-frame rendering
- Improved performance and power efficiency for Apple Music, Flowing Light, and Blurred Artwork backgrounds with pre-baked blur, bounded GPU rendering, and adaptive frame rates

## macOS

### 简体中文

- 增加了网易云音乐扫码和短信验证码登录，可切换到官方网页继续登录
- 增加了独立的音乐插件源设置，支持 QQ 音乐扫码登录和插件提供的网页登录，搜索与播放可沿用已登录的账号
- 增加了专辑曲目封面，歌单和排行榜也统一在序号左侧显示封面，可在通用设置中关闭
- 增加了歌手全部歌曲和专辑的浏览与搜索。歌曲列表和迷你播放器中的歌手与专辑署名可点击跳转，文字沿用原有配色（感谢 @hellomyonly55）
- 增加了悬浮歌词的上一首和下一首按钮，歌名跟随歌词对齐，前奏显示三点提示，背景透明度可调至零
- 增加了对第三方开源歌词库 MelismaKit 的支持，可在歌词外观设置中启用。支持逐字高亮、暂停时查看歌词，以及点按跳转时的逐行跟随动画
- 修复了切换播放队列时旧播放器释放后，音频输出回调仍可能运行并导致闪退的问题
- 修复了收藏歌曲页的听歌识曲按钮背景被拉长、与搜索框连在一起的问题
- 修复了悬浮歌词窗口过矮时，窗口边缘、控制按钮和歌词被裁切的问题
- 修复了浅色背景下翻译歌词仍显示白色、难以阅读的问题
- 修复了点击音乐插件源的信息按钮后，详情页可能立即关闭的问题
- 修复了 QQ 音乐插件搜索提示 UNAVAILABLE 的问题。主搜索不可用时，会显示 QQ 音乐搜索建议中的匹配歌曲
- 修复了逐字强调时歌词字体容易抖动，以及点击歌词跳转时有时缺少相邻歌词依次跟随动画的问题
- 优化了歌词滚动与换行动效的流畅度，减少进度同步和逐帧渲染带来的卡顿
- 优化了 Apple Music、流光和模糊封面背景的 GPU 与 CPU 占用，全程在显存中完成渲染并支持为流光背景设置渲染画质

### English

- Added QR code and SMS sign-in for NetEase Cloud Music, with the official website available as an alternative
- Added dedicated Music Sources settings with QR and web sign-in. Search and playback use the account signed in to each source, including QQ Music
- Added artwork to album tracks and placed it before the track number in playlists and charts. Artwork can be hidden in General settings
- Added browsing and search across an artist’s songs and albums. Artist and album credits in track lists and the mini player keep their original colors and open the corresponding detail page (thanks to @hellomyonly55)
- Added previous and next controls to floating lyrics, aligned the title with the lyrics, showed dots during intros, and allowed a fully transparent background
- Added the third-party open-source MelismaKit lyrics renderer as an option in Lyrics Appearance with word-by-word highlighting, lyrics visible while paused, and cascading line motion when selecting a lyric
- Fixed a possible crash when switching tracks while the old audio output was shutting down
- Fixed the Song Recognition button’s background stretching into the search field on the Liked Songs page
- Fixed the floating lyrics panel clipping its edges, controls, and lyrics when the window was too short
- Fixed translated lyrics appearing white against light backgrounds
- Fixed music source details sometimes closing immediately after tapping the Info button
- Fixed QQ Music searches failing with UNAVAILABLE. When the main search is unavailable, matching tracks are retrieved from QQ Music search suggestions
- Fixed text jitter during word-by-word emphasis and cases where clicking a lyric to seek skipped the cascading follow animation
- Improved lyrics scrolling and animation smoothness with steadier playback timing and lighter per-frame rendering
- Improved GPU and CPU efficiency for Apple Music, Flowing Light, and Blurred Artwork backgrounds with fully GPU-resident rendering and render quality support for Flowing Light
