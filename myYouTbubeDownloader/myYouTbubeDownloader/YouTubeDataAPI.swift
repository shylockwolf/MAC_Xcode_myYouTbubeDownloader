import Foundation

nonisolated struct YouTubeDataAPI {
    enum Credential: Sendable {
        case apiKey(String)
        case oauth(String)
    }

    private let credential: Credential
    private static let maxIDs = 50

    init(apiKey: String) {
        credential = .apiKey(apiKey)
    }

    init(accessToken: String) {
        credential = .oauth(accessToken)
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 12
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }

    func verifyKey() async throws {
        // Use the same request as subscription lookups, with public video IDs.
        let request = try makeRequest(ids: ["jNQXAC9IVRw", "dQw4w9WgXcQ"])
        let session = Self.makeSession()
        defer { session.finishTasksAndInvalidate() }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.network
        }
        guard let httpResponse = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        let _: Response = try Self.decodeResponse(data, response: httpResponse)
    }

    func enrich(
        _ videos: [VideoItem],
        send: (URLRequest) throws -> (Data, HTTPURLResponse),
        log: (String) -> Void
    ) throws -> (confirmed: [VideoItem], remaining: [VideoItem]) {
        var confirmed: [VideoItem] = []
        for offset in stride(from: 0, to: videos.count, by: Self.maxIDs) {
            let batch = videos[offset..<min(offset + Self.maxIDs, videos.count)]
            log("YouTube Data API 批量查询 \(batch.count) 条视频详情")
            do {
                let request = try makeRequest(ids: batch.map(\.id))
                let (data, response) = try send(request)
                let result: Response = try Self.decodeResponse(data, response: response)
                var items: [String: Detail] = [:]
                for item in result.items { items[item.id] = item }
                confirmed.append(contentsOf: batch.compactMap { video in
                    items[video.id]?.applying(to: video)
                })
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if case .oauth = credential { throw error }
                let reason = (error as? APIError ?? .network).localizedDescription
                log("YouTube Data API 查询失败（\(reason)），剩余详情交给 yt-dlp")
                break
            }
        }
        let confirmedIDs = Set(confirmed.map(\.id))
        let remaining = videos.filter { !confirmedIDs.contains($0.id) }
        switch credential {
        case .apiKey:
            log("YouTube Data API 已补充 \(confirmed.count) 条，\(remaining.count) 条交给 yt-dlp")
        case .oauth:
            log("YouTube Data API 已补充 \(confirmed.count) 条，\(remaining.count) 条详情待确认")
        }
        return (confirmed, remaining)
    }

    private func makeRequest(ids: [String]) throws -> URLRequest {
        try Self.makeRequest(resource: "videos", query: [
            URLQueryItem(name: "id", value: ids.joined(separator: ",")),
            URLQueryItem(name: "part", value: "snippet,contentDetails,liveStreamingDetails,status"),
            URLQueryItem(
                name: "fields",
                value: "items(id,snippet(publishedAt,channelTitle,liveBroadcastContent,thumbnails),contentDetails(duration),liveStreamingDetails(actualStartTime,actualEndTime,scheduledStartTime),status(privacyStatus))"
            )
        ], credential: credential)
    }

    static func makeRequest(resource: String, query: [URLQueryItem], credential: Credential) throws -> URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "youtube.googleapis.com"
        url.path = "/youtube/v3/\(resource)"
        url.queryItems = query
        guard let address = url.url else { throw APIError.invalidRequest }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData)
        switch credential {
        case .apiKey(let key): request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        case .oauth(let token): request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func decodeResponse<Result: Decodable>(_ data: Data, response: HTTPURLResponse) throws -> Result {
        let decoder = JSONDecoder()
        guard (200..<300).contains(response.statusCode) else {
            let error = try? decoder.decode(ErrorResponse.self, from: data)
            let reasons = (error?.error.details ?? []) + (error?.error.errors ?? [])
            // Google error messages and metadata may echo request values. Log only known reasons.
            let explanation = reasons.lazy.compactMap { $0.reason.flatMap(errorExplanation) }.first
            throw APIError.http(response.statusCode, explanation)
        }
        guard let result = try? decoder.decode(Result.self, from: data) else {
            throw APIError.invalidResponse
        }
        return result
    }

    private static func errorExplanation(_ reason: String) -> String? {
        switch reason {
        case "API_KEY_INVALID", "keyInvalid":
            "Google 判定密钥无效，请在 Google Cloud 控制台核对密钥"
        case "API_KEY_EXPIRED", "keyExpired":
            "API 密钥已过期"
        case "SERVICE_DISABLED", "accessNotConfigured":
            "密钥所属项目未启用 YouTube Data API v3，或 Google 已停用该项目的 API 访问"
        case "API_KEY_SERVICE_BLOCKED", "API_KEY_HTTP_REFERRER_BLOCKED", "API_KEY_IP_ADDRESS_BLOCKED",
             "API_KEY_ANDROID_APP_BLOCKED", "API_KEY_IOS_APP_BLOCKED", "ipRefererBlocked":
            "当前密钥的限制不允许本次请求，请检查 Google Cloud 中的应用限制和 API 限制"
        case "QUOTA_EXCEEDED", "quotaExceeded", "dailyLimitExceeded":
            "YouTube Data API 配额已用完"
        case "RATE_LIMIT_EXCEEDED", "rateLimitExceeded", "userRateLimitExceeded":
            "YouTube Data API 请求过于频繁"
        case "ACCESS_TOKEN_SCOPE_INSUFFICIENT", "insufficientPermissions":
            "授权缺少 YouTube 只读权限，请在 OAuth 设置中重新连接"
        case "invalidParameter", "invalidValue", "invalidFilters", "invalidPart", "unexpectedPart",
             "missingRequiredParameter", "incompatibleParameters", "unknownPart":
            "Google 拒绝了视频查询参数（\(reason)）"
        default:
            nil
        }
    }

    private struct Response: Decodable {
        let items: [Detail]
    }

    private struct ErrorResponse: Decodable {
        struct Body: Decodable {
            struct Entry: Decodable { let reason: String? }
            let details: [Entry]?
            let errors: [Entry]?
        }
        let error: Body
    }

    private struct Detail: Decodable {
        struct Snippet: Decodable {
            struct Thumbnail: Decodable { let url: String }
            let publishedAt: String?
            let channelTitle: String?
            let liveBroadcastContent: String?
            let thumbnails: [String: Thumbnail]?
        }

        struct LiveStreamingDetails: Decodable {
            let scheduledStartTime: String?
            let actualStartTime: String?
            let actualEndTime: String?
        }

        struct Status: Decodable { let privacyStatus: String? }
        struct ContentDetails: Decodable { let duration: String? }

        let id: String
        let snippet: Snippet?
        let status: Status?
        let contentDetails: ContentDetails?
        let liveStreamingDetails: LiveStreamingDetails?

        func applying(to video: VideoItem) -> VideoItem? {
            guard status?.privacyStatus == "public", let snippet else { return nil }

            let publication: VideoPublication?
            let liveStatus: String
            if snippet.liveBroadcastContent == "upcoming" {
                liveStatus = "is_upcoming"
                publication = date(from: liveStreamingDetails?.scheduledStartTime, field: "scheduledStartTime")
            } else if let live = liveStreamingDetails {
                guard let actual = date(from: live.actualStartTime, field: "actualStartTime") else { return nil }
                publication = actual
                liveStatus = live.actualEndTime != nil || snippet.liveBroadcastContent != "live" ? "was_live" : "is_live"
            } else {
                let feedShowsBroadcast = ["is_live", "is_upcoming", "post_live", "was_live"].contains(video.liveStatus ?? "")
                    || video.publication?.source == "release_timestamp"
                guard snippet.liveBroadcastContent == "none", !feedShowsBroadcast,
                      let published = date(from: snippet.publishedAt, field: "publishedAt") else { return nil }
                publication = published
                liveStatus = "not_live"
            }

            let thumbnail = ["high", "medium", "default"].lazy
                .compactMap { snippet.thumbnails?[$0]?.url }
                .compactMap { URL(string: $0) }
                .first { $0.scheme == "https" }
            let duration = contentDetails?.duration.flatMap(YouTubeDataAPI.durationSeconds)
                .map(VideoItem.durationText) ?? video.duration
            return VideoItem(
                id: video.id,
                title: video.title,
                channel: snippet.channelTitle ?? video.channel,
                url: video.url,
                publication: publication,
                liveStatus: liveStatus,
                duration: duration,
                thumbnailURL: thumbnail ?? video.thumbnailURL
            )
        }

        private func date(from timestamp: String?, field: String) -> VideoPublication? {
            guard let timestamp,
                  let date = VideoPublication.resolve(["published": timestamp])?.exactDate else { return nil }
            return VideoPublication(start: date, end: nil, source: "YouTube Data API \(field)")
        }
    }

    private static let durationPattern = try? NSRegularExpression(pattern: #"^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$"#)

    private static func durationSeconds(_ value: String) -> Int? {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = durationPattern?.firstMatch(in: value, range: range),
              match.range == range else { return nil }
        let units: [Double] = [86_400, 3600, 60, 1]
        var seconds = 0.0
        var hasAmount = false
        for (index, unit) in units.enumerated() {
            guard let digits = Range(match.range(at: index + 1), in: value) else { continue }
            guard let amount = Double(value[digits]) else { return nil }
            hasAmount = true
            seconds += amount * unit
        }
        return hasAmount ? Int(exactly: seconds) : nil
    }

    enum APIError: LocalizedError {
        case invalidRequest
        case invalidResponse
        case network
        case http(Int, String?)

        var errorDescription: String? {
            switch self {
            case .invalidRequest: "无法构造查询请求"
            case .invalidResponse: "返回了无法解析的数据"
            case .network: "网络请求失败"
            case .http(let status, let explanation):
                "HTTP \(status)" + (explanation.map { " · \($0)" } ?? "")
            }
        }
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
