import Foundation
import WearIQCore

/// The trained networks, from Resources/TwoViewGirths.bin (written by
/// scripts/scan_training/train_two_view.py --export).
extension TwoViewGirthModel {
    /// One hidden layer of tanh units.
    struct Network: Sendable {
        /// Hidden units × inputs, unit by unit.
        var weights: [Float]
        var bias: [Float]
        var out: [Float]
        var offset: Float

        func callAsFunction(_ z: [Float]) -> Float {
            var sum = offset
            for j in bias.indices {
                var s = bias[j]
                let row = j * z.count
                for i in z.indices { s += weights[row + i] * z[i] }
                sum += out[j] * tanh(s)
            }
            return sum
        }
    }

    /// One level's networks, averaged.
    struct Model: Sendable {
        /// The features' mean and spread in training, and the least and most seen there.
        var mean: [Float], scale: [Float], low: [Float], high: [Float]
        /// The networks' output is (log girth − centre) ÷ spread.
        var centre: Float, spread: Float
        /// Twice the RMSE on held-out simulated people (`TwoPoseScan.girths` says why).
        var sdCm: Float
        var networks: [Network]

        /// How far past the training range a feature may lie, as a share of that range.
        static let slack: Float = 0.25

        /// Girth and its standard deviation, cm; nil for features unlike any it learned from.
        func predict(_ features: [Double]) -> (cm: Double, sd: Double)? {
            guard features.count == mean.count else { return nil }
            var z = [Float](repeating: 0, count: mean.count)
            for i in mean.indices {
                let x = Float(features[i]), room = Self.slack * (high[i] - low[i])
                guard x.isFinite, x >= low[i] - room, x <= high[i] + room else { return nil }
                z[i] = (x - mean[i]) / scale[i]
            }
            let logs = networks.map { Double($0(z) * spread + centre) }
            let average = logs.reduce(0, +) / Double(logs.count), cm = exp(average)
            guard cm.isFinite, cm > 40, cm < 250 else { return nil }
            // How far the networks are from each other, as widened as the error.
            let apart = (logs.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(logs.count)).squareRoot() * cm
            return (cm, (Double(sdCm) * Double(sdCm) + 4 * apart * apart).squareRoot())
        }
    }

    static let trained: [BodyLevel: Model] = {
        guard let url = Bundle.module.url(forResource: "TwoViewGirths", withExtension: "bin"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return models(data) ?? [:]
    }()

    /// Whether the trained weights are bundled and readable.
    public static var isTrained: Bool { trained.count == LearnedGirthModel.levels.count }

    /// Little-endian: "TWOV"; UInt32 version 1, inputs, hidden units, networks, levels; then
    /// Float32s per level: sdCm, centre, spread, mean, scale, low, high, and per network its
    /// weights, bias, out and offset.
    static func models(_ data: Data) -> [BodyLevel: Model]? {
        let words = data.count / 4
        guard data.count % 4 == 0, words > 6, data.prefix(4) == Data("TWOV".utf8) else { return nil }
        let raw = data.withUnsafeBytes { bytes in
            (0..<words).map { UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 4 * $0, as: UInt32.self)) }
        }
        let n = Int(raw[2]), hidden = Int(raw[3]), networks = Int(raw[4]), levels = LearnedGirthModel.levels
        guard raw[1] == 1, n == passingFeatureCount, (1...1024).contains(hidden), (1...64).contains(networks), Int(raw[5]) == levels.count,
              words == 6 + levels.count * (3 + 4 * n + networks * (hidden * n + 2 * hidden + 1)) else { return nil }
        var at = 6
        func take(_ count: Int) -> [Float] {
            defer { at += count }
            return raw[at..<(at + count)].map { Float(bitPattern: $0) }
        }
        var out: [BodyLevel: Model] = [:]
        for level in levels {
            let head = take(3), mean = take(n), scale = take(n), low = take(n), high = take(n)
            var nets: [Network] = []
            for _ in 0..<networks {
                let weights = take(hidden * n), bias = take(hidden), last = take(hidden), offset = take(1)
                nets.append(Network(weights: weights, bias: bias, out: last, offset: offset[0]))
            }
            out[level] = Model(mean: mean, scale: scale, low: low, high: high, centre: head[1], spread: head[2], sdCm: head[0], networks: nets)
        }
        return out
    }

    /// All three girths, or none when anything is missing or outside what the model learned.
    static func girths(_ c: TwoViewCapture, heightCm: Double, weightKg: Double, sex: BodySex) -> [BodyLevel: MeasuredValue] {
        let features = features(c, heightCm: heightCm, weightKg: weightKg, sex: sex)
        var out: [BodyLevel: MeasuredValue] = [:]
        for level in LearnedGirthModel.levels {
            guard let f = features[level], let model = trained[level], let girth = model.predict(f) else { return [:] }
            out[level] = MeasuredValue(cm: girth.cm, uncertaintyCm: girth.sd, source: .scan)
        }
        return out
    }
}
