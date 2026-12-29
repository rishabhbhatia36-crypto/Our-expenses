import Foundation

/// A change made on this phone that the database hasn't confirmed yet.
struct Pending: Codable, Equatable {
    var expense: Expense? // nil means delete
    var stamp = UUID()
    var refused: String?
}

/// Everything kept on the phone, so the app opens instantly and works without a connection.
struct SavedState: Codable, Equatable {
    var person: Person?
    var rows: [Expense] = []
    var outbox: [String: Pending] = [:]
    var settings: Data?
    var rules: [Recurring] = []
    /// True once this phone has had a full copy from the database.
    var loaded = false
}

protocol StateStore {
    func load() -> SavedState?
    func save(_ s: SavedState?)
}

/// Holds the expenses and keeps them in step with the database.
///
/// Changes go into an outbox first and show on screen straight away. The outbox is saved on the phone and
/// is sent, one change at a time, before every refresh, so nothing is lost if the connection drops.
@MainActor
final class Engine {
    enum Phase: Equatable { case starting, signedOut, ready }
    enum Link: Equatable { case unknown, syncing, synced, unreachable }

    private let api: Backend
    private let disk: StateStore
    private var saved: SavedState { didSet { if saved != oldValue { disk.save(saved) } } }
    private var changes: [(id: UUID, change: SettingsChange)] = []
    private var tail: Task<Void, Never>?
    private var queued: Task<Void, Never>?
    private var epoch = 0

    private(set) var phase = Phase.starting
    private(set) var link = Link.unknown
    private(set) var expenses: [Expense] = []
    private(set) var settings = Settings()
    private(set) var email = ""
    /// Shown on the sign-in screen
    private(set) var notice: String?
    var onChange: () -> Void = {}
    /// Called when recurring expenses came due and were added
    var onAdded: (Int) -> Void = { _ in }
    private var quiet = false

    var me: Person { saved.person ?? .a }
    var waiting: Int { saved.outbox.count }
    var refused: String? { saved.outbox.values.compactMap(\.refused).first }
    var rules: [Recurring] { saved.rules }
    var hasLoaded: Bool { saved.loaded }
    func isWaiting(_ id: String) -> Bool { saved.outbox[id] != nil }

    init(api: Backend, disk: StateStore) {
        self.api = api
        self.disk = disk
        saved = disk.load() ?? SavedState()
        rebuild()
    }

    private func rebuild() {
        var by = Dictionary(saved.rows.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for (id, p) in saved.outbox { by[id] = p.expense }
        expenses = by.values.filter { $0.amt > 0 }.sorted(by: Expense.newestFirst)
        settings = Settings(json: Engine.object(saved.settings))
        for c in changes { c.change.apply(to: &settings) }
        onChange()
    }

    private static func object(_ d: Data?) -> [String: Any] {
        d.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
    }

    /// Runs server work strictly one piece after another, so an old answer can never overwrite a newer change.
    private func inOrder(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = tail
        let t = Task { @MainActor in
            await before?.value
            await work()
        }
        tail = t
        return t
    }

    // MARK: Signing in

    func start() async {
        guard phase == .starting else { return }
        do {
            if try await api.hasSession() {
                email = await api.email()
                if saved.person != nil { phase = .ready; onChange() }
                await sync()
            } else {
                phase = .signedOut
                onChange()
            }
        } catch {
            // The phone can't open its keychain yet. This happens in the background after a restart, and the next start tries again.
        }
    }

    func signIn(email: String, password: String) async throws {
        notice = nil
        do {
            try await api.signIn(email: email, password: password)
        } catch APIError.unreachable {
            throw APIError.rejected("Can't reach the database. Check your connection and try again.")
        }
        epoch += 1
        self.email = await api.email()
        saved.person = nil
        phase = .starting
        onChange()
        await sync()
    }

    func signOut() async {
        epoch += 1
        await api.signOut()
        saved = SavedState()
        changes = []
        email = ""
        link = .unknown
        phase = .signedOut
        rebuild()
        disk.save(nil)
    }

    func changePassword(_ p: String) async throws { try await api.changePassword(p) }

    /// The login ended on its own. Unsent expenses stay on the phone and go out after the next sign-in.
    private func sessionEnded(_ why: String) {
        epoch += 1
        link = .unknown
        phase = .signedOut
        notice = why
        onChange()
    }

    // MARK: Expenses

    func put(_ e: Expense) { enqueue(e.id, Pending(expense: e)) }
    func delete(_ id: String) { enqueue(id, Pending(expense: nil)) }

    private func enqueue(_ id: String, _ p: Pending) {
        saved.outbox[id] = p
        rebuild()
        Task { await sync() }
    }

    // MARK: Syncing

    /// Sends what is waiting, then fetches the latest. Calls made while one is already lined up share it.
    func sync() async {
        if let queued { return await queued.value }
        let t = inOrder { [weak self] in
            self?.queued = nil // anything asked for from now on needs a fresh run
            await self?.run()
        }
        queued = t
        await t.value
    }

    private func run() async {
        guard phase != .signedOut else { return }
        let mine = epoch
        if link != .synced { link = .syncing; onChange() }
        do {
            if saved.person == nil {
                let p = try await api.member()
                guard mine == epoch else { return }
                guard let p else {
                    await api.signOut()
                    return sessionEnded("This email is not set up for this tracker yet.")
                }
                saved.person = p
            }
            for (id, p) in saved.outbox.sorted(by: { ($0.value.expense?.at ?? 0) < ($1.value.expense?.at ?? 0) }) {
                var why: String?
                do {
                    if let e = p.expense { try await api.save(e) } else { try await api.delete(id) }
                } catch APIError.rejected(let m) { why = m }
                guard mine == epoch else { return }
                if let why {
                    if saved.outbox[id]?.stamp == p.stamp { saved.outbox[id]?.refused = why }
                    continue
                }
                var next = saved
                next.rows.removeAll { $0.id == id }
                if let e = p.expense { next.rows.append(e) }
                if next.outbox[id]?.stamp == p.stamp { next.outbox[id] = nil } // changed again meanwhile: keep the newer change waiting
                saved = next
            }
            let due = try await loadRules()
            guard mine == epoch else { return }
            let rows = try await api.expenses(), s = try await api.settings()
            guard mine == epoch else { return }
            var next = saved
            next.rows = rows.sorted(by: Expense.newestFirst)
            next.settings = s
            if let due { next.rules = due.rules }
            next.loaded = true
            defer { if let n = due?.added, n > 0, !quiet { onAdded(n) } }
            if next == saved, link == .synced, phase == .ready { return } // nothing new
            saved = next
            link = .synced
            phase = .ready
        } catch APIError.signedOut {
            if mine == epoch { sessionEnded("Please sign in again.") }
            return
        } catch {
            guard mine == epoch else { return }
            link = .unreachable
        }
        rebuild()
    }

    // MARK: Recurring expenses

    /// nil when this part didn't work: the expenses still load, and the next refresh tries again.
    private func loadRules() async throws -> (rules: [Recurring], added: Int)? {
        do {
            let rules = try await api.rules(), today = Day.today()
            guard rules.contains(where: { $0.next <= today }) else { return (rules, 0) }
            let n = try await api.addDue(today: today)
            return (try await api.rules(), n)
        } catch APIError.signedOut { throw APIError.signedOut } catch { return nil }
    }

    enum RuleResult: Equatable { case done, gone, failed(String) }

    /// Rules are changed directly in the database, so this needs a connection. The expenses that are due show up right after.
    private func changeRules(_ work: @escaping @MainActor (Backend) async throws -> Bool) async -> RuleResult {
        let mine = epoch
        var result = RuleResult.failed("Could not save. Check your connection and try again.")
        await inOrder { [weak self] in
            guard let self, mine == self.epoch else { return }
            do { result = try await work(self.api) ? .done : .gone }
            catch APIError.rejected(let m) { result = .failed("The database refused this: \(m)") }
            catch APIError.signedOut { if mine == self.epoch { self.sessionEnded("Please sign in again.") } }
            catch {}
        }.value
        guard result == .done || result == .gone else { return result }
        quiet = true // the person just did this, so it needs no announcement
        await sync()
        quiet = false
        return result
    }

    func addRule(_ r: Recurring) async -> RuleResult {
        await changeRules { try await $0.addRule(r); return true }
    }

    func updateRule(_ r: Recurring, from old: Recurring) async -> RuleResult {
        let c = r.changes(from: old)
        guard !c.isEmpty, let d = try? JSONSerialization.data(withJSONObject: c) else { return .done }
        return await changeRules { try await $0.updateRule(old.id, d) }
    }

    /// Past expenses stay, unless this undoes a rule that was only just made.
    func deleteRule(_ id: String, withExpenses: Bool = false) async -> RuleResult {
        let ids = withExpenses ? expenses.filter { $0.came(from: id) }.map(\.id) : []
        return await changeRules { api in
            try await api.deleteRule(id)
            for e in ids { try await api.delete(e) }
            return true
        }
    }

    // MARK: Settings

    /// Settings are shared, so they are only changed while online: the newest copy is fetched, changed and saved back.
    /// Returns false when that didn't work, and the old value comes back on screen.
    func change(_ c: SettingsChange) async -> Bool {
        let id = UUID(), mine = epoch
        changes.append((id, c))
        rebuild()
        var ok = false
        await inOrder { [weak self] in
            guard let self else { return }
            if mine == self.epoch {
                do {
                    let raw = Engine.object(try await self.api.settings())
                    var s = Settings(json: raw)
                    c.apply(to: &s)
                    let data = try JSONSerialization.data(withJSONObject: s.merged(into: raw), options: .sortedKeys)
                    if mine == self.epoch {
                        try await self.api.saveSettings(data)
                        if mine == self.epoch { self.saved.settings = data }
                        ok = true
                    }
                } catch APIError.signedOut {
                    if mine == self.epoch { self.sessionEnded("Please sign in again.") }
                } catch {}
            }
            self.changes.removeAll { $0.id == id }
            self.rebuild()
        }.value
        return ok
    }
}
