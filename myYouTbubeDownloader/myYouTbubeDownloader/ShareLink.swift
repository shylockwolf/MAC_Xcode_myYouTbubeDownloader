import Foundation

nonisolated enum ShareLink {
    static func extract(from text: String, matching routes: String) -> URLComponents? {
        let suffix = #"/?(?![\w/-])(?:[?#][^\s<>"'\[\]()，。！？、；【】（）]*)?"#
        let pattern = #"(?<![\w=&/?%])(?i:https?://)(?:\#(routes))\#(suffix)"#
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        let link = text[range].replacingOccurrences(of: #"\&"#, with: "&")
        guard var address = URLComponents(string: link) else { return nil }
        address.scheme = address.scheme?.lowercased()
        address.host = address.host?.lowercased()
        return address
    }
}
