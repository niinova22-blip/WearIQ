import Foundation
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// The two-photo scan on the filmed turn's bodies and conditions: a short burst from the
/// front and one from the side, instead of the turn (`record`).
///
/// One camera, one mask (size, dilation), one head of hair and one placing of the levels
/// serve both poses. The person doesn't face the phone exactly or turn exactly 90° (yaw
/// error, either way round, the same through a burst), and drifts a centimetre or so.
///
/// Unlike the filmed turn's, the pictures are turned upright by the motion sensor's
/// reading of the phone's sideways tilt (0.3° off).
///
/// The camera may go on taking pictures while the person turns from the one pose to the
/// other (`passing`): two seconds, as unevenly as the filmed turn, the angle known only by
/// the shoulders' span, read as badly as there.
///
/// The arms are left out as in the turn, so what hanging arms would hide of the torso's
/// depth in a real side photo is not simulated.
extension ScanSimulator {
    /// - Parameter burst: pictures per pose, a tenth of a second apart. With `.correlated`
    ///   noise the lasting part of the mask's error is the same in all of them.
    /// - Parameter aim: how far off the body's middle the phone points, degrees up or down
    ///   (SD); 0 is the filmed turn's perfect aim.
    func views(heightCm: Double, rng: inout RNG, domain: Domain, burst: Int = 10, noise: MaskNoise = .independent,
               passing: Bool = false, aim: Double = 0, crooked: Double = 0) -> TwoViewCapture {
        var c = conditions(rng: &rng, domain: domain, crooked: crooked)
        c.roll = Float(0.3 * rng.gaussian() * .pi / 180)
        if aim > 0 { c.pitch += Float(aim * rng.gaussian() * .pi / 180) }
        let zc = torsoCentreZ

        /// Pictures a tenth of a second apart, at these angles.
        func pictures(_ degrees: [Double], still: Bool, rng: inout RNG) -> [StillFrame] {
            // The turn's drift: 0.9 × the last + 3 mm per frame.
            let drift = 0.003 / (1 - 0.9 * 0.9).squareRoot()
            var swayX = drift * rng.gaussian(), swayZ = drift * rng.gaussian()
            var lasting = noise == .correlated ? [MaskError(seed: rng.next()), MaskError(seed: rng.next())] : []
            /// One edge's noise, SD 1.
            func edge(_ side: Int, _ row: Double) -> Double {
                lasting.isEmpty ? rng.gaussian() : (lasting[side].at(row) + rng.gaussian()) * 0.5.squareRoot()
            }
            return degrees.map { angle in
                let proj = project(theta: Float(angle * .pi / 180), lean: c.lean, roll: c.roll, swayX: Float(swayX), swayZ: Float(swayZ),
                                   camHeight: c.camHeight, distance: c.distance, pitch: c.pitch, focal: c.focal,
                                   maskWidth: c.maskWidth, maskHeight: c.maskHeight, zc: zc)
                var (top, floor) = extent(proj)
                top -= c.hair * (floor - top) / statureM
                let person = Double(floor - top)
                let centre = c.maskWidth / 2 + Float(swayX) * c.focal / c.distance
                // One mask in twenty widened, as the turn's frames are.
                var spill = rng.uniform() < (lasting.isEmpty ? 0.05 : 0.025) ? 1.05 + 0.1 * rng.uniform() : 1.0
                if let first = lasting.first { spill = max(spill, first.widening) }
                let seen = runs(at: TwoViewGirthModel.rows.map { top + Float($0) * (floor - top) }, proj)
                // The turn's width noise shared between the two edges; a lopsided mask
                // spreads to one of them.
                let sd = c.edgeNoise / 2.squareRoot()
                let edges = zip(TwoViewGirthModel.rows, seen).map { row, runs -> (left: Double, right: Double)? in
                    guard let run = Self.through(centre, runs) else { return nil }
                    let l = (Double(run.0) - c.dilation + sd * edge(0, row)).rounded()
                    let r = (Double(run.1) + c.dilation + c.lopsided + sd * edge(1, row)).rounded()
                    guard r > l else { return nil }
                    let middle = (l + r) / 2 - Double(centre), half = (r - l) / 2 * spill
                    return ((middle - half) / person, (middle + half) / person)
                }
                swayX = 0.9 * swayX + 0.003 * rng.gaussian(); swayZ = 0.9 * swayZ + 0.003 * rng.gaussian()
                if !still { for i in lasting.indices { lasting[i].advance(0.1) } }
                return StillFrame(edges: edges, top: Double(top / c.maskHeight), floor: Double(floor / c.maskHeight))
            }
        }

        let front = 5 * rng.gaussian()
        let facesRight = rng.uniform() < 0.5
        let side = (facesRight ? 90 : -90) + 8 * rng.gaussian()
        let frontFrames = pictures(Array(repeating: front, count: burst), still: true, rng: &rng)
        let sideFrames = pictures(Array(repeating: side, count: burst), still: true, rng: &rng)
        // What the phone reports of how it is held, a little off.
        let pitchDegrees = Double(c.pitch) * 180 / .pi + 0.3 * rng.gaussian()
        let fovDegrees = Double(c.vfov) * 180 / .pi + 0.3 * rng.gaussian()
        var between: [PassingFrame] = []
        if passing {
            // Uneven the way the filmed turn is: up to 12% of its speed there, three times
            // that here, over the quarter.
            let wobble = 0.36 * rng.uniform(), phase = rng.uniform() * 2 * .pi
            let angles = (0..<20).map { i -> Double in
                let u = Double(i) / 19
                return front + (side - front) * min(1, max(0, u + wobble * sin(2 * .pi * u + phase) * sin(.pi * u) / (2 * .pi)))
            }
            between = zip(angles, pictures(angles, still: false, rng: &rng)).map { angle, frame in
                PassingFrame(frame: frame, spanRatio: max(0.27, abs(cos(angle * .pi / 180))) + 0.03 * rng.gaussian())
            }
        }
        return TwoViewCapture(front: frontFrames, side: sideFrames, passing: between, sideFacesRight: facesRight, levelRatios: c.ratios,
                              pitchDegrees: pitchDegrees, verticalFOVDegrees: fovDegrees)
    }
}
