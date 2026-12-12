import Foundation

nonisolated enum DouyinLink {
    /// 短链：https://v.douyin.com/xxxxx/
    private static let shortPath = #"(?i:v\.douyin\.com)/[A-Za-z0-9]+"#
    /// 正式地址：https://www.douyin.com/video/123456789
    private static let videoPath = #"(?i:(www\.)?douyin\.com)/video/[0-9]+"#
    /// 移动分享页：https://www.iesdouyin.com/share/video/123456789/
    private static let sharePath = #"(?i:www\.iesdouyin\.com)/share/video/[0-9]+"#

    /// 从分享文案里取出抖音链接。
    static func extract(from text: String) -> String? {
        ShareLink.extract(from: text, matching: "\(shortPath)|\(videoPath)|\(sharePath)")?.string
    }

    static func matches(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "douyin.com" || host.hasSuffix(".douyin.com")
            || host == "iesdouyin.com" || host.hasSuffix(".iesdouyin.com")
    }

    /// 队列去重用的稳定标识。
    ///
    /// 必须同时校验站点与路径：只看「末段是数字」会把任何站点的数字结尾
    /// 地址都算成抖音视频，导致不同任务被误合并。
    static func videoKey(in url: URL) -> String? {
        guard let address = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = address.host?.lowercased() ?? ""
        guard matches(url) else { return nil }
        let path = address.path.split(separator: "/")
        // 短链没有视频 ID，用短码本身作为标识。
        if host == "v.douyin.com" {
            guard let last = path.last, !last.isEmpty else { return nil }
            return String(last)
        }
        // 正式地址与分享页都是 /video/<id>、/share/video/<id> 形态。
        guard let marker = path.firstIndex(of: "video") else { return nil }
        let next = path.index(after: marker)
        guard next < path.endIndex else { return nil }
        let candidate = path[next]
        guard !candidate.isEmpty, candidate.allSatisfy(\.isNumber) else { return nil }
        return String(candidate)
    }
}
