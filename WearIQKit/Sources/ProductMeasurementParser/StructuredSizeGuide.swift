import Foundation
import WearIQCore

/// Schema.org uses separate properties and vocabularies for a finished product and
/// its intended wearer. Only read values attached to a specific size of this product.
struct StructuredSizeGuide {
    private struct Table {
        var labels: [String] = []
        var rows: [String: [GarmentDimension: MeasuredValue]] = [:]
        var conflicts = Set<GarmentDimension>()

        mutating func insert(_ value: MeasuredValue, dimension: GarmentDimension, label: String) {
            // Reject a unit mistake or an ambiguously flat width. The app's adult
            // charts use full centimetre girths and never infer a scale from JSON.
            guard value.cm >= 15, !dimension.isGirth || value.cm >= 40 else { return }
            let key = label.uppercased()
            if rows[key] == nil { labels.append(label) }
            if let previous = rows[key]?[dimension] {
                if SizeChartParser.differs(previous, value) { conflicts.insert(dimension) }
                return
            }
            rows[key, default: [:]][dimension] = value
        }

        func section(kind: SizeChartKind) -> SizeChartSection? {
            let sizes = labels.map { SizeEntry(label: $0, values: rows[$0.uppercased()] ?? [:]) }
            let chart = ParsedSizeChart(sizes: sizes, kind: kind)
                .suspending(conflicts).plausibilityChecked(inferHalfGirths: false)
            guard !chart.sizes.isEmpty else { return nil }
            var section = SizeChartSection(title: nil, fitStyle: nil, chart: chart)
            section.structuredProperty = kind == .garment ? .hasMeasurement : .suggestedMeasurement
            return section
        }
    }

    private var garment = Table()
    private var body = Table()

    var sections: [SizeChartSection] {
        [garment.section(kind: .garment), body.section(kind: .body)].compactMap { $0 }
    }

    mutating func read(_ object: [String: Any], for label: String) {
        for key in ["hasMeasurement", "suggestedMeasurement"] {
            guard let raw = object[key] else { continue }
            for case let item as [String: Any] in (raw as? [Any]) ?? [raw] {
                let reference = item["valueReference"]
                guard let name = reference as? String ?? (reference as? [String: Any])?["@id"] as? String,
                      let value = Self.measurement(item) else { continue }
                let type = name.replacingOccurrences(of: #"^https?://schema\.org/"#, with: "", options: .regularExpression)
                if key == "hasMeasurement", let dimension = Self.productTypes[type] {
                    garment.insert(value, dimension: dimension, label: label)
                } else if key == "suggestedMeasurement", let dimension = Self.bodyTypes[type] {
                    body.insert(value, dimension: dimension, label: label)
                }
            }
        }
    }

    private static let productTypes: [String: GarmentDimension] = [
        "WearableMeasurementChestOrBust": .chest, "WearableMeasurementHips": .hip,
        "WearableMeasurementInseam": .inseam, "WearableMeasurementLength": .bodyLength,
        "WearableMeasurementOutsideLeg": .outseam, "WearableMeasurementSleeve": .sleeveLength,
        "WearableMeasurementWaist": .waist,
    ]
    private static let bodyTypes: [String: GarmentDimension] = [
        "BodyMeasurementBust": .chest, "BodyMeasurementChest": .chest,
        "BodyMeasurementHips": .hip, "BodyMeasurementInsideLeg": .inseam,
        "BodyMeasurementWaist": .waist,
    ]

    private static func measurement(_ item: [String: Any]) -> MeasuredValue? {
        let units = ["unitCode", "unitText"].compactMap { item[$0] as? String }
        let scale: [String: Double] = ["CMT": 1, "CM": 1, "INH": 2.54, "IN": 2.54,
                                       "INCH": 2.54, "INCHES": 2.54, "MMT": 0.1, "MM": 0.1]
        guard let unit = units.first, let factor = scale[unit.uppercased()],
              units.allSatisfy({ scale[$0.uppercased()] == factor }) else { return nil }
        func cm(_ key: String) -> Double? {
            guard let raw = item[key] else { return nil }
            let text = String(describing: raw).replacingOccurrences(of: ",", with: ".")
            guard let number = Double(text), (1...250).contains(number * factor) else { return nil }
            return number * factor
        }
        // Follow the chart reader's rounding allowance with a 0.5 cm floor.
        let allowance = max(0.5, factor / 2)
        if item["value"] != nil {
            guard item["minValue"] == nil, item["maxValue"] == nil, let value = cm("value") else { return nil }
            return MeasuredValue(cm: value, uncertaintyCm: allowance, source: .manual)
        }
        guard let low = cm("minValue"), let high = cm("maxValue"), low <= high else { return nil }
        return MeasuredValue(cm: (low + high) / 2, uncertaintyCm: max(allowance, (high - low) / 2), source: .manual)
    }
}
