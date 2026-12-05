# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 增加了锁屏全屏封面，可在系统播放设置中开启。支持网易云动态封面，没有动态素材时显示静态封面（感谢 @Hurt-In-Dream）
- 修复了 iPad 播放器歌词栏边缘裁掉间奏圆点和逐字高亮的问题
- 修复了 iPad 常规宽度下从侧栏或顶部标签打开搜索时页面空白的问题
- 修复了私人漫游只播放首批歌曲的问题。播放到队尾或向下浏览队列时会继续获取推荐
- 增加了播放器内的 AirPlay 输出选择，连接 AirPlay 设备时歌词会按系统报告的输出延迟自动对齐
- 增加了可在歌词外观设置中启用的 MelismaKit 渲染，支持逐字高亮和点按跳转时的逐行跟随动画

### English

- Added optional full-screen Lock Screen artwork with animated NetEase covers and a static fallback (thanks to @Hurt-In-Dream)
- Fixed clipped interlude dots and word highlights at the edge of the iPad lyrics panel
- Fixed a blank Search page when opened from the sidebar or top tab bar on iPad
- Fixed Personal FM stopping after its first batch. Playing to the end or scrolling down the queue fetches more recommendations
- Added an AirPlay route picker to the player and automatic lyric timing compensation for AirPlay output latency
- Added an optional MelismaKit renderer in Lyrics Appearance with word highlighting and cascading line motion when seeking

## macOS

### 简体中文

- 增加了歌手全部歌曲和专辑的浏览与搜索，可点击歌曲或专辑中的歌手署名进入详情页（感谢 @hellomyonly55）
- 修复了切换播放队列时旧播放器释放后，音频输出回调仍可能运行并导致闪退的问题
- 修复了浅色背景下翻译歌词仍显示白色、难以阅读的问题
- 增加了悬浮歌词的上一首和下一首按钮，歌名跟随歌词对齐，前奏显示三点提示，背景透明度可调至零
- 增加了可在歌词外观设置中启用的 MelismaKit 渲染，支持逐字高亮和点按跳转时的逐行跟随动画

### English

- Added browsing and search across an artist’s songs and albums. Select an artist credit to open their page (thanks to @hellomyonly55)
- Fixed a possible crash when switching tracks while the old audio output was shutting down
- Fixed translated lyrics appearing white against light backgrounds
- Added previous and next controls to floating lyrics, aligned the title with the lyrics, showed dots during intros, and allowed a fully transparent background
- Added an optional MelismaKit renderer in Lyrics Appearance with word highlighting and cascading line motion when seeking
