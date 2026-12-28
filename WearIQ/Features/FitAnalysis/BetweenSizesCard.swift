import FitEngine
import Foundation
import SwiftData
import SwiftUI
import WearIQCore

/// Between two sizes: one tape measurement of a value not yet measured by hand settles
/// it. The check is run again here, without using a scan.
struct BetweenSizesCard: View {
    let analysis: FitAnalysis
    let spec: GarmentSpec?
    let category: GarmentCategory?
    let personID: UUID?
    let productKey: String?
    let onRecheck: (FitAnalysis) -> Void
    @Query(sort: \StoredBodyProfile.createdAt, order: .reverse) private var profiles: [StoredBodyProfile]
    @Environment(AppContainer.self) private var container
    @Environment(\.modelContext) private var modelContext
    @AppStorage("fitPreference") private var preference: FitPreference = .asDesigned
    @State private var text = ""
    @State private var error: String?
    @FocusState private var focused: Bool

    private var profile: BodyProfile? { profiles.of(personID).first?.profile }

    /// The first deciding measurement the chart gives and no tape has taken.
    private var dimension: BodyDimension? {
        guard let spec, let profile else { return nil }
        return FitExplanation.keyRegions(for: category ?? spec.category)
            .filter { region in
                analysis.sizes.contains { size in
                    size.region(region).map { $0.missing != .garmentMeasurement } ?? false
                }
            }
            .compactMap(\.dimension)
            .first { profile[$0]?.source != .manual }
    }

    var body: some View {
        if let dimension {
            Card {
                HStack(spacing: Theme.Spacing.s) {
                    Circle().fill(Theme.warning).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(analysis.recommendation.headline).font(.subheadline.weight(.semibold))
                }
                Text("Measure with a tape: \(dimension.title). Let's settle it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(dimension.howToMeasure)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                HStack(spacing: Theme.Spacing.s) {
                    HStack {
                        Text(dimension.title)
                        TextField(String("— cm"), text: $text)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($focused)
                            .accessibilityLabel(dimension.title)
                    }
                    .padding(.horizontal, Theme.Spacing.m)
                    .frame(minHeight: 54)
                    .glass()
                    Button("Add") { add(dimension) }
                        .buttonStyle(.ghost)
                        .frame(width: 90)
                        .disabled(text.isEmpty)
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.bad)
                }
            }
            // A value typed for one measurement must not be saved as the next one.
            .onChange(of: dimension) { _, _ in text = "" }
        }
    }

    /// Saves the tape value as a new profile, checks the garment again and updates the
    /// history. The coordinator is bypassed: settling a result is not a new check.
    private func add(_ dimension: BodyDimension) {
        guard let spec, let profile else { return }
        guard let cm = Double(text.replacingOccurrences(of: ",", with: ".")) else {
            error = String(localized: "Enter a number.")
            return
        }
        do {
            let model = MeasurementReviewModel(profile: profile, personID: personID)
            try model.setManual(dimension, cm: cm)
            let body = model.finalizedProfile()
            modelContext.insert(try StoredBodyProfile(profile: body, personID: personID))
            let new = container.fitEngine.analyze(body: body, garment: spec, preference: preference)
            if let key = productKey {
                let saved = FetchDescriptor<SavedAnalysis>(predicate: #Predicate { $0.productKey == key })
                if let item = try modelContext.fetch(saved).first, item.personID == personID {
                    item.analysisData = try JSONEncoder().encode(new)
                }
            }
            try modelContext.save()
            text = ""
            error = nil
            focused = false
            onRecheck(new)
        } catch let MeasurementReviewModel.EditError.outOfRange(range) {
            error = String(localized: "Enter a value between \(Int(range.lowerBound)) and \(Int(range.upperBound)) cm.")
        } catch {
            self.error = error.localizedDescription
        }
    }
}
