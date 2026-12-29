import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum APIError: Error, Equatable {
    /// No connection, or the database is asleep or struggling. Worth trying again.
    case unreachable
    /// The login has ended and the person has to sign in again.
    case signedOut
    /// The database understood the request and refused it.
    case rejected(String)
}

struct Session: Codable, Equatable, Sendable {
    var access: String
    var refresh: String
    var expires: Date
    var email: String
}

protocol SessionStore: Sendable {
    func load() throws -> Session?
    func save(_ s: Session?) throws
}

/// What the app needs from the server. Tests swap in their own.
protocol Backend: Sendable {
    func hasSession() async throws -> Bool
    func email() async -> String
    func signIn(email: String, password: String) async throws
    func signOut() async
    func changePassword(_ p: String) async throws
    func member() async throws -> Person?
    func expenses() async throws -> [Expense]
    func save(_ e: Expense) async throws
    func delete(_ id: String) async throws
    /// nil when no settings have been saved yet
    func settings() async throws -> Data?
    func saveSettings(_ data: Data) async throws
    func rules() async throws -> [Recurring]
    /// Has the database add every recurring expense that is due, and returns how many it added.
    func addDue(today: String) async throws -> Int
    func addRule(_ r: Recurring) async throws
    /// `fields` is a JSON object. Returns false when the rule no longer exists.
    func updateRule(_ id: String, _ fields: Data) async throws -> Bool
    func deleteRule(_ id: String) async throws
}

/// Talks to the same Supabase database as the website.
actor SupabaseAPI: Backend {
    private let base: URL
    private let key: String
    private let store: SessionStore
    private let http: URLSession
    private var session: Session?
    private var loaded = false
    private var refreshing: Task<Session, Error>?
    static let page = 1000

    init(base: URL, key: String, store: SessionStore) {
        self.base = base
        self.key = key
        self.store = store
        let c = URLSessionConfiguration.ephemeral // keeps no copies of expenses or logins on disk
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        http = URLSession(configuration: c)
    }

    private func current() throws -> Session? {
        if !loaded { session = try store.load(); loaded = true }
        return session
    }

    func hasSession() throws -> Bool { try current() != nil }
    func email() -> String { ((try? current())?.email ?? "").lowercased() }

    // MARK: Signing in

    private struct TokenReply: Decodable {
        struct User: Decodable { var email: String? }
        var access_token: String, refresh_token: String, expires_in: Double, user: User
        var session: Session {
            Session(access: access_token, refresh: refresh_token, expires: Date().addingTimeInterval(expires_in), email: user.email ?? "")
        }
    }

    func signIn(email: String, password: String) async throws {
        let (data, code) = try await raw("POST", "auth/v1/token", [("grant_type", "password")], body: ["email": email, "password": password])
        guard code == 200 else {
            throw APIError.rejected(code == 400 || code == 401 ? "Email or password is wrong." : code == 429 ? "Too many tries. Wait a minute and try again." : message(data))
        }
        let s = try decode(TokenReply.self, data).session
        // The database may be asleep, so the login is kept before anything else is loaded.
        try store.save(s)
        session = s
        loaded = true
    }

    func signOut() async {
        if let s = try? current() { _ = try? await raw("POST", "auth/v1/logout", [("scope", "local")], token: s.access) }
        end()
    }

    private func end() {
        session = nil
        loaded = true
        try? store.save(nil)
    }

    func changePassword(_ p: String) async throws { _ = try await call("PUT", "auth/v1/user", body: ["password": p]) }

    /// A working access token. Several requests at once share one renewal, because each renewal code only works once.
    private func token(renew stale: String? = nil) async throws -> String {
        guard let s = try current() else { throw APIError.signedOut }
        if s.access != stale, s.expires.timeIntervalSinceNow > 60 { return s.access }
        if let r = refreshing { return try await r.value.access }
        let task = Task { try await self.renew(s) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value.access
    }

    private func renew(_ old: Session) async throws -> Session {
        let (data, code) = try await raw("POST", "auth/v1/token", [("grant_type", "refresh_token")], body: ["refresh_token": old.refresh])
        if [400, 401, 403].contains(code) {
            if session == old { end() }
            throw APIError.signedOut
        }
        guard code == 200 else { throw APIError.unreachable }
        let s = try decode(TokenReply.self, data).session
        if session == old { session = s; try? store.save(s) } // not if they signed out meanwhile
        return s
    }

    // MARK: Data

    func member() async throws -> Person? {
        struct Row: Decodable { var email: String, person: Person }
        let rows = try decode([Row].self, await call("GET", "rest/v1/members", [("select", "email,person")]))
        let mine = email()
        return rows.first { $0.email.lowercased() == mine }?.person
    }

    func expenses() async throws -> [Expense] {
        var out: [String: Expense] = [:], from = 0
        while true {
            let rows = try decode([Expense].self, await call("GET", "rest/v1/expenses", [
                ("select", "id,amt,cat,date,note,who,sa,by_email,at"), ("order", "date.desc,id.desc"), ("offset", "\(from)"), ("limit", "\(Self.page)"),
            ]))
            for r in rows { out[r.id] = r }
            if rows.count < Self.page { return Array(out.values) }
            from += rows.count
        }
    }

    func save(_ e: Expense) async throws {
        _ = try await call("POST", "rest/v1/expenses", headers: ["Prefer": "resolution=merge-duplicates,return=minimal"], data: JSONEncoder().encode(e))
    }

    func delete(_ id: String) async throws {
        _ = try await call("DELETE", "rest/v1/expenses", [("id", "eq.\(id)")], headers: ["Prefer": "return=minimal"])
    }

    func settings() async throws -> Data? {
        let d = try await call("GET", "rest/v1/settings", [("select", "data"), ("id", "eq.main")])
        guard let rows = try JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { throw APIError.unreachable }
        guard let row = rows.first else { return nil }
        return try JSONSerialization.data(withJSONObject: row["data"] as? [String: Any] ?? [:])
    }

    func saveSettings(_ data: Data) async throws {
        let body: [String: Any] = ["id": "main", "data": try JSONSerialization.jsonObject(with: data), "updated_at": ISO8601DateFormatter().string(from: Date())]
        _ = try await call("POST", "rest/v1/settings", headers: ["Prefer": "resolution=merge-duplicates,return=minimal"],
                           data: JSONSerialization.data(withJSONObject: body))
    }

    // MARK: Recurring expenses

    func rules() async throws -> [Recurring] {
        try decode([Recurring].self, await call("GET", "rest/v1/recurring", [("select", "id,amt,cat,note,who,sa,start,unit,every,next,by_email"), ("order", "next,id")]))
    }

    func addDue(today: String) async throws -> Int {
        try decode(Int.self, await call("POST", "rest/v1/rpc/post_recurring", body: ["p_today": today]))
    }

    /// Safe to send again if the answer got lost: the rule keeps its id, and so do the expenses it adds.
    func addRule(_ r: Recurring) async throws {
        _ = try await call("POST", "rest/v1/recurring", headers: ["Prefer": "resolution=merge-duplicates,return=minimal"], data: JSONSerialization.data(withJSONObject: r.fields))
    }

    func updateRule(_ id: String, _ fields: Data) async throws -> Bool {
        struct Row: Decodable { var id: String }
        return try decode([Row].self, await call("PATCH", "rest/v1/recurring", [("id", "eq.\(id)"), ("select", "id")],
                                                 headers: ["Prefer": "return=representation"], data: fields)).isEmpty == false
    }

    func deleteRule(_ id: String) async throws {
        _ = try await call("DELETE", "rest/v1/recurring", [("id", "eq.\(id)")], headers: ["Prefer": "return=minimal"])
    }

    // MARK: Requests

    private func call(_ method: String, _ path: String, _ query: [(String, String)] = [], headers: [String: String] = [:],
                      body: [String: String]? = nil, data: Data? = nil) async throws -> Data {
        let payload = try data ?? body.map { try JSONEncoder().encode($0) }
        var t = try await token()
        var (d, code) = try await raw(method, path, query, headers: headers, token: t, data: payload)
        if code == 401 { // the token ended early, for example because the phone's clock is off
            t = try await token(renew: t)
            (d, code) = try await raw(method, path, query, headers: headers, token: t, data: payload)
        }
        switch code {
        case 200..<300: return d
        case 401: throw APIError.unreachable
        case 408, 425, 429, 500...: throw APIError.unreachable
        default: throw APIError.rejected(message(d))
        }
    }

    private func raw(_ method: String, _ path: String, _ query: [(String, String)] = [], headers: [String: String] = [:],
                     token: String? = nil, body: [String: String]? = nil, data: Data? = nil) async throws -> (Data, Int) {
        var u = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { u.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var r = URLRequest(url: u.url!)
        r.httpMethod = method
        r.setValue(key, forHTTPHeaderField: "apikey")
        r.setValue("Bearer \(token ?? key)", forHTTPHeaderField: "Authorization")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let payload = try data ?? body.map({ try JSONEncoder().encode($0) }) {
            r.httpBody = payload
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (d, response) = try await http.data(for: r)
            guard let h = response as? HTTPURLResponse else { throw APIError.unreachable }
            return (d, h.statusCode)
        } catch { throw APIError.unreachable }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ d: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: d) } catch { throw APIError.unreachable }
    }

    private func message(_ d: Data) -> String {
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        return (j?["msg"] ?? j?["message"] ?? j?["error_description"]) as? String ?? "The database refused this."
    }
}
