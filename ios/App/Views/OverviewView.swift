import Charts
import SwiftUI

struct OverviewView: View {
    @Environment(Store.self) private var store
    @State private var picked: String?
    @State private var catPicked: String?
    @State private var exporting = false

    var body: some View {
        let s = store.stats
        let month = picked.flatMap { s.months.contains($0) ? $0 : nil } ?? s.thisMonth
        let cat = catPicked.flatMap { s.allCategories.contains($0) ? $0 : nil } ?? s.topCategory(month)
        Page {
            Header()
            TitleBlock(title: s.overviewTitle(month), lead: s.overviewLead(month)).padding(.top, 6)
            Choice(label: "Month", value: Binding(get: { month }, set: { picked = $0 == s.thisMonth ? nil : $0 }), options: s.months.map { ($0, Day.monthLong($0)) })
            Panel(title: "By category, against budget") { CategoryBars(month: month) }
            Panel(title: "Last 6 months, in \(s.settings.currency)") { SixMonths() }
            daily(s, month)
            RunningPanel(month: month).id("run" + month)
            weekday(s, month)
            category(s, month, cat)
            Panel(title: "Export your expenses") {
                Text("Choose the dates and get a file for Excel or Google Sheets.").foregroundStyle(Theme.mute)
                Button("Export") { exporting = true }.buttonStyle(MainButton()).accessibilityIdentifier("export")
            }
        }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $exporting) { ExportSheet().environment(store) }
    }

    private func daily(_ s: Stats, _ month: String) -> some View {
        let g = s.daily(month), n = Day.daysIn(month)
        return BarGraph(title: "Day by day", graph: g, count: n, tick: { $0 % 7 == 0 ? "\($0 + 1)" : nil }, name: { Day.short(Day.inMonth(month, $0 + 1)) })
            .id("day" + month)
    }

    private func weekday(_ s: Stats, _ month: String) -> some View {
        BarGraph(title: "By day of the week", graph: s.weekdays(month), count: 7, tick: { Day.weekdayName($0, long: false) },
                 name: { "Average " + Day.weekdayName($0, long: true) }).id("week" + month)
    }

    private func category(_ s: Stats, _ month: String, _ cat: String) -> some View {
        let c = s.category(cat, month)
        return BarGraph(title: "One category over time", graph: c.graph, count: 12, tick: { $0 % 2 == 1 ? Day.monthShort(c.months[$0]) : nil }, name: { Day.monthLong(c.months[$0]) }) {
            Choice(label: "Category to graph", value: Binding(get: { cat }, set: { catPicked = $0 }), options: s.allCategories.map { ($0, $0) })
        }
        .id("cat" + month + cat)
    }
}

struct CategoryBars: View {
    @Environment(Store.self) private var store
    var month: String
    var body: some View {
        let s = store.stats, rows = s.categoryRows(month)
        if rows.isEmpty { Text("Nothing to show yet.").foregroundStyle(Theme.mute) }
        ForEach(rows) { r in
            HStack(spacing: 12) {
                CategoryIcon(cat: r.cat, size: 42)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(r.cat).font(.fig(15, .medium))
                        Spacer(minLength: 8)
                        (Text(s.money(r.spent)) + (r.budget > 0
                            ? Text(" / \(s.money(r.budget))\(r.over ? " over" : "")").foregroundColor(r.over ? Theme.over : Theme.mute) : Text("")))
                            .font(.fig(15)).multilineTextAlignment(.trailing)
                    }
                    Bar(fill: r.fill, color: r.over ? Theme.over : Theme.a)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct SixMonths: View {
    @Environment(Store.self) private var store
    var body: some View {
        let s = store.stats, d = s.sixMonths()
        Chart {
            ForEach(d.series) { p in
                ForEach(0..<6, id: \.self) { i in
                    BarMark(x: .value("Month", Day.monthShort(d.months[i])), y: .value("Spent", p.values[i]), width: .fixed(26)).foregroundStyle(Theme.color(p.person))
                }
            }
            ForEach(0..<6, id: \.self) { i in
                let t = Stats.sum(d.series, i)
                RuleMark(x: .value("Month", Day.monthShort(d.months[i])), yStart: .value("Spent", t), yEnd: .value("Spent", t)).opacity(0)
                    .annotation(position: .top) { if t > 0 { Text(Fmt.short(t)).font(.fig(13)).foregroundStyle(i == 5 ? Theme.ink : Theme.mute) } }
            }
        }
        .chartYAxis(.hidden).chartLegend(.hidden)
        .chartXAxis { AxisMarks { v in AxisValueLabel { if let t = v.as(String.self) { Text(t).font(.fig(13)).foregroundStyle(Theme.mute) } } } }
        .frame(height: 200)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last 6 months: " + (0..<6).map { "\(Day.monthLong(d.months[$0])) \(s.money(Stats.sum(d.series, $0)))" }.joined(separator: ", "))
        Legend(items: s.people.map { (Theme.color($0), s.label($0)) })
    }
}

/// The axes and touch reading shared by all graphs.
private struct GraphStyle: ViewModifier {
    var count: Int
    var tick: (Int) -> String?
    @Binding var touched: Int?

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: -0.5...(Double(count) - 0.5)).chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: (0..<count).filter { tick($0) != nil }.map(Double.init)) { v in
                    AxisValueLabel(centered: false, anchor: .top) {
                        if let d = v.as(Double.self) { Text(tick(Int(d)) ?? "").font(.fig(13)).foregroundStyle(Theme.mute) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(Theme.line)
                    AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.short(d)).font(.fig(13)).foregroundStyle(Theme.mute) } }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { g in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture { p in
                            guard let f = proxy.plotFrame, let x: Double = proxy.value(atX: p.x - g[f].minX) else { return }
                            let i = min(count - 1, max(0, Int(x.rounded())))
                            touched = touched == i ? nil : i
                        }
                }
            }
            .frame(height: 190)
    }
}

struct BarGraph<Extra: View>: View {
    @Environment(Store.self) private var store
    var title: String, graph: Stats.Graph, count: Int
    var tick: (Int) -> String?
    var name: (Int) -> String
    @ViewBuilder var extra: Extra
    @State private var touched: Int?

    var body: some View {
        let s = store.stats, has = graph.series.contains { $0.values.contains { $0 > 0 } }
        Panel(title: title) {
            extra
            Text(touched.map(reading) ?? graph.text).font(.fig(14)).foregroundStyle(Theme.mute).frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("reading-\(title)")
            if has {
                Chart {
                    ForEach(graph.series) { p in
                        ForEach(0..<count, id: \.self) { i in
                            BarMark(x: .value("When", Double(i)), y: .value("Spent", p.values[i]), width: .fixed(count > 12 ? 7 : count > 7 ? 16 : 24))
                                .foregroundStyle(Theme.color(p.person)).opacity(touched == nil || touched == i ? 1 : 0.4)
                        }
                    }
                }
                .modifier(GraphStyle(count: count, tick: tick, touched: $touched))
                .accessibilityElement(children: .ignore).accessibilityLabel("\(title) graph").accessibilityValue(graph.text)
                .accessibilityIdentifier("graph-\(title)")
                if graph.series.count > 1 { Legend(items: graph.series.map { (Theme.color($0.person), $0.label) }) }
                NumbersTable(rows: (0..<count).filter { Stats.sum(graph.series, $0) > 0 }.map { i in (name(i), graph.series.map { s.money($0.values[i]) }) },
                             heads: graph.series.map(\.label))
            }
        }
    }

    private func reading(_ i: Int) -> String {
        let s = store.stats, parts = graph.series.filter { $0.values[i] > 0 }, t = s.money(Stats.sum(graph.series, i))
        if parts.isEmpty { return "\(name(i)): nothing spent" }
        if graph.series.count == 1 { return "\(name(i)): \(t)" }
        return "\(name(i)): " + (parts.count > 1 ? t + " · " : "") + parts.map { "\(s.money($0.values[i])) \($0.label)" }.joined(separator: " · ")
    }
}

extension BarGraph where Extra == EmptyView {
    init(title: String, graph: Stats.Graph, count: Int, tick: @escaping (Int) -> String?, name: @escaping (Int) -> String) {
        self.init(title: title, graph: graph, count: count, tick: tick, name: name) { EmptyView() }
    }
}

struct RunningPanel: View {
    @Environment(Store.self) private var store
    var month: String
    @State private var touched: Int?

    var body: some View {
        let s = store.stats, r = s.running(month), n = Day.daysIn(month), prev = Day.addMonths(month, -1), before = Array(r.before.prefix(n))
        Panel(title: "Running total") {
            Text(touched.map { reading($0, r, before, prev) } ?? r.text).font(.fig(14)).foregroundStyle(Theme.mute)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            if (r.now.last ?? 0) > 0 || (before.last ?? 0) > 0 {
                Chart {
                    if (before.last ?? 0) > 0 {
                        ForEach(before.indices, id: \.self) { LineMark(x: .value("Day", Double($0)), y: .value("Spent", before[$0]), series: .value("Month", "before")) }
                            .foregroundStyle(Theme.mute.opacity(0.7))
                    }
                    ForEach(r.now.indices, id: \.self) { LineMark(x: .value("Day", Double($0)), y: .value("Spent", r.now[$0]), series: .value("Month", "now")) }
                        .foregroundStyle(Theme.a)
                    if let i = touched ?? r.now.indices.last, r.now.indices.contains(i) {
                        PointMark(x: .value("Day", Double(i)), y: .value("Spent", r.now[i])).foregroundStyle(Theme.a)
                    }
                    if let t = touched { RuleMark(x: .value("Day", Double(t))).foregroundStyle(Theme.mute).lineStyle(StrokeStyle(lineWidth: 1)) }
                    if let a = r.allowance { RuleMark(y: .value("Allowance", a)).foregroundStyle(Theme.mute).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4])) }
                }
                .modifier(GraphStyle(count: n, tick: { $0 % 7 == 0 ? "\($0 + 1)" : nil }, touched: $touched))
                .accessibilityElement(children: .ignore).accessibilityLabel("Running total graph").accessibilityValue(r.text)
                Legend(items: [(Theme.a, Day.monthLong(month)), (Theme.mute, Day.monthLong(prev))])
                if let a = r.allowance { Text("Dashed line: allowance \(s.money(a))").font(.fig(14)).foregroundStyle(Theme.mute) }
                NumbersTable(rows: (0..<n).filter { $0 < max(r.now.count, before.count) }.map { i in
                    (Day.short(Day.inMonth(month, i + 1)), [i < r.now.count ? s.money(r.now[i]) : "", i < before.count ? s.money(before[i]) : ""])
                }, heads: [Day.monthShort(month), Day.monthShort(prev)])
            }
        }
    }

    private func reading(_ i: Int, _ r: Stats.Running, _ before: [Double], _ prev: String) -> String {
        let s = store.stats
        var parts: [String] = []
        if i < r.now.count { parts.append("\(s.money(r.now[i])) \(Day.monthLong(month))") }
        if i < before.count { parts.append("\(s.money(before[i])) \(Day.monthLong(prev))") }
        return "\(Day.short(Day.inMonth(month, i + 1))): " + (parts.isEmpty ? "nothing spent" : parts.joined(separator: " · "))
    }
}

struct NumbersTable: View {
    var rows: [(String, [String])], heads: [String]
    var body: some View {
        DisclosureGroup {
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    ForEach(heads, id: \.self) { Text($0).foregroundStyle(Theme.mute) }
                }
                ForEach(rows, id: \.0) { r in
                    Divider().overlay(Theme.line)
                    GridRow {
                        Text(r.0).foregroundStyle(Theme.mute)
                        ForEach(r.1.indices, id: \.self) { Text(r.1[$0]).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing) }
                    }
                }
            }
            .padding(.top, 8)
        } label: { Text("Show the numbers").frame(minHeight: 32) }
        .font(.fig(14)).tint(Theme.mute)
    }
}
