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

    init(destination: URL) throws {
        self.destination = destination
        directory = destination.appendingPathComponent(".myYouTubeDownloader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func arguments(
        url: String, format: DownloadFormat, singleVideo: Bool, useBrowserCookies: Bool = true,
        directConnection: Bool = false
    ) -> [String] {
        let fields = "%(.{filepath,timestamp,release_timestamp,upload_date,release_date,published,live_status})j"
        var arguments = [
            "--ignore-config",
            "--extractor-args", "youtube:player_js_variant=tv",
            "--no-overwrites", "--no-continue", "--part", "--no-simulate", "--progress", "--newline",
            "--print", "before_dl:\(DownloadProcessMessage.titlePrefix)%(title)j",
            "--progress-template", "download:\(DownloadProcessMessage.progressPrefix)%(progress)j",
            "--no-quiet",
            "--print-to-file", "after_move:\(fields)", reportName
        ]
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
        return arguments + ["--", url]
    }

    var isEmpty: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true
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
            // Staging and destination share a volume. RENAME_EXCL makes the move
            // fail if another file already occupies the destination.
            if renamex_np(artifact.file.path, target.path, UInt32(RENAME_EXCL)) == 0 { return target }
            let error = POSIXErrorCode(rawValue: errno) ?? .EIO
            if error != .EEXIST { throw POSIXError(error) }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    func removeIfEmpty() throws -> Bool {
        let files = FileManager.default
        let report = directory.appendingPathComponent(reportName)
        if files.fileExists(atPath: report.path) {
            try files.removeItem(at: report)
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
