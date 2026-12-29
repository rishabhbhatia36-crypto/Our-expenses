import Observation
import SwiftUI
import WidgetKit

enum Tab: Hashable { case add, overview, history, budgets, settings }

/// What the screens show. The work is done by `Engine`; this turns it into something SwiftUI can follow.
@MainActor
@Observable
final class Store {
    struct Toast: Equatable {
        var id = UUID(), text: String, undo: (() -> Void)?
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    private(set) var phase = Engine.Phase.starting
    private(set) var link = Engine.Link.unknown
    private(set) var stats: Stats
    private(set) var rules: [Recurring] = []
    private(set) var waiting = 0
    private(set) var refused: String?
    private(set) var email = ""
    private(set) var notice: String?
    private(set) var loaded = false
    var toast: Toast?
    var tab = Tab.add
    /// A category tapped in the widget
    var picked: String?

    @ObservationIgnored let engine: Engine
    @ObservationIgnored private var toastTimer: Task<Void, Never>?

    var view: Person? {
        didSet {
            stats.view = view
            UserDefaults.standard.set(view?.rawValue ?? "", forKey: "view")
        }
    }

    init() {
        let api = SupabaseAPI(base: Config.testServer ?? Config.url, key: Config.key, store: KeychainSession())
        engine = Engine(api: api, disk: DiskState())
        let v = UserDefaults.standard.string(forKey: "view").flatMap(Person.init(rawValue:))
        stats = Stats(expenses: [], settings: Settings(), me: .a, view: v, today: Day.today())
        view = v
        engine.onChange = { [weak self] in self?.pull() }
        engine.onAdded = { [weak self] n in self?.show("Added \(n) recurring expense\(n == 1 ? "" : "s")") }
        pull()
    }

    private func pull() {
        phase = engine.phase
        link = engine.link
        waiting = engine.waiting
        rules = engine.rules
        refused = engine.refused
        email = engine.email
        notice = engine.notice
        loaded = engine.hasLoaded
        stats = Stats(expenses: engine.expenses, settings: engine.settings, me: engine.me, view: view, today: Day.today())
        if phase != .starting, Snapshot.save(phase == .ready && loaded ? Snapshot(stats) : nil) { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Runs while the app is on screen: refreshes at once, then often enough that the other phone's expenses show up by themselves.
    func follow() async {
        while !Task.isCancelled {
            if stats.today != Day.today() { pull() }
            if phase == .starting { await engine.start() } else { await engine.sync() }
            try? await Task.sleep(for: .seconds(link == .unreachable ? 5 : 15))
        }
    }

    func refresh() async {
        await engine.start()
        await engine.sync()
    }

    // MARK: Actions

    func show(_ text: String, undo: (() -> Void)? = nil) {
        toast = Toast(text: text, undo: undo)
        toastTimer?.cancel()
        toastTimer = Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 2.5 : 6))
            if !Task.isCancelled { toast = nil }
        }
        AccessibilityNotification.Announcement(text).post()
    }

    func add(_ e: Expense) {
        engine.put(e)
        let whose = e.who.person.map { $0 == stats.me ? "yours" : stats.settings.name($0) + "'s" } ?? "shared"
        show("Saved \(stats.money(e.amt)) · \(e.cat) · \(whose)") { [weak self] in self?.engine.delete(e.id) }
    }

    func update(_ e: Expense) { engine.put(e); show("Updated") }

    func delete(_ e: Expense) {
        engine.delete(e.id)
        show("Deleted \(stats.money(e.amt)) · \(e.cat)") { [weak self] in self?.engine.put(e) }
    }

    /// Returns nil when it worked, or what went wrong.
    func save(_ r: Recurring, replacing old: Recurring?) async -> String? {
        let result = if let old { await engine.updateRule(r, from: old) } else { await engine.addRule(r) }
        switch result {
        case .failed(let why): return why
        case .gone: show("It was already removed")
        case .done where old != nil: show("Updated")
        case .done:
            show("Saved \(stats.money(r.amt)) · \(r.title) · \(r.rhythm.text.lowercased())") { [weak self] in
                Task {
                    if case .failed = await self?.engine.deleteRule(r.id, withExpenses: true) { self?.show("Could not undo. Check your connection.") }
                }
            }
        }
        return nil
    }

    func stop(_ r: Recurring) async -> String? {
        if case .failed(let why) = await engine.deleteRule(r.id) { return why }
        show("\(r.title) won't repeat any more")
        return nil
    }

    func change(_ c: SettingsChange, done: String? = nil) {
        Task {
            if await engine.change(c) { if let done { show(done) } }
            else if phase == .ready { show("Could not save. Settings need a connection.") }
        }
    }

    func open(_ url: URL) {
        guard url.scheme == "ourexpenses" else { return }
        if url.host() == "add" {
            tab = .add
            picked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cat" }?.value ?? ""
        } else {
            tab = .overview
        }
    }
}
