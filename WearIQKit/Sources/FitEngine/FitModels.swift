import WearIQCore

public enum FitRegion: String, Codable, CaseIterable, Sendable {
    case shoulder, sleeve, chest, waist, bodyLength
    case hip, thigh, inseam, outseam
}

public enum FitVerdict: String, Codable, Sendable {
    case tight, slightlyTight, ideal, slightlyLoose, loose
    case short, long
    case insufficientData
}

/// Drives the colour coding: good = green, minor = yellow, major = red, unknown = grey.
public enum FitSeverity: String, Codable, Sendable {
    case good, minor, major, unknown
}

public struct RegionFit: Codable, Hashable, Sendable {
    public var region: FitRegion
    public var verdict: FitVerdict
    public var severity: FitSeverity
    /// How far outside the comfortable range the garment is, as an uncertainty band
    /// (e.g. 2...3 → "about 2–3 cm long"). Omitted if the direction is uncertain.
    public var estimatedOffsetCm: ClosedRange<Double>?
    /// Probability (0–1) that this region actually falls in the comfortable range,
    /// given body and garment measurement uncertainty.
    public var probabilityIdeal: Double?
    /// Probability (0–1) that this region is at most slightly off (not clearly tight or
    /// loose): wearable, not sent back. Nil in analyses saved before it was kept.
    public var probabilityWearable: Double?
    public var confidence: ConfidenceLevel
    /// What's missing when verdict == .insufficientData.
    public var missing: MissingData?
    /// Garment minus body for this region, cm (for a body chart, the size's body minus
    /// yours). Nil without data and in analyses saved before it was kept.
    public var easeCm: Double?
    /// Signed garment minus body, assuming independent normal measurement errors.
    /// Body size guides and older analyses have no physical garment interval.
    public var easeInterval95Cm: ClosedRange<Double>?
    /// Chances of being below and above the desired range, respectively.
    /// As with probabilityIdeal, these describe the model, not observed returns.
    public var probabilityBelowRange: Double?
    public var probabilityAboveRange: Double?
    /// Outside the cut's own range but within what an everyday fit has there: a relaxed
    /// tee in a size with a regular tee's room is closer than its cut, not tight; a slim
    /// shirt with a regular one's room is roomier than its cut, not loose. The verdict is
    /// then a slight one.
    public var byCutOnly: Bool?

    public enum MissingData: String, Codable, Sendable {
        case bodyMeasurement, garmentMeasurement
    }

    public init(region: FitRegion, verdict: FitVerdict, severity: FitSeverity, estimatedOffsetCm: ClosedRange<Double>?,
                probabilityIdeal: Double?, confidence: ConfidenceLevel, missing: MissingData?) {
        self.region = region
        self.verdict = verdict
        self.severity = severity
        self.estimatedOffsetCm = estimatedOffsetCm
        self.probabilityIdeal = probabilityIdeal
        self.confidence = confidence
        self.missing = missing
    }
}

public struct SizeFit: Codable, Hashable, Sendable {
    public var label: String
    public var regions: [RegionFit]
    /// Lower is better. Expected penalty integrated over measurement uncertainty,
    /// with neutral costs for optional measurements absent in some sizes.
    public var penalty: Double
    public var hasCriticalData: Bool
    /// Older analyses only stored the penalty.
    var criticalMismatch: Bool?
    var fitsCriticalRegions: Bool { hasCriticalData && criticalMismatch != true }

    public init(label: String, regions: [RegionFit], penalty: Double, hasCriticalData: Bool) {
        self.label = label
        self.regions = regions
        self.penalty = penalty
        self.hasCriticalData = hasCriticalData
    }

    public func region(_ r: FitRegion) -> RegionFit? { regions.first { $0.region == r } }
}

public enum SizeRecommendation: Codable, Hashable, Sendable {
    case size(label: String, confidence: ConfidenceLevel)
    /// Two neighbouring sizes score too close to call.
    case between(smaller: String, larger: String)
    case insufficientData(missing: [FitRegion])
}

public struct FitAnalysis: Codable, Hashable, Sendable {
    public var recommendation: SizeRecommendation
    /// In size chart order.
    public var sizes: [SizeFit]
    /// No size fits where it matters (this region: the chest of a top, the waist of
    /// trousers): the body is beyond the chart's ends. The recommendation is then only
    /// the nearest size, and the app says so. Nil when a size fits (and in analyses
    /// saved before it was kept).
    public var noSizeFits: FitRegion?
    /// Advice from a body known only from height and weight (or with its deciding
    /// measurement estimated): never sure, and the app suggests a scan.
    public var fromEstimates: Bool?

    public init(recommendation: SizeRecommendation, sizes: [SizeFit]) {
        self.recommendation = recommendation
        self.sizes = sizes
    }

    /// Sizes ordered from best to worst; the alternatives list on the result screen.
    public var ranked: [SizeFit] {
        sizes.filter(\.hasCriticalData).sorted {
            if $0.fitsCriticalRegions != $1.fitsCriticalRegions { return $0.fitsCriticalRegions }
            return $0.penalty < $1.penalty
        }
    }

    public var recommendedSize: SizeFit? {
        guard case let .size(label, _) = recommendation else { return nil }
        return sizes.first { $0.label == label }
    }
}
