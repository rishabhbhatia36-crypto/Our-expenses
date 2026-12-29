import SwiftUI

struct BudgetsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        let s = store.stats
        NavigationStack {
            Page {
                TitleBlock(title: "Monthly budgets, per person",
                           lead: "Give each of you a monthly allowance and, if you like, limits per category. Leave blank for no limit. Bars on the Overview turn red when someone goes over.")
                ForEach([s.me, s.me.other], id: \.self) { p in person(p, s) }
            }
            .toolbar { DoneBar() }.toolbar(.hidden, for: .navigationBar)
        }
    }

    private func person(_ p: Person, _ s: Stats) -> some View {
        let spent = s.total(s.all(in: s.thisMonth), p), limits = s.settings.budgetTotal(p), name = s.settings.name(p)
        return Panel(title: p == s.me ? "You (\(name))" : name) {
            Text("\(s.money(spent)) spent this month" + (limits > 0 ? " · category limits add up to \(s.money(limits))" : "")).font(.fig(14)).foregroundStyle(Theme.mute)
            HStack {
                Text("Monthly allowance").font(.fig(16, .medium))
                Spacer(minLength: 12)
                field("Monthly allowance for \(name)", s.settings.allowance[p] ?? 0) { .allowance(p, $0) }
            }
            .padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            ForEach(s.settings.cats, id: \.self) { c in
                HStack(spacing: 12) {
                    CategoryIcon(cat: c, size: 42)
                    Text(c)
                    Spacer(minLength: 8)
                    field("\(c) budget for \(name)", s.settings.budget(p, c)) { .budget(p, c, $0) }
                }
            }
        }
    }

    private func field(_ label: String, _ v: Double, _ change: @escaping (Double) -> SettingsChange) -> some View {
        CommitField(label: label, placeholder: "No limit", value: Fmt.editable(v), number: true, alignment: .trailing) { t in
            let blank = t.trimmingCharacters(in: .whitespaces).isEmpty
            guard let n = blank ? 0 : (Fmt.parseAmount(t) ?? (Double(t) == 0 ? 0 : nil)) else { return store.show("Enter an amount, or leave it blank") }
            if n != v { store.change(change(n), done: "Budget saved") }
        }
        .frame(width: 118)
    }
}
