import XCTest
@testable import ExpensesCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class SessionBox: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var s: Session?
    func load() -> Session? { lock.withLock { s } }
    func save(_ x: Session?) { lock.withLock { s = x } }
}

/// Runs against a throwaway copy of the real server software (see tools/test-server). Skipped when it isn't running.
@MainActor
final class LiveServerTests: XCTestCase {
    func api(_ box: SessionBox = SessionBox()) throws -> SupabaseAPI {
        let env = ProcessInfo.processInfo.environment
        guard let u = env["TEST_SERVER"].flatMap(URL.init), let k = env["TEST_KEY"] else { throw XCTSkip("no test server") }
        return SupabaseAPI(base: u, key: k, store: box)
    }

    func testTheWholeJourney() async throws {
        let box = SessionBox(), a = try api(box), disk = Memory()
        do { try await a.signIn(email: "sam@example.com", password: "nope-nope"); XCTFail() } catch { XCTAssertEqual(error as? APIError, .rejected("Email or password is wrong.")) }

        let x = Engine(api: a, disk: disk)
        await x.start()
        XCTAssertEqual(x.phase, .signedOut)
        try await x.signIn(email: "sam@example.com", password: "test-password-1")
        XCTAssertEqual(x.phase, .ready)
        XCTAssertEqual(x.me, .a)

        // add, share, edit back to one person, delete
        var e = Expense(amt: 1234.56, cat: "Health & wellbeing", date: "2026-12-05", note: "Café \"x\" 😀 + 50%", who: .ab, sa: 0.7, by: "sam@example.com")
        x.put(e); await x.sync()
        XCTAssertNil(x.refused); XCTAssertEqual(x.waiting, 0)
        XCTAssertEqual(x.expenses.first { $0.id == e.id }, e)
        e.who = .a; e.sa = nil; e.amt = 0.1
        x.put(e); await x.sync()
        XCTAssertEqual(x.expenses.first { $0.id == e.id }, e)

        // the partner sees it, and both can change settings
        let y = Engine(api: try api(), disk: Memory())
        await y.start()
        try await y.signIn(email: "alex@example.com", password: "test-password-2")
        XCTAssertEqual(y.me, .b)
        XCTAssertEqual(y.expenses.first { $0.id == e.id }, e)
        let s1 = await x.change(.budget(.a, "Gifts", 100)), s2 = await y.change(.name(.b, "Al"))
        XCTAssertTrue(s1 && s2)
        await x.sync()
        XCTAssertEqual(x.settings.budget(.a, "Gifts"), 100)
        XCTAssertEqual(x.settings.name(.b), "Al")

        y.delete(e.id); await y.sync(); await x.sync()
        XCTAssertFalse(x.expenses.contains { $0.id == e.id })

        // more than one page
        for i in 0..<30 { y.put(Expense(id: "bulk\(i)", amt: Double(i + 1), cat: "Gifts", date: "2026-11-05", who: .b)) }
        await y.sync(); await x.sync()
        XCTAssertGreaterThanOrEqual(x.expenses.count, 2530)
        XCTAssertEqual(Set(x.expenses.map(\.id)).count, x.expenses.count)

        // recurring: the database adds what is due, on the dates the app promises
        let today = Day.today(), monthly = Repeat(unit: .month, every: 1)
        for (i, start) in [Repeat.earliest(today), Day.addMonths(Day.month(today), -11) + "-01", Day.addMonths(Day.month(today), -3) + "-28", monthly.date(from: today, 1)].enumerated() {
            for c in Repeat.choices {
                let r = Recurring(id: "t\(i)\(c.unit)\(c.every)", amt: 12.5, cat: "Gifts", note: "Club", who: .ab, sa: 0.7, start: start, unit: c.unit, every: c.every, next: start, by: "sam@example.com")
                let made = await x.addRule(r)
                XCTAssertEqual(made, .done)
                var k = 0, dates: [String] = []
                while c.date(from: start, k) <= today { dates.append(c.date(from: start, k)); k += 1 }
                let got = x.expenses.filter { $0.came(from: r.id) }
                XCTAssertEqual(got.map(\.date).sorted(), dates, "\(start) \(c.text)")
                XCTAssertEqual(got.map(\.sa), dates.map { _ in 0.7 })
                let stored = try XCTUnwrap(x.rules.first { $0.id == r.id })
                XCTAssertEqual(stored.next, c.date(from: start, k))
                if i == 1 {
                    // an added expense that is deleted stays deleted, and a new amount leaves the dates alone
                    x.delete(got[0].id); await x.sync()
                    var edit = stored
                    edit.amt = 20; edit.who = .a; edit.sa = nil
                    let saved = await x.updateRule(edit, from: stored)
                    XCTAssertEqual(saved, .done)
                    XCTAssertEqual(x.rules.first { $0.id == r.id }, edit)
                    XCTAssertEqual(x.expenses.filter { $0.came(from: r.id) }.count, dates.count - 1)
                    let kept = await x.deleteRule(r.id)
                    XCTAssertEqual(kept, .done)
                    XCTAssertEqual(x.expenses.filter { $0.came(from: r.id) }.count, dates.count - 1)
                    let gone = await x.updateRule(r, from: edit)
                    XCTAssertEqual(gone, .gone)
                } else {
                    let undone = await x.deleteRule(r.id, withExpenses: true)
                    XCTAssertEqual(undone, .done)
                    XCTAssertFalse(x.expenses.contains { $0.came(from: r.id) })
                }
            }
        }

        // the database's own rules
        x.put(Expense(id: "toobig", amt: 99_999_999_999, cat: "Gifts", date: "2026-12-05", who: .a)); await x.sync()
        XCTAssertNotNil(x.refused)
        x.delete("toobig"); await x.sync()
        XCTAssertNil(x.refused)

        // login renewal, including many requests at once when the token has run out
        var s = try XCTUnwrap(box.load())
        s.expires = .distantPast
        box.save(s)
        let again = try api(box), before = s.refresh
        try await withThrowingTaskGroup(of: Int.self) { g in
            for _ in 0..<8 { g.addTask { try await again.expenses().count } }
            for try await n in g { XCTAssertGreaterThan(n, 0) }
        }
        XCTAssertNotEqual(box.load()?.refresh, before)
        // a token the server no longer accepts, although the phone thinks it is fine
        s = try XCTUnwrap(box.load())
        s.access = String(s.access.dropLast(6)) + "AAAAAA"
        box.save(s)
        let healed = try api(box)
        _ = try await healed.expenses()

        // passwords
        try await healed.changePassword("test-password-1b")
        try await healed.changePassword("test-password-1")
        do { try await healed.changePassword("123"); XCTFail() } catch { guard case APIError.rejected = error else { return XCTFail("\(error)") } }

        // a dead renewal code signs the person out
        s = try XCTUnwrap(box.load())
        s.expires = .distantPast; s.refresh = "gone"
        box.save(s)
        do { _ = try await api(box).expenses(); XCTFail() } catch { XCTAssertEqual(error as? APIError, .signedOut) }
        XCTAssertNil(box.load())

        await y.signOut()
        XCTAssertEqual(y.expenses, [])
    }

    func testAnOutsiderIsTurnedAway() async throws {
        let z = Engine(api: try api(), disk: Memory())
        await z.start()
        try await z.signIn(email: "stranger@example.com", password: "test-password-3")
        XCTAssertEqual(z.phase, .signedOut)
        XCTAssertEqual(z.expenses, [])
    }

    func testNoConnection() async throws {
        let a = SupabaseAPI(base: URL(string: "http://127.0.0.1:9")!, key: "k", store: SessionBox())
        do { try await a.signIn(email: "a", password: "b"); XCTFail() } catch { XCTAssertEqual(error as? APIError, .unreachable) }
    }
}
