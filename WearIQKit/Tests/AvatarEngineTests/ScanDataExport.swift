import Foundation
import Testing
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// Writes the synthetic filmed-turn data set the girth model is trained on
/// (scripts/scan_training/train.py): every ANSUR II subject (or `SCAN_LIMIT` of them),
/// its body built with SOMA-X and filmed turning (`ScanSimulator`), the features the
/// phone can compute, the current engine's girths and the mesh's tape girths.
///
/// The split is by subject (`subjectid` hashed: 70% train, 15% validation, 15% test), so
/// no person's body is in two of them, whatever the number of recordings per subject
/// (`SCAN_REPEATS`, default 1; test subjects always get one).
///
/// `SCAN_DOMAIN` (normal, shifted, wide, unseen; see `ScanSimulator.Domain`) and
/// `SCAN_SOURCE=nhanes` choose the conditions and the bodies.
///
/// `SCAN_BODIES=varied` gives each body the individual shape its eight measurements leave
/// open (`body`; `SCAN_SHAPES=n` for that many of them, each recorded `SCAN_REPEATS` times,
/// the test subjects one), `SCAN_MASK=correlated` mask errors that last (`ScanSimulator.MaskNoise`),
/// `SCAN_CROOKED=2` users leaning and phones rolled that many degrees (SD),
/// `SCAN_SPLIT=test` or `train,val` only those subjects, and `SCAN_SEED=n` other recordings of the same people.
///
/// `SCAN_DATA=path.csv swift test --scratch-path .build-opt -Xswiftc -O --filter ScanDataExport`
@Suite struct ScanDataExport {
    final class Rows: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var rows: [(Int, String)] = []
        func add(_ key: Int, _ s: String) { lock.lock(); rows.append((key, s)); lock.unlock() }
    }

    static func split(_ id: Int) -> String {
        var h = UInt64(truncatingIfNeeded: id) &* 0x9E37_79B9_7F4A_7C15
        h ^= h >> 29
        let b = Int(h % 100)
        return b < 70 ? "train" : b < 85 ? "val" : "test"
    }

    static let featureCount = 27

    /// The recordings' random numbers for one subject; `SCAN_SEED` 0 (the default) is the
    /// recordings of 2026-11-03 to 2026-12-28.
    static func rng(_ id: Int, shape: Int = 0, env: [String: String]) -> ScanSimulator.RNG {
        let seed = env["SCAN_SEED"].flatMap(UInt64.init) ?? 0
        return ScanSimulator.RNG(state: UInt64(id) &* 1_000_003 &+ 17 &+ seed &* 0x5851_F42D_4C95_7F2D
            &+ UInt64(shape) &* 0xD6E8_FEB8_6659_FD93)
    }

    /// Whether `SCAN_SPLIT` asks for this split's subjects.
    static func wanted(_ split: String, env: [String: String]) -> Bool {
        env["SCAN_SPLIT"].map { $0.split(separator: ",").contains(Substring(split)) } ?? true
    }

    static func crooked(_ env: [String: String]) -> Double { env["SCAN_CROOKED"].flatMap(Double.init) ?? 0 }

    /// How many bodies to build for a subject.
    static func shapes(_ split: String, env: [String: String]) -> Int {
        split == "test" || env["SCAN_BODIES"] != "varied" ? 1 : env["SCAN_SHAPES"].flatMap(Int.init) ?? 1
    }

    /// The subject's body. By default the most likely one for the eight measurements, which
    /// makes the rest of the shape follow from them: given the eight, the navel's height
    /// varies by 0.2 cm, against 1.5 cm between ANSUR II's people. `SCAN_BODIES=varied`
    /// draws the shape around a random body of the model instead (0.9 cm), the
    /// measurements still met.
    static func body(_ model: SomaModel, target: [Double], sex: BodySex, id: Int, shape n: Int = 0,
                     env: [String: String]) -> [Vec3] {
        var shape: [Double]?
        if env["SCAN_BODIES"] == "varied" {
            var rng = ScanSimulator.RNG(state: UInt64(id) &* 2_654_435_761 &+ 91 &+ UInt64(n) &* 0x9E37_79B9)
            shape = (0..<model.components).map { _ in rng.gaussian() }
        }
        return model.body(for: target, bust: SomaModel.typicalBust(female: sex == .female, chest: target[1]), prior: shape)
    }

    static var header: String {
        var cols = ["subject", "sex", "split", "repeat", "height", "weight", "age",
                    "ansur_chest", "ansur_waist", "ansur_hip", "ansur_thigh",
                    "mesh_chest", "mesh_waist", "mesh_hip", "mesh_thigh",
                    "old_chest", "old_waist", "old_hip", "hair", "distance", "cam_height", "frames", "top_frac", "floor_frac"]
        for level in ScanSimulator.levels {
            for k in ScanSimulator.offsets.indices {
                for f in ["mean", "cos2", "sin2", "cos4"] { cols.append("\(level.rawValue)_\(k)_\(f)") }
            }
        }
        // Engine C's feature vectors, as the phone computes them.
        for level in ScanSimulator.levels {
            for i in 0..<Self.featureCount { cols.append("f_\(level.rawValue)_\(i)") }
        }
        return cols.joined(separator: ",")
    }

    /// The bodies asked for (`SCAN_SOURCE`), in ANSUR II's columns and units.
    static func subjects(env: [String: String]) -> [([String: String], BodySex)] {
        var subjects: [([String: String], BodySex)] = []
        // NHANES is a test set unless asked for by person: then 70% of its heavy bodies
        // train the model and the rest stay unseen.
        let nhanesByPerson = env["SCAN_NHANES_SPLIT"] == "person"
        if env["SCAN_SOURCE"] == "nhanes" {
            // US civilians (NHANES 2017–2020) with BMI 30 and over, beyond most of ANSUR:
            // height, weight, waist and hip measured; the other targets the ANSUR
            // relations' estimate (the mesh's own girths are the labels either way).
            let rows = Population.csv("NHANES_2017_2020_adults.csv")
            for (i, r) in rows.enumerated() {
                guard let h = Double(r["height"] ?? ""), let w = Double(r["weight"] ?? ""), w / pow(h / 100, 2) >= 30,
                      let waist = Double(r["waist"] ?? ""), let hip = Double(r["hip"] ?? "") else { continue }
                let sex: BodySex = r["sex"] == "male" ? .male : .female
                let prior = AnthropometricPrior().estimate(heightCm: h, weightKg: w, sex: sex, ageYears: Double(r["age"] ?? ""))
                let observed: [BodyDimension: MeasuredValue] = [.waist: MeasuredValue(cm: waist, uncertaintyCm: 1, source: .manual),
                                                                .hip: MeasuredValue(cm: hip, uncertaintyCm: 1, source: .manual)]
                let g = AnthropometricPrior.conditioned([.chest, .thigh], estimates: prior, observed: observed, sex: sex)
                guard let chest = g[.chest]?.cm ?? prior[.chest]?.cm, let thigh = g[.thigh]?.cm ?? prior[.thigh]?.cm,
                      let shoulder = prior[.shoulderWidth]?.cm, let arm = prior[.armLength]?.cm, let inseam = prior[.inseam]?.cm
                else { continue }
                // In ANSUR's columns and units (mm, kg × 10), split "test".
                subjects.append(([
                    "subjectid": "\(900_000 + i)", "stature": "\(h * 10)", "chestcircumference": "\(chest * 10)",
                    "waistcircumference": "\(waist * 10)", "buttockcircumference": "\(hip * 10)", "thighcircumference": "\(thigh * 10)",
                    "biacromialbreadth": "\(shoulder * 10)", "acromionradialelength": "\(arm * 10 * 0.56)",
                    "radialestylionlength": "\(arm * 10 * 0.44)", "crotchheight": "\(inseam * 10)", "weightkg": "\(w * 10)",
                    "age": r["age"] ?? "", "forceSplit": nhanesByPerson ? "" : "test",
                ], sex))
            }
        } else {
            for (file, sex) in [("ANSUR_II_MALE_Public.csv", BodySex.male), ("ANSUR_II_FEMALE_Public.csv", .female)] {
                subjects += Population.csv(file).map { ($0, sex) }
            }
        }
        return subjects
    }

    @Test func export() throws {
        guard let path = ProcessInfo.processInfo.environment["SCAN_DATA"] else { return }
        let model = try #require(SomaModel.shared)
        let limit = ProcessInfo.processInfo.environment["SCAN_LIMIT"].flatMap(Int.init) ?? .max
        let repeats = ProcessInfo.processInfo.environment["SCAN_REPEATS"].flatMap(Int.init) ?? 1
        let env = ProcessInfo.processInfo.environment
        let domain = ScanSimulator.Domain(rawValue: env["SCAN_DOMAIN"] ?? "normal") ?? .normal
        let noise = ScanSimulator.MaskNoise(rawValue: env["SCAN_MASK"] ?? "independent") ?? .independent
        let subjects = Self.subjects(env: env)
        let chosen = Array(subjects.prefix(limit))
        let out = Rows()
        DispatchQueue.concurrentPerform(iterations: chosen.count) { n in
            let (r, sex) = chosen[n]
            func d(_ k: String) -> Double { Double(r[k] ?? "") ?? 0 }
            let id = Int(d("subjectid"))
            let split = r["forceSplit"].flatMap { $0.isEmpty ? nil : $0 } ?? Self.split(id)
            guard Self.wanted(split, env: env) else { return }
            let target = [d("stature") / 10, d("chestcircumference") / 10, d("waistcircumference") / 10,
                          d("buttockcircumference") / 10, d("thighcircumference") / 10, d("biacromialbreadth") / 10,
                          (d("acromionradialelength") + d("radialestylionlength")) / 10, d("crotchheight") / 10]
            guard target.allSatisfy({ $0 > 0 }) else { return }
            for shape in 0..<Self.shapes(split, env: env) {
                let v = Self.body(model, target: target, sex: sex, id: id, shape: shape, env: env)
                let truth = model.measure(v)
                let sim = ScanSimulator(model: model, vertices: v)
                var rng = Self.rng(id, shape: shape, env: env)
                for rep in 0..<(split == "test" ? 1 : repeats) {
                    let rec = sim.record(heightCm: truth[0], rng: &rng, off: Set((env["SCAN_OFF"] ?? "").split(separator: ",").map(String.init)),
                                         domain: domain, noise: noise, crooked: Self.crooked(env))
                    guard rec.turn.isComplete else { continue }
                    let old = rec.turn.girths()
                    let angles = rec.turn.angles()
                    var cells: [String] = [
                        "\(id)", sex.rawValue, split, "\(shape * repeats + rep)", f(truth[0]), f(d("weightkg") / 10), f(d("age")),
                        f(target[1]), f(target[2]), f(target[3]), f(target[4]),
                        f(truth[1]), f(truth[2]), f(truth[3]), f(truth[4]),
                        f(old[.chest]?.cm), f(old[.waist]?.cm), f(old[.hip]?.cm),
                        f(rec.hairCm), f(rec.distance), f(rec.cameraHeight), "\(rec.turn.samples.count)",
                        String(format: "%.5f", rec.topFraction), String(format: "%.5f", rec.floorFraction),
                    ]
                    for level in ScanSimulator.levels {
                        for k in ScanSimulator.offsets.indices {
                            if let h = LearnedGirthModel.harmonics(rec.widths[level]![k], angles: angles) {
                                cells += [f(h.mean), f(h.cos2), f(h.sin2), f(h.cos4)]
                            } else {
                                cells += ["", "", "", ""]
                            }
                        }
                    }
                    let features = LearnedGirthModel.features(rec.turn, heightCm: truth[0], weightKg: d("weightkg") / 10, sex: sex)
                    for level in ScanSimulator.levels {
                        let f = features[level] ?? []
                        cells += (0..<Self.featureCount).map { $0 < f.count ? String(format: "%.6g", f[$0]) : "" }
                    }
                    out.add(n * 1000 + shape * repeats + rep, cells.joined(separator: ","))
                }
            }
        }
        let text = ([Self.header] + out.rows.sorted { $0.0 < $1.0 }.map(\.1)).joined(separator: "\n") + "\n"
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        print("wrote \(out.rows.count) recordings of \(chosen.count) subjects to \(path)")
    }

    func f(_ x: Double?) -> String { x.map { String(format: "%.3f", $0) } ?? "" }
}
