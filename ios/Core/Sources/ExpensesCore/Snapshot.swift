import Foundation

/// The few figures the widgets need. The app leaves them in a folder that both can read.
struct Snapshot: Codable, Equatable {
    struct Total: Codable, Equatable { var name: String, spent: Double, limit: Double }
    var month: String
    var currency: String
    var both: Total
    var me: Total
    var partner: Total
    var favourites: [String]

    init(_ s: Stats) {
        func total(_ v: Person?) -> Total {
            var x = s
            x.view = v
            return Total(name: x.viewName, spent: x.monthTotal, limit: x.limit)
        }
        month = s.thisMonth
        currency = s.settings.currency
        both = total(nil)
        me = total(s.me)
        partner = total(s.me.other)
        favourites = s.favourites(4)
    }

    /// The same budgets with nothing spent, for when a new month starts before the app is opened again.
    func rolled(to month: String) -> Snapshot {
        guard month != self.month else { return self }
        var x = self
        x.month = month
        x.both.spent = 0; x.me.spent = 0; x.partner.spent = 0
        return x
    }

    static let group = "group.com.rishabhbhatia36.ourexpenses"

    private static var url: URL? {
        #if os(Linux)
        return nil
        #else
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("snapshot.json")
        #endif
    }

    static func load() -> Snapshot? {
        guard let url, let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: d)
    }

    /// Returns true when the widgets need to redraw.
    @discardableResult static func save(_ s: Snapshot?) -> Bool {
        guard let url, load() != s else { return false }
        guard let s else { try? FileManager.default.removeItem(at: url); return true }
        guard let d = try? JSONEncoder().encode(s) else { return false }
        return (try? d.write(to: url, options: .atomic)) != nil
    }
}
