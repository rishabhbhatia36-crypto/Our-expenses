import Foundation

/// Every figure and sentence the app shows, worked out from the expenses.
/// `view` is whose spending is on screen: nil means both people together.
struct Stats {
    var expenses: [Expense]
    var settings: Settings
    var me: Person
    var view: Person?
    var today: String

    var thisMonth: String { Day.month(today) }

    func money(_ n: Double) -> String { Fmt.money(n, settings.currency) }
    func label(_ p: Person) -> String { p == me ? "You" : settings.name(p) }
    var viewName: String { view.map(label) ?? "Both of you" }
    var people: [Person] { view.map { [$0] } ?? Person.allCases }

    func amount(_ e: Expense) -> Double { view.map(e.share) ?? e.amt }
    func total(_ list: [Expense]) -> Double { list.reduce(0) { $0 + amount($1) } }
    func total(_ list: [Expense], _ p: Person) -> Double { list.reduce(0) { $0 + $1.share(p) } }

    var visible: [Expense] { view.map { p in expenses.filter { $0.share(p) > 0 } } ?? expenses }
    func visible(in month: String) -> [Expense] { visible.filter { $0.month == month } }
    func all(in month: String) -> [Expense] { expenses.filter { $0.month == month } }

    func budget(_ cat: String) -> Double { people.reduce(0) { $0 + settings.budget($1, cat) } }
    var allowance: Double { people.reduce(0) { $0 + (settings.allowance[$1] ?? 0) } }
    /// The monthly allowance or, without one, the category budgets added up.
    var limit: Double { allowance > 0 ? allowance : settings.cats.reduce(0) { $0 + budget($1) } }

    func whoseText(_ e: Expense) -> String {
        if let p = e.who.person { return label(p) }
        return "Shared \(e.percent(.a))/\(e.percent(.b))"
    }

    func ruleText(_ r: Recurring) -> String { "\(r.rhythm.text) · next \(Repeat.day(r.next, today)) · \(whoseText(r.expense))" }

    // MARK: This month

    var monthTotal: Double { total(visible(in: thisMonth)) }
    var monthTitle: String { (view == nil ? "Spent" : viewName + " spent") + " in " + Day.monthLong(thisMonth) }

    var monthSummary: String {
        let tot = monthTotal, lim = limit, prev = total(visible(in: Day.addMonths(thisMonth, -1)))
        var s: [String] = []
        if lim > 0 { s.append(tot > lim ? "\(money(tot - lim)) over the \(money(lim)) allowance" : "\(money(lim - tot)) left of \(money(lim))") }
        if prev > 0 { s.append("\(money(prev)) last month") }
        if tot > 0 {
            let pace = tot / Double(Day.dayNumber(today)) * Double(Day.daysIn(thisMonth))
            s.append("on pace for \(money(pace.rounded()))")
        }
        return s.isEmpty ? "Nothing logged yet this month." : s.joined(separator: " · ")
    }

    var incomeSummary: String? {
        guard settings.income > 0 else { return nil }
        let t = all(in: thisMonth).reduce(0) { $0 + $1.amt }, inc = settings.income
        return "Household: \(money(t)) of \(money(inc)) income spent · " + (t > inc ? "\(money(t - inc)) more than income" : "\(money(inc - t)) left to save")
    }

    var latest: [Expense] { Array(visible.sorted(by: Expense.newestFirst).prefix(4)) }

    // MARK: Overview

    struct CategoryRow: Equatable, Identifiable {
        var cat: String, spent: Double, budget: Double, fill: Double
        var over: Bool { budget > 0 && spent > budget }
        var id: String { cat }
    }

    func categoryTotals(_ month: String) -> [String: Double] {
        visible(in: month).reduce(into: [:]) { $0[$1.cat, default: 0] += amount($1) }
    }

    func categoryRows(_ month: String) -> [CategoryRow] {
        let by = categoryTotals(month)
        let order = settings.cats + by.keys.filter { !settings.cats.contains($0) }.sorted()
        let cats = order.filter { by[$0] != nil || budget($0) > 0 }
        let top = max(1, cats.map { max(by[$0] ?? 0, budget($0)) }.max() ?? 1)
        return cats.enumerated()
            .map { i, c -> (Int, CategoryRow) in
                let v = by[c] ?? 0, b = budget(c)
                return (i, CategoryRow(cat: c, spent: v, budget: b, fill: b > 0 ? min(1, v / b) : v / top))
            }
            .sorted { $0.1.spent != $1.1.spent ? $0.1.spent > $1.1.spent : $0.0 < $1.0 }
            .map(\.1)
    }

    func overviewTitle(_ month: String) -> String {
        let tot = total(visible(in: month))
        guard tot > 0, let top = categoryRows(month).first else { return "Where the money went" }
        let whose = view == nil ? "your combined" : view == me ? "your" : viewName + "'s"
        return "\(top.cat) took \(Int((top.spent / tot * 100).rounded()))% of \(whose) spending"
    }

    func overviewLead(_ month: String) -> String {
        let cur = visible(in: month), tot = total(cur)
        if tot > 0 { return "\(viewName): \(money(tot)) across \(count(cur.count)) in \(Day.monthLong(month))." }
        return "No expenses for \(view == me ? "you" : viewName) in \(Day.monthLong(month)) yet."
    }

    func count(_ n: Int) -> String { "\(n) expense\(n == 1 ? "" : "s")" }

    /// Months that can be picked, newest first. This month is always there.
    var months: [String] { Set(expenses.map(\.month) + [thisMonth]).sorted(by: >) }

    // MARK: Graphs

    struct Series: Equatable, Identifiable {
        var person: Person, label: String, values: [Double]
        var id: String { person.rawValue }
    }

    func perPerson(_ n: Int, _ list: [Expense], _ index: (Expense) -> Int?) -> [Series] {
        people.map { p in
            var v = [Double](repeating: 0, count: n)
            for e in list { if let i = index(e), (0..<n).contains(i) { v[i] += e.share(p) } }
            return Series(person: p, label: label(p), values: v)
        }
    }

    static func sum(_ s: [Series], _ i: Int) -> Double { s.reduce(0) { $0 + $1.values[i] } }
    private func peak(_ s: [Series], _ n: Int) -> Int { (0..<n).reduce(0) { Stats.sum(s, $1) > Stats.sum(s, $0) ? $1 : $0 } }
    private func nothing(_ month: String) -> String { "Nothing spent in \(Day.monthLong(month)) yet." }

    struct Graph: Equatable { var series: [Series]; var text: String }

    func sixMonths() -> (months: [String], series: [Series]) {
        let ms = Day.lastMonths(6, endingAt: thisMonth)
        return (ms, perPerson(6, visible) { ms.firstIndex(of: $0.month) })
    }

    func daily(_ month: String) -> Graph {
        let n = Day.daysIn(month), cur = visible(in: month)
        let s = perPerson(n, cur) { Day.dayNumber($0.date) - 1 }, p = peak(s, n)
        return Graph(series: s, text: cur.isEmpty ? nothing(month)
            : "\(Day.short(Day.inMonth(month, p + 1))) was the biggest day, at \(money(Stats.sum(s, p))). Tap a day to see it.")
    }

    /// The last day of a month to draw: today for this month, or the latest expense if one is dated ahead.
    private func lastDay(_ month: String) -> Int {
        if month == thisMonth { return max(Day.dayNumber(today), visible(in: month).map { Day.dayNumber($0.date) }.max() ?? 0) }
        return Day.daysIn(month)
    }

    struct Running: Equatable { var now: [Double]; var before: [Double]; var allowance: Double?; var text: String }

    func running(_ month: String) -> Running {
        func run(_ m: String) -> [Double] {
            var day = [Double](repeating: 0, count: Day.daysIn(m))
            for e in visible(in: m) { day[min(day.count, max(1, Day.dayNumber(e.date))) - 1] += amount(e) }
            var t = 0.0
            return day.prefix(lastDay(m)).map { t += $0; return t }
        }
        let prevMonth = Day.addMonths(month, -1), before = run(prevMonth), now = run(month)
        guard !visible(in: month).isEmpty else { return Running(now: [], before: before, allowance: nil, text: nothing(month)) }
        let t = now.last ?? 0, same = before.isEmpty ? 0 : before[min(now.count, before.count) - 1]
        var text = "\(money(t)) by \(Day.short(Day.inMonth(month, now.count)))"
        if same > 0 {
            let d = Fmt.cents(t - same)
            text += ", " + (d > 0 ? "\(money(d)) more than" : d < 0 ? "\(money(-d)) less than" : "the same as") + " at the same point in \(Day.monthLong(prevMonth))"
        }
        return Running(now: now, before: before, allowance: allowance > 0 ? allowance : nil, text: text + ".")
    }

    /// Averages, so that a month with five Fridays doesn't make Fridays look dearer.
    func weekdays(_ month: String) -> Graph {
        var days = [Double](repeating: 0, count: 7)
        for d in 1...max(1, lastDay(month)) { days[Day.weekday(Day.inMonth(month, d))] += 1 }
        let cur = visible(in: month)
        var s = perPerson(7, cur) { Day.weekday($0.date) }
        for i in s.indices { s[i].values = s[i].values.enumerated().map { days[$0.offset] > 0 ? ($0.element / days[$0.offset]).rounded() : 0 } }
        let p = peak(s, 7)
        return Graph(series: s, text: cur.isEmpty ? nothing(month)
            : "\(Day.weekdayName(p, long: true)) costs the most, at \(money(Stats.sum(s, p))) on average in \(Day.monthLong(month)).")
    }

    /// Every category that can be picked, including removed ones that old expenses still use.
    var allCategories: [String] {
        settings.cats + Set(expenses.map(\.cat)).subtracting(settings.cats).sorted()
    }

    func topCategory(_ month: String) -> String {
        categoryRows(month).first { $0.spent > 0 }?.cat ?? settings.cats[0]
    }

    func category(_ cat: String, _ month: String) -> (months: [String], graph: Graph) {
        let ms = Day.lastMonths(12, endingAt: month)
        let s = perPerson(12, visible.filter { $0.cat == cat }) { ms.firstIndex(of: $0.month) }
        let t = (0..<12).reduce(0) { $0 + Stats.sum(s, $1) }
        return (ms, Graph(series: s, text: (t > 0 ? "\(money(t)) on \(cat)" : "Nothing spent on \(cat)") + " in the 12 months to \(Day.monthLong(month))."))
    }

    // MARK: History

    struct Filter: Equatable {
        var text = "", cat: String?, who: Whose?, month: String?
        var isEmpty: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty && cat == nil && who == nil && month == nil }
    }

    func history(_ f: Filter) -> [Expense] {
        let q = f.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return expenses.filter { e in
            (f.cat == nil || e.cat == f.cat)
                && (f.who == nil || (f.who == .ab ? e.who == .ab : e.share(f.who!.person!) > 0))
                && (f.month == nil || e.month == f.month)
                && (q.isEmpty || (e.note + " " + e.cat).range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil)
        }.sorted(by: Expense.newestFirst)
    }

    /// Totals in a filtered list count one person's part when the list is filtered to that person.
    func filteredTotal(_ list: [Expense], _ who: Whose?) -> Double {
        if let p = who?.person { return total(list, p) }
        return list.reduce(0) { $0 + $1.amt }
    }

    func historySummary(_ list: [Expense], _ who: Whose?) -> String {
        guard !list.isEmpty else { return "" }
        let whose = who?.person.map { $0 == me ? " (your share)" : " (\(label($0))'s share)" } ?? ""
        return "\(count(list.count)) · \(money(filteredTotal(list, who)))\(whose)"
    }

    // MARK: Export

    struct ExportRange: Equatable, Identifiable { var name: String, from: String, to: String; var id: String { name } }

    var exportRanges: [ExportRange] {
        let m = thisMonth, y = String(m.prefix(4)), dates = expenses.map(\.date)
        func end(_ k: String) -> String { Day.inMonth(k, Day.daysIn(k)) }
        return [
            ExportRange(name: "This month", from: m + "-01", to: end(m)),
            ExportRange(name: "Last month", from: Day.addMonths(m, -1) + "-01", to: end(Day.addMonths(m, -1))),
            ExportRange(name: "Last 3 months", from: Day.addMonths(m, -2) + "-01", to: end(m)),
            ExportRange(name: "This year", from: y + "-01-01", to: y + "-12-31"),
            ExportRange(name: "Everything", from: dates.min() ?? m + "-01", to: dates.max() ?? end(m)),
        ]
    }

    func exportRows(from: String, to: String, who: Person?) -> [Expense] {
        expenses.filter { $0.date >= from && $0.date <= to && (who == nil || $0.share(who!) > 0) }
            .sorted { $0.date != $1.date ? $0.date < $1.date : $0.at < $1.at }
    }

    /// The same columns as the website's export.
    func csv(_ list: [Expense]) -> String {
        func q(_ v: String) -> String {
            // a leading ' stops spreadsheets from running text such as "=1+1" as a formula
            let risky = v.unicodeScalars.first.map { "=+-@\t\r".unicodeScalars.contains($0) } ?? false
            return "\"" + ((risky ? "'" : "") + v).replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        func n(_ v: Double) -> String {
            let c = Fmt.cents(v)
            return c == c.rounded() ? String(format: "%.0f", c) : "\(c)"
        }
        let head = "Date,Category,Amount,Currency,Whose,\(q(settings.name(.a) + " share")),\(q(settings.name(.b) + " share")),Note"
        return ([head] + list.map { e in
            [e.date, q(e.cat), n(e.amt), q(settings.currency), q(e.who.person.map(settings.name) ?? "Shared"), n(e.share(.a)), n(e.share(.b)), q(e.note)]
                .joined(separator: ",")
        }).joined(separator: "\r\n")
    }

    // MARK: Quick add

    /// The categories this person logs most, for the widget's buttons.
    func favourites(_ n: Int) -> [String] {
        let from = Day.addMonths(thisMonth, -2) + "-01"
        let used = expenses.filter { !$0.isRecurring && $0.date >= from && $0.share(me) > 0 }.reduce(into: [String: Int]()) { $0[$1.cat, default: 0] += 1 }
        return Array(settings.cats.enumerated().sorted {
            let x = used[$0.element] ?? 0, y = used[$1.element] ?? 0
            return x != y ? x > y : $0.offset < $1.offset
        }.map(\.element).prefix(n))
    }
}
