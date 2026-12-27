import Testing
@testable import BodyMeasurementEngine
import WearIQCore
import Foundation

@Suite struct TwoViewFeatureTests {
    static func rows(_ w: Double) -> ViewRows {
        ViewRows(widths: [.chest: Array(repeating: w, count: 7), .waist: Array(repeating: w, count: 7),
                          .hip: Array(repeating: w, count: 7)], top: 0.1, floor: 0.9)
    }
    let capture = TwoViewCapture(front: rows(30), side: rows(20), pitchDegrees: 5, verticalFOVDegrees: 74)

    @Test func orderAndEllipse() throws {
        let f = try #require(TwoViewGirthModel.features(capture, heightCm: 175, weightKg: 70, sex: .female)[.waist])
        #expect(f.count == TwoViewGirthModel.featureCount)
        #expect(abs(exp(f[0]) - 79.327) < 0.01)
        #expect(abs(f[13] - 2.0 / 3) < 1e-9)
        #expect(f[18] == 0.5 && f[23] == 1)
        let finite = f.allSatisfy(\.isFinite)
        #expect(finite)
    }

    @Test func missingRows() throws {
        var c = capture
        c.front.widths[.chest]![0] = nil
        c.side.widths[.hip]![3] = nil
        let out = TwoViewGirthModel.features(c, heightCm: 175, weightKg: 70, sex: .male)
        let chest = try #require(out[.chest])
        #expect(chest[1] == 0)
        #expect(out[.hip] == nil)
        #expect(chest[27] == 0)
    }

    @Test func noBasics() {
        #expect(TwoViewGirthModel.features(capture, heightCm: 0, weightKg: 70, sex: nil).isEmpty)
        #expect(TwoViewGirthModel.features(capture, heightCm: 175, weightKg: 0, sex: nil).isEmpty)
    }
}
