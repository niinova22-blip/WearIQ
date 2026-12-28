import Foundation
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// The filmed turn as the iPhone sees it, from real body geometry instead of idealised
/// cross-sections: an ANSUR II subject's body built with the SOMA-X shape model (its
/// eight measurements matched within half a centimetre; the rest of its shape the most
/// likely for them, learned from 9,326 SizeUSA scans), turning in front of a phone
/// camera, its silhouette rows found the way the app finds them.
///
/// What it reproduces that the ellipse tables of FilmedTurnValidationTests don't:
/// - perspective: a phone 2–3 m away, 0.6–1.3 m up, tilted to frame the body; a row of
///   the picture is not a level slice of the body, and nearer parts look bigger;
/// - real cross-sections and bodies (a bust, a belly, a flat back), whose widest row in
///   the picture isn't always the tape's level;
/// - the level rows placed as the app places them (ANSUR's population ratios stretched
///   between the shoulder and hip joints, read with Vision's noise), not at the
///   person's own nipple, navel and seat;
/// - the scale from the mask's height, which hair adds to (0.5–3 cm);
/// - the mask's pixels: a 640–1280 px tall mask, edges off by a pixel or so, a slight
///   dilation that persists through the recording, one frame in twenty widened.
///
/// The arms are left out and the holes at the shoulders closed (in the turn they are held out
/// at shoulder height, above the levels measured). The labels are the girths of the same mesh taken
/// as a tape would (`SomaModel.measure`), so they are exact for the body that was filmed.
struct ScanSimulator {
    struct RNG {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
        mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * uniform() }
        /// From one of two ranges, at random.
        mutating func either(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
            uniform() < 0.5 ? range(a.0, a.1) : range(b.0, b.1)
        }
        mutating func gaussian() -> Double {
            let u1 = max(uniform(), 1e-12), u2 = uniform()
            return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
        }
    }

    /// Row offsets around each level, as fractions of stature: the level row and rows a
    /// little above and below it, for engines that look around the level.
    static let offsets = LearnedGirthModel.offsets
    static let levels = LearnedGirthModel.levels

    struct Recording {
        var turn: TurnRecording
        /// Per level and offset, the width (cm) in every frame (nil where the row missed).
        var widths: [BodyLevel: [[Double?]]]
        var hairCm: Double
        var distance: Double
        var cameraHeight: Double
        /// What the phone can see of where it stands: the mask's top and floor rows and the
        /// person's height, as fractions of the mask's height (medians over the turn).
        var topFraction = 0.0, floorFraction = 0.0
    }

    let model: SomaModel
    let vertices: [Vec3]
    let statureM: Float
    /// Triangles drawn: everything but the arms and hands.
    let drawn: [(Int, Int, Int)]

    init(model: SomaModel, vertices v: [Vec3]) {
        self.model = model
        let floor = v.map(\.y).min() ?? 0
        var verts = v.map { Vec3($0.x, $0.y - floor, $0.z) }
        // The arms are taken out (in the turn they are held out at shoulder height) and
        // the holes they leave closed with a fan from each hole's centre: the torso's side
        // under the arm, where a tape passes. The hole's rim is the edges the torso shared
        // with the triangles taken out (the arm side of the shoulder seam is gone with
        // them). Raising the shape model's arms instead isn't possible without its skeleton
        // (not in the bundled model), and turning them rigidly about the shoulder brought
        // the armpit down to the chest.
        let left: Set<SomaModel.Part> = [.leftArm, .leftHand], right: Set<SomaModel.Part> = [.rightArm, .rightHand]
        var tris: [(Int, Int, Int)] = []
        var rims: [[(Int, Int)]] = [[], []]
        for t in stride(from: 0, to: model.triangles.count - 2, by: 3) {
            let ids = (0..<3).map { Int(model.triangles[t + $0]) }
            let kept = ids.filter { !left.contains(model.parts[$0]) && !right.contains(model.parts[$0]) }
            if kept.count == 3 {
                tris.append((ids[0], ids[1], ids[2]))
            } else if kept.count == 2 {
                rims[ids.contains { left.contains(model.parts[$0]) } ? 0 : 1].append((kept[0], kept[1]))
            }
        }
        for rim in rims where !rim.isEmpty {
            let c = model.centroid(Array(Set(rim.flatMap { [$0.0, $0.1] })).sorted(), verts)
            for (i, j) in rim { tris.append((verts.count, i, j)) }
            verts.append(c)
        }
        vertices = verts
        statureM = verts[model.points.top].y
        drawn = tris
    }

    /// This body's shoulder and hip joints, as fractions of stature above the floor, each
    /// read with Vision's error (about 0.6% of stature). The app puts the levels between
    /// them (`JointHeights.levelRatios`).
    func jointHeights(rng: inout RNG) -> (shoulder: Double, hip: Double) {
        let h = statureM
        let acromion = (vertices[model.points.acromion[0]].y + vertices[model.points.acromion[1]].y) / 2
        // The shoulder joint's centre is about 2% of stature below the acromion; the hip
        // joint about 5% above the crotch (ANSUR II: 0.820 → 0.80, 0.47 → 0.52).
        let shoulder = Double((acromion - 0.02 * h) / h) + 0.006 * rng.gaussian()
        let hip = Double((vertices[model.points.crotch].y + 0.05 * h) / h) + 0.006 * rng.gaussian()
        return (shoulder, hip)
    }

    /// One draw of a domain's recording conditions: the camera, the mask and the person.
    struct Conditions {
        var shifted: Bool
        var roll: Float, lean: Float
        var lopsided: Double
        /// The joints as read, and the levels they give.
        var shoulder: Double, hip: Double
        var ratios: [BodyLevel: Double]
        var hair: Float, distance: Float, camHeight: Float, vfov: Float
        var maskHeight: Float, maskWidth: Float
        var edgeNoise: Double
        var focal: Float
        /// Aimed at the middle of the body.
        var pitch: Float
        /// A slight dilation of the mask that stays all recording.
        var dilation: Double
    }

    /// - Parameter crooked: how far (SD, degrees) the user leans and the phone is rolled in
    ///   the domains that have neither: a way to train for what `.unseen` tests with.
    func conditions(rng: inout RNG, domain: Domain, off: Set<String> = [], crooked: Double = 0) -> Conditions {
        let shifted: Bool = switch domain {
        case .normal: false
        case .shifted: true
        case .wide, .unseen: rng.uniform() < 0.5
        }
        let unseen = domain == .unseen
        func tilt(_ a: Double, _ b: Double) -> Float {
            unseen ? Float((rng.uniform() < 0.5 ? -1 : 1) * rng.range(a, b) * .pi / 180)
                : crooked > 0 ? Float(crooked * rng.gaussian() * .pi / 180) : 0
        }
        // Drawn either way, so that a levelled recording is otherwise the same one.
        let held = tilt(2, 5), lean = tilt(1, 4)
        let roll = off.contains("roll") ? 0 : held
        let lopsided = unseen ? rng.range(0.5, 2.5) * (rng.uniform() < 0.5 ? -1 : 1) : 0
        let (shoulder, hip) = jointHeights(rng: &rng)
        var ratios = JointHeights.levelRatios(shoulder: shoulder, hip: hip)
        if off.contains("levels") {
            let h = statureM
            ratios = [.chest: Double(vertices[model.points.nipple].y / h), .waist: Double(vertices[model.points.navel].y / h),
                      .hip: Double(vertices[model.points.buttock].y / h)]
        }
        let hair = off.contains("hair") ? 0 : Float(unseen ? rng.range(0, 0.024) : shifted ? rng.range(0.012, 0.035) : rng.range(0.005, 0.03))
        let distance = off.contains("camera") ? 60 : Float(shifted ? rng.either((1.6, 2.0), (3.2, 3.8)) : rng.range(2.0, 3.2))
        let camHeight = Float(shifted ? rng.either((0.35, 0.6), (1.3, 1.55)) : rng.range(0.6, 1.3))
        let vfov = (off.contains("camera") ? 2.4 : Float(shifted ? rng.either((64, 70), (78, 84)) : rng.range(70, 78))) * .pi / 180
        let maskHeight = Float(shifted ? rng.range(480, 640) : rng.range(640, 1280)), maskWidth = maskHeight * 9 / 16
        let edgeNoise = shifted ? 2.0 : 1.0
        let focal = maskHeight / 2 / tan(vfov / 2)
        let pitch = atan2(statureM / 2 - camHeight, distance)
        let dilation = off.contains("mask") ? 0 : shifted ? rng.range(-0.5, 3) : 0.5 + 0.8 * rng.gaussian()
        return Conditions(shifted: shifted, roll: roll, lean: lean, lopsided: lopsided, shoulder: shoulder, hip: hip,
                          ratios: ratios, hair: hair,
                          distance: distance, camHeight: camHeight, vfov: vfov, maskHeight: maskHeight,
                          maskWidth: maskWidth, edgeNoise: edgeNoise, focal: focal, pitch: pitch, dilation: dilation)
    }

    /// The torso's own centre: the body turns about it.
    var torsoCentreZ: Float {
        let torsoZ = model.parts.indices.filter { model.parts[$0] == .torso }.map { vertices[$0].z }
        return (torsoZ.min()! + torsoZ.max()!) / 2
    }

    /// Every vertex (or other points of the body) in the mask's pixels: the body turned by `theta` about its torso centre
    /// (`zc`), leaning, swayed, seen by a pitched and maybe rolled camera.
    func project(theta: Float, lean: Float, roll: Float, swayX: Float, swayZ: Float, camHeight: Float,
                 distance: Float, pitch: Float, focal: Float, maskWidth: Float, maskHeight: Float,
                 zc: Float, points: [Vec3]? = nil) -> [SIMD2<Float>] {
        let vertices = points ?? vertices
        let ct = cos(theta), st = sin(theta)
        let cp = cos(pitch), sp = sin(pitch)
        let cl = cos(lean), sl = sin(lean), cr = cos(roll), sr = sin(roll)
        var proj = [SIMD2<Float>](repeating: .zero, count: vertices.count)
        for (i, q) in vertices.enumerated() {
            // Leaning about the ankles, forward or back.
            let p = lean == 0 ? q : Vec3(q.x, q.y * cl - (q.z - zc) * sl, zc + q.y * sl + (q.z - zc) * cl)
            let x = p.x, z = p.z - zc
            let wx = x * ct + z * st + swayX, wz = -x * st + z * ct + swayZ
            // Camera at (0, camHeight, distance) looking along −z, pitched down.
            let cx = wx, cy = p.y - camHeight, cz = wz - distance
            let ry = cy * cp + cz * sp, rz = -cy * sp + cz * cp
            let u = focal * cx / -rz, v = -focal * ry / -rz
            // The phone held off level turns the picture about its centre.
            proj[i] = SIMD2(maskWidth / 2 + u * cr - v * sr, maskHeight / 2 + u * sr + v * cr)
        }
        return proj
    }

    /// The top of the head (without hair) and the soles, from the drawn outline.
    func extent(_ proj: [SIMD2<Float>]) -> (top: Float, floor: Float) {
        var top = Float.greatestFiniteMagnitude, floor = -Float.greatestFiniteMagnitude
        for (a, b, c) in drawn {
            for i in [a, b, c] { top = min(top, proj[i].y); floor = max(floor, proj[i].y) }
        }
        return (top, floor)
    }

    /// How the mask's errors (edge noise, widened frames) run from frame to frame.
    enum MaskNoise: String {
        /// Every row of every frame on its own.
        case independent
        /// As a segmenter's are when consecutive pictures are nearly the same: half the
        /// edge noise's variance is a smooth error along the outline that stays while the
        /// person stands and drifts as they turn (0.8 s), and half the widened frames come
        /// in runs that long. One frame alone looks the same either way.
        case correlated
    }

    /// The lasting part of a correlated mask error.
    struct MaskError {
        static let seconds = 0.8, firstRow = 0.2, rowStep = 0.01
        /// Neighbouring rows, 1% of stature apart, share this much of the error.
        static let alongOutline = 0.6
        private var rng: RNG
        private(set) var field: [Double] = []
        private(set) var widening = 1.0

        init(seed: UInt64) {
            rng = RNG(state: seed)
            field = fresh()
            widening = freshWidening()
        }

        /// Standard deviation 1 on every row.
        private mutating func fresh() -> [Double] {
            var out = [rng.gaussian()]
            for _ in 1..<40 { out.append(Self.alongOutline * out[out.count - 1] + (1 - Self.alongOutline * Self.alongOutline).squareRoot() * rng.gaussian()) }
            return out
        }

        /// One mask in forty widened for as long as the error lasts.
        private mutating func freshWidening() -> Double { rng.uniform() < 0.025 ? 1.05 + 0.1 * rng.uniform() : 1 }

        mutating func advance(_ dt: Double) {
            let keep = exp(-dt / Self.seconds), new = fresh()
            for i in field.indices { field[i] = keep * field[i] + (1 - keep * keep).squareRoot() * new[i] }
            if rng.uniform() > keep { widening = freshWidening() }
        }

        /// The error on the row this fraction of stature below the top of the mask.
        func at(_ fraction: Double) -> Double {
            field[max(0, min(field.count - 1, Int(((fraction - Self.firstRow) / Self.rowStep).rounded())))]
        }
    }

    /// One filmed turn.
    /// Diagnostics: the effects named in `off` are left out ("levels": the body's own
    /// nipple, navel and seat heights; "hair"; "camera": a far, narrow camera, no
    /// perspective; "mask": no dilation, pixel noise or widened frames; "sway").
    /// The conditions filmed in.
    enum Domain: String {
        /// The usual: 2.0–3.2 m away, 0.6–1.3 m up, a 70–78° lens, a 640–1280 px mask.
        case normal
        /// Beyond those: closer or farther (1.6–2.0 or 3.2–3.8 m), lower or higher
        /// (0.35–0.6 or 1.3–1.55 m), a narrower or wider lens (64–70° or 78–84°), more
        /// hair (2–6 cm), a coarser mask (480–640 px) with twice the edge noise and a
        /// dilation up to 3 px, turning in 6–8 or 12–16 s.
        case shifted
        /// Either of the two, at random: what the model is trained on (domain
        /// randomisation: real rooms and phones vary more than any one setting).
        case wide
        /// Effects never seen in training, for the final test: the phone rolled 2–5° off
        /// level, the user leaning 1–4° forward or back, the mask dilated more on one side
        /// than the other, hair 0–4 cm; distances and heights from the wide ranges.
        case unseen
    }

    func record(heightCm: Double, rng: inout RNG, off: Set<String> = [], domain: Domain = .normal,
                stops: Bool = false, noise: MaskNoise = .independent, crooked: Double = 0) -> Recording {
        let c = conditions(rng: &rng, domain: domain, off: off, crooked: crooked)
        let (shifted, roll, lean, lopsided, ratios) = (c.shifted, c.roll, c.lean, c.lopsided, c.ratios)
        let (hair, distance, camHeight, pitch, focal) = (c.hair, c.distance, c.camHeight, c.pitch, c.focal)
        let (maskWidth, maskHeight, edgeNoise, dilation) = (c.maskWidth, c.maskHeight, c.edgeNoise, c.dilation)
        let zc = torsoCentreZ
        var lasting = noise == .correlated ? MaskError(seed: rng.next()) : nil

        // Turning as the app's users do (FilmedTurnValidationTests): 8–12 s, unevenly.
        let duration = shifted ? rng.either((6, 8), (12, 16)) : rng.range(8, 12), wobble = 0.12 * rng.uniform(), phase = rng.uniform() * 2 * .pi
        let still = rng.range(0.3, 0.9), rest = 0.8
        var turn = TurnRecording()
        var filmed: [BodyLevel: [[Double?]]] = [:]
        for level in Self.levels { filmed[level] = Self.offsets.map { _ in [] } }
        var t = 0.0
        var swayX = 0.0, swayZ = 0.0
        var tops: [Double] = [], floors: [Double] = []
        while t <= still + duration + rest {
            let u = min(1, max(0, (t - still) / duration))
            let degrees = 360 * (u + wobble * sin(2 * .pi * u + phase) * sin(.pi * u) / (2 * .pi))
            let theta = Float(degrees * .pi / 180)
            // Standing on one spot, not perfectly: a centimetre of drift.
            if !off.contains("sway") { swayX = 0.9 * swayX + 0.003 * rng.gaussian(); swayZ = 0.9 * swayZ + 0.003 * rng.gaussian() }
            let proj = project(theta: theta, lean: lean, roll: roll, swayX: Float(swayX), swayZ: Float(swayZ),
                               camHeight: camHeight, distance: distance, pitch: pitch, focal: focal,
                               maskWidth: maskWidth, maskHeight: maskHeight, zc: zc)
            // The top of the head (plus hair) and the soles.
            var (top, floor) = extent(proj)
            let headPx = (floor - top) / statureM
            top -= hair * headPx
            let personPx = Double(floor - top)
            tops.append(Double(top / maskHeight)); floors.append(Double(floor / maskHeight))
            // The body's centre column: the hips' centre, projected.
            let centre = Double(maskWidth / 2 + Float(swayX) * focal / distance)
            var outlier = !off.contains("mask") && rng.uniform() < (lasting == nil ? 0.05 : 0.025) ? 1.05 + 0.1 * rng.uniform() : 1.0
            if let error = lasting { outlier = max(outlier, error.widening) }
            /// Edge noise, SD 1, on the row this fraction of stature up.
            func edge(_ ratio: Double) -> Double {
                guard let lasting else { return rng.gaussian() }
                return (lasting.at(1 - ratio) + rng.gaussian()) * 0.5.squareRoot()
            }
            var levelWidths: [BodyLevel: Double] = [:]
            var profile: [BodyLevel: [Double?]] = [:]
            let seen = widths(at: Self.levels.flatMap { level in
                Self.offsets.map { Float(Double(top) + (1 - (ratios[level]! + $0)) * personPx) }
            }, centre: Float(centre), proj)
            for (l, level) in Self.levels.enumerated() {
                for (k, offset) in Self.offsets.enumerated() {
                    let ratio = ratios[level]! + offset
                    var w = seen[l * Self.offsets.count + k]
                    if var px = w {
                        px = off.contains("mask") ? px : (px + 2 * dilation + lopsided + edgeNoise * edge(ratio)).rounded()
                        px *= outlier
                        w = px * heightCm / personPx
                    }
                    filmed[level]![k].append(w)
                    profile[level, default: []].append(w)
                    if offset == 0, let w { levelWidths[level] = w }
                }
            }
            let span = max(0.27, abs(cos(degrees * .pi / 180))) + (off.contains("mask") ? 0 : 0.03 * rng.gaussian())
            // The frame's width profile down the torso, as the app reads it (no legs: the
            // silhouette fit then shapes the torso only).
            var stop: StopProfile?
            if stops {
                let seen = widths(at: SilhouetteRows.torso.map { top + Float($0) * Float(personPx) }, centre: Float(centre), proj)
                let torso = zip(SilhouetteRows.torso, seen).map { f, w -> Double? in
                    guard var px = w else { return nil }
                    if !off.contains("mask") { px = (px + 2 * dilation + edgeNoise * edge(1 - f)).rounded() }
                    return px * heightCm / personPx
                }
                stop = StopProfile(station: 0, torso: torso, legs: SilhouetteRows.thigh.map { _ in [] },
                                   legsOuter: SilhouetteRows.thigh.map { _ in nil })
            }
            turn.add(.init(time: t, spanRatio: span, widths: levelWidths, profile: profile,
                           top: Double(top / maskHeight), floor: Double(floor / maskHeight), stop: stop))
            lasting?.advance(0.1)
            t += 0.1
        }
        var rec = Recording(turn: turn, widths: filmed, hairCm: Double(hair) * heightCm, distance: Double(distance),
                            cameraHeight: Double(camHeight))
        rec.topFraction = tops.sorted()[tops.count / 2]
        rec.floorFraction = floors.sorted()[floors.count / 2]
        return rec
    }

    /// The width in pixels of the silhouette's run through the centre column on each row.
    func widths(at rows: [Float], centre: Float, _ p: [SIMD2<Float>]) -> [Double?] {
        runs(at: rows, p).map { Self.through(centre, $0).map { Double($0.1 - $0.0) } }
    }

    /// The run through the centre column, or the nearest to it.
    static func through(_ centre: Float, _ runs: [(Float, Float)]) -> (Float, Float)? {
        runs.first { $0.0 <= centre && $0.1 >= centre }
            ?? runs.min { abs(($0.0 + $0.1) / 2 - centre) < abs(($1.0 + $1.1) / 2 - centre) }
    }

    /// The silhouette's runs on each row, left to right: where the drawn triangles cross
    /// the row, merged where they touch. One pass over the triangles for all the rows.
    func runs(at rows: [Float], _ p: [SIMD2<Float>]) -> [[(Float, Float)]] {
        let order = rows.indices.sorted { rows[$0] < rows[$1] }
        let ys = order.map { rows[$0] }
        var spans = [[(Float, Float)]](repeating: [], count: ys.count)
        for (a, b, c) in drawn {
            let pa = p[a], pb = p[b], pc = p[c]
            let lo = min(pa.y, pb.y, pc.y), hi = max(pa.y, pb.y, pc.y)
            guard hi > lo, let last = ys.last, lo <= last, hi >= ys[0] else { continue }
            // The first row at or below the triangle's top edge.
            var k = 0, end = ys.count
            while k < end { let mid = (k + end) / 2; if ys[mid] < lo { k = mid + 1 } else { end = mid } }
            while k < ys.count, ys[k] <= hi {
                let y = ys[k]
                var l = Float.greatestFiniteMagnitude, r = -Float.greatestFiniteMagnitude
                for (u, v) in [(pa, pb), (pb, pc), (pc, pa)] where (u.y - y) * (v.y - y) <= 0 && u.y != v.y {
                    let x = u.x + (v.x - u.x) * (y - u.y) / (v.y - u.y)
                    l = min(l, x); r = max(r, x)
                }
                if l <= r { spans[k].append((l, r)) }
                k += 1
            }
        }
        var out = [[(Float, Float)]](repeating: [], count: ys.count)
        for (k, i) in order.enumerated() {
            for s in spans[k].sorted(by: { $0.0 < $1.0 }) {
                if let last = out[i].last, s.0 <= last.1 + 1 {
                    out[i][out[i].count - 1].1 = max(last.1, s.1)
                } else {
                    out[i].append(s)
                }
            }
        }
        return out
    }
}
