import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppContainer.self) private var container

    var body: some View {
        if container.onboardingCompleted {
            MainTabView()
        } else {
            OnboardingView()
        }
    }
}

enum AppTab: Hashable {
    case check, wardrobe, me
}

extension EnvironmentValues {
    private struct AppTabKey: EnvironmentKey {
        static var defaultValue: Binding<AppTab>? { nil }
    }

    /// The tab selection, for the floating tab bar; nil outside the tabs (sheets).
    var appTab: Binding<AppTab>? {
        get { self[AppTabKey.self] }
        set { self[AppTabKey.self] = newValue }
    }
}

struct MainTabView: View {
    @State private var selection: AppTab = .check
    /// Bumped to rebuild a tab's stack, which returns it to its root.
    @State private var resets: [AppTab: Int] = [:]
    @Environment(AppContainer.self) private var container
    @Query private var purchases: [PurchaseRecord]
    @Query(sort: \SavedAnalysis.createdAt, order: .reverse) private var analyses: [SavedAnalysis]

    /// What the tab bar writes: choosing the current tab again pops it to its root.
    private var tab: Binding<AppTab> {
        Binding(get: { selection }, set: { new in
            if new == selection { resets[new, default: 0] += 1 } else { selection = new }
        })
    }

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack { ScanEntryView() }
                .toolbar(.hidden, for: .tabBar)
                .id(resets[.check, default: 0])
                .tag(AppTab.check)
            NavigationStack { ClosetView() }
                .toolbar(.hidden, for: .tabBar)
                .id(resets[.wardrobe, default: 0])
                .tag(AppTab.wardrobe)
            NavigationStack { ProfileView().floatingTabBar() }
                .toolbar(.hidden, for: .tabBar)
                .id(resets[.me, default: 0])
                .tag(AppTab.me)
        }
        // Above the sheets below, so that what they show has no tab bar.
        .environment(\.appTab, tab)
        .sensoryFeedback(.selection, trigger: selection)
        // A link shared from a store app opens on the check tab, at its root; the screen
        // picks the link up as it appears.
        .onChange(of: container.pendingProductLink) { _, link in
            guard link != nil else { return }
            selection = .check
            resets[.check, default: 0] += 1
        }
        // A purchase reminder tapped: ask how it fit.
        .sheet(item: Binding(get: { purchases.first { $0.token != nil && $0.token == container.pendingPurchaseToken } },
                             set: { if $0 == nil { container.pendingPurchaseToken = nil } })) { record in
            PurchaseOutcomeSheet(record: record)
        }
        // A checked garment opened from Siri, Spotlight or visual intelligence.
        .sheet(item: Binding(get: { analyses.first { $0.productKey == container.pendingAnalysisKey } },
                             set: { if $0 == nil { container.pendingAnalysisKey = nil } })) { saved in
            NavigationStack { FitResultView(saved: saved) }
        }
        #if DEBUG
        .onAppear { if DemoMode.isActive { selection = DemoMode.initialTab } }
        #endif
    }
}

#Preview {
    MainTabView().environment(AppContainer.preview())
}
