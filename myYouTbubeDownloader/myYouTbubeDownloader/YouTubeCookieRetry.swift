import Foundation

nonisolated enum YouTubeCookieRetry {
    static let delays = [5, 20]

    static func reportsInvalidCookies(in line: String) -> Bool {
        line.localizedCaseInsensitiveContains("account cookies are no longer valid")
    }
}
