import SwiftUI

/// Kept at the bottom of the Add screen with its own form, so nobody saves a normal expense as a recurring one by mistake.
struct RecurringList: View {
    @Environment(Store.self) private var store
    @State private var editing: Recurring?
    @State private var adding = false

    var body: some View {
        let s = store.stats
        if store.rules.isEmpty {
            Text("Rent, subscriptions and other regular costs. They get added by themselves on their date.").font(.fig(14)).foregroundStyle(Theme.mute)
        }
        VStack(spacing: 0) {
            ForEach(store.rules) { r in
                Button { editing = r } label: { ExpenseRow(expense: r.expense, detail: s.ruleText(r), amount: r.amt, title: r.title) }
                    .buttonStyle(.plain).accessibilityIdentifier("rule-\(r.id)")
            }
        }
        Button("Add recurring expense") { adding = true }.buttonStyle(QuietButton()).accessibilityIdentifier("addRecurring")
            .sheet(isPresented: $adding) { RecurringSheet(original: nil).environment(store) }
            .sheet(item: $editing) { RecurringSheet(original: $0).environment(store) }
    }
}

struct RecurringSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let original: Recurring?
    @State private var id = Expense.newID() // stays the same if saving has to be tried again
    @State private var amount = ""
    @State private var cat = ""
    @State private var day = Day.today()
    @State private var rhythm = Repeat(unit: .month, every: 1)
    @State private var who = Whose.a
    @State private var myPercent = 50
    @State private var note = ""
    @State private var busy = false
    @State private var asking = false
    @State private var problem: String?

    private var moved: Bool { original.map { $0.next != day || $0.rhythm != rhythm } ?? true }

    var body: some View {
        let s = store.stats, plan = rhythm.plan(from: day, today: s.today)
        let cats = s.settings.cats + (cat.isEmpty || s.settings.cats.contains(cat) ? [] : [cat])
        NavigationStack {
            Page {
                Labelled("Amount (\(s.settings.currency))") {
                    TextField("0", text: $amount).keyboardType(.decimalPad).box().accessibilityLabel("Amount").accessibilityIdentifier("ruleAmount")
                }
                Labelled("Category") { Choice(label: "Rule category", value: $cat, options: (cat.isEmpty ? [("", "Choose a category")] : []) + cats.map { ($0, $0) }) }
                Labelled(original == nil ? "First date" : "Next date") { DayField(label: "Rule date", day: $day) }
                Labelled("Repeats") {
                    Choice(label: "Repeats", value: $rhythm, options: (Repeat.choices + (Repeat.choices.contains(rhythm) ? [] : [rhythm])).map { ($0, $0.text) })
                }
                Text((moved ? plan.text : "") + (moved && original != nil ? " " : "") + (original == nil ? "" : "Expenses already added stay as they are."))
                    .font(.fig(14)).foregroundStyle(moved && !plan.ok ? Theme.over : Theme.mute).fixedSize(horizontal: false, vertical: true)
                Labelled("Whose expense") { WhoseFields(who: $who, myPercent: $myPercent) }
                Labelled("Note") { TextField("", text: $note).submitLabel(.done).box().accessibilityLabel("Note").accessibilityIdentifier("ruleNote") }
                if let problem { Text(problem).font(.fig(14)).foregroundStyle(Theme.over).fixedSize(horizontal: false, vertical: true) }
                if let original {
                    Button("Stop repeating") { asking = true }.buttonStyle(QuietButton(color: Theme.over)).disabled(busy)
                        .confirmationDialog("Stop repeating \(original.title)?", isPresented: $asking, titleVisibility: .visible) {
                            Button("Stop", role: .destructive) { run { await store.stop(original) } }
                        } message: { Text("Expenses already added stay.") }
                }
            }
            .navigationTitle(original == nil ? "Add recurring expense" : "Edit recurring expense").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(busy || cat.isEmpty || Fmt.parseAmount(amount) == nil || (moved && !plan.ok)).accessibilityIdentifier("ruleSave")
                }
                DoneBar()
            }
        }
        .interactiveDismissDisabled(busy)
        .presentationBackground(Theme.bg).foregroundStyle(Theme.ink).font(.fig(16)).preferredColorScheme(.dark)
        .onAppear {
            who = Whose(store.view ?? s.me)
            guard let r = original else { return }
            id = r.id; amount = Fmt.editable(r.amt); cat = r.cat; day = r.next; rhythm = r.rhythm; who = r.who; note = r.note
            myPercent = r.who == .ab ? r.expense.percent(s.me) : 50
        }
    }

    private func save() {
        guard let amt = Fmt.parseAmount(amount) else { return }
        let r = Recurring(id: id, amt: amt, cat: cat, note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)), who: who,
                          sa: who == .ab ? Expense.fractionA(myPercent: myPercent, me: store.stats.me) : nil,
                          start: day, unit: rhythm.unit, every: rhythm.every, next: day, by: original == nil ? store.email : original?.by)
        run { await store.save(r, replacing: original) }
    }

    private func run(_ work: @escaping () async -> String?) {
        busy = true
        problem = nil
        Task {
            problem = await work()
            busy = false
            if problem == nil { dismiss() }
        }
    }
}
