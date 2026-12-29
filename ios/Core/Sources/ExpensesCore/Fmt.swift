import Foundation

enum Fmt {
    /// Tests pin this; the app follows the phone.
    nonisolated(unsafe) static var locale: Locale = .current

    static func cents(_ n: Double) -> Double { (n * 100).rounded() / 100 }

    /// "AED 3,074" for whole amounts and "AED 12.50" for the rest.
    static func money(_ n: Double, _ currency: String) -> String {
        let v = cents(n), whole = v == v.rounded()
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = locale
        f.currencyCode = currency
        f.minimumFractionDigits = whole ? 0 : 2
        f.maximumFractionDigits = whole ? 0 : 2
        return f.string(from: NSNumber(value: v == 0 ? 0 : v)) ?? "\(currency) \(v)"
    }

    /// Short number for charts: 950, 1.2K, 35K, 1.5M
    static func short(_ n: Double) -> String {
        func trim(_ v: Double) -> String {
            let r = (v * 10).rounded() / 10
            return r == r.rounded() ? String(Int(r)) : String(r)
        }
        if n >= 999_950 { return trim(n / 1_000_000) + "M" }
        if n >= 1000 { return trim(n / 1000) + "K" }
        return trim(n)
    }

    /// The largest amount the app accepts. The database column holds ten digits before the point.
    static let maxAmount = 999_999_999.99

    /// Reads what someone typed, whichever decimal separator and digits their phone uses.
    /// Returns nil for anything that is not a positive amount.
    static func parseAmount(_ raw: String) -> Double? {
        let decimal = locale.decimalSeparator ?? "."
        let grouping = locale.groupingSeparator ?? ","
        var s = raw.filter { !$0.isWhitespace }
        if grouping != decimal { s = s.replacingOccurrences(of: grouping, with: "") }
        s = s.replacingOccurrences(of: decimal, with: ".")
        var out = ""
        for ch in s {
            if ch == "." { out.append(ch) }
            else if let d = ch.wholeNumberValue, (0...9).contains(d) { out.append(String(d)) }
            else { return nil }
        }
        guard out.filter({ $0 == "." }).count <= 1, let v = Double(out), v.isFinite else { return nil }
        let r = cents(v)
        return r > 0 && r <= maxAmount ? r : nil
    }

    /// An amount as it should appear inside a text field, ready to edit.
    static func editable(_ n: Double) -> String {
        guard n > 0 else { return "" }
        let v = cents(n)
        let s = v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.2f", v)
        return s.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }
}
