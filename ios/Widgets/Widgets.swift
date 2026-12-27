import AppIntents
import SwiftUI
import WidgetKit

@main
struct ExpensesWidgets: WidgetBundle {
    var body: some Widget {
        MonthWidget()
        QuickAddWidget()
        PlusWidget()
    }
}

struct Entry: TimelineEntry {
    var date: Date
    var data: Snapshot?
    var who = WhoOption.both
    var hidden = false

    static let sample: Snapshot = {
        var s = Stats(expenses: [], settings: Settings(), me: .a, view: nil, today: Day.today())
        s.settings.allowance = [.a: 5000, .b: 3000]
        var x = Snapshot(s)
        x.both.spent = 3074; x.me.spent = 1980; x.partner.spent = 1094
        x.favourites = ["Groceries", "Eating out", "Transport", "Shopping"]
        return x
    }()

    /// Now, and again when the next month starts, so last month's total never lingers.
    static func timeline(_ who: WhoOption = .both) -> Timeline<Entry> {
        let now = Date(), data = Snapshot.load()?.rolled(to: Day.month(Day.key(now)))
        var list = [Entry(date: now, data: data, who: who)]
        let next = Day.addMonths(Day.month(Day.key(now)), 1)
        if let noon = Day.date(next + "-01") {
            list.append(Entry(date: Day.calendar.startOfDay(for: noon), data: data?.rolled(to: next), who: who))
        }
        return Timeline(entries: list, policy: .atEnd)
    }
}

// MARK: This month

enum WhoOption: String, AppEnum {
    case both, me, partner
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Whose spending"
    static let caseDisplayRepresentations: [WhoOption: DisplayRepresentation] = [.both: "Both of us", .me: "Only me", .partner: "Only my partner"]
}

struct MonthIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "This month"
    @Parameter(title: "Whose spending", default: .both) var who: WhoOption
}

struct MonthProvider: AppIntentTimelineProvider {
    /// iOS shows this one while the phone is locked.
    func placeholder(in context: Context) -> Entry { Entry(date: .now, data: Entry.sample, hidden: true) }
    func snapshot(for c: MonthIntent, in context: Context) async -> Entry {
        Entry(date: .now, data: context.isPreview ? Entry.sample : Entry.timeline().entries[0].data, who: c.who)
    }
    func timeline(for c: MonthIntent, in context: Context) async -> Timeline<Entry> { Entry.timeline(c.who) }
}

private extension Snapshot { static var rolledSample: Snapshot { Entry.sample } }

struct MonthWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "month", intent: MonthIntent.self, provider: MonthProvider()) { e in
            MonthWidgetView(entry: e).widgetURL(DeepLink.month).containerBackground(Theme.bg, for: .widget)
        }
        .configurationDisplayName("This month").description("What you have spent, and what is left of the budget.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

struct MonthWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redaction
    var entry: Entry

    var body: some View {
        let hide = entry.hidden || !redaction.isEmpty
        if let d = entry.data {
            let t = entry.who == .me ? d.me : entry.who == .partner ? d.partner : d.both
            let left = t.limit - t.spent
            let foot = hide ? "Unlock to see" : t.limit <= 0 ? (entry.who == .both ? "Both of you" : t.name)
                : left >= 0 ? "\(number(left)) left" : "\(number(-left)) over"
            let amount = hide ? "•••••" : number(t.spent)
            Group {
                if family == .accessoryRectangular {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Day.monthName(d.month)).font(.fig(13))
                        Text("\(d.currency) \(amount)").font(.fig(18, .medium)).minimumScaleFactor(0.6).widgetAccentable()
                        Text(foot).font(.fig(13))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) { Logo().frame(height: 20); Text(Day.monthName(d.month)).font(.fig(14)) }
                        Spacer(minLength: 4)
                        Text(d.currency).font(.fig(13)).foregroundStyle(Theme.mute)
                        Text(amount).font(.fig(34, .light)).minimumScaleFactor(0.5)
                        if t.limit > 0 {
                            GeometryReader { g in
                                Capsule().fill(Theme.card)
                                if !hide { Capsule().fill(left < 0 ? Theme.over : Theme.rose).frame(width: g.size.width * min(1, max(0.03, t.spent / t.limit))) }
                            }
                            .frame(height: 6).padding(.top, 6).padding(.bottom, 8)
                        } else { Spacer(minLength: 4) }
                        Text(foot).font(.fig(13)).foregroundStyle(!hide && t.limit > 0 && left < 0 ? Theme.over : Theme.mute)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .lineLimit(1).foregroundStyle(Theme.ink).unredacted()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if family == .systemSmall { Logo().frame(height: 26) }
                Text("Open the app to sign in").font(.fig(14)).foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func number(_ v: Double) -> String {
        v < 1_000_000 ? v.rounded().formatted(.number.precision(.fractionLength(0))) : Fmt.short(v)
    }
}

// MARK: Quick add

struct PlainProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, data: Snapshot.load() ?? Entry.sample, hidden: true) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, data: Snapshot.load() ?? Entry.sample))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Entry.timeline()) }
}

struct QuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "quickadd", provider: PlainProvider()) { e in
            QuickAddView(cats: (e.data ?? Entry.sample).favourites).containerBackground(Theme.bg, for: .widget).unredacted()
        }
        .configurationDisplayName("Quick add").description("Tap a category, type the amount and save.")
        .supportedFamilies([.systemMedium])
    }
}

struct QuickAddView: View {
    var cats: [String]
    var body: some View {
        VStack(spacing: 12) {
            Link(destination: DeepLink.add) {
                HStack {
                    Text("Add expense").font(.fig(17, .light))
                    Spacer()
                    Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.onRose).frame(width: 34, height: 34).background(Theme.rose, in: Circle())
                }
            }
            HStack(alignment: .top, spacing: 4) {
                ForEach(cats, id: \.self) { c in
                    Link(destination: DeepLink.add(c)) {
                        VStack(spacing: 5) {
                            CategoryIcon(cat: c, size: 46)
                            Text(c).font(.fig(12)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Add \(c)")
                }
            }
        }
        .foregroundStyle(Theme.ink)
    }
}

// MARK: Lock Screen plus

struct PlusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "plus", provider: PlainProvider()) { _ in
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "plus").font(.system(size: 24, weight: .medium))
            }
            .unredacted().widgetURL(DeepLink.add).containerBackground(.clear, for: .widget).accessibilityLabel("Add expense")
        }
        .configurationDisplayName("Add expense").description("Opens the app ready to type an amount.")
        .supportedFamilies([.accessoryCircular])
    }
}
