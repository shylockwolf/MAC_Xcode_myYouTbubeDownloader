import AppKit
import SwiftUI

/// 单个下载任务的独立日志窗口。windowID 由 WindowGroup 传入，是 DownloadItem.id 的字符串。
struct DownloadLogWindow: View {
    @EnvironmentObject var downloads: DownloadQueue
    @Binding var windowID: String?
    @State private var copied = false

    private var item: DownloadItem? {
        guard let id = windowID, let uuid = UUID(uuidString: id) else { return nil }
        return downloads.items.first { $0.id == uuid }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("下载日志", systemImage: "doc.text.magnifyingglass")
                    .font(.headline)
                Spacer()
                Button {
                    copyLogs()
                } label: {
                    Label(copied ? "已复制" : "一键复制日志",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(item?.logs.isEmpty ?? true)
                .help("复制该任务的全部日志到剪贴板")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            if let item {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(item.title, systemImage: item.key.format == .mp3 ? "waveform" : "film")
                            .font(.subheadline.weight(.medium))
                            .textSelection(.enabled)
                        Text("状态：\(item.status.rawValue)　格式：\(item.format)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Divider()
                        if item.logs.isEmpty {
                            Text("暂无日志")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 4)
                        } else {
                            Text(item.logs.joined(separator: "\n"))
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("任务已移除", systemImage: "trash")
                } description: {
                    Text("该下载任务已从队列中删除，日志不再可用。")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 420, minHeight: 320)
        .onChange(of: item?.id) { _, _ in copied = false }
    }

    private func copyLogs() {
        guard let logs = item?.logs, !logs.isEmpty else { return }
        let text = logs.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }
}
