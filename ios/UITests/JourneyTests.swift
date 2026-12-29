import XCTest

/// Uses the app the way a person would, on a simulated iPhone, against tools/fake-server.py.
@MainActor
final class JourneyTests: XCTestCase {
    nonisolated static let server = "http://127.0.0.1:54999"
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        try await call("reset")
    }

    @discardableResult
    func call(_ path: String, _ body: [String: Any]? = nil) async throws -> Data {
        var r = URLRequest(url: URL(string: "\(Self.server)/test/\(path)")!)
        if let body { r.httpMethod = "POST"; r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return try await URLSession.shared.data(for: r).0
    }

    func rows() async throws -> [[String: Any]] { try JSONSerialization.jsonObject(with: try await call("rows")) as! [[String: Any]] }

    func launch() {
        app.launchEnvironment["TEST_SERVER"] = Self.server
        app.launch()
    }

    /// Starts signed in, whatever the previous test left behind.
    func start(_ who: String = "sam", _ password: String = "test-password-1") {
        launch()
        if app.tabBars.buttons["Settings"].waitForExistence(timeout: 4) {
            signOut()
        }
        signIn(who, password)
        XCTAssertTrue(app.tabBars.buttons["Add"].waitForExistence(timeout: 20))
    }

    func signIn(_ who: String, _ password: String) {
        let e = app.textFields["email"]
        XCTAssertTrue(e.waitForExistence(timeout: 20))
        e.tap()
        if let old = e.value as? String, !old.isEmpty { e.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        e.typeText("\(who)@example.com\n")
        app.secureTextFields["password"].typeText(password + "\n")
    }

    func signOut() {
        app.tabBars.buttons["Settings"].tap()
        let b = app.buttons["signOut"]
        reach(b)
        b.tap()
        app.buttons.matching(NSPredicate(format: "label == 'Sign out'")).firstMatch.tap()
        XCTAssertTrue(app.textFields["email"].waitForExistence(timeout: 10))
    }

    func reach(_ e: XCUIElement) {
        for _ in 0..<25 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(e.exists && e.isHittable, "\(e)")
    }

    func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        Thread.sleep(forTimeInterval: 1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    func text(_ contains: String, _ timeout: TimeInterval = 8, line: UInt = #line) {
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", contains)).firstMatch.waitForExistence(timeout: timeout), contains, line: line)
    }

    func eventually(_ what: String, line: UInt = #line, _ ok: () async throws -> Bool) async throws {
        for _ in 0..<50 { if try await ok() { return }; try await Task.sleep(nanoseconds: 300_000_000) }
        XCTFail(what, line: line)
    }

    func addExpense(_ amount: String, _ cat: String) {
        app.tabBars.buttons["Add"].tap()
        let a = app.textFields["amount"]
        a.tap(); a.typeText(amount)
        let c = app.buttons["cat-\(cat)"]
        if !c.isHittable { app.swipeUp() }
        c.tap()
        app.buttons["save"].tap()
        XCTAssertTrue(app.staticTexts["toast"].waitForExistence(timeout: 5))
    }

    // MARK: Journeys

    func testSigningIn() async throws {
        launch()
        if app.tabBars.buttons["Settings"].waitForExistence(timeout: 4) { signOut() }
        shot("0-sign-in")
        signIn("sam", "wrong-password")
        text("Email or password is wrong.")
        app.secureTextFields["password"].tap()
        app.secureTextFields["password"].typeText("test-password-1\n")
        XCTAssertTrue(app.tabBars.buttons["Add"].waitForExistence(timeout: 20))
        // stays signed in after a restart
        app.terminate(); launch()
        XCTAssertTrue(app.staticTexts["monthTotal"].waitForExistence(timeout: 10))
        signOut()
        signIn("stranger", "test-password-3")
        text("not set up for this tracker")
    }

    func testAddUndoEditDelete() async throws {
        start()
        let before = app.staticTexts["monthTotal"]
        XCTAssertTrue(before.waitForExistence(timeout: 10))
        shot("1-add")
        XCTAssertFalse(app.buttons["save"].isEnabled)
        app.textFields["amount"].tap(); app.textFields["amount"].typeText("0")
        app.buttons["cat-Gifts"].tap()
        XCTAssertFalse(app.buttons["save"].isEnabled, "0 can't be saved")
        app.textFields["amount"].tap(); app.textFields["amount"].typeText(XCUIKeyboardKey.delete.rawValue + "123.45")
        shot("2-typing")
        app.buttons["cat-Gifts"].tap()
        app.buttons["save"].tap()
        text("Saved AED")
        shot("3-saved")
        try await eventually("reaches the server") { try await self.rows().contains { $0["amt"] as? Double == 123.45 && $0["cat"] as? String == "Gifts" && $0["who"] as? String == "a" } }
        app.buttons["Undo"].tap()
        try await eventually("undo reaches the server") { try await !self.rows().contains { $0["amt"] as? Double == 123.45 } }

        addExpense("77.7", "Gifts")
        app.tabBars.buttons["History"].tap()
        let row = app.buttons["expense-Gifts"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        shot("6-history")
        row.tap()
        let amount = app.textFields["editAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "77.70")
        shot("7-edit")
        app.textFields["editNote"].tap(); app.textFields["editNote"].typeText("Birthday\n")
        app.buttons["editSave"].tap()
        try await eventually("edit reaches the server") { try await self.rows().contains { $0["amt"] as? Double == 77.7 && $0["note"] as? String == "Birthday" } }
        row.tap()
        app.buttons["Delete expense"].tap()
        app.buttons.matching(NSPredicate(format: "label == 'Delete'")).firstMatch.tap()
        text("Deleted AED")
        try await eventually("delete reaches the server") { try await !self.rows().contains { $0["amt"] as? Double == 77.7 } }
    }

    func testSharedExpense() async throws {
        start("alex", "test-password-2")
        app.textFields["amount"].tap(); app.textFields["amount"].typeText("200")
        app.buttons["cat-Eating out"].tap()
        let whose = app.buttons["Whose expense"]
        if !whose.isHittable { app.swipeUp() }
        whose.tap(); app.buttons["Both of us (split)"].tap()
        app.buttons["Your share"].tap(); app.buttons["70% you · 30% Sam"].tap()
        app.buttons["save"].tap()
        text("shared")
        try await eventually("split is stored as Sam's part") { try await self.rows().contains { $0["amt"] as? Double == 200 && $0["who"] as? String == "ab" && abs(($0["sa"] as? Double ?? 0) - 0.3) < 0.001 } }
    }

    func testRecurringExpense() async throws {
        start()
        let add = app.buttons["addRecurring"]
        reach(add)
        text("Rent")
        shot("3-recurring")
        add.tap()
        let amount = app.textFields["ruleAmount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["ruleSave"].isEnabled)
        amount.tap(); amount.typeText("65.5")
        app.buttons["Rule category"].tap(); app.buttons["Subscriptions"].firstMatch.tap()
        app.buttons["Repeats"].tap(); app.buttons["Every 2 weeks"].tap()
        text("Adds one for today, then every 2 weeks.")
        shot("3-recurring-form")
        app.buttons["ruleSave"].tap()
        text("Saved AED")
        try await eventually("today's expense is added once") { try await self.rows().filter { $0["amt"] as? Double == 65.5 && ($0["id"] as? String)?.hasPrefix("r_") == true }.count == 1 }
        app.buttons["Undo"].tap()
        try await eventually("undo removes it") { try await !self.rows().contains { $0["amt"] as? Double == 65.5 } }

        reach(app.buttons["rule-rent"])
        app.buttons["rule-rent"].tap()
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        app.buttons["Stop repeating"].tap()
        app.buttons.matching(NSPredicate(format: "label == 'Stop'")).firstMatch.tap()
        text("won't repeat any more")
        XCTAssertFalse(app.buttons["rule-rent"].exists)
    }

    func testWithoutAConnection() async throws {
        start()
        try await call("offline?on=1")
        addExpense("55.5", "Travel")
        XCTAssertTrue(app.staticTexts["waiting"].waitForExistence(timeout: 25))
        shot("4-offline")
        app.terminate(); launch()
        text("saved on this phone", 25)
        try await call("offline?on=0")
        try await eventually("sent once back online") { try await self.rows().contains { $0["amt"] as? Double == 55.5 } }
        XCTAssertTrue(app.staticTexts["waiting"].waitForNonExistence(timeout: 20))
    }

    func testPartnersExpenseShowsUpByItself() async throws {
        start()
        app.tabBars.buttons["History"].tap()
        let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        try await call("expense", ["id": "zz", "amt": 9.99, "cat": "Charlie", "date": today, "note": "Surprise", "who": "b", "sa": NSNull(), "by_email": "alex@example.com", "at": 1_900_000_000_000])
        text("Surprise", 25)
    }

    func testOverviewBudgetsSettings() async throws {
        start()
        app.tabBars.buttons["Overview"].tap()
        text("spending")
        shot("5-overview")
        for (i, name) in ["Day by day", "Running total", "One category over time"].enumerated() {
            let t = app.staticTexts[name]
            for _ in 0..<12 where !(t.exists && t.isHittable && t.frame.midY < 420) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(t.exists, name)
            shot("5-overview-\(i + 2)")
        }
        reach(app.buttons["export"])
        app.buttons["export"].tap()
        XCTAssertTrue(app.staticTexts["exportSummary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["exportSummary"].label.contains("expenses ·"), app.staticTexts["exportSummary"].label)
        XCTAssertTrue(app.buttons["exportFile"].waitForExistence(timeout: 5))
        shot("8-export")
        app.buttons["exportFile"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15) || app.navigationBars["UIActivityContentView"].exists)
        app.terminate(); launch()

        app.tabBars.buttons["Budgets"].tap()
        let f = app.textFields["Monthly allowance for Sam"]
        XCTAssertTrue(f.waitForExistence(timeout: 5))
        shot("9-budgets")
        f.tap(); f.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "4200")
        app.buttons["Done"].firstMatch.tap()
        text("Budget saved")
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["monthTotal"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Settings"].tap()
        shot("9-settings")
        let n = app.textFields["newCategory"]
        reach(n); n.tap(); n.typeText("Coffee\n")
        text("Added Coffee")
        app.tabBars.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["cat-Coffee"].waitForExistence(timeout: 5))
    }

    func testWidgetLinksOpenTheRightScreen() async throws {
        start()
        app.tabBars.buttons["Settings"].tap()
        app.open(URL(string: "ourexpenses://add?cat=Eating%20out")!)
        XCTAssertTrue(app.buttons["cat-Eating out"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["cat-Eating out"].isSelected)
        app.textFields["amount"].typeText("12")
        XCTAssertTrue(app.buttons["save"].isEnabled)
        app.open(URL(string: "ourexpenses://month")!)
        text("spending")
    }
}
