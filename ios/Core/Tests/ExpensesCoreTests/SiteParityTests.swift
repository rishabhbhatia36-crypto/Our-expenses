import XCTest
@testable import ExpensesCore

/// Compares the app's figures and wording with what the website shows for the same expenses.
/// The recording is made by tools/make-fixtures.js.
final class SiteParityTests: XCTestCase {
    struct Month: Decodable { var title, lead, daily, run, week, cat: String; var rows, dailyRows, runRows, weekRows, catRows: [String] }
    struct Case: Decodable { var me: Person, view, monthTitle, summary, income, history, search, csv: String; var rules: [[String]], plans: [[String]]?; var months: [String: Month] }
    struct File: Decodable { var today: String, rules: [Recurring], rows: [Expense], cases: [Case] }

    func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{a0}", with: " ").replacingOccurrences(of: "\u{202f}", with: " ") }
    /// The site writes "7,770.00" when adding up cents leaves a tiny remainder, and "(Your share)". The app tidies both.
    func tidy(_ s: String) -> String { plain(s).replacingOccurrences(of: ".00 ", with: " ").replacingOccurrences(of: "(Your", with: "(your") }
    func same(_ a: String, _ b: String, _ note: String, line: UInt = #line) { XCTAssertEqual(plain(a), tidy(b), note, line: line) }

    func testMatchesTheWebsite() throws {
        Fmt.locale = Locale(identifier: "en_US")
        let data = try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "site", withExtension: "json", subdirectory: "Fixtures")))
        let f = try JSONDecoder().decode(File.self, from: data)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settings = Settings(json: try XCTUnwrap(raw["settings"] as? [String: Any]))
        XCTAssertEqual(f.cases.count, 6)
        for c in f.cases {
            let s = Stats(expenses: f.rows, settings: settings, me: c.me, view: Person(rawValue: c.view), today: f.today)
            let at = "me=\(c.me) view=\(c.view)"
            same(s.monthTitle, c.monthTitle, at)
            same(s.monthSummary, c.summary, at)
            same(s.incomeSummary ?? "", c.income, at)
            for (m, w) in c.months {
                let at = "\(at) \(m)"
                same(s.overviewTitle(m), w.title, at)
                same(s.overviewLead(m), w.lead, at)
                XCTAssertEqual(s.categoryRows(m).map { r in
                    plain(r.cat + s.money(r.spent) + (r.budget > 0 ? " / \(s.money(r.budget))\(r.over ? " over" : "")" : ""))
                }, w.rows.map(plain), at)
                same(s.daily(m).text, w.daily, at)
                same(s.running(m).text, w.run, at)
                same(s.weekdays(m).text, w.week, at)
                let cat = s.category(s.topCategory(m), m)
                same(cat.graph.text, w.cat, at)
                func table(_ g: Stats.Graph, _ name: (Int) -> String) -> [String] {
                    let used = g.series.filter { $0.values.contains { $0 > 0 } }
                    return (0..<(g.series.first?.values.count ?? 0)).filter { Stats.sum(g.series, $0) > 0 }
                        .flatMap { i in [name(i)] + used.map { plain(s.money($0.values[i])) } }
                }
                XCTAssertEqual(table(s.daily(m)) { siteDay(m, $0) }, w.dailyRows.map(plain), at)
                XCTAssertEqual(table(s.weekdays(m)) { "Average " + Day.weekdayName($0, long: true) }, w.weekRows.map(plain), at)
                XCTAssertEqual(table(cat.graph) { Day.monthLong(cat.months[$0]) }, w.catRows.map(plain), at)
            }
            let list = s.history(.init(who: s.view.map(Whose.init)))
            same(s.historySummary(list, s.view.map(Whose.init)), c.history, at)
            same(s.historySummary(s.history(.init(text: "lunch", who: .b)), .b), c.search, at)
            XCTAssertEqual(f.rules.map { [$0.title, s.ruleText($0), s.money($0.amt)].map(plain) }, c.rules.map { $0.map(plain) }, at)
            for p in c.plans ?? [] {
                let u = p[1].split(separator: "-"), r = Repeat(unit: try XCTUnwrap(RepeatUnit(rawValue: String(u[0]))), every: try XCTUnwrap(Int(u[1])))
                XCTAssertTrue(Repeat.choices.contains(r))
                same(r.text, p[2], at)
                same(r.plan(from: p[0], today: f.today).text, p[3], p.joined(separator: " "))
            }
            XCTAssertEqual(s.csv(s.history(.init())), c.csv, at)
        }
    }

    private func siteDay(_ m: String, _ i: Int) -> String { Day.short(Day.inMonth(m, i + 1)) }
}
