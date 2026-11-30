# MyYouTubeDownloader

A powerful and user-friendly macOS application built with SwiftUI that serves as a GUI wrapper for `yt-dlp`. It allows users to download YouTube videos and convert them to MP3 by simply pasting the URL.

![Version](https://img.shields.io/badge/version-2.6.7-blue.svg)
![Platform](https://img.shields.io/badge/platform-macOS-lightgrey.svg)

## ✨ Features  

- **Batch Downloading**: Support for inputting up to 12 video URLs simultaneously.
- **Concurrent Downloads**: 3 parallel download channels for faster processing.
- **Smart Status Indicators**: 
  - Real-time progress monitoring for each download channel.
  - Visual status icons for each video slot (ready, downloading, completed).
- **Format Conversion**: 
  - **Video**: Download best quality video.
  - **MP3**: One-click toggle to convert videos to MP3 format with embedded thumbnails.
- **YouTube Subscriptions**: 
  - **One-click Fetching**: Quickly fetch recent videos from your YouTube subscriptions.
  - **Flexible Time Ranges**: Filter videos from the last 12, 24, 36, or 48 hours.
  - **One-Click Download**: Automatically fetch, filter, and download all subscription videos in one click.
  - **Scheduled Download**: Set a daily schedule to automatically fetch and download subscription videos.
  - **Direct Add**: Add subscription videos to the download queue with one click.
  - **Video Details**: View title, channel, publish time, duration, and direct links.
  - **Batch Copy**: Copy all subscription video URLs to clipboard at once.
- **Smart File Naming**: 
  - Downloaded files automatically prefixed with time difference (e.g., `3H_视频标题.mp4`).
  - The prefix shows the hours between video publish time and download time.
- **Live Logs**: Real-time command execution logs with auto-scrolling terminal-like interface.
- **Download Records**: Track all completed downloads in a dedicated section.
- **Modern UI**: Clean sidebar layout with native macOS look and feel.
- **Auto-setup**: Automatically detects and uses `yt-dlp` from Homebrew or Python pip.
- **Cookie Support**: Uses Chrome cookies to access subscription feeds and to pass YouTube's bot check when downloading.
- **Weibo Support**: Handles Weibo short links (t.cn) and redirects automatically.
- **Log Management**: 
  - Text selection support for copying log content.
  - Retains up to 500 lines of download history.
  - Copy logs to clipboard with one click.

## 🛠 Prerequisites

Ensure you have the following installed on your Mac:

1. **macOS 15.6+**
2. **Homebrew** (Package Manager)
3. **yt-dlp** (Core downloader engine)
   ```bash
   brew install yt-dlp
   # Or via Python pip
   pip install yt-dlp
   ```
4. **ffmpeg** (Required for format merging and audio conversion)
   ```bash
   brew install ffmpeg
   ```
5. **Chrome Browser** (Required for YouTube subscription feature and YouTube downloads - must be logged into YouTube)

## 📦 Dependencies

| Dependency | Version | Purpose | Installation |
|------------|---------|---------|--------------|
| yt-dlp | Latest | YouTube video downloader engine | `brew install yt-dlp` or `pip install yt-dlp` |
| ffmpeg | Latest | Video/audio format conversion | `brew install ffmpeg` |
| Chrome | Any | Cookie extraction for YouTube subscriptions and downloads | [Download Chrome](https://www.google.com/chrome/) |

### Swift Frameworks (Built-in)
- **SwiftUI** - Modern declarative UI framework
- **Combine** - Reactive programming for async operations
- **Foundation** - Core macOS APIs
- **AppKit** - macOS-specific UI and system integration

### Installation Paths
The application automatically searches for `yt-dlp` in the following locations:
- `/Library/Frameworks/Python.framework/Versions/3.13/bin/yt-dlp` (Python pip)
- `/opt/homebrew/bin/yt-dlp` (Homebrew on Apple Silicon)
- `/usr/local/bin/yt-dlp` (Homebrew on Intel Mac)
- System PATH (via `which yt-dlp`)

## 🏗️ Project Architecture

### File Structure
```
myYouTbubeDownloader/
├── myYouTbubeDownloader/
│   ├── myYouTbubeDownloader/
│   │   ├── myYouTbubeDownloaderApp.swift    # App entry point
│   │   ├── ContentView.swift                 # Main view with download UI
│   │   ├── SubscriptionsView.swift           # Subscription management UI
│   │   ├── Assets.xcassets/                  # App icons and assets
│   │   └── Info.plist                        # App configuration
│   └── myYouTbubeDownloader.xcodeproj/       # Xcode project file
└── README.md
```

### Key Components

#### 1. **myYouTbubeDownloaderApp.swift**
- Application entry point
- Configures window resizability
- Initializes ContentView as root view

#### 2. **ContentView.swift**
Main download interface featuring:
- **Task Management**: 12 video input slots with status tracking (4 columns × 3 rows)
- **Concurrent Downloads**: 3 parallel download channels with independent logs
- **Smart File Naming**: Downloaded files automatically prefixed with publish time difference (e.g., `3H_视频标题.mp4`)
- **Download Records**: Tracks completed downloads with filenames
- **Command Execution**: Handles yt-dlp process management
- **URL Processing**: Handles Weibo short links and redirects
- **Path Resolution**: Automatically detects yt-dlp installation

Key Features:
- Real-time log display with 500-line retention
- Status indicators for each download slot
- MP3 conversion toggle with thumbnail embedding
- Cancel and exit functionality
- Notification-based communication with subscription window

#### 3. **SubscriptionsView.swift**
YouTube subscription management featuring:
- **Video List**: Displays fetched subscription videos
- **Time Filtering**: Select videos from 12h/24h/36h/48h ranges
- **Video Details**: View title, channel, publish time, and URL
- **Batch Operations**: Copy all URLs or add to download queue
- **Execution Logs**: Real-time fetch progress with copy support

Key Components:
- `YouTubeSubscriptionsFetcher`: Fetches videos using yt-dlp with Chrome cookies
- `VideoItem`: Data model for video information
- `VideoListItem`: List item component with add button
- `VideoDetailView`: Detailed view with action buttons

### Data Flow

1. **Download Flow**:
   ```
   User Input URL → Add to Queue → Schedule Task → Execute yt-dlp → Monitor Progress → Complete → Update Records
   ```

2. **Subscription Flow**:
   ```
   Select Time → Click Start → Fetch via yt-dlp → Parse JSON → Display Videos → Add to Download Queue
   ```

3. **Notification System**:
   - `.addURLToDownload`: Send URL from subscription to main window
   - `.addURLResult`: Return add operation result
   - `.cleanupSubscriptions`: Clean up Combine subscriptions

### Threading Model
- **Main Thread**: UI updates, state management
- **Background Threads**: Process execution, log reading
- **Combine Publishers**: Reactive data flow for subscriptions
- **NotificationCenter**: Cross-window communication

## 🚀 Installation & Usage

1. **Clone the repository**:
   ```bash
   git clone https://github.com/yourusername/myYouTbubeDownloader.git
   ```

2. **Open in Xcode**:
   Double-click `myYouTbubeDownloader.xcodeproj`.

3. **Build and Run**:
   Press `Command + R` to launch the application.

4. **How to Use**:
   - Paste YouTube video URLs into the input fields (Video 1 to Video 12).
   - Or click "**查看订阅**" (View Subscriptions) to fetch and add videos from your YouTube feed.
   - In the subscription window:
     - Select a time range (12h/24h/36h/48h) to filter recent videos.
     - Click "**一键下载**" (One-Click Download) to automatically fetch, filter, and download all videos.
     - Or click "**开始**" to manually fetch and select individual videos to add.
   - Toggle "转换为 MP3 格式" if you want audio only.
   - Click "**开始下载**" (Start Download).
   - Watch the logs for progress in the 3 download channels.
   - Files are saved to your `Downloads` folder with auto-generated names (e.g., `3H_视频标题.mp4`).
   - Use "**取消下载**" (Cancel Download) to stop ongoing downloads.
   - Use "**退出应用**" (Exit App) to close the application.

## 📝 Version History

### v2.6.7 (Current)
- **Download Fix (`Sign in to confirm you're not a bot`)**:
  - Replaced `player_client=android` with `--cookies-from-browser chrome` in the download command.
  - yt-dlp skips the `android` client whenever cookies are supplied (`Skipping client "android" since it does not support cookies`), so the request stayed anonymous and YouTube answered with the bot-check error.
  - Chrome cookies are optional only on paper: every client that accepts cookies (default, tv, ios, web_safari, mweb) still hit the n challenge failure, so no cookie-free path works at the moment.
- **Player JS Variant Fix (`Requested format is not available`)**:
  - Added `--extractor-args "youtube:player_js_variant=tv"` to the download command.
  - The `main` player script breaks the bundled `yt-dlp-ejs` 0.8.0 solver (`a.addOnDisposeCallback is not a function`). Under the SABR-only streaming experiment that leaves every format without a URL, and yt-dlp aborts with `Requested format is not available`.
  - Both Deno and Node runtimes fail identically, and `yt-dlp-ejs` 0.8.0 is already the latest release, so the player script itself has to be switched. The `tv` variant parses correctly and returns the full format list (up to 1080p).
- **Version Bump**: All version references updated to 2.6.7.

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
- **Version Bump**: All version references updated to 2.6.6.

### v2.6.5
- **Version Bump**: All version references updated to 2.6.5.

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

- **Download Fails?** 
  Check the "下载日志" (Download Log) on the right side for detailed error messages.

- **"Command not found"?** 
  The application automatically searches for `yt-dlp` in multiple locations:
  - `/Library/Frameworks/Python.framework/Versions/3.13/bin/yt-dlp` (Python pip)
  - `/opt/homebrew/bin/yt-dlp` (Homebrew on Apple Silicon)
  - `/usr/local/bin/yt-dlp` (Homebrew on Intel Mac)
  - System PATH (via `which yt-dlp`)
  
  If you still encounter issues, install yt-dlp using:
  ```bash
  # Via Homebrew
  brew install yt-dlp
  
  # Or via Python pip
  pip install yt-dlp
  ```

- **Subscription Fetch Fails?**
  - Make sure Chrome browser is installed and you're logged into YouTube.
  - Close all Chrome windows before fetching subscriptions.
  - Check that cookies are accessible.
  - Verify yt-dlp is properly installed and accessible.

- **Subscription Videos Show No Publish Time?**
  - YouTube periodically enables the SABR-only streaming experiment, which can leave the `mweb` client with storyboard thumbnails only and no video/audio formats.
  - The batch detail fetcher passes `--ignore-no-formats-error` so yt-dlp still returns the metadata JSON (`timestamp` / `upload_date`) even when no downloadable format exists.
  - Update yt-dlp to the latest version and make sure a supported JavaScript runtime (Deno or Node) is available for n challenge solving.

- **Weibo Videos Not Downloading?**
  - The app automatically handles Weibo short links (t.cn) and redirects.
  - If issues persist, check the download logs for specific error messages.

- **Download Fails with "Sign in to confirm you're not a bot"?**
  - The download command passes `--cookies-from-browser chrome`, so Chrome must be installed and logged into YouTube.
  - If macOS asks for Keychain or Full Disk Access, grant it — yt-dlp needs it to decrypt Chrome's cookie store.
  - Reopen Chrome and visit YouTube once if the login session looks expired.

- **Download Fails with "Requested format is not available"?**
  - The download command passes `--extractor-args "youtube:player_js_variant=tv"` to work around a broken n challenge solver on the `main` player script.
  - If it still appears, update yt-dlp (`brew upgrade yt-dlp`) and `yt-dlp-ejs`, and make sure Deno or Node is available.
  - Ensure you have an active internet connection when downloading.

- **App Won't Start?**
  - Ensure you're running macOS 15.6 or later.
  - Check that all required permissions are granted in System Preferences.

- **Memory/Performance Issues?**
  - The app limits log retention to 500 lines per download channel.
  - Old logs are automatically removed when the limit is exceeded.

## 📄 License

[MIT License](LICENSE)
