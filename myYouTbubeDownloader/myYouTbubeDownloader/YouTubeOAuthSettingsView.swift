import SwiftUI
import UniformTypeIdentifiers

struct YouTubeOAuthSettingsView: View {
    @ObservedObject var model: SubscriptionsModel
    @Environment(\.dismiss) private var dismiss
    @State private var showingImporter = false
    @State private var hasClient = false
    @State private var hasAuthorization = false
    @State private var authorizationTask: Task<Void, Never>?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Google OAuth 授权").font(.title2.weight(.semibold))
            Text("通过 Google 只读授权获取你的订阅频道和近期公开上传。")
                .foregroundStyle(.secondary)

            GroupBox("桌面 OAuth 客户端") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("在 Google Cloud 创建「桌面应用」客户端，在同一个项目启用 YouTube Data API v3，并导入下载的 JSON 文件。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) {
                        Link("创建 OAuth 客户端", destination: URL(string: "https://console.cloud.google.com/auth/overview/personal")!)
                        Link("启用 YouTube Data API v3", destination: URL(string: "https://console.cloud.google.com/apis/library/youtube.googleapis.com")!)
                    }
                    Button(hasClient ? "更换客户端 JSON…" : "导入客户端 JSON…") { showingImporter = true }
                        .disabled(authorizationTask != nil || model.isLoading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            HStack(spacing: 10) {
                if authorizationTask != nil {
                    ProgressView().controlSize(.small)
                    Text("等待 Google 授权…")
                    Button("取消") { authorizationTask?.cancel() }
                } else {
                    Label(status, systemImage: hasAuthorization ? "checkmark.circle" : "person.crop.circle")
                    Spacer(minLength: 0)
                    if hasAuthorization {
                        Button("清除本机授权", action: disconnect)
                            .disabled(model.isLoading)
                    }
                    Button(hasAuthorization ? "重新授权" : "连接 YouTube", action: connect)
                        .buttonStyle(.borderedProminent)
                        .disabled(!hasClient || model.isLoading)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear { updateStatus() }
        .onDisappear { authorizationTask?.cancel() }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json], onCompletion: importClient)
    }

    private var status: String {
        if hasAuthorization { return "已保存 YouTube 授权" }
        return hasClient ? "等待连接 YouTube" : "尚未导入客户端"
    }

    private func updateStatus() {
        do {
            let configuration = try YouTubeOAuthStore.load()
            hasClient = configuration != nil
            hasAuthorization = configuration?.refreshToken != nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importClient(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize.map({ $0 <= 64 * 1024 }) == true else {
                throw YouTubeOAuthError.invalidClientFile
            }
            if try YouTubeOAuthStore.importClient(Data(contentsOf: url)) {
                model.oauthConfigurationChanged()
            }
            errorMessage = nil
            updateStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func connect() {
        guard model.beginOAuthAuthorization() else { return }
        errorMessage = nil
        authorizationTask = Task {
            defer {
                authorizationTask = nil
                model.endOAuthAuthorization()
            }
            do {
                try await YouTubeOAuth.authorize()
                model.oauthConfigurationChanged()
                updateStatus()
            } catch where Task.isCancelled {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func disconnect() {
        do {
            guard let configuration = try YouTubeOAuthStore.load() else { return }
            try YouTubeOAuthStore.setRefreshToken(nil, replacing: configuration)
            model.oauthConfigurationChanged()
            errorMessage = nil
            updateStatus()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
