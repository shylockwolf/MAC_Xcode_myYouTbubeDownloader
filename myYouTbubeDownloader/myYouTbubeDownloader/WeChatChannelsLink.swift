import Foundation

nonisolated enum WeChatChannelsLink {
    /// 分享链接：https://weixin.qq.com/sph/<id>
    private static let sharePath = #"(?i:weixin\.qq\.com)/sph/[A-Za-z0-9_-]+"#

    /// 从分享文案里取出视频号链接。
    static func extract(from text: String) -> String? {
        ShareLink.extract(from: text, matching: sharePath)?.string
    }

    static func matches(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "weixin.qq.com" || host.hasSuffix(".weixin.qq.com")
            || host == "channels.weixin.qq.com" || host.hasSuffix(".channels.weixin.qq.com")
    }

    /// 队列去重用的稳定标识。
    static func videoKey(in url: URL) -> String? {
        guard let address = URLComponents(url: url, resolvingAgainstBaseURL: false),
              address.host?.lowercased() == "weixin.qq.com" else { return nil }
        let path = address.path.split(separator: "/")
        guard path.count == 2, path[0] == "sph", let id = path.last, !id.isEmpty else { return nil }
        return String(id)
    }
}
