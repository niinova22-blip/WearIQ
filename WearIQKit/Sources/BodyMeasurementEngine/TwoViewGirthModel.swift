import Foundation
import WearIQCore

/// One picture of a still pose: where the body's outline is on each row.
public struct StillFrame: Sendable {
    /// Per `TwoViewGirthModel.rows` row, the left and right edge of the body's run, in
    /// fractions of the person's height in the picture, from the body's centre column.
    /// Nil where the row missed.
    public var edges: [(left: Double, right: Double)?]
    /// The mask's top and floor rows, as fractions of the picture's height.
    public var top: Double
    public var floor: Double

    public init(edges: [(left: Double, right: Double)?], top: Double, floor: Double) {
        self.edges = edges
        self.top = top
        self.floor = floor
    }

    /// A burst of the same pose as one picture: on each row the median width about the
    /// median middle, so a frame whose mask spilled over is outvoted.
    public static func median(_ burst: [StillFrame]) -> StillFrame? {
        guard let first = burst.first, burst.allSatisfy({ $0.edges.count == first.edges.count }) else { return nil }
        let edges = first.edges.indices.map { row -> (left: Double, right: Double)? in
            let seen = burst.compactMap { $0.edges[row] }
            guard !seen.isEmpty, seen.count * 2 >= burst.count else { return nil }
            let centre = middle(seen.map { ($0.left + $0.right) / 2 }), half = middle(seen.map { $0.right - $0.left }) / 2
            return (centre - half, centre + half)
        }
        return StillFrame(edges: edges, top: middle(burst.map(\.top)), floor: middle(burst.map(\.floor)))
    }

    /// The median; 0 of nothing.
    static func middle(_ x: [Double]) -> Double {
        let s = x.sorted(), n = s.count
        guard n > 0 else { return 0 }
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }
}

/// One picture of the user turning from the front pose to the side pose.
public struct PassingFrame: Sendable {
    public var frame: StillFrame
    /// The shoulders' span in the picture over their span from the front: about |cos θ|.
    /// Nil when a shoulder wasn't found.
    public var spanRatio: Double?
    /// When it was taken, from any fixed start.
    public var seconds: Double

    public init(frame: StillFrame, spanRatio: Double?, seconds: Double) {
        self.frame = frame
        self.spanRatio = spanRatio
        self.seconds = seconds
    }
}

/// A short burst from the front and one from the side, and how the camera was held.
public struct TwoViewCapture: Sendable {
    public var front: [StillFrame]
    public var side: [StillFrame]
    /// Pictures while the user turned from the one to the other, in order; empty when the
    /// camera only took the two poses.
    public var passing: [PassingFrame]
    /// In the side pictures, whether the person faces the picture's right edge.
    public var sideFacesRight: Bool
    /// Where the skeleton puts each level, as fractions of stature above the floor
    /// (`JointHeights`).
    public var levelRatios: [BodyLevel: Double]
    /// The camera's tilt, positive when it looks up.
    public var pitchDegrees: Double
    public var verticalFOVDegrees: Double

    public init(front: [StillFrame], side: [StillFrame], passing: [PassingFrame] = [], sideFacesRight: Bool, levelRatios: [BodyLevel: Double],
                pitchDegrees: Double, verticalFOVDegrees: Double) {
        self.front = front
        self.side = side
        self.passing = passing
        self.sideFacesRight = sideFacesRight
        self.levelRatios = levelRatios
        self.pitchDegrees = pitchDegrees
        self.verticalFOVDegrees = verticalFOVDegrees
    }
}

/// Chest, waist and hip girths from a front and a side burst. The app measures through
/// `TwoPoseScan`, which makes a `TwoViewCapture` out of masks and joints.
///
/// The model sees the torso's whole outline, not only the rows round a level: where the
/// waist or the nipples are is read off the shape. The camera's distance and height
/// follow from its tilt and lens and the user's height, so each row of the picture is
/// first put back at its height on the body and its width in cm (`outline`).
public enum TwoViewGirthModel {
    /// The picture's rows, as fractions of the person's height below the top of the mask.
    public static let rows: [Double] = (0..<35).map { 0.22 + 0.01 * Double($0) }
    /// The body heights the outline is resampled at, as fractions of stature.
    static let grid: [Double] = (0..<29).map { 0.47 + 0.01 * Double($0) }
    public static let featureCount = 1 + 3 * grid.count + 15
    /// With the pictures taken in passing: the widths at five angles on every other grid
    /// row, and the mean width on every row.
    public static let passingFeatureCount = featureCount + (5 * grid.count + 1) / 2 + grid.count
    /// Usual hair on top of the head, m: the mask's top stands this much over the user's
    /// height.
    static let hair = 0.0175

    /// Where the camera stands: its distance and height (m), from the angles it sees the
    /// feet and the top of the head at.
    struct Camera {
        var distance: Double, height: Double
        private let pitch: Double, focal: Double

        init?(_ frame: StillFrame, pitchDegrees: Double, verticalFOVDegrees: Double, heightCm: Double) {
            guard frame.floor > frame.top, (10..<170).contains(verticalFOVDegrees) else { return nil }
            pitch = pitchDegrees * .pi / 180
            focal = 0.5 / tan(verticalFOVDegrees * .pi / 360)
            let up = tan(pitch - atan((frame.top - 0.5) / focal)), down = tan(pitch - atan((frame.floor - 0.5) / focal))
            guard up > down else { return nil }
            distance = (heightCm / 100 + TwoViewGirthModel.hair) / (up - down)
            height = -distance * down
        }

        /// The height on the body (m) a picture row (fraction of the picture) shows, and how
        /// many metres one picture height is there.
        func at(_ y: Double) -> (height: Double, scale: Double) {
            let off = atan((y - 0.5) / focal), up = pitch - off
            return (height + distance * tan(up), distance * cos(off) / cos(up) / focal)
        }
    }

    /// The outline in cm at the `grid` heights, the camera's perspective undone.
    static func outline(_ frame: StillFrame, camera: Camera, heightCm: Double) -> [(left: Double, right: Double)]? {
        guard frame.edges.count == rows.count else { return nil }
        let person = frame.floor - frame.top
        // From the feet up.
        var points: [(h: Double, left: Double, right: Double)] = []
        for (row, edge) in zip(rows, frame.edges).reversed() {
            guard let edge else { continue }
            let (h, scale) = camera.at(frame.top + row * person)
            points.append((h / (heightCm / 100), edge.left * person * scale * 100, edge.right * person * scale * 100))
        }
        // A row or two may miss; not a stretch of the torso.
        guard points.count >= rows.count - 5 else { return nil }
        return grid.map { h in
            guard let i = points.firstIndex(where: { $0.h >= h }) else { return (points[points.count - 1].left, points[points.count - 1].right) }
            guard i > 0 else { return (points[0].left, points[0].right) }
            let a = points[i - 1], b = points[i], t = (h - a.h) / (b.h - a.h)
            return (a.left + (b.left - a.left) * t, a.right + (b.right - a.right) * t)
        }
    }

    /// The angle (degrees) of each picture taken in passing: a steady turn fitted to where
    /// the shoulders' span tells the angle best (not near the front, where it hardly
    /// changes, nor near the side, where the skeleton is unreliable). Nil with fewer than
    /// three such pictures.
    static func angles(_ spans: [Double?], seconds: [Double]) -> [Double]? {
        guard let first = seconds.first, let last = seconds.last, last > first else { return nil }
        let end = Double(seconds.count - 1) / Double(seconds.count)
        let times = seconds.map { ($0 - first) / (last - first) * end }
        var t: [Double] = [], seen: [Double] = []
        for (time, span) in zip(times, spans) {
            if let span { t.append(time); seen.append(span) }
        }
        let steady = medianOfThree(seen), n = steady.count
        guard steady.filter({ $0 > 0.35 && $0 < 0.94 }).count >= 3 else { return nil }
        let a = steady.map { acos(max(-1, min(1, $0))) * 180 / .pi }
        let w = steady.map { $0 > 0.35 && $0 < 0.94 ? 1.001 : 0.001 }
        let sum = w.reduce(0, +)
        let tm = zip(w, t).reduce(0) { $0 + $1.0 * $1.1 } / sum, am = zip(w, a).reduce(0) { $0 + $1.0 * $1.1 } / sum
        var across = 0.0, along = 0.0
        for i in 0..<n { across += w[i] * (t[i] - tm) * (a[i] - am); along += w[i] * (t[i] - tm) * (t[i] - tm) }
        let slope = max(60, min(180, across / along))
        return times.map { max(0, min(90, am + slope * ($0 - tm))) }
    }

    /// Each value the median of itself and its neighbours (at the ends, the mean of two).
    static func medianOfThree(_ x: [Double]) -> [Double] {
        x.indices.map { i in
            guard i > 0, i < x.count - 1 else { return x.count > 1 ? (x[i] + x[i == 0 ? 1 : i - 1]) / 2 : x[i] }
            return x[(i - 1)...(i + 1)].sorted()[1]
        }
    }

    /// Log widths (cm) while turning: at 15°, 30°, 45°, 60° and 75° on every other row of
    /// the grid run through angle by angle, and the mean of 0° to 90° on every row (π × it
    /// is the girth of a far, convex, left-right symmetric body). Nil with too few pictures.
    static func passing(_ c: TwoViewCapture, heightCm: Double) -> [Double]? {
        var widths: [[Double]] = [], spans: [Double?] = [], seconds: [Double] = []
        for p in c.passing {
            guard let camera = Camera(p.frame, pitchDegrees: c.pitchDegrees, verticalFOVDegrees: c.verticalFOVDegrees, heightCm: heightCm),
                  let o = outline(p.frame, camera: camera, heightCm: heightCm) else { continue }
            widths.append(o.map { max($0.right - $0.left, 5) }); spans.append(p.spanRatio); seconds.append(p.seconds)
        }
        guard widths.count >= 10, let angles = angles(spans, seconds: seconds) else { return nil }
        let rows = grid.indices.map { g in medianOfThree(widths.map { $0[g] }) }
        let at = (0..<7).map { k -> [Double] in
            let w = angles.map { exp(-0.5 * pow(($0 - 15 * Double(k)) / 8, 2)) + 1e-9 }, sum = w.reduce(0, +)
            return rows.map { row in zip(w, row).reduce(0) { $0 + $1.0 * $1.1 } / sum }
        }
        let between = at[1...5].flatMap { $0 }.map { log($0) }
        return stride(from: 0, to: between.count, by: 2).map { between[$0] }
            + grid.indices.map { g in log(at.reduce(0) { $0 + $1[g] } / 7) }
    }

    /// The feature vector for each level: `featureCount` long, or `passingFeatureCount`
    /// with pictures taken in passing (another model). The order is what the model is trained with; do
    /// not reorder.
    public static func features(_ c: TwoViewCapture, heightCm: Double, weightKg: Double, sex: BodySex?) -> [BodyLevel: [Double]] {
        guard heightCm > 0, weightKg > 0, let front = StillFrame.median(c.front), let side = StillFrame.median(c.side) else { return [:] }
        var outlines: [[(left: Double, right: Double)]] = []
        var cameras: [Camera] = []
        for view in [front, side] {
            guard let camera = Camera(view, pitchDegrees: c.pitchDegrees, verticalFOVDegrees: c.verticalFOVDegrees, heightCm: heightCm),
                  let o = outline(view, camera: camera, heightCm: heightCm) else { return [:] }
            cameras.append(camera); outlines.append(o)
        }
        let ratios = LearnedGirthModel.levels.compactMap { c.levelRatios[$0] }
        guard ratios.count == LearnedGirthModel.levels.count else { return [:] }
        let widths = outlines.map { $0.map { max($0.right - $0.left, 5) } }
        // The side outline's middle line, forward positive: the belly, the bust, the seat.
        let middle = outlines[1].map { ($0.left + $0.right) / 2 * (c.sideFacesRight ? 1 : -1) }
        let mean = middle.reduce(0, +) / Double(middle.count)
        let shared = widths.flatMap { $0.map { log($0) } } + ratios.map { $0 * 10 }
            + [cameras[0].distance, cameras[0].height, c.pitchDegrees / 10,
               heightCm / 100, log(weightKg), weightKg / pow(heightCm / 100, 2) / 25, sex == .female ? 1 : 0,
               c.verticalFOVDegrees / 100, front.top, front.floor, side.top, side.floor]
            + middle.map { ($0 - mean) / 5 }
        let turning = c.passing.isEmpty ? [] : passing(c, heightCm: heightCm)
        guard let turning else { return [:] }
        var out: [BodyLevel: [Double]] = [:]
        for (level, ratio) in zip(LearnedGirthModel.levels, ratios) {
            let x = max(0, min(Double(grid.count) - 1.001, (ratio - grid[0]) / 0.01)), i = Int(x), t = x - Double(i)
            let half = widths.map { ($0[i] * (1 - t) + $0[i + 1] * t) / 2 }
            // Ramanujan's ellipse perimeter at the skeleton's level.
            let ellipse = Double.pi * (3 * (half[0] + half[1]) - ((3 * half[0] + half[1]) * (half[0] + 3 * half[1])).squareRoot())
            out[level] = [log(ellipse)] + shared + turning
        }
        return out
    }
}
