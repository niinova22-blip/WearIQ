import FitEngine
import Testing
import WearIQCore
@testable import WearIQ

@Suite struct FitReasonTests {
    private func region(_ r: FitRegion, _ verdict: FitVerdict) -> RegionFit {
        RegionFit(region: r, verdict: verdict, severity: verdict == .ideal ? .good : .minor,
                  estimatedOffsetCm: nil, probabilityIdeal: nil, confidence: .high, missing: nil)
    }

    private func size(_ label: String, _ regions: [RegionFit]) -> SizeFit {
        SizeFit(label: label, regions: regions, penalty: 0, hasCriticalData: true)
    }

    private func reason(_ analysis: FitAnalysis, _ size: SizeFit?) -> String {
        FitExplanation.reason(for: analysis, size: size, category: .tshirt)
    }

    @Test func fittingSizeSpeaksOfTheChest() {
        let m = size("M", [region(.waist, .ideal), region(.chest, .ideal)])
        let analysis = FitAnalysis(recommendation: .size(label: "M", confidence: .high), sizes: [m])
        #expect(reason(analysis, m) == region(.chest, .ideal).wearNote(category: .tshirt))
    }

    @Test func mismatchComesBeforeWhatFits() {
        let m = size("M", [region(.chest, .ideal), region(.waist, .slightlyTight)])
        let analysis = FitAnalysis(recommendation: .size(label: "M", confidence: .medium), sizes: [m])
        #expect(reason(analysis, m) == region(.waist, .slightlyTight).wearNote(category: .tshirt))
    }

    @Test func betweenSpeaksOfTheGivenSize() {
        let m = size("M", [region(.chest, .slightlyTight)])
        let l = size("L", [region(.chest, .slightlyLoose)])
        let analysis = FitAnalysis(recommendation: .between(smaller: "M", larger: "L"), sizes: [m, l])
        #expect(reason(analysis, l) == region(.chest, .slightlyLoose).wearNote(category: .tshirt))
    }

    @Test func noFitGivesTheWholeExplanation() {
        let m = size("M", [region(.chest, .tight)])
        var analysis = FitAnalysis(recommendation: .size(label: "M", confidence: .low), sizes: [m])
        analysis.noSizeFits = .chest
        #expect(reason(analysis, m) == FitExplanation.text(for: analysis))
    }

    @Test func insufficientDataGivesTheWholeExplanation() {
        let analysis = FitAnalysis(recommendation: .insufficientData(missing: [.chest]), sizes: [])
        #expect(reason(analysis, nil) == FitExplanation.text(for: analysis))
    }
}
