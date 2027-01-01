import Foundation

nonisolated struct YouTubeOAuthSubscriptions: Sendable {
    typealias Send = @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)

    private let accessToken: String
    private let send: Send

    init(accessToken: String, send: @escaping Send) {
        self.accessToken = accessToken
        self.send = send
    }

    func recentUploads(
        since cutoff: Date, log: @Sendable (String) -> Void
    ) throws -> [VideoItem] {
        let channelIDs = try subscribedChannelIDs()
        log("Google OAuth 已读取 \(channelIDs.count) 个订阅频道")
        let playlists = try uploadPlaylists(for: channelIDs)
        if playlists.count != channelIDs.count {
            log("YouTube 返回了 \(playlists.count)/\(channelIDs.count) 个频道的上传列表")
        }
        guard !playlists.isEmpty else { return [] }

        // 直播或首播可能提前加入上传列表，留出缓冲，最终按视频详情中的时间筛选。
        let floor = cutoff.addingTimeInterval(-3 * 86_400)
        let scan = UploadScan()
        let workers = min(6, playlists.count)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            for index in stride(from: worker, to: playlists.count, by: workers) {
                guard scan.canContinue else { break }
                do {
                    let videos = try uploads(in: playlists[index], since: floor)
                    let count = scan.add(videos)
                    if count.isMultiple(of: 10) || count == playlists.count {
                        log("Google OAuth 已检查 \(count)/\(playlists.count) 个频道的上传列表")
                    }
                } catch {
                    scan.fail(error)
                    break
                }
            }
        }
        let (videos, unavailable) = try scan.result()
        if unavailable > 0 { log("YouTube 返回了 \(unavailable) 个已不可访问的上传列表") }
        return videos.sorted { first, second in
            let firstDate = first.publication?.start ?? .distantPast
            let secondDate = second.publication?.start ?? .distantPast
            return firstDate == secondDate ? first.id < second.id : firstDate > secondDate
        }
    }

    func details(
        for videos: [VideoItem], log: (String) -> Void
    ) throws -> (videos: [VideoItem], failed: [VideoItem]) {
        guard !videos.isEmpty else { return ([], []) }
        do {
            let details = try YouTubeDataAPI(accessToken: accessToken).enrich(videos, send: send, log: log)
            return (details.confirmed, details.remaining)
        } catch YouTubeDataAPI.APIError.http(401, _) {
            throw YouTubeOAuthError.expiredAuthorization
        }
    }

    private func subscribedChannelIDs() throws -> [String] {
        var channelIDs: [String] = []
        var seen: Set<String> = []
        try pages(
            "subscriptions",
            query: ["part": "snippet", "mine": "true", "fields": "nextPageToken,items(snippet(resourceId(channelId)))"]
        ) { (items: [Subscription]) in
            for item in items {
                let id = item.snippet.resourceId.channelId
                if seen.insert(id).inserted { channelIDs.append(id) }
            }
            return true
        }
        return channelIDs
    }

    private func uploadPlaylists(for channels: [String]) throws -> [String] {
        var playlists: [String] = []
        for offset in stride(from: 0, to: channels.count, by: 50) {
            let ids = channels[offset..<min(offset + 50, channels.count)]
            let page: Page<Channel> = try get("channels", query: [
                "part": "contentDetails", "id": ids.joined(separator: ","), "maxResults": "50",
                "fields": "items(contentDetails(relatedPlaylists(uploads)))"
            ])
            playlists.append(contentsOf: page.items.compactMap { $0.contentDetails.relatedPlaylists.uploads })
        }
        return playlists
    }

    private func uploads(in playlist: String, since floor: Date) throws -> [VideoItem]? {
        var collected: [VideoItem] = []
        do {
            try pages("playlistItems", query: [
                "part": "snippet,contentDetails", "playlistId": playlist,
                "fields": "nextPageToken,items(snippet(title,channelTitle,publishedAt),contentDetails(videoId,videoPublishedAt))"
            ]) { (items: [Upload]) in
                var reachedOlderPage = !items.isEmpty
                for item in items {
                    let date = item.referenceDate
                    if date.map({ $0 < floor }) == true { continue }
                    reachedOlderPage = false
                    if let candidate = item.candidate(date: date) { collected.append(candidate) }
                }
                return !reachedOlderPage
            }
        } catch YouTubeDataAPI.APIError.http(404, _) {
            return nil
        }
        return collected
    }

    private func pages<Item: Decodable>(
        _ resource: String, query: [String: String], visit: ([Item]) -> Bool
    ) throws {
        var query = query
        query["maxResults"] = "50"
        var visited: Set<String> = []
        while true {
            let page: Page<Item> = try get(resource, query: query)
            guard visit(page.items), let next = page.nextPageToken, !next.isEmpty else { return }
            guard visited.insert(next).inserted else { throw YouTubeDataAPI.APIError.invalidResponse }
            query["pageToken"] = next
        }
    }

    private func get<Item: Decodable>(_ resource: String, query: [String: String]) throws -> Page<Item> {
        let request = try YouTubeDataAPI.makeRequest(
            resource: resource,
            query: query.map { URLQueryItem(name: $0.key, value: $0.value) },
            credential: .oauth(accessToken)
        )
        let (data, response) = try send(request)
        if response.statusCode == 401 { throw YouTubeOAuthError.expiredAuthorization }
        return try YouTubeDataAPI.decodeResponse(data, response: response)
    }

    private struct Page<Item: Decodable>: Decodable {
        let items: [Item]
        let nextPageToken: String?
    }

    private struct Subscription: Decodable {
        struct Snippet: Decodable {
            struct Resource: Decodable { let channelId: String }
            let resourceId: Resource
        }
        let snippet: Snippet
    }

    private struct Channel: Decodable {
        struct ContentDetails: Decodable {
            struct RelatedPlaylists: Decodable { let uploads: String? }
            let relatedPlaylists: RelatedPlaylists
        }
        let contentDetails: ContentDetails
    }

    private struct Upload: Decodable {
        struct Snippet: Decodable {
            let title: String?
            let channelTitle: String?
            let publishedAt: String?
        }
        struct ContentDetails: Decodable {
            let videoId: String?
            let videoPublishedAt: String?
        }
        let snippet: Snippet
        let contentDetails: ContentDetails?

        var referenceDate: Date? {
            [snippet.publishedAt, contentDetails?.videoPublishedAt]
                .compactMap { $0 }.compactMap { timestamp in
                    try? Date.ISO8601FormatStyle(includingFractionalSeconds: timestamp.contains(".")).parse(timestamp)
                }.max()
        }

        func candidate(date: Date?) -> VideoItem? {
            guard let id = contentDetails?.videoId, !id.isEmpty, let title = snippet.title else { return nil }
            var address = URLComponents()
            address.scheme = "https"
            address.host = "www.youtube.com"
            address.path = "/watch"
            address.queryItems = [URLQueryItem(name: "v", value: id)]
            guard let url = address.url else { return nil }
            return VideoItem(
                id: id, title: title, channel: snippet.channelTitle ?? "未知频道", url: url.absoluteString,
                publication: date.map { VideoPublication(start: $0, end: nil, source: "YouTube 上传列表") },
                liveStatus: nil, duration: "未知时长", thumbnailURL: nil
            )
        }
    }

    private final class UploadScan: @unchecked Sendable {
        private let lock = NSLock()
        private var videos: [String: VideoItem] = [:]
        private var unavailable = 0
        private var checked = 0
        private var failure: Error?

        var canContinue: Bool { lock.withLock { failure == nil } }

        func add(_ results: [VideoItem]?) -> Int {
            lock.withLock {
                if let results {
                    for video in results where videos[video.id] == nil { videos[video.id] = video }
                } else {
                    unavailable += 1
                }
                checked += 1
                return checked
            }
        }

        func fail(_ error: Error) {
            lock.withLock {
                if failure == nil { failure = error }
            }
        }

        func result() throws -> ([VideoItem], Int) {
            try lock.withLock {
                if let failure { throw failure }
                return (Array(videos.values), unavailable)
            }
        }
    }
}
