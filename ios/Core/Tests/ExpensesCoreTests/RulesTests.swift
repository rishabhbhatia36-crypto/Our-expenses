import XCTest
@testable import ExpensesCore

final class RulesTests: XCTestCase {
    override func tearDown() { Fmt.locale = Locale(identifier: "en_US") }

    func testAmounts() {
        Fmt.locale = Locale(identifier: "en_US")
        XCTAssertEqual(Fmt.parseAmount("12.50"), 12.5)
        XCTAssertEqual(Fmt.parseAmount(" 1,250 "), 1250)
        XCTAssertEqual(Fmt.parseAmount("0.1"), 0.1)
        XCTAssertEqual(Fmt.parseAmount(".5"), 0.5)
        XCTAssertEqual(Fmt.parseAmount("19.999"), 20)
        XCTAssertEqual(Fmt.parseAmount("٣٥"), 35)
        for bad in ["", "0", "0.001", "-5", "abc", "1.2.3", ".", "1e5", "99999999999"] { XCTAssertNil(Fmt.parseAmount(bad), bad) }
    }

    func testCommaDecimalPhones() {
        Fmt.locale = Locale(identifier: "de_DE")
        XCTAssertEqual(Fmt.parseAmount("12,50"), 12.5)
        XCTAssertEqual(Fmt.parseAmount("1.250,75"), 1250.75)
        XCTAssertEqual(Fmt.editable(12.5), "12,50")
        XCTAssertEqual(Fmt.parseAmount(Fmt.editable(1234.56)), 1234.56)
        Fmt.locale = Locale(identifier: "lt_LT")
        XCTAssertEqual(Fmt.parseAmount("1\u{a0}250,75"), 1250.75)
    }

    func testMoney() {
        Fmt.locale = Locale(identifier: "en_US")
        XCTAssertEqual(Fmt.money(3074, "USD"), "$3,074")
        XCTAssertEqual(Fmt.money(0.1 + 0.2, "USD"), "$0.30")
        XCTAssertEqual(Fmt.money(99.999, "USD"), "$100")
        XCTAssertEqual(Fmt.money(-0.001, "USD"), "$0")
        XCTAssertEqual([950, 1200, 999_999, 35_000, 0].map(Fmt.short), ["950", "1.2K", "1M", "35K", "0"])
    }

    func testDates() {
        XCTAssertEqual(Day.addMonths("2026-01", -1), "2025-12")
        XCTAssertEqual(Day.addMonths("2026-12", 1), "2027-01")
        XCTAssertEqual(Day.addMonths("2026-12", -11), "2026-01")
        XCTAssertEqual(Day.daysIn("2028-02"), 29)
        XCTAssertEqual(Day.daysIn("2026-02"), 28)
        XCTAssertEqual(Day.weekday("2026-12-27"), 6) // Sunday
        XCTAssertEqual(Day.lastMonths(3, endingAt: "2026-01"), ["2025-11", "2025-12", "2026-01"])
        XCTAssertEqual(Day.heading("2026-12-31", today: "2027-01-01"), "Yesterday")
        var d = Day.date("2026-01-01")!
        for _ in 0..<800 { let k = Day.key(d); XCTAssertEqual(Day.key(Day.date(k)!), k); d.addTimeInterval(86400) }
    }

    func testSplits() {
        let e = Expense(amt: 100, cat: "Travel", date: "2026-12-01", who: .ab, sa: Expense.fractionA(myPercent: 70, me: .b))
        XCTAssertEqual(e.share(.b), 70, accuracy: 0.001)
        XCTAssertEqual(e.share(.a), 30, accuracy: 0.001)
        XCTAssertEqual(e.percent(.b), 70)
        XCTAssertNil(Expense(amt: 5, cat: "x", date: "2026-12-01", who: .a, sa: 0.4).sa)
    }

    func testSwitchingToOnePersonSendsAnEmptySplit() throws {
        let j = String(decoding: try JSONEncoder().encode(Expense(amt: 12.35, cat: "x", date: "2026-12-01", who: .a)), as: UTF8.self)
        XCTAssertTrue(j.contains("\"sa\":null"), j)
        XCTAssertTrue(j.contains("12.35"), j)
    }

    func testSettingsKeepWhatTheyDontKnow() throws {
        let raw: [String: Any] = ["catv": 2, "currency": "EUR", "cats": ["A", "B", "A", 5], "bud": ["a": ["A": 10, "B": "oops"]], "allow": ["b": 0], "names": ["b": ""]]
        var s = Settings(json: raw)
        XCTAssertEqual(s.cats, ["A", "B"])
        XCTAssertEqual(s.budget(.a, "A"), 10)
        XCTAssertNil(s.allowance[.b])
        XCTAssertEqual(s.name(.b), "Wife")
        SettingsChange.removeCategory("A").apply(to: &s)
        SettingsChange.removeCategory("B").apply(to: &s) // the last one stays
        XCTAssertEqual(s.cats, ["B"])
        let out = s.merged(into: raw)
        XCTAssertEqual(out["catv"] as? Int, 2)
        XCTAssertEqual(Settings(json: out), s)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(out))
    }

    func testEmptyStart() {
        let s = Stats(expenses: [], settings: Settings(), me: .a, view: nil, today: "2026-12-01")
        XCTAssertEqual(s.monthSummary, "Nothing logged yet this month.")
        XCTAssertEqual(s.months, ["2026-12"])
        XCTAssertEqual(s.categoryRows("2026-12"), [])
        XCTAssertEqual(s.favourites(4), ["Groceries", "Eating out", "Drinking out", "Layover"])
        _ = (s.daily("2026-12"), s.running("2026-12"), s.weekdays("2026-12"), s.sixMonths(), s.category("Gifts", "2026-12"), s.exportRanges)
    }

    func testWidgetFiguresStartAgainEachMonth() {
        let s = Stats(expenses: [Expense(amt: 40, cat: "Gifts", date: "2026-12-05", who: .ab)], settings: Settings(), me: .b, view: .a, today: "2026-12-31")
        let w = Snapshot(s)
        XCTAssertEqual([w.both.spent, w.me.spent, w.partner.spent], [40, 20, 20])
        XCTAssertEqual(w.favourites.first, "Gifts")
        XCTAssertEqual(w.rolled(to: "2027-01").both.spent, 0)
        XCTAssertEqual(w.rolled(to: "2026-12"), w)
    }
}
