import AppKit
import CryptoKit
import Foundation
import Security

nonisolated enum YouTubeOAuthError: LocalizedError {
    case invalidClientFile
    case missingClient
    case notAuthorized
    case authorizationChanged
    case authorizationDenied
    case callbackUnavailable
    case browserUnavailable
    case authorizationTimedOut
    case noRefreshToken
    case expiredAuthorization
    case rejectedClient
    case invalidResponse
    case tokenRequestFailed(Int)
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidClientFile: "请选择从 Google Cloud 下载的「桌面应用」OAuth 客户端 JSON 文件"
        case .missingClient: "请在 YouTube 订阅页的 OAuth 设置中导入 Google 桌面客户端 JSON"
        case .notAuthorized: "请在 YouTube 订阅页的 OAuth 设置中连接你的 YouTube 账号"
        case .authorizationChanged: "OAuth 配置已变更，请重新操作"
        case .authorizationDenied: "未获得 YouTube 只读授权，请在 Google 授权页允许访问"
        case .callbackUnavailable: "无法启动本机 OAuth 回调，或浏览器回调已断开"
        case .browserUnavailable: "无法打开默认浏览器进行 Google 授权"
        case .authorizationTimedOut: "等待 Google 授权超时，请重新连接"
        case .noRefreshToken: "Google 未提供离线授权，请重新连接并批准访问"
        case .expiredAuthorization: "Google OAuth 授权已失效，请在 OAuth 设置中重新连接。外部测试模式的授权有效期为 7 天"
        case .rejectedClient: "Google 拒绝了 OAuth 客户端，请检查客户端状态或重新导入桌面客户端 JSON"
        case .invalidResponse: "Google 返回了无法解析的 OAuth 响应"
        case .tokenRequestFailed(let status): "获取 Google OAuth 令牌失败（HTTP \(status)）"
        case .keychain(let status): "无法访问 macOS 钥匙串中的 OAuth 配置（\(status)）"
        }
    }
}

nonisolated enum YouTubeOAuthStore {
    struct Configuration: Codable, Equatable {
        struct Client: Codable, Equatable {
            let client_id: String
            let client_secret: String
        }

        let client: Client
        let refreshToken: String?
    }

    private struct Download: Decodable {
        let installed: Configuration.Client
    }

    private static let lock = NSLock()
    private static let service = (Bundle.main.bundleIdentifier ?? "shylockwolf.myYouTbubeDownloader") + ".youtube-oauth"
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "desktop-client"
        ]
    }

    static func load() throws -> Configuration? {
        try lock.withLock { try read() }
    }

    @discardableResult
    static func importClient(_ data: Data) throws -> Bool {
        guard let file = try? JSONDecoder().decode(Download.self, from: data),
              file.installed.client_id.hasSuffix(".apps.googleusercontent.com"),
              !file.installed.client_secret.isEmpty else {
            throw YouTubeOAuthError.invalidClientFile
        }
        return try lock.withLock {
            if try read()?.client == file.installed { return false }
            try save(Configuration(client: file.installed, refreshToken: nil))
            return true
        }
    }

    static func setRefreshToken(_ token: String?, replacing previous: Configuration) throws {
        try lock.withLock {
            guard try read() == previous else { throw YouTubeOAuthError.authorizationChanged }
            try save(Configuration(client: previous.client, refreshToken: token))
        }
    }

    private static func read() throws -> Configuration? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw YouTubeOAuthError.keychain(status) }
        guard let data = item as? Data,
              let configuration = try? JSONDecoder().decode(Configuration.self, from: data) else {
            throw YouTubeOAuthError.keychain(errSecDecode)
        }
        return configuration
    }

    private static func save(_ configuration: Configuration) throws {
        let data = try JSONEncoder().encode(configuration)
        let attributes = [kSecValueData as String: data]
        let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecSuccess { return }
        guard result == errSecItemNotFound else { throw YouTubeOAuthError.keychain(result) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "MyYouTubeDownloader Google OAuth"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw YouTubeOAuthError.keychain(status) }
    }
}

nonisolated enum YouTubeOAuth {
    private static let scope = "https://www.googleapis.com/auth/youtube.readonly"
    private static let authorizationEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    private static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!

    @MainActor
    static func authorize() async throws {
        guard let configuration = try YouTubeOAuthStore.load() else {
            throw YouTubeOAuthError.missingClient
        }
        let verifier = try randomValue()
        let state = try randomValue()
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        let callback = try await YouTubeOAuthCallback.receive(state: state) { redirect in
            var url = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false)
            url?.queryItems = [
                URLQueryItem(name: "client_id", value: configuration.client.client_id),
                URLQueryItem(name: "redirect_uri", value: redirect.absoluteString),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "scope", value: scope),
                URLQueryItem(name: "access_type", value: "offline"),
                URLQueryItem(name: "prompt", value: "consent select_account"),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "state", value: state)
            ]
            guard let address = url?.url, NSWorkspace.shared.open(address) else {
                throw YouTubeOAuthError.browserUnavailable
            }
        }
        let request = try tokenRequest(client: configuration.client, parameters: [
            ("grant_type", "authorization_code"),
            ("code", callback.code),
            ("redirect_uri", callback.redirect.absoluteString),
            ("code_verifier", verifier)
        ])
        let session = YouTubeDataAPI.makeSession()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw YouTubeOAuthError.invalidResponse }
        let result = try parseToken(data, response: response)
        guard let refreshToken = result.refresh_token, !refreshToken.isEmpty else {
            throw YouTubeOAuthError.noRefreshToken
        }
        try YouTubeOAuthStore.setRefreshToken(refreshToken, replacing: configuration)
    }

    static func accessToken(
        send: (URLRequest) throws -> (Data, HTTPURLResponse)
    ) throws -> String {
        guard let configuration = try YouTubeOAuthStore.load() else {
            throw YouTubeOAuthError.missingClient
        }
        guard let refreshToken = configuration.refreshToken else {
            throw YouTubeOAuthError.notAuthorized
        }
        let request = try tokenRequest(client: configuration.client, parameters: [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken)
        ])
        let (data, response) = try send(request)
        let result = try parseToken(data, response: response)
        if let replacement = result.refresh_token, !replacement.isEmpty, replacement != refreshToken {
            try YouTubeOAuthStore.setRefreshToken(replacement, replacing: configuration)
        }
        return result.access_token
    }

    private struct Token: Decodable {
        let access_token: String
        let refresh_token: String?
        let scope: String?
        let token_type: String?
    }

    private struct Rejection: Decodable { let error: String }

    private static func parseToken(_ data: Data, response: HTTPURLResponse) throws -> Token {
        let decoder = JSONDecoder()
        guard (200..<300).contains(response.statusCode) else {
            switch (try? decoder.decode(Rejection.self, from: data))?.error {
            case "invalid_grant": throw YouTubeOAuthError.expiredAuthorization
            case "invalid_client", "unauthorized_client", "deleted_client": throw YouTubeOAuthError.rejectedClient
            default: throw YouTubeOAuthError.tokenRequestFailed(response.statusCode)
            }
        }
        guard let token = try? decoder.decode(Token.self, from: data), !token.access_token.isEmpty,
              token.token_type?.caseInsensitiveCompare("Bearer") == .orderedSame else {
            throw YouTubeOAuthError.invalidResponse
        }
        if let authorized = token.scope, !authorized.split(separator: " ").contains(Substring(scope)) {
            throw YouTubeOAuthError.authorizationDenied
        }
        return token
    }

    private static func tokenRequest(
        client: YouTubeOAuthStore.Configuration.Client, parameters: [(String, String)]
    ) throws -> URLRequest {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let fields = parameters + [("client_id", client.client_id), ("client_secret", client.client_secret)]
        let body = try fields.map { name, value in
            guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else {
                throw YouTubeOAuthError.invalidResponse
            }
            return "\(name)=\(encoded)"
        }.joined(separator: "&")
        var request = URLRequest(url: tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return request
    }

    private static func randomValue() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw YouTubeOAuthError.callbackUnavailable
        }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
