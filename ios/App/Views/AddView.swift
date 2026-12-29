import SwiftUI

/// Amount, category, save.
struct AddView: View {
    @Environment(Store.self) private var store
    @State private var amount = ""
    @State private var cat = ""
    @State private var day: String? // nil means today, even if the app stays open past midnight
    @State private var who: Whose?
    @State private var myPercent = 50
    @State private var note = ""
    @State private var justSaved = false
    @FocusState private var typing: Field?
    private enum Field { case amount, note }

    private var parsed: Double? { Fmt.parseAmount(amount) }
    private var whose: Whose { who ?? Whose(store.view ?? store.stats.me) }

    var body: some View {
        let s = store.stats
        NavigationStack {
            Page {
                Header()
                Panel {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(s.settings.currency).font(.fig(17)).foregroundStyle(Theme.mute)
                        TextField("0", text: $amount, prompt: Text("0").foregroundStyle(Theme.mute))
                            .font(.fig(46, .light, relativeTo: .largeTitle)).keyboardType(.decimalPad).focused($typing, equals: .amount)
                            .minimumScaleFactor(0.5).accessibilityLabel("Amount").accessibilityIdentifier("amount")
                    }
                    .overlay(alignment: .bottom) { Rectangle().fill(typing == .amount ? Theme.rose : Theme.ink).frame(height: 1).offset(y: 4) }
                    .contentShape(Rectangle()).onTapGesture { typing = .amount }

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 4, alignment: .top)], spacing: 12) {
                        ForEach(s.settings.cats, id: \.self) { c in chip(c) }
                    }
                    .padding(.horizontal, -6).padding(.top, 4)

                    HStack(spacing: 12) {
                        DayField(label: "Date", day: Binding(get: { day ?? s.today }, set: { day = $0 == s.today ? nil : $0 })).fixedSize()
                        Choice(label: "Whose expense", value: Binding(get: { whose }, set: { who = $0 }), options: WhoseFields.options(s))
                    }
                    if whose == .ab { splitChoice(s) }
                    TextField("Note (optional)", text: $note, prompt: Text("Note (optional)").foregroundStyle(Theme.mute))
                        .focused($typing, equals: .note).submitLabel(.done).box().accessibilityLabel("Note").accessibilityIdentifier("note")
                }
                Panel(title: "This month") { MonthPanel() }
                Panel(title: "Latest") {
                    if s.latest.isEmpty { Text("Your latest expenses will show here.").foregroundStyle(Theme.mute) }
                    VStack(spacing: 0) {
                        ForEach(s.latest) { e in ExpenseRow(expense: e, detail: "\(Day.short(e.date)) · \(s.whoseText(e))", amount: s.amount(e)) }
                    }
                }
                Panel(title: "Recurring") { RecurringList() }
            }
            .refreshable { await store.refresh() }
            .safeAreaInset(edge: .bottom) {
                Button(action: save) {
                    if justSaved { Label("Saved", systemImage: "checkmark") } else { Text("Save expense") }
                }
                .buttonStyle(MainButton()).disabled((parsed == nil || cat.isEmpty) && !justSaved)
                .padding(.horizontal, 16).padding(.vertical, 8).background(Theme.bg.opacity(0.94))
                .accessibilityIdentifier("save")
            }
            .toolbar { DoneBar() }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onChange(of: store.picked, initial: true) { _, p in
            guard let p else { return }
            if s.settings.cats.contains(p) { cat = p }
            store.picked = nil
            Task { // the screen has to be up before the keyboard can open
                try? await Task.sleep(for: .milliseconds(350))
                typing = .amount
            }
        }
        .onChange(of: store.view) { who = nil }
        .onChange(of: s.settings.cats) { _, c in if !c.contains(cat) { cat = "" } }
    }

    private func splitChoice(_ s: Stats) -> some View {
        Choice(label: "Your share", value: $myPercent,
               options: [80, 70, 60, 50, 40, 30, 20].map { ($0, "\($0)% you · \(100 - $0)% \(s.settings.name(s.me.other))") })
    }

    private func chip(_ c: String) -> some View {
        Button {
            cat = c
            typing = parsed == nil ? .amount : nil
        } label: {
            VStack(spacing: 6) {
                CategoryIcon(cat: c, size: 48, on: cat == c).scaleEffect(cat == c ? 1.06 : 1).animation(.snappy, value: cat)
                Text(c).font(.fig(13, cat == c ? .medium : .regular)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(c).accessibilityAddTraits(cat == c ? .isSelected : []).accessibilityIdentifier("cat-\(c)")
        .sensoryFeedback(.selection, trigger: cat == c)
    }

    private func save() {
        guard let amt = parsed, !cat.isEmpty else { return }
        let me = store.stats.me
        store.add(Expense(amt: amt, cat: cat, date: day ?? Day.today(), note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)),
                          who: whose, sa: whose == .ab ? Expense.fractionA(myPercent: myPercent, me: me) : nil, by: store.email))
        amount = ""; cat = ""; day = nil; who = nil; myPercent = 50; note = ""; typing = nil
        justSaved = true
        Task { try? await Task.sleep(for: .seconds(1.4)); justSaved = false }
    }
}

struct MonthPanel: View {
    @Environment(Store.self) private var store
    var body: some View {
        let s = store.stats, all = s.all(in: s.thisMonth), parts = Person.allCases.map { ($0, s.total(all, $0)) }, sum = parts.reduce(0) { $0 + $1.1 }
        GeometryReader { g in
            HStack(spacing: 2) {
                if sum > 0 {
                    ForEach(parts.filter { $0.1 > 0 }, id: \.0) { p, v in
                        Theme.color(p).opacity(s.view == nil || s.view == p ? 1 : 0.35).frame(width: max(2, (g.size.width - 2) * v / sum))
                    }
                }
                Spacer(minLength: 0)
            }
            .background(Theme.card)
        }
        .frame(height: 8).clipShape(Capsule()).accessibilityHidden(true)
        Legend(items: parts.map { p, v in
            let a = s.settings.allowance[p] ?? 0
            return (Theme.color(p), "\(s.label(p)) \(s.money(v))" + (a > 0 ? " of \(s.money(a))" : ""))
        })
        Text(s.monthSummary).font(.fig(15)).foregroundStyle(Theme.mute)
        if let i = s.incomeSummary { Text(i).font(.fig(15)).foregroundStyle(Theme.mute) }
    }
}
