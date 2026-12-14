import SwiftUI

@main
struct EvenApp: App {
    @State private var model = AppModel()

    init() {
        Theme.applyAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.ledger)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
                .onOpenURL { model.open($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url) }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.phase {
            case .signedOut:
                SignInView()
                    .transition(.opacity)
            case .signedIn:
                MainTabView()
                    .transition(.opacity)
            }
        }
        .animation(.smooth, value: model.phase)
        .background(Theme.background.ignoresSafeArea())
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @Environment(\.scenePhase) private var scenePhase
    @State private var adding = false

    /// Tab selection, except the add button: it opens Quick Add and stays on the current tab.
    private var selection: Binding<AppTab> {
        Binding(
            get: { model.selectedTab },
            set: { tab in
                if tab == .add { adding = true } else { model.selectedTab = tab }
            })
    }

    /// iOS 27's prominent tab; iOS 26 detaches only the search role.
    private static var addRole: TabRole {
        if #available(iOS 27.0, *) { return .prominent }
        return .search
    }

    /// The add tab is never really shown, but the system selects it for an
    /// instant while Quick Add opens; showing the tab you were on there keeps
    /// the screen from flashing empty.
    @ViewBuilder
    private var currentTabMirror: some View {
        switch model.selectedTab {
        case .records: RecordsView()
        case .stats: StatsView()
        case .settings: SettingsView()
        case .overview, .add: OverviewView()
        }
    }

    var body: some View {
        TabView(selection: selection) {
            Tab(value: AppTab.overview) {
                OverviewView()
            } label: {
                Label("Overview", systemImage: "chart.bar.fill")
            }
            Tab(value: AppTab.records) {
                RecordsView()
            } label: {
                Label("Records", systemImage: "list.bullet.rectangle.portrait")
            }
            Tab(value: AppTab.stats) {
                StatsView()
            } label: {
                Label("Stats", systemImage: "chart.pie.fill")
            }
            Tab(value: AppTab.settings) {
                SettingsView()
            } label: {
                Label("Settings", systemImage: "gearshape.fill")
            }
            // Its own circle beside the bar: the system's place for one primary action.
            Tab(value: AppTab.add, role: Self.addRole) {
                currentTabMirror
            } label: {
                Image(systemName: "plus")
                    .accessibilityLabel("Add expense")
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(isPresented: $adding) {
            QuickAddView(groupId: model.currentGroupId ?? ledger.personalGroup?.id)
        }
        .sheet(item: Bindable(model).presentedLink) { link in
            switch link {
            case .join(let code):
                JoinGroupSheet(code: code)
            case .connect(let ref):
                ConnectAgentSheet(ref: ref)
            case .add:
                QuickAddView(groupId: model.currentGroupId ?? ledger.personalGroup?.id)
            }
        }
        .task {
            model.showPendingLink()
            try? await ledger.refreshAll()
        }
        .task(id: "\(ledger.revision)-\(model.groupId(in: ledger) ?? "")") {
            await WidgetSync.publish(ledger: ledger, groupId: model.groupId(in: ledger))
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { try? await ledger.refreshAll() } }
        }
    }
}
