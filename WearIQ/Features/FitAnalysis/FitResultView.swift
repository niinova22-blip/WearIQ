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
    /// The analysis the screen was opened with.
    let original: FitAnalysis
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
    /// The result after a tape measurement taken on this screen.
    @State private var rechecked: FitAnalysis?
    @State private var showDetails = false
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
        original = analysis
        _selectedLabel = State(initialValue: analysis.recommendedSize?.label ?? analysis.ranked.first?.label ?? analysis.sizes.first?.label)
    }

    private var analysis: FitAnalysis { rechecked ?? original }

    private var selected: SizeFit? {
        analysis.sizes.first { $0.label == selectedLabel }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.m) {
                header
                if let personID { PersonBadge(personID: personID) }
                sizeHero
                verdict
                if case .between = analysis.recommendation {
                    BetweenSizesCard(analysis: analysis, spec: spec, category: category,
                                     personID: personID, productKey: productKey) { new in
                        rechecked = new
                        selectedLabel = new.recommendedSize?.label ?? new.ranked.first?.label ?? selectedLabel
                    }
                }
                if spec != nil, selectedLabel != nil {
                    Button {
                        showingAvatar = true
                    } label: {
                        Label("See it on my avatar", systemImage: "figure.stand")
                    }
                    .buttonStyle(.primary)
                }
                if !isSaved {
                    Label("Not saved and no scan used, because data was missing.", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                detailsToggle
                if showDetails { details }
            }
            .padding(Theme.Spacing.m)
        }
        .scrollDismissesKeyboard(.interactively)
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
        VStack(spacing: 2) {
            if let brand { Text(brand).font(.caption).foregroundStyle(.tertiary) }
            Text(productName ?? String(localized: "Garment")).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// The size in large thin figures; between two sizes, the better one first.
    @ViewBuilder
    private var sizeHero: some View {
        switch analysis.recommendation {
        case let .size(label, confidence):
            VStack(spacing: Theme.Spacing.xs) {
                Text(analysis.noSizeFits == nil ? String(localized: "Recommended size") : String(localized: "Nearest size"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                bigSize(Text(label).font(.numeral(112)))
                confidenceMeter(confidence)
            }
        case let .between(smaller, larger):
            let best = analysis.ranked.first?.label == larger ? larger : smaller
            let other = best == larger ? smaller : larger
            VStack(spacing: Theme.Spacing.xs) {
                Text("Recommended size")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                bigSize(Text(best).font(.numeral(112))
                        + Text(verbatim: " / \(other)").font(.numeral(32)).foregroundColor(.secondary))
            }
        case .insufficientData:
            Text(analysis.headline)
                .font(.title2.weight(.light))
                .multilineTextAlignment(.center)
        }
    }

    private func bigSize(_ text: Text) -> some View {
        text
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .scaleEffect(revealed ? 1 : 0.6)
            .opacity(revealed ? 1 : 0)
            .animation(.spring(response: 0.45, dampingFraction: 0.6), value: revealed)
            .accessibilityLabel(analysis.headline)
    }

    private func confidenceMeter(_ confidence: ConfidenceLevel) -> some View {
        let filled = switch confidence {
        case .low: 1
        case .medium: 2
        case .high: 3
        }
        return HStack(spacing: Theme.Spacing.s) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .fill(i < filled ? Theme.accentFill : Color.white.opacity(0.18))
                        .frame(width: 16, height: 3)
                }
            }
            .accessibilityHidden(true)
            Text(confidence.title).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var isInsufficient: Bool {
        if case .insufficientData = analysis.recommendation { return true }
        return false
    }

    /// One reason and the tag comparison, with the warnings that are never folded away.
    @ViewBuilder
    private var verdict: some View {
        // The better of the two between sizes; the recommended one otherwise.
        let best = analysis.recommendedSize ?? analysis.ranked.first
        Text(FitExplanation.reason(for: analysis, size: best, category: category ?? spec?.category))
            .font(.body.weight(.light))
            .foregroundStyle(analysis.noSizeFits == nil ? Color.primary : Theme.bad)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        // With no size fitting, the full text above already says it.
        if analysis.fromEstimates == true, analysis.noSizeFits == nil, !isInsufficient {
            Text(FitExplanation.estimatesSentence)
                .font(.footnote)
                .foregroundStyle(Theme.warning)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let tagSize, let recommended = analysis.recommendedSize?.label {
            Label(tagSize == recommended
                  ? String(localized: "The size on your tag, \(tagSize), is the right one.")
                  : String(localized: "Your tag says \(tagSize); \(recommended) should fit you better."),
                  systemImage: tagSize == recommended ? "checkmark.seal.fill" : "arrow.left.arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tagSize == recommended ? Theme.good : Theme.warning)
        }
    }

    private var detailsToggle: some View {
        Button {
            withAnimation { showDetails.toggle() }
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Text("Details")
                Image(systemName: showDetails ? "chevron.up" : "chevron.down")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("result.details")
    }

    @ViewBuilder
    private var details: some View {
        if analysis.sizes.count > 1 { sizePicker }
        if let selected { regionsCard(selected) }
        explanationCard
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

    private var explanationCard: some View {
        Card {
            DecisionSummaryLine(analysis: analysis, spec: spec, category: category, fitStyle: fitStyle,
                                sizeLabel: selectedLabel)
            Text(FitExplanation.text(for: analysis))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let equivalent = regionEquivalent {
                Label("In your size system: \(equivalent)", systemImage: "globe.europe.africa")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let chartNote {
                Label(chartNote, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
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
