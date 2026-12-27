import Foundation
import WearIQCore

/// What one photo's silhouette gives: the mask's widths around each level.
public struct ViewRows: Sendable {
    /// Per level, one width (cm) per `LearnedGirthModel.offsets` row; index 3 is the level row.
    public var widths: [BodyLevel: [Double?]]
    /// The mask's top and floor rows, as fractions of the mask height.
    public var top: Double
    public var floor: Double

    public init(widths: [BodyLevel: [Double?]], top: Double, floor: Double) {
        self.widths = widths
        self.top = top
        self.floor = floor
    }
}

/// A front photo and a side photo, and how the camera was held.
public struct TwoViewCapture: Sendable {
    public var front: ViewRows
    public var side: ViewRows
    public var pitchDegrees: Double
    public var verticalFOVDegrees: Double

    public init(front: ViewRows, side: ViewRows, pitchDegrees: Double, verticalFOVDegrees: Double) {
        self.front = front
        self.side = side
        self.pitchDegrees = pitchDegrees
        self.verticalFOVDegrees = verticalFOVDegrees
    }
}

/// Chest, waist and hip girths from two photos. Under test on synthetic data against
/// the filmed turn (`LearnedGirthModel`).
public enum TwoViewGirthModel {
    public static let featureCount = 28

    /// The feature vector for each level seen in both photos. The order is what the
    /// model is trained with; do not reorder.
    public static func features(_ c: TwoViewCapture, heightCm: Double, weightKg: Double, sex: BodySex?) -> [BodyLevel: [Double]] {
        guard heightCm > 0, weightKg > 0 else { return [:] }
        let bmi = weightKg / pow(heightCm / 100, 2)
        func width(_ view: ViewRows, _ level: BodyLevel, _ row: Int) -> Double? {
            guard let rows = view.widths[level], rows.indices.contains(row) else { return nil }
            return rows[row]
        }
        var out: [BodyLevel: [Double]] = [:]
        for level in LearnedGirthModel.levels {
            guard let a = width(c.front, level, 3), let b = width(c.side, level, 3), a > 0, b > 0 else { continue }
            let x = a / 2, y = b / 2
            // Ramanujan's ellipse perimeter.
            var f = [log(Double.pi * (3 * (x + y) - ((3 * x + y) * (x + 3 * y)).squareRoot()))]
            for (view, m) in [(c.front, a), (c.side, b)] {
                for k in LearnedGirthModel.offsets.indices where k != 3 {
                    f.append(width(view, level, k).map { $0 / m - 1 } ?? 0)
                }
            }
            f += [b / a, c.front.top, c.front.floor, c.side.top, c.side.floor,
                  c.pitchDegrees / 10, c.verticalFOVDegrees / 100,
                  heightCm / 100, log(weightKg), bmi / 25, sex == .female ? 1 : 0]
            for other in LearnedGirthModel.levels where other != level {
                f.append(width(c.front, other, 3).map { $0 / a } ?? 0)
                f.append(width(c.side, other, 3).map { $0 / b } ?? 0)
            }
            out[level] = f
        }
        return out
    }
}
