import Foundation

/// 视频号视频的解析结果。
nonisolated struct WeChatChannelsVideo: Sendable {
    /// 带签名的 CDN 媒体直链，下载时必须同时带 UA 与 Referer。
    let mediaURL: String
    let title: String
    let author: String
    /// 封面图地址，下载同样需要 UA 与 Referer。
    let coverURL: String?
    /// 发布时间，Unix 秒。用于与订阅视频一致的时长前缀。
    let publishedAt: Date?
}

/// 视频号解析：把分享链接翻译成可下载的媒体直链。
///
/// 链路是两跳严格依赖：先由元宝接口拿到带临时凭证的可播放地址，
/// 再用可播放地址里的 token 与 exportId 换取带签名的 CDN 直链。
nonisolated enum WeChatChannels {
    enum Failure: LocalizedError {
        case notALink
        case missingCookie([String])
        case sessionExpired(code: String?, message: String)
        case parseFailed(String)
        case noMedia

        var errorDescription: String? {
            switch self {
            case .notALink:
                return "不是有效的视频号链接"
            case .missingCookie(let names):
                return "Chrome 中缺少元宝登录凭据（\(names.joined(separator: "、"))），请先在 Chrome 登录腾讯元宝后重试"
            case .sessionExpired(let code, let message):
                var detail = message
                if detail.isEmpty || detail == "未知错误" { detail = "登录状态无效" }
                if let code, !code.isEmpty { detail += "（错误码 \(code)）" }
                return "腾讯元宝登录状态已失效：\(detail)。请在 Chrome 重新登录腾讯元宝后重试"
            case .parseFailed(let message):
                return "视频号解析失败：\(message)"
            case .noMedia:
                return "未取到视频号媒体地址"
            }
        }
    }

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36"
    static let referer = "https://channels.weixin.qq.com/"

    private static let agentIdentifier = "naQivTmsDa/cf4d0079-ed1b-4c55-a3f3-2ca1379727d1"

    /// 元宝解析接口需要的三个登录凭据。
    private static let requiredCookies = ["hy_user", "hy_token", "hy_source"]

    /// 解析分享链接，返回带签名的媒体直链。
    static func resolve(_ link: String) async throws -> WeChatChannelsVideo {
        guard let address = URL(string: link), WeChatChannelsLink.matches(address) else {
            throw Failure.notALink
        }
        // 元宝的解析接口必须带着登录态，匿名调用一律返回 401。
        // 读不到 Chrome 的密钥是环境问题，提示登录会误导用户，所以原样抛出。
        let cookies = try ChromeCookieStore.cookies(named: requiredCookies, hostSuffix: "tencent.com")
        let missing = requiredCookies.filter { (cookies[$0] ?? "").isEmpty }
        guard missing.isEmpty else {
            throw Failure.missingCookie(missing)
        }
        let parsed = try await parseResult(link, cookies: cookies)
        return try await feedInfo(playable: parsed.playable, title: parsed.title, author: parsed.author)
    }

    // MARK: - 第 1 跳：元宝接口

    private static func parseResult(
        _ link: String, cookies: [String: String]
    ) async throws -> (playable: URL, title: String, author: String) {
        let body: [String: Any] = ["type": "video_channel_url", "url": link, "scene": 1]
        var request = URLRequest(url: URL(string: "https://yuanbao.tencent.com/api/weixin/get_parse_result")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://yuanbao.tencent.com", forHTTPHeaderField: "Origin")
        request.setValue("zh-CN", forHTTPHeaderField: "x-language")
        request.setValue("mac", forHTTPHeaderField: "x-platform")
        request.setValue("web", forHTTPHeaderField: "x-source")
        request.setValue("2.69.0", forHTTPHeaderField: "x-webversion")
        request.setValue(agentIdentifier, forHTTPHeaderField: "x-agentid")
        request.setValue(cookies["hy_user"], forHTTPHeaderField: "x-id")
        request.setValue(cookieHeader(cookies), forHTTPHeaderField: "Cookie")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await send(request)
        guard let http = response as? HTTPURLResponse else {
            throw Failure.parseFailed("接口无响应")
        }
        // 登录态失效时接口返回 401，错误细节在 body 的 error 字段里，
        // 必须先看 body 再判断状态码，否则用户只会看到「接口返回异常」。
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let error = root?["error"] as? [String: Any] {
            let code: String?
            if let text = error["code"] as? String {
                code = text
            } else if let number = error["code"] as? Int {
                code = String(number)
            } else {
                code = nil
            }
            let message = error["message"] as? String ?? ""
            throw Failure.sessionExpired(code: code, message: message)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.parseFailed("接口返回 HTTP \(http.statusCode)")
        }
        guard let root else {
            throw Failure.parseFailed("响应格式异常")
        }
        let code = root["code"] as? Int ?? -1
        guard code == 0 else {
            throw Failure.parseFailed((root["msg"] as? String) ?? "错误码 \(code)")
        }
        guard let payload = root["data"] as? [String: Any],
              let playable = payload["playable_url"] as? String,
              let address = URL(string: playable) else {
            throw Failure.parseFailed("响应中缺少可播放地址")
        }
        return (
            address,
            payload["desc"] as? String ?? "",
            payload["author"] as? String ?? ""
        )
    }

    // MARK: - 第 2 跳：视频号接口

    private static func feedInfo(
        playable: URL, title: String, author: String
    ) async throws -> WeChatChannelsVideo {
        guard let components = URLComponents(url: playable, resolvingAgainstBaseURL: false) else {
            throw Failure.parseFailed("可播放地址格式异常")
        }
        let query = components.queryItems ?? []
        guard let token = query.first(where: { $0.name == "token" })?.value, !token.isEmpty,
              let exportID = query.first(where: { $0.name == "eid" })?.value, !exportID.isEmpty else {
            throw Failure.parseFailed("可播放地址缺少凭证")
        }
        let body: [String: Any] = ["baseReq": ["generalToken": token], "exportId": exportID]
        var request = URLRequest(url: URL(string: "https://channels.weixin.qq.com/finder-preview/api/feed/get_feed_info")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("https://channels.weixin.qq.com", forHTTPHeaderField: "Origin")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await send(request)
        // 该接口正常返回 201 Created。
        guard let http = response as? HTTPURLResponse else {
            throw Failure.parseFailed("视频号接口无响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["msg"] as? String
            throw Failure.parseFailed("视频号接口返回 HTTP \(http.statusCode)\(detail.map { "（\($0)）" } ?? "")")
        }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let feed = payload["feedInfo"] as? [String: Any] else {
            throw Failure.parseFailed("响应格式异常")
        }
        // videoUrl 是 h264，兼容性最好；h265 版本的编码兼容性较差。
        guard let media = feed["videoUrl"] as? String, !media.isEmpty else {
            throw Failure.noMedia
        }
        let created = VideoPublication.unixDate(feed["createtime"])
        return WeChatChannelsVideo(
            mediaURL: media,
            title: title.isEmpty ? (feed["description"] as? String ?? "") : title,
            author: author.isEmpty ? (feed["nickname"] as? String ?? "") : author,
            coverURL: feed["coverUrl"] as? String,
            publishedAt: created
        )
    }

    // MARK: - 辅助

    private static func cookieHeader(_ cookies: [String: String]) -> String {
        ["hy_user", "hy_token", "hy_source"]
            .compactMap { name -> String? in
                guard let value = cookies[name], !value.isEmpty else { return nil }
                return "\(name)=\(value)"
            }
            .joined(separator: "; ")
    }

    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }
}
