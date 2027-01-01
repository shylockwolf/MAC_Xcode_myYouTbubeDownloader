import Security
import SwiftUI

nonisolated enum YouTubeAPIKeyStore {
    private static let service = (Bundle.main.bundleIdentifier ?? "shylockwolf.myYouTbubeDownloader") + ".youtube-data-api"
    private static let account = "api-key"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    static func load() throws -> String? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        if status != errSecSuccess { throw KeychainError(status: status) }
        guard let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw KeychainError(status: errSecDecode)
        }
        return key
    }

    static func save(_ key: String) throws {
        let data = Data(key.utf8)
        let attributes = [kSecValueData as String: data]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw KeychainError(status: updated) }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "MyYouTubeDownloader YouTube Data API"
        let added = SecItemAdd(item as CFDictionary, nil)
        if added != errSecSuccess { throw KeychainError(status: added) }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainError(status: status)
        }
    }

    private struct KeychainError: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            guard let message = SecCopyErrorMessageString(status, nil) else {
                return "钥匙串错误（\(status)）"
            }
            return message as String
        }
    }
}

struct YouTubeAPISettingsView: View {
    @State private var input = ""
    @State private var hasKey = false
    @State private var status = "正在读取钥匙串…"
    @State private var hasError = false
    @State private var isVerifying = false

    var body: some View {
        Form {
            Section {
                SecureField(hasKey ? "输入新密钥以替换" : "输入 API 密钥", text: $input)
                    .accessibilityLabel("YouTube Data API 密钥")
                    .onSubmit(save)
                    .disabled(isVerifying)
                HStack {
                    Button("保存密钥", action: save)
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if hasKey {
                        Button("验证密钥") {
                            Task { await verify() }
                        }
                        Button("移除密钥", action: remove)
                    }
                }
                .disabled(isVerifying)
                Text(status)
                    .font(.callout)
                    .foregroundStyle(hasError ? Color.red : Color.secondary)
            } header: {
                Text("YouTube Data API")
            } footer: {
                Text("Chrome Cookie 模式使用此密钥批量查询公开视频详情。留空时使用 yt-dlp。密钥保存在 macOS 钥匙串。")
            }
        }
        .formStyle(.grouped)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refreshStatus)
    }

    private func refreshStatus() {
        do {
            hasKey = try YouTubeAPIKeyStore.load() != nil
            status = hasKey ? "已保存密钥" : "尚未配置"
            hasError = false
        } catch {
            showError(error)
        }
    }

    private func save() {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            status = "请输入完整的 API 密钥。"
            hasError = true
            return
        }
        do {
            try YouTubeAPIKeyStore.save(key)
            input = ""
            hasKey = true
            status = "已保存密钥，可点击「验证密钥」检查 API 是否可用。"
            hasError = false
        } catch {
            showError(error)
        }
    }

    private func verify() async {
        guard !isVerifying else { return }
        let key: String
        do {
            guard let savedKey = try YouTubeAPIKeyStore.load() else {
                refreshStatus()
                return
            }
            key = savedKey
        } catch {
            showError(error)
            return
        }

        isVerifying = true
        hasError = false
        status = "正在验证已保存的密钥…"
        defer { isVerifying = false }
        do {
            try await YouTubeDataAPI(apiKey: key).verifyKey()
            status = "验证通过，可以使用 YouTube Data API 批量查询视频详情。"
        } catch {
            hasError = true
            status = "验证失败（\(error.localizedDescription)）"
        }
    }

    private func remove() {
        do {
            try YouTubeAPIKeyStore.remove()
            input = ""
            hasKey = false
            status = "已移除密钥，详情查询将使用 yt-dlp。"
            hasError = false
        } catch {
            showError(error)
        }
    }

    private func showError(_ error: Error) {
        status = "钥匙串操作失败：\(error.localizedDescription)"
        hasError = true
    }
}
