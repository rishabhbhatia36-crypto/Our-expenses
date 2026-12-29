import SwiftUI

struct HistoryView: View {
    @Environment(Store.self) private var store
    @State private var filter = Stats.Filter()
    @State private var editing: Expense?

    var body: some View {
        let s = store.stats, list = s.history(filter)
        let days = Dictionary(grouping: list, by: \.date).sorted { $0.key > $1.key }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    TitleBlock(title: "Every expense", lead: "Tap any expense to change or delete it.").padding(.bottom, 6)
                    Waiting()
                    TextField("Search", text: $filter.text, prompt: Text("Search notes or categories").foregroundStyle(Theme.mute))
                        .autocorrectionDisabled().submitLabel(.done).box().accessibilityIdentifier("search")
                    HStack {
                        Choice(label: "Category filter", value: $filter.cat, options: [(nil, "All categories")] + s.allCategories.map { ($0, $0) })
                        Choice(label: "Person filter", value: $filter.who, options: [(nil, "Everyone")] + Person.allCases.map { (Whose($0), s.label($0)) } + [(.ab, "Shared only")])
                    }
                    Choice(label: "Month filter", value: $filter.month, options: [(nil, "All months")] + s.months.map { ($0, Day.monthLong($0)) })
                    if !list.isEmpty { Text(s.historySummary(list, filter.who)).foregroundStyle(Theme.mute).accessibilityIdentifier("historySummary") }
                }
                if list.isEmpty {
                    VStack(spacing: 12) {
                        Text(s.expenses.isEmpty ? "No expenses yet. Tap Add to log the first one." : "No expenses match these filters.").foregroundStyle(Theme.mute).multilineTextAlignment(.center)
                        if !filter.isEmpty { Button("Clear filters") { filter = .init() }.buttonStyle(QuietButton()) }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                ForEach(days, id: \.key) { day, items in
                    HStack {
                        Text(Day.heading(day, today: s.today))
                        Spacer()
                        Text(s.money(s.filteredTotal(items, filter.who)))
                    }
                    .font(.fig(14)).foregroundStyle(Theme.mute).padding(.horizontal, 4).padding(.top, 20).padding(.bottom, 6)
                    VStack(spacing: 0) {
                        ForEach(items) { e in
                            Button { editing = e } label: {
                                ExpenseRow(expense: e, detail: (e.note.isEmpty ? "" : e.note + " · ") + (e.isRecurring ? "Recurring · " : "") + s.whoseText(e) + (store.engine.isWaiting(e.id) ? " · not sent yet" : ""),
                                           amount: e.amt, showMine: true)
                                    .padding(.horizontal, 14).padding(.vertical, 3)
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("expense-\(e.cat)")
                            if e.id != items.last?.id { Divider().overlay(Theme.line) }
                        }
                    }
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
        }
        .background(Theme.bg)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.refresh() }
        .onChange(of: store.view, initial: true) { _, v in filter.who = v.map(Whose.init) }
        .sheet(item: $editing) { EditSheet(original: $0).environment(store) }
    }
}

struct EditSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let original: Expense
    @State private var amount = ""
    @State private var cat = ""
    @State private var day = ""
    @State private var who = Whose.a
    @State private var myPercent = 50
    @State private var note = ""
    @State private var asking = false

    var body: some View {
        let s = store.stats
        NavigationStack {
            Page {
                Labelled("Amount (\(s.settings.currency))") {
                    TextField("0", text: $amount).keyboardType(.decimalPad).box().accessibilityLabel("Amount").accessibilityIdentifier("editAmount")
                }
                Labelled("Category") {
                    Choice(label: "Category", value: $cat, options: (s.settings.cats + (s.settings.cats.contains(original.cat) ? [] : [original.cat])).map { ($0, $0) })
                }
                Labelled("Date") { DayField(label: "Edit date", day: $day) }
                Labelled("Whose expense") { WhoseFields(who: $who, myPercent: $myPercent) }
                Labelled("Note") { TextField("", text: $note).submitLabel(.done).box().accessibilityLabel("Note").accessibilityIdentifier("editNote") }
                Button("Delete expense", role: .destructive) { asking = true }.buttonStyle(QuietButton(color: Theme.over)).padding(.top, 8)
                    .confirmationDialog("Delete this expense?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { dismiss(); store.delete(original) }
                    }
            }
            .navigationTitle("Edit expense").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(Fmt.parseAmount(amount) == nil).accessibilityIdentifier("editSave") }
                DoneBar()
            }
        }
        .presentationBackground(Theme.bg).foregroundStyle(Theme.ink).font(.fig(16)).preferredColorScheme(.dark)
        .onAppear {
            amount = Fmt.editable(original.amt)
            cat = original.cat; day = original.date; who = original.who; note = original.note
            myPercent = original.who == .ab ? original.percent(s.me) : 50
        }
    }

    private func save() {
        guard let amt = Fmt.parseAmount(amount) else { return }
        var e = original
        e.amt = amt; e.cat = cat; e.date = day; e.who = who
        e.note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        e.sa = who == .ab ? Expense.fractionA(myPercent: myPercent, me: store.stats.me) : nil
        dismiss()
        if e != original { store.update(e) }
    }
}

struct ExportSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var from = ""
    @State private var to = ""
    @State private var who: Person?
    @State private var file: URL?

    var body: some View {
        let s = store.stats, rows = from <= to ? s.exportRows(from: from, to: to, who: who) : []
        NavigationStack {
            Page {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                    ForEach(s.exportRanges) { r in
                        let on = r.from == from && r.to == to
                        Button { from = r.from; to = r.to } label: {
                            Text(r.name).font(.fig(14)).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(on ? Theme.onRose : Theme.rose)
                                .background(on ? Theme.rose : Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                HStack {
                    Labelled("From") { DayField(label: "From", day: $from) }
                    Labelled("To") { DayField(label: "To", day: $to) }
                }
                Labelled("Whose expenses") {
                    Choice(label: "Whose expenses", value: $who, options: [(nil, "Both of you")] + Person.allCases.map {
                        ($0, "\(s.label($0)), with \($0 == s.me ? "your" : "their") part of shared ones")
                    })
                }
                Text(from > to ? "The From date is after the To date." : rows.isEmpty ? "No expenses between these dates."
                    : "\(s.count(rows.count)) · \(s.money(s.filteredTotal(rows, who.map(Whose.init))))").accessibilityIdentifier("exportSummary")
                if let file, !rows.isEmpty {
                    ShareLink(item: file) { Text("Export file") }.buttonStyle(MainButton()).accessibilityIdentifier("exportFile")
                }
            }
            .navigationTitle("Export expenses").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationBackground(Theme.bg).foregroundStyle(Theme.ink).font(.fig(16)).preferredColorScheme(.dark)
        .onAppear { if let r = s.exportRanges.first { from = r.from; to = r.to } }
        .task(id: [from, to, who?.rawValue ?? ""]) { write(rows) }
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    private var folder: URL { URL.temporaryDirectory.appendingPathComponent("export") }

    private func write(_ rows: [Expense]) {
        file = nil
        guard !rows.isEmpty else { return }
        let u = folder.appendingPathComponent("expenses_\(from)_to_\(to).csv")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // the mark at the start lets Excel read accents correctly
        if (try? Data(("\u{feff}" + store.stats.csv(rows)).utf8).write(to: u, options: .atomic)) != nil { file = u }
    }
}
