import FitEngine
import ProductMeasurementParser
import OutfitRecommendationEngine
import SwiftData
import SwiftUI
import WearIQCore

/// "You bought M from this brand and it was tight; consider one size up."
struct BrandNoteView: View {
    let brand: String?
    let category: GarmentCategory?
    let recommended: String?
    @Query private var records: [PurchaseRecord]
    @Environment(AppContainer.self) private var container

    var body: some View {
        if let note = BrandMemory(records: records.filter { $0.personID == container.activePersonID }).note(brand: brand, category: category, recommended: recommended) {
            Label(note, systemImage: "bookmark.fill")
                .font(.subheadline)
                .padding(Theme.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
    }
}

/// After a check: "Ordered it" sets a reminder for when the parcel has usually arrived;
/// "I have it" asks how it fit straight away. The answer is what the brand memory and
/// the fit record learn from.
struct PurchaseFeedbackCard: View {
    let brand: String?
    let productName: String?
    let category: GarmentCategory?
    let sizes: [String]
    @State var size: String
    var recommended: String?
    var productKey: String?
    @Environment(\.modelContext) private var modelContext
    @Environment(AppContainer.self) private var container
    @State private var saved: PurchaseRecord.Feel?
    @State private var ordered = false

    var body: some View {
        if let brand, !brand.isEmpty {
            Card {
                Label("Bought it? Tell us how it fit", systemImage: "bag")
                    .font(.headline)
                Text("WearIQ remembers how \(brand) fits you and adjusts future advice for this brand.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("Size you took", selection: $size) {
                    ForEach(sizes, id: \.self) { Text($0).tag($0) }
                }
                if let saved {
                    Label("Saved: \(size), \(saved.title)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.good)
                } else if ordered {
                    Label("We'll ask in a few days how \(size) fits.", systemImage: "bell.badge.fill")
                        .foregroundStyle(.tint)
                } else {
                    Button {
                        order(brand: brand)
                    } label: {
                        Label("Ordered it: remind me to say how it fits", systemImage: "shippingbox")
                    }
                    .buttonStyle(.bordered)
                    Text("Already have it?").font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        ForEach(PurchaseRecord.Feel.allCases, id: \.self) { feel in
                            Button(feel.title) { save(feel, brand: brand) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func record(brand: String, feel: PurchaseRecord.Feel?) -> PurchaseRecord {
        PurchaseRecord(brand: brand, productName: productName, category: category, size: size, feel: feel,
                       recommendedSize: recommended, productKey: productKey, personID: container.activePersonID)
    }

    private func save(_ feel: PurchaseRecord.Feel, brand: String) {
        modelContext.insert(record(brand: brand, feel: feel))
        try? modelContext.save()
        saved = feel
    }

    private func order(brand: String) {
        let r = record(brand: brand, feel: nil)
        modelContext.insert(r)
        try? modelContext.save()
        ordered = true
        Task { await PurchaseFollowUp.schedule(r) }
    }
}

/// A purchase on its way or arrived: how did it fit? From the home screen or the
/// follow-up notification.
struct PurchaseOutcomeSheet: View {
    let record: PurchaseRecord
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(record.productName ?? record.brand, value: record.size)
                    if let recommended = record.recommendedSize, recommended != record.size {
                        Text("WearIQ recommended \(recommended).").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("How does it fit?") {
                    ForEach(PurchaseRecord.Feel.allCases, id: \.self) { feel in
                        Button(feel.title) { settle(feel, returned: false) }
                    }
                }
                Section {
                    ForEach(PurchaseRecord.Feel.allCases, id: \.self) { feel in
                        Button(String(localized: "Sent it back: \(feel.title.lowercased())")) { settle(feel, returned: true) }
                    }
                } header: {
                    Text("Returned it?")
                }
                Section {
                    Button("Didn't buy it after all", role: .destructive) {
                        PurchaseFollowUp.cancel(record)
                        modelContext.delete(record)
                        try? modelContext.save()
                        dismiss()
                    }
                }
            }
            .navigationTitle("How did it fit?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } } }
        }
    }

    private func settle(_ feel: PurchaseRecord.Feel, returned: Bool) {
        record.settle(feel, returned: returned)
        PurchaseFollowUp.cancel(record)
        try? modelContext.save()
        AppSounds.shared.play(.saved)
        dismiss()
    }
}

/// "Like your favourite …": the size closest to a garment the user marked as a
/// favourite fit in the wardrobe (measured flat or typed in). Garment charts only.
struct ReferenceFitCard: View {
    let category: GarmentCategory?
    let spec: GarmentSpec?
    @Query(sort: \WardrobeEntry.createdAt, order: .reverse) private var wardrobe: [WardrobeEntry]

    var body: some View {
        if let category, let spec, spec.chartKind == .garment,
           let favourite = wardrobe.first(where: { $0.isReference == true && $0.category == WardrobeCategory(category) && !$0.measurements.isEmpty }) {
            if let match = ReferenceGarment.closest(spec: spec, reference: favourite.measurements) {
                Label(String(localized: "Size \(match.size) is the closest to your favourite \(favourite.name)."),
                      systemImage: "heart.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(Theme.Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            } else {
                Label(String(localized: "No size here is close to your favourite \(favourite.name)."), systemImage: "heart")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(Theme.Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            }
        }
    }
}

extension PurchaseRecord.Feel {
    var title: String {
        switch self {
        case .tight: String(localized: "Tight")
        case .right: String(localized: "Just right")
        case .loose: String(localized: "Loose")
        }
    }
}

/// Compares this size with garments from the wardrobe the user entered measurements for:
/// "2 cm wider in the chest than your Levi's shirt". Only for charts that list the
/// garment's own measurements, since that is what was measured on the wardrobe item.
struct WardrobeComparisonCard: View {
    let category: GarmentCategory?
    let spec: GarmentSpec?
    let sizeLabel: String?
    @Query(sort: \WardrobeEntry.createdAt, order: .reverse) private var wardrobe: [WardrobeEntry]

    var body: some View {
        if let category, let spec, spec.chartKind == .garment,
           let size = spec.sizes.first(where: { $0.label == sizeLabel }) {
            let matches = wardrobe.filter { $0.category == WardrobeCategory(category) && !$0.measurements.isEmpty }
            let rows = matches.prefix(2).compactMap { entry -> (WardrobeEntry, [(GarmentDimension, Double)])? in
                let diffs = GarmentDimension.allCases.compactMap { d -> (GarmentDimension, Double)? in
                    guard let mine = entry.measurements[d], let theirs = size.values[d]?.cm else { return nil }
                    return (d, theirs - mine)
                }
                return diffs.isEmpty ? nil : (entry, diffs)
            }
            if !rows.isEmpty {
                Card {
                    Label("Compared with your own clothes", systemImage: "tshirt")
                        .font(.headline)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.0.name).font(.subheadline.weight(.semibold))
                            Text(row.1.map { Self.describe($0.0, $0.1) }.joined(separator: ", "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    static func describe(_ d: GarmentDimension, _ delta: Double) -> String {
        let cm = Int(abs(delta).rounded())
        let name = d.title.lowercased()
        if cm == 0 { return String(localized: "\(name) the same") }
        if d.isLength {
            return delta > 0 ? String(localized: "\(name) \(cm) cm longer") : String(localized: "\(name) \(cm) cm shorter")
        }
        return delta > 0 ? String(localized: "\(name) \(cm) cm wider") : String(localized: "\(name) \(cm) cm narrower")
    }
}

/// Follows the product for a price drop or the chosen size coming back.
struct TrackProductButton: View {
    let pageURL: URL?
    let productName: String?
    let imageURL: URL?
    let size: String?
    @Environment(\.modelContext) private var modelContext
    @Query private var tracked: [TrackedProduct]

    private var isTracked: Bool { tracked.contains { $0.pageURLString == pageURL?.absoluteString && $0.size == size } }

    var body: some View {
        if let pageURL {
            Button {
                Task {
                    let product = TrackedProduct(pageURL: pageURL, productName: productName, imageURL: imageURL, size: size)
                    await ProductTracker.track(product, in: modelContext)
                    await ProductTracker.refreshAll(in: modelContext)
                }
            } label: {
                Label(isTracked
                      ? String(localized: "Following price and size \(size ?? "")")
                      : String(localized: "Tell me when the price drops or \(size ?? "my size") is back"),
                      systemImage: isTracked ? "bell.fill" : "bell")
            }
            .disabled(isTracked)
        }
    }
}

extension WardrobeEntry {
    /// The garment's own measurements the user entered, in cm (circumferences).
    var measurements: [GarmentDimension: Double] {
        get {
            guard let data = measurementsData,
                  let raw = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
            return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in GarmentDimension(rawValue: k).map { ($0, v) } })
        }
        set {
            let raw = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) })
            measurementsData = raw.isEmpty ? nil : try? JSONEncoder().encode(raw)
        }
    }
}

/// What the fabric means for stretch and care, tied to the chosen size.
struct FabricCard: View {
    let material: String?
    let category: GarmentCategory?
    let productName: String?
    let selected: SizeFit?

    var body: some View {
        if let material {
            let notes = FabricAdvice.notes(composition: material, category: category, productName: productName)
            if !notes.isEmpty {
                Card {
                    Label("Fabric: \(material)", systemImage: "scissors")
                        .font(.headline)
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        Label(note.text, systemImage: note.symbol)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if FabricAdvice.shrinkRisk(notes), let selected, Self.isSnug(selected) {
                        Label("This size is already close-fitting and the fabric can shrink: consider one size up, or wash cold and dry flat.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.warning)
                    }
                }
            }
        }
    }

    private static func isSnug(_ size: SizeFit) -> Bool {
        size.regions.contains { [.tight, .slightlyTight, .short].contains($0.verdict) }
    }
}

extension FabricAdvice.Note {
    var text: String {
        switch self {
        case let .someStretch(p):
            String(localized: "\((p / 100).formatted(.percent)) elastane: gives a little as you move and keeps its shape.")
        case let .highStretch(p):
            String(localized: "\((p / 100).formatted(.percent)) elastane: stretches clearly, so a snug size stays comfortable.")
        case .noStretch:
            String(localized: "No elastane: it won't give. If a size feels tight, it stays tight.")
        case .cottonShrinks:
            String(localized: "Mostly cotton: can shrink 3–5% in a warm wash or the dryer. Wash cold, dry hanging.")
        case .viscoseShrinks:
            String(localized: "Viscose: drapes softly but can shrink and lose shape. Wash cool and gently.")
        case .woolShrinks:
            String(localized: "Wool: shrinks and felts if washed warm. Use the wool programme or hand wash.")
        case .linenWrinkles:
            String(localized: "Linen: breathes well and creases easily; it softens and relaxes a little with wear.")
        case .syntheticStable:
            String(localized: "Mostly synthetic: keeps its size and shape and dries fast, but breathes less.")
        case .denimGives:
            String(localized: "Rigid cotton denim: loosens a little at the waist (1–2 cm) as you wear it.")
        }
    }

    var symbol: String {
        switch self {
        case .someStretch, .highStretch: "arrow.left.and.right"
        case .noStretch: "lock"
        case .cottonShrinks, .viscoseShrinks, .woolShrinks: "arrow.down.right.and.arrow.up.left"
        case .linenWrinkles: "wind"
        case .syntheticStable: "checkmark.shield"
        case .denimGives: "arrow.up.left.and.arrow.down.right"
        }
    }
}

/// The reasons for the size in one line, under the size itself: "Waist fits · hips roomy
/// · inseam 4 cm longer than your favourite". Words beside the colours, for a decision
/// that reads before the avatar is ready.
struct DecisionSummaryLine: View {
    let analysis: FitAnalysis
    let spec: GarmentSpec?
    let category: GarmentCategory?
    let fitStyle: FitStyle?
    /// The size on screen: the recommended one until another is picked.
    let sizeLabel: String?
    @Query(sort: \WardrobeEntry.createdAt, order: .reverse) private var wardrobe: [WardrobeEntry]

    var body: some View {
        if let text {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .accessibilityIdentifier("decisionSummary")
        }
    }

    private var text: String? {
        guard let category, let label = sizeLabel ?? analysis.recommendedSize?.label,
              let size = analysis.sizes.first(where: { $0.label == label }) else { return nil }
        let values = spec?.chartKind == .garment
            ? spec?.sizes.first(where: { $0.label == label })?.values.mapValues(\.cm) : nil
        let favourite = wardrobe.first {
            $0.isReference == true && $0.category == WardrobeCategory(category) && !$0.measurements.isEmpty
        }?.measurements
        let parts = DecisionSummary.parts(size: size, category: category, fit: fitStyle ?? spec?.fitStyle ?? .regular,
                                          leg: spec?.legCut, sizeValues: values, favourite: favourite)
        guard !parts.isEmpty else { return nil }
        let line = parts.enumerated().map { i, part in part.text(capitalised: i == 0) }.joined(separator: " · ")
        return label == analysis.recommendedSize?.label ? line : "\(label): \(line)"
    }
}

extension DecisionSummary.Part {
    func text(capitalised: Bool) -> String {
        func named(_ title: String) -> String { capitalised ? title : title.lowercased(with: Locale.current) }
        switch self {
        case let .region(region, verdict):
            let name = named(region.title)
            switch verdict {
            case .ideal: return String(localized: "\(name) fits")
            case .slightlyLoose:
                return region == .hip || region == .thigh
                    ? String(localized: "\(name) roomy") : String(localized: "\(name) a little loose")
            case .loose: return String(localized: "\(name) loose")
            case .slightlyTight: return String(localized: "\(name) a little tight")
            case .tight: return String(localized: "\(name) tight")
            case .short: return String(localized: "\(name) short")
            case .long: return String(localized: "\(name) long")
            case .insufficientData: return String(localized: "\(name) unknown")
            }
        case let .versusFavourite(dimension, delta):
            let name = named(dimension.title)
            let cm = Int(abs(delta).rounded())
            if dimension.isLength {
                return delta > 0 ? String(localized: "\(name) \(cm) cm longer than your favourite")
                    : String(localized: "\(name) \(cm) cm shorter than your favourite")
            }
            return delta > 0 ? String(localized: "\(name) \(cm) cm wider than your favourite")
                : String(localized: "\(name) \(cm) cm narrower than your favourite")
        }
    }
}
