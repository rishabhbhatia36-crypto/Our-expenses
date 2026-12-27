import XCTest
@testable import ExpensesCore

/// A pretend server that can go offline, refuse things and answer slowly.
actor FakeServer: Backend {
    var rows: [String: Expense] = [:]
    var data: Data? = Data(#"{"currency":"AED","cats":["Groceries","Gifts"],"catv":2}"#.utf8)
    var signedIn = true, online = true, person: Person? = .a, refuse: Set<String> = [], ended = false
    var pause: UInt64 = 0, writes = 0

    func set(_ f: @Sendable (isolated FakeServer) -> Void) { f(self) }
    private func check() async throws {
        if pause > 0 { try? await Task.sleep(nanoseconds: pause) }
        if ended { throw APIError.signedOut }
        if !online { throw APIError.unreachable }
    }
    func hasSession() -> Bool { signedIn }
    func email() -> String { "me@example.com" }
    func signIn(email: String, password: String) async throws {
        if !online { throw APIError.unreachable }
        if password != "right" { throw APIError.rejected("Email or password is wrong.") }
        signedIn = true; ended = false
    }
    func signOut() { signedIn = false }
    func changePassword(_ p: String) async throws { try await check() }
    func member() async throws -> Person? { try await check(); return person }
    func expenses() async throws -> [Expense] { let now = Array(rows.values); try await check(); return now }
    func save(_ e: Expense) async throws { try await check(); if refuse.contains(e.id) { throw APIError.rejected("no") }; writes += 1; rows[e.id] = e }
    func delete(_ id: String) async throws { try await check(); writes += 1; rows[id] = nil }
    func settings() async throws -> Data? { try await check(); return data }
    func saveSettings(_ d: Data) async throws { try await check(); data = d }
}

final class Memory: StateStore {
    var state: SavedState?
    func load() -> SavedState? { state.flatMap { try? JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode($0)) } }
    func save(_ s: SavedState?) { state = s }
}

@MainActor
final class EngineTests: XCTestCase {
    var server = FakeServer(), disk = Memory()

    func e(_ id: String, _ amt: Double = 10) -> Expense { Expense(id: id, amt: amt, cat: "Gifts", date: "2026-12-05", who: .a, at: 1) }
    func started() async -> Engine {
        let x = Engine(api: server, disk: disk)
        await x.start()
        return x
    }

    func testSavesShowAtOnceAndReachTheServer() async {
        let x = await started()
        XCTAssertEqual(x.phase, .ready)
        x.put(e("1"))
        XCTAssertEqual(x.expenses.map(\.id), ["1"])
        XCTAssertEqual(x.waiting, 1)
        await x.sync()
        XCTAssertEqual(x.waiting, 0)
        let ids = await server.rows.keys.sorted()
        XCTAssertEqual(ids, ["1"])
        XCTAssertEqual(x.link, .synced)
    }

    func testOfflineExpensesSurviveARestart() async {
        var x = await started()
        await server.set { $0.online = false }
        x.put(e("1")); x.put(e("2")); x.delete("2")
        await x.sync()
        XCTAssertEqual(x.link, .unreachable)
        x = await started()
        XCTAssertEqual(x.phase, .ready)
        XCTAssertEqual(x.expenses.map(\.id), ["1"])
        XCTAssertEqual(x.waiting, 2)
        await server.set { $0.online = true }
        await x.sync()
        XCTAssertEqual(x.waiting, 0)
        XCTAssertEqual(x.expenses.map(\.id), ["1"])
        let ids = await server.rows.keys.sorted()
        XCTAssertEqual(ids, ["1"])
    }

    func testAnEditDuringASlowSaveIsNotLost() async {
        let x = await started()
        await server.set { $0.pause = 40_000_000 }
        x.put(e("1", 10))
        try? await Task.sleep(nanoseconds: 15_000_000)
        x.put(e("1", 25))
        XCTAssertEqual(x.expenses.first?.amt, 25)
        await x.sync(); await x.sync()
        let amt = await server.rows["1"]?.amt
        XCTAssertEqual(amt, 25)
        XCTAssertEqual(x.expenses.map(\.amt), [25])
        XCTAssertEqual(x.waiting, 0)
    }

    func testAnExpenseNeverFlickersAwayDuringARefresh() async {
        let x = await started()
        await server.set { $0.pause = 20_000_000 }
        var missing = false
        let refresh = Task { await x.sync() }
        try? await Task.sleep(nanoseconds: 5_000_000)
        x.put(e("1"))
        x.onChange = { [unowned x] in if x.expenses.isEmpty { missing = true } }
        await refresh.value
        await x.sync(); await x.sync()
        XCTAssertFalse(missing)
        XCTAssertEqual(x.expenses.count, 1)
    }

    func testARefusedExpenseIsKeptAndDoesNotBlockOthers() async {
        let x = await started()
        await server.set { $0.refuse = ["bad"] }
        x.put(e("bad")); x.put(e("good"))
        await x.sync()
        XCTAssertEqual(x.refused, "no")
        XCTAssertEqual(Set(x.expenses.map(\.id)), ["bad", "good"])
        let ids = await server.rows.keys.sorted()
        XCTAssertEqual(ids, ["good"])
        x.delete("bad")
        await x.sync()
        XCTAssertNil(x.refused)
        XCTAssertEqual(x.waiting, 0)
    }

    func testSeesThePartnersChanges() async {
        let x = await started()
        let theirs = Expense(id: "p", amt: 5, cat: "Gifts", date: "2026-12-06", who: .b)
        await server.set { $0.rows["p"] = theirs }
        await x.sync()
        XCTAssertEqual(x.expenses.map(\.id), ["p"])
        await server.set { $0.rows["p"] = nil }
        await x.sync()
        XCTAssertEqual(x.expenses, [])
    }

    func testAnEndedLoginKeepsUnsentExpenses() async throws {
        let x = await started()
        await server.set { $0.ended = true }
        x.put(e("1"))
        await x.sync()
        XCTAssertEqual(x.phase, .signedOut)
        XCTAssertEqual(x.waiting, 1)
        do { try await x.signIn(email: "me", password: "wrong"); XCTFail() } catch { XCTAssertEqual(error as? APIError, .rejected("Email or password is wrong.")) }
        try await x.signIn(email: "me", password: "right")
        XCTAssertEqual(x.phase, .ready)
        let ids = await server.rows.keys.sorted()
        XCTAssertEqual(ids, ["1"])
    }

    func testSigningOutClearsThePhone() async {
        let x = await started()
        x.put(e("1"))
        await x.sync()
        await x.signOut()
        XCTAssertEqual(x.phase, .signedOut)
        XCTAssertEqual(x.expenses, [])
        XCTAssertNil(disk.state)
        await x.sync()
        XCTAssertEqual(x.phase, .signedOut)
    }

    func testSigningOutDuringARefreshStaysSignedOut() async {
        let x = await started()
        await server.set { $0.pause = 30_000_000; $0.rows["z"] = Expense(id: "z", amt: 1, cat: "Gifts", date: "2026-12-01", who: .a) }
        let t = Task { await x.sync() }
        try? await Task.sleep(nanoseconds: 10_000_000)
        await x.signOut()
        await t.value
        XCTAssertEqual(x.phase, .signedOut)
        XCTAssertEqual(x.expenses, [])
        XCTAssertNil(disk.state)
    }

    func testStrangersAreTurnedAway() async {
        await server.set { $0.person = nil }
        let x = await started()
        XCTAssertEqual(x.phase, .signedOut)
        XCTAssertEqual(x.notice, "This email is not set up for this tracker yet.")
    }

    func testASleepingDatabaseIsWaitedFor() async {
        await server.set { $0.online = false }
        let x = await started()
        XCTAssertEqual(x.phase, .starting)
        XCTAssertEqual(x.link, .unreachable)
        await server.set { $0.online = true }
        await x.sync()
        XCTAssertEqual(x.phase, .ready)
    }

    func testTwoPhonesChangingSettingsKeepBothChanges() async {
        let x = await started(), y = Engine(api: server, disk: Memory())
        await y.start()
        let one = await x.change(.budget(.a, "Gifts", 100)), two = await y.change(.allowance(.b, 900)), three = await y.change(.currency("EUR"))
        XCTAssertTrue(one && two && three)
        await x.sync()
        XCTAssertEqual(x.settings.budget(.a, "Gifts"), 100)
        XCTAssertEqual(x.settings.allowance[.b], 900)
        XCTAssertEqual(x.settings.currency, "EUR")
        let raw = await server.data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        XCTAssertEqual(raw?["catv"] as? Int, 2)
    }

    func testAFailedSettingGoesBack() async {
        let x = await started()
        await server.set { $0.online = false }
        let ok = await x.change(.currency("USD"))
        XCTAssertFalse(ok)
        XCTAssertEqual(x.settings.currency, "AED")
    }

    /// Hammers the app with random changes while the connection comes and goes, then checks both sides agree.
    func testRandomUseAlwaysEndsInAgreement() async {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<15 {
            server = FakeServer(); disk = Memory()
            var x = await started(), truth: [String: Double] = [:]
            await server.set { $0.pause = 200_000 }
            for _ in 0..<40 {
                let id = "\(Int.random(in: 0..<6, using: &g))"
                switch Int.random(in: 0..<10, using: &g) {
                case 0..<5: let a = Double(Int.random(in: 1...500, using: &g)); x.put(e(id, a)); truth[id] = a
                case 5: x.delete(id); truth[id] = nil
                case 6: await server.set { $0.online.toggle() }
                case 7: await x.sync()
                case 8: try? await Task.sleep(nanoseconds: 300_000)
                default: x.onChange = {}; await x.sync(); x = await started()
                }
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: x.expenses.map { ($0.id, $0.amt) }), truth)
            }
            await server.set { $0.online = true }
            await x.sync(); await x.sync()
            let there = await server.rows.mapValues(\.amt)
            XCTAssertEqual(there, truth)
            XCTAssertEqual(x.waiting, 0)
        }
    }
}
