<p align="center">
  <img src="myYouTbubeDownloader/icon.png" width="160" alt="MyYouTubeDownloader icon">
</p>

# MyYouTubeDownloader

English · [简体中文](README.zh-CN.md)

A native macOS download manager built with SwiftUI and powered by `yt-dlp`. Paste links to download video or extract MP3 audio, browse recent YouTube subscriptions, and schedule daily subscription downloads.

![Version](https://img.shields.io/badge/version-3.3.5-blue.svg)
![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg)

## ✨ Features

- **One Mac window** brings together the download queue, its schedule controls, and YouTube subscriptions. The collapsible inspector shows details, progress, and logs for the selected item.
- **Batch queue** accepts one link per line and runs up to three downloads at once. Select multiple items to start, abandon, or remove them together. Completed items are available for the current session.
- **Video and MP3** output supports thumbnail embedding for MP3 when a thumbnail is available. Weibo short links can be expanded automatically, and Bilibili links are retried over a direct connection when the server rejects the request.
- **Share text**: paste the whole share message instead of the raw link. Xiaohongshu notes, WeChat Channels posts, Douyin videos (including `v.douyin.com` short links), and Bilibili videos (including `b23.tv` short links) are recognized automatically. When the message spans several lines and one of them holds a link, the remaining lines are treated as description text rather than separate tasks.
- **Subscription browsing** supports Chrome Cookie and Google OAuth, 12-, 24-, 36-, and 48-hour windows, per-video queueing, and one-click download of confirmed results.
- **Scheduled downloads** can run daily while the app is running, including with its window closed. A missed run can catch up later the same day, using the original scheduled time as the filter reference.
- **File protection** keeps existing files on name collisions and adds a numeric suffix to the new file. Exact publication times can produce an elapsed-hours filename prefix such as `3H_`.
- **Fetch diagnostics** show the time window, each checked video's publication-time source and filter result, and yt-dlp messages in a copyable viewer.

## 🛠 Requirements and installation

- macOS 15.6 or later.
- `yt-dlp` for extraction and downloads, and `ffmpeg` for media merging and MP3 conversion. Both are available through Homebrew.

  ```bash
  brew install yt-dlp ffmpeg
  ```

- Google Chrome signed in to YouTube for downloads and for the Chrome Cookie subscription mode. For Google OAuth subscriptions, use a Google Cloud desktop OAuth client with YouTube Data API v3 enabled. Chrome must also be signed in to Tencent Yuanbao for WeChat Channels downloads. Douyin downloads work without a Chrome session, but signing in to Douyin in Chrome lowers the chance of a rate-limit challenge.
- Xcode to build from source. Open `myYouTbubeDownloader.xcodeproj` and press **⌘R**.

The app looks for `yt-dlp` in Homebrew locations, system locations, installed Python framework versions, and the shell's PATH.

## 🚀 Usage

### Downloads

1. Open **下载** (Downloads), then click **添加链接** (Add Links) or press **⌘L**.
2. Paste one or more links, one per line, and choose **视频** (Video) or **MP3**. For Xiaohongshu, WeChat Channels, Douyin, and Bilibili videos, you can also paste the share text. Bilibili supports BV/AV video URLs and `b23.tv` short links, Xiaohongshu supports note URLs and `xhslink.com` short links, WeChat Channels supports `weixin.qq.com/sph/...` share links, and Douyin supports `douyin.com/video/...` URLs and `v.douyin.com` short links.
3. Select rows with **⌘** or **Shift**, then use **开始** (Start), **放弃** (Abandon), or **删除** (Delete) above the table or in the context menu. **开始全部** starts ready and abandoned items.
4. Use the **检查器** (Inspector) to see a selected item's log, retry a failed item, or reveal its output in Finder.

Files are saved to `Downloads`. Abandoning a task clears its temporary download files and keeps the row available to start from the beginning. Deleting a row also clears its temporary download files. Both actions preserve files already saved to `Downloads`. The app uses its own yt-dlp arguments for media downloads and skips the user's yt-dlp config files for those commands.

### YouTube subscriptions

1. Open **YouTube 订阅**, choose a time range, then select **MP3** or **MP4** at the top of the page. The format applies to both individual additions and one-click downloads.
2. Click **刷新** (Refresh) to browse results. Use the row's add button to queue a video. **一键下载** (One-Click Download) fetches and filters subscriptions, queues the confirmed videos, and starts downloads automatically as slots become available.
3. Click **获取日志** (Fetch Log) beside the time selector to view or copy the details. This button is available with the inspector collapsed.
4. Use **继续检查** (Continue Checking) for pending items or **重试失败项** (Retry Failed Items) for details that could not be confirmed. Both keep the original time window.

**订阅来源** (Subscription Source) is saved and applies to manual refresh, one-click downloads, and scheduled subscription checks.

- **Chrome Cookie** is the default. It uses yt-dlp and your Chrome session to read the YouTube Subscriptions page. Save an optional YouTube Data API v3 key under **更多操作 → YouTube Data API 设置** (More Actions → YouTube Data API Settings), or open the same settings with **⌘,**. **验证密钥** (Verify Key) checks the saved key. The app uses yt-dlp for missing details and when the API request fails.
- **Google OAuth** gets your subscribed channels through the YouTube Data API and checks each channel's uploads playlist for recent public videos. Select this source and open **授权设置** (Authorization Settings). Create a Desktop app OAuth client in Google Cloud and enable YouTube Data API v3 in the same project. Import the downloaded client JSON, click **连接 YouTube** (Connect YouTube), and grant read-only access in your browser. Actual media downloads use yt-dlp. [Google desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app)

In OAuth mode, a failed API request is reported as a fetch error. When the API responds successfully and some videos have missing or unusable details, those videos appear under **重试失败项** (Retry Failed Items).

Successfully changing the OAuth client or authorization clears the current subscription results. **清除本机授权** (Clear Local Authorization) removes the refresh token from macOS Keychain and keeps the imported client. You can then connect again from the same settings.

The two sources can return different videos for the same time window. A creator can publish a public video on their channel and choose to omit it from the Subscriptions feed. YouTube also notes that older uploads from channels that post often can drop out of the feed. Use **Google OAuth** when you want to check subscribed channels for recent public uploads. [YouTube upload settings](https://support.google.com/youtube/answer/7457584) · [Subscriptions feed behavior](https://support.google.com/youtube/answer/7280745)

Both sources screen out clearly older candidates with a three-day buffer and check up to **75 video details per pass**. They use the same final time filter, which includes both ends of the elapsed-time window. A date without a time counts only when its entire UTC day falls inside the window. Future premieres are excluded. Pending items stay visible for continuation.

<details>
<summary>OAuth callback and scan diagnostics</summary>

During sign-in, the app temporarily listens on `127.0.0.1` at a port chosen by macOS, with the path `/oauth2/callback`. The callback wait lasts up to 180 seconds, with a five-second limit per incoming connection.

OAuth checks up to six channel upload lists in parallel. The fetch log reports progress every ten lists and at completion. The number of subscribed channels and playlist pages affects how long a refresh takes.

</details>

### Scheduled downloads

The **定时下载** (Scheduled Downloads) section above the queue in **下载** (Downloads) starts collapsed. Its header shows the next scheduled time or whether scheduling is off. Expand it to enable scheduling, choose the daily time, shared subscription range, and output format, or check the last run. Moving the schedule later in the same day can schedule another run that day. Scheduled runs automatically start downloads for confirmed videos as slots become available. Pending videos and failed detail lookups remain available in the subscription view.

## Privacy and local storage

- **Google credentials** are stored in macOS Keychain. This includes the optional YouTube Data API key, the imported OAuth client configuration, and the OAuth refresh token used for scheduled runs.
- **Chrome sessions** are read by yt-dlp when the app passes `--cookies-from-browser chrome`. Video and audio downloads use the app's yt-dlp options and ignore external yt-dlp configuration. For native Yuanbao and Douyin lookups, the app temporarily copies the Chrome Cookie database and any available companion files, then attempts to remove the copy after reading it. Douyin's web view uses a separate persistent WebKit data store.
- **Download staging** uses a hidden `.myYouTubeDownloader-<UUID>` folder inside the destination directory. Unmoved files can remain there if saving fails. Subscription subprocess output and diagnostics use a separate system temporary directory that the app attempts to remove when the process wrapper exits.

## 🏗️ Project structure

| File | Responsibility |
| --- | --- |
| `myYouTbubeDownloaderApp.swift` | SwiftUI window and shared workspace state |
| `ContentView.swift` | Sidebar, toolbar, download queue view, and inspector |
| `DownloadQueue.swift` | Task states, concurrency, process execution, and progress |
| `DownloadFiles.swift` | Staging, structured yt-dlp output, and collision-safe file placement |
| `SubscriptionsView.swift` | Subscription, fetch log, and scheduled download interfaces |
| `SubscriptionFetcher.swift` | Lightweight feed scan, bounded detail checks, continuation, and retry |
| `YouTubeDataAPI.swift` and `YouTubeAPISettings.swift` | Batched public metadata lookups and Keychain settings |
| `YouTubeOAuth.swift` and `YouTubeOAuthCallback.swift` | Desktop authorization, local callback, and Keychain storage |
| `YouTubeOAuthSettingsView.swift` | OAuth client import and authorization controls |
| `YouTubeOAuthSubscriptions.swift` | Subscribed-channel discovery and recent public uploads |
| `SubscriptionSchedule.swift` | Daily scheduling, wake catch-up, and run status |
| `VideoPublication.swift` | Timestamp parsing and time-window decisions |
| `XiaohongshuLink.swift` | Xiaohongshu note and short-link recognition |
| `WeChatChannelsLink.swift` | WeChat Channels share-link recognition |
| `WeChatChannels.swift` | Two-hop resolution into a signed CDN media address |
| `DouyinLink.swift` | Douyin video, share-page, and short-link recognition |
| `DouyinResolver.swift` | Off-screen web view resolution into a signed CDN media address |
| `ChromeCookieStore.swift` | Chrome cookie decryption for the Yuanbao and Douyin sessions |
| `BilibiliLink.swift` | Bilibili video, short-link, and part recognition |
| `ShareLink.swift` | Link extraction from pasted share text |
| `YtDlpLocator.swift` | yt-dlp executable discovery |
| `Info.plist` and `project.pbxproj` | Bundle settings, deployment target, and version |

## 📝 Version History

### v3.3.5 (Current)

- When yt-dlp reports invalid YouTube account cookies and the app needs to retry, it automatically refreshes the Subscriptions page in an open regular Chrome window. The first refresh may prompt for macOS Automation permission.

### v3.3.4

- YouTube downloads retry when yt-dlp reports invalid account cookies, the process fails, and no media file has been produced. The app rereads Chrome cookies after waiting five seconds, then waits another 20 seconds before the final retry if needed.

### v3.3.3

- Added a subscription source selector for Chrome Cookie and Google OAuth. OAuth uses the YouTube Data API for the selected account's subscribed channels and recent public uploads.

### v3.3.2

- When YouTube subscription fetching reports invalid account cookies and fails or returns no entries, the app waits 5 seconds before reading the Chrome cookies again. It waits another 20 seconds before the final retry. If the session still cannot be confirmed, the app prompts the user to refresh YouTube's Subscriptions page in Chrome.

### v3.3.1

- **Rotated-cookie detection**: when YouTube rotates the Chrome account cookies during a subscription fetch, yt-dlp still exits with status 0 and an empty list. The app now reads yt-dlp's cookie warning, re-reads the Chrome cookies and retries once, then reports an actionable error instead of treating the failure as "no new videos".

### v3.3.0

- Moved scheduled downloads into a collapsible section above the download queue. Schedule settings, run status, and controls for pending or failed subscription checks are available alongside the queue.
- The sidebar now has two entries, **下载** (Downloads) and **YouTube 订阅** (YouTube Subscriptions). Existing schedule preferences carry over.
- Refreshed the application icon with a metallic dark badge and an orange download arrow, and updated the icon shown in this README.

### v3.2.2

- Added a separate log window for each download, a button to copy logs, and a toolbar button to quit the app.
- Improved support for multiline share messages and changed Bilibili retries to request a new connection when the first attempt fails.
- Moved the Douyin web view to a dedicated data store that persists across launches.

### v3.2.1

- **Signed URL refresh actually runs**: a signed address expires, so a failed download is retried once with a freshly resolved address. The retry is now gated on whether any media file was actually produced, because the metadata file written before the download used to make the staging directory look non-empty and blocked the retry.
- **Douyin session storage**: this release used a non-persistent WebKit data store.
- **Stable queue identity**: the Douyin deduplication key now checks the host and the `/video/<id>` path, so a numeric URL on another site is no longer treated as the same task.
- **Cancelling during resolution**: abandoning a task while its link is being resolved now keeps the abandoned state and cleans up its staging directory, and the Douyin polling loop stops immediately instead of waiting out its timeout.
- **Collision-free retries**: re-running a batch that partly succeeded reuses files already saved instead of writing `Part 1 (2).mp4`.
- **Byte-based file names**: titles are truncated by UTF-8 bytes rather than character count, so emoji-heavy titles no longer exceed the file-system limit.
- **Clearer keychain error**: an unauthorized Chrome keychain read now points at the keychain prompt instead of suggesting Full Disk Access, which was not the cause.

### v3.2.0

- **Douyin support**: Douyin links (`douyin.com/video/...`, `iesdouyin.com/share/video/...`) and short links (`v.douyin.com/...`) can be downloaded like any other source. The whole share text can be pasted and the link is extracted from it.
- **Signature handled by Douyin's own script**: the Douyin detail API signs every request with an `a_bogus` value that its front-end JavaScript computes per request, so there is no static way to call it. The app therefore runs the page in an off-screen web view, lets Douyin compute the signature, and reads the signed media address back out of the page. The yt-dlp Douyin extractor cannot be used for this, because it still expects the signature to be missing.
- **Chrome session reused when available**: the Douyin cookies are read from Chrome the same way the WeChat Channels support does, which makes the site less likely to challenge the request. The video information is public, so a missing or unreadable Chrome session does not stop the download.
- **Cover art for MP3**: the cover image is injected through a generated info file, which lets yt-dlp skip the extractor and embed the cover into the MP3.
- **Consistent naming**: the publish time returned by the Douyin API is used for the same `NH_` prefix that other sources use.
- **Signed URL refresh**: a signed address expires, so a failed download is retried once with a freshly resolved address.
- **WeChat Channels support**: WeChat Channels share links (`weixin.qq.com/sph/...`) can now be downloaded like any other source. The share text can be pasted directly and the link is extracted from it.
- **Two-hop resolution**: a Channels link is first translated by the Yuanbao API into a playable address carrying a temporary credential, then that address is exchanged with the Channels feed API for a signed CDN media URL. Both hops run inside the app, so no extra tooling is needed.
- **Native Chrome cookie access**: the app reads the Yuanbao session from a temporary copy of Chrome's Cookie database and sends the required cookies to Yuanbao.
- **Actionable session errors**: the Yuanbao API rejects anonymous requests and reports an expired token as HTTP 401. The app now reads that error body instead of only checking the status code, so an invalid login state is reported as "腾讯元宝登录状态已失效" rather than a generic failure, and the HTTP status is included in any other error.
- **Signed URL handling**: the CDN rejects requests without the matching `User-Agent` and `Referer`, so both are sent with the download. The signed address is fetched immediately after it is issued, and the title is used for the output name so the long signature never leaks into the file name.

### v3.1.0

- **Xiaohongshu support**: Xiaohongshu note links (`xiaohongshu.com/explore/...`, `xiaohongshu.com/discovery/item/...`) and short links (`xhslink.com/aom/...`) are recognized, and the whole share text can be pasted instead of the bare link. The host is normalized to `www.xiaohongshu.com` so the yt-dlp note extractor matches, and the download uses `--no-playlist` to keep a single note.
- **Bilibili share text and short links**: `bilibili.com/video/BV...`, `av` numbers, and `b23.tv` short links are extracted from pasted share text, and the queue key keeps the `p=` part so a selected sub-part is downloaded separately.
- **Per-site request strategy**: Xiaohongshu and Weibo are requested anonymously first and fall back to the Chrome session only when the public request fails, while Bilibili retries over a direct connection without cookies after the first failure. Each fallback is written to the download log.
- **Queue deduplication**: Xiaohongshu and Bilibili links now use a stable site-and-ID key, so the same note or video is not queued twice.

### v3.0.1

- **Site-aware download requests**: the Chrome cookie flag is now applied per attempt instead of always. YouTube and other sites keep using the Chrome session, while Weibo links are first requested anonymously and only fall back to the Chrome session when the public request fails.
- **Bilibili HTTP 412 recovery**: when Bilibili answers with `HTTP Error 412`, the app retries the download without cookies over a direct connection (`--proxy ""`), which avoids the blocked request path.
- **Weibo redirect parsing**: the `passport.weibo.com` redirect target is now read as a proper query parameter and accepted only when it points at an HTTP(S) Weibo address, so the download no longer receives the visitor page.
- **Reliable error output**: the process wrapper waits briefly for the final stderr lines before closing the pipe, so the last yt-dlp error is no longer dropped from the download log.

### v3.0.0

- **Native workspace** unifies downloads, YouTube subscriptions, and scheduled downloads. The download queue supports bulk paste, live progress, and a collapsible inspector.
- **Subscription filtering** uses a fixed elapsed-time window, validates publication metadata, and handles scheduled premieres and date-only entries.
- **Bounded fetches and detailed logs** pre-screen clearly older feed entries, check up to 75 details per pass, and support separate continuation and retry. The fetch log is accessible directly from the subscription page.
- **Daily scheduling** supports same-day catch-up after wake, persisted schedule settings, and next-run and last-run status.
- **Safer downloads** invoke yt-dlp directly, identify finished files through structured output, and preserve existing files on name collisions. Queue deduplication applies to live work, with completed downloads shown for the current session.

### v2.6.7

- **Download Fix (`Sign in to confirm you're not a bot`)**:
  - Replaced `player_client=android` with `--cookies-from-browser chrome` in the download command.
  - yt-dlp skips the `android` client whenever cookies are supplied (`Skipping client "android" since it does not support cookies`), so the request stayed anonymous and YouTube answered with the bot-check error.
  - Chrome cookies are optional only on paper: every client that accepts cookies (default, tv, ios, web_safari, mweb) still hit the n challenge failure, so no cookie-free path works at the moment.
- **Player JS Variant Fix (`Requested format is not available`)**:
  - Added `--extractor-args "youtube:player_js_variant=tv"` to the download command.
  - The `main` player script breaks the bundled `yt-dlp-ejs` 0.8.0 solver (`a.addOnDisposeCallback is not a function`). Under the SABR-only streaming experiment that leaves every format without a URL, and yt-dlp aborts with `Requested format is not available`.
  - Both Deno and Node runtimes fail identically, and `yt-dlp-ejs` 0.8.0 is already the latest release, so the player script itself has to be switched. The `tv` variant parses correctly and returns the full format list (up to 1080p).

### v2.6.6
- **Subscription Timestamp Fix**:
  - Added `--ignore-no-formats-error` to the batch video detail fetcher.
  - YouTube's SABR-only streaming experiment broke the `mweb` client: its n challenge could not be solved (the local Deno runtime fails on YouTube's player script with `a.addOnDisposeCallback is not a function`), so all https format URLs were skipped and only storyboard thumbnails remained.
  - yt-dlp then aborted with `Requested format is not available` and emitted **zero** JSON lines, which stripped `timestamp` / `upload_date` from every video and made the time-range filter discard the entire subscription list.
  - With this flag yt-dlp still emits the metadata JSON when no downloadable format exists.
- **Publish Date Fix**:
  - Removed the `epoch` fallback from publish-date resolution.
  - yt-dlp defines `epoch` as `int(time.time())` (the extraction moment), not the publish time — even for decade-old videos it equals "now".
  - Keeping it made every timestamp-less video look like it was published just now, letting stale videos slip through the time-range filter.

### v2.6.5

- Version-only release.

### v2.6.4
- **Subscription Fetch Fix**:
  - Switched subscription feed fetcher from default `web` client to `mweb` (mobile web) client.
  - Fixes "The page needs to be reloaded" error that occurred when YouTube's web client rejected cookie-based requests.
  - Added `--flat-playlist` flag so the subscription feed returns one JSON object per video (instead of attempting to fetch each video's formats).
- **Batch Detail Fetch Fix**:
  - Switched batch video detail fetcher from `player_client=web` to `player_client=mweb`.
  - Restores `timestamp` / `upload_date` enrichment for subscription videos.
  - Without this, all fetched videos were marked as "no timestamp" and filtered out by the time-range filter, leaving the video list empty (the "开始下载" button and "添加" button were unavailable).

### v2.6.3
- **Publish Date Fix**:
  - Removed `--flat-playlist` flag to fetch complete video JSON in a single call.
  - Now directly parses `timestamp` and `upload_date` from the initial fetch, no longer depends on a secondary detail-fetching step.
  - More reliable and accurate publish time extraction for subscription videos.
- **Info.json Cleanup**:
  - Added `--write-info-json` to download command for manual URL entries.
  - After downloading and renaming, the `.info.json` file is automatically cleaned up in all cases (including MP3 conversions).
- **Date Parsing Improvements**:
  - Added detailed debug logging for date source tracking (timestamp, upload_date, published, etc.).
  - Relaxed future-date correction to allow up to 1 day tolerance (fixes same-day videos being incorrectly marked as future).

### v2.6.2
- **yt-dlp Path Management**:
  - Added `YtDlpLocator` utility class for centralized yt-dlp path detection and caching.
  - Automatically saves detected yt-dlp path to UserDefaults for future use.
  - Dynamic scanning of Python.framework versions instead of hardcoded paths.
  - Falls back to system PATH lookup (`which yt-dlp`) if standard paths fail.
  - Clear error reporting when yt-dlp is not found.
- **Time Filter Fix**:
  - Fixed subscription video time filter mechanism.
  - Videos without timestamps are no longer incorrectly included in results.
  - Detailed logging for videos without timestamps (title, URL, channel, duration).
  - Force-enables detail enrichment for all subscription fetches to ensure timestamps are extracted.
- **Bug Fixes**:
  - Fixed "future date correction" that incorrectly set invalid dates to current time.
  - Fixed yt-dlp path hardcoding in subscription view.
  - Unified yt-dlp path detection across all components.

### v2.6.0
- **One-Click Download**:
  - Added "一键下载" (One-Click Download) button in YouTube subscriptions page.
  - Automatically completes the entire workflow: fetch subscriptions → filter by time range → add all URLs → start download → convert to audio.
  - Uses the time range selected in the UI (12h/24h/36h/48h).
- **Scheduled Download**:
  - Added automatic scheduled download feature in YouTube subscriptions page.
  - Configurable schedule time (default 6:00 AM, adjustable to the minute).
  - Now uses the same time range selector as one-click download (unified source).
  - Full automation: fetch subscriptions → add all URLs → start download → convert to audio, no confirmation required.
  - Real-time status display showing system clock and trigger status.
  - Schedule settings persisted via UserDefaults.
- **Smart File Naming**:
  - Downloaded files automatically prefixed with time difference (e.g., `3H_视频标题.mp4`, `15H_视频标题.mp3`).
  - The prefix number represents the hours between video publish time and current time.
  - Works for both subscription videos (exact publish time) and manually entered URLs (read from video info).
- **Expanded Capacity**:
  - Increased video input slots from 9 to 12.
  - Grid layout updated to 4 columns × 3 rows for better screen utilization.

### v2.4.7
- **Build Fix**:
  - Fixed Xcode warning: Info.plist no longer included in Copy Bundle Resources build phase.
  - Added PBXFileSystemSynchronizedBuildFileExceptionSet to properly exclude Info.plist from bundle resources.

### v2.4.6
- **Performance Improvements**:
  - Batch video detail fetching for subscriptions - all URLs processed in a single yt-dlp call instead of one-by-one.
- **New Features**:
  - Added yellow "开始下载" (Start Download) button in YouTube subscriptions page.
  - Clicking the button closes the subscription window and triggers the main page download.

### v2.4.5
- **Performance Improvements**:
  - Increased video download timeout from 10 minutes to 60 minutes for better handling of large or slow downloads.
- **User Experience**:
  - Improved timeout error messages to reflect the new 60-minute limit.

### v2.4.4
- **Weibo Short Link Support**:
  - Added automatic expansion of Weibo short links (t.cn) to full video URLs.
  - Automatically extracts actual video URLs from Weibo passport redirect pages.
  - Added detailed debug logging for URL processing in UI log panel.
- **Network Security**:
  - Added App Transport Security (ATS) configuration to allow HTTP connections for short link expansion.
  - Disabled SSL certificate verification for short URL redirect handling.
  - Configured custom Info.plist to be properly loaded by the application.
- **Bug Fixes**:
  - Fixed issue where short link expansion was blocked by App Transport Security policy.
  - Fixed Info.plist not being loaded due to auto-generation setting in Xcode project.
  - Fixed log output timing issue where URL processing logs were cleared before display.

### v2.4.2
- **New Features**:
  - Added video duration display in subscription video list and details.
  - Duration is automatically extracted from YouTube API and formatted as MM:SS or HH:MM:SS.
- **Performance Improvements**:
  - Reduced subscription fetch video count from 20 to 10 for faster processing.
  - Increased subscription fetch timeout from 180s to 300s (5 minutes).
- **Bug Fixes**:
  - Fixed timeout issues in subscription fetching.
  - Added timeout protection for video downloads (10 minutes).
  - Improved timeout error messages with detailed troubleshooting suggestions.
  - Fixed potential duplicate completion callback issues.

### v2.4.1
- **Bug Fixes**:
  - Fixed YouTube download failures caused by JS challenge solving issues.
  - Added `--remote-components ejs:github` parameter to automatically download challenge solver scripts.
- **Improvements**:
  - Increased download log retention from 50 to 500 lines for better history tracking.
  - Users can now scroll back to view complete download process information.
  - Enhanced subscription window with batch copy functionality for all video URLs.
  - Added copy button for execution logs in subscription window.

### v2.4.0
- **New Features**:
  - Added text selection support for download logs - users can now select and copy log text.
  - Added Weibo short link support - automatically handles Weibo short links (t.cn) and redirects.
- **Improved Compatibility**:
  - Enhanced yt-dlp path detection - now supports both Python pip and Homebrew installations.
  - Checks multiple installation paths for better compatibility across different setups.
  - Added system PATH detection via `which yt-dlp` command.
- **Bug Fixes**:
  - Fixed URL handling for Weibo videos that redirect through visitor pages.

### v2.2.0
- **UI Optimizations**:
  - Redesigned subscription window layout with two-row header.
  - Reduced window widths for better screen utilization.
  - Three download channels now equally share available height.
  - Added "开始" button for manual fetch control.
- **Improved UX**:
  - Time selection buttons (12h/24h/36h/48h) only change selection, not auto-fetch.
  - Added success notification when adding URL to download slot (auto-dismiss after 2s).
  - Removed empty state placeholder when no video selected.
- **Code Quality**:
  - Added .gitignore for Xcode user state files.
  - Fixed deprecated onChange syntax.

### v2.1.0
- **Expanded Capacity**: Increased from 5 to 9 video input slots.
- **Concurrent Downloads**: Added 3 parallel download channels with independent logs.
- **UI Improvements**:
  - Redesigned button layout with text labels ("查看订阅", "取消下载", "开始下载", "退出应用").
  - Added download records section to track completed downloads.
  - Improved log panel heights for better visibility.
  - Status bar now pushed to bottom of window.
- **Subscription Window**:
  - Fixed crash issues when closing the subscription window.
  - Improved auto-scrolling for execution logs.
  - Better resource cleanup and process management.
- **Stability**: Enhanced thread safety and memory management.

### v2.0.0
- **Major Update**: Rebranded and improved stability.
- **Subscription Management**: Fully implemented YouTube subscription fetching with Chrome cookie support.
- **UI/UX Enhancements**:
  - New subscription window with detailed video information.
  - Improved log display using high-performance `LazyVStack`.
  - Added smooth auto-scrolling for logs.
- **Stability Fixes**:
  - Fixed issues where closing the subscription window might cause the main app to crash.
  - Enhanced thread safety for background processes and UI updates.
  - Added robust process cleanup and resource management.

### v1.6.3
- Added quick exit button for convenient application closure.

### v1.6.1
- Unified versioning.
- Implemented parallel downloading (up to 3 concurrent tasks).
- Redesigned log interface with 3 independent slot windows.
- Enhanced UI with custom blue borders and improved layout.
- Added visual success indicator (Green Checkmark).

### v1.5

### v1.2
- Initial release with batch download support.
- Added MP3 conversion toggle.
- Implemented real-time log viewer.

## ⚠️ Troubleshooting

- **A download fails.** Select the item in **下载** and open **检查器** to read **下载日志** (Download Log). If saving fails and staging files remain, the log identifies their location.
- **The Chrome Cookie source or a YouTube download asks you to sign in.** Open YouTube in Chrome and check the sign-in status. If the log reports a locked cookie store, quit Chrome and try again.
- **YouTube account cookies are invalid.** This applies when a Chrome Cookie subscription fetch fails or returns an empty list, or a YouTube download fails before producing media. If a regular Chrome window is open, the app automatically reloads the YouTube Subscriptions tab or opens it. It then rereads the cookies after five seconds and, if needed, after another 20 seconds. If the warning persists, confirm in Chrome that you are signed in and can open the subscription feed or play the video.
- **Chrome could not be refreshed automatically.** When macOS prompts, allow the app to control Google Chrome. You can also manage this in **System Settings → Privacy & Security → Automation**. The app still rereads Chrome cookies on retry if Chrome is closed or access is denied.
- **Google denies access during OAuth sign-in.** For an External project in Testing, add your Google account under **Google Auth Platform → Audience → Test users**, then reconnect. [Google audience settings](https://support.google.com/cloud/answer/15549945)
- **The saved OAuth authorization expired.** Open **授权设置** and choose **重新授权** (Reauthorize). For an External project in Testing, the grant and refresh token expire after seven days. [Google testing and token limits](https://support.google.com/cloud/answer/15549945)
- **The app timed out waiting for Google authorization.** Start the connection again from **授权设置** and complete sign-in and consent in the browser within three minutes.
- **OAuth connects, but Refresh reports that YouTube Data API v3 is disabled.** In the Google Cloud project that owns the desktop OAuth client, enable the API and refresh the subscription list again. [YouTube Data API v3](https://console.cloud.google.com/apis/library/youtube.googleapis.com)
- **YouTube Data API quota is exhausted.** Check the quota for the Google Cloud project behind the API key or OAuth client in use. YouTube Data API requests count toward that project's quota. Retry after the quota resets. [YouTube Data API quota costs](https://developers.google.com/youtube/v3/determine_quota_cost)
- **Subscription results are incomplete.** Open **获取日志** to see publication metadata, filter decisions, and yt-dlp diagnostics. Use **继续检查** for pending entries and **重试失败项** for failed detail lookups.
- **A YouTube format is unavailable.** Check the yt-dlp error and verify that yt-dlp and ffmpeg are installed. The app uses the `tv` player-script variant for media downloads and requests subscription metadata even when no download formats are available.
- **A Weibo download fails.** The app first requests the video anonymously and then retries with the Chrome session, so the log shows a fallback attempt when the public request is rejected.
- **A Xiaohongshu download fails.** The app first requests the note anonymously and then retries with the Chrome session. The log records the fallback attempt.
- **A Bilibili download is blocked with HTTP 412.** The app retries automatically over a direct connection without cookies. The log records the retry.
- **A WeChat Channels download fails.** Sign in to Tencent Yuanbao in Chrome first. The app reads the Yuanbao session from Chrome's cookie store, so it needs access to the `Chrome Safe Storage` keychain entry; macOS asks for permission once, and granting it permanently avoids the prompt on every download. Unlike Douyin, the Yuanbao API rejects anonymous requests, so the login state is required: a missing credential is reported as "Chrome 中缺少元宝登录凭据", and an expired one as "腾讯元宝登录状态已失效". Sign in to Yuanbao in Chrome again and retry.
- **A Douyin download fails.** Douyin signs its API requests with a value its own front-end script computes, so the app has to load the video page in an off-screen web view to obtain the signed address; a short video normally resolves within a few seconds. If the log reports that the page asked for a login, sign in to Douyin in Chrome and try again; if it reports a human-verification challenge, wait a moment before retrying. A missing Chrome session is not an error on its own, because the video information is public.
- **A pasted share message is not recognized.** Make sure the message contains the full link. Xiaohongshu notes need a `/explore/` or `/discovery/item/` path with a 24-character note ID, Bilibili videos need a `/video/BV...` path or a `b23.tv` short link, WeChat Channels needs a `weixin.qq.com/sph/...` path, and Douyin needs a `douyin.com/video/...` path or a `v.douyin.com` short link.
- **A scheduled run was missed.** The app checks for a missed run on wake or startup. It can catch up on the same calendar day.
- **The app fails to start.** Confirm the Mac runs macOS 15.6 or later and rebuild in Xcode.

The download log retains the latest 500 lines per task. The subscription log retains the latest 1,000 lines in the current session.

## 📄 License

MIT License.
