# iOS 锁屏全屏封面

在「设置 → 系统播放」中开启「锁屏全屏封面」（默认关闭）。需要 iOS 26 或更高版本，且系统支持 `MPNowPlayingInfoProperty3x4AnimatedArtwork`。普通 `MPMediaItemPropertyArtwork` 始终保留。

## 素材与回退

1. 已登录时，使用当前会话查询网易云 `/api/songplay/dynamic-cover`，读取 `data.videoPlayUrl`。网易云封面优先请求 2048 × 2048；Core Image 按图片方向居中裁切，每个请求生成一次 1440 × 1920 PNG 预览。
2. 系统请求视频时先查本地缓存，同一请求的并发回调共享任务。未命中才下载 `.mp4` 源文件。3:4 且不超过 60 fps 的素材直接复用，其余按显示方向裁切并转为 1440 × 1920、30 fps。
3. 未登录、无动态素材或动态处理失败时，复用预览生成一秒静态视频（H.264、目标 4 Mbps、两个相同画面）。静态编码失败时仍可显示普通封面。

插件音源、本地音乐和播客使用静态封面视频。网易云接口并非稳定公开 API，素材可用性取决于登录、地区和服务端。系统还会根据低电量、温度、辅助功能及用户操作选择静态预览或动态播放。

## 缓存与生命周期

- 视频下载请求超时为 20 秒，整个视频准备任务限时 25 秒。单个源文件和成品各限 50 MiB（52,428,800 字节）。声明长度超限时拒收；接收时逐块累计，越界块不写入。
- 缓存键包含原图、视频来源和编码版本。完成缓存预算为 100 MiB，命中时更新访问时间，优先淘汰最久未使用的文件，保留当前活动文件。下载和转码中的临时文件不参与缓存命中。
- 暂停保留对象。停止时挂起视频并撤下动态封面，同曲重播时复用对象或补做准备。切歌和更改开关会取消旧请求。

## 复测

1. 分别播放有、无动态素材的歌曲，检查锁屏预览方向和静态回退；重新播放已缓存的素材，确认未重复下载视频。
2. 分别在准备中停止、队列结束后关闭再开启、播放失败后重试，确认同曲恢复。普通暂停和拖动进度应保留封面。
3. 快速切换 A → B → A 并反复开关，确认迟到结果不会替换当前封面。关闭后确认普通封面和播放控制可用。

## 参考

- [Apple 动画封面 API](https://developer.apple.com/documentation/mediaplayer/providing-animated-artwork-for-media-items)
- [网易云动态素材接口实现](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/song_dynamic_cover.js)
- [SPlayer 动态封面接入](https://github.com/imsyy/SPlayer/blob/dev/src/components/Player/PlayerMeta/PlayerCover.vue)
