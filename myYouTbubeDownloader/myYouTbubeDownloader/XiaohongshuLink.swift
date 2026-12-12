import Foundation

nonisolated enum XiaohongshuLink {
    static func extract(from text: String) -> String? {
        let note = #"(?i:(?:www\.)?xiaohongshu\.com)/(?:explore|discovery/item)/[0-9a-f]{24}"#
        let short = #"(?i:(?:www\.)?xhslink\.(?:com|cn))/[aom]/[A-Za-z0-9_-]+"#
        guard var address = ShareLink.extract(from: text, matching: "\(note)|\(short)") else { return nil }
        // yt-dlp's note extractor matches the www host. Keep the share query intact.
        if address.host == "xiaohongshu.com" { address.host = "www.xiaohongshu.com" }
        return address.string
    }

    static func matches(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return noteID(in: url) != nil || ["xhslink.com", "www.xhslink.com", "xhslink.cn", "www.xhslink.cn"].contains(host)
    }

    static func noteID(in url: URL) -> String? {
        guard ["xiaohongshu.com", "www.xiaohongshu.com"].contains(url.host?.lowercased() ?? "") else { return nil }
        let path = url.path.split(separator: "/")
        let route = path.dropLast()
        guard route.elementsEqual(["explore"]) || route.elementsEqual(["discovery", "item"]),
              let id = path.last, id.range(of: #"^[0-9a-f]{24}$"#, options: .regularExpression) != nil
        else { return nil }
        return String(id)
    }
}
