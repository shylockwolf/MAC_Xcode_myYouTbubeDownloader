//
//  ContentView.swift
//  myYouTbubeDownloader
//
//  Created by Shylock Wolf on 2026/1/29.
//

import SwiftUI
import Foundation
import AppKit

struct ContentView: View {
    @State private var urlInputs = ["", "", "", "", "", "", "", "", "", "", "", ""]
    @State private var downloadRecords: [String] = []
    
    // 多通道并发支持
    @State private var slotLogs: [[String]] = [[], [], []]
    @State private var activeSlots: [Int?] = [nil, nil, nil]
    @State private var downloadTasks: [Process?] = [nil, nil, nil]
    
    @State private var isProcessing = false
    @State private var convertToMp3 = true
    @State private var completedTasks: Set<Int> = []
    
    @State private var pendingTasks: [(index: Int, url: String)] = []
    @State private var urlToPublishDate: [String: Date] = [:]
    
    // 动画状态
    @State private var buttonScale: CGFloat = 1.0
    @State private var showCompletionAnimation = false
    
    // 订阅窗口控制器
    @State private var subscriptionsController: SubscriptionsWindowController?
    
    // 添加URL结果消息
    @State private var addURLMessage: String?
    @State private var showAddURLMessage: Bool = false

    var body: some View {
        HSplitView {
            // 左侧：现代化侧边栏
            sidebarView
            
            // 右侧：现代化日志面板
            logsPanelView
        }
        .frame(minWidth: 1100, minHeight: 600)
        .background(.windowBackground)
        .onReceive(NotificationCenter.default.publisher(for: .addURLToDownload)) { notification in
            if let url = notification.userInfo?["url"] as? String {
                if let publishTimeInterval = notification.userInfo?["publishDate"] as? TimeInterval {
                    urlToPublishDate[url] = Date(timeIntervalSince1970: publishTimeInterval)
                }
                addURLToFirstEmptySlot(url: url)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .startDownloadFromSubscriptions)) { _ in
            subscriptionsController?.closeWindow()
            startDownload()
        }
        .onReceive(NotificationCenter.default.publisher(for: .scheduledAutoDownload)) { _ in
            openSubscriptionsWindow()
        }
        .overlay(
            Group {
                if showAddURLMessage, let message = addURLMessage {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            Image(systemName: message.contains("失败") ? "xmark.circle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(message.contains("失败") ? .red : .green)
                            Text(message)
                                .font(.system(size: 14, weight: .medium))
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(Color(NSColor.controlBackgroundColor))
                                .shadow(color: Color.black.opacity(0.2), radius: 8, x: 0, y: 4)
                        )
                        .padding(.bottom, 12)
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            withAnimation {
                                showAddURLMessage = false
                            }
                        }
                    }
                }
            }
        )
    }
    
    // MARK: - 添加URL到第一个空位
    private func addURLToFirstEmptySlot(url: String) {
        // 查找第一个空的输入框
        for index in 0..<urlInputs.count {
            if urlInputs[index].isEmpty {
                urlInputs[index] = url
                addURLMessage = "已添加到下载位置 \(index + 1)"
                withAnimation {
                    showAddURLMessage = true
                }
                // 发送结果通知到订阅窗口
                NotificationCenter.default.post(
                    name: .addURLResult,
                    object: nil,
                    userInfo: ["result": "已添加到下载位置 \(index + 1)", "url": url]
                )
                return
            }
        }
        // 没有空位
        addURLMessage = "添加失败：下载列表已满"
        withAnimation {
            showAddURLMessage = true
        }
        // 发送结果通知到订阅窗口
        NotificationCenter.default.post(
            name: .addURLResult,
            object: nil,
            userInfo: ["result": "添加失败：下载列表已满", "url": url]
        )
    }
    
    // MARK: - 侧边栏视图
    private var sidebarView: some View {
        VStack(spacing: 0) {
            // 标题区域
            sidebarHeader
            
            Divider()
            
            // 任务列表
            VStack(spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(0..<12, id: \.self) { index in
                        TaskInputCard(
                            index: index,
                            url: $urlInputs[index],
                            isCompleted: completedTasks.contains(index),
                            activeSlot: activeSlots.firstIndex(of: index)
                        )
                    }
                }
                .padding(16)
            }
            
            Divider()
            
            // 控制区域
            controlSection
        }
        .frame(minWidth: 560, maxWidth: 640, maxHeight: .infinity, alignment: .top)
        .background(Color(NSColor.windowBackgroundColor))
    }
    
    // MARK: - 侧边栏标题
    private var sidebarHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("YouTube 下载器")
                        .font(.system(size: 16, weight: .semibold))
                    
                    Text("支持批量下载与 MP3 转换")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }
    
    // MARK: - 控制区域
    private var controlSection: some View {
        VStack(spacing: 16) {
            // 格式选择
            HStack {
                Image(systemName: convertToMp3 ? "music.note" : "film")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                
                Toggle("转换为 MP3 格式", isOn: $convertToMp3)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                
                Spacer()
            }
            .padding(.horizontal, 12)
            
            // 操作按钮
            HStack(spacing: 12) {
                // 订阅按钮
                Button(action: openSubscriptionsWindow) {
                    Text("查看订阅")
                        .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("查看订阅")
                
                // 取消按钮
                Button(action: cancelDownload) {
                    Text("取消下载")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isProcessing)
                
                // 主按钮
                Button(action: {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                        buttonScale = 0.95
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                            buttonScale = 1.0
                        }
                    }
                    startDownload()
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: isProcessing ? "arrow.clockwise" : "arrow.down")
                            .font(.system(size: 12, weight: .medium))
                        
                        Text(isProcessing ? "下载中..." : "开始下载")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isProcessing || urlInputs.allSatisfy { $0.isEmpty })
                .scaleEffect(buttonScale)
                
                // 退出按钮
                Button(action: {
                    NSApplication.shared.terminate(nil)
                }) {
                    Text("退出应用")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)

            DownloadRecordsCard(records: downloadRecords)
                .padding(.horizontal, 12)
            
            Spacer()
            
            // 状态信息
            HStack {
                Text(getStatusText())
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                Text("v2.6.7")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .background(.bar)
    }
    
    // MARK: - 日志面板
    private var logsPanelView: some View {
        VStack(spacing: 0) {
            // 面板标题
            logsHeader
            
            Divider()
            
            // 日志内容 - 三个通道平分高度
            VStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { index in
                    LogSlotCard(
                        slotNumber: index + 1,
                        logs: slotLogs[index],
                        isActive: activeSlots[index] != nil,
                        taskIndex: activeSlots[index]
                    )
                    .frame(maxHeight: .infinity)
                }
            }
            .padding(12)
            .background(Color(NSColor.textBackgroundColor))
        }
        .frame(minWidth: 500, maxHeight: .infinity, alignment: .top)
    }
    
    // MARK: - 日志标题
    private var logsHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "terminal")
                    .font(.system(size: 13))
                Text("下载日志")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.primary)
            
            Spacer()
            
            HStack(spacing: 16) {
                // 并发指示器
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(activeSlots[index] != nil ? Color.accentColor : Color.gray.opacity(0.3))
                            .frame(width: 6, height: 6)
                    }
                }
                
                if isProcessing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.8)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }
    
    // MARK: - 状态文本
    private func getStatusText() -> String {
        let activeCount = activeSlots.compactMap { $0 }.count
        let completedCount = completedTasks.count
        let totalCount = urlInputs.filter { !$0.isEmpty }.count
        
        if isProcessing {
            return "并发: \(activeCount) | 完成: \(completedCount)/\(totalCount)"
        } else if completedCount > 0 {
            return "已完成: \(completedCount) 个任务"
        } else {
            return "准备就绪"
        }
    }

    private func extractFinalFilename(from logs: [String]) -> String? {
        let exts = [".mp3", ".m4a", ".wav", ".flac", ".aac", ".mp4", ".webm", ".mkv"]
        for line in logs.reversed() {
            if let range = line.range(of: "Destination: ") {
                let name = String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { return name }
            }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let ext = exts.first(where: { trimmed.lowercased().hasSuffix($0) }) {
                return trimmed.components(separatedBy: " ").last(where: { $0.lowercased().hasSuffix(ext) })
            }
        }
        return nil
    }
    
    
    
    // MARK: - 处理 URL（解决微博短链接问题）
    private func processURL(_ url: String, logSlot: Int) -> String {
        var processedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // 先处理 passport.weibo.com 登录跳转链接
        if processedURL.contains("passport.weibo.com/visitor") {
            appendLog(slotIndex: logSlot, message: "[URL处理] 检测到 passport 链接，正在提取...")
            if let extracted = extractURLFromWeiboPassport(processedURL) {
                processedURL = extracted
                appendLog(slotIndex: logSlot, message: "[URL处理] 提取结果: \(extracted)")
            }
        }
        // 处理 t.cn 短链接
        else if processedURL.contains("t.cn") {
            appendLog(slotIndex: logSlot, message: "[URL处理] 检测到 t.cn 短链接，正在展开...")
            if let expandedURL = expandShortURL(processedURL, logSlot: logSlot) {
                processedURL = expandedURL
                appendLog(slotIndex: logSlot, message: "[URL处理] 展开结果: \(expandedURL)")
                
                // 如果展开后是 passport.weibo.com，再次提取
                if processedURL.contains("passport.weibo.com/visitor") {
                    appendLog(slotIndex: logSlot, message: "[URL处理] 展开后仍是 passport，再次提取...")
                    if let extracted = extractURLFromWeiboPassport(processedURL) {
                        processedURL = extracted
                        appendLog(slotIndex: logSlot, message: "[URL处理] 最终提取: \(extracted)")
                    }
                }
            } else {
                appendLog(slotIndex: logSlot, message: "[URL处理] ⚠️ 短链接展开失败，使用原始URL")
            }
        }
        
        return processedURL
    }
    
    // MARK: - 展开短链接（带浏览器 User-Agent）
    private func expandShortURL(_ shortURL: String, logSlot: Int) -> String? {
        appendLog(slotIndex: logSlot, message: "[短链接展开] 开始处理: \(shortURL)")
        
        guard let url = URL(string: shortURL) else {
            appendLog(slotIndex: logSlot, message: "[短链接展开] ❌ 无效的URL")
            return nil
        }
        
        let semaphore = DispatchSemaphore(value: 0)
        var finalURL: String?
        let redirectChain: [String] = [shortURL]
        
        // 配置 URLSession，使用浏览器 User-Agent
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        
        let delegate = ShortURLRedirectDelegate(redirectChain: redirectChain)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        request.httpMethod = "GET"
        
        let task = session.dataTask(with: request) { data, response, error in
            if let error = error {
                print("[短链接展开] 网络错误: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    self.appendLog(slotIndex: logSlot, message: "[短链接展开] ❌ 网络错误: \(error.localizedDescription)")
                }
            } else if let httpResponse = response as? HTTPURLResponse {
                print("[短链接展开] 状态码: \(httpResponse.statusCode)")
                DispatchQueue.main.async {
                    self.appendLog(slotIndex: logSlot, message: "[短链接展开] 状态码: \(httpResponse.statusCode)")
                    self.appendLog(slotIndex: logSlot, message: "[短链接展开] 重定向链: \(delegate.redirectChain)")
                }
                
                // 获取最终 URL
                if let lastURL = delegate.redirectChain.last {
                    finalURL = lastURL
                } else if let location = httpResponse.url?.absoluteString {
                    finalURL = location
                }
            }
            semaphore.signal()
        }
        
        task.resume()
        let result = semaphore.wait(timeout: .now() + 20)
        
        if result == .timedOut {
            appendLog(slotIndex: logSlot, message: "[短链接展开] ❌ 超时")
            task.cancel()
            return nil
        }
        
        // 如果最终URL是 passport.weibo.com，从中提取实际URL
        if let url = finalURL, url.contains("passport.weibo.com") {
            appendLog(slotIndex: logSlot, message: "[短链接展开] 检测到 passport URL，提取中...")
            if let extracted = extractURLFromWeiboPassport(url) {
                appendLog(slotIndex: logSlot, message: "[短链接展开] ✅ 提取成功: \(extracted)")
                return extracted
            } else {
                appendLog(slotIndex: logSlot, message: "[短链接展开] ❌ 提取失败")
            }
        } else if let url = finalURL {
            appendLog(slotIndex: logSlot, message: "[短链接展开] ✅ 最终URL: \(url)")
        }
        
        return finalURL
    }
    
    // MARK: - 从微博 passport URL 提取实际URL
    private func extractURLFromWeiboPassport(_ passportURL: String) -> String? {
        // 直接用字符串操作查找 url= 参数（避免 URLComponents 把 url 值内部的 & 当作参数分隔符）
        guard let range = passportURL.range(of: "url=", options: .caseInsensitive) else {
            print("[passport提取] 未找到 url= 参数")
            return nil
        }
        
        // 提取 url= 后面的内容到字符串结尾
        let encodedURL = String(passportURL[range.upperBound...])
        
        // URL 解码
        if let decodedURL = encodedURL.removingPercentEncoding {
            print("[passport提取] 解码后: \(decodedURL)")
            return decodedURL
        }
        
        // 如果解码失败，直接返回原始值
        return encodedURL.isEmpty ? nil : encodedURL
    }
    
    private func startDownload() {
        isProcessing = true
        completedTasks.removeAll()
        // 重置日志和状态
        for i in 0..<3 {
            slotLogs[i] = []
            activeSlots[i] = nil
            downloadTasks[i] = nil
        }
        
        // 收集任务
        pendingTasks = []
        for index in 0..<12 {
            if !urlInputs[index].isEmpty {
                let url = urlInputs[index]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\"", with: "")
                    .replacingOccurrences(of: "'", with: "")
                pendingTasks.append((index, url))
            }
        }
        
        if pendingTasks.isEmpty {
            isProcessing = false
            return
        }
        
        // 触发调度
        scheduleTasks()
    }
    
    private func scheduleTasks() {
        // 检查是否有空闲 Slot 且有待处理任务
        for i in 0..<3 {
            if downloadTasks[i] == nil {
                if !pendingTasks.isEmpty {
                    let task = pendingTasks.removeFirst()
                    processTask(task: task, slotIndex: i)
                }
            }
        }
        
        // 检查是否所有任务都完成
        checkAllFinished()
    }
    
    private func checkAllFinished() {
        // 如果没有待处理任务，且所有 Slot 都是空闲的
        let allSlotsIdle = downloadTasks.allSatisfy { $0 == nil }
        if pendingTasks.isEmpty && allSlotsIdle {
            isProcessing = false
        }
    }
    
    private func processTask(task: (index: Int, url: String), slotIndex: Int) {
        let index = task.index
        let originalURL = task.url
        
        // 先清空日志
        slotLogs[slotIndex] = []
        activeSlots[slotIndex] = index
        
        // 处理 URL
        appendLog(slotIndex: slotIndex, message: "[URL处理] 开始处理...")
        let processedURL = processURL(originalURL, logSlot: slotIndex)
        
        // 记录URL处理过程
        appendLog(slotIndex: slotIndex, message: "[URL处理] 原始URL: \(originalURL)")
        appendLog(slotIndex: slotIndex, message: "[URL处理] 处理后: \(processedURL)")
        
        let url = processedURL
        
        // 获取下载目录
        let downloadsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory() + "/Downloads"
        // yt-dlp 的可执行路径（兼容 Intel 与 Apple Silicon）
        let ytDlpPath: String
        do {
            ytDlpPath = try YtDlpLocator.shared.locate()
            appendLog(slotIndex: slotIndex, message: "找到 yt-dlp: \(ytDlpPath)")
        } catch {
            appendLog(slotIndex: slotIndex, message: "❌ 错误：\(error.localizedDescription)")
            downloadTasks[slotIndex] = nil
            activeSlots[slotIndex] = nil
            scheduleTasks()
            return
        }
        
        // player_js_variant=tv：main 播放器脚本的 n challenge 求解失败（SABR 实验下格式 URL 丢失），
        // tv 变体可正常解析；--cookies-from-browser chrome 用于通过 YouTube 的机器人校验
        var command = "\"\(ytDlpPath)\" --cookies-from-browser chrome --extractor-args \"youtube:player_js_variant=tv\" --write-info-json"
        if convertToMp3 {
            command += " -x --audio-format mp3 --embed-thumbnail"
        }
        command += " \"\(url)\""
        
        appendLog(slotIndex: slotIndex, message: "=== 开始下载视频 \(index + 1) ===")
        appendLog(slotIndex: slotIndex, message: "执行命令: \(command)")
        appendLog(slotIndex: slotIndex, message: "工作目录: \(downloadsPath)")
        appendLog(slotIndex: slotIndex, message: "")
        
        executeCommand(command: command, workingDirectory: downloadsPath, slotIndex: slotIndex) { success in
            DispatchQueue.main.async {
                if success {
                    self.appendLog(slotIndex: slotIndex, message: "✓ 视频 \(index + 1) 下载完成")
                    
                    if let finalName = self.extractFinalFilename(from: self.slotLogs[slotIndex]) {
                        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
                        let originalPath = downloadsDir.appendingPathComponent(finalName)
                        
                        self.appendLog(slotIndex: slotIndex, message: "📁 下载文件: \(finalName)")
                        
                        var publishDate = self.urlToPublishDate[url]
                        
                        if publishDate == nil {
                            let fileNameWithoutExt = finalName.components(separatedBy: ".").dropLast().joined(separator: ".")
                            let infoJsonPath = downloadsDir.appendingPathComponent(fileNameWithoutExt + ".info.json")
                            
                            self.appendLog(slotIndex: slotIndex, message: "🔍 尝试读取 info.json: \(infoJsonPath.lastPathComponent)")
                            
                            if FileManager.default.fileExists(atPath: infoJsonPath.path) {
                                do {
                                    let data = try Data(contentsOf: infoJsonPath)
                                    if let json = try JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] {
                                        if let uploadDate = json["upload_date"] as? String {
                                            let formatter = DateFormatter()
                                            formatter.dateFormat = "yyyyMMdd"
                                            if let date = formatter.date(from: uploadDate) {
                                                publishDate = date
                                                self.appendLog(slotIndex: slotIndex, message: "✅ 从 info.json 获取发布日期: \(uploadDate)")
                                            } else {
                                                self.appendLog(slotIndex: slotIndex, message: "⚠️ 日期格式解析失败: \(uploadDate)")
                                            }
                                        } else if let releaseDate = json["release_date"] as? String {
                                            let formatter = DateFormatter()
                                            formatter.dateFormat = "yyyyMMdd"
                                            if let date = formatter.date(from: releaseDate) {
                                                publishDate = date
                                                self.appendLog(slotIndex: slotIndex, message: "✅ 从 info.json 获取发布日期: \(releaseDate)")
                                            } else {
                                                self.appendLog(slotIndex: slotIndex, message: "⚠️ 日期格式解析失败: \(releaseDate)")
                                            }
                                        } else {
                                            self.appendLog(slotIndex: slotIndex, message: "⚠️ info.json 中未找到 upload_date 或 release_date")
                                        }
                                    }
                                    try FileManager.default.removeItem(at: infoJsonPath)
                                    self.appendLog(slotIndex: slotIndex, message: "🗑️ 已删除 info.json")
                                } catch {
                                    self.appendLog(slotIndex: slotIndex, message: "⚠️ 读取 info.json 失败: \(error.localizedDescription)")
                                }
                            } else {
                                self.appendLog(slotIndex: slotIndex, message: "❌ info.json 不存在")
                            }
                        } else {
                            self.appendLog(slotIndex: slotIndex, message: "✅ 使用订阅页面传递的发布日期")
                        }
                        
                        if let publishDate = publishDate {
                            let hoursDiff = Int(Date().timeIntervalSince(publishDate) / 3600)
                            let prefix = "\(hoursDiff)H_"
                            let newName = prefix + finalName
                            let newPath = downloadsDir.appendingPathComponent(newName)
                            
                            do {
                                if FileManager.default.fileExists(atPath: newPath.path) {
                                    try FileManager.default.removeItem(at: newPath)
                                }
                                try FileManager.default.moveItem(at: originalPath, to: newPath)
                                self.appendLog(slotIndex: slotIndex, message: "📝 重命名文件: \(finalName) → \(newName)")
                                self.downloadRecords.append(newName)
                            } catch {
                                self.appendLog(slotIndex: slotIndex, message: "⚠️ 重命名失败: \(error.localizedDescription)")
                                self.downloadRecords.append(finalName)
                            }
                            self.urlToPublishDate.removeValue(forKey: url)
                        } else {
                            self.appendLog(slotIndex: slotIndex, message: "⚠️ 无法获取发布日期，跳过重命名")
                            self.downloadRecords.append(finalName)
                        }
                        
                        // 无论是否重命名，都清理 info.json 文件
                        let baseName = finalName.components(separatedBy: ".").dropLast().joined(separator: ".")
                        let infoJsonPath = downloadsDir.appendingPathComponent(baseName + ".info.json")
                        if FileManager.default.fileExists(atPath: infoJsonPath.path) {
                            try? FileManager.default.removeItem(at: infoJsonPath)
                            self.appendLog(slotIndex: slotIndex, message: "🗑️ 已清理 info.json")
                        }
                    } else {
                        self.appendLog(slotIndex: slotIndex, message: "❌ 无法从日志中提取文件名")
                    }
                    
                    self.urlInputs[index] = ""
                    self.completedTasks.remove(index)
                } else {
                    self.appendLog(slotIndex: slotIndex, message: "✗ 视频 \(index + 1) 下载失败")
                }
                
                // 任务结束，释放 Slot
                self.downloadTasks[slotIndex] = nil
                self.activeSlots[slotIndex] = nil
                
                // 调度下一个任务
                self.scheduleTasks()
            }
        }
    }
    
    private func appendLog(slotIndex: Int, message: String) {
        slotLogs[slotIndex].append(message)
        // 限制日志长度
        if slotLogs[slotIndex].count > 500 {
            slotLogs[slotIndex].removeFirst(slotLogs[slotIndex].count - 500)
        }
    }

    private func executeCommand(command: String, workingDirectory: String, slotIndex: Int, completion: @escaping (Bool) -> Void) {
        let task = Process()
        let pipe = Pipe()
        
        let semaphore = DispatchSemaphore(value: 0)
        var hasCompleted = false

        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        // 设置环境变量
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        task.environment = env
        
        task.arguments = ["-c", "cd \"\(workingDirectory)\" && exec \(command)"]
        task.standardOutput = pipe
        task.standardError = pipe

        // 保存 Process 引用
        downloadTasks[slotIndex] = task

        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { fileHandle in
            let data = fileHandle.availableData
            if let output = String(data: data, encoding: .utf8), !output.isEmpty {
                DispatchQueue.main.async {
                    let lines = output.components(separatedBy: .newlines)
                    for line in lines where !line.isEmpty {
                        self.appendLog(slotIndex: slotIndex, message: line)
                    }
                }
            }
        }

        task.terminationHandler = { process in
            DispatchQueue.main.async {
                // 关闭文件句柄，防止内存泄漏或资源占用
                handle.readabilityHandler = nil
                if !hasCompleted {
                    hasCompleted = true
                    semaphore.signal()
                    completion(process.terminationStatus == 0)
                }
            }
        }

        do {
            try task.run()
            
            // 设置超时时间为3600秒（60分钟）
            DispatchQueue.global(qos: .userInitiated).async {
                let timeoutResult = semaphore.wait(timeout: .now() + 3600)
                
                if timeoutResult == .timedOut && !hasCompleted {
                    DispatchQueue.main.async {
                        if task.isRunning {
                            self.appendLog(slotIndex: slotIndex, message: "下载超时（60分钟），强制终止...")
                            task.terminate()
                        }
                        if !hasCompleted {
                            hasCompleted = true
                            self.downloadTasks[slotIndex] = nil
                            self.activeSlots[slotIndex] = nil
                            completion(false)
                        }
                    }
                }
            }
        } catch {
            DispatchQueue.main.async {
                self.appendLog(slotIndex: slotIndex, message: "错误: \(error.localizedDescription)")
                if !hasCompleted {
                    hasCompleted = true
                    completion(false)
                }
            }
        }
    }

    private func cancelDownload() {
        isProcessing = false
        pendingTasks.removeAll() // 清空等待队列
        
        for i in 0..<3 {
            if let task = downloadTasks[i] {
                if task.isRunning {
                    task.terminate()
                }
                downloadTasks[i] = nil
                activeSlots[i] = nil
                appendLog(slotIndex: i, message: "--- 已取消 ---")
            }
        }
    }
    
    private func openSubscriptionsWindow() {
        if subscriptionsController == nil {
            subscriptionsController = SubscriptionsWindowController {
                self.subscriptionsController = nil
            }
        }
        subscriptionsController?.showWindow()
    }
}

// MARK: - 订阅窗口控制器
class SubscriptionsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var onClose: () -> Void
    
    init(onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init()
    }
    
    func showWindow() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            return
        }
        
        let newWindow = NSWindow(
            contentRect: NSRect(x: 200, y: 200, width: 840, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "YouTube 订阅"
        newWindow.isReleasedWhenClosed = false // 重要：手动管理生命周期
        newWindow.delegate = self
        
        let subscriptionsView = SubscriptionsView()
        newWindow.contentView = NSHostingView(rootView: subscriptionsView)
        
        self.window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        newWindow.center()
    }
    
    func closeWindow() {
        window?.close()
    }
    
    func windowWillClose(_ notification: Notification) {
        // 先取消正在进行的fetch操作
        // 注意：由于 YouTubeSubscriptionsFetcher 定义在 SubscriptionsView.swift 中且为 internal，
        // 在同一个模块下应该是可见的。如果编译器报错，可能是因为 SubscriptionsView.swift 编译失败。
        YouTubeSubscriptionsFetcher.shared.cancel()
        // 发送通知清理订阅
        NotificationCenter.default.post(name: NSNotification.Name("cleanupSubscriptions"), object: nil)
        
        // 清理窗口资源
        window?.delegate = nil
        window = nil
        
        // 延迟通知外部控制器已关闭，确保窗口生命周期完全结束
        DispatchQueue.main.async {
            self.onClose()
        }
    }
}

// MARK: - 任务输入卡片
struct TaskInputCard: View {
    let index: Int
    @Binding var url: String
    let isCompleted: Bool
    let activeSlot: Int?
    @FocusState private var isFocused: Bool
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.15))
                        .frame(width: 18, height: 18)
                    Image(systemName: statusIcon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(statusColor)
                }
                Text("视频 \(index + 1)")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                if !url.isEmpty && !isCompleted && activeSlot == nil {
                    Button(action: { url = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "link")
                    .font(.system(size: 11))
                    .foregroundStyle(isFocused ? Color.accentColor : .secondary)
                TextField("粘贴 YouTube 链接", text: $url)
                    .font(.system(size: 12))
                    .textFieldStyle(.plain)
                    .focused($isFocused)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(NSColor.textBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isFocused ? Color.accentColor.opacity(0.5) : Color.gray.opacity(0.2), lineWidth: 1)
                    )
            )
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(NSColor.controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.gray.opacity(0.15), lineWidth: 1)
                )
        )
        .opacity(isCompleted ? 0.7 : 1.0)
    }
    
    private var statusIcon: String {
        if isCompleted {
            return "checkmark"
        } else if activeSlot != nil {
            return "arrow.down"
        } else if !url.isEmpty {
            return "play.circle"
        } else {
            return "video"
        }
    }
    
    private var statusColor: Color {
        if isCompleted {
            return .green
        } else if activeSlot != nil {
            return .accentColor
        } else if !url.isEmpty {
            return .orange
        } else {
            return .secondary
        }
    }
}

// MARK: - 日志槽卡片
struct LogSlotCard: View {
    let slotNumber: Int
    let logs: [String]
    let isActive: Bool
    let taskIndex: Int?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 头部
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    // 状态指示器
                    ZStack {
                        if isActive {
                            Circle()
                                .fill(Color.accentColor.opacity(0.2))
                                .frame(width: 22, height: 22)
                            
                            Image(systemName: "arrow.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                        } else {
                            Circle()
                                .fill(Color.gray.opacity(0.15))
                                .frame(width: 22, height: 22)
                            
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    
                    Text("通道 \(slotNumber)")
                        .font(.system(size: 12, weight: .medium))
                    
                    if let taskIdx = taskIndex {
                        Text("• 视频 \(taskIdx + 1)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                
                Spacer()
                
                if isActive {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor))
            
            Divider()
            
            // 日志内容
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if logs.isEmpty {
                            VStack(spacing: 4) {
                                Image(systemName: "doc.text")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.tertiary)
                                Text(isActive ? "准备下载..." : "空闲")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .padding(.vertical, 20)
                        } else {
                            Text(logs.joined(separator: "\n"))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color(NSColor.textColor))
                                .lineSpacing(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .textSelection(.enabled)
                                .id("bottom")
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .onChange(of: logs) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("bottom", anchor: .bottom)
                    }
                }
            }
        }
        .background(Color(NSColor.textBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isActive ? Color.accentColor.opacity(0.3) : Color.gray.opacity(0.2), lineWidth: 1)
        )
        .cornerRadius(8)
        .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
    }
}

struct DownloadRecordsCard: View {
    let records: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.2))
                            .frame(width: 22, height: 22)
                        Image(systemName: "tray.full")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text("下载记录")
                        .font(.system(size: 12, weight: .medium))
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if records.isEmpty {
                        Text("暂无记录")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(records.enumerated()), id: \.offset) { idx, name in
                            Text("\(idx + 1). \(name)")
                                .font(.system(size: 11))
                                .foregroundStyle(.primary)
                        }
                    }
                }
                .padding(10)
            }
            .frame(minHeight: 80, maxHeight: 150)
        }
        .background(Color(NSColor.textBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.gray.opacity(0.2), lineWidth: 1)
        )
        .cornerRadius(8)
        .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
    }
}

#Preview {
    ContentView()
        .frame(width: 1100, height: 680)
}

// MARK: - 短链接重定向代理
class ShortURLRedirectDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    var redirectChain: [String]
    
    init(redirectChain: [String]) {
        self.redirectChain = redirectChain
    }
    
    // 禁用 SSL 证书验证
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            if let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
        }
        completionHandler(.performDefaultHandling, nil)
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // 记录重定向URL
        if let redirectURL = request.url?.absoluteString {
            redirectChain.append(redirectURL)
            print("[重定向] -> \(redirectURL)")
        }
        // 继续跟随重定向
        completionHandler(request)
    }
}
