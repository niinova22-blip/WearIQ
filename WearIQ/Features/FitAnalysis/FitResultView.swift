import FitEngine
import OutfitRecommendationEngine
import ProductMeasurementParser
import StoreKit
import SwiftUI
import WearIQCore

struct FitResultView: View {
    let productName: String?
    let brand: String?
    let imageURL: URL?
    let pageURL: URL?
    let analysis: FitAnalysis
    var category: GarmentCategory?
    var fitStyle: FitStyle?
    /// What the size chart was based on (store, photo, standard sizes).
    var chartNote: String?
    /// The size the user already has (from the tag), compared with the recommendation.
    var tagSize: String?
    /// False for "insufficient data" results, which are shown but neither saved nor charged.
    let isSaved: Bool
    /// The garment's size chart, for comparing with the wardrobe.
    var spec: GarmentSpec?
    /// Fabric composition, for the fabric notes.
    var material: String?
    /// The saved analysis's key, for purchases made from it.
    var productKey: String?
    /// Whom it was checked for, when not the user.
    var personID: UUID?
    @State private var revealed = false
    @State private var showingAvatar = false

    @State private var selectedLabel: String?
    @State private var addingToWardrobe = false
    @State private var showPaywall = false
    @Environment(AppContainer.self) private var container
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview

    init(saved: SavedAnalysis) {
        self.init(productName: saved.productName, brand: saved.brand, imageURL: saved.imageURL,
                  pageURL: saved.pageURL, analysis: saved.analysis ?? FitAnalysis(recommendation: .insufficientData(missing: []), sizes: []),
                  isSaved: true, category: saved.spec?.category, fitStyle: saved.spec?.fitStyle, spec: saved.spec,
                  material: saved.material)
        productKey = saved.productKey
        personID = saved.personID
    }

    init(productName: String?, brand: String?, imageURL: URL?, pageURL: URL?, analysis: FitAnalysis, isSaved: Bool,
         category: GarmentCategory? = nil, fitStyle: FitStyle? = nil, chartNote: String? = nil, tagSize: String? = nil,
         spec: GarmentSpec? = nil, material: String? = nil, productKey: String? = nil, personID: UUID? = nil) {
        self.spec = spec
        self.productKey = productKey
        self.personID = personID
        self.material = material
        self.chartNote = chartNote
        self.tagSize = tagSize
        self.isSaved = isSaved
        self.category = category
        self.fitStyle = fitStyle
        self.productName = productName
        self.brand = brand
        self.imageURL = imageURL
        self.pageURL = pageURL
        self.analysis = analysis
        _selectedLabel = State(initialValue: analysis.recommendedSize?.label ?? analysis.ranked.first?.label ?? analysis.sizes.first?.label)
    }

    private var selected: SizeFit? {
        analysis.sizes.first { $0.label == selectedLabel }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.m) {
                header
                if let personID { PersonBadge(personID: personID) }
                recommendationCard
                if analysis.sizes.count > 1 { sizePicker }
                if let selected { regionsCard(selected) }
                if spec != nil, selectedLabel != nil {
                    Button {
                        showingAvatar = true
                    } label: {
                        Label("See it on my avatar", systemImage: "figure.stand")
                    }
                    .buttonStyle(.primary)
                }
                ReturnRiskCard(analysis: analysis, size: selectedLabel, category: category, productName: productName)
                StyleFitCard(spec: spec, analysis: analysis)
                BrandNoteView(brand: brand, category: category, recommended: analysis.recommendedSize?.label)
                CutCard(spec: spec, analysis: analysis)
                FabricCard(material: material, category: category, productName: productName, selected: selected)
                ReferenceFitCard(category: category, spec: spec)
                WardrobeComparisonCard(category: category, spec: spec, sizeLabel: selectedLabel)
                actions
                if isSaved, let label = selectedLabel {
                    PurchaseFeedbackCard(brand: brand, productName: productName, category: category,
                                         sizes: analysis.sizes.map(\.label), size: label,
                                         recommended: analysis.recommendedSize?.label, productKey: productKey)
                        .id(label)
                }
            }
            .padding(Theme.Spacing.m)
        }
        .background(Theme.screenBackground)
        .floatingTabBar()
        .onAppear {
            guard !revealed else { return }
            revealed = true
            if case .size = analysis.recommendation {
                AppSounds.shared.play(.success)
                if isSaved, ReviewPrompt.countResult() {
                    // After the result has been read, not over it as it appears.
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        requestReview()
                    }
                }
            }
        }
        .sensoryFeedback(.success, trigger: revealed) { _, now in now && analysis.recommendedSize != nil }
        .navigationTitle("Fit analysis")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addingToWardrobe) {
            WardrobeItemEditor(prefill: .init(
                name: productName, brand: brand, size: selected?.label,
                category: category.map { WardrobeCategory($0) }, fitStyle: fitStyle,
                fitScore: selected?.fitScore, imageURL: imageURL,
                measurements: spec?.chartKind == .garment
                    ? spec?.sizes.first(where: { $0.label == selected?.label })?.values.mapValues(\.cm) : nil))
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .fullScreenCover(isPresented: $showingAvatar) {
            if let spec, let label = selectedLabel {
                AvatarFitView(analysis: analysis, spec: spec, sizeLabel: label, material: material, productName: productName,
                              imageURL: imageURL, personID: personID)
            }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.m) {
            AsyncImage(url: imageURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "tshirt").font(.largeTitle).foregroundStyle(.secondary)
            }
            .frame(width: 88, height: 110)
            .background(Theme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let brand { Text(brand).font(.subheadline).foregroundStyle(.secondary) }
                Text(productName ?? String(localized: "Garment")).font(.headline)
            }
            Spacer()
        }
    }

    /// The recommended size as the user's size system writes it ("TR 38" for a store's
    /// "US 6"), when the store writes it differently. Profile → Size system.
    private var regionEquivalent: String? {
        guard let category, let label = analysis.recommendedSize?.label else { return nil }
        let region = SizeRegionSetting.current
        let audience: GarmentAudience? = switch BodySex(rawValue: UserDefaults.standard.string(forKey: "bodySex") ?? "") {
        case .female?: .women
        case .male?: .men
        case nil: nil
        }
        guard let size = SizeSystems.equivalent(of: label, storeLabels: analysis.sizes.map(\.label), category: category,
                                                audience: audience, region: region, productName: productName) else { return nil }
        return "\(region.code) \(size)"
    }

    /// Big recommended size up front, the explanation underneath.
    private var recommendationCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .center, spacing: Theme.Spacing.m) {
                if case let .size(label, _) = analysis.recommendation {
                    Text(label)
                        .font(.system(size: 44, weight: .bold, design: .serif))
                        .scaleEffect(revealed ? 1 : 0.6)
                        .opacity(revealed ? 1 : 0)
                        .animation(.spring(response: 0.45, dampingFraction: 0.6), value: revealed)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 92, height: 92)
                        .background(Theme.accentFill, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(analysis.headline)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    if case let .size(_, confidence) = analysis.recommendation {
                        Label(confidence.title, systemImage: "gauge.with.dots.needle.67percent")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if let equivalent = regionEquivalent {
                        Label("In your size system: \(equivalent)", systemImage: "globe.europe.africa")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            DecisionSummaryLine(analysis: analysis, spec: spec, category: category, fitStyle: fitStyle,
                                sizeLabel: selectedLabel)
            if let tagSize, let recommended = analysis.recommendedSize?.label {
                Label(tagSize == recommended
                      ? String(localized: "The size on your tag, \(tagSize), is the right one.")
                      : String(localized: "Your tag says \(tagSize); \(recommended) should fit you better."),
                      systemImage: tagSize == recommended ? "checkmark.seal.fill" : "arrow.left.arrow.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tagSize == recommended ? Theme.good : Theme.warning)
            }
            Text(FitExplanation.text(for: analysis))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let chartNote {
                Label(chartNote, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Theme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .transition(.scale(scale: 0.96).combined(with: .opacity))
    }

    private var sizePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(analysis.sizes, id: \.label) { size in
                    let isRecommended = size.label == analysis.recommendedSize?.label
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selectedLabel = size.label }
                    } label: {
                        VStack(spacing: 2) {
                            Text(size.label).font(.headline)
                            if isRecommended {
                                Image(systemName: "star.fill").font(.caption2)
                            }
                        }
                        .frame(minWidth: 52, minHeight: 48)
                        .padding(.horizontal, Theme.Spacing.s)
                        .background {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(selectedLabel == size.label ? AnyShapeStyle(Theme.accentFill) : AnyShapeStyle(Theme.cardBackground))
                        }
                        .foregroundStyle(selectedLabel == size.label ? Theme.onAccent : .primary)
                    }
                    .accessibilityLabel(isRecommended ? Text("Size \(size.label), recommended") : Text("Size \(size.label)"))
                    .accessibilityAddTraits(selectedLabel == size.label ? .isSelected : [])
                }
            }
        }
    }

    private func regionsCard(_ size: SizeFit) -> some View {
        Card {
            Text("Size \(size.label), region by region").font(.headline)
            if spec?.chartKind == .body {
                Label("Based on the body size guide. Exact garment room is unknown.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            let shown = size.regions.filter { $0.missing != .garmentMeasurement }
            let notInChart = size.regions.filter { $0.missing == .garmentMeasurement }.map(\.region.title)
            ForEach(shown, id: \.region) { region in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(region.region.title, systemImage: region.severity.symbol)
                            .foregroundStyle(region.severity.color)
                        Spacer()
                        Text(region.verdictTitle).multilineTextAlignment(.trailing)
                    }
                    .font(.subheadline.weight(.semibold))
                    Text(region.wearNote(category: category))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            if shown.contains(where: { $0.easeInterval95Cm != nil }) {
                DisclosureGroup("Measurement details") {
                    ForEach(shown, id: \.region) { region in
                        if let range = region.easeInterval95Cm {
                            let low = String(format: "%+.0f", floor(range.lowerBound))
                            let high = String(format: "%+.0f", ceil(range.upperBound))
                            LabeledContent(region.region.title) {
                                Text("Garment minus body · 95% estimate \(low) to \(high) cm")
                            }
                            .font(.footnote)
                        }
                    }
                }
            }
            if !notInChart.isEmpty {
                Text("The store gives no \(notInChart.joined(separator: ", ").lowercased()) measurement for this garment.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: Theme.Spacing.s) {
            if let pageURL {
                Button("Open product page") { openURL(pageURL) }
                    .buttonStyle(.primary)
            }
            if isSaved {
                TrackProductButton(pageURL: pageURL, productName: productName, imageURL: imageURL, size: selectedLabel)
                    .padding(.top, Theme.Spacing.s)
                Button {
                    if container.isPremium { addingToWardrobe = true } else { showPaywall = true }
                } label: {
                    Label("Add to wardrobe", systemImage: container.isPremium ? "tshirt" : "crown.fill")
                }
                .padding(.top, Theme.Spacing.s)
            }
            if !isSaved {
                Label("Not saved and no scan used, because data was missing.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !container.isPremium {
                // What's left today, and that a page that couldn't be read cost nothing.
                Label("\(container.quota.remaining()) free scans left today", systemImage: "ticket")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("remainingChecks")
                Text("Products that can't be read never use a check.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
