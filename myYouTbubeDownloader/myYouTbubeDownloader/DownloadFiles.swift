import Darwin
import Foundation

nonisolated enum DownloadFormat: String {
    case mp3 = "MP3"
    case mp4 = "MP4"
    case originalVideo = "视频"
}

nonisolated struct DownloadFiles {
    struct Artifact {
        let file: URL
        let publication: VideoPublication?
    }

    let directory: URL
    private let destination: URL
    private let reportName = "after-move.jsonl"
    private let infoName = "wechat-info.json"

    init(destination: URL) throws {
        self.destination = destination
        directory = destination.appendingPathComponent(".myYouTubeDownloader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    /// 供 yt-dlp 读取的元数据文件位置。
    var infoJSONURL: URL {
        directory.appendingPathComponent(infoName, isDirectory: false)
    }

    /// 视频号等需要自带请求头的站点。
    struct Source {
        let referer: String
        let userAgent: String
        /// 直接落盘的媒体地址。签名直链无法被 yt-dlp 命名，需给定文件名。
        let mediaURL: String
        let title: String
        /// 封面图地址。通用提取器取不到封面，需要写进 info.json 才能嵌入 MP3。
        let coverURL: String?

        var outputTemplate: String {
            let stem = title.isEmpty ? "video" : title
            // 百分号在 yt-dlp 输出模板里有特殊含义，需要转义。
            return "\(stem.sanitizedFileName.replacingOccurrences(of: "%", with: "%%")).%(ext)s"
        }

        /// 让 yt-dlp 跳过提取器直接下载，并把封面写进 info.json 供嵌入使用。
        func writeInfoJSON(to url: URL, identifier: String = "wechatchannels") throws {
            var info: [String: Any] = [
                "id": identifier,
                "title": title,
                "url": mediaURL,
                "ext": "mp4",
                "protocol": "https",
                "webpage_url": mediaURL,
                "extractor": "generic",
                "extractor_key": "Generic",
                "format_id": "http-mp4",
                "format": "http-mp4",
                "vcodec": "h264",
                "acodec": "aac",
            ]
            if let coverURL, !coverURL.isEmpty {
                info["thumbnails"] = [["url": coverURL, "id": 0]]
                info["thumbnail"] = coverURL
            }
            let data = try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])
            try data.write(to: url, options: .atomic)
        }
    }

    func arguments(
        url: String, format: DownloadFormat, singleVideo: Bool, useBrowserCookies: Bool = true,
        directConnection: Bool = false, source: Source? = nil, infoJSON: URL? = nil
    ) -> [String] {
        let fields = "%(.{filepath,timestamp,release_timestamp,upload_date,release_date,published,live_status})j"
        var arguments = [
            "--ignore-config",
            "--extractor-args", "youtube:player_js_variant=tv",
            "--no-overwrites", "--no-continue", "--part", "--no-simulate", "--progress", "--newline",
            "--progress-template", "download:\(DownloadProcessMessage.progressPrefix)%(progress)j",
            "--no-quiet",
            "--print-to-file", "after_move:\(fields)", reportName
        ]
        if let source {
            // 通用提取器给不出可用标题，标题由解析阶段直接写回队列。
            arguments += ["--referer", source.referer, "--user-agent", source.userAgent]
            arguments += ["-o", source.outputTemplate]
            if let infoJSON {
                arguments += ["--load-info-json", infoJSON.path]
            }
        } else {
            arguments += ["--print", "before_dl:\(DownloadProcessMessage.titlePrefix)%(title)j"]
        }
        if directConnection { arguments += ["--proxy", ""] }
        if useBrowserCookies { arguments += ["--cookies-from-browser", "chrome"] }
        if singleVideo { arguments.append("--no-playlist") }
        switch format {
        case .mp3:
            arguments += ["-x", "--audio-format", "mp3", "--embed-thumbnail"]
        case .mp4:
            arguments += ["-S", "vcodec:h264,acodec:aac", "--merge-output-format", "mp4/mkv", "--recode-video", "mp4"]
        case .originalVideo:
            break
        }
        // 使用 info.json 时 yt-dlp 会忽略 URL，再传一次只会产生警告。
        if infoJSON != nil { return arguments }
        return arguments + ["--", source?.mediaURL ?? url]
    }

    /// 是否已经产出可用的媒体文件。
    ///
    /// 报告文件、元数据文件和未完成的 `.part` 分段都不算产出。重试判断必须用它：
    /// 视频号与抖音会在下载前写入 info.json，若按整个目录是否为空来判断，
    /// 重试分支永远进不去。
    var hasMediaOutput: Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.contains { name in
            name != reportName && name != infoName
                && !name.hasSuffix(".part") && !name.hasSuffix(".ytdl")
        }
    }

    func artifacts() throws -> [Artifact] {
        let report = directory.appendingPathComponent(reportName)
        guard FileManager.default.fileExists(atPath: report.path) else { return [] }
        let output = try String(contentsOf: report, encoding: .utf8)
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        var seen = Set<URL>()
        return output.split(separator: "\n").compactMap { line in
            guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let path = json["filepath"] as? String, !path.isEmpty else { return nil }
            let file = URL(fileURLWithPath: path, relativeTo: directory)
                .resolvingSymlinksInPath().standardizedFileURL
            guard file.pathComponents.starts(with: root),
                  file.pathComponents.count > root.count,
                  file.lastPathComponent != reportName,
                  file.lastPathComponent != infoName,
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  seen.insert(file).inserted else { return nil }
            return Artifact(file: file, publication: VideoPublication.resolve(json))
        }
    }

    func install(_ artifact: Artifact, publication: VideoPublication?, finishedAt: Date) throws -> URL {
        let resolved = publication?.preferred(over: artifact.publication) ?? artifact.publication
        var baseName = artifact.file.deletingPathExtension().lastPathComponent
        if let date = resolved?.exactDate, date <= finishedAt {
            let hours = Int(finishedAt.timeIntervalSince(date) / 3600)
            baseName = "\(hours)H_\(baseName)"
        }
        let fileExtension = artifact.file.pathExtension
        for number in 1...10_000 {
            let name = number == 1 ? baseName : "\(baseName) (\(number))"
            var target = destination.appendingPathComponent(name)
            if !fileExtension.isEmpty { target.appendPathExtension(fileExtension) }
            // 批次重试会重新下载已经保存过的分段。同名且字节数一致视为同一份文件，
            // 直接复用已保存的那份，避免产生「Part 1 (2).mp4」这类重复。
            if number == 1,
               let staged = Self.fileSize(of: artifact.file),
               let existing = Self.fileSize(of: target),
               staged == existing {
                try? FileManager.default.removeItem(at: artifact.file)
                return target
            }
            // Staging and destination share a volume. RENAME_EXCL makes the move
            // fail if another file already occupies the destination.
            if renamex_np(artifact.file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            if error != .EEXIST { throw POSIXError(error) }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// 普通文件的字节数；不存在或不是普通文件时返回 nil。
    private static func fileSize(of url: URL) -> Int? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true else { return nil }
        return values.fileSize
    }

    func removeIfEmpty() throws -> Bool {
        let files = FileManager.default
        let report = directory.appendingPathComponent(reportName)
        if files.fileExists(atPath: report.path) {
            try files.removeItem(at: report)
        }
        let info = directory.appendingPathComponent(infoName)
        if files.fileExists(atPath: info.path) {
            try files.removeItem(at: info)
        }
        guard try files.contentsOfDirectory(atPath: directory.path).isEmpty else { return false }
        try files.removeItem(at: directory)
        return true
    }

    func discard() throws {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}

nonisolated struct DownloadKey: Hashable {
    let source: String
    let format: DownloadFormat

    init(url: String, youtubeID: String? = nil, format: DownloadFormat) {
        self.format = format
        if let id = youtubeID ?? Self.youtubeID(in: url) {
            source = "youtube:\(id)"
        } else if let address = URL(string: url), let id = XiaohongshuLink.noteID(in: address) {
            source = "xiaohongshu:\(id)"
        } else if let address = URL(string: url), let key = WeChatChannelsLink.videoKey(in: address) {
            source = "wechatchannels:\(key)"
        } else if let address = URL(string: url), let key = DouyinLink.videoKey(in: address) {
            source = "douyin:\(key)"
        } else if let address = URL(string: url), let key = BilibiliLink.videoKey(in: address) {
            source = "bilibili:\(key)"
        } else {
            source = url
        }
    }

    private static func youtubeID(in url: String) -> String? {
        let parsed = URLComponents(string: url)
        let host = parsed?.host?.lowercased() ?? ""
        let path = parsed?.path.split(separator: "/") ?? []
        var id: String?
        if host == "youtu.be" {
            id = path.first.map(String.init)
        } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            let query = parsed?.queryItems ?? []
            // A manual URL with an explicit playlist can be a different task.
            if query.contains(where: { $0.name == "list" }) { return nil }
            if path.first == "watch" {
                id = query.first(where: { $0.name == "v" })?.value
            } else if let first = path.first, ["shorts", "live", "embed"].contains(String(first)) {
                id = path.dropFirst().first.map(String.init)
            }
        } else if host.isEmpty {
            id = url
        }
        guard let id, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return id
    }
}

extension String {
    /// 去掉文件名里的非法字符，避免落盘失败。
    nonisolated var sanitizedFileName: String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\u{0}")
        let cleaned = components(separatedBy: illegal).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "video" }
        // 文件系统限制的是 255 个 UTF-8 字节而不是字符数：一个旗帜表情占 8 字节，
        // 按 120 个字符截断仍会超限。留出扩展名、`NH_` 前缀与重名序号的余量。
        return trimmed.truncated(toUTF8Bytes: 200)
    }

    /// 按 UTF-8 字节数截断，不切断字符。
    nonisolated func truncated(toUTF8Bytes limit: Int) -> String {
        guard utf8.count > limit else { return self }
        var result = ""
        var used = 0
        for character in self {
            let width = String(character).utf8.count
            if used + width > limit { break }
            result.append(character)
            used += width
        }
        return result.isEmpty ? "video" : result
    }
}
