# Two-View Scan: Simulation Gate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Measure, on synthetic bodies, whether a front + side photo measures chest, waist and hip about as well as the filmed turn (engine C).

**Architecture:** One feature definition in `BodyMeasurementEngine` (shared by training and, later, the app). The existing `ScanSimulator` gains two stills; a test exports them to CSV; a Python script trains with `train.py`'s models and prints the gate verdict. The app flow and avatar get their own plan only after the gate.

**Tech Stack:** Swift 6.4 (swift-testing), Python 3.12 + numpy.

**Spec:** `docs/superpowers/specs/2026-12-28-two-photo-scan-avatar-design.md`

## Global Constraints

- Only `WearIQKit` builds locally; no app-target code in this plan.
- No new dependencies. Data: ANSUR II, NHANES, SOMA-X only.
- Gate: for chest, waist and hip, two-view MAE − engine C MAE ≤ 0.3 cm on the `normal` and `unseen` test sets; otherwise stop and discuss with the user.
- Engine C, `LearnedGirthModel+Weights.swift` and the output of `ScanSimulator.record` stay unchanged.
- Split by subject, same hash as `ScanDataExport.split`.
- Generated CSV files are never committed.

## Review Focus

- Arms hanging in the side view hide the torso's depth: the simulator has no arms, so the gate cannot see this. It must be stated in the results and tested on a real phone later.
- The user doesn't turn exactly 90°: simulated as yaw error (Task 2).
- The user turns right instead of left: both directions occur in the data (Task 2).
- A level row is missed by the mask: that level is absent or the neighbour reads 0, never NaN (Task 1).
- Height or weight zero or missing: no features (Task 1).

---

### Task 1: Two-view features

**Files:**
- Create: `WearIQKit/Sources/BodyMeasurementEngine/TwoViewGirthModel.swift`
- Test: `WearIQKit/Tests/BodyMeasurementEngineTests/TwoViewFeatureTests.swift`

**Interfaces:**
- Consumes: `LearnedGirthModel.offsets` (7 values, index 3 is the level row), `LearnedGirthModel.levels`, `BodyLevel`, `BodySex`.
- Produces:
  - `public struct ViewRows: Sendable { public var widths: [BodyLevel: [Double?]]; public var top: Double; public var floor: Double }` (cm; `top`/`floor` as fractions of the mask height)
  - `public struct TwoViewCapture: Sendable { public var front: ViewRows; public var side: ViewRows; public var pitchDegrees: Double; public var verticalFOVDegrees: Double }`
  - both with public memberwise initialisers
  - `public enum TwoViewGirthModel { public static let featureCount = 28; public static func features(_ c: TwoViewCapture, heightCm: Double, weightKg: Double, sex: BodySex?) -> [BodyLevel: [Double]] }`

Feature order, with `a` = front level width, `b` = side level width:
0: `log` of Ramanujan's ellipse girth for half-axes a/2, b/2; 1–6: front offset rows / a − 1 (0 if nil); 7–12: side offset rows / b − 1 (0 if nil); 13: b / a; 14–17: front top, front floor, side top, side floor; 18: pitchDegrees / 10; 19: verticalFOVDegrees / 100; 20–23: heightCm / 100, log(weightKg), bmi / 25, female ? 1 : 0; 24–27: for each other level in `levels` order, its front width / a then its side width / b (0 if nil).

- [ ] **Step 1: Write the failing test**

```swift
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
        #expect(f.allSatisfy(\.isFinite))
    }

    @Test func missingRows() throws {
        var c = capture
        c.front.widths[.chest]![0] = nil
        c.side.widths[.hip]![3] = nil
        let out = TwoViewGirthModel.features(c, heightCm: 175, weightKg: 70, sex: .male)
        #expect(try #require(out[.chest])[1] == 0)
        #expect(out[.hip] == nil)
        #expect(try #require(out[.chest])[27] == 0)
    }

    @Test func noBasics() {
        #expect(TwoViewGirthModel.features(capture, heightCm: 0, weightKg: 70, sex: nil).isEmpty)
        #expect(TwoViewGirthModel.features(capture, heightCm: 175, weightKg: 0, sex: nil).isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --package-path WearIQKit --filter TwoViewFeatureTests`
Expected: compile error, `ViewRows` not found.

- [ ] **Step 3: Implement the types and `features` in `TwoViewGirthModel.swift`**

- [ ] **Step 4: Run test to verify it passes**

Same command. Expected: 3 tests pass.

- [ ] **Step 5: Commit** — `feat: two-view scan features`

### Task 2: Simulate and export the two stills

**Files:**
- Modify: `WearIQKit/Tests/AvatarEngineTests/ScanSimulator.swift` (extract the vertex projection inside `record` into `func project(theta:lean:roll:swayX:swayZ:camHeight:distance:pitch:focal:maskWidth:maskHeight:zc:) -> [SIMD2<Float>]`)
- Create: `WearIQKit/Tests/AvatarEngineTests/TwoViewSimulator.swift`, `WearIQKit/Tests/AvatarEngineTests/TwoViewDataExport.swift`

**Interfaces:**
- Consumes: Task 1 types; `ScanSimulator.levelRatios`, `ScanSimulator.run`, `ScanSimulator.Domain`, `ScanDataExport.split`.
- Produces:
  - `extension ScanSimulator { func views(heightCm: Double, rng: inout RNG, domain: Domain) -> TwoViewCapture }`
  - CSV columns: `subject,sex,split,repeat,height,weight,age,mesh_chest,mesh_waist,mesh_hip,f_chest_0…f_chest_27,f_waist_…,f_hip_…`; env vars `TWOVIEW_DATA`, `SCAN_DOMAIN`, `SCAN_SOURCE`, `SCAN_REPEATS`, `SCAN_LIMIT`, `SCAN_NHANES_SPLIT` with the meaning they have in `ScanDataExport`.

Conditions: same ranges per domain as `record` (distance, camera height, lens, mask size, edge noise, dilation, hair, unseen roll/lean/lopsided). One camera for both stills; hair and dilation shared; level ratios shared. Front yaw = N(0, 5°); side yaw = ±90° (side picked at random) + N(0, 8°). Sway redrawn per still. Reported `pitchDegrees` = true pitch + N(0, 0.3°); reported `verticalFOVDegrees` = true + N(0, 0.3°).

- [ ] **Step 1: Before touching `record`, save a baseline**

Run (Bash): `cd WearIQKit && SCAN_LIMIT=20 SCAN_DATA=before.csv swift test --scratch-path .build-opt -Xswiftc -O --filter ScanDataExport`
Expected: `wrote … recordings`. Move `before.csv` to the scratchpad.

- [ ] **Step 2: Write the failing test** (in `TwoViewDataExport.swift`, beside the export)

```swift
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
```

- [ ] **Step 3: Run it** — `swift test --package-path WearIQKit --filter TwoViewDataExport`. Expected: compile error, no member `views`.

- [ ] **Step 4: Extract `project`, implement `views` and the export** (same subject loading as `ScanDataExport.export`; move that loading into a `static func subjects(env:) -> [([String: String], BodySex)]` and call it from both).

- [ ] **Step 5: Verify** — the test passes, and repeating Step 1's command gives a CSV identical to the baseline (`cmp`).

- [ ] **Step 6: Commit** — `test: simulate front and side stills`

### Task 3: Train, compare, report

**Files:**
- Create: `scripts/scan_training/train_two_view.py`
- Modify: `docs/SCAN_TRAINING.md` (new section 10)

**Interfaces:**
- Consumes: Task 2 CSVs; `Ridge`, `MLP`, `stats` imported from `train.py`; engine C's CSVs from `ScanDataExport`.
- Produces: `python train_two_view.py --train A.csv [B.csv …] --turn-train C.csv [D.csv …] --test name=two.csv:turn.csv …` — trains both models per level (two-view on the 28 features, engine C by `train.features`), picks ridge or MLP by validation MAE, prints per set and level both MAEs and the difference, then `GATE: PASS` or `GATE: FAIL` by the Global Constraints rule (sets named `normal` and `unseen`). Both are compared on the subjects present in both test files. A test subject appearing in any training file is an error.

- [ ] **Step 1: Write the failing check** — a `--selftest` flag asserting `gate({"normal":{"chest":0.3},"unseen":{"chest":0.31}}) is False` and `gate({"normal":{"chest":-0.5},"unseen":{"chest":0.3}}) is True`, where `gate(diffs: dict[str, dict[str, float]]) -> bool`.

- [ ] **Step 2: Run** `python scripts/scan_training/train_two_view.py --selftest`; expected: failure (`gate` undefined).

- [ ] **Step 3: Implement the script.**

- [ ] **Step 4: Run the self-test**; expected: `selftest ok`.

- [ ] **Step 5: Generate data** (from `WearIQKit`, CSVs into the scratchpad). For both `ScanDataExport` (`SCAN_DATA`) and `TwoViewDataExport` (`TWOVIEW_DATA`): ANSUR `SCAN_DOMAIN=wide SCAN_REPEATS=3`; NHANES `SCAN_SOURCE=nhanes SCAN_NHANES_SPLIT=person SCAN_DOMAIN=wide SCAN_REPEATS=3`; test sets `normal`, `unseen` (ANSUR), and `nhanes_normal`, `nhanes_unseen`. Command pattern: `… swift test --scratch-path .build-opt -Xswiftc -O --filter <name>.export`.

- [ ] **Step 6: Run the comparison** and record the table, the verdict, and the arm-occlusion limitation in `docs/SCAN_TRAINING.md` §10. Report the numbers to the user, pass or fail.

- [ ] **Step 7: Commit** — `docs: two-view simulation results`
