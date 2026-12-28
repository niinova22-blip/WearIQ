import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(AppContainer.self) private var container
    @Query(sort: \StoredBodyProfile.createdAt, order: .reverse) private var profiles: [StoredBodyProfile]
    @Query(sort: \SavedAnalysis.createdAt, order: .reverse) private var analyses: [SavedAnalysis]
    @State private var remaining = 0
    /// The checks of whoever the app is shopping for.
    private var mine: [SavedAnalysis] { analyses.filter { $0.personID == container.activePersonID } }
    let selectTab: (AppTab) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.m) {
                ActivePersonBanner()
                heroCard
                PendingPurchasesCard()
                ShoppingMemoryCard()
                WeightChangeCard()
                statusCard
                if !mine.isEmpty { recentCard }
            }
            .padding(Theme.Spacing.m)
        }
        .background(Theme.screenBackground)
        .safeAreaInset(edge: .bottom) { BannerAdSlot() }
        .navigationTitle("WearIQ")
        .task {
            // Entitlements first, so a subscriber is never asked for ad consent.
            await container.subscriptions.refreshEntitlements()
            await container.ads.prepare(isPremium: container.isPremium)
        }
        // The quota store isn't observable; refresh whenever the screen shows or a new analysis lands.
        .onAppear { remaining = container.quota.remaining() }
        .onChange(of: analyses.count) { remaining = container.quota.remaining() }
    }

    private var heroCard: some View {
        Button { selectTab(.scan) } label: {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                Text("Will it fit you?")
                    .font(.system(.largeTitle, design: .serif))
                Text("Paste a product link and see your size in seconds.")
                    .font(.callout)
                    .opacity(0.8)
                Text("Check a garment")
                    .font(.headline)
                    .foregroundStyle(Theme.accentFill)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.onAccent, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                    .padding(.top, Theme.Spacing.s)
            }
            .foregroundStyle(Theme.onAccent)
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.pressable)
        .sensoryFeedback(.impact(weight: .light), trigger: analyses.count)
    }

    private var statusCard: some View {
        Card {
            HStack {
                if container.isPremium {
                    Label("Premium", systemImage: "crown")
                    Spacer()
                    Text("Unlimited").foregroundStyle(.secondary)
                } else {
                    Label("Scans left today", systemImage: "viewfinder")
                    Spacer()
                    Text("\(remaining)/\(container.quota.dailyLimit)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .accessibilityElement(children: .combine)
            Divider()
            Button { selectTab(.profile) } label: {
                HStack {
                    Label("Body profile", systemImage: "figure.stand")
                    Spacer()
                    if let profile = profiles.of(container.activePersonID).first?.profile {
                        Text("\(profile.values.count) measurements").foregroundStyle(.secondary)
                    } else {
                        Text("Set up").foregroundStyle(.tint)
                    }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minHeight: 32)
        }
    }

    private var recentCard: some View {
        Card {
            HStack {
                Text("Recent analyses").font(.headline)
                Spacer()
                NavigationLink("See all") { ScanHistoryView() }
            }
            ForEach(mine.prefix(3)) { saved in
                NavigationLink {
                    FitResultView(saved: saved)
                } label: {
                    ScanHistoryRow(saved: saved)
                }
                .foregroundStyle(.primary)
            }
        }
    }
}

#Preview {
    NavigationStack { HomeView(selectTab: { _ in }) }
        .environment(AppContainer.preview())
        .modelContainer(AppContainer.preview().modelContainer)
}
