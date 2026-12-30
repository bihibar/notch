import Foundation

/// A time of day that rings once, or again on certain days.
public struct Alarm: Codable, Equatable, Sendable {
    public var hour: Int
    public var minute: Int
    /// Days of the week it repeats on, 1 for Sunday. Empty rings once.
    public var days: Set<Int>

    public init(hour: Int, minute: Int, days: Set<Int> = []) {
        self.hour = hour
        self.minute = minute
        self.days = days
    }

    /// Takes "HH:mm" in 24 hours, and days such as "weekdays", "every day" or "monday, friday".
    public init?(time: String, days: String? = nil) {
        let parts = time.split(separator: ":").map { Int($0) }
        guard parts.count == 2, let hour = parts[0], let minute = parts[1], (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.init(hour: hour, minute: minute)
        guard let days = days?.lowercased(), !days.isEmpty else { return }
        switch days {
        case "every day", "everyday", "daily": self.days = Set(1...7)
        case "weekdays", "every weekday": self.days = Set(2...6)
        case "weekends", "every weekend": self.days = [1, 7]
        default:
            for name in days.split(whereSeparator: { !$0.isLetter }) where name != "and" && name != "every" {
                guard name.count >= 3, let day = Self.names.firstIndex(where: { $0.hasPrefix(name) || name == $0 + "s" }) else { return nil }
                self.days.insert(day + 1)
            }
        }
    }

    private static let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    public func next(after now: Date, calendar: Calendar = .current) -> Date? {
        func date(_ weekday: Int?) -> Date? {
            calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday), matchingPolicy: .nextTime)
        }
        return days.isEmpty ? date(nil) : days.compactMap(date).min()
    }

    public var repeats: String? {
        switch days {
        case []: return nil
        case Set(1...7): return "every day"
        case Set(2...6): return "weekdays"
        case [1, 7]: return "weekends"
        default: return days.sorted().map { Self.names[$0 - 1].prefix(3).capitalized }.joined(separator: ", ")
        }
    }

    /// Such as "7:00 AM", "tomorrow at 7:00 AM" or "Friday at 7:00 AM".
    public static func describe(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        style.timeZone = calendar.timeZone
        let time = date.formatted(style)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        if days <= 0 { return time }
        if days == 1 { return "tomorrow at \(time)" }
        if days < 7 { return "\(names[calendar.component(.weekday, from: date) - 1].capitalized) at \(time)" }
        var day = Date.FormatStyle(locale: locale).month(.abbreviated).day()
        day.timeZone = calendar.timeZone
        return "\(date.formatted(day)) at \(time)"
    }
}
