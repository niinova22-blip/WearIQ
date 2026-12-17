import Foundation
import Observation
import ProductMeasurementParser
import ScanQuota
import WearIQCore

/// A garment being prepared for analysis: product info from a link/barcode plus a size
/// chart from structured data, OCR or manual entry. Anything the engine needs that we
/// couldn't read is surfaced as an `Issue` for the user to fill in.
@Observable
final class GarmentDraft {
    var info: ProductInfo
    var category: GarmentCategory?
    var fitStyle: FitStyle
    /// Trousers and shorts: how the legs are cut, as the name says or the user picks.
    var legCut: LegCut?
    var stretch: FabricStretch
    var thickness: FabricThickness = .thin
    var chartKind: SizeChartKind?
    var sizes: [SizeEntry] = []
    private(set) var chartWarnings: [ParsedSizeChart.Warning] = []
    /// Where the size chart came from, shown with the result.
    enum ChartSource: Equatable {
        case store      // the product page or its chart image
        case photo      // a screenshot the user picked
        case standard   // typical measurements for the size labels
    }
    private(set) var chartSource: ChartSource?
    /// The store's chart was set aside: narrower than the bodies its sizes are for.
    private(set) var storeChartSetAside = false
    /// The size the user already has (e.g. from the garment's tag); the result opens on it.
    var preferredLabel: String?

    /// All tables read from a chart image (e.g. slim / regular / oversize).
    private(set) var chartSections: [SizeChartSection] = []
    private(set) var selectedSection: Int?

    init(info: ProductInfo = ProductInfo()) {
        self.info = info
        category = info.category
        fitStyle = info.fitStyle ?? .regular
        legCut = info.legCut
        stretch = info.stretch ?? .none
    }

    enum Issue: Equatable {
        case missingCategory
        case missingChartKind
        case noSizes
        /// No size has the measurement the engine can't do without (chest for tops, waist for pants).
        case missingCriticalMeasurement(GarmentDimension)
    }

    var issues: [Issue] {
        var result: [Issue] = []
        if category == nil { result.append(.missingCategory) }
        if chartKind == nil { result.append(.missingChartKind) }
        if sizes.isEmpty {
            result.append(.noSizes)
        } else if let category {
            let critical = Self.criticalDimension(for: category)
            if !sizes.contains(where: { $0.values[critical] != nil }) {
                result.append(.missingCriticalMeasurement(critical))
            }
        }
        return result
    }

    static func criticalDimension(for category: GarmentCategory) -> GarmentDimension {
        category.isBottom ? .waist : .chest
    }

    /// Dimensions worth asking for, in table order.
    static func dimensions(for category: GarmentCategory) -> [GarmentDimension] {
        switch category {
        case .pants: [.waist, .hip, .thigh, .inseam, .outseam, .frontRise, .legOpening]
        case .tshirt: [.chest, .shoulderWidth, .waist, .bodyLength]
        case .shirt, .jacket, .coat: [.chest, .shoulderWidth, .sleeveLength, .waist, .bodyLength]
        case .dress: [.chest, .waist, .hip, .shoulderWidth, .bodyLength]
        case .skirt: [.waist, .hip, .bodyLength]
        case .sweater: [.chest, .shoulderWidth, .sleeveLength, .bodyLength]
        case .shorts: [.waist, .hip, .thigh, .inseam, .frontRise, .legOpening]
        }
    }

    func apply(_ chart: ParsedSizeChart, property: SizeChartSection.StructuredProperty? = nil) {
        sizes = SizeOrder.sorted(chart.attributedSizes(property: property))
        chartWarnings = chart.warnings
        if let kind = chart.kind { chartKind = kind }
    }

    /// Keeps every table; applies the one matching the product's fit, or the first one
    /// (the user can switch, see `selectSection`).
    func apply(_ scan: SizeChartScan, source: ChartSource = .store) {
        chartSource = source
        chartSections = scan.sections
        guard let chosen = scan.chosen else { return selectSection(0) }
        if let index = chartSections.firstIndex(of: chosen) {
            selectSection(index)
        } else {
            // Conflict resolution can remove columns. Keep the resolved table
            // as the default instead of restoring a conflicting source value.
            chartSections.insert(chosen, at: 0)
            selectSection(0)
        }
    }

    func selectSection(_ index: Int) {
        guard chartSections.indices.contains(index) else { return }
        selectedSection = index
        let section = chartSections[index]
        apply(section.chart, property: section.structuredProperty)
        if let fit = section.fitStyle { fitStyle = fit }
    }

    /// The store's chart, unless it measures the garment narrower than any body its size
    /// labels are sold to (Zara's stretch dresses): then typical measurements for its sizes.
    func applyStoreChart(_ scan: SizeChartScan, fallbackAudience: GarmentAudience?) {
        apply(scan)
        let audience = info.audience ?? fallbackAudience
        guard let category, chartKind == .garment,
              StandardSizeCharts.implausiblyNarrow(ParsedSizeChart(sizes: sizes, kind: .garment, unit: .cm, warnings: []),
                                                   category: category, audience: audience) else { return }
        let labels = sizes.map(\.label)
        if info.availableSizes.count < 2 { info.availableSizes = labels }
        sizes = []
        chartSections = []
        selectedSection = nil
        chartKind = nil
        if fillStandardChart(fallbackAudience: fallbackAudience) { storeChartSetAside = true } else { apply(scan) }
    }

    /// No chart from the store: use typical body measurements for the store's size labels,
    /// so the user gets advice without typing a table. Returns false if the labels are unknown.
    @discardableResult
    func fillStandardChart(fallbackAudience: GarmentAudience?) -> Bool {
        // Without the store's size list, use the usual range so the user still gets
        // their standard size.
        // In the sizes the user's region sells this kind of garment in (Profile → Size
        // system): jeans in W/L, women's dresses 34–46 in Türkiye and Europe, 0–16 in the US.
        let audience = info.audience ?? fallbackAudience
        let labels = category.map { ProductSpec.standardLabels(info, category: $0, audience: audience,
                                                                region: SizeRegionSetting.current) } ?? []
        guard sizes.isEmpty || chartSource == .standard, category != nil,
              let chart = StandardSizeCharts.chart(for: labels, category: category,
                                                   audience: info.audience ?? fallbackAudience,
                                                   anchor: info.modelFit) else { return false }
        apply(chart)
        chartSource = .standard
        return true
    }

    func addSize(label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !sizes.contains(where: { $0.label == trimmed }) else { return }
        sizes.append(SizeEntry(label: trimmed, values: [:]))
    }

    func removeSize(at index: Int) {
        guard sizes.indices.contains(index) else { return }
        sizes.remove(at: index)
    }

    func setValue(_ cm: Double?, size index: Int, dimension: GarmentDimension) {
        guard sizes.indices.contains(index) else { return }
        if let cm, cm > 0 {
            if sizes[index].origins == nil { sizes[index].origins = [:] }
            sizes[index].origins?[dimension] = .entered
            sizes[index].values[dimension] = MeasuredValue(cm: cm, uncertaintyCm: 0.5, source: .manual)
        } else {
            sizes[index].origins?[dimension] = nil
            sizes[index].values[dimension] = nil
        }
    }

    var spec: GarmentSpec? {
        guard issues.isEmpty, let category, let chartKind else { return nil }
        return GarmentSpec(category: category, fitStyle: fitStyle, stretch: stretch,
                           thickness: thickness, chartKind: chartKind, sizes: sizes,
                           legCut: category == .pants || category == .shorts ? legCut : nil)
    }

    /// Identifies the product for quota purposes. Without a link or barcode, the size
    /// chart itself identifies it, so re-reading the same screenshot stays free.
    var productKey: String {
        if let key = info.productKey { return key }
        let chart = sizes.map { size in
            size.label + ":" + size.values.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key.rawValue)=\(Int($0.value.cm * 10))" }.joined(separator: ",")
        }.joined(separator: "|")
        return "chart:" + DailyScanQuotaManager.digest("\(category?.rawValue ?? "")|\(chart)")
    }
}
