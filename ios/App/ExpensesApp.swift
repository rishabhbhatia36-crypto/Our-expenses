import BackgroundTasks
import SwiftUI

@main
struct ExpensesApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var scene
    private static let refresh = "com.rishabhbhatia36.ourexpenses.refresh"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(Theme.rose)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .onOpenURL { store.open($0) }
                .task(id: scene == .active) { if scene == .active { await store.follow() } }
        }
        .onChange(of: scene) { _, s in if s == .background { schedule() } }
        // The iPhone decides when this runs. It keeps the widgets fresh and sends expenses that were logged offline.
        .backgroundTask(.appRefresh(Self.refresh)) {
            await schedule()
            await store.refresh()
        }
    }

    private func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: Self.refresh)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
}
