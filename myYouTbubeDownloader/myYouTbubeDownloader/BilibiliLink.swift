import Foundation

nonisolated enum BilibiliLink {
    private static let videoID = #"(?i:BV)[A-Za-z0-9]{10}|(?i:av)[0-9]+"#

    static func extract(from text: String) -> String? {
        let video = #"(?i:(?:(?:www|m)\.)?bilibili\.com)/video/(?:\#(videoID))"#
        let short = #"(?i:b23\.tv)/[A-Za-z0-9]+"#
        return ShareLink.extract(from: text, matching: "\(video)|\(short)")?.string
    }

    static func matches(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "bilibili.com" || host.hasSuffix(".bilibili.com") || host == "b23.tv"
    }

    static func videoKey(in url: URL) -> String? {
        guard let address = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["bilibili.com", "www.bilibili.com", "m.bilibili.com"].contains(address.host?.lowercased() ?? "")
        else { return nil }
        let path = address.path.split(separator: "/")
        guard path.count == 2, path[0] == "video",
              path[1].range(of: #"^(?:\#(videoID))$"#, options: .regularExpression) != nil
        else { return nil }
        let id = path[1]
        let prefix = id.prefix(2).lowercased() == "bv" ? "BV" : "av"
        let key = prefix + id.dropFirst(2)
        // With no p parameter, yt-dlp can download every part of a multipart video.
        if let part = address.queryItems?.last(where: { $0.name == "p" })?.value {
            return "\(key):p=\(part)"
        }
        return key
    }
}
