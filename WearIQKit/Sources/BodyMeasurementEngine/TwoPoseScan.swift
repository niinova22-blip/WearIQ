import Foundation
import WearIQCore

/// How the phone was held when a picture was taken, from its motion sensor.
public struct PhoneTilt: Sendable, Equatable {
    /// The camera's tilt out of level, degrees: positive when it looks up, negative when
    /// it looks down, 0 when the phone stands upright.
    public var pitchDegrees: Double
    /// How far the picture is turned, degrees: positive when an upright person appears
    /// turned clockwise in it (their head towards the picture's right edge).
    public var rollDegrees: Double

    public init(pitchDegrees: Double, rollDegrees: Double) {
        self.pitchDegrees = pitchDegrees
        self.rollDegrees = rollDegrees
    }

    public enum Camera: Sendable { case back, front }

    /// From Core Motion's gravity (`CMDeviceMotion.gravity`: the way down in the phone's own
    /// axes, x to the screen's right, y to its top, z out of the screen; about (0, −1, 0)
    /// with the phone upright). For portrait pictures, the front camera's mirrored as
    /// the app takes them (`isVideoMirrored`); of an unmirrored front picture the roll has
    /// the other sign. Nil when the reading isn't gravity's.
    public init?(gravityX x: Double, y: Double, z: Double, camera: Camera) {
        let length = (x * x + y * y + z * z).squareRoot()
        guard length.isFinite, length > 0.5, length < 1.5 else { return nil }
        let up = (camera == .back ? z : -z) / length
        self.init(pitchDegrees: asin(max(-1, min(1, up))) * 180 / .pi, rollDegrees: atan2(-x, -y) * 180 / .pi)
    }
}

/// One picture of the two-pose scan, measured. The mask itself is not kept.
///
/// The simulator that trains the model draws masks and measures them with this same code
/// (`ScanSimulator.twoPose` in the tests), so training and the phone can't read a mask differently.
public struct ScanPicture: Sendable {
    /// The outline on the model's rows, the picture turned upright.
    let frame: StillFrame
    /// The joints in the upright picture, in picture heights: x from its middle, y from its top.
    let joints: [BodyJoint: Point2D]
    let pitchDegrees: Double
    let verticalFOVDegrees: Double
    let seconds: Double

    /// Nil when the picture can't be used: nobody in it, the head or the feet cut off, no
    /// hip joint, or a reading out of range.
    ///
    /// - Parameters:
    ///   - mask: the person alone (`BinaryMask.isolatingPerson`), over the camera's whole
    ///     portrait picture, not cropped, with square pixels (`matchingAspect`).
    ///   - joints: as fractions of the picture's width and height, y down
    ///     (`RotationFrame.joints`). Every picture needs `root` or a hip; the front ones both
    ///     shoulders as well, the side ones `nose` and `neck`.
    ///   - tilt: how the phone was held.
    ///   - verticalFOVDegrees: the angle the picture's height covers. For a portrait
    ///     picture that is the sensor's long side: `AVCaptureDevice.activeFormat.videoFieldOfView`,
    ///     as long as the picture isn't cropped or stabilised.
    ///   - seconds: when it was taken, from any fixed start.
    public init?(mask: BinaryMask, joints: [BodyJoint: Point2D], tilt: PhoneTilt, verticalFOVDegrees: Double, seconds: Double) {
        guard abs(tilt.rollDegrees) <= 20, abs(tilt.pitchDegrees) <= 45, (30...120).contains(verticalFOVDegrees), seconds.isFinite,
              mask.width > 0, mask.height > 0 else { return nil }
        let upright = UprightMask(mask: mask, rollDegrees: tilt.rollDegrees)
        let turned = joints.filter { $0.value.x.isFinite && $0.value.y.isFinite }.mapValues { upright.point($0) }
        let hips = [BodyJoint.root, .leftHip, .rightHip].compactMap { turned[$0]?.x }
        guard !hips.isEmpty,
              let frame = upright.frame(centre: hips.reduce(0, +) / Double(hips.count) * Double(mask.height)) else { return nil }
        self.frame = frame
        self.joints = turned
        pitchDegrees = tilt.pitchDegrees
        self.verticalFOVDegrees = verticalFOVDegrees
        self.seconds = seconds
    }

    /// The shoulders' span over the person's height in the picture.
    var shoulderSpan: Double? {
        guard let l = joints[.leftShoulder], let r = joints[.rightShoulder] else { return nil }
        return abs(l.x - r.x) / (frame.floor - frame.top)
    }

    /// Rows of the shoulder and hip joints, fractions of the picture's height.
    var shoulderRow: Double? {
        guard let l = joints[.leftShoulder], let r = joints[.rightShoulder] else { return nil }
        return (l.y + r.y) / 2
    }
    var hipRow: Double? {
        let rows = [BodyJoint.root, .leftHip, .rightHip].compactMap { joints[$0]?.y }
        return rows.isEmpty ? nil : rows.reduce(0, +) / Double(rows.count)
    }
}

/// A mask read along rows that are level in the room, whatever the phone's roll.
/// Positions are in pixels from the picture's middle, y down.
struct UprightMask {
    let mask: BinaryMask
    private let c: Double, s: Double, cx: Double, cy: Double
    /// Fewer person pixels than this on a row are noise (as in `SilhouetteAnalyzer`), and a
    /// gap this wide is no gap.
    private static let speck = 3, gap = 2.0

    init(mask: BinaryMask, rollDegrees: Double) {
        self.mask = mask
        c = cos(rollDegrees * .pi / 180)
        s = sin(rollDegrees * .pi / 180)
        cx = Double(mask.width) / 2
        cy = Double(mask.height) / 2
    }

    /// A point given in fractions of the picture, in the upright picture: in picture
    /// heights, x from the middle and y from the top.
    func point(_ p: Point2D) -> Point2D {
        let x = p.x * Double(mask.width) - cx, y = p.y * Double(mask.height) - cy, h = Double(mask.height)
        return Point2D((x * c + y * s) / h, 0.5 + (y * c - x * s) / h)
    }

    /// The person's runs along a level row, left to right.
    func runs(_ y: Double) -> [(left: Double, right: Double)] {
        var out: [(left: Double, right: Double)] = []
        var start = 0.0, inside = false
        // Far enough past the sides that a turned row still crosses the whole picture.
        let margin = Int((abs(s) * cy).rounded(.up)) + 1
        for k in -margin...(mask.width + margin) {
            let x = Double(k) + 0.5 - cx
            let person = mask[Int((cx + x * c - y * s).rounded(.down)), Int((cy + x * s + y * c).rounded(.down))]
            if person && !inside {
                start = x - 0.5
                inside = true
                // The gap was a hole a pixel or two wide: carry on with the run before it.
                if let last = out.last, start - last.right <= Self.gap {
                    start = last.left
                    out.removeLast()
                }
            } else if !person && inside {
                out.append((start, x - 0.5))
                inside = false
            }
        }
        return out
    }

    /// The top of the head (hair and all) and the soles; nil with nobody in the picture or
    /// the person cut by its top or bottom edge.
    func extent() -> (top: Double, floor: Double)? {
        let rows = mask.rowEnds()
        guard let first = rows.first, let last = rows.last, first.y > 0, last.y < mask.height - 1 else { return nil }
        var low = Double.infinity, high = -Double.infinity
        for row in rows {
            let y = Double(row.y) + 0.5 - cy
            for x in [Double(row.first) + 0.5 - cx, Double(row.last) + 0.5 - cx] {
                low = min(low, y * c - x * s)
                high = max(high, y * c - x * s)
            }
        }
        func solid(_ y: Double) -> Bool { runs(y).contains { $0.right - $0.left >= Double(Self.speck) } }
        while low < high, !solid(low) { low += 1 }
        while high > low, !solid(high) { high -= 1 }
        guard high - low > Double(mask.height) / 4 else { return nil }
        return (low - 0.5, high + 0.5)
    }

    /// The outline on the model's rows, from the column `centre` (the hips').
    func frame(centre: Double) -> StillFrame? {
        guard let (top, floor) = extent() else { return nil }
        let person = floor - top, side = cx - 1
        var edges: [(left: Double, right: Double)?] = []
        for row in TwoViewGirthModel.rows {
            let runs = runs(top + row * person).filter { $0.right - $0.left >= Double(Self.speck) }
            // The run through the hips' column, or the nearest to it.
            let run = runs.first { $0.left <= centre && $0.right >= centre }
                ?? runs.min { abs(($0.left + $0.right) / 2 - centre) < abs(($1.left + $1.right) / 2 - centre) }
            if let run, run.left > -side, run.right < side {
                edges.append((left: (run.left - centre) / person, right: (run.right - centre) / person))
            } else {
                edges.append(nil)
            }
        }
        let h = Double(mask.height)
        return StillFrame(edges: edges, top: 0.5 + top / h, floor: 0.5 + floor / h)
    }
}

/// Chest, waist and hip from about four seconds in front of a leaning phone: facing it for a
/// second, turning to either side, standing side-on for a second. Runs on the phone, offline.
///
/// Take a picture every tenth of a second: 10 facing, about 20 while turning, 10 side-on.
/// The phone must stand still, and nothing must hide the torso (arms a little away from it).
/// docs/SCAN_TRAINING.md §11–12 has the errors on simulated people; no real person has been
/// checked with a tape yet.
public struct TwoPoseScan: Sendable {
    /// Facing the phone.
    public var front: [ScanPicture]
    /// From the last picture facing the phone to the first side-on, in order, at a steady rate.
    public var turning: [ScanPicture]
    /// Side-on, turned either way.
    public var side: [ScanPicture]

    /// Fewer usable pictures than this of a pose, or of the turn, are no scan.
    public static let minimumPerPose = 5, minimumTurning = 10

    public init(front: [ScanPicture] = [], turning: [ScanPicture] = [], side: [ScanPicture] = []) {
        self.front = front
        self.turning = turning
        self.side = side
    }

    /// The girths of chest, waist and hip, cm, each with about one standard deviation: twice
    /// the error on simulated people, since real ones are measured two to three times worse
    /// than simulated ones, and more when the networks disagree. All three or, when the scan
    /// is incomplete or outside what the model has learned, none.
    ///
    /// - Parameters:
    ///   - heightCm: the user's height without shoes. It is the scan's ruler.
    ///   - weightKg: the user's weight.
    ///   - sex: picks the body proportions.
    public func girths(heightCm: Double, weightKg: Double, sex: BodySex) -> [BodyLevel: MeasuredValue] {
        guard let capture = capture(heightCm: heightCm) else { return [:] }
        return TwoViewGirthModel.girths(capture, heightCm: heightCm, weightKg: weightKg, sex: sex)
    }

    /// The pictures as the model takes them; nil when something it needs is missing.
    func capture(heightCm: Double) -> TwoViewCapture? {
        guard front.count >= Self.minimumPerPose, side.count >= Self.minimumPerPose, turning.count >= Self.minimumTurning,
              heightCm.isFinite, heightCm > 0, let still = StillFrame.median(front.map(\.frame)) else { return nil }
        let all = front + turning + side
        // Leaning on something, the phone doesn't move.
        let pitches = all.map(\.pitchDegrees), pitch = StillFrame.middle(pitches)
        guard pitches.allSatisfy({ abs($0 - pitch) <= 3 }) else { return nil }
        let fov = StillFrame.middle(all.map(\.verticalFOVDegrees))

        let shoulders = front.compactMap(\.shoulderRow), hips = front.compactMap(\.hipRow), spans = front.compactMap(\.shoulderSpan)
        guard shoulders.count * 2 > front.count, hips.count * 2 > front.count,
              let camera = TwoViewGirthModel.Camera(still, pitchDegrees: pitch, verticalFOVDegrees: fov, heightCm: heightCm) else { return nil }
        // Where the joints are on the body, the camera's perspective undone.
        let shoulder = camera.at(StillFrame.middle(shoulders)).height / (heightCm / 100)
        let hip = camera.at(StillFrame.middle(hips)).height / (heightCm / 100)
        let span = StillFrame.middle(spans)
        guard (0.7...0.9).contains(shoulder), (0.42...0.62).contains(hip), span > 0.05 else { return nil }

        // Side-on, the nose is in front of the neck.
        let ahead = side.compactMap { p -> Double? in
            guard let nose = p.joints[.nose], let neck = p.joints[.neck] else { return nil }
            return nose.x - neck.x
        }
        guard ahead.count * 2 > side.count else { return nil }
        let nose = StillFrame.middle(ahead)
        guard nose != 0 else { return nil }

        let passing = turning.map { PassingFrame(frame: $0.frame, spanRatio: $0.shoulderSpan.map { $0 / span }, seconds: $0.seconds) }
        return TwoViewCapture(front: front.map(\.frame), side: side.map(\.frame), passing: passing, sideFacesRight: nose > 0,
                              levelRatios: JointHeights.levelRatios(shoulder: shoulder, hip: hip),
                              pitchDegrees: pitch, verticalFOVDegrees: fov)
    }
}
