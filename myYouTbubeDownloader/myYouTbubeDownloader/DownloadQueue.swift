import Combine
import Darwin
import Foundation

nonisolated struct DownloadItem: Identifiable {
    enum Status: String {
        case ready = "待开始"
        case waiting = "等待中"
        case downloading = "下载中"
        case finishing = "正在处理"
        case abandoning = "正在放弃"
        case abandoned = "已放弃"
        case removing = "正在删除"
        case completed = "已完成"
        case failed = "失败"

        var reservesKey: Bool {
            switch self {
            case .ready, .waiting, .downloading, .finishing, .abandoning, .abandoned, .removing: true
            case .completed, .failed: false
            }
        }

        var isActive: Bool {
            self == .downloading || self == .finishing || isStopping
        }

        var isStopping: Bool {
            self == .abandoning || self == .removing
        }

        var canStart: Bool {
            self == .ready || self == .abandoned
        }

        var canAbandon: Bool {
            self == .waiting || self == .downloading || self == .finishing
        }
    }

    let id = UUID()
    let url: String
    let key: DownloadKey
    let publication: VideoPublication?
    let singleVideo: Bool
    var title: String
    var status: Status
    var progress: Double?
    var sourceFormat: String?
    var transfer = ""
    var files: [URL] = []
    var logs: [String] = []

    var format: String {
        if key.format != .originalVideo { return key.format.rawValue }
        if let file = files.last, !file.pathExtension.isEmpty { return file.pathExtension.uppercased() }
        return sourceFormat ?? key.format.rawValue
    }
}

@MainActor
final class DownloadQueue: ObservableObject {
    @Published private(set) var items: [DownloadItem] = []
    @Published var convertToMp3 = true

    private let destination: URL
    private let locateDownloader: () throws -> String
    private var active: [UUID: Task<Void, Never>] = [:]
    private var processes: [UUID: Process] = [:]
    private var interruptedGroups: [UUID: pid_t] = [:]
    private var workspaces: [UUID: DownloadFiles] = [:]
    private let maxConcurrent = 3

    init(destination: URL? = nil, locateDownloader: @escaping () throws -> String = YtDlpLocator.shared.locate) {
        self.destination = destination ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        self.locateDownloader = locateDownloader
    }

    var canStart: Bool { items.contains { $0.status.canStart } }
    var hasActiveDownloads: Bool { items.contains { $0.status.canAbandon } }
    var subscriptionFormat: DownloadFormat { convertToMp3 ? .mp3 : .mp4 }

    @discardableResult
    func addLinks(_ input: String, convertToMp3: Bool) -> UUID? {
        let format: DownloadFormat = convertToMp3 ? .mp3 : .originalVideo
        let lines = input.split(whereSeparator: \.isNewline).compactMap { part -> String? in
            var url = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if let first = url.first, (first == "\"" || first == "'"), url.last == first, url.count >= 2 {
                url = String(url.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !url.isEmpty, url != "哔哩哔哩" else { return nil }
            return url
        }
        let extracted = lines.map { line -> (line: String, link: String?) in
            let link = XiaohongshuLink.extract(from: line)
                ?? WeChatChannelsLink.extract(from: line)
                ?? DouyinLink.extract(from: line)
                ?? BilibiliLink.extract(from: line)
            return (line, link)
        }
        // 分享文案常把标题、链接和「复制此消息打开…」说明分行粘贴。
        // 只要其中有一行识别出了分享链接，其余不含链接的行就是说明文字。
        let hasRecognizedLink = extracted.contains { $0.link != nil }
        let links = extracted.compactMap { entry -> DownloadItem? in
            if hasRecognizedLink, entry.link == nil { return nil }
            let url = entry.link ?? entry.line
            let isShareLink = entry.link != nil
            let title: String
            if let address = URL(string: url), !address.pathExtension.isEmpty {
                title = address.deletingPathExtension().lastPathComponent
            } else {
                title = url
            }
            return DownloadItem(
                url: url, key: DownloadKey(url: url, format: format),
                publication: nil,
                singleVideo: isShareLink,
                title: title, status: .ready
            )
        }
        return append(links)
    }

    @discardableResult
    func addVideos(_ videos: [VideoItem], start: Bool, format: DownloadFormat? = nil) -> UUID? {
        let format = format ?? subscriptionFormat
        let jobs = videos.map { video in
            DownloadItem(
                url: "https://www.youtube.com/watch?v=\(video.id)",
                key: DownloadKey(url: video.url, youtubeID: video.id, format: format),
                publication: video.publication, singleVideo: true, title: video.title,
                status: start ? .waiting : .ready
            )
        }
        if start {
            let keys = Set(jobs.map(\.key))
            for index in items.indices where items[index].status == .ready && keys.contains(items[index].key) {
                items[index].status = .waiting
            }
        }
        let first = append(jobs)
        if start { schedule() }
        return first
    }

    func contains(_ video: VideoItem) -> Bool {
        let key = DownloadKey(url: video.url, youtubeID: video.id, format: subscriptionFormat)
        return items.contains { $0.key == key && $0.status.reservesKey }
    }

    private func append(_ jobs: [DownloadItem]) -> UUID? {
        var keys = Set(items.filter { $0.status.reservesKey }.map(\.key))
        let accepted = jobs.filter { keys.insert($0.key).inserted }
        items.append(contentsOf: accepted)
        return accepted.first?.id
    }

    func startReady(_ ids: Set<UUID>? = nil) {
        for index in items.indices where items[index].status.canStart && (ids?.contains(items[index].id) ?? true) {
            if items[index].status == .abandoned { items[index].logs.removeAll() }
            items[index].status = .waiting
        }
        schedule()
    }

    func retry(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].status == .failed,
              !items.contains(where: { $0.id != id && $0.key == items[index].key && $0.status.reservesKey })
        else { return }
        guard clearWorkspace(for: id) else { return }
        items[index].status = .waiting
        items[index].progress = nil
        items[index].sourceFormat = nil
        items[index].transfer = ""
        items[index].logs.removeAll()
        schedule()
    }

    func abandon(_ ids: Set<UUID>? = nil) {
        for item in items.filter({ $0.status.canAbandon && (ids?.contains($0.id) ?? true) }) {
            stop(item.id, as: .abandoning)
        }
    }

    func remove(_ ids: Set<UUID>) {
        for item in items.filter({ ids.contains($0.id) && $0.status != .removing }) {
            stop(item.id, as: .removing)
        }
    }

    private func stop(_ id: UUID, as status: DownloadItem.Status) {
        let alreadyStopping = items.first { $0.id == id }?.status.isStopping == true
        update(id) {
            $0.status = status
            $0.transfer = ""
        }
        guard let task = active[id] else {
            finishStopping(id, as: status)
            return
        }
        guard !alreadyStopping else { return }
        task.cancel()
        if let process = processes[id] { interrupt(process, for: id) }
    }

    private func finishStopping(_ id: UUID, as status: DownloadItem.Status) {
        guard clearWorkspace(for: id) else { return }
        if status == .removing {
            items.removeAll { $0.id == id }
        } else {
            update(id) {
                $0.status = .abandoned
                $0.progress = nil
                $0.sourceFormat = nil
            }
            appendLog("已放弃本次下载，临时文件已清理", to: id)
        }
    }

    private func clearWorkspace(for id: UUID) -> Bool {
        do {
            try workspaces[id]?.discard()
            workspaces.removeValue(forKey: id)
            return true
        } catch {
            update(id) { $0.status = .failed }
            appendLog("无法删除临时下载文件 \(error.localizedDescription)", to: id)
            return false
        }
    }

    private func schedule() {
        while active.count < maxConcurrent, let index = items.firstIndex(where: { $0.status == .waiting }) {
            items[index].status = .downloading
            let job = items[index]
            active[job.id] = Task { await self.run(job) }
        }
    }

    private func run(_ job: DownloadItem) async {
        let id = job.id
        defer {
            active.removeValue(forKey: id)
            processes.removeValue(forKey: id)
            if let state = items.first(where: { $0.id == id })?.status, state.isStopping {
                finishStopping(id, as: state)
            }
            schedule()
        }
        guard !Task.isCancelled else { return }
        let url = await resolveDownloadURL(job.url)
        guard !Task.isCancelled else { return }

        do {
            let path = try locateDownloader()
            var files = try DownloadFiles(destination: destination)
            workspaces[id] = files
            appendLog(url, to: id)

            // 视频号与抖音的链接都要先换成带签名的媒体直链，并带上 CDN 校验所需的请求头。
            var source: DownloadFiles.Source?
            var publication: VideoPublication?
            var infoJSON: URL?
            let address = URL(string: url)
            let isWeChatChannels = address.map(WeChatChannelsLink.matches) == true
            let isDouyin = address.map(DouyinLink.matches) == true
            if isWeChatChannels || isDouyin {
                appendLog(isWeChatChannels ? "正在解析视频号链接" : "正在解析抖音链接", to: id)
                do {
                    let resolved: DownloadFiles.Source
                    let publishedAt: Date?
                    if isWeChatChannels {
                        let video = try await WeChatChannels.resolve(url)
                        resolved = DownloadFiles.Source(
                            referer: WeChatChannels.referer,
                            userAgent: WeChatChannels.userAgent,
                            mediaURL: video.mediaURL,
                            title: video.title,
                            coverURL: video.coverURL
                        )
                        publishedAt = video.publishedAt
                        appendLog("视频号解析成功：\(video.title)", to: id)
                    } else {
                        let video = try await DouyinResolver().resolve(url)
                        resolved = DownloadFiles.Source(
                            referer: "https://www.douyin.com/",
                            userAgent: DouyinResolver.userAgent,
                            mediaURL: video.mediaURL,
                            title: video.title,
                            coverURL: video.coverURL
                        )
                        publishedAt = video.publishedAt
                        appendLog("抖音解析成功：\(video.title)", to: id)
                    }
                    // 写进 info.json 后 yt-dlp 才能把封面嵌进 MP3。
                    try resolved.writeInfoJSON(to: files.infoJSONURL, identifier: isDouyin ? "douyin" : "wechatchannels")
                    source = resolved
                    infoJSON = files.infoJSONURL
                    if let publishedAt {
                        publication = VideoPublication(start: publishedAt, end: nil, source: "timestamp")
                    }
                    update(id) { $0.title = resolved.title }
                } catch {
                    // 解析被取消属于「放弃」，不能覆盖成「失败」，
                    // 否则退出时不会按放弃流程清理临时目录。
                    guard !Task.isCancelled else { return }
                    appendLog(error.localizedDescription, to: id)
                    update(id) { $0.status = .failed }
                    return
                }
            }

            func download(useBrowserCookies: Bool, directConnection: Bool = false) async throws -> DownloadProcessResult {
                try await runProcess(path: path, directory: files.directory, arguments: files.arguments(
                    url: url, format: job.key.format, singleVideo: job.singleVideo,
                    // 签名直链不依赖登录态，带上浏览器 Cookie 反而会多一次钥匙串访问。
                    useBrowserCookies: useBrowserCookies && source == nil,
                    directConnection: directConnection, source: source, infoJSON: infoJSON
                ), id: id)
            }
            let publicFirstSite: String?
            if address.map(XiaohongshuLink.matches) == true {
                publicFirstSite = "小红书"
            } else if address.map(Self.isWeiboURL) == true {
                publicFirstSite = "微博"
            } else {
                publicFirstSite = nil
            }
            var attempt = try await download(useBrowserCookies: publicFirstSite == nil)
            // B 站的 CDN 节点由服务端分配，偶尔会分到拒绝连接的坏节点（Connection refused）。
            // yt-dlp 只对同一个域名重试，不会换节点；重新跑一次完整流程能拿到新节点。
            // 放在 hasMediaOutput 判断之前：坏节点可能在 .part 之外留下已完成的音频流，
            // 那样 hasMediaOutput 会误判为「有产出」而跳过重试。
            let isBilibili = address.map(BilibiliLink.matches) == true
            if isBilibili, attempt.status != 0, !Task.isCancelled {
                let reason = attempt.http412 ? "B 站返回 HTTP 412" : "B 站节点连接失败"
                appendLog("\(reason)，重新请求新节点重试", to: id)
                attempt = try await download(useBrowserCookies: false, directConnection: true)
            }
            if attempt.status != 0, !files.hasMediaOutput, !Task.isCancelled {
                if let publicFirstSite {
                    appendLog("\(publicFirstSite)公开请求失败，尝试使用 Chrome 登录会话", to: id)
                    attempt = try await download(useBrowserCookies: true)
                } else if isWeChatChannels {
                    // 签名直链会过期，需要重新解析换一条新的签名地址。
                    appendLog("视频号直链可能已过期，重新解析后重试", to: id)
                    if let refreshed = try? await WeChatChannels.resolve(url) {
                        let retry = DownloadFiles.Source(
                            referer: WeChatChannels.referer,
                            userAgent: WeChatChannels.userAgent,
                            mediaURL: refreshed.mediaURL,
                            title: refreshed.title,
                            coverURL: refreshed.coverURL
                        )
                        try? retry.writeInfoJSON(to: files.infoJSONURL)
                        source = retry
                        attempt = try await download(useBrowserCookies: false)
                    }
                } else if isDouyin {
                    appendLog("抖音直链可能已过期，重新解析后重试", to: id)
                    if let refreshed = try? await DouyinResolver().resolve(url) {
                        let retry = DownloadFiles.Source(
                            referer: "https://www.douyin.com/",
                            userAgent: DouyinResolver.userAgent,
                            mediaURL: refreshed.mediaURL,
                            title: refreshed.title,
                            coverURL: refreshed.coverURL
                        )
                        try? retry.writeInfoJSON(to: files.infoJSONURL, identifier: "douyin")
                        source = retry
                        attempt = try await download(useBrowserCookies: false)
                    }
                } else if attempt.invalidYouTubeCookies {
                    let delays = YouTubeCookieRetry.delays
                    for (index, delay) in delays.enumerated() {
                        guard attempt.status != 0, attempt.invalidYouTubeCookies, !files.hasMediaOutput else { break }
                        try Task.checkCancellation()
                        if index == 0 {
                            appendLog("YouTube 登录 Cookie 失效，尝试自动刷新 Chrome 的「订阅内容」", to: id)
                            let message = await ChromeYouTubeRefresh.shared.refresh()
                            try Task.checkCancellation()
                            appendLog(message, to: id)
                        }
                        appendLog("YouTube 登录 Cookie 失效，\(delay) 秒后重新读取 Chrome Cookie（第 \(index + 1)/\(delays.count) 次重试）", to: id)
                        try await Task.sleep(for: .seconds(delay))
                        attempt = try await download(useBrowserCookies: true)
                    }
                }
            }
            guard !Task.isCancelled else { return }
            let result = install(files, for: job, publication: publication)
            let status = attempt.status
            if status == 0, result {
                update(id) {
                    $0.status = .completed
                    $0.progress = 1
                    $0.transfer = ""
                }
            } else {
                if status != 0, attempt.invalidYouTubeCookies {
                    appendLog("请在 Chrome 打开此 YouTube 视频，确认已登录且可以播放后，再重试下载", to: id)
                }
                if status != 0 { appendLog("下载退出状态 \(status)", to: id) }
                update(id) { $0.status = .failed }
            }
        } catch {
            guard !Task.isCancelled else { return }
            appendLog(error.localizedDescription, to: id)
            update(id) { $0.status = .failed }
            if let files = workspaces[id], (try? files.removeIfEmpty()) == true {
                workspaces.removeValue(forKey: id)
            }
        }
    }

    private func install(_ files: DownloadFiles, for job: DownloadItem, publication: VideoPublication? = nil) -> Bool {
        var installed = false
        var complete = true
        do {
            for artifact in try files.artifacts() {
                do {
                    let target = try files.install(
                        artifact, publication: publication ?? job.publication, finishedAt: Date()
                    )
                    update(job.id) { $0.files.append(target) }
                    installed = true
                    appendLog("已保存 \(target.lastPathComponent)", to: job.id)
                } catch {
                    complete = false
                    appendLog("无法保存文件 \(error.localizedDescription)", to: job.id)
                }
            }
        } catch {
            complete = false
            appendLog("无法读取下载结果 \(error.localizedDescription)", to: job.id)
        }
        if !installed { appendLog("未收到已完成的文件", to: job.id) }
        if (try? files.removeIfEmpty()) == true {
            workspaces.removeValue(forKey: job.id)
        } else {
            appendLog("剩余文件保留在 \(files.directory.path)", to: job.id)
        }
        return complete && installed
    }

    private func runProcess(
        path: String, directory: URL, arguments: [String], id: UUID
    ) async throws -> DownloadProcessResult {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let pipe = Pipe()
            let output = DownloadOutputLines()
            let exited = DispatchSemaphore(value: 0)
            let outputEnded = DispatchSemaphore(value: 0)
            process.executableURL = URL(fileURLWithPath: path)
            process.currentDirectoryURL = directory
            process.arguments = arguments
            var environment = ProcessInfo.processInfo.environment
            environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
            process.environment = environment
            process.standardOutput = pipe
            process.standardError = pipe

            let handle = pipe.fileHandleForReading
            handle.readabilityHandler = { reader in
                let data = reader.availableData
                if data.isEmpty { reader.readabilityHandler = nil }
                let lines = output.consume(data, atEOF: data.isEmpty)
                DispatchQueue.main.async {
                    guard self.processes[id] === process else { return }
                    self.receive(lines, for: id)
                }
                if data.isEmpty { outputEnded.signal() }
            }
            process.terminationHandler = { process in
                exited.signal()
                DispatchQueue.main.async {
                    if let group = self.interruptedGroups.removeValue(forKey: id) {
                        // The downloader can exit before its helpers finish shutting down.
                        kill(-group, SIGKILL)
                    }
                }
                // Wait briefly for the final stderr lines, even when yt-dlp exits immediately.
                _ = outputEnded.wait(timeout: .now() + .milliseconds(500))
                DispatchQueue.main.async {
                    handle.readabilityHandler = nil
                    self.receive(output.consume(Data(), atEOF: true), for: id)
                    continuation.resume(returning: DownloadProcessResult(
                        status: process.terminationStatus,
                        http412: output.receivedHTTP412,
                        invalidYouTubeCookies: process.terminationReason == .exit && output.receivedInvalidYouTubeCookies
                    ))
                }
            }
            do {
                try process.run()
                processes[id] = process
            } catch {
                handle.readabilityHandler = nil
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.global(qos: .utility).async {
                guard exited.wait(timeout: .now() + 3600) == .timedOut else { return }
                DispatchQueue.main.async {
                    guard self.processes[id] === process, process.isRunning else { return }
                    self.appendLog("下载超时（60 分钟），正在终止", to: id)
                    self.interrupt(process, for: id)
                }
            }
        }
    }

    private func interrupt(_ process: Process, for id: UUID) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        // Foundation launches the downloader in its own process group on macOS.
        // Signal its helpers as well when the group can be verified.
        let hasOwnGroup = getpgid(pid) == pid
        if hasOwnGroup { interruptedGroups[id] = pid }
        let target = hasOwnGroup ? -pid : pid
        kill(target, SIGINT)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard self.processes[id] === process, process.isRunning else { return }
            kill(target, SIGKILL)
        }
    }

    private func receive(_ lines: [String], for id: UUID) {
        guard !lines.isEmpty else { return }
        update(id) { item in
            for line in lines {
                if let title = DownloadProcessMessage.title(in: line) {
                    item.title = title
                } else if let progress = DownloadProcessMessage.progress(in: line) {
                    guard !item.status.isStopping else { continue }
                    item.progress = progress.fraction
                    item.sourceFormat = progress.format ?? item.sourceFormat
                    item.transfer = progress.transfer
                    item.status = progress.finished ? .finishing : .downloading
                } else {
                    item.logs.append(line)
                }
            }
            if item.logs.count > 500 { item.logs.removeFirst(item.logs.count - 500) }
        }
    }

    private func appendLog(_ line: String, to id: UUID) {
        update(id) {
            $0.logs.append(line)
            if $0.logs.count > 500 { $0.logs.removeFirst($0.logs.count - 500) }
        }
    }

    private func update(_ id: UUID, _ change: (inout DownloadItem) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) {
            change(&items[index])
        }
    }

    private func resolveDownloadURL(_ input: String) async -> String {
        guard let original = URL(string: input) else { return input }
        var resolved = original
        if original.host?.lowercased() == "t.cn" {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 20
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            var request = URLRequest(url: original)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
            if let (_, response) = try? await session.data(for: request), let url = response.url {
                resolved = url
            }
        }
        if resolved.host?.lowercased() == "passport.weibo.com",
           let target = URLComponents(url: resolved, resolvingAgainstBaseURL: false)?.queryItems?
               .first(where: { $0.name.caseInsensitiveCompare("url") == .orderedSame })?.value,
           let address = URL(string: target),
           address.scheme == "https" || address.scheme == "http",
           Self.isWeiboURL(address) {
            resolved = address
        }
        return resolved == original ? input : resolved.absoluteString
    }

    private static func isWeiboURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "weibo.com" || host.hasSuffix(".weibo.com") || host == "weibo.cn" || host.hasSuffix(".weibo.cn")
    }
}

nonisolated enum DownloadProcessMessage {
    static let titlePrefix = "APP_TITLE "
    static let progressPrefix = "APP_PROGRESS "

    static func title(in line: String) -> String? {
        guard line.hasPrefix(titlePrefix) else { return nil }
        return try? JSONDecoder().decode(String.self, from: Data(line.dropFirst(titlePrefix.count).utf8))
    }

    static func progress(in line: String) -> (fraction: Double?, transfer: String, format: String?, finished: Bool)? {
        guard line.hasPrefix(progressPrefix),
              let json = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(progressPrefix.count).utf8)) as? [String: Any]
        else { return nil }
        let finished = json["status"] as? String == "finished"
        let total = json["total_bytes"] as? Double ?? json["total_bytes_estimate"] as? Double
        let downloaded = json["downloaded_bytes"] as? Double
        let fraction: Double?
        if finished {
            fraction = 1
        } else if let total, total > 0, let downloaded, downloaded.isFinite {
            fraction = min(max(0, downloaded / total), 1)
        } else {
            fraction = nil
        }
        let speed = (json["_speed_str"] as? String)?.trimmingCharacters(in: .whitespaces)
        let eta = (json["_eta_str"] as? String)?.trimmingCharacters(in: .whitespaces)
        let transfer = [speed, eta].compactMap { $0 }.filter { !$0.isEmpty && $0 != "Unknown" }.joined(separator: " · ")
        let suffix = (json["filename"] as? String).map { URL(fileURLWithPath: $0).pathExtension.uppercased() }
        return (fraction, transfer, suffix?.isEmpty == false ? suffix : nil, finished)
    }
}

private nonisolated struct DownloadProcessResult {
    let status: Int32
    let http412: Bool
    let invalidYouTubeCookies: Bool
}

private nonisolated final class DownloadOutputLines: @unchecked Sendable {
    private let lock = NSLock()
    private var remainder = Data()
    private var http412 = false
    private var invalidYouTubeCookies = false

    var receivedHTTP412: Bool { lock.withLock { http412 } }
    var receivedInvalidYouTubeCookies: Bool { lock.withLock { invalidYouTubeCookies } }

    func consume(_ incoming: Data, atEOF: Bool) -> [String] {
        lock.withLock {
            remainder.append(incoming)
            let lines = remainder.split(separator: 10, omittingEmptySubsequences: false)
            let complete = atEOF ? lines[...] : lines.dropLast()
            remainder = atEOF ? Data() : lines.last.map(Data.init) ?? Data()
            let messages = complete.map {
                String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines)
            }.filter { !$0.isEmpty }
            if messages.contains(where: {
                $0.hasPrefix("ERROR:") && ($0.contains("HTTP Error 412") || $0.contains("Request is blocked by server (412)"))
            }) {
                http412 = true
            }
            if messages.contains(where: {
                ($0.hasPrefix("WARNING: [youtube]") || $0.hasPrefix("WARNING: [youtube:"))
                    && YouTubeCookieRetry.reportsInvalidCookies(in: $0)
            }) {
                invalidYouTubeCookies = true
            }
            return messages
        }
    }
}
