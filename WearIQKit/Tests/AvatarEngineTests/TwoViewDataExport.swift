import Foundation
import Testing
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// Writes the two-photo data set the two-view girth model is trained on: the subjects of
/// `ScanDataExport`, each photographed in a burst from the front and one from the side (`ScanSimulator.views`),
/// with the features the phone can compute and the mesh's tape girths.
///
/// Split by subject as in `ScanDataExport`, and with its environment variables
/// (`SCAN_DOMAIN`, `SCAN_SOURCE`, `SCAN_BODIES`, `SCAN_MASK`, `SCAN_SEED`, ...), so the turn
/// and the photos see the same people. `TWOVIEW_BURST` pictures per pose (default 10);
/// `TWOVIEW_PASSING=1` adds the pictures taken while turning from the one to the other,
/// `TWOVIEW_AIM=2` points the phone that many degrees (SD) off.
///
/// `TWOVIEW_DATA=path.csv swift test --scratch-path .build-opt -Xswiftc -O --filter TwoViewDataExport.export`
@Suite struct TwoViewDataExport {
    static func header(_ features: Int) -> String {
        var cols = ["subject", "sex", "split", "repeat", "height", "weight", "age",
                    "mesh_chest", "mesh_waist", "mesh_hip"]
        for level in ScanSimulator.levels {
            for i in 0..<features { cols.append("f_\(level.rawValue)_\(i)") }
        }
        return cols.joined(separator: ",")
    }

    @Test func export() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["TWOVIEW_DATA"] else { return }
        let model = try #require(SomaModel.shared)
        let limit = env["SCAN_LIMIT"].flatMap(Int.init) ?? .max
        let repeats = env["SCAN_REPEATS"].flatMap(Int.init) ?? 1
        let domain = ScanSimulator.Domain(rawValue: env["SCAN_DOMAIN"] ?? "normal") ?? .normal
        let noise = ScanSimulator.MaskNoise(rawValue: env["SCAN_MASK"] ?? "independent") ?? .independent
        let burst = env["TWOVIEW_BURST"].flatMap(Int.init) ?? 10
        let passing = env["TWOVIEW_PASSING"] == "1"
        let aim = env["TWOVIEW_AIM"].flatMap(Double.init) ?? 0
        let count = passing ? TwoViewGirthModel.passingFeatureCount : TwoViewGirthModel.featureCount
        let chosen = Array(ScanDataExport.subjects(env: env).prefix(limit))
        let out = ScanDataExport.Rows()
        DispatchQueue.concurrentPerform(iterations: chosen.count) { n in
            let (r, sex) = chosen[n]
            func d(_ k: String) -> Double { Double(r[k] ?? "") ?? 0 }
            func f(_ x: Double) -> String { String(format: "%.3f", x) }
            let id = Int(d("subjectid"))
            let split = r["forceSplit"].flatMap { $0.isEmpty ? nil : $0 } ?? ScanDataExport.split(id)
            guard ScanDataExport.wanted(split, env: env) else { return }
            let target = [d("stature") / 10, d("chestcircumference") / 10, d("waistcircumference") / 10,
                          d("buttockcircumference") / 10, d("thighcircumference") / 10, d("biacromialbreadth") / 10,
                          (d("acromionradialelength") + d("radialestylionlength")) / 10, d("crotchheight") / 10]
            guard target.allSatisfy({ $0 > 0 }) else { return }
            for shape in 0..<ScanDataExport.shapes(split, env: env) {
                let v = ScanDataExport.body(model, target: target, sex: sex, id: id, shape: shape, env: env)
                let truth = model.measure(v)
                let sim = ScanSimulator(model: model, vertices: v)
                var rng = ScanDataExport.rng(id, shape: shape, env: env)
                for rep in 0..<(split == "test" ? 1 : repeats) {
                    let capture = sim.views(heightCm: truth[0], rng: &rng, domain: domain, burst: burst, noise: noise,
                                            passing: passing, aim: aim, crooked: ScanDataExport.crooked(env))
                    let features = TwoViewGirthModel.features(capture, heightCm: truth[0], weightKg: d("weightkg") / 10, sex: sex)
                    var cells = ["\(id)", sex.rawValue, split, "\(shape * repeats + rep)", f(truth[0]), f(d("weightkg") / 10), f(d("age")),
                                 f(truth[1]), f(truth[2]), f(truth[3])]
                    // A level missed in either photo leaves its columns empty.
                    for level in ScanSimulator.levels {
                        let v = features[level] ?? []
                        cells += (0..<count).map { $0 < v.count ? String(format: "%.6g", v[$0]) : "" }
                    }
                    out.add(n * 1000 + shape * repeats + rep, cells.joined(separator: ","))
                }
            }
        }
        let text = ([Self.header(count)] + out.rows.sorted { $0.0 < $1.0 }.map(\.1)).joined(separator: "\n") + "\n"
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        print("wrote \(out.rows.count) captures of \(chosen.count) subjects to \(path)")
    }

    @Test func sideViewIsNarrowerThanFront() throws {
        let model = try #require(SomaModel.shared)
        let v = model.body(for: [175, 100, 85, 100, 58, 40, 57, 80],
                           bust: SomaModel.typicalBust(female: false, chest: 100))
        let sim = ScanSimulator(model: model, vertices: v)
        var rng = ScanSimulator.RNG(state: 7)
        for _ in 0..<10 {
            let c = sim.views(heightCm: 175, rng: &rng, domain: .normal)
            #expect(c.front.count == 10 && c.side.count == 10)
            let front = try #require(StillFrame.median(c.front)), side = try #require(StillFrame.median(c.side))
            // Down to the seat: below the crotch the front picture's run is one leg.
            for (row, k) in zip(TwoViewGirthModel.rows, front.edges.indices) where row < 0.5 {
                let a = try #require(front.edges[k]), b = try #require(side.edges[k])
                let front = (a.right - a.left) * 175, side = (b.right - b.left) * 175
                #expect(front > side && side > 10 && front < 60)
            }
        }
    }

    /// Seen from any side, the torso is one piece up to the shoulders: nothing left open
    /// where the arms were taken off.
    @Test(arguments: [[175.0, 100, 85, 100, 58, 40, 57, 80], [163, 95, 80, 104, 62, 36, 52, 74], [170, 125, 122, 122, 68, 38, 55, 76]])
    func torsoIsOnePieceWithoutTheArms(target: [Double]) throws {
        let model = try #require(SomaModel.shared)
        let v = model.body(for: target, bust: SomaModel.typicalBust(female: target[0] < 170, chest: target[1]))
        let sim = ScanSimulator(model: model, vertices: v)
        for degrees in stride(from: Float(0), to: 180, by: 15) {
            let p = sim.project(theta: degrees * .pi / 180, lean: 0, roll: 0, swayX: 0, swayZ: 0, camHeight: 1, distance: 2.5,
                                pitch: 0, focal: 800, maskWidth: 720, maskHeight: 1280, zc: sim.torsoCentreZ)
            let (top, floor) = sim.extent(p)
            let ratios = Array(stride(from: Float(0.60), through: 0.80, by: 0.005))
            for (ratio, runs) in zip(ratios, sim.runs(at: ratios.map { top + (1 - $0) * (floor - top) }, p)) {
                #expect(runs.count == 1, "\(degrees)° at \(ratio) of stature: \(runs.count) runs")
            }
        }
    }
}
