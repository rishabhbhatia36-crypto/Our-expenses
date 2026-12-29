import Foundation

/// "a" is the earner and "b" is the partner, as in the database.
enum Person: String, Codable, CaseIterable, Sendable {
    case a, b
    var other: Person { self == .a ? .b : .a }
}

/// Whose expense it is: one person's, or shared by both.
enum Whose: String, Codable, CaseIterable, Sendable {
    case a, b, ab
    init(_ p: Person) { self = p == .a ? .a : .b }
    var person: Person? { Person(rawValue: rawValue) }
}

struct Expense: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var amt: Double
    var cat: String
    var date: String
    var note: String
    var who: Whose
    /// Person a's fraction of a shared expense. Only set when `who` is `.ab`.
    var sa: Double?
    var by: String
    /// When it was logged, in milliseconds.
    var at: Int64

    enum CodingKeys: String, CodingKey { case id, amt, cat, date, note, who, sa, by = "by_email", at }

    init(id: String = Expense.newID(), amt: Double, cat: String, date: String, note: String = "", who: Whose, sa: Double? = nil,
         by: String = "", at: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        self.id = id; self.amt = amt; self.cat = cat; self.date = date; self.note = note
        self.who = who; self.sa = who == .ab ? (sa ?? 0.5) : nil; self.by = by; self.at = at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let who = try c.decode(Whose.self, forKey: .who)
        self.init(id: try c.decode(String.self, forKey: .id),
                  amt: try c.decode(Double.self, forKey: .amt),
                  cat: try c.decode(String.self, forKey: .cat),
                  date: String(try c.decode(String.self, forKey: .date).prefix(10)),
                  note: try c.decodeIfPresent(String.self, forKey: .note) ?? "",
                  who: who,
                  sa: try c.decodeIfPresent(Double.self, forKey: .sa),
                  by: try c.decodeIfPresent(String.self, forKey: .by) ?? "",
                  at: try c.decodeIfPresent(Int64.self, forKey: .at) ?? 0)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(amt, forKey: .amt)
        try c.encode(cat, forKey: .cat)
        try c.encode(date, forKey: .date)
        try c.encode(note, forKey: .note)
        try c.encode(who, forKey: .who)
        try c.encode(sa, forKey: .sa) // null has to be sent, or switching from shared to one person would keep the old split
        try c.encode(by, forKey: .by)
        try c.encode(at, forKey: .at)
    }

    static func newID() -> String {
        let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        return String(Int64(Date().timeIntervalSince1970 * 1000), radix: 36) + String((0..<6).map { _ in chars.randomElement()! })
    }

    var month: String { Day.month(date) }

    /// The part of this expense that counts toward one person.
    func share(_ p: Person) -> Double {
        switch who {
        case .ab: return amt * (p == .a ? fractionA : 1 - fractionA)
        default: return who.person == p ? amt : 0
        }
    }

    private var fractionA: Double {
        guard let sa, (0...1).contains(sa) else { return 0.5 }
        return sa
    }

    func percent(_ p: Person) -> Int { Int(((p == .a ? fractionA : 1 - fractionA) * 100).rounded()) }

    /// Turns "my percent" into the stored fraction, which is always person a's.
    static func fractionA(myPercent: Int, me: Person) -> Double {
        Double(me == .a ? myPercent : 100 - myPercent) / 100
    }

    /// Newest first.
    static func newestFirst(_ x: Expense, _ y: Expense) -> Bool {
        x.date != y.date ? x.date > y.date : (x.at != y.at ? x.at > y.at : x.id > y.id)
    }
}

/// The settings both people share. They live in one JSON document.
struct Settings: Equatable, Sendable {
    static let defaultCategories = ["Groceries", "Eating out", "Drinking out", "Layover", "Shopping", "Clothes", "Subscriptions", "Telecom",
                                    "Health & wellbeing", "Transport", "Travel", "Gifts", "Baby", "Charlie", "Other bills"]
    static let currencies = ["AED", "USD", "EUR", "GBP", "INR", "SAR", "QAR", "OMR", "KWD", "BHD", "PKR", "CAD", "AUD"]

    var currency = "AED"
    var cats = Settings.defaultCategories
    var budgets: [Person: [String: Double]] = [.a: [:], .b: [:]]
    var allowance: [Person: Double] = [:]
    var income: Double = 0
    var names: [Person: String] = [.a: "Rishabh", .b: "Wife"]

    init() {}

    init(json: [String: Any]) {
        if let s = json["currency"] as? String, s.count == 3 { currency = s }
        if let list = json["cats"] as? [Any] {
            var seen = Set<String>()
            let names = list.compactMap { $0 as? String }.filter { !$0.isEmpty && seen.insert($0).inserted }
            if !names.isEmpty { cats = names }
        }
        let bud = json["bud"] as? [String: Any] ?? [:], allow = json["allow"] as? [String: Any] ?? [:], n = json["names"] as? [String: Any] ?? [:]
        for p in Person.allCases {
            budgets[p] = (bud[p.rawValue] as? [String: Any] ?? [:]).compactMapValues(Settings.positive)
            allowance[p] = Settings.positive(allow[p.rawValue] as Any)
            if let s = n[p.rawValue] as? String, !s.isEmpty { names[p] = s }
        }
        income = Settings.positive(json["income"] as Any) ?? 0
    }

    private static func positive(_ v: Any) -> Double? {
        let d = (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) ?? 0
        return d > 0 && d.isFinite ? d : nil
    }

    /// Writes these settings over `raw`, leaving anything this app doesn't know about untouched.
    func merged(into raw: [String: Any]) -> [String: Any] {
        var out = raw
        out["currency"] = currency
        out["cats"] = cats
        out["income"] = income
        out["names"] = Dictionary(uniqueKeysWithValues: names.map { ($0.key.rawValue, $0.value) })
        out["allow"] = Dictionary(uniqueKeysWithValues: allowance.map { ($0.key.rawValue, $0.value) })
        out["bud"] = Dictionary(uniqueKeysWithValues: Person.allCases.map { ($0.rawValue, budgets[$0] ?? [:]) })
        return out
    }

    func name(_ p: Person) -> String { names[p] ?? (p == .a ? "Me" : "Wife") }
    func budget(_ p: Person, _ cat: String) -> Double { budgets[p]?[cat] ?? 0 }
    func budgetTotal(_ p: Person) -> Double { cats.reduce(0) { $0 + budget(p, $1) } }
}

/// One change to the settings. It is applied to the newest copy on the server,
/// so a change made on one phone doesn't undo a change made on the other.
enum SettingsChange: Sendable {
    case currency(String)
    case name(Person, String)
    case income(Double)
    case allowance(Person, Double)
    case budget(Person, String, Double)
    case addCategory(String)
    case removeCategory(String)
    case moveUp(String)

    func apply(to s: inout Settings) {
        switch self {
        case .currency(let c): s.currency = c
        case .name(let p, let n): s.names[p] = n
        case .income(let v): s.income = v
        case .allowance(let p, let v): s.allowance[p] = v > 0 ? v : nil
        case .budget(let p, let c, let v): s.budgets[p, default: [:]][c] = v > 0 ? v : nil
        case .addCategory(let c): if !s.cats.contains(c) { s.cats.append(c) }
        case .removeCategory(let c):
            guard s.cats.count > 1 else { return }
            s.cats.removeAll { $0 == c }
            for p in Person.allCases { s.budgets[p]?[c] = nil }
        case .moveUp(let c):
            guard let i = s.cats.firstIndex(of: c), i > 0 else { return }
            s.cats.swapAt(i, i - 1)
        }
    }
}
