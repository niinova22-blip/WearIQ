import Foundation
import Testing
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// Writes the two-photo data set the two-view girth model is trained on: the subjects of
/// `ScanDataExport`, each photographed from the front and the side (`ScanSimulator.views`),
/// with the features the phone can compute and the mesh's tape girths.
///
/// Split by subject as in `ScanDataExport`, and with the same `SCAN_DOMAIN`, `SCAN_SOURCE`,
/// `SCAN_REPEATS`, `SCAN_LIMIT` and `SCAN_NHANES_SPLIT`.
///
/// `TWOVIEW_DATA=path.csv swift test --scratch-path .build-opt -Xswiftc -O --filter TwoViewDataExport.export`
@Suite struct TwoViewDataExport {
    static var header: String {
        var cols = ["subject", "sex", "split", "repeat", "height", "weight", "age",
                    "mesh_chest", "mesh_waist", "mesh_hip"]
        for level in ScanSimulator.levels {
            for i in 0..<TwoViewGirthModel.featureCount { cols.append("f_\(level.rawValue)_\(i)") }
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
        let chosen = Array(ScanDataExport.subjects(env: env).prefix(limit))
        let out = ScanDataExport.Rows()
        DispatchQueue.concurrentPerform(iterations: chosen.count) { n in
            let (r, sex) = chosen[n]
            func d(_ k: String) -> Double { Double(r[k] ?? "") ?? 0 }
            func f(_ x: Double) -> String { String(format: "%.3f", x) }
            let id = Int(d("subjectid"))
            let split = r["forceSplit"].flatMap { $0.isEmpty ? nil : $0 } ?? ScanDataExport.split(id)
            let target = [d("stature") / 10, d("chestcircumference") / 10, d("waistcircumference") / 10,
                          d("buttockcircumference") / 10, d("thighcircumference") / 10, d("biacromialbreadth") / 10,
                          (d("acromionradialelength") + d("radialestylionlength")) / 10, d("crotchheight") / 10]
            guard target.allSatisfy({ $0 > 0 }) else { return }
            let bust = SomaModel.typicalBust(female: sex == .female, chest: target[1])
            let v = model.body(for: target, bust: bust)
            let truth = model.measure(v)
            let sim = ScanSimulator(model: model, vertices: v)
            var rng = ScanSimulator.RNG(state: UInt64(id) &* 1_000_003 &+ 17)
            for rep in 0..<(split == "test" ? 1 : repeats) {
                let capture = sim.views(heightCm: truth[0], rng: &rng, domain: domain)
                let features = TwoViewGirthModel.features(capture, heightCm: truth[0], weightKg: d("weightkg") / 10, sex: sex)
                var cells = ["\(id)", sex.rawValue, split, "\(rep)", f(truth[0]), f(d("weightkg") / 10), f(d("age")),
                             f(truth[1]), f(truth[2]), f(truth[3])]
                // A level missed in either photo leaves its columns empty.
                for level in ScanSimulator.levels {
                    let v = features[level] ?? []
                    cells += (0..<TwoViewGirthModel.featureCount).map { $0 < v.count ? String(format: "%.6g", v[$0]) : "" }
                }
                out.add(n * 10 + rep, cells.joined(separator: ","))
            }
        }
        let text = ([Self.header] + out.rows.sorted { $0.0 < $1.0 }.map(\.1)).joined(separator: "\n") + "\n"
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
            for level in ScanSimulator.levels {
                let a = try #require(c.front.widths[level]?[3]), b = try #require(c.side.widths[level]?[3])
                #expect(a > b && b > 10 && a < 60)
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
