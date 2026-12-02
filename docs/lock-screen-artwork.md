# 锁屏全屏封面

在「设置 → 系统播放」中开启「锁屏全屏封面」。该设置默认关闭，使用 UserDefaults 保存，仅在 iOS 26 及以上版本展示。

## 素材来源

主流平台为动态封面单独提供素材：

- [Apple Music](https://artists.apple.com/support/5544-create-motion-artwork)：音乐人制作动态专辑封面，由发行商交付。
- [Spotify Canvas](https://support.spotify.com/us/artists/article/canvas-guidelines/)：音乐人上传 3–8 秒、9:16 的循环素材。Canvas 的规格描述应用内播放页，不能直接视为 iOS 锁屏素材规格。
- 网易云 Live Cover：音乐人或平台生成动态素材。公开的 [API 实现](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/song_dynamic_cover.js) 使用 `/api/songplay/dynamic-cover` 和 `songId`；[SPlayer](https://github.com/imsyy/SPlayer/blob/dev/src/components/Player/PlayerMeta/PlayerCover.vue) 从响应读取 `data.videoPlayUrl`。

MeloX 使用现有网络客户端，通过 `/api/songplay/dynamic-cover` 携带完整登录 Cookie 查询网易云动态封面，并检查响应业务状态码。不需要用户自行提供视频文件，不会将歌曲 MV 当作动态封面。插件音源、本地音乐、播客、未登录用户和没有动态素材的歌曲使用静态封面生成的视频。

动态封面接口不是网易云公开承诺的稳定开发接口，可能受登录状态、地区、歌曲素材及服务端变更影响。接口或视频失败时记录 OSLog，并使用静态封面视频；静态视频也无法生成时保留普通 Now Playing 封面。

## 实现

- `NowPlayingSession` 在曲目、封面地址或设置变化时准备动画封面。曲目与封面地址相同的队列更新保留已有对象。进度、歌词和播放/暂停更新复用该对象。
- 开启全屏封面时，网易云图片请求使用 2048 × 2048 尺寸；预览图通过 Core Image 在后台 actor 中按中心裁切为 1440 × 1920，并使用无损 PNG。
- 系统首次请求视频时，`AnimatedArtworkRequest` 创建一个素材任务；同一请求的并发与后续调用复用该任务。素材任务以 25 秒为截止时间，超时后取消下载和转码。
- 动态视频下载到沙盒后，已符合 3:4 且帧率不超过 60 fps 的素材直接复用原文件；其余使用 AVFoundation 最高质量预设，将方向与画面规范为 1440 × 1920、30 fps。不将 Apple 建议的短于 30 秒误作硬性时长限制。
- 静态视频使用 AVAssetWriter、H.264 和 4 Mbps 目标码率，写入两个相同画面。写入过程使用 iOS 26 的 PixelBufferReceiver。
- 所有返回给系统的视频 URL 都是沙盒中的本地文件。缓存文件使用封面内容、视频来源和编码版本的 SHA-256 标识；artworkID 另外包含曲目 ID。
- 缓存位于 `Caches/AnimatedArtworks/`，完成文件最多保留 100 MiB，按最近使用时间清理。单个输入和输出视频文件最多接受 50 MiB；下载完成后校验文件大小。当前发布封面使用的文件受到保护。下载和编码期间会短暂使用额外空间。编码版本包含在缓存标识中，升级后重新生成高清素材。
- 新素材先写入独立的临时文件，完成且仍属于当前请求时才移入缓存。取消和失败会清理临时文件；下次首次访问缓存时清理上次进程留下的未完成文件。
- 切歌和关闭功能取消旧请求；真正停止播放时移除动画键并取消未完成的视频任务；恢复播放复用已有动画对象。普通暂停保留动画对象。无封面时不会发布动画对象。

播放功能只修改 iOS 播放和设置文件及共享的双语文本，不修改 macOS 播放会话、工程文件、最低系统版本或版本号。新增文件由 Xcode 文件系统同步分组纳入 iOS Target。新增系统能力同时使用 iOS 条件编译及 iOS 26 可用性检查。现有构建工作流增加默认关闭的手动 Telegram 发送选项，便于仅生成验证产物。

[Apple 文档](https://developer.apple.com/documentation/mediaplayer/providing-animated-artwork-for-media-items)说明，系统会依据平台支持、用户操作、低电量模式和辅助功能设置选择显示方式。提供 3:4 动画素材不能强制系统始终显示全屏，也不能保证每台设备对静态循环视频采用相同布局。

## PR 描述草稿

### 背景

当前 iOS 播放会话仅发布普通专辑封面，无法向支持动画封面的锁屏提供 3:4 素材。本次增加默认关闭的「锁屏全屏封面」选项。

### 核心实现

- 使用 MPMediaItemAnimatedArtwork 和 MPNowPlayingInfoProperty3x4AnimatedArtwork，保留 MPMediaItemPropertyArtwork。
- 查询网易云动态封面，并按系统请求下载、缓存和转换视频；无动态素材时通过 AVAssetWriter 生成静态封面循环视频。
- 提供 3:4 预览图、本地视频 URL、100 MiB 缓存上限和当前素材保护。
- 按曲目与封面身份去重，通过请求代次和取消机制防止快速切歌时复用错误素材。
- 增加开关持久化、中英文文本和设置重置处理。
- 现有 Actions 工作流的手动运行默认不向 Telegram 发送产物，可通过显式选项开启。

### 兼容性

功能仅接入 iOS 26+，检查系统支持的动画封面键；macOS 播放链路保持独立。现有普通封面继续用于控制中心、CarPlay 及系统选择的静态展示。工程原有最低 iOS 版本为 26.0，本次不改变部署目标。

### 验证情况

- Windows 环境完成变更 Swift 文件的 Tree-sitter 语法解析、本地化新增键校验、工作流 YAML 解析及 Git 差异检查。
- 已按 Apple 文档核对动画封面、视频写入及视频合成 API，并静态检查 actor 隔离、任务取消和缓存文件生命周期。
- [GitHub Actions 验证](https://github.com/Hurt-In-Dream/MeloX/actions/runs/46789151241)已使用 Xcode 27.1 完成高清封面调整后的 iOS Release 真机目标构建，生成包含 Watch App 的未签名 IPA。验证提交 `112b237394c7041f587da8035c160b6636773307` 与功能提交 `6586c8a` 的应用源码一致。
- iOS 日志未报告本次变更文件的编译警告。构建仍报告现有二维码依赖、Watch 捕获、其他文件的 actor 隔离、旧音频 API、扩展版本号不一致及 AppIntents 元数据提示；不能将该结果描述为整个工程零警告。
- 同次 GitHub Actions 验证已完成 macOS Release 构建和未签名 DMG 打包，iOS 与 macOS 两个任务均成功。Apple 平台单元测试、Debug/模拟器构建及新版真机运行尚未执行。
- 未登录直接查询动态封面接口返回 301。登录会话的接口响应与原片下载已在本机验证，应用内下载、转码与锁屏动态播放仍需真机验证。
- 用户已在 iPhone 16 Pro 确认首版可以显示全屏封面，但清晰度不足，且歌曲 `1404596131` 未播放动态封面。本机登录浏览器实测该歌曲的普通 API 与 EAPI 均返回 200 和视频地址；下载原片经 ffprobe 确认为 H.264、896 × 896、24 fps、4 秒、567655 字节；2048 尺寸的封面请求实际返回 2048 × 2048 图片。该结果确认素材存在，尚不能证明手机端失败发生在哪个阶段。高清编码和完整会话请求调整后的双端构建已通过，新版清晰度和动态播放等待真机反馈。

## Xcode 与真机验证清单

以下清单区分已执行的 CI 构建与仍需 Xcode/真机完成的检查。

### GitHub Actions 编译

将功能分支推送到个人 Fork 后，手动运行现有 `build-unsigned.yml`，选择该功能分支。`send_telegram` 默认关闭；保持关闭即可仅在 Actions 保存构建产物。工作流沿用现有的 iOS 和 macOS 构建配置。手动运行功能分支不会创建 GitHub Release。

iOS 产物为未签名 IPA，必须使用有效开发或分发签名后才能安装到 iPhone。编译成功不能替代真机锁屏验证。

本次 [iOS 构建产物](https://github.com/Hurt-In-Dream/MeloX/actions/runs/46789151241/artifacts/15561967589)名称为 `artwork-ios-unsigned`。其中 `MeloX-iOS-unsigned.ipa` 的 SHA-256：

`41b35027075361d967c9b8672176b46975fb3d51ad74dbaf7e99e9e2fa72a1e0`

### iPhone 16 Pro 首轮验证

使用 iOS 26 或以上版本，先测试以下四项，并记录系统版本、歌曲链接及实际结果：

1. 播放普通歌曲并开启功能，锁屏后点按封面展开，观察静态封面是否采用全屏布局。
2. 登录网易云，播放在官方客户端具有 Live Cover 的同一首歌曲，观察锁屏是否显示动态画面。
3. 连续快速切换三首歌曲，暂停并继续，确认封面属于当前歌曲且不会重复闪烁。
4. 在锁屏展示后关闭开关，确认全屏素材被移除，普通封面和播放控制保持正常。

若第二项未显示动态画面，提供歌曲链接、现象和 `NowPlayingArtwork` / `AnimatedArtwork` 类别的日志即可继续定位；请勿提供账号 Cookie 或密码。首轮不需要其他音乐软件安装包。

### 完整验证

- [x] GitHub Actions 使用 Xcode 27.1 完成 iOS Release 真机目标构建及未签名 IPA 打包。
- [x] GitHub Actions 完成 macOS Release 构建及未签名 DMG 打包。
- [ ] 使用项目要求的 Xcode 27.1+，构建 MeloX 的 Debug、Release 和 iOS 模拟器版本；检查新 Swift 文件自动加入 Target，且没有新增编译警告。
- [ ] 构建 MeloX Desktop，确认新增 UIKit/MediaPlayer 能力没有进入 macOS Target。
- [ ] 在 iOS 26 真机检查默认关闭、打开、关闭、重启持久化、恢复默认设置，以及中英文文本。
- [ ] 使用确有 Live Cover 的网易云歌曲，检查登录查询返回 `data.videoPlayUrl`，且视频先保存到沙盒，再提供给系统。
- [ ] 使用没有 Live Cover 的真实歌曲和未登录状态，检查静态预览、MP4 生成、3:4 比例、文件可播放性、时长及文件大小。
- [ ] 使用横向或带旋转元数据的实际动态封面，检查中心裁切和方向，确认转码输出为 1440 × 1920；原片直接复用时保持正确的 3:4 比例。
- [ ] 检查快速 A → B → A、连续切歌、下载中关闭开关、编码中停止播放，确认不存在旧封面覆盖或残留临时文件。
- [ ] 检查系统重复请求同一视频时只有一个素材任务；从缓存恢复时不重复下载或编码。
- [ ] 在调试器中比较动画对象身份，确认进度、歌词、暂停/继续和队列同步不会重新构造对象。
- [ ] 检查播放队列结束和无法恢复的播放错误会移除动画键；关闭开关和切到无封面歌曲后同样移除。
- [ ] 检查停止后恢复播放，确认已有动画对象可继续使用；普通暂停不清空对象。
- [ ] 用实际歌曲填充超过缓存上限，确认较旧文件被清理，当前封面文件仍可访问；检查应用异常退出后的未完成文件清理。
- [ ] 检查断网、接口 301/服务错误、失效视频链接、视频损坏、超大视频、磁盘空间不足，确认普通封面和播放控制继续可用，失败可从 OSLog 查看。
- [ ] 检查锁屏展开/收起、控制中心、迷你播放器和 CarPlay，确认普通封面与元数据正常。
- [ ] 检查低电量、减少动态效果、关闭自动播放动画图片等系统设置，确认系统可以使用静态预览且应用不会持续重复请求素材。
- [ ] 使用 Instruments 检查 CPU、内存、后台能耗及下载请求次数，确认图像处理和视频编码未在 MainActor 执行。

原工程不支持在 iOS 26 以下设备运行。低版本兼容性应在独立的最小验证工程中检查新增能力的可用性边界，不能通过修改 MeloX 部署目标宣称支持旧系统。
