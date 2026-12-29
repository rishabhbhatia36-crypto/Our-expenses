import SwiftUI

struct Panel<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title { Text(title).font(.fig(18, .light, relativeTo: .headline)).accessibilityAddTraits(.isHeader) }
            content
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color(hex: 0x2b2834)))
    }
}

struct MainButton: ButtonStyle {
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.fig(17, .medium)).frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(on ? Theme.onRose : Theme.mute)
            .background(on ? Theme.rose : Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .scaleEffect(c.isPressed ? 0.96 : 1).animation(.snappy(duration: 0.2), value: c.isPressed)
    }
}

struct QuietButton: ButtonStyle {
    var color = Theme.rose
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.fig(15, .medium)).padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(color)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(on ? (c.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// The look of every box you can type or pick in.
struct Box: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.fig(16)).padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line, lineWidth: 1.5))
    }
}
extension View { func box() -> some View { modifier(Box()) } }

/// A drop-down list styled like the website's.
struct Choice<Value: Hashable>: View {
    var label: String
    @Binding var value: Value
    var options: [(Value, String)]

    var body: some View {
        Menu {
            Picker(label, selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
        } label: {
            HStack {
                Text(options.first { $0.0 == value }?.1 ?? "").lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.mute)
            }
            .foregroundStyle(Theme.ink).box()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(options.first { $0.0 == value }?.1 ?? "").accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(label)
    }
}

/// A day picker that reads and writes "YYYY-MM-DD".
struct DayField: View {
    var label: String
    @Binding var day: String
    var body: some View {
        HStack {
            DatePicker(label, selection: Binding(get: { Day.date(day) ?? Date() }, set: { day = Day.key($0) }), displayedComponents: .date)
                .labelsHidden().environment(\.calendar, Day.calendar)
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier(label)
    }
}

struct Labelled<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.fig(14)).foregroundStyle(Theme.mute)
            content
        }
    }
}

/// Who paid, and how it is split when it is shared.
struct WhoseFields: View {
    @Environment(Store.self) private var store
    @Binding var who: Whose
    @Binding var myPercent: Int

    static func options(_ s: Stats) -> [(Whose, String)] {
        Person.allCases.map { (Whose($0), $0 == s.me ? "My expense" : s.settings.name($0) + "'s expense") } + [(.ab, "Both of us (split)")]
    }

    var body: some View {
        Choice(label: "Whose expense", value: $who, options: Self.options(store.stats))
        if who == .ab {
            Choice(label: "Your share", value: $myPercent, options: Set([80, 70, 60, 50, 40, 30, 20, myPercent]).sorted(by: >)
                .map { ($0, "\($0)% you · \(100 - $0)% \(store.stats.settings.name(store.stats.me.other))") })
        }
    }
}

/// A text box that saves when you leave it, and follows changes from the other phone while you aren't typing in it.
struct CommitField: View {
    var label: String, placeholder = ""
    var value: String
    var number = false
    var alignment = TextAlignment.leading
    var save: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var scene

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(number ? .decimalPad : .default).multilineTextAlignment(alignment)
            .focused($focused).submitLabel(.done).box()
            .accessibilityLabel(label).accessibilityIdentifier(label)
            .onAppear { text = value }
            .onChange(of: value) { if !focused { text = value } }
            .onChange(of: focused) { if !focused { commit() } }
            .onChange(of: scene) { if scene != .active { commit() } }
            .onDisappear(perform: commit)
    }

    private func commit() {
        if text != value { save(text) }
        if !focused { text = value }
    }
}

struct DoneBar: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                .font(.fig(16, .medium))
        }
    }
}

struct ExpenseRow: View {
    @Environment(Store.self) private var store
    var expense: Expense
    var detail: String
    var amount: Double
    var showMine = false
    var title: String?

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(cat: expense.cat, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? expense.cat).font(.fig(16, .medium))
                Text(detail).font(.fig(14)).foregroundStyle(Theme.mute)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(store.stats.money(amount)).font(.fig(16, .medium)).monospacedDigit()
                if showMine, expense.who == .ab {
                    Text("you \(store.stats.money(expense.share(store.stats.me)))").font(.fig(14)).foregroundStyle(Theme.mute)
                }
            }
            .lineLimit(1).fixedSize()
        }
        .padding(.vertical, 8).contentShape(Rectangle())
    }
}

struct Legend: View {
    var items: [(Color, String)]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { rows }
            VStack(alignment: .leading, spacing: 4) { rows }
        }
        .font(.fig(14))
    }
    private var rows: some View {
        ForEach(items, id: \.1) { c, t in HStack(spacing: 7) { Circle().fill(c).frame(width: 10, height: 10); Text(t) } }
    }
}

struct Bar: View {
    var fill: Double, color: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.card)
                if fill > 0 { Capsule().fill(color).frame(width: max(6, g.size.width * min(1, fill))) }
            }
        }
        .frame(height: 6).accessibilityHidden(true)
    }
}
