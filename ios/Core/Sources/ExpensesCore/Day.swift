import Foundation

/// Dates are stored as plain "YYYY-MM-DD" text, exactly as the website and database do,
/// so an expense never moves to another day when the phone changes time zone.
/// Everything here uses the Gregorian calendar even if the phone is set to another one.
enum Day {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func today() -> String { key(Date()) }

    /// Noon, so that a daylight saving change can't push it onto a neighbouring day.
    static func date(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    static func month(_ key: String) -> String { String(key.prefix(7)) }
    static func dayNumber(_ key: String) -> Int { Int(key.dropFirst(8).prefix(2)) ?? 1 }
    static func inMonth(_ month: String, _ day: Int) -> String { month + String(format: "-%02d", day) }

    static func addMonths(_ month: String, _ n: Int) -> String {
        let p = month.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return month }
        let total = p[0] * 12 + (p[1] - 1) + n
        return String(format: "%04d-%02d", total / 12, total % 12 + 1)
    }

    static func daysIn(_ month: String) -> Int {
        guard let d = date(month + "-01") else { return 30 }
        return calendar.range(of: .day, in: .month, for: d)?.count ?? 30
    }

    static func lastMonths(_ n: Int, endingAt month: String) -> [String] {
        (0..<n).map { addMonths(month, $0 - n + 1) }
    }

    /// 0 = Monday ... 6 = Sunday
    static func weekday(_ key: String) -> Int {
        guard let d = date(key) else { return 0 }
        return (calendar.component(.weekday, from: d) + 5) % 7
    }

    // MARK: Text

    private static func text(_ key: String, _ template: String) -> String {
        guard let d = date(key) else { return key }
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Fmt.locale
        f.timeZone = .current
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }

    static func monthLong(_ month: String) -> String { text(month + "-01", "MMMM yyyy") }
    static func monthName(_ month: String) -> String { text(month + "-01", "MMMM") }
    static func monthShort(_ month: String) -> String { text(month + "-01", "MMM") }
    static func short(_ key: String) -> String { text(key, "d MMM") }
    static func full(_ key: String) -> String { text(key, "d MMM yyyy") }
    /// 1 January 2024 was a Monday.
    static func weekdayName(_ i: Int, long: Bool) -> String { text(inMonth("2024-01", i + 1), long ? "EEEE" : "EEE") }

    static func heading(_ key: String, today: String) -> String {
        if key == today { return "Today" }
        if let t = date(today), let y = calendar.date(byAdding: .day, value: -1, to: t), key == self.key(y) { return "Yesterday" }
        return text(key, key.prefix(4) == today.prefix(4) ? "EEE d MMM" : "EEE d MMM yyyy")
    }
}
