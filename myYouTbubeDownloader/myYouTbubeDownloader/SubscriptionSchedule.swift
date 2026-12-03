import AppKit
import Combine
import Foundation

extension Notification.Name {
    static let scheduledAutoDownload = Notification.Name("scheduledAutoDownload")
}

nonisolated struct DailySubscriptionSchedule {
    let minuteOfDay: Int

    func occurrence(on day: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: day)
        let time = DateComponents(hour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0)
        guard let date = calendar.nextDate(
            after: start.addingTimeInterval(-1),
            matching: time,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first
        ), calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }

    func due(at now: Date, lastAttempt: Date?, calendar: Calendar) -> Date? {
        guard let date = unattemptedOccurrence(on: now, lastAttempt: lastAttempt, calendar: calendar),
              date <= now else { return nil }
        return date
    }

    func next(from now: Date, lastAttempt: Date?, calendar: Calendar) -> Date? {
        if let today = unattemptedOccurrence(on: now, lastAttempt: lastAttempt, calendar: calendar) {
            return today
        }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
        return occurrence(on: tomorrow, calendar: calendar)
    }

    private func unattemptedOccurrence(on day: Date, lastAttempt: Date?, calendar: Calendar) -> Date? {
        guard let scheduled = occurrence(on: day, calendar: calendar) else { return nil }
        if let lastAttempt, calendar.isDate(lastAttempt, inSameDayAs: scheduled), lastAttempt >= scheduled {
            return nil
        }
        return scheduled
    }
}

@MainActor
final class SubscriptionScheduler: ObservableObject {
    static let shared = SubscriptionScheduler()

    @Published var isScheduled: Bool
    @Published var scheduledTime: Date
    @Published private(set) var lastTriggered: String

    var lastScheduledOccurrence: Date? { lastAttempt?.occurrence }

    private struct Attempt: Codable {
        let occurrence: Date
        let status: String
    }

    private let defaults = UserDefaults.standard
    private var daySchedule: DailySubscriptionSchedule
    private var lastAttempt: Attempt?
    private var pending: Date?
    private var running: Date?
    private var timer: Timer?
    private var wakeObserver: AnyCancellable?

    private init() {
        let calendar = Calendar.current
        let legacyTime = defaults.object(forKey: "sub_scheduler_time") as? Double
        let savedMinutes = defaults.object(forKey: "sub_scheduler_minutes") as? Int
        let minutes = savedMinutes.flatMap { (0..<1440).contains($0) ? $0 : nil }
            ?? legacyTime.map { Self.minutes(in: Date(timeIntervalSinceReferenceDate: $0), calendar: calendar) }
            ?? 360
        let schedule = DailySubscriptionSchedule(minuteOfDay: minutes)
        daySchedule = schedule
        scheduledTime = schedule.occurrence(on: Date(), calendar: calendar) ?? Date()
        isScheduled = defaults.bool(forKey: "sub_scheduler_enabled")
        let attempt = defaults.data(forKey: "sub_scheduler_last_attempt")
            .flatMap { try? JSONDecoder().decode(Attempt.self, from: $0) }
        lastAttempt = attempt
        lastTriggered = attempt?.status ?? "未触发"
    }

    func start() {
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.checkSchedule() }
        }
        refreshTimer()
    }

    func saveAndRefresh(timeChanged: Bool = false) {
        if timeChanged {
            daySchedule = DailySubscriptionSchedule(minuteOfDay: Self.minutes(in: scheduledTime, calendar: .current))
        }
        defaults.set(isScheduled, forKey: "sub_scheduler_enabled")
        defaults.set(daySchedule.minuteOfDay, forKey: "sub_scheduler_minutes")
        refreshTimer()
    }

    func nextOccurrence(from now: Date, calendar: Calendar) -> Date? {
        daySchedule.next(from: now, lastAttempt: pending ?? running ?? lastAttempt?.occurrence, calendar: calendar)
    }

    func takePendingRun() -> Date? {
        guard let occurrence = pending else { return nil }
        pending = nil
        running = occurrence
        lastTriggered = "获取中…"
        return occurrence
    }

    func finishRun(at occurrence: Date, status: String) {
        guard running == occurrence || (running == nil && lastAttempt?.occurrence == occurrence) else { return }
        running = nil
        let attempt = Attempt(occurrence: occurrence, status: status)
        lastAttempt = attempt
        lastTriggered = status
        if let data = try? JSONEncoder().encode(attempt) {
            defaults.set(data, forKey: "sub_scheduler_last_attempt")
        }
    }

    func cancelCurrentRun() {
        if let running { finishRun(at: running, status: "已取消") }
    }

    private func refreshTimer() {
        guard isScheduled else {
            timer?.invalidate()
            timer = nil
            pending = nil
            if running == nil { lastTriggered = lastAttempt?.status ?? "未触发" }
            return
        }
        if timer == nil {
            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
                DispatchQueue.main.async { self?.checkSchedule() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        DispatchQueue.main.async { [weak self] in self?.checkSchedule() }
    }

    private func checkSchedule() {
        guard isScheduled, pending == nil, running == nil,
              let occurrence = daySchedule.due(at: Date(), lastAttempt: lastAttempt?.occurrence, calendar: .current) else {
            return
        }
        pending = occurrence
        lastTriggered = "触发中"
        NotificationCenter.default.post(name: .scheduledAutoDownload, object: nil)
    }

    private static func minutes(in time: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: time)
        return (components.hour ?? 6) * 60 + (components.minute ?? 0)
    }
}
