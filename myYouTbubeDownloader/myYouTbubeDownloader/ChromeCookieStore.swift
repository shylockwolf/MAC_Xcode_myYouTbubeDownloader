import CommonCrypto
import Foundation
import Security
import SQLite3

/// 读取 Chrome 加密 Cookie 库里的明文值。
///
/// Chrome 在 macOS 上用 Keychain 里的 "Chrome Safe Storage" 密码派生 AES 密钥，
/// 再以 CBC 模式加密 Cookie，明文前面还有 32 字节的宿主摘要。
nonisolated enum ChromeCookieStore {
    enum Failure: LocalizedError {
        case keychain(String)
        case keychainDenied
        case profileMissing
        case cookieMissing(String)

        var errorDescription: String? {
            switch self {
            case .keychain:
                return "无法读取 Chrome 的安全存储密钥"
            case .keychainDenied:
                return "系统未授权访问 Chrome 的安全存储密钥。请在系统弹出的钥匙串授权提示中点击「允许」，或到「钥匙串访问」中把本应用加入 Chrome Safe Storage 的允许列表后重试"
            case .profileMissing:
                return "未找到 Chrome 的用户数据目录"
            case .cookieMissing(let name):
                return "Chrome 中没有找到 \(name) 登录状态"
            }
        }
    }

    /// 读取指定域名下若干 Cookie 的明文值。
    static func cookies(named names: [String], hostSuffix: String) throws -> [String: String] {
        let key = try encryptionKey()
        var found: [String: String] = [:]
        for profile in try profiles() {
            let rows = try readRows(in: profile, names: names, hostSuffix: hostSuffix, key: key)
            for (name, value) in rows where found[name] == nil {
                found[name] = value
            }
        }
        return found
    }

    // MARK: - 密钥

    private static func encryptionKey() throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Chrome Safe Storage",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else {
            if status == errSecInteractionNotAllowed || status == errSecAuthFailed {
                throw Failure.keychainDenied
            }
            throw Failure.keychain("状态码 \(status)")
        }
        guard let password = item as? Data else { throw Failure.keychain("返回数据为空") }

        var derived = [UInt8](repeating: 0, count: 16)
        let salt = Array("saltysalt".utf8)
        let result = password.withUnsafeBytes { buffer -> Int32 in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                buffer.baseAddress?.assumingMemoryBound(to: CChar.self), password.count,
                salt, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                &derived, derived.count
            )
        }
        guard result == kCCSuccess else { throw Failure.keychain("密钥派生失败") }
        return Data(derived)
    }

    private static func decrypt(_ value: Data, key: Data) -> String? {
        guard value.count > 3 else { return nil }
        let version = String(data: value.prefix(3), encoding: .ascii)
        guard version == "v10" || version == "v11" else {
            return String(data: value, encoding: .utf8)
        }
        let iv = [UInt8](repeating: 0x20, count: 16)
        var output = [UInt8](repeating: 0, count: value.count - 3 + 16)
        var moved = 0
        let status = value.dropFirst(3).withUnsafeBytes { buffer -> CCCryptorStatus in
            let source = buffer.bindMemory(to: UInt8.self)
            return CCCrypt(
                CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                (key as NSData).bytes, key.count, iv,
                source.baseAddress, source.count,
                &output, output.count, &moved
            )
        }
        guard status == kCCSuccess else { return nil }
        let plain = Array(output[0..<moved])
        // 明文前面带 32 字节宿主摘要
        let body = plain.count > 32 ? Array(plain[32...]) : plain
        return String(bytes: body, encoding: .utf8)
    }

    // MARK: - Cookie 库

    private static func profiles() throws -> [URL] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { throw Failure.profileMissing }
        let databases = contents
            .map { $0.appendingPathComponent("Cookies", isDirectory: false) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
        guard !databases.isEmpty else { throw Failure.profileMissing }
        return databases
    }

    private static func readRows(
        in database: URL, names: [String], hostSuffix: String, key: Data
    ) throws -> [(String, String)] {
        // Chrome 运行时持有数据库文件锁，复制一份再读。
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("chrome-cookies-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let copy = staging.appendingPathComponent("Cookies", isDirectory: false)
        try FileManager.default.copyItem(at: database, to: copy)
        for suffix in ["-wal", "-shm", "-journal"] {
            let sidecar = database.deletingLastPathComponent()
                .appendingPathComponent("Cookies\(suffix)", isDirectory: false)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try? FileManager.default.copyItem(
                    at: sidecar, to: staging.appendingPathComponent("Cookies\(suffix)", isDirectory: false)
                )
            }
        }

        var handle: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database = handle else {
            if let handle { sqlite3_close(handle) }
            return []
        }
        defer { sqlite3_close(database) }

        let placeholders = Array(repeating: "?", count: names.count).joined(separator: ",")
        let sql = """
            SELECT name, encrypted_value, value FROM cookies
            WHERE name IN (\(placeholders)) AND host_key LIKE ?
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { return [] }
        defer { sqlite3_finalize(statement) }

        for (index, name) in names.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), name, -1, SQLITE_TRANSIENT)
        }
        sqlite3_bind_text(statement, Int32(names.count + 1), "%\(hostSuffix)", -1, SQLITE_TRANSIENT)

        var rows: [(String, String)] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let namePointer = sqlite3_column_text(statement, 0) else { continue }
            let name = String(cString: namePointer)
            let encrypted: Data
            if let blob = sqlite3_column_blob(statement, 1), sqlite3_column_bytes(statement, 1) > 0 {
                encrypted = Data(bytes: blob, count: Int(sqlite3_column_bytes(statement, 1)))
            } else if let text = sqlite3_column_text(statement, 2) {
                encrypted = Data(String(cString: text).utf8)
            } else {
                continue
            }
            if let value = decrypt(encrypted, key: key), !value.isEmpty {
                rows.append((name, value))
            }
        }
        return rows
    }
}

private nonisolated(unsafe) let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

