import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch store.phase {
            case .starting: StartingView()
            case .signedOut: SignInView()
            case .ready: TabsView()
            }
        }
        .foregroundStyle(Theme.ink)
        .font(.fig(16))
    }
}

struct StartingView: View {
    @Environment(Store.self) private var store
    @State private var dim = false

    var body: some View {
        VStack(spacing: 16) {
            Logo().frame(height: 110).opacity(dim ? 0.4 : 1)
                .animation(.easeInOut(duration: 0.7).repeatForever(), value: dim)
                .onAppear { dim = true }
            Text(store.link == .unreachable ? "Can't reach the database yet. Trying again…" : "Loading…").multilineTextAlignment(.center)
            if store.link == .unreachable {
                Text("After a quiet week it needs a minute to wake up. If this stays, check your connection.")
                    .font(.fig(14)).foregroundStyle(Theme.mute).multilineTextAlignment(.center)
                Button("Sign out") { Task { await store.engine.signOut() } }.buttonStyle(QuietButton())
            }
        }
        .padding(32)
    }
}

struct TabsView: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.tab) {
            AddView().tabItem { Label("Add", systemImage: "plus") }.tag(Tab.add)
            OverviewView().tabItem { Label("Overview", systemImage: "chart.bar") }.tag(Tab.overview)
            HistoryView().tabItem { Label("History", systemImage: "list.bullet") }.tag(Tab.history)
            BudgetsView().tabItem { Label("Budgets", systemImage: "target") }.tag(Tab.budgets)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(Tab.settings)
        }
        .overlay(alignment: .top) { ToastView() }
        .sensoryFeedback(.success, trigger: store.toast?.id) { _, new in new != nil }
    }
}

/// Shown at the top, where neither the keyboard nor the Save button can cover it.
struct ToastView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            if let t = store.toast {
                HStack(spacing: 12) {
                    Text(t.text).font(.fig(15)).accessibilityIdentifier("toast")
                    if let undo = t.undo {
                        Button("Undo") { undo(); store.toast = nil }.font(.fig(15, .medium)).underline().frame(minHeight: 44)
                    }
                }
                .foregroundStyle(Color(hex: 0x15131c))
                .padding(.horizontal, 18).padding(.vertical, t.undo == nil ? 12 : 2)
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16).padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: store.toast)
    }
}

/// A page with the shared background and spacing.
struct Page<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
        .scrollDismissesKeyboard(.interactively)
    }
}

struct TitleBlock: View {
    var title: String, lead: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.fig(27, .light, relativeTo: .title)).accessibilityAddTraits(.isHeader)
            if !lead.isEmpty { Text(lead).foregroundStyle(Theme.mute) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Name, connection, the month's total and the Both / You / partner switch.
struct Header: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Logo().frame(height: 32)
                Text("Our expenses").font(.fig(18, .light, relativeTo: .headline))
                Spacer()
                Text("\(store.stats.settings.name(store.stats.me)) · \(status)")
                    .font(.fig(13)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color(hex: 0x211f2a), in: Capsule())
                    .accessibilityIdentifier("status")
            }
            Text(store.stats.monthTitle).font(.fig(14)).foregroundStyle(Theme.ink.opacity(0.8)).padding(.top, 6)
            Text(store.stats.money(store.stats.monthTotal))
                .font(.fig(50, .light, relativeTo: .largeTitle)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                .contentTransition(.numericText()).animation(.snappy, value: store.stats.monthTotal)
                .accessibilityIdentifier("monthTotal")
            PersonSwitch(view: $store.view)
            Waiting()
        }
    }

    private var status: String {
        if store.refused != nil { return "check needed" }
        switch store.link {
        case .synced: return store.waiting > 0 ? "sending" : "synced"
        case .unreachable: return "offline"
        case .unknown, .syncing: return store.loaded ? "syncing" : "loading"
        }
    }
}

struct PersonSwitch: View {
    @Environment(Store.self) private var store
    @Binding var view: Person?
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach([nil, .a, .b] as [Person?], id: \.self) { p in
                Button { withAnimation(.snappy) { view = p } } label: {
                    Text(p.map(store.stats.label) ?? "Both")
                        .font(.fig(14, view == p ? .medium : .regular)).lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 40)
                        .foregroundStyle(view == p ? Theme.onRose : Theme.ink)
                        .background { if view == p { Capsule().fill(Theme.rose).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(view == p ? .isSelected : [])
                .accessibilityIdentifier("view-\(p?.rawValue ?? "both")")
            }
        }
        .padding(3).background(Color(hex: 0x211f2a), in: Capsule()).frame(maxWidth: 270)
    }
}

/// Says plainly when something on this phone hasn't reached the database yet.
struct Waiting: View {
    @Environment(Store.self) private var store

    var body: some View {
        let changes = "\(store.waiting) change\(store.waiting == 1 ? "" : "s")"
        if let why = store.refused {
            note("The database refused a change (\(why)). It is still on this phone. Edit or delete that expense in History.", Theme.over)
        } else if store.waiting > 0, store.link == .unreachable {
            note("\(changes) saved on this phone. Sending when you're back online.", Theme.rose)
        }
    }

    private func note(_ t: String, _ c: Color) -> some View {
        Text(t).font(.fig(14)).foregroundStyle(c).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("waiting")
    }
}
