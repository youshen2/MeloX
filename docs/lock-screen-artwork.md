# iOS 锁屏全屏封面

在「设置 → 系统播放」中开启「锁屏全屏封面」。功能默认关闭，使用现有 UserDefaults 设置持久化，仅在 iOS 26+ 展示。

## 行为与实现

- 使用 `MPMediaItemAnimatedArtwork` 和 `MPNowPlayingInfoProperty3x4AnimatedArtwork`，保留普通 `MPMediaItemPropertyArtwork`。
- 携带当前登录会话查询网易云 `/api/songplay/dynamic-cover`，检查业务状态码并读取 `data.videoPlayUrl`。未登录、无素材或素材处理失败时使用静态封面生成短视频。
- 网易云图片请求使用 2048 × 2048 尺寸，预览通过后台 Core Image actor 中心裁切为 1440 × 1920 无损 PNG。
- 系统请求视频时才下载和处理素材，同一请求复用任务，25 秒后取消。下载源文件保留 `.mp4` 扩展名，确保 AVFoundation 正确识别。
- 已符合 3:4、帧率不超过 60 fps 的动态素材直接复用；其他素材按正确方向裁切并使用最高质量预设转为 1440 × 1920、30 fps 视频。
- 静态视频使用 AVAssetWriter、H.264、4 Mbps 目标码率写入两个相同画面。
- 视频返回沙盒本地 URL；完成缓存上限 100 MiB，单个视频上限 50 MiB，按最近使用时间清理并保护当前素材。缓存键包含图片内容、视频来源和编码版本。
- 切歌、停止、关闭开关取消旧任务，通过请求身份检查防止旧素材覆盖当前歌曲。普通暂停和进度更新复用已发布对象。

插件音源、本地音乐和播客使用静态封面视频。网易云接口并非稳定公开 API，素材可用性取决于登录、地区和服务端。系统还会根据低电量、温度、辅助功能及用户操作选择静态预览或动态播放。

## 验证

- iPhone 16 Pro：用户确认全屏静态封面、高清画质和《See You Again》（网易云歌曲 ID `1404596131`）动态锁屏播放成功。具体系统小版本未记录。
- [GitHub Actions](https://github.com/Hurt-In-Dream/MeloX/actions/runs/46808618420)：Xcode 27.1 的 iOS Release IPA 与 macOS Release DMG 构建通过。
- 同次 CI 在 iOS 模拟器运行最终应用的素材准备代码：真实 4 秒 MP4 下载、转码为 1440 × 1920、动态帧差异检查通过；静态视频生成和帧解码通过。
- CI 提交 `bb10ce177aa56a9d8eb4fd6753431c28af4c6377` 的应用源码与功能提交 `95e5b87` 一致，包含诊断功能清理结果。构建仍有工程既有警告。
- 本地完成变更 Swift 语法解析、本地化键校验和 Git 差异检查。

尚未覆盖：完整 Debug/模拟器应用构建、CarPlay、Instruments 能耗分析，以及断网、磁盘不足、缓存超限、快速切歌和系统辅助功能组合的完整真机回归。

## PR 描述草稿

标题：`feat(ios): 支持锁屏全屏封面与网易云动态封面`

### 问题与效果

现有播放会话只提供普通专辑封面。新增默认关闭的「锁屏全屏封面」选项，在支持的 iOS 锁屏上展示高清 3:4 封面；登录后优先使用网易云动态素材，无素材时展示静态封面视频。

### 主要变更

- 接入 iOS 26 动画封面 API，保留普通封面并检查系统支持的素材键。
- 提供高清预览、按需视频下载与转换、静态视频兜底和本地缓存。
- 处理切歌、停止、开关变化、请求取消和缓存文件生命周期。
- 增加持久化开关与中英文文本。

### 验证与限制

最终应用源码的 [iOS/macOS Release 构建与模拟器真实素材运行验证](https://github.com/Hurt-In-Dream/MeloX/actions/runs/46808618420)通过；iPhone 16 Pro 已确认高清全屏与动态锁屏播放。低电量和辅助功能等系统条件可能使用静态预览；网易云动态素材依赖当前登录会话和服务端接口。

### 提交范围

目标为上游 `youshen2/MeloX` 的 `main`，提交前重新核对目标分支与最新差异。功能分支仅包含应用实现、本地化及本说明；Fork 构建和运行验证脚本位于独立 CI 分支。实际创建 PR 前检查上游最新贡献要求及冲突。

## 参考

- [Apple 动画封面 API](https://developer.apple.com/documentation/mediaplayer/providing-animated-artwork-for-media-items)
- [网易云动态素材接口实现](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/song_dynamic_cover.js)
- [SPlayer 动态封面接入](https://github.com/imsyy/SPlayer/blob/dev/src/components/Player/PlayerMeta/PlayerCover.vue)
