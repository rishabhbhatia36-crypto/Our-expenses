import SwiftUI

/// The website's Midnight look.
enum Theme {
    static let bg = Color(hex: 0x121118)
    static let paper = Color(hex: 0x1c1a24)
    static let card = Color(hex: 0x292632)
    static let tile = Color(hex: 0x26232f)
    static let line = Color(hex: 0x322e3c)
    static let ink = Color(hex: 0xf1eff5)
    static let mute = Color(hex: 0xaaa5b5)
    static let icon = Color(hex: 0xd3cedd)
    static let rose = Color(hex: 0xe2b4b6)
    static let onRose = Color(hex: 0x2a1417)
    static let over = Color(hex: 0xff5c4d)
    static let a = Color(hex: 0xcc7f86)
    static let b = Color(hex: 0x7f8fd6)

    static func color(_ p: Person) -> Color { p == .a ? a : b }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Weight: String { case light = "Figtree-Light", regular = "Figtree-Regular", medium = "Figtree-Medium" }

extension Font {
    /// Figtree, which grows with the phone's text size setting.
    static func fig(_ size: CGFloat, _ w: Weight = .regular, relativeTo style: TextStyle = .body) -> Font {
        .custom(w.rawValue, size: size, relativeTo: style)
    }
}

/// The two halves of a coin.
struct Logo: View {
    struct Half: Shape {
        var left: Bool
        func path(in r: CGRect) -> Path {
            // the website's drawing area: x 105...407, y 88...424
            let k = min(r.width / 302, r.height / 336)
            let dx = r.midX - 151 * k, dy = r.midY - 168 * k
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + (x - 105) * k, y: dy + (y - 88) * k) }
            var p = Path()
            p.addArc(center: left ? pt(249, 232) : pt(263, 280), radius: 144 * k, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: left)
            p.closeSubpath()
            return p
        }
    }

    var body: some View {
        ZStack {
            Half(left: true).fill(Theme.rose)
            Half(left: false).fill(Theme.ink)
        }
        .aspectRatio(302.0 / 336, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct CategoryIcon: View {
    var cat: String
    var size: CGFloat = 48
    var on = false

    static func name(_ cat: String) -> String {
        CategoryRules.all.first { cat.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }?.icon ?? "cat-tag"
    }

    var body: some View {
        Image(Self.name(cat))
            .resizable()
            .frame(width: size * 0.46, height: size * 0.46)
            .foregroundStyle(on ? Theme.onRose : Theme.icon)
            .frame(width: size, height: size)
            .background(on ? Theme.rose : Theme.tile, in: RoundedRectangle(cornerRadius: size * 0.35, style: .continuous))
            .accessibilityHidden(true)
    }
}

enum DeepLink {
    static let month = URL(string: "ourexpenses://month")!
    static let add = URL(string: "ourexpenses://add")!
    static func add(_ cat: String) -> URL {
        var c = URLComponents(string: "ourexpenses://add")!
        c.queryItems = [URLQueryItem(name: "cat", value: cat)]
        return c.url!
    }
}
