import Foundation
import Testing
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// The two-pose scan as the app calls it, end to end: held-out ANSUR II people (the test
/// split, never trained on), their masks drawn picture by picture and measured by
/// `TwoPoseScan.girths` with the bundled weights.
///
/// The same people and recordings as docs/SCAN_TRAINING.md §12 (individual bodies, mask errors
/// that last, the phone 2° off aim, seed 4052), scored there in Python by
/// scripts/scan_training/train_two_view.py. `TWOVIEW_EVERY=1` scores all of them.
@Suite struct TwoPoseAccuracyTests {
    static let env = ["SCAN_BODIES": "varied", "SCAN_MASK": "correlated", "SCAN_SEED": "4052"]

    final class Errors: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var girths: [BodyLevel: [Double]] = [:]
        private(set) var within: [BodyLevel: Int] = [:]
        private(set) var empty = 0
        func add(_ got: [BodyLevel: MeasuredValue], truth: [Double]) {
            lock.lock()
            defer { lock.unlock() }
            if got.isEmpty { empty += 1 }
            for (i, level) in LearnedGirthModel.levels.enumerated() {
                guard let x = got[level] else { continue }
                girths[level, default: []].append(x.cm - truth[i + 1])
                if abs(x.cm - truth[i + 1]) <= x.uncertaintyCm { within[level, default: 0] += 1 }
            }
        }
    }

    /// Python's MAE (cm) for chest, waist and hip on every one of the 961 test people.
    @Test(arguments: [("normal", [1.22, 1.23, 1.05]), ("unseen", [1.44, 1.65, 1.24])])
    func heldOutPeople(conditions: String, python: [Double]) throws {
        let model = try #require(SomaModel.shared)
        let domain = try #require(ScanSimulator.Domain(rawValue: conditions))
        let every = ProcessInfo.processInfo.environment["TWOVIEW_EVERY"].flatMap(Int.init) ?? 6
        let people = ScanDataExport.subjects(env: Self.env).filter { ScanDataExport.split(Int(Double($0.0["subjectid"] ?? "") ?? 0)) == "test" }
            .enumerated().filter { $0.offset % every == 0 }.map(\.element)
        let errors = Errors()
        DispatchQueue.concurrentPerform(iterations: people.count) { n in
            let (r, sex) = people[n]
            func d(_ k: String) -> Double { Double(r[k] ?? "") ?? 0 }
            let id = Int(d("subjectid"))
            let target = [d("stature") / 10, d("chestcircumference") / 10, d("waistcircumference") / 10,
                          d("buttockcircumference") / 10, d("thighcircumference") / 10, d("biacromialbreadth") / 10,
                          (d("acromionradialelength") + d("radialestylionlength")) / 10, d("crotchheight") / 10]
            let v = ScanDataExport.body(model, target: target, sex: sex, id: id, env: Self.env)
            let truth = model.measure(v)
            var rng = ScanDataExport.rng(id, env: Self.env)
            let scan = ScanSimulator(model: model, vertices: v).twoPose(rng: &rng, domain: domain, noise: .correlated, aim: 2)
            errors.add(scan.girths(heightCm: truth[0], weightKg: d("weightkg") / 10, sex: sex), truth: truth)
        }
        for (i, level) in LearnedGirthModel.levels.enumerated() {
            let e = try #require(errors.girths[level])
            let mae = e.map(abs).reduce(0, +) / Double(e.count), bias = e.reduce(0, +) / Double(e.count)
            let within = Double(errors.within[level] ?? 0) / Double(e.count)
            print(String(format: "two-pose %@ %@: n=%d MAE %.3f bias %+.3f (Python %.2f), %.0f%% within the stated deviation",
                         conditions, level.rawValue, e.count, mae, bias, python[i], 100 * within))
            #expect(abs(mae - python[i]) <= 0.3)
            #expect(abs(bias) <= 0.5)
            #expect(within > 0.8)
        }
        // Everyone was in the picture: hardly a scan without a result.
        #expect(errors.empty <= people.count / 50)
    }
}
