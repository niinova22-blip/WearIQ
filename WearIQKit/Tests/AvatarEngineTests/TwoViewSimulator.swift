import Foundation
@testable import AvatarEngine
@testable import BodyMeasurementEngine
import WearIQCore

/// The two-photo scan on the filmed turn's bodies and conditions: one still from the
/// front and one from the side, instead of the turn (`record`).
///
/// One camera, one mask (size, dilation), one head of hair and one placing of the levels
/// serve both stills; the person doesn't face the phone exactly or turn exactly 90° (yaw
/// error, either way round), and stands a centimetre or so off their spot in each. The
/// arms are left out as in the turn, so what hanging arms would hide of the torso's depth
/// in a real side photo is not simulated.
extension ScanSimulator {
    func views(heightCm: Double, rng: inout RNG, domain: Domain) -> TwoViewCapture {
        let c = conditions(rng: &rng, domain: domain)
        let zc = torsoCentreZ

        func still(degrees: Double, rng: inout RNG) -> ViewRows {
            // The turn's drift (0.9 × the last + 3 mm per frame) at any one moment.
            let drift = 0.003 / (1 - 0.9 * 0.9).squareRoot()
            let swayX = Float(drift * rng.gaussian()), swayZ = Float(drift * rng.gaussian())
            let proj = project(theta: Float(degrees * .pi / 180), lean: c.lean, roll: c.roll, swayX: swayX, swayZ: swayZ,
                               camHeight: c.camHeight, distance: c.distance, pitch: c.pitch, focal: c.focal,
                               maskWidth: c.maskWidth, maskHeight: c.maskHeight, zc: zc)
            var (top, floor) = extent(proj)
            top -= c.hair * (floor - top) / statureM
            let personPx = Double(floor - top)
            let centre = c.maskWidth / 2 + swayX * c.focal / c.distance
            // One mask in twenty widened, as the turn's frames are; a photo has no other
            // frames to outvote it.
            let outlier = rng.uniform() < 0.05 ? 1.05 + 0.1 * rng.uniform() : 1.0
            var widths: [BodyLevel: [Double?]] = [:]
            for level in Self.levels {
                widths[level] = Self.offsets.map { offset -> Double? in
                    let row = Double(top) + (1 - (c.ratios[level]! + offset)) * personPx
                    guard var px = self.widths(at: [Float(row)], centre: centre, proj)[0] else { return nil }
                    px = (px + 2 * c.dilation + c.lopsided + c.edgeNoise * rng.gaussian()).rounded()
                    return px > 0 ? px * outlier * heightCm / personPx : nil
                }
            }
            return ViewRows(widths: widths, top: Double(top / c.maskHeight), floor: Double(floor / c.maskHeight))
        }

        let front = still(degrees: 5 * rng.gaussian(), rng: &rng)
        let turned = rng.uniform() < 0.5 ? -90.0 : 90.0
        let side = still(degrees: turned + 8 * rng.gaussian(), rng: &rng)
        // What the phone reports of how it is held, a little off.
        let pitchDegrees = Double(c.pitch) * 180 / .pi + 0.3 * rng.gaussian()
        let fovDegrees = Double(c.vfov) * 180 / .pi + 0.3 * rng.gaussian()
        return TwoViewCapture(front: front, side: side, pitchDegrees: pitchDegrees, verticalFOVDegrees: fovDegrees)
    }
}
