import Foundation
import Testing
@testable import FitEngine
import WearIQCore

private func m(_ cm: Double, _ u: Double = 0.5) -> MeasuredValue {
    MeasuredValue(cm: cm, uncertaintyCm: u, source: .manual)
}

private let body = BodyProfile(values: [
    .height: m(178), .shoulderWidth: m(46), .armLength: m(63), .chest: m(100),
    .waist: m(86), .torsoLength: m(48), .hip: m(100), .thigh: m(58), .inseam: m(81), .outseam: m(106),
])

private func shirt(_ sizes: [(String, Double, Double, Double, Double, Double)],
                   fit: FitStyle = .regular, stretch: FabricStretch = .none) -> GarmentSpec {
    GarmentSpec(category: .shirt, fitStyle: fit, stretch: stretch, chartKind: .garment, sizes: sizes.map {
        SizeEntry(label: $0.0, values: [.chest: m($0.1), .shoulderWidth: m($0.2), .sleeveLength: m($0.3),
                                        .bodyLength: m($0.4), .waist: m($0.5)])
    })
}

private let regularShirt = shirt([
    ("S", 104, 44, 63, 70, 96),
    ("M", 112, 46.5, 65.5, 73, 104),
    ("L", 120, 49, 68, 76, 112),
])

@Suite struct SizeComparison {
    @Test func recommendsSizeWithIdealChestAndShoulder() {
        let a = FitEngine().analyze(body: body, garment: regularShirt)
        guard case let .size(label, _) = a.recommendation else { Issue.record("\(a.recommendation)"); return }
        #expect(label == "M")
        let mFit = a.sizes[1]
        #expect(mFit.region(.chest)?.verdict == .ideal)
        #expect(mFit.region(.shoulder)?.verdict == .ideal)
        #expect(mFit.region(.sleeve)?.verdict == .ideal)
    }

    @Test func smallerSizeIsTightInChest() {
        let a = FitEngine().analyze(body: body, garment: regularShirt)
        let s = a.sizes[0]
        #expect(s.region(.chest)?.verdict == .tight) // ease 4 vs. min 9 → 5 cm short of room
        #expect(s.region(.chest)?.severity == .major)
        #expect(s.penalty > a.sizes[1].penalty)
    }

    @Test func largerSizeIsLooseAndSleeveLong() {
        let a = FitEngine().analyze(body: body, garment: shirt([("XL", 130, 52, 71, 79, 122)]))
        let xl = a.sizes[0]
        #expect(xl.region(.chest)?.verdict == .loose)
        #expect(xl.region(.sleeve)?.verdict == .long)
        let offset = try! #require(xl.region(.sleeve)?.estimatedOffsetCm)
        #expect(offset.contains(4)) // 71 - 63 = 8 ease, 4 over the 1...4 range
    }

    @Test func rankedPutsRecommendedFirst() {
        let a = FitEngine().analyze(body: body, garment: regularShirt)
        #expect(a.ranked.first?.label == "M")
    }

    @Test func closeNeighboursAreReportedAsBetweenSizes() {
        // Two sizes 1 cm apart in chest, both comfortably ideal → genuine tie.
        let g = shirt([("M", 112, 46, 65, 73, 104), ("M+", 113, 46.5, 65.5, 73.5, 105)])
        let a = FitEngine().analyze(body: body, garment: g)
        #expect(a.recommendation == .between(smaller: "M", larger: "M+"))
    }
}

@Suite struct TightAndLooseScenarios {
    @Test func stretchFabricMakesSnugSizeAcceptable() {
        let tightChest = shirt([("S", 98, 45, 63, 70, 92)], fit: .slim)
        let rigid = FitEngine().analyze(body: body, garment: tightChest).sizes[0].region(.chest)!
        let stretchy = FitEngine().analyze(body: body, garment: shirt([("S", 98, 45, 63, 70, 92)], fit: .slim, stretch: .high))
            .sizes[0].region(.chest)!
        #expect(rigid.verdict == .tight)
        #expect(stretchy.verdict == .ideal)
    }

    @Test func preferenceShiftsVerdict() {
        // Ease 16 sits at the top of the regular range.
        let g = shirt([("L", 116, 47, 65, 73, 104)])
        let snug = FitEngine().analyze(body: body, garment: g, preference: .snugger).sizes[0].region(.chest)!
        let loose = FitEngine().analyze(body: body, garment: g, preference: .looser).sizes[0].region(.chest)!
        #expect(snug.verdict == .slightlyLoose)
        #expect(loose.verdict == .ideal)
    }

    @Test func pantsWaistAndInseam() {
        let pants = GarmentSpec(category: .pants, chartKind: .garment, sizes: [
            SizeEntry(label: "32", values: [.waist: m(84), .hip: m(106), .thigh: m(64), .inseam: m(86)]),
            SizeEntry(label: "34", values: [.waist: m(88), .hip: m(110), .thigh: m(66), .inseam: m(86)]),
        ])
        let a = FitEngine().analyze(body: body, garment: pants)
        #expect(a.sizes[0].region(.waist)?.verdict == .slightlyTight)
        #expect(a.sizes[1].region(.waist)?.verdict == .ideal)
        #expect(a.sizes[1].region(.inseam)?.verdict == .long) // +5 vs. max +1
        #expect(a.recommendedSize?.label == "34")
    }

    /// A skirt is sized by its waist and has to pass the hips; it has no legs to judge.
    @Test func skirtWaistAndHips() {
        let skirt = GarmentSpec(category: .skirt, chartKind: .garment, sizes: [
            SizeEntry(label: "38", values: [.waist: m(79), .hip: m(102), .bodyLength: m(55)]),
            SizeEntry(label: "40", values: [.waist: m(87), .hip: m(108), .bodyLength: m(56)]),
        ])
        let a = FitEngine().analyze(body: body, garment: skirt)
        #expect(Set(a.sizes[0].regions.map(\.region)) == [.waist, .hip])
        #expect(a.sizes[0].region(.waist)?.verdict == .tight)
        #expect(a.recommendedSize?.label == "40")
    }

    /// A coat is cut to go over other clothes: a chest that would be loose in a shirt fits.
    @Test func coatIsRoomierThanAShirt() {
        func spec(_ c: GarmentCategory) -> GarmentSpec {
            GarmentSpec(category: c, chartKind: .garment, sizes: [SizeEntry(label: "M", values: [.chest: m(120)])])
        }
        let shirt = FitEngine().analyze(body: body, garment: spec(.shirt)).sizes[0].region(.chest)?.verdict
        let coat = FitEngine().analyze(body: body, garment: spec(.coat)).sizes[0].region(.chest)?.verdict
        #expect(shirt != .ideal)
        #expect(coat == .ideal)
    }
}

@Suite struct MissingData {
    @Test func noRecommendationWithoutCriticalGarmentData() {
        let g = GarmentSpec(category: .shirt, chartKind: .garment, sizes: [
            SizeEntry(label: "M", values: [.sleeveLength: m(65)]),
        ])
        let a = FitEngine().analyze(body: body, garment: g)
        #expect(a.recommendation == .insufficientData(missing: [.chest]))
        #expect(a.sizes[0].region(.chest)?.missing == .garmentMeasurement)
        #expect(a.sizes[0].region(.chest)?.severity == .unknown)
    }

    @Test func noRecommendationWithoutCriticalBodyData() {
        var b = body
        b[.chest] = nil
        let a = FitEngine().analyze(body: b, garment: regularShirt)
        guard case .insufficientData = a.recommendation else { Issue.record("expected insufficientData"); return }
        #expect(a.sizes[1].region(.chest)?.missing == .bodyMeasurement)
    }

    @Test func missingNonCriticalRegionsLowerConfidence() {
        let g = GarmentSpec(category: .shirt, chartKind: .garment, sizes: [
            SizeEntry(label: "M", values: [.chest: m(112)]),
        ])
        guard case let .size(_, confidence) = FitEngine().analyze(body: body, garment: g).recommendation else {
            Issue.record("expected size"); return
        }
        #expect(confidence == .low)
    }
}

@Suite struct Uncertainty {
    @Test func uncertaintyIsDirectional() throws {
        var garment = regularShirt
        garment.sizes[1].values[.chest] = m(108.9, 16)
        let analysis = FitEngine().analyze(body: body, garment: garment)
        let chest = try #require(analysis.sizes[1].region(.chest))
        let below = try #require(chest.probabilityBelowRange)
        let above = try #require(chest.probabilityAboveRange)
        let ideal = try #require(chest.probabilityIdeal)
        #expect(abs(below + above + ideal - 1) < 1e-10)
        #expect(ideal < 0.2)
        #expect(below > 0.5 && below < 0.51)
        #expect(chest.confidence == .low)
        #expect(chest.estimatedOffsetCm == nil)
    }

    @Test func physicalEaseCombinesBothErrorsAndDoesNotLeakIntoBodyCharts() throws {
        var person = body
        person[.chest] = m(100, 3)
        var garment = regularShirt
        garment.sizes[1].values[.chest] = m(112, 4)
        let analysis = FitEngine().analyze(body: person, garment: garment)
        let interval = try #require(analysis.sizes[1].region(.chest)?.easeInterval95Cm)
        #expect(abs(interval.lowerBound - 2.2) < 1e-9)
        #expect(abs(interval.upperBound - 21.8) < 1e-9)
        let encoded = try JSONEncoder().encode(analysis)
        #expect(try JSONDecoder().decode(FitAnalysis.self, from: encoded) == analysis)
        garment.chartKind = .body
        let guide = FitEngine().analyze(body: person, garment: garment)
        #expect(guide.sizes[1].region(.chest)?.easeInterval95Cm == nil)
    }

    @Test func exactBoundaryIsInclusiveWithoutNoise() {
        var person = body
        person[.chest] = m(100, 0)
        var garment = regularShirt
        garment.sizes[1].values[.chest] = m(109, 0)
        let fit = FitEngine().analyze(body: person, garment: garment).sizes[1].region(.chest)
        #expect(fit?.probabilityIdeal == 1)
        #expect(fit?.confidence == .high)
    }

    @Test func missingSleeveDoesNotGiveFreePoints() {
        var garment = shirt([("S", 107, 46, 65, 73, 104), ("M", 112, 46, 72, 73, 104)])
        garment.sizes[0].values[.sleeveLength] = nil
        let analysis = FitEngine().analyze(body: body, garment: garment)
        #expect(analysis.sizes[0].region(.sleeve)?.missing == .garmentMeasurement)
        #expect(analysis.sizes[0].region(.sleeve)?.easeCm == nil)
        #expect(analysis.ranked.first?.label == "M")
        #expect(analysis.recommendation == .size(label: "M", confidence: .medium))
    }

    @Test func historyWithoutIntervalsStillLoads() throws {
        let data = Data(#"{"label":"M","penalty":0,"hasCriticalData":true,"regions":[{"region":"chest","verdict":"ideal","severity":"good","confidence":"high","easeCm":12}]}"#.utf8)
        let old = try JSONDecoder().decode(SizeFit.self, from: data)
        let chest = try #require(old.region(.chest))
        #expect(chest.easeCm == 12)
        #expect(chest.easeInterval95Cm == nil)
        #expect(chest.probabilityBelowRange == nil)
    }

    @Test func invalidValuesAndUnknownSizeDoNotInheritCertainty() {
        var garment = regularShirt
        garment.sizes[0].values[.chest] = m(.nan)
        garment.sizes[2].values[.chest] = m(120, .infinity)
        let analysis = FitEngine().analyze(body: body, garment: garment)
        #expect(analysis.recommendation == .size(label: "M", confidence: .medium))
        #expect(analysis.ranked.count == 1)
        for size in ["S", "L", "unknown"] {
            let risk = ReturnRisk.assess(analysis, size: size, category: .shirt, productName: nil)
            #expect(risk.level == .high)
            #expect(risk.reasons.contains(.insufficientData))
        }
    }

    @Test func largeBodyUncertaintyLowersRegionConfidence() {
        var fuzzy = body
        fuzzy[.chest] = MeasuredValue(cm: 100, uncertaintyCm: 6, source: .scan)
        let precise = FitEngine().analyze(body: body, garment: regularShirt).sizes[1].region(.chest)!
        let unsure = FitEngine().analyze(body: fuzzy, garment: regularShirt).sizes[1].region(.chest)!
        #expect(precise.confidence == .high)
        #expect(unsure.confidence < precise.confidence)
        #expect(unsure.probabilityIdeal! < precise.probabilityIdeal!)
    }

    @Test func expectedPenaltyGrowsWithUncertaintyNearBoundary() {
        let rule = EaseTable.rules(for: .shirt, fit: .regular).first { $0.region == .chest }!
        let atEdge = FitEngine.expectedPenalty(ease: 9.5, sigma: 0, range: rule.ease, rule: rule)
        let fuzzy = FitEngine.expectedPenalty(ease: 9.5, sigma: 4, range: rule.ease, rule: rule)
        #expect(atEdge == 0)
        #expect(fuzzy > 0)
    }

    @Test func bodyChartUsesTolerance() {
        let g = GarmentSpec(category: .shirt, chartKind: .body, sizes: [
            SizeEntry(label: "M", values: [.chest: MeasuredValue(cm: 100, uncertaintyCm: 2, source: .manual)]),
            SizeEntry(label: "L", values: [.chest: MeasuredValue(cm: 108, uncertaintyCm: 2, source: .manual)]),
        ])
        let a = FitEngine().analyze(body: body, garment: g)
        #expect(a.sizes[0].region(.chest)?.verdict == .ideal)
        // A size for a body 8 cm bigger: its ±2 cm is the brand's drift (doubt), not
        // room, so that is a size too big, not "slightly" loose.
        #expect(a.sizes[1].region(.chest)?.verdict == .loose)
        #expect(a.recommendedSize?.label == "M")
    }
}

/// Trousers are sized by the waist: hips a few cm smaller than the size's are room.
@Suite struct TrouserHipRoomTests {
    @Test func hipRoomDoesNotBeatTheWaist() {
        // 173 cm man from the device scan: waist 83.5, hips 89.
        var body = BodyProfile()
        body[.waist] = MeasuredValue(cm: 83.5, uncertaintyCm: 3, source: .scan)
        body[.hip] = MeasuredValue(cm: 89, uncertaintyCm: 3, source: .scan)
        func size(_ label: String, waist: Double, hip: Double) -> SizeEntry {
            SizeEntry(label: label, values: [.waist: MeasuredValue(cm: waist, uncertaintyCm: 3, source: .manual),
                                             .hip: MeasuredValue(cm: hip, uncertaintyCm: 3, source: .manual)])
        }
        let spec = GarmentSpec(category: .pants, chartKind: .body,
                               sizes: [size("30", waist: 76.2, hip: 93), size("32", waist: 81.3, hip: 98), size("34", waist: 86.4, hip: 103)])
        let analysis = FitEngine().analyze(body: body, garment: spec)
        let s32 = analysis.sizes.first { $0.label == "32" }!
        let hip = s32.regions.first { $0.region == .hip }!
        #expect(hip.severity != .major)
        #expect(analysis.recommendedSize?.label == "32" || analysis.recommendation == .between(smaller: "32", larger: "34"))
    }
}

@Suite struct ScannedShoulders {
    /// A scan measures the straight distance between the shoulder bones; the chart's
    /// shoulder runs over the back. A 41.6 cm biacromial breadth is a 45 cm shoulder.
    @Test func scannedShoulderIsComparedOverTheBack() {
        var scanned = body
        scanned[.shoulderWidth] = MeasuredValue(cm: 41.6, uncertaintyCm: 1, source: .scan)
        let a = FitEngine().analyze(body: scanned, garment: regularShirt)
        let s = a.sizes[1].region(.shoulder)!
        #expect(s.verdict == .ideal)
        #expect(abs(s.easeCm! - (46.5 - 41.6 * 1.085)) < 0.01)
        // Typed in with a tape it is taken as it is.
        #expect(FitEngine.acrossBack(m(46)).cm == 46)
    }
}

/// Honest advice: a body beyond the chart is told no size fits; advice from height and
/// weight alone is never sure.
@Suite struct HonestAdvice {
    static func shirt() -> GarmentSpec {
        GarmentSpec(category: .shirt, chartKind: .garment, sizes: ["S", "M", "L"].enumerated().map { i, l in
            SizeEntry(label: l, values: [.chest: MeasuredValue(cm: 100 + Double(i) * 6, uncertaintyCm: 0.5, source: .manual)])
        })
    }

    @Test func bodyBeyondTheChartIsToldSo() {
        var body = BodyProfile(values: [.chest: MeasuredValue(cm: 125, uncertaintyCm: 1, source: .manual)])
        var a = FitEngine().analyze(body: body, garment: Self.shirt())
        #expect(a.noSizeFits == .chest)
        #expect(a.recommendation == .size(label: "L", confidence: .low))
        body[.chest] = MeasuredValue(cm: 97, uncertaintyCm: 1, source: .manual)
        a = FitEngine().analyze(body: body, garment: Self.shirt())
        #expect(a.noSizeFits == nil)
    }

    @Test func estimatesAreNeverSure() {
        let body = BodyProfile(values: [.chest: MeasuredValue(cm: 94, uncertaintyCm: 0.3, source: .estimated)])
        let a = FitEngine().analyze(body: body, garment: Self.shirt())
        #expect(a.fromEstimates == true)
        if case let .size(_, c) = a.recommendation { #expect(c <= .medium) }
    }

    /// A chest that won't close isn't made up for by the rest: the size that fits at the
    /// chest wins over one with better sleeves.
    @Test func fitWhereItMattersComesFirst() {
        let g = GarmentSpec(category: .sweater, chartKind: .garment, sizes: [
            SizeEntry(label: "S", values: [.chest: MeasuredValue(cm: 103, uncertaintyCm: 0.5, source: .manual),
                                           .sleeveLength: MeasuredValue(cm: 62, uncertaintyCm: 0.5, source: .manual),
                                           .waist: MeasuredValue(cm: 100, uncertaintyCm: 0.5, source: .manual)]),
            SizeEntry(label: "M", values: [.chest: MeasuredValue(cm: 111, uncertaintyCm: 0.5, source: .manual),
                                           .sleeveLength: MeasuredValue(cm: 64, uncertaintyCm: 0.5, source: .manual),
                                           .waist: MeasuredValue(cm: 112, uncertaintyCm: 0.5, source: .manual)]),
        ])
        let body = BodyProfile(values: [.chest: MeasuredValue(cm: 102.5, uncertaintyCm: 1, source: .manual),
                                        .waist: MeasuredValue(cm: 80, uncertaintyCm: 1, source: .manual),
                                        .armLength: MeasuredValue(cm: 59, uncertaintyCm: 1, source: .manual)])
        let a = FitEngine().analyze(body: body, garment: g)
        #expect(a.sizes[0].region(.chest)?.verdict == .tight)
        #expect(a.recommendedSize?.label == "M")
        #expect(a.ranked.first?.label == "M")
    }
}
