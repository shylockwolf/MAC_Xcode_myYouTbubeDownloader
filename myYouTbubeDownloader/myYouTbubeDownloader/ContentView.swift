import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var downloads: DownloadQueue
    @ObservedObject var subscriptions: SubscriptionsModel
    @ObservedObject private var scheduler = SubscriptionScheduler.shared
    @Environment(\.openWindow) private var openWindow

    @State private var selection: Page? = .downloads
    @State private var selectedDownloads: Set<UUID> = []
    @State private var selectedVideo: String?
    @State private var showingDownloadInspector = true
    @State private var showingSubscriptionInspector = false
    @State private var showingAddLinks = false
    @State private var showingSubscriptionLog = false
    @State private var addNotice = false

    private enum Page: String, CaseIterable, Identifiable {
        case downloads = "下载"
        case subscriptions = "YouTube 订阅"
        case schedule = "定时下载"

        var id: Self { self }
        var symbol: String {
            switch self {
            case .downloads: "tray.and.arrow.down"
            case .subscriptions: "play.rectangle"
            case .schedule: "clock"
            }
        }
    }

    private var page: Page { selection ?? .downloads }
    private var chosenDownload: DownloadItem? {
        guard selectedDownloads.count == 1 else { return nil }
        return downloads.items.first { selectedDownloads.contains($0.id) }
    }
    private var chosenVideo: VideoItem? { subscriptions.videos.first { $0.id == selectedVideo } }

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $selection) { item in
                Label {
                    if item == .schedule, scheduler.isScheduled {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.rawValue)
                            Text("每天 \(scheduler.scheduledTime.formatted(date: .omitted, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(item.rawValue)
                    }
                } icon: {
                    Image(systemName: item.symbol)
                }
                .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 155, ideal: 180, max: 235)
        } detail: {
            detail
                .navigationTitle(page.rawValue)
                .toolbar { toolbar }
                .inspector(isPresented: inspectorBinding) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(page == .subscriptions ? "视频详情" : "检查器").font(.headline)
                            .padding(.horizontal, 18).padding(.vertical, 13)
                        Divider()
                        if page == .subscriptions {
                            SubscriptionInspector(video: chosenVideo, downloads: downloads)
                        } else {
                            downloadInspector
                        }
                    }
                    .inspectorColumnWidth(min: 210, ideal: 286, max: 360)
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 650, minHeight: 420)
        .onChange(of: downloads.items.map(\.id)) { _, ids in
            selectedDownloads.formIntersection(ids)
        }
        .onChange(of: subscriptions.videos.map(\.id)) { _, ids in
            if let selectedVideo, !ids.contains(selectedVideo) { self.selectedVideo = nil }
        }
        .sheet(isPresented: $showingAddLinks) {
            AddLinksSheet(defaultMP3: downloads.convertToMp3) { links, convertToMp3 in
                downloads.convertToMp3 = convertToMp3
                if let id = downloads.addLinks(links, convertToMp3: convertToMp3) {
                    selection = .downloads
                    selectedDownloads = [id]
                } else {
                    addNotice = true
                }
            }
        }
        .sheet(isPresented: $showingSubscriptionLog) {
            SubscriptionLogSheet(model: subscriptions)
        }
        .alert("没有可添加的链接", isPresented: $addNotice) {
            Button("好", role: .cancel) {}
        } message: {
            Text("链接可能已在当前队列中。")
        }
    }

    private var inspectorBinding: Binding<Bool> {
        switch page {
        case .downloads: $showingDownloadInspector
        case .subscriptions: $showingSubscriptionInspector
        case .schedule: .constant(false)
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch page {
        case .downloads: downloadTable
        case .subscriptions:
            SubscriptionsView(model: subscriptions, downloads: downloads, selection: $selectedVideo) {
                showingSubscriptionLog = true
            }
        case .schedule: ScheduleView(scheduler: scheduler, subscriptions: subscriptions, downloads: downloads)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            switch page {
            case .downloads:
                Button("添加链接", systemImage: "link") { showingAddLinks = true }
                    .labelStyle(.titleAndIcon)
                    .keyboardShortcut("l", modifiers: .command)
                Button("开始全部", systemImage: "play.fill") { downloads.startReady() }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(.borderedProminent)
                    .disabled(!downloads.canStart)
                    .help("开始所有待开始和已放弃的任务")
                if downloads.hasActiveDownloads {
                    Button("放弃全部下载", systemImage: "stop") { downloads.abandon() }
                        .help("放弃正在下载或等待中的任务并清理临时文件")
                }
                Button("一键退出", systemImage: "power") { NSApp.terminate(nil) }
                    .labelStyle(.titleAndIcon)
                    .help("退出应用")
            case .subscriptions:
                Button("刷新", systemImage: "arrow.clockwise", action: subscriptions.refresh)
                    .labelStyle(.titleAndIcon)
                    .disabled(subscriptions.isLoading)
                Menu {
                    Button("一键下载", systemImage: "arrow.down.to.line", action: subscriptions.downloadRecent)
                        .disabled(subscriptions.isLoading)
                    Divider()
                    Button("复制全部链接", systemImage: "document.on.document") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(subscriptions.videos.map(\.url).joined(separator: "\n"), forType: .string)
                    }
                    .disabled(subscriptions.videos.isEmpty)
                    SettingsLink {
                        Label("YouTube Data API 设置", systemImage: "gearshape")
                    }
                } label: {
                    Label("更多操作", systemImage: "ellipsis")
                }
            case .schedule:
                EmptyView()
            }
        }
        if page != .schedule {
            ToolbarItem(placement: .primaryAction) {
                Button("检查器", systemImage: "sidebar.right") { inspectorBinding.wrappedValue.toggle() }
                    .help(inspectorBinding.wrappedValue ? "收起检查器" : "显示检查器")
            }
        }
    }

    @ViewBuilder
    private var downloadTable: some View {
        if downloads.items.isEmpty {
            ContentUnavailableView {
                Label("下载队列为空", systemImage: "tray.and.arrow.down")
            } description: {
                Text("粘贴链接，或从 YouTube 订阅添加视频。")
            } actions: {
                Button("添加链接") { showingAddLinks = true }
            }
        } else {
            VStack(spacing: 0) {
                downloadSelectionBar
                Divider()
                Table(downloads.items, selection: $selectedDownloads) {
                    TableColumn("名称") { item in
                        Label(item.title, systemImage: item.key.format == .mp3 ? "waveform" : "film")
                            .lineLimit(1)
                            .padding(.vertical, 4)
                            .help(item.title)
                    }
                    .width(min: 155, ideal: 265)
                    TableColumn("状态") { item in
                        statusLabel(for: item.status)
                    }
                    .width(min: 98, ideal: 112)
                    TableColumn("进度") { item in
                        progressView(for: item)
                    }
                    .width(min: 110, ideal: 145)
                    TableColumn("日志") { item in
                        Button {
                            openWindow(id: "download-log", value: item.id.uuidString)
                        } label: {
                            Label("查看", systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(.borderless)
                        .help("打开该任务的独立日志窗口")
                    }
                    .width(min: 72, ideal: 82)
                }
                .alternatingRowBackgrounds(.disabled)
                .onDeleteCommand { downloads.remove(selectedDownloads) }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if !ids.isEmpty {
                        downloadActions(for: ids)
                        additionalDownloadActions(for: ids)
                    }
                }
            }
        }
    }

    private var downloadSelectionBar: some View {
        HStack {
            Text(selectedDownloads.isEmpty ? "未选择项目" : "已选 \(selectedDownloads.count) 项")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { downloadActions(for: selectedDownloads) }
                    .fixedSize()
                Menu("操作", systemImage: "ellipsis.circle") {
                    downloadActions(for: selectedDownloads)
                }
                .disabled(selectedDownloads.isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var downloadInspector: some View {
        ScrollView {
            if let item = chosenDownload {
                VStack(alignment: .leading, spacing: 14) {
                    Label(item.title, systemImage: item.key.format == .mp3 ? "waveform" : "film")
                        .font(.headline).textSelection(.enabled)
                    LabeledContent("格式", value: item.format)
                    LabeledContent("状态") { statusLabel(for: item.status) }
                    if item.status.isActive || item.progress != nil {
                        progressView(for: item)
                    }
                    if !item.transfer.isEmpty {
                        Text(item.transfer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    if let file = item.files.last {
                        Button("在 Finder 中显示", systemImage: "folder") {
                            NSWorkspace.shared.activateFileViewerSelecting(item.files)
                        }
                        .help(file.lastPathComponent)
                    } else if item.status == .failed {
                        Button("重试", systemImage: "arrow.clockwise") { downloads.retry(item.id) }
                    }
                    Divider()
                    InspectorLog(title: "下载日志", lines: item.logs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            } else {
                Text(selectedDownloads.isEmpty ? "选中任务以查看详情" : "已选 \(selectedDownloads.count) 项")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
        }
    }

    @ViewBuilder
    private func progressView(for item: DownloadItem) -> some View {
        if let progress = item.progress, item.status.isActive || item.status == .completed {
            HStack(spacing: 8) {
                ProgressView(value: progress).progressViewStyle(.linear)
                    .accessibilityLabel("下载进度")
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } else if item.status.isActive {
            ProgressView().progressViewStyle(.linear)
                .accessibilityLabel("正在获取下载进度")
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }

    private func statusLabel(for status: DownloadItem.Status) -> some View {
        let style: (icon: String, color: Color)
        switch status {
        case .ready: style = ("circle", .secondary)
        case .waiting: style = ("clock", .secondary)
        case .downloading: style = ("arrow.down.circle", .accentColor)
        case .finishing: style = ("gearshape", .accentColor)
        case .abandoning, .abandoned: style = ("stop.circle", .secondary)
        case .removing: style = ("trash.circle", .secondary)
        case .completed: style = ("checkmark.circle", .green)
        case .failed: style = ("exclamationmark.circle", .red)
        }
        return Label {
            Text(status.rawValue)
        } icon: {
            Image(systemName: style.icon).foregroundStyle(style.color)
        }
        .font(.callout)
        .lineLimit(1)
    }

    @ViewBuilder
    private func downloadActions(for ids: Set<UUID>) -> some View {
        let items = downloads.items.filter { ids.contains($0.id) }
        Button("开始", systemImage: "play.fill") { downloads.startReady(ids) }
            .disabled(!items.contains { $0.status.canStart })
        Button("放弃", systemImage: "stop") { downloads.abandon(ids) }
            .disabled(!items.contains { $0.status.canAbandon })
            .help("停止所选任务、清理临时文件并保留队列项目")
        Button("删除", systemImage: "trash", role: .destructive) { downloads.remove(ids) }
            .disabled(!items.contains { $0.status != .removing })
            .help("删除队列项目和临时下载文件")
    }

    @ViewBuilder
    private func additionalDownloadActions(for ids: Set<UUID>) -> some View {
        let items = downloads.items.filter { ids.contains($0.id) }
        let files = items.flatMap(\.files)
        Divider()
        if items.count == 1, let item = items.first, item.status == .failed {
            Button("重试", systemImage: "arrow.clockwise") { downloads.retry(item.id) }
        }
        if items.count == 1, let item = items.first {
            Button("查看日志", systemImage: "doc.text.magnifyingglass") {
                openWindow(id: "download-log", value: item.id.uuidString)
            }
        }
        if !files.isEmpty {
            Button("在 Finder 中显示", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting(files)
            }
        }
        Button("复制链接", systemImage: "document.on.document") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(items.map(\.url).joined(separator: "\n"), forType: .string)
        }
    }
}

struct InspectorLog: View {
    let title: String
    let lines: [String]
    @State private var expanded = true
    @State private var copied = false

    var body: some View {
        DisclosureGroup {
            if lines.isEmpty {
                Text("暂无日志").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
            } else {
                HStack {
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Label(copied ? "已复制" : "复制日志", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .disabled(lines.isEmpty)
                }
                Text(lines.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
                    .background(.quaternary, in: .rect(cornerRadius: 7))
                    .padding(.top, 2)
            }
        } label: {
            Text(title)
        }
    }
}

private struct AddLinksSheet: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var convertToMp3: Bool
    @State private var links = ""
    let add: (String, Bool) -> Void

    init(defaultMP3: Bool, add: @escaping (String, Bool) -> Void) {
        _convertToMp3 = State(initialValue: defaultMP3)
        self.add = add
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加链接").font(.title2.weight(.semibold))
            Text("每行粘贴一个链接。小红书和哔哩哔哩支持分享文案。").foregroundStyle(.secondary)
            TextEditor(text: $links)
                .font(.body.monospaced())
                .focused($focused)
                .accessibilityLabel("下载链接")
                .padding(4)
                .frame(height: 120)
                .background(.background, in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            HStack {
                Picker("格式", selection: $convertToMp3) {
                    Text("视频").tag(false)
                    Text("MP3").tag(true)
                }
                .fixedSize()
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                Button("添加") {
                    add(links, convertToMp3)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(links.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 470)
        .onAppear { focused = true }
    }
}

#Preview {
    let downloads = DownloadQueue()
    ContentView(downloads: downloads, subscriptions: SubscriptionsModel(downloads: downloads))
}
