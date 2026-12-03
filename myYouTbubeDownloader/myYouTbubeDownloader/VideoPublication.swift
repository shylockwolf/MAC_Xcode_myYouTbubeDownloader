import CoreFoundation
import Foundation

nonisolated struct VideoPublication: Sendable {
    let start: Date
    // A date without a time represents an entire UTC day. The end is exclusive.
    let end: Date?
    let source: String

    var exactDate: Date? {
        end == nil ? start : nil
    }

    var displayText: String {
        if let exactDate {
            return DateFormatter.localizedString(from: exactDate, dateStyle: .medium, timeStyle: .short)
        }
        return "\(Self.utcDateFormatter().string(from: start)) UTC（仅日期）"
    }

    func hoursAgo(relativeTo reference: Date) -> String? {
        guard reference >= (end ?? start) else { return nil }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        let hours = reference.timeIntervalSince(start) / 3600
        let oldest = hours.formatted(format)
        if let end {
            let newest = (reference.timeIntervalSince(end) / 3600).formatted(format)
            return "约 \(newest)–\(oldest) 小时前"
        }
        return hours < 0.1 ? "不到 0.1 小时前" : "\(oldest) 小时前"
    }

    func isWithin(_ window: ClosedRange<Date>) -> Bool {
        start >= window.lowerBound && (end ?? start) <= window.upperBound
    }

    func overlaps(_ window: ClosedRange<Date>) -> Bool {
        guard let end else { return window.contains(start) }
        return start <= window.upperBound && end > window.lowerBound
    }

    func preferred(over detail: Self?) -> Self {
        guard let detail else { return self }
        if source == "release_timestamp", detail.source != "release_timestamp" { return self }
        if exactDate != nil, detail.exactDate == nil { return self }
        return detail
    }

    static func resolve(_ json: [String: Any], liveStatus: String? = nil) -> Self? {
        let status = liveStatus ?? json["live_status"] as? String
        let usesStartTime = ["is_upcoming", "is_live", "post_live", "was_live"].contains(status ?? "")
        let timestamps = usesStartTime ? ["release_timestamp", "timestamp"] : ["timestamp", "release_timestamp"]
        for key in timestamps {
            if let date = unixDate(json[key]) {
                return Self(start: date, end: nil, source: key)
            }
        }

        let formatter = utcDateFormatter()
        if let published = json["published"] as? String {
            let fractional = published.contains(".")
            formatter.dateFormat = fractional ? "yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ" : "yyyy-MM-dd'T'HH:mm:ssZZZZZ"
            // ISO8601FormatStyle can normalize impossible dates. Validate first,
            // then parse without DateFormatter's millisecond rounding.
            if formatter.date(from: published) != nil,
               let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: fractional).parse(published) {
                return Self(start: date, end: nil, source: "published")
            }
        }

        let dates = usesStartTime ? ["release_date", "upload_date"] : ["upload_date", "release_date"]
        formatter.dateFormat = "yyyyMMdd"
        for key in dates {
            guard let value = json[key] as? String,
                  value.utf8.count == 8,
                  let date = formatter.date(from: value),
                  formatter.string(from: date) == value else { continue }
            return Self(start: date, end: date.addingTimeInterval(86_400), source: key)
        }
        return nil
    }

    static func unixDate(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let seconds = number.doubleValue
        guard seconds.isFinite, seconds > 0, seconds < Date.distantFuture.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func utcDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.isLenient = false
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
}
