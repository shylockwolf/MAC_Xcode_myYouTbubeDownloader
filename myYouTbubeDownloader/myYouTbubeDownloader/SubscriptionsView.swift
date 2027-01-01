import AppKit
import Combine
import SwiftUI

@MainActor
final class SubscriptionsModel: ObservableObject {
    let downloads: DownloadQueue
    let hourOptions = [12, 24, 36, 48]
    private let scheduler = SubscriptionScheduler.shared
    private let fetcher = YouTubeSubscriptionsFetcher.shared

    @Published var hours: Int {
        didSet {
            guard oldValue != hours else { return }
            UserDefaults.standard.set(hours, forKey: "subscription_window_hours")
            if !isLoading { resetResults() }
        }
    }
    @Published var source: SubscriptionSource {
        didSet {
            guard oldValue != source else { return }
            UserDefaults.standard.set(source.rawValue, forKey: "subscription_source")
            resetResults()
        }
    }
    @Published private(set) var result: SubscriptionFetchResult?
    @Published private(set) var isLoading = false
    @Published private(set) var isAutoDownloading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var logs: [String] = []

    private var fetchSubscription: AnyCancellable?
    private var logSubscription: AnyCancellable?
    private var scheduleSubscription: AnyCancellable?
    private var retryDownloadFormat: DownloadFormat?
    private var retryScheduledAt: Date?
    private var isAuthorizingOAuth = false

    init(downloads: DownloadQueue) {
        self.downloads = downloads
        let saved = UserDefaults.standard.integer(forKey: "subscription_window_hours")
        hours = [12, 24, 36, 48].contains(saved) ? saved : 36
        source = UserDefaults.standard.string(forKey: "subscription_source")
            .flatMap(SubscriptionSource.init(rawValue:)) ?? .chrome
    }

    var videos: [VideoItem] { result?.videos ?? [] }
    var failedCount: Int { result?.failedDetails.count ?? 0 }
    var pendingCount: Int { result?.pendingDetails.count ?? 0 }

    func start() {
        guard scheduleSubscription == nil else { return }
        scheduleSubscription = NotificationCenter.default.publisher(for: .scheduledAutoDownload)
            .sink { [weak self] _ in self?.runScheduledDownload() }
        logSubscription = fetcher.$logs.sink { [weak self] in self?.logs = $0 }
        scheduler.start()
        runScheduledDownload()
    }

    func refresh() { fetch() }
    func downloadRecent() { fetch(downloadFormat: downloads.subscriptionFormat) }

    func oauthConfigurationChanged() {
        if source == .googleOAuth, !isLoading { resetResults() }
    }

    func beginOAuthAuthorization() -> Bool {
        guard !isLoading, !isAuthorizingOAuth else { return false }
        isAuthorizingOAuth = true
        return true
    }

    func endOAuthAuthorization() {
        isAuthorizingOAuth = false
        runScheduledDownload()
    }

    private func resetResults() {
        if result != nil { result = nil }
        if errorMessage != nil { errorMessage = nil }
        if lastUpdated != nil { lastUpdated = nil }
    }

    func retryDetails() {
        guard let result, !result.failedDetails.isEmpty else { return }
        fetch(downloadFormat: retryDownloadFormat, scheduledAt: retryScheduledAt, retrying: result)
    }

    func continueChecking() {
        guard let result, !result.pendingDetails.isEmpty else { return }
        fetch(downloadFormat: retryDownloadFormat, scheduledAt: retryScheduledAt, retrying: result, continuePending: true)
    }

    private func runScheduledDownload() {
        guard !isAuthorizingOAuth, let scheduledAt = scheduler.takePendingRun() else { return }
        fetch(downloadFormat: downloads.subscriptionFormat, scheduledAt: scheduledAt)
    }

    private func fetch(
        downloadFormat: DownloadFormat? = nil,
        scheduledAt: Date? = nil,
        retrying previous: SubscriptionFetchResult? = nil,
        continuePending: Bool = false
    ) {
        guard !isAuthorizingOAuth else { return }
        fetchSubscription?.cancel()
        isLoading = true
        isAutoDownloading = downloadFormat != nil
        errorMessage = nil
        if previous == nil {
            result = nil
            lastUpdated = nil
        }
        retryDownloadFormat = downloadFormat
        retryScheduledAt = scheduledAt

        let request = if let previous {
            continuePending ? fetcher.continueChecking(previous) : fetcher.retryDetails(previous)
        } else {
            fetcher.fetchVideos(hours: hours, referenceTime: scheduledAt ?? Date(), source: source)
        }
        fetchSubscription = request
            .receive(on: DispatchQueue.main)
            .sink(receiveCompletion: { [weak self] completion in
                guard let self else { return }
                self.isLoading = false
                self.isAutoDownloading = false
                if case .failure(let error) = completion {
                    self.errorMessage = error.localizedDescription
                    if let scheduledAt {
                        let stage = continuePending ? "继续检查" : previous == nil ? "获取订阅" : "重试详情"
                        scheduler.finishRun(at: scheduledAt, status: "失败：\(stage)")
                    }
                }
            }, receiveValue: { [weak self] result in
                guard let self else { return }
                self.result = result
                self.lastUpdated = Date()
                if let scheduledAt {
                    var status = ["\(result.videos.count) 条已确认"]
                    if !result.failedDetails.isEmpty { status.append("\(result.failedDetails.count) 条待重试") }
                    if !result.pendingDetails.isEmpty { status.append("\(result.pendingDetails.count) 条待检查") }
                    if result.videos.isEmpty, status.count == 1 { status = ["无新视频"] }
                    scheduler.finishRun(at: scheduledAt, status: status.joined(separator: "，"))
                }
                if let downloadFormat {
                    let previousIDs = Set(previous?.videos.map(\.id) ?? [])
                    downloads.addVideos(result.videos.filter { !previousIDs.contains($0.id) }, start: true, format: downloadFormat)
                }
            })
    }
}

struct SubscriptionsView: View {
    @ObservedObject var model: SubscriptionsModel
    @ObservedObject var downloads: DownloadQueue
    @Binding var selection: String?
    var openLog: () -> Void
    private let horizontalInset: CGFloat = 18
    @State private var showingOAuthSettings = false

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, horizontalInset)
                .padding(.vertical, 10)
            Divider()

            if model.failedCount > 0 {
                HStack {
                    Label("\(model.failedCount) 条视频详情待确认", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试失败项", action: model.retryDetails)
                        .disabled(model.isLoading)
                }
                .padding(.horizontal, horizontalInset)
                .padding(.top, 8)
            }
            if model.pendingCount > 0 {
                HStack {
                    Label("\(model.pendingCount) 条视频仍待检查", systemImage: "clock")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("继续检查", action: model.continueChecking)
                        .disabled(model.isLoading)
                }
                .padding(.horizontal, horizontalInset)
                .padding(.top, 8)
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $showingOAuthSettings) {
            YouTubeOAuthSettingsView(model: model)
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.videos.isEmpty {
            VStack(spacing: 0) {
                resultsHeader
                videoList
            }
        } else if model.isLoading {
            ProgressView(model.isAutoDownloading ? "正在获取并准备下载" : "正在获取订阅")
        } else if let error = model.errorMessage {
            ContentUnavailableView {
                Label("获取订阅失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("重新获取", action: model.refresh)
            }
        } else if model.result == nil {
            VStack(spacing: 14) {
                Image(systemName: "play.rectangle")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Button("获取最近视频", action: model.refresh)
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView(
                model.pendingCount > 0 || model.failedCount > 0 ? "视频详情待确认" : "此时间范围内暂无新视频",
                systemImage: "play.rectangle"
            )
        }
    }

    private var resultsHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("最近发布")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("\(model.videos.count) 条视频")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if model.isLoading {
                ProgressView().controlSize(.small)
            } else if let date = model.lastUpdated {
                Text("更新于 \(date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }

    private var videoList: some View {
        TimelineView(.periodic(from: Date(), by: 60)) { context in
            List(model.videos, selection: $selection) { video in
                videoRow(video, referenceTime: context.date)
                    .listRowInsets(EdgeInsets(top: 8, leading: horizontalInset, bottom: 8, trailing: horizontalInset))
                    .tag(video.id)
            }
            .listStyle(.plain)
        }
    }

    private func videoRow(_ video: VideoItem, referenceTime: Date) -> some View {
        let isQueued = downloads.contains(video)
        let actionTitle = isQueued ? "已加入队列" : "添加到下载队列"
        let time = video.publishTime(relativeTo: referenceTime, compact: true)
        return HStack(spacing: 12) {
            VideoThumbnail(url: video.thumbnailURL, duration: video.duration)
            VStack(alignment: .leading, spacing: 4) {
                Text(video.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                ViewThatFits(in: .horizontal) {
                    Text("\(video.channel) · \(time)")
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.channel).lineLimit(1)
                        Text(time)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                downloads.addVideos([video], start: false)
            } label: {
                Image(systemName: isQueued ? "checkmark" : "plus")
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(actionTitle)
            .accessibilityLabel(actionTitle)
            .disabled(isQueued)
        }
        .contentShape(Rectangle())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            refreshControls
            HStack(spacing: 10) {
                Text("订阅来源").foregroundStyle(.secondary)
                Picker("订阅来源", selection: $model.source) {
                    Text("Chrome Cookie").tag(SubscriptionSource.chrome)
                    Text("Google OAuth").tag(SubscriptionSource.googleOAuth)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.isLoading)
                Button("授权设置", systemImage: "person.crop.circle.badge.checkmark") {
                    showingOAuthSettings = true
                }
                .disabled(model.source != .googleOAuth || model.isLoading)
            }
        }
    }

    private var refreshControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                rangePicker
                Spacer(minLength: 0)
                fetchLogButton.fixedSize()
            }
            downloadControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rangePicker: some View {
        Picker("时间范围", selection: $model.hours) {
            ForEach(model.hourOptions, id: \.self) { hour in
                Text("\(hour)h").tag(hour)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(model.isLoading)
    }

    private var downloadControls: some View {
        HStack(spacing: 8) {
            Picker("下载格式", selection: $downloads.convertToMp3) {
                Text("MP3").tag(true)
                Text("MP4").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if model.videos.isEmpty {
                oneClickDownload.buttonStyle(.bordered)
            } else {
                oneClickDownload.buttonStyle(.borderedProminent)
            }
        }
        .fixedSize()
    }

    private var oneClickDownload: some View {
        Button("一键下载", systemImage: "arrow.down.to.line", action: model.downloadRecent)
            .disabled(model.isLoading)
    }

    private var fetchLogButton: some View {
        Button("获取日志", systemImage: "text.alignleft", action: openLog)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
    }
}

private struct VideoThumbnail: View {
    let url: URL?
    let duration: String

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay(Image(systemName: "play.rectangle").foregroundStyle(.secondary))
            }
        }
        .frame(width: 104, height: 58.5)
        .clipShape(.rect(cornerRadius: 7))
        .overlay(alignment: .bottomTrailing) {
            if duration.contains(":") {
                Text(duration)
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.72), in: .rect(cornerRadius: 4))
                    .padding(4)
            }
        }
        .accessibilityHidden(true)
    }
}

struct SubscriptionInspector: View {
    let video: VideoItem?
    @ObservedObject var downloads: DownloadQueue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let video {
                    Text(video.title).font(.headline).textSelection(.enabled)
                    LabeledContent("频道", value: video.channel)
                    TimelineView(.periodic(from: Date(), by: 60)) { context in
                        LabeledContent("发布", value: video.publishTime(relativeTo: context.date))
                    }
                    LabeledContent("时长", value: video.duration)
                    Button("添加到下载", systemImage: "plus") {
                        downloads.addVideos([video], start: false)
                    }
                    .disabled(downloads.contains(video))
                    HStack {
                        if let url = URL(string: video.url) {
                            Link(destination: url) { Label("打开视频", systemImage: "arrow.up.right.square") }
                        }
                        Button("复制链接", systemImage: "document.on.document") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(video.url, forType: .string)
                        }
                    }
                    .font(.callout)
                } else {
                    Text("选中视频以查看详情")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
    }
}

struct SubscriptionLogSheet: View {
    @ObservedObject var model: SubscriptionsModel
    @Environment(\.dismiss) private var dismiss
    @State private var followLatest = true
    private let latest = "latest"

    var body: some View {
        let lines = model.logs
        VStack(spacing: 0) {
            HStack {
                Text("获取日志").font(.title2.weight(.semibold))
                Spacer()
                if model.isLoading { ProgressView().controlSize(.small) }
                Button("复制日志", systemImage: "document.on.document") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                }
                .disabled(lines.isEmpty)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            if lines.isEmpty {
                ContentUnavailableView("暂无获取日志", systemImage: "text.alignleft", description: Text("刷新 YouTube 订阅后会显示处理明细。"))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(lines.indices, id: \.self) { index in
                                Text(lines[index])
                                    .font(.callout.monospaced())
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Color.clear.frame(height: 1).id(latest).accessibilityHidden(true)
                        }
                        .padding(16)
                    }
                    .onChange(of: lines.last, initial: true) {
                        if followLatest { proxy.scrollTo(latest, anchor: .bottom) }
                    }
                    .onChange(of: followLatest) {
                        if followLatest { proxy.scrollTo(latest, anchor: .bottom) }
                    }
                }
            }
            Divider()
            HStack {
                Text("\(lines.count) 条日志").foregroundStyle(.secondary)
                Spacer()
                Toggle("跟随最新", isOn: $followLatest)
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 540, idealWidth: 820, minHeight: 360, idealHeight: 530)
    }
}

struct DownloadScheduleSection: View {
    @ObservedObject var scheduler: SubscriptionScheduler
    @ObservedObject var subscriptions: SubscriptionsModel
    @ObservedObject var downloads: DownloadQueue
    @Binding var isExpanded: Bool
    @State private var now = Date()
    private let clock = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ViewThatFits(in: .vertical) {
                details.fixedSize(horizontal: false, vertical: true)
                ScrollView { details }
            }
            .frame(maxHeight: 190)
            .padding(.top, 10)
        } label: {
            HStack(spacing: 8) {
                Label("定时下载", systemImage: "clock")
                    .font(.headline)
                    .fixedSize()
                Spacer(minLength: 4)
                Text(scheduler.isScheduled ? "下次执行 \(nextRun)" : "已关闭")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onReceive(clock) { now = $0 }
    }

    private var details: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                settings
                runStatus
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 12) {
                settings
                Divider()
                runStatus
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("定时自动下载", isOn: Binding(
                get: { scheduler.isScheduled },
                set: {
                    scheduler.isScheduled = $0
                    scheduler.saveAndRefresh()
                }
            ))
            .toggleStyle(.switch)
            DatePicker("每天执行时间", selection: Binding(
                get: { scheduler.scheduledTime },
                set: {
                    scheduler.scheduledTime = $0
                    scheduler.saveAndRefresh(timeChanged: true)
                }
            ), displayedComponents: .hourAndMinute)
            Picker("抓取范围", selection: $subscriptions.hours) {
                ForEach(subscriptions.hourOptions, id: \.self) { hour in
                    Text("过去 \(hour) 小时").tag(hour)
                }
            }
            .disabled(subscriptions.isLoading)
            Picker("下载格式", selection: $downloads.convertToMp3) {
                Text("MP3").tag(true)
                Text("MP4").tag(false)
            }
        }
        .controlSize(.small)
    }

    private var runStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let occurrence = scheduler.lastScheduledOccurrence {
                LabeledContent("上次计划时间", value: occurrence.formatted(date: .abbreviated, time: .shortened))
            }
            LabeledContent("上次运行", value: scheduler.lastTriggered)
            if subscriptions.isLoading {
                ProgressView("正在获取订阅")
            } else {
                if subscriptions.failedCount > 0 {
                    Button("重试 \(subscriptions.failedCount) 条失败详情", action: subscriptions.retryDetails)
                }
                if subscriptions.pendingCount > 0 {
                    Button("继续检查 \(subscriptions.pendingCount) 条视频", action: subscriptions.continueChecking)
                }
            }
        }
        .font(.callout)
        .controlSize(.small)
    }

    private var nextRun: String {
        guard scheduler.isScheduled,
              let date = scheduler.nextOccurrence(from: now, calendar: .current) else { return "未安排" }
        let day = Calendar.current.isDate(date, inSameDayAs: now) ? "今天" : "明天"
        return "\(day) \(date.formatted(date: .omitted, time: .shortened))"
    }
}
