import AvatarEngine
import SwiftData
import SwiftUI
import WearIQCore

/// The "Me" tab: the 3D body, the measurements that matter most, and everything known
/// about the user's sizes. The app's settings are behind the gear.
struct MeView: View {
    @Environment(AppContainer.self) private var container
    @Query(sort: \StoredBodyProfile.createdAt, order: .reverse) private var profiles: [StoredBodyProfile]
    @Query(sort: \Person.createdAt) private var people: [Person]
    @State private var editing: BodyProfile?
    @State private var showSetup = false

    private static let grid: [BodyDimension] = [.chest, .waist, .hip, .inseam]

    private var stored: StoredBodyProfile? { profiles.of(container.activePersonID).first }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.m) {
                if let id = container.activePersonID { PersonBadge(personID: id) }
                if let profile = stored?.profile {
                    measurements(profile)
                } else {
                    Card {
                        Text("No body profile yet.").foregroundStyle(.secondary)
                        Button("Set up") { showSetup = true }
                            .buttonStyle(.primary)
                    }
                }
                rows
            }
            .padding(Theme.Spacing.m)
        }
        .background(ScreenBackdrop())
        .navigationTitle("Me")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    SettingsView()
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("me.settings")
            }
        }
        #if DEBUG
        .navigationDestination(isPresented: .constant(DemoMode.opensPassport)) { SizePassportView() }
        // Its rows link on, which a constantly presented destination doesn't survive.
        .fullScreenCover(isPresented: .constant(DemoMode.opensMemory)) { NavigationStack { ShoppingMemoryView() } }
        .fullScreenCover(isPresented: .constant(DemoMode.opensBody)) { NavigationStack { AvatarEditorView() } }
        #endif
        .navigationDestination(item: $editing) { profile in
            MeasurementReviewView(profile: profile, personID: container.activePersonID) { editing = nil }
        }
        .fullScreenCover(isPresented: $showSetup) {
            ProfileSetupFlow(personID: container.activePersonID) { showSetup = false }
        }
    }

    @ViewBuilder
    private func measurements(_ profile: BodyProfile) -> some View {
        AvatarStage(profile: profile)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Spacing.s), GridItem(.flexible())],
                  spacing: Theme.Spacing.s) {
            ForEach(Self.grid, id: \.self) { d in tile(d, profile[d]) }
        }
        Button("All measurements") { editing = profile }
            .buttonStyle(.ghost)
        Button("Scan again") { showSetup = true }
            .buttonStyle(.ghost)
        if let date = stored?.createdAt {
            Text("Last updated \(date.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func tile(_ d: BodyDimension, _ value: MeasuredValue?) -> some View {
        Card {
            Text(d.title).font(.footnote).foregroundStyle(.secondary)
            Text(value?.formatted ?? "—")
                .font(.numeral(30))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }

    private var rows: some View {
        VStack(spacing: 0) {
            row(String(localized: "Size passport"), symbol: "person.text.rectangle") { SizePassportView() }
            Divider()
            row(String(localized: "Shopping memory"), symbol: "safari") { ShoppingMemoryView() }
            Divider()
            row(String(localized: "Measurement changes"), symbol: "chart.line.uptrend.xyaxis") { MeasurementTrackingView() }
            Divider()
            row(String(localized: "Shopping for"), symbol: "person.2",
                detail: people.first { $0.id == container.activePersonID }?.name ?? String(localized: "Me")) {
                List { PeopleSection() }
                    .themedList()
                    .navigationTitle("Shopping for")
            }
            Divider()
            row(String(localized: "Your sizes by brand"), symbol: "tag") { BrandSizesView() }
        }
        .glass()
    }

    private func row<Destination: View>(_ title: String, symbol: String, detail: String? = nil,
                                        @ViewBuilder destination: () -> Destination) -> some View {
        let screen = destination()
        return NavigationLink {
            screen
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: symbol).frame(width: 24)
                Text(title)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(Theme.Spacing.m)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(detail ?? "")
    }
}

/// The body from the measurements, still; tapping it opens the editor.
private struct AvatarStage: View {
    let profile: BodyProfile
    @State private var avatar: Avatar?
    @State private var revision = 0
    /// What `avatar` was built from at full detail.
    @State private var built: Avatar.Measurements?
    /// The 3D view is only kept while the screen is shown.
    @State private var visible = false
    @StateObject private var labelModel = LandmarkLabels()

    var body: some View {
        let measured = Avatar.Measurements(profile)
        NavigationLink {
            AvatarEditorView()
        } label: {
            VStack(spacing: Theme.Spacing.s) {
                ZStack {
                    if let avatar, visible {
                        AvatarCanvas(avatar: avatar, revision: revision, fitColors: false, labelModel: labelModel)
                            .allowsHitTesting(false)
                    } else {
                        ProgressView()
                    }
                }
                .frame(height: 340)
                .frame(maxWidth: .infinity)
                if let height = profile[.height] {
                    HStack(spacing: Theme.Spacing.s) {
                        Text("Height").foregroundStyle(.secondary)
                        Text(height.formatted).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            .padding(Theme.Spacing.m)
            .glass()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("My 3D avatar")
        .onAppear { visible = true }
        .onDisappear { visible = false }
        // A quick coarse body first, then the full one.
        .task(id: measured) {
            guard let m = measured, m != built else { return }
            let quick = await Task.detached(priority: .userInitiated) { Avatar(m, detail: .preview) }.value
            guard !Task.isCancelled else { return }
            show(quick)
            let full = await Task.detached(priority: .userInitiated) { Avatar(m) }.value
            guard !Task.isCancelled else { return }
            show(full)
            built = m
        }
    }

    private func show(_ new: Avatar) {
        avatar = new
        revision += 1
    }
}

/// The sizes bought per brand, and how WearIQ's advice has worked out.
private struct BrandSizesView: View {
    @Environment(AppContainer.self) private var container
    @Query(sort: \PurchaseRecord.createdAt, order: .reverse) private var purchases: [PurchaseRecord]

    /// The latest purchase per brand.
    private var brandSizes: [PurchaseRecord] {
        var seen = Set<String>()
        return purchases.filter { !$0.isPending && $0.personID == container.activePersonID && seen.insert($0.brand.lowercased()).inserted }
    }

    var body: some View {
        List {
            FitRecordSection()
            if !brandSizes.isEmpty {
                Section {
                    ForEach(brandSizes) { record in
                        LabeledContent(record.brand, value: "\(record.size) · \(record.feel.title)")
                    }
                } header: {
                    Text("Your sizes by brand")
                } footer: {
                    Text("From the purchases you told WearIQ about; advice for these brands is adjusted.")
                }
            }
        }
        .themedList()
        .overlay {
            if purchases.isEmpty {
                ContentUnavailableView("Your sizes by brand", systemImage: "tag",
                                       description: Text("From the purchases you told WearIQ about; advice for these brands is adjusted."))
            }
        }
        .navigationTitle("Your sizes by brand")
    }
}

#Preview {
    NavigationStack { MeView() }
        .environment(AppContainer.preview())
}
