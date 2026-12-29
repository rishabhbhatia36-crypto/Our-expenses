import Foundation

enum RepeatUnit: String, Codable, Sendable { case week, month, year }

struct Repeat: Hashable, Sendable {
    var unit: RepeatUnit, every: Int

    static let choices: [Repeat] = [.init(unit: .week, every: 1), .init(unit: .week, every: 2), .init(unit: .month, every: 1),
                                    .init(unit: .month, every: 3), .init(unit: .month, every: 6), .init(unit: .year, every: 1)]

    var text: String { every == 1 ? "Every \(unit.rawValue)" : "Every \(every) \(unit.rawValue)s" }

    /// The nth date, counted from the start as the database does, so a rule that starts on the 31st gives 28 Feb and then 31 Mar.
    func date(from start: String, _ n: Int) -> String {
        switch unit {
        case .week:
            guard let d = Day.date(start), let x = Day.calendar.date(byAdding: .day, value: 7 * every * n, to: d) else { return start }
            return Day.key(x)
        case .month, .year:
            let m = Day.addMonths(Day.month(start), (unit == .year ? 12 : 1) * every * n)
            return Day.inMonth(m, min(Day.dayNumber(start), Day.daysIn(m)))
        }
    }

    /// Says what saving this date and frequency will do. `ok` is false when the date can't be used.
    func plan(from start: String, today: String) -> (ok: Bool, text: String) {
        guard start >= Repeat.earliest(today) else { return (false, "The first date can be up to a year ago.") }
        var k = 0
        while date(from: start, k) <= today { k += 1 }
        let then = text.lowercased(), next = Repeat.day(date(from: start, k), today)
        switch k {
        case 0: return (true, "Will be added by itself on \(next), then \(then).")
        case 1: return (true, "Adds one for \(start == today ? "today" : Repeat.day(start, today)), then \(then). Next on \(next).")
        default: return (true, "Adds \(k) now, starting \(Repeat.day(start, today)), then \(then). Next on \(next).")
        }
    }

    static func earliest(_ today: String) -> String { Day.addMonths(Day.month(today), -12) + String(today.dropFirst(7)) }
    static func day(_ key: String, _ today: String) -> String { key.prefix(4) == today.prefix(4) ? Day.short(key) : Day.full(key) }
}

/// A cost that comes back by itself. The database adds each expense when it is due; the app only keeps the rules.
struct Recurring: Codable, Equatable, Identifiable, Sendable {
    var id: String = Expense.newID()
    var amt: Double
    var cat: String
    var note: String
    var who: Whose
    var sa: Double?
    var start: String
    var unit: RepeatUnit
    var every: Int
    var next: String
    var by: String?

    enum CodingKeys: String, CodingKey { case id, amt, cat, note, who, sa, start, unit, every, next, by = "by_email" }

    var rhythm: Repeat { Repeat(unit: unit, every: every) }
    var title: String { note.isEmpty ? cat : note }
    /// This rule as an expense, for working out shares.
    var expense: Expense { Expense(id: id, amt: amt, cat: cat, date: next, note: note, who: who, sa: sa, at: 0) }

    /// All fields of a new rule. `next` is worked out by the database and is never sent.
    var fields: [String: Any] {
        ["id": id, "amt": amt, "cat": cat, "note": note, "who": who.rawValue, "sa": sa.map { $0 as Any } ?? NSNull(),
         "start": start, "unit": unit.rawValue, "every": every, "done": 0, "by_email": by.map { $0 as Any } ?? NSNull()]
    }

    /// Only what changed. The start is left alone unless the next date or the frequency changed, so month-end dates stay right.
    func changes(from old: Recurring) -> [String: Any] {
        var c: [String: Any] = [:]
        if amt != old.amt { c["amt"] = amt }
        if cat != old.cat { c["cat"] = cat }
        if note != old.note { c["note"] = note }
        if who != old.who || sa != old.sa { c["who"] = who.rawValue; c["sa"] = sa.map { $0 as Any } ?? NSNull() }
        if next != old.next || rhythm != old.rhythm { c["start"] = next; c["unit"] = unit.rawValue; c["every"] = every; c["done"] = 0 }
        return c
    }
}

extension Expense {
    /// Added by a rule rather than typed in
    var isRecurring: Bool { id.hasPrefix("r_") }
    func came(from rule: String) -> Bool { id.hasPrefix("r_\(rule)_") }
}
