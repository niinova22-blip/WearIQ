import Foundation
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// The two-pose scan on the filmed turn's bodies and conditions: a short burst facing the
/// phone, the pictures while turning to the side, a burst from the side.
///
/// Each picture is a mask, drawn as the camera would give it (the phone's roll and all) and
/// measured by the app's own code (`ScanPicture`), together with the joints the skeleton
/// would find and the motion sensor's reading (0.3° off).
///
/// One camera, one mask (size, dilation), one head of hair and one reading of the joints'
/// heights serve the whole scan. The person doesn't face the phone exactly or turn exactly
/// 90° (yaw error, either way round, the same through a burst), and drifts a centimetre or
/// so. The turn takes two seconds, as unevenly as the filmed turn; its angle is known only
/// by the shoulders' span, read as badly as there.
///
/// The arms are left out as in the turn, so what hanging arms would hide of the torso's
/// depth in a real side photo is not simulated.
extension ScanSimulator {
    /// - Parameter burst: pictures per pose, a tenth of a second apart. With `.correlated`
    ///   noise the lasting part of the mask's error is the same in all of them.
    /// - Parameter aim: how far off the body's middle the phone points, degrees up or down
    ///   (SD); 0 is the filmed turn's perfect aim.
    func twoPose(rng: inout RNG, domain: Domain, burst: Int = 10, noise: MaskNoise = .independent,
                 aim: Double = 0, crooked: Double = 0) -> TwoPoseScan {
        var c = conditions(rng: &rng, domain: domain, crooked: crooked)
        let off = aim > 0 ? Float(aim * rng.gaussian() * .pi / 180) : 0
        let zc = torsoCentreZ, h = statureM
        // The hair, on the crown of the head.
        let body = vertices.map { v in Vec3(v.x, v.y + c.hair * h * max(0, min(1, (v.y / h - 0.93) / 0.07)), v.z) }

        /// Points of the body in an upright picture.
        func upright(_ points: [Vec3], theta: Float, swayX: Double, swayZ: Double) -> [SIMD2<Float>] {
            project(theta: theta, lean: c.lean, roll: 0, swayX: Float(swayX), swayZ: Float(swayZ), camHeight: c.camHeight,
                    distance: c.distance, pitch: c.pitch, focal: c.focal, maskWidth: c.maskWidth, maskHeight: c.maskHeight,
                    zc: zc, points: points)
        }
        let cr = cos(c.roll), sr = sin(c.roll)
        let middle = SIMD2<Float>(c.maskWidth / 2, c.maskHeight / 2)
        /// Where the held phone's picture shows a point of the upright one.
        func rolled(_ p: SIMD2<Float>) -> SIMD2<Float> {
            let d = p - middle
            return middle + SIMD2(d.x * cr - d.y * sr, d.x * sr + d.y * cr)
        }

        // The app asks for the whole body in the picture, and not too small: whoever is cut off
        // steps back, whoever is less than 0.3 of the picture tall comes closer.
        c.pitch += off
        for _ in 0..<40 {
            var top = Float.infinity, floor = -Float.infinity
            for degrees in [Float(0), 45, 90, -45, -90] {
                for p in upright(body, theta: degrees * .pi / 180, swayX: 0, swayZ: 0) {
                    let y = rolled(p).y
                    top = min(top, y)
                    floor = max(floor, y)
                }
            }
            if top < 0.02 * c.maskHeight || floor > 0.98 * c.maskHeight {
                c.distance *= 1.05
            } else if floor - top < 0.3 * c.maskHeight {
                c.distance *= 0.96
            } else {
                break
            }
            c.pitch = atan2(statureM / 2 - c.camHeight, c.distance) + off
        }

        let tilt = PhoneTilt(pitchDegrees: Double(c.pitch) * 180 / .pi + 0.3 * rng.gaussian(),
                             rollDegrees: Double(c.roll) * 180 / .pi + 0.3 * rng.gaussian())
        let fov = Double(c.vfov) * 180 / .pi + 0.3 * rng.gaussian()
        let width = Int(c.maskWidth), height = Int(c.maskHeight)
        var clock = 0.0

        /// Pictures a tenth of a second apart, at these angles.
        func pictures(_ degrees: [Double], still: Bool, rng: inout RNG) -> [ScanPicture] {
            // The turn's drift: 0.9 × the last + 3 mm per frame.
            let drift = 0.003 / (1 - 0.9 * 0.9).squareRoot()
            var swayX = drift * rng.gaussian(), swayZ = drift * rng.gaussian()
            var lasting = noise == .correlated ? [MaskError(seed: rng.next()), MaskError(seed: rng.next())] : []
            var out: [ScanPicture] = []
            for angle in degrees {
                let theta = Float(angle * .pi / 180)
                let level = upright(body, theta: theta, swayX: swayX, swayZ: swayZ)
                let (top, floor) = extent(level)
                let seen = level.map(rolled)
                // One mask in twenty widened, as the turn's frames are.
                var spill = rng.uniform() < (lasting.isEmpty ? 0.05 : 0.025) ? 1.05 + 0.1 * rng.uniform() : 1.0
                if let first = lasting.first { spill = max(spill, first.widening) }
                let mask = draw(seen, width: width, height: height, spill: spill, conditions: c, rng: &rng) { side, x, y, rng in
                    // One edge's noise, SD 1.
                    guard !lasting.isEmpty else { return rng.gaussian() }
                    let up = (y - Double(middle.y)) * Double(cr) - (x - Double(middle.x)) * Double(sr) + Double(middle.y)
                    return (lasting[side].at((up - Double(top)) / Double(floor - top)) + rng.gaussian()) * 0.5.squareRoot()
                }

                // The skeleton: the shoulders' and hips' heights as read for the whole scan, the
                // rest with Vision's noise.
                let marks = upright([Vec3(0, Float(c.shoulder) * h, zc), Vec3(0, Float(c.hip) * h, zc),
                                     Vec3(0, 0.93 * h, zc + 0.12), Vec3(0, 0.818 * h, zc)], theta: theta, swayX: swayX, swayZ: swayZ)
                let person = floor - top
                let span = max(0.27, abs(cos(angle * .pi / 180))) + 0.03 * rng.gaussian()
                // Shoulder joints about 0.21 of stature apart.
                let half = SIMD2<Float>(Float(0.105 * span) * person, 0)
                func jitter(_ sd: Float) -> SIMD2<Float> { SIMD2(Float(rng.gaussian()), Float(rng.gaussian())) * (sd * person) }
                func fraction(_ p: SIMD2<Float>) -> Point2D {
                    let q = rolled(p)
                    return Point2D(Double(q.x) / Double(width), Double(q.y) / Double(height))
                }
                let joints: [BodyJoint: Point2D] = [
                    .leftShoulder: fraction(marks[0] + half), .rightShoulder: fraction(marks[0] - half),
                    .root: fraction(marks[1] + SIMD2(Float(rng.gaussian()) * 0.006 * person, 0)),
                    .nose: fraction(marks[2] + jitter(0.01)), .neck: fraction(marks[3] + jitter(0.01)),
                ]
                if let picture = ScanPicture(mask: mask, joints: joints, tilt: tilt, verticalFOVDegrees: fov, seconds: clock) {
                    out.append(picture)
                }
                clock += 0.1
                swayX = 0.9 * swayX + 0.003 * rng.gaussian(); swayZ = 0.9 * swayZ + 0.003 * rng.gaussian()
                if !still { for i in lasting.indices { lasting[i].advance(0.1) } }
            }
            return out
        }

        let front = 5 * rng.gaussian()
        let side = (rng.uniform() < 0.5 ? 90 : -90) + 8 * rng.gaussian()
        // Uneven the way the filmed turn is: up to 12% of its speed there, three times
        // that here, over the quarter.
        let wobble = 0.36 * rng.uniform(), phase = rng.uniform() * 2 * .pi
        let between = (0..<20).map { i -> Double in
            let u = Double(i) / 19
            return front + (side - front) * min(1, max(0, u + wobble * sin(2 * .pi * u + phase) * sin(.pi * u) / (2 * .pi)))
        }
        var scan = TwoPoseScan()
        scan.front = pictures(Array(repeating: front, count: burst), still: true, rng: &rng)
        scan.turning = pictures(between, still: false, rng: &rng)
        scan.side = pictures(Array(repeating: side, count: burst), still: true, rng: &rng)
        return scan
    }

    /// The person's mask, every row of it: the silhouette's runs with the mask's dilation and
    /// noise on their edges, `edge(side, x, y, rng)` the noise of one (SD 1).
    private func draw(_ p: [SIMD2<Float>], width: Int, height: Int, spill: Double, conditions c: Conditions, rng: inout RNG,
                      edge: (Int, Double, Double, inout RNG) -> Double) -> BinaryMask {
        let first = max(0, Int(p.map(\.y).min()!)), last = min(height - 1, Int(p.map(\.y).max()!))
        // The turn's width noise shared between the two edges; a lopsided mask spreads to
        // one of them.
        let sd = c.edgeNoise / 2.squareRoot()
        var bits = [Bool](repeating: false, count: width * height)
        for (y, runs) in zip(first...last, runs(at: (first...last).map { Float($0) + 0.5 }, p)) {
            for run in runs {
                let a = Double(run.0), b = Double(run.1), row = Double(y) + 0.5
                let l = a - c.dilation + sd * edge(0, a, row, &rng)
                let r = b + c.dilation + c.lopsided + sd * edge(1, b, row, &rng)
                let middle = (l + r) / 2, half = (r - l) / 2 * spill
                let from = max(0, Int((middle - half).rounded())), to = min(width, Int((middle + half).rounded()))
                if from < to { for x in from..<to { bits[y * width + x] = true } }
            }
        }
        return BinaryMask(width: width, height: height, bits: bits)
    }
}
