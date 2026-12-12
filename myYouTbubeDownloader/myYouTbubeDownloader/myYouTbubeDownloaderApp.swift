import SwiftUI

@main
struct myYouTbubeDownloaderApp: App {
    @StateObject private var subscriptions: SubscriptionsModel

    init() {
        // Older builds without a bundle identifier used the executable's defaults domain.
        let defaults = UserDefaults.standard
        if Bundle.main.bundleIdentifier == "shylockwolf.myYouTbubeDownloader",
           let legacy = defaults.persistentDomain(forName: "myYouTbubeDownloader") {
            let scheduleKeys = [
                "sub_scheduler_enabled", "sub_scheduler_time", "sub_scheduler_minutes",
                "sub_scheduler_last_attempt", "subscription_window_hours"
            ]
            for key in scheduleKeys where defaults.object(forKey: key) == nil {
                if let value = legacy[key] { defaults.set(value, forKey: key) }
            }
        }
        _subscriptions = StateObject(wrappedValue: SubscriptionsModel(downloads: DownloadQueue()))
    }

    var body: some Scene {
        WindowGroup("下载管理器", id: "main") {
            ContentView(downloads: subscriptions.downloads, subscriptions: subscriptions)
                .environmentObject(subscriptions.downloads)
                .onAppear { subscriptions.start() }
        }
        .defaultSize(width: 1060, height: 650)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        // 每个下载任务可打开独立日志窗口，value 为 DownloadItem 的 UUID 字符串。
        WindowGroup("下载日志", id: "download-log", for: String.self) { $windowID in
            DownloadLogWindow(windowID: $windowID)
                .environmentObject(subscriptions.downloads)
        }
        .defaultSize(width: 620, height: 460)
        .windowResizability(.contentMinSize)

        Settings {
            YouTubeAPISettingsView()
        }
    }
}
