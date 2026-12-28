import Testing
@testable import BodyMeasurementEngine
import WearIQCore
import Foundation

@Suite struct TwoViewFeatureTests {
    static let height = 175.0, pitch = -4.0, fov = 74.0

    /// A flat board `width` cm wide, `shift` cm off the centre column, standing 2.5 m from a
    /// camera 1.1 m up that looks `pitch` degrees up, as the picture shows it.
    static func board(_ width: (Double) -> Double, shift: Double = 0) -> StillFrame {
        let focal = 0.5 / tan(fov * .pi / 360), p = pitch * .pi / 180
        /// Picture row and picture heights per metre at a height on the board (m).
        func see(_ h: Double) -> (y: Double, perMetre: Double) {
            let dy = h - 1.1, depth = 2.5 * cos(p) + dy * sin(p), up = dy * cos(p) - 2.5 * sin(p)
            return (0.5 - focal * up / depth, focal / depth)
        }
        let top = see(height / 100 + TwoViewGirthModel.hair).y, floor = see(0).y
        let edges = TwoViewGirthModel.rows.map { row -> (left: Double, right: Double)? in
            let y = top + row * (floor - top)
            var lo = 0.0, hi = 2.0
            for _ in 0..<60 { let m = (lo + hi) / 2; if see(m).y > y { lo = m } else { hi = m } }
            let k = see(lo).perMetre / (floor - top) / 100, w = width(lo / (height / 100))
            return ((shift - w / 2) * k, (shift + w / 2) * k)
        }
        return StillFrame(edges: edges, top: top, floor: floor)
    }

    static func capture(front: [StillFrame], side: [StillFrame], right: Bool = true) -> TwoViewCapture {
        TwoViewCapture(front: front, side: side, sideFacesRight: right, levelRatios: [.chest: 0.72, .waist: 0.6, .hip: 0.5],
                       pitchDegrees: pitch, verticalFOVDegrees: fov)
    }
    let plain = capture(front: [board { _ in 30 }], side: [board { _ in 20 }])

    @Test func undoesTheCamera() throws {
        // 30 cm at the hip to 40 cm at the chest: the same heights and widths come back.
        let frame = Self.board { 30 + 40 * ($0 - 0.5) }
        let camera = try #require(TwoViewGirthModel.Camera(frame, pitchDegrees: Self.pitch, verticalFOVDegrees: Self.fov, heightCm: Self.height))
        #expect(abs(camera.distance - 2.5) < 1e-3 && abs(camera.height - 1.1) < 1e-3)
        let outline = try #require(TwoViewGirthModel.outline(frame, camera: camera, heightCm: Self.height))
        for (h, e) in zip(TwoViewGirthModel.grid, outline) { #expect(abs(e.right - e.left - (30 + 40 * (h - 0.5))) < 0.05) }
    }

    @Test func order() throws {
        let f = try #require(TwoViewGirthModel.features(plain, heightCm: Self.height, weightKg: 70, sex: .female)[.waist])
        #expect(f.count == TwoViewGirthModel.featureCount)
        #expect(abs(exp(f[0]) - 79.327) < 0.02)
        #expect(abs(exp(f[1]) - 30) < 0.01 && abs(exp(f[30]) - 20) < 0.01)
        #expect(abs(f[59] - 7.2) < 1e-9 && abs(f[60] - 6) < 1e-9 && abs(f[61] - 5) < 1e-9)
        #expect(abs(f[62] - 2.5) < 1e-3 && abs(f[63] - 1.1) < 1e-3 && f[64] == -0.4)
        #expect(f[65] == 1.75 && f[68] == 1 && f[69] == 0.74)
        #expect(f[74...].allSatisfy { abs($0) < 1e-6 })
    }

    @Test func burstOutvotesASpilledMask() throws {
        let good = Self.board { _ in 30 }, spilled = Self.board { _ in 36 }
        let one = try #require(StillFrame.median([good, spilled, good]))
        for (a, b) in zip(one.edges, good.edges) { #expect(abs(a!.left - b!.left) < 1e-9 && abs(a!.right - b!.right) < 1e-9) }
        #expect(StillFrame.median([]) == nil)
    }

    /// Whichever way the person turned, forward is the same sign.
    @Test func sideIsOrientedForward() throws {
        func belly(_ s: Double) -> StillFrame {
            var f = Self.board { _ in 20 }
            for i in 10..<20 { f.edges[i] = (f.edges[i]!.left + s * 0.01, f.edges[i]!.right + s * 0.01) }
            return f
        }
        let r = try #require(TwoViewGirthModel.features(Self.capture(front: [Self.board { _ in 30 }], side: [belly(1)]), heightCm: 175, weightKg: 70, sex: nil)[.hip])
        let l = try #require(TwoViewGirthModel.features(Self.capture(front: [Self.board { _ in 30 }], side: [belly(-1)], right: false),
                                                        heightCm: 175, weightKg: 70, sex: nil)[.hip])
        #expect(zip(r, l).allSatisfy { abs($0 - $1) < 1e-9 })
        #expect(r[74...].max()! > 0.1)
    }

    @Test func missingRowsAndBasics() {
        var c = plain
        c.side[0].edges[4] = nil
        #expect(TwoViewGirthModel.features(c, heightCm: Self.height, weightKg: 70, sex: .male).count == 3)
        for i in 4..<14 { c.side[0].edges[i] = nil }
        #expect(TwoViewGirthModel.features(c, heightCm: Self.height, weightKg: 70, sex: .male).isEmpty)
        c = plain
        c.levelRatios[.waist] = nil
        #expect(TwoViewGirthModel.features(c, heightCm: Self.height, weightKg: 70, sex: .male).isEmpty)
        #expect(TwoViewGirthModel.features(plain, heightCm: 0, weightKg: 70, sex: nil).isEmpty)
        #expect(TwoViewGirthModel.features(plain, heightCm: 175, weightKg: 0, sex: nil).isEmpty)
    }

    /// A steady turn's angles from the shoulders' span, blind near the side as the skeleton is.
    @Test func anglesWhileTurning() throws {
        let truth = (0..<20).map { 90 * Double($0) / 19 }
        let spans: [Double?] = truth.map { max(0.27, cos($0 * .pi / 180)) }
        let seconds = truth.indices.map { 7 + 0.1 * Double($0) }
        let got = try #require(TwoViewGirthModel.angles(spans, seconds: seconds))
        #expect(zip(truth, got).allSatisfy { abs($0 - $1) < 3 })
        // A shoulder missed now and then, or a picture dropped, doesn't move the others.
        var some = spans
        for i in [0, 6, 11, 18, 19] { some[i] = nil }
        #expect(zip(truth, try #require(TwoViewGirthModel.angles(some, seconds: seconds))).allSatisfy { abs($0 - $1) < 3 })
        let kept = truth.indices.filter { $0 != 5 && $0 != 9 }
        let fewer = try #require(TwoViewGirthModel.angles(kept.map { spans[$0] }, seconds: kept.map { seconds[$0] }))
        #expect(zip(kept, fewer).allSatisfy { abs(truth[$0] - $1) < 3 })
        #expect(TwoViewGirthModel.angles(spans.map { _ in nil }, seconds: seconds) == nil)
        #expect(TwoViewGirthModel.angles(spans, seconds: spans.map { _ in 1 }) == nil)
    }

    /// A round body is as wide from everywhere: every width taken in passing is its own.
    @Test func passingAddsItsWidths() throws {
        var c = plain
        c.passing = (0..<20).map { PassingFrame(frame: Self.board { _ in 25 }, spanRatio: cos(Double($0) / 19 * .pi / 2), seconds: 0.1 * Double($0)) }
        let f = try #require(TwoViewGirthModel.features(c, heightCm: Self.height, weightKg: 70, sex: .male)[.chest])
        #expect(f.count == TwoViewGirthModel.passingFeatureCount)
        #expect(f[TwoViewGirthModel.featureCount...].allSatisfy { abs(exp($0) - 25) < 0.01 })
        c.passing = Array(c.passing.prefix(5))
        #expect(TwoViewGirthModel.features(c, heightCm: Self.height, weightKg: 70, sex: .male).isEmpty)
    }
}
