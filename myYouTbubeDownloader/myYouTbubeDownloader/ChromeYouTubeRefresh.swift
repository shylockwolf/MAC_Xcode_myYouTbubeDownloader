import AppKit
import Foundation

// Serialize AppleScript and share a recent refresh across the download queue and subscriptions.
nonisolated final class ChromeYouTubeRefresh: @unchecked Sendable {
    static let shared = ChromeYouTubeRefresh()
    static let subscriptionsURL = "https://www.youtube.com/feed/subscriptions"

    private let queue = DispatchQueue(label: "YouTube.ChromeRefresh", qos: .userInitiated)
    private var lastRefresh: ContinuousClock.Instant?

    private init() {}

    func refresh(isCancelled: @Sendable () -> Bool) -> String? {
        queue.sync {
            guard !isCancelled() else { return nil }
            return refreshOnQueue()
        }
    }

    func refresh() async -> String {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.refreshOnQueue())
            }
        }
    }

    private func refreshOnQueue() -> String {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty else {
            return "Chrome 未运行，跳过自动刷新"
        }
        if let lastRefresh, lastRefresh.duration(to: .now) < .seconds(25) {
            return "Chrome 最近已刷新 YouTube「订阅内容」，沿用该次刷新"
        }

        var error: NSDictionary?
        let result = NSAppleScript(source: Self.script)?.executeAndReturnError(&error).stringValue
        switch result {
        case "refreshed", "opened", "loading":
            lastRefresh = .now
            if result == "loading" { return "Chrome 已请求加载 YouTube「订阅内容」，页面仍在加载" }
            return result == "opened"
                ? "已在 Chrome 自动打开 YouTube「订阅内容」"
                : "已自动刷新 Chrome 中的 YouTube「订阅内容」"
        case "no-window":
            return "Chrome 没有普通浏览窗口，跳过自动刷新"
        default:
            let code = error?[NSAppleScript.errorNumber] as? Int
            if code == -1743 {
                return "macOS 未允许控制 Chrome。请在「系统设置 → 隐私与安全 → 自动化」中允许本应用控制 Google Chrome"
            }
            return "Chrome 自动刷新未完成（Apple Events 错误 \(code.map(String.init) ?? "未知")）"
        }
    }

    // Only touch the subscriptions page, so an open video keeps its playback position.
    private static let script = """
    set subscriptionURL to "\(subscriptionsURL)"
    tell application id "com.google.Chrome"
        with timeout of 5 seconds
            set normalWindow to missing value
            set targetTab to missing value
            repeat with chromeWindow in windows
                if mode of chromeWindow is "normal" then
                    if normalWindow is missing value then set normalWindow to contents of chromeWindow
                    repeat with chromeTab in tabs of chromeWindow
                        set tabURL to URL of chromeTab
                        if tabURL is subscriptionURL or tabURL starts with (subscriptionURL & "?") or tabURL starts with (subscriptionURL & "#") or tabURL starts with (subscriptionURL & "/") then
                            set targetTab to contents of chromeTab
                            exit repeat
                        end if
                    end repeat
                    if targetTab is not missing value then exit repeat
                end if
            end repeat

            if normalWindow is missing value then return "no-window"
            if targetTab is missing value then
                set targetTab to make new tab at end of tabs of normalWindow with properties {URL:subscriptionURL}
                set outcome to "opened"
            else
                reload targetTab
                set outcome to "refreshed"
            end if
            repeat 12 times
                delay 0.5
                if not (loading of targetTab) then return outcome
            end repeat
            return "loading"
        end timeout
    end tell
    """
}
