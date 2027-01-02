import Combine
import Foundation

// MARK: - 视频项模型
nonisolated struct VideoItem: Identifiable, Sendable {
    let id: String
    let title: String
    let channel: String
    let url: String
    let publication: VideoPublication?
    let liveStatus: String?
    let duration: String
    var thumbnailURL: URL?

    func publishTime(relativeTo reference: Date, compact: Bool = false) -> String {
        guard let publication else { return "未知时间" }
        let time: String
        if compact, let exactDate = publication.exactDate {
            if Calendar.current.isDate(exactDate, inSameDayAs: reference) {
                time = exactDate.formatted(date: .omitted, time: .shortened)
            } else {
                time = exactDate.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
            }
        } else {
            time = publication.displayText
        }
        guard let elapsed = publication.hoursAgo(relativeTo: reference) else { return time }
        return "\(time) · \(elapsed)"
    }

    static func durationText(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        let secondsText = String(format: "%02d", seconds % 60)
        if hours > 0 {
            return "\(hours):\(String(format: "%02d", minutes)):\(secondsText)"
        }
        return "\(minutes):\(secondsText)"
    }
}

nonisolated enum SubscriptionSource: String, Sendable {
    case chrome
    case googleOAuth
}

nonisolated struct SubscriptionFetchResult: Sendable {
    let videos: [VideoItem]
    let failedDetails: [VideoItem]
    let pendingDetails: [VideoItem]
    let window: ClosedRange<Date>
    let source: SubscriptionSource
}

// MARK: - YouTube订阅获取器
@MainActor
class YouTubeSubscriptionsFetcher: ObservableObject {
    static let shared = YouTubeSubscriptionsFetcher()

    @Published private(set) var logs: [String] = []
    private var currentRequest: FetchRequest?
    private nonisolated static let detailPassSize = 75

    private init() {}

    func cancel() {
        currentRequest?.cancel()
        currentRequest = nil
    }

    func fetchVideos(
        hours: Int, referenceTime: Date = Date(), source: SubscriptionSource = .chrome
    ) -> AnyPublisher<SubscriptionFetchResult, Error> {
        let window = referenceTime.addingTimeInterval(-Double(hours) * 3600)...referenceTime
        return fetch(window: window, source: source, retrying: nil)
    }

    func retryDetails(_ result: SubscriptionFetchResult) -> AnyPublisher<SubscriptionFetchResult, Error> {
        fetch(window: result.window, source: result.source, retrying: result)
    }

    func continueChecking(_ result: SubscriptionFetchResult) -> AnyPublisher<SubscriptionFetchResult, Error> {
        fetch(window: result.window, source: result.source, retrying: result, continuePending: true)
    }

    private func fetch(
        window: ClosedRange<Date>,
        source: SubscriptionSource,
        retrying previous: SubscriptionFetchResult?,
        continuePending: Bool = false
    ) -> AnyPublisher<SubscriptionFetchResult, Error> {
        cancel()
        let request = FetchRequest()
        currentRequest = request
        if previous == nil { logs = [] }

        let log: @Sendable (String) -> Void = { message in
            DispatchQueue.main.async {
                guard !request.isCancelled else { return }
                self.logs.append(message)
                if self.logs.count > 1000 {
                    self.logs.removeFirst(self.logs.count - 1000)
                }
            }
        }

        return Future<SubscriptionFetchResult, Error> { promise in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let dateFormatter = DateFormatter()
                    dateFormatter.locale = Locale(identifier: "en_US_POSIX")
                    dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss XXX"
                    log("筛选窗口 \(dateFormatter.string(from: window.lowerBound)) 至 \(dateFormatter.string(from: window.upperBound))")

                    var oauthSession: URLSession?
                    defer { oauthSession?.finishTasksAndInvalidate() }
                    let loadFeed: () throws -> (candidates: [VideoItem], pending: [VideoItem])
                    let loadDetails: ([VideoItem]) throws -> (videos: [VideoItem], failed: [VideoItem])
                    switch source {
                    case .chrome:
                        let path = try YtDlpLocator.shared.locate()
                        loadFeed = { try self.fetchFeed(path: path, since: window.lowerBound, request: request, log: log) }
                        loadDetails = { try self.fetchDetails(for: $0, path: path, request: request, log: log) }
                    case .googleOAuth:
                        log("使用 Google OAuth 获取 YouTube 订阅")
                        let session = YouTubeDataAPI.makeSession()
                        oauthSession = session
                        let send: YouTubeOAuthSubscriptions.Send = { try request.run($0, session: session) }
                        let token = try YouTubeOAuth.accessToken(send: send)
                        let api = YouTubeOAuthSubscriptions(accessToken: token, send: send)
                        loadFeed = {
                            let videos = try api.recentUploads(since: window.lowerBound, log: log)
                            let first = Array(videos.prefix(Self.detailPassSize))
                            let pending = Array(videos.dropFirst(Self.detailPassSize))
                            log("本轮获取 \(first.count) 条详情，剩余 \(pending.count) 条待检查")
                            return (first, pending)
                        }
                        loadDetails = { try api.details(for: $0, log: log) }
                    }

                    let candidates: [VideoItem]
                    let pending: [VideoItem]
                    let priorFailures: [VideoItem]
                    if let previous, continuePending {
                        candidates = Array(previous.pendingDetails.prefix(Self.detailPassSize))
                        pending = Array(previous.pendingDetails.dropFirst(Self.detailPassSize))
                        priorFailures = previous.failedDetails
                        log("继续检查 \(candidates.count) 条视频详情")
                    } else if let previous {
                        candidates = Array(previous.failedDetails.prefix(Self.detailPassSize))
                        pending = previous.pendingDetails
                        priorFailures = Array(previous.failedDetails.dropFirst(Self.detailPassSize))
                        log("重试 \(candidates.count) 条视频详情")
                    } else {
                        log("开始获取 YouTube 订阅列表")
                        (candidates, pending) = try loadFeed()
                        priorFailures = []
                    }

                    let details = try loadDetails(candidates)
                    let checkedAt = Date()
                    let eligible = details.videos.filter { video in
                        let label = "「\(video.title)」[\(video.id)]"
                        let time = video.publication.map { publication in
                            let displayed = publication.exactDate.map { dateFormatter.string(from: $0) }
                                ?? publication.displayText
                            return "\(displayed)（\(publication.source)）"
                        } ?? "发布时间未知"
                        if video.liveStatus == "is_upcoming" {
                            log("跳过 \(label) · \(time) · 尚未开播")
                            return false
                        }
                        guard let publication = video.publication else { return false }
                        if publication.isWithin(window) {
                            let elapsed = publication.hoursAgo(relativeTo: checkedAt).map { " · \($0)" } ?? ""
                            log("纳入 \(label) · \(time)\(elapsed) · 在筛选窗口内")
                            return true
                        }
                        let reason: String
                        if publication.end != nil, publication.overlaps(window) {
                            reason = "仅日期，与窗口部分重叠"
                        } else {
                            reason = publication.start > window.upperBound ? "晚于窗口结束" : "早于窗口开始"
                        }
                        log("跳过 \(label) · \(time) · \(reason)")
                        return false
                    }
                    let merged = (previous?.videos ?? []) + eligible
                    let sorted = merged.sorted {
                        ($0.publication?.start ?? .distantPast) > ($1.publication?.start ?? .distantPast)
                    }
                    let failed = priorFailures + details.failed
                    let result = SubscriptionFetchResult(
                        videos: sorted, failedDetails: failed, pendingDetails: pending, window: window, source: source
                    )
                    log("确认 \(sorted.count) 条视频，\(failed.count) 条详情待重试，\(pending.count) 条待检查")
                    if !request.isCancelled { promise(.success(result)) }
                } catch {
                    guard !request.isCancelled else { return }
                    log("获取失败：\(error.localizedDescription)")
                    promise(.failure(error))
                }
            }
        }
        .eraseToAnyPublisher()
    }

    private nonisolated func fetchFeed(
        path: String, since cutoff: Date, request: FetchRequest, log: (String) -> Void
    ) throws -> (candidates: [VideoItem], pending: [VideoItem]) {
        let arguments = [
            "--cookies-from-browser", "chrome",
            "--extractor-args", "youtube:player_client=mweb",
            "--extractor-args", "youtubetab:approximate_date",
            "--dump-json", "--skip-download", "--flat-playlist",
            ChromeYouTubeRefresh.subscriptionsURL
        ]
        let retryDelays = [0] + YouTubeCookieRetry.delays
        var sawInvalidCookies = false

        for (attempt, delay) in retryDelays.enumerated() {
            if delay > 0 {
                if attempt == 1 {
                    log("YouTube 登录 Cookie 失效，尝试自动刷新 Chrome 的「订阅内容」")
                    guard let message = ChromeYouTubeRefresh.shared.refresh(isCancelled: { request.isCancelled }) else {
                        throw CancellationError()
                    }
                    log(message)
                }
                log("订阅请求的登录状态未能确认，\(delay) 秒后重新读取 Chrome Cookie（第 \(attempt)/\(retryDelays.count - 1) 次重试）")
                try request.waitForRetry(seconds: delay)
            }

            let feed = try request.run(path: path, arguments: arguments, timeout: 300, log: log)
            log("订阅列表进程退出状态 \(feed.status)")
            let parsed = parseFeed(feed.output, cutoff: cutoff)
            if feed.invalidAccountCookies, feed.status != 0 || parsed.seen == 0 {
                sawInvalidCookies = true
                continue
            }
            guard feed.status == 0 else {
                throw FetchError.feedFailed(feed.lastDiagnostic ?? "退出状态 \(feed.status)")
            }
            if parsed.seen == 0 {
                guard feed.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw FetchError.feedFailed("无法解析视频列表")
                }
                // 已出现登录失效时，空列表不足以确认重试恢复了会话。
                if sawInvalidCookies { continue }
            }
            if feed.invalidAccountCookies {
                log("获取列表期间登录凭据失效，已返回 \(parsed.seen) 条，订阅列表可能不完整")
            } else if sawInvalidCookies {
                log("重新读取 Chrome Cookie 后已成功获取订阅列表")
            }

            let ordered = parsed.dated + parsed.undated
            let first = Array(ordered.prefix(Self.detailPassSize))
            let pending = Array(ordered.dropFirst(Self.detailPassSize))
            log("轻量列表 \(parsed.seen) 条，预筛明显过旧 \(parsed.oldCount) 条")
            log("本轮获取 \(first.count) 条详情，其中 \(max(0, first.count - parsed.dated.count)) 条日期未知，剩余 \(pending.count) 条待检查")
            return (first, pending)
        }

        throw FetchError.feedFailed("重试后仍无法确认 YouTube 登录状态。请在 Chrome 中刷新 YouTube 的「订阅内容」页面，确认已登录后重试")
    }

    private nonisolated func parseFeed(
        _ output: String, cutoff: Date
    ) -> (dated: [VideoItem], undated: [VideoItem], seen: Int, oldCount: Int) {
        var seenIDs = Set<String>()
        var dated: [VideoItem] = []
        var undated: [VideoItem] = []
        var oldCount = 0
        // The flat-feed timestamp comes from rounded ages such as “2 days ago”.
        // Keep a three-day buffer and use only detail metadata for final decisions.
        let oldCutoff = cutoff.addingTimeInterval(-3 * 86_400)
        for json in jsonLines(output) {
            guard let id = json["id"] as? String, !id.isEmpty,
                  let title = json["title"] as? String,
                  let url = json["webpage_url"] as? String ?? json["url"] as? String,
                  seenIDs.insert(id).inserted else { continue }
            let liveStatus = json["live_status"] as? String
            let release = VideoPublication.unixDate(json["release_timestamp"])
            let estimated = VideoPublication.unixDate(json["timestamp"])
            let hint = release ?? estimated
            if let hint, hint < oldCutoff, estimated.map({ $0 < oldCutoff }) ?? true,
               liveStatus != "is_live", liveStatus != "is_upcoming", liveStatus != "post_live" {
                oldCount += 1
                continue
            }
            let publication = release.map { VideoPublication(start: $0, end: nil, source: "release_timestamp") }
            let video = VideoItem(
                id: id,
                title: title,
                channel: json["uploader"] as? String ?? json["channel"] as? String ?? "未知频道",
                url: url,
                publication: publication,
                liveStatus: liveStatus,
                duration: formatDuration(json["duration"]) ?? "未知时长",
                thumbnailURL: thumbnail(in: json)
            )
            if hint == nil {
                undated.append(video)
            } else {
                dated.append(video)
            }
        }
        return (dated, undated, seenIDs.count, oldCount)
    }

    private nonisolated func fetchDetails(
        for videos: [VideoItem],
        path: String,
        request: FetchRequest,
        log: (String) -> Void
    ) throws -> (videos: [VideoItem], failed: [VideoItem]) {
        guard !videos.isEmpty else { return ([], []) }
        var enriched: [VideoItem] = []
        var failed: [VideoItem] = []
        var needsDetails = videos
        let apiKey: String?
        do {
            apiKey = try YouTubeAPIKeyStore.load()
        } catch {
            log("无法读取钥匙串中的 YouTube API 密钥，详情查询将使用 yt-dlp")
            apiKey = nil
        }
        if let apiKey {
            let session = YouTubeDataAPI.makeSession()
            defer { session.finishTasksAndInvalidate() }
            (enriched, needsDetails) = try YouTubeDataAPI(apiKey: apiKey).enrich(
                videos, send: { try request.run($0, session: session) }, log: log
            )
        }

        let batchSize = 25
        for start in stride(from: 0, to: needsDetails.count, by: batchSize) {
            let end = min(start + batchSize, needsDetails.count)
            let batch = needsDetails[start..<end]
            log("获取视频详情 \(start + 1)–\(end) / \(needsDetails.count)")
            let urls = batch.map { "https://www.youtube.com/watch?v=\($0.id)" }
            let details: [[String: Any]]
            do {
                let result = try request.run(
                    path: path,
                    arguments: [
                        "--cookies-from-browser", "chrome",
                        "--extractor-args", "youtube:player_client=mweb",
                        "--ignore-no-formats-error", "--dump-json", "--skip-download",
                        "--ignore-errors", "--no-playlist",
                        "--socket-timeout", "15", "--retries", "1"
                    ] + urls,
                    timeout: Double(batch.count * 15 + 15),
                    log: log
                )
                details = jsonLines(result.output)
                if result.status != 0 {
                    log("详情进程退出状态 \(result.status)，将保留已返回的详情")
                }
            } catch {
                if request.isCancelled { throw error }
                log("本批详情获取失败（\(batch.count) 条）：\(error.localizedDescription)")
                failed.append(contentsOf: batch)
                continue
            }

            var detailByID: [String: [String: Any]] = [:]
            for detail in details {
                if let id = detail["id"] as? String { detailByID[id] = detail }
            }
            var matched = 0
            for video in batch {
                guard let detail = detailByID[video.id] else {
                    log("待重试「\(video.title)」[\(video.id)] · 未返回详情")
                    failed.append(video)
                    continue
                }
                matched += 1
                let liveStatus = detail["live_status"] as? String ?? video.liveStatus
                let detailsPublication = VideoPublication.resolve(detail, liveStatus: liveStatus)
                let publication = video.publication?.preferred(over: detailsPublication) ?? detailsPublication
                let updated = VideoItem(
                    id: video.id,
                    title: video.title,
                    channel: detail["uploader"] as? String ?? detail["channel"] as? String ?? video.channel,
                    url: video.url,
                    publication: publication,
                    liveStatus: liveStatus,
                    duration: formatDuration(detail["duration"]) ?? video.duration,
                    thumbnailURL: thumbnail(in: detail) ?? video.thumbnailURL
                )
                if publication == nil, liveStatus != "is_upcoming" {
                    log("待重试「\(video.title)」[\(video.id)] · 缺少可用发布时间")
                    failed.append(updated)
                } else {
                    enriched.append(updated)
                }
            }
            log("已匹配 \(matched)/\(batch.count) 条视频详情")
        }
        return (enriched, failed)
    }

    private nonisolated func thumbnail(in json: [String: Any]) -> URL? {
        let thumbnails = json["thumbnails"] as? [[String: Any]]
        guard let address = json["thumbnail"] as? String ?? thumbnails?.last?["url"] as? String,
              let url = URL(string: address), url.scheme == "https" else { return nil }
        return url
    }

    private nonisolated func jsonLines(_ output: String) -> [[String: Any]] {
        output.split(separator: "\n").compactMap { line in
            try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        }
    }

    private nonisolated func formatDuration(_ value: Any?) -> String? {
        guard let number = value as? NSNumber, let seconds = Int(exactly: number.doubleValue.rounded(.towardZero)),
              seconds >= 0 else { return nil }
        return VideoItem.durationText(seconds)
    }

    private nonisolated enum FetchError: LocalizedError {
        case feedFailed(String)
        case timedOut

        var errorDescription: String? {
            switch self {
            case .feedFailed(let detail): return "订阅获取失败：\(detail)"
            case .timedOut: return "yt-dlp 获取数据超时"
            }
        }
    }

    private nonisolated final class FetchRequest: @unchecked Sendable {
        private let lock = NSLock()
        private let cancellationSignal = DispatchSemaphore(value: 0)
        private var cancelled = false
        private var process: Process?
        private var networkTasks: Set<URLSessionDataTask> = []

        var isCancelled: Bool {
            lock.withLock { cancelled }
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                if let process, process.isRunning { process.terminate() }
                for task in networkTasks { task.cancel() }
            }
            cancellationSignal.signal()
        }

        func waitForRetry(seconds: Int) throws {
            _ = cancellationSignal.wait(timeout: .now() + .seconds(seconds))
            if isCancelled { throw CancellationError() }
        }

        func run(_ request: URLRequest, session: URLSession) throws -> (Data, HTTPURLResponse) {
            let response = NetworkResponse()
            let finished = DispatchSemaphore(value: 0)
            let task = session.dataTask(with: request) { data, urlResponse, error in
                if let error {
                    response.set(.failure(error))
                } else if let data, let urlResponse = urlResponse as? HTTPURLResponse {
                    response.set(.success((data, urlResponse)))
                } else {
                    response.set(.failure(URLError(.badServerResponse)))
                }
                finished.signal()
            }
            try lock.withLock {
                if cancelled { throw CancellationError() }
                networkTasks.insert(task)
                task.resume()
            }
            defer { _ = lock.withLock { networkTasks.remove(task) } }

            let wait = finished.wait(timeout: .now() + 15)
            if isCancelled { throw CancellationError() }
            if wait == .timedOut {
                task.cancel()
                throw URLError(.timedOut)
            }
            return try response.get()
        }

        func run(
            path: String,
            arguments: [String],
            timeout: TimeInterval,
            log: (String) -> Void
        ) throws -> (output: String, lastDiagnostic: String?, invalidAccountCookies: Bool, status: Int32) {
            // Keep stdout intact through process exit, including the final JSON line.
            let files = FileManager.default
            let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? files.removeItem(at: directory) }

            let stdout = directory.appendingPathComponent("stdout")
            let stderr = directory.appendingPathComponent("stderr")
            try Data().write(to: stdout)
            try Data().write(to: stderr)
            let outputHandle = try FileHandle(forWritingTo: stdout)
            defer { try? outputHandle.close() }
            let errorHandle = try FileHandle(forWritingTo: stderr)
            defer { try? errorHandle.close() }
            let diagnosticReader = try FileHandle(forReadingFrom: stderr)
            defer { try? diagnosticReader.close() }
            var pendingDiagnostics = Data()
            var lastDiagnostic: String?
            var invalidAccountCookies = false

            func readDiagnostics(final: Bool = false) throws {
                if let data = try diagnosticReader.readToEnd() { pendingDiagnostics.append(data) }
                let pieces = pendingDiagnostics.split(separator: 10, omittingEmptySubsequences: false)
                let lines = final ? pieces[...] : pieces.dropLast()
                pendingDiagnostics = final ? Data() : pieces.last.map { Data($0) } ?? Data()
                for bytes in lines {
                    let line = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !line.isEmpty else { continue }
                    let entry = String(line.prefix(900))
                    lastDiagnostic = entry
                    if YouTubeCookieRetry.reportsInvalidCookies(in: line) {
                        invalidAccountCookies = true
                    }
                    log("[yt-dlp] \(entry)")
                }
            }

            let finished = DispatchSemaphore(value: 0)
            let command = Process()
            command.executableURL = URL(fileURLWithPath: path)
            command.arguments = arguments
            command.standardOutput = outputHandle
            command.standardError = errorHandle
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
            environment["HOME"] = NSHomeDirectory()
            command.environment = environment
            command.terminationHandler = { _ in finished.signal() }

            try lock.withLock {
                if cancelled { throw CancellationError() }
                try command.run()
                process = command
            }
            defer {
                lock.withLock {
                    if command.isRunning { command.terminate() }
                    process = nil
                }
            }

            let deadline = DispatchTime.now() + timeout
            while finished.wait(timeout: min(deadline, .now() + 1)) == .timedOut {
                try readDiagnostics()
                if DispatchTime.now() >= deadline {
                    throw FetchError.timedOut
                }
            }
            if isCancelled { throw CancellationError() }
            try readDiagnostics(final: true)
            let output = try String(contentsOf: stdout, encoding: .utf8)
            return (output, lastDiagnostic, invalidAccountCookies, command.terminationStatus)
        }

        private final class NetworkResponse: @unchecked Sendable {
            private let lock = NSLock()
            private var result: Result<(Data, HTTPURLResponse), Error>?

            func set(_ response: Result<(Data, HTTPURLResponse), Error>) {
                lock.withLock { result = response }
            }

            func get() throws -> (Data, HTTPURLResponse) {
                try lock.withLock {
                    guard let result else { throw URLError(.badServerResponse) }
                    return try result.get()
                }
            }
        }
    }
}
