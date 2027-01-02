<p align="center">
  <img src="myYouTbubeDownloader/icon.png" width="160" alt="MyYouTubeDownloader 图标">
</p>

# MyYouTubeDownloader

[English](README.md) · 简体中文

基于 SwiftUI 和 `yt-dlp` 的 macOS 下载工具。支持批量下载视频、提取 MP3、浏览 YouTube 订阅和每日定时下载。

![版本](https://img.shields.io/badge/version-3.3.5-blue.svg)
![平台](https://img.shields.io/badge/platform-macOS-lightgrey.svg)

## 功能

- 在同一个窗口管理下载队列、定时下载和 YouTube 订阅。检查器显示选中项目的详情、进度和日志。
- 每行粘贴一个链接，最多同时执行三个下载。可以批量开始、放弃或删除任务。
- 支持视频和 MP3，封面可用时会嵌入 MP3。支持小红书、微信视频号、抖音和哔哩哔哩的分享文案。
- YouTube 订阅可以选择 **Chrome Cookie** 或 **Google OAuth**，支持过去 **12、24、36、48 小时**的筛选范围，也可以逐条入队或一键下载已确认的视频。
- 应用运行时可以每日定时检查订阅。当天错过的任务可在当天补跑，并使用原定时间作为筛选窗口的结束时间。
- 输出文件重名时会添加数字后缀。精确的发布时间可用于生成类似 `3H_` 的文件名前缀。
- 获取日志可以复制，包含筛选窗口、视频的时间来源以及筛选结果。

## 安装要求

- macOS 15.6 或更新版本。
- 安装 `yt-dlp` 和 `ffmpeg`。

  ```bash
  brew install yt-dlp ffmpeg
  ```

- Chrome Cookie 订阅来源和 YouTube 下载使用 Chrome 的 YouTube 登录状态。Google OAuth 订阅来源需要 Google Cloud 桌面 OAuth 客户端，并在该客户端所属项目启用 YouTube Data API v3。
- 微信视频号下载依赖 Chrome 中的腾讯元宝登录。抖音支持匿名解析，在 Chrome 登录抖音可降低触发验证的概率。
- 从源码运行时，用 Xcode 打开 `myYouTbubeDownloader.xcodeproj` 并按 **⌘R**。

程序会在 Homebrew、系统路径、Python 框架目录和 Shell 的 PATH 中查找 `yt-dlp`。

## 使用方法

### 下载

1. 打开 **下载**，点击 **添加链接** 或按 **⌘L**。
2. 每行粘贴一个链接，选择 **视频** 或 **MP3**。也可以直接粘贴小红书、微信视频号、抖音和哔哩哔哩的分享文案。支持 `xhslink.com`、`weixin.qq.com/sph/…`、`v.douyin.com` 和 `b23.tv` 等链接。
3. 用 **⌘** 或 **Shift** 选中多个任务，在工具栏或右键菜单选择 **开始**、**放弃** 或 **删除**。**开始全部**会启动待开始和已放弃的任务。
4. 在 **检查器** 查看任务日志、重试失败任务，或在 Finder 显示已保存的文件。

成品保存到 **下载** 文件夹。放弃和删除任务会清理对应的临时下载文件，已经保存的成品会保留。

### YouTube 订阅

1. 打开 **YouTube 订阅**，选择订阅来源、时间范围和 **MP3** 或 **MP4**。
2. 点 **刷新** 浏览结果，或点视频右侧的添加按钮逐条入队。**一键下载**会抓取并筛选订阅，把已确认的视频加入队列，并在有空闲下载位置时自动开始。
3. 点 **获取日志** 查看或复制筛选细节。收起检查器时也能打开日志。
4. 用 **继续检查** 处理待检查项目，或用 **重试失败项** 再查未能确认的详情。两种操作都使用原来的时间窗口。

**订阅来源**会保存，手动刷新、一键下载和定时订阅检查共用这个设置。

- **Chrome Cookie** 是默认来源。程序通过 yt-dlp 使用 Chrome 登录状态，读取 YouTube 网页的「订阅内容」。可在 **更多操作 → YouTube Data API 设置**中保存 API Key，以便批量查询公开视频详情。也可以按 **⌘,** 打开同一个设置窗口，点 **验证密钥** 检查配置。API 缺少详情或请求失败时，这个来源会交给 yt-dlp 补查。
- **Google OAuth** 通过 YouTube Data API 读取你订阅的频道，再逐个检查频道的公开上传列表。选中此来源后打开 **授权设置**。在 Google Cloud 创建 **桌面应用** OAuth 客户端，并在同一项目启用 YouTube Data API v3。导入下载的客户端 JSON，点 **连接 YouTube**，在浏览器授予只读权限。实际的媒体下载由 yt-dlp 执行。 [Google 桌面应用 OAuth 指南](https://developers.google.com/identity/protocols/oauth2/native-app)

OAuth 模式下，如果 API 请求失败，程序会报获取失败。如果请求成功，但部分视频详情缺失或无法使用，对应视频会出现在 **重试失败项** 中。

成功更换 OAuth 客户端或授权会清空当前的订阅结果。**清除本机授权**会从 macOS 钥匙串移除刷新令牌，并保留导入的客户端。随后可在同一个面板连接 YouTube。

同一个时间窗口里，两种来源可能返回不同的视频。创作者可以公开上传视频，同时选择将视频排除在订阅动态之外。频道更新频繁时，YouTube 的订阅动态也可能不再显示较早的上传。想逐个检查订阅频道的近期公开上传，可以选择 **Google OAuth**。 [YouTube 上传设置](https://support.google.com/youtube/answer/7457584?hl=zh-Hans) · [订阅动态说明](https://support.google.com/youtube/answer/7280745?hl=zh-Hans)

两种方式都留出三天缓冲来预筛明显过旧的候选，每轮最多检查 **75 条视频详情**。最终筛选使用同一套时间规则，包含窗口起止时刻。只有日期的视频需要整个 UTC 日期都在窗口内。尚未开播的首播会被排除，待检查项目可继续处理。

<details>
<summary>OAuth 回调与扫描日志</summary>

授权时，应用临时监听 macOS 分配的 `127.0.0.1` 端口，回调路径是 `/oauth2/callback`。等待回调的上限是 180 秒，每个传入连接的上限是 5 秒。

OAuth 最多并行检查六个频道的上传列表。每检查十个列表以及全部完成时，获取日志都会显示进度。订阅频道和上传列表页数会影响刷新耗时。

</details>

### 定时下载

展开下载队列上方的 **定时下载**，设置每天的执行时间、筛选范围和下载格式。标题栏显示下次执行时间或关闭状态，也可以查看上次结果。将时间改到当天稍晚时，可能在当天再执行一次。程序会为本轮确认的视频自动排队下载，待检查视频和详情失败项保留在订阅页。

## 隐私与本机存储

- **Google 凭据**存放在 macOS 钥匙串，包括可选的 YouTube Data API Key、导入的 OAuth 客户端配置和定时任务所用的刷新令牌。
- 程序通过 `--cookies-from-browser chrome` 让 yt-dlp 读取 **Chrome 会话**。下载媒体时使用应用提供的参数并忽略外部 yt-dlp 配置。腾讯元宝和抖音的内置解析会临时复制 Chrome Cookie 数据库及可用的附属文件，并在读取后尝试清理副本。抖音使用独立的持久化 WebKit 数据存储。
- **下载暂存**位于目标目录内，以隐藏文件夹 `.myYouTubeDownloader-<UUID>` 保存。保存失败时，未移出的文件可能留在其中。订阅子进程的输出和诊断使用独立的系统临时目录，程序会在进程处理结束后尝试删除。

## 项目结构

| 文件 | 用途 |
| --- | --- |
| `myYouTbubeDownloaderApp.swift`、`ContentView.swift` | 应用窗口、侧边栏、工具栏和检查器 |
| `DownloadQueue.swift`、`DownloadFiles.swift` | 下载队列、并发、暂存和输出文件 |
| `SubscriptionsView.swift`、`SubscriptionFetcher.swift` | 订阅页面、日志、候选获取、详情检查和重试 |
| `YouTubeDataAPI.swift`、`YouTubeAPISettings.swift` | 视频详情请求和 API Key 设置 |
| `YouTubeOAuth.swift`、`YouTubeOAuthCallback.swift`、`YouTubeOAuthSettingsView.swift` | Google 授权、回调、钥匙串存储和授权设置 |
| `YouTubeOAuthSubscriptions.swift` | 获取订阅频道及近期公开上传 |
| `SubscriptionSchedule.swift`、`VideoPublication.swift` | 定时调度、发布时间解析和窗口筛选 |
| `ChromeCookieStore.swift`、`WeChatChannels.swift`、`DouyinResolver.swift` | 浏览器会话、视频号和抖音解析 |
| `YtDlpLocator.swift` | 查找 yt-dlp |
| `Info.plist`、`project.pbxproj` | 应用包、部署目标和版本号 |

## 常见问题

- **下载失败**。在 **下载 → 检查器** 中查看 **下载日志**。如果保存失败并留下暂存文件，日志会显示目录位置。
- **Chrome Cookie 模式或 YouTube 下载要求登录**。在 Chrome 打开 YouTube 确认登录状态。如果日志报告 Cookie 数据库被锁定，退出 Chrome 后再试。
- **YouTube 登录 Cookie 失效**。使用 Chrome Cookie 抓取订阅失败或返回空列表，或者 YouTube 下载失败且尚无媒体产出时，如果 Chrome 有普通浏览窗口，程序会自动刷新 YouTube「订阅内容」标签页，没有该标签页时会打开它。随后等待 5 秒重新读取 Cookie 并重试，仍需重试时再等 20 秒。若警告持续出现，请在 Chrome 确认已登录，并检查能否打开订阅页或播放该视频。
- **Chrome 自动刷新未完成**。macOS 首次提示时，允许应用控制 Google Chrome。也可以在 **系统设置 → 隐私与安全 → 自动化** 中管理权限。Chrome 未运行或未获控制权限时，程序仍会重新读取 Cookie 并重试。
- **Google OAuth 授权被拒绝**。如果项目是处于测试状态的外部应用，在 **Google Auth Platform → 受众 → 测试用户** 添加要授权的 Google 账号，再重新连接。 [Google 受众设置](https://support.google.com/cloud/answer/15549945?hl=zh-Hans)
- **已保存的 OAuth 授权过期**。打开 **授权设置**，点 **重新授权**。处于测试状态的外部项目，其授权和刷新令牌会在七天后过期。 [Google 测试模式说明](https://support.google.com/cloud/answer/15549945?hl=zh-Hans)
- **等待 Google 授权超时**。从 **授权设置** 重新发起连接，并在三分钟内完成浏览器登录和同意授权。
- **OAuth 已连接，刷新时显示 YouTube Data API v3 未启用**。在桌面 OAuth 客户端所属的 Google Cloud 项目启用 API，再刷新订阅。 [YouTube Data API v3](https://console.cloud.google.com/apis/library/youtube.googleapis.com)
- **YouTube Data API 配额已用完**。查看当前 API Key 或 OAuth 客户端所属项目的配额。YouTube Data API 请求按项目计入配额，等配额重置后重试。 [YouTube Data API 配额](https://developers.google.com/youtube/v3/determine_quota_cost?hl=zh-cn)
- **订阅结果不完整**。打开 **获取日志** 查看时间来源和筛选结果。点 **继续检查** 处理尚未查询详情的视频，或点 **重试失败项** 补查未能确认的详情。
- **微博或小红书下载失败**。程序先尝试公开请求，失败后再试 Chrome 登录会话，可在下载日志查看回退情况。
- **哔哩哔哩返回 HTTP 412**。程序会通过直连重新请求。
- **微信视频号下载失败**。在 Chrome 登录腾讯元宝。macOS 可能提示允许读取 `Chrome Safe Storage`。如果日志提示元宝登录失效，在 Chrome 重新登录后重试。
- **抖音要求登录或验证**。按页面提示在 Chrome 登录抖音，或稍后再试。
- **错过了定时任务**。应用启动或电脑唤醒时会检查，当天错过的任务可在当天补跑。

每个下载任务保留最近 500 行日志，订阅获取日志在当前会话保留最近 1,000 行。

## 版本历史

### v3.3.5（当前）

- yt-dlp 报告 YouTube 登录 Cookie 失效并需要重试时，程序会在已打开的 Chrome 普通窗口内自动刷新「订阅内容」页面。首次刷新可能需要 macOS 的「自动化」授权。

### v3.3.4

- YouTube 下载失败、yt-dlp 报告登录 Cookie 失效且还没有生成媒体文件时，程序等 5 秒重新读取 Chrome Cookie 并重试。需要再次重试时，再等 20 秒。

### v3.3.3

- 新增 Chrome Cookie 和 Google OAuth 订阅来源切换。OAuth 通过 YouTube Data API 读取授权账号的订阅频道和近期公开上传。

### v3.3.2

- 订阅抓取报告 Chrome Cookie 失效并且失败或返回空列表时，分别等待 5 秒和 20 秒重新读取。仍无法确认登录状态时提示刷新 Chrome 的 YouTube 订阅页。

### v3.3.1

- 识别 yt-dlp 的 YouTube 登录 Cookie 失效警告。遇到空列表时重新读一次 Cookie，持续失败时显示登录错误。

[查看更早的版本记录](README.md#-version-history)

## 许可证

MIT License.
