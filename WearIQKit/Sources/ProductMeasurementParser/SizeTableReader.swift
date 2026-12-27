import Foundation
import WearIQCore

/// One table of a size chart image. Stores often put several in one image, one per fit
/// ("Slim Fit", "Regular Fit", "Oversize"), each titled in its top-left cell.
public struct SizeChartSection: Equatable, Sendable {
    public enum StructuredProperty: String, Sendable {
        case hasMeasurement, suggestedMeasurement
    }
    /// The retailer's original JSON-LD property for all values in this section.
    public var structuredProperty: StructuredProperty?
    public var title: String?
    /// Fit named in the title, if recognisable.
    public var fitStyle: FitStyle?
    public var chart: ParsedSizeChart

    public init(title: String?, fitStyle: FitStyle?, chart: ParsedSizeChart) {
        self.title = title
        self.fitStyle = fitStyle
        self.chart = chart
    }
}

/// Reads size tables laid out with sizes in rows and measurements in columns:
///
///     Slim Fit   Göğüs  Bel  Omuz Genişliği  Kol Boyu
///     S          50     45   43              65
///     M          52     48   45              67
///
/// It works on OCR boxes rather than text lines, matching each number to the header cell
/// above it by horizontal position, so multi-line headers ("Omuz / Genişliği") and
/// columns we don't use (collar, hem) don't shift values into the wrong column.
public enum SizeTableReader {
    public static func sections(from boxes: [TextBox]) -> [SizeChartSection] {
        let fullText = boxes.map(\.text).joined(separator: " ")
        var sections: [SizeChartSection] = []
        var header: [Column]?
        var title: String?
        var dataRows: [(label: String, cells: [TextBox])] = []
        // Rows seen since the last data row: the next table's header (possibly split
        // over several visual rows) plus titles and notes.
        var pending: [TextBox] = []

        func flush() {
            if let header, !dataRows.isEmpty,
               let chart = makeChart(header: header, rows: dataRows, fullText: fullText) {
                sections.append(SizeChartSection(title: title, fitStyle: title.flatMap(fitStyle), chart: chart))
            }
            dataRows = []
        }

        for row in groupRows(boxes) {
            guard let label = sizeLabel(row), row.dropFirst().contains(where: { SizeChartParser.value($0.text) != nil }) else {
                pending += row
                continue
            }
            if !pending.isEmpty {
                let cols = columns(pending)
                // "Beden | Bel" is a table of its own with one column; "Beden | Ayak" is one
                // too, though nothing in it is read: neither belongs under the header above.
                let sizeHeaded = hasSizeHeading(pending)
                if cols.contains(where: { $0.dimension != nil }), cols.count >= 2 || sizeHeaded {
                    flush()
                    header = cols
                    title = titleText(pending, columns: cols)
                } else if sizeHeaded {
                    flush()
                    header = nil
                }
                pending = []
            }
            if header != nil { dataRows.append((label, Array(row.dropFirst()))) }
        }
        flush()
        return sections
    }

    /// The leftmost text level with the header cells, e.g. "Slim Fit (Dar kesim)".
    static func titleText(_ boxes: [TextBox], columns: [Column]) -> String? {
        let headerBoxes = columns.flatMap(\.boxes)
        guard let top = headerBoxes.map({ $0.midY - $0.height }).min(),
              let bottom = headerBoxes.map({ $0.midY + $0.height }).max(),
              let firstColumn = columns.map({ $0.centerX }).min() else { return nil }
        let candidates = boxes.filter { box in
            !headerBoxes.contains(box) && box.midY >= top && box.midY <= bottom && box.minX + box.width / 2 < firstColumn
        }.sorted { $0.minX < $1.minX }
        return candidates.isEmpty ? nil : candidates.map(\.text).joined(separator: " ")
    }

    /// Picks the table for the product's fit, or the only one.
    public static func best(_ sections: [SizeChartSection], fit: FitStyle?) -> SizeChartSection? {
        if let fit, let match = sections.first(where: { $0.fitStyle == fit }) { return match }
        return sections.count == 1 ? sections[0] : nil
    }

    /// The tables that can be this garment's: one named for, or measuring, the other half
    /// of the body is not, even when it is the only one on the page.
    public static func suitable(_ sections: [SizeChartSection], category: GarmentCategory?) -> [SizeChartSection] {
        guard let category else { return sections }
        return sections.filter { section in
            if let title = section.title, let named = GarmentClassifier.category(namedIn: title),
               named.isBottom != category.isBottom { return false }
            let dims = Set(section.chart.sizes.flatMap { $0.values.keys })
            let legs: Set<GarmentDimension> = [.inseam, .outseam, .thigh, .legOpening, .frontRise]
            guard category.isBottom else {
                return dims.contains(.chest) || dims.isDisjoint(with: legs.union([.waist, .hip]))
            }
            // Chest and waist alone is a general body chart; with a top's lengths it is a top's.
            guard dims.contains(.chest), dims.isDisjoint(with: legs.union([.hip])) else { return true }
            return dims.contains(.waist) && dims.isDisjoint(with: [.bodyLength, .sleeveLength, .shoulderWidth])
        }
    }

    /// Picks the table for this garment when a page or image has several: a store's size
    /// guide often holds tables for tops and trousers, men and women, side by side. A
    /// table for the wrong kind of garment (chest rows for jeans, W/L labels for a shirt)
    /// or the other sex is out; then the product's fit decides, then page order.
    public static func best(_ sections: [SizeChartSection], fit: FitStyle?, category: GarmentCategory?,
                            audience: GarmentAudience?) -> SizeChartSection? {
        guard let category else { return best(sections, fit: fit) }
        let sections = suitable(sections, category: category)
        guard sections.count > 1 else { return best(sections, fit: fit) }
        func score(_ s: SizeChartSection) -> Int {
            var points = 0
            let dims = Set(s.chart.sizes.flatMap { $0.values.keys })
            let labels = s.chart.sizes.map(\.label)
            if category.isBottom {
                if dims.contains(.waist) || dims.contains(.inseam) { points += 2 }
                if dims.contains(.chest) && !dims.contains(.inseam) { points -= 3 }
                if labels.contains(where: { SizeLabel.waistLength($0) != nil }) { points += 1 }
            } else {
                if dims.contains(.chest) { points += 2 }
                if dims.contains(.inseam) || labels.contains(where: { SizeLabel.waistLength($0) != nil }) { points -= 3 }
            }
            if let title = s.title {
                let said = GarmentClassifier.audience(from: title)
                if let said, let audience { points += said == audience ? 2 : -4 }
                if let kind = GarmentClassifier.category(namedIn: title) {
                    points += kind == category ? 2 : (kind.isBottom == category.isBottom ? 1 : -3)
                }
            }
            if let fit, s.fitStyle == fit { points += 1 }
            return points
        }
        let scored = sections.enumerated().map { (offset: $0.offset, section: $0.element, score: score($0.element)) }
        guard let high = scored.map(\.score).max(), high > 0 else { return best(sections, fit: fit) }
        let tied = scored.filter { $0.score == high }
        // A declared body table and a finished-garment table can legitimately differ.
        // Prefer broader coverage of the critical dimension, then garment measurements.
        let critical: GarmentDimension = category.isBottom ? .waist : .chest
        func declared(_ chart: ParsedSizeChart) -> Bool {
            guard let kind = chart.kind else { return false }
            return !chart.warnings.contains(.chartKindGuessed(kind))
        }
        let separateBases = tied.allSatisfy { declared($0.section.chart) }
            && Set(tied.compactMap { $0.section.chart.kind }).count > 1
        func rank(_ chart: ParsedSizeChart) -> Int {
            guard separateBases else { return 0 }
            let count = chart.sizes.filter { $0.values[critical] != nil }.count
            return 2 * count + (chart.kind == .garment ? 1 : 0)
        }
        guard let top = tied.max(by: { rank($0.section.chart) < rank($1.section.chart) }) else { return nil }
        // Tables that score as well as the chosen one are as likely to be this product's
        // (an LC Waikiki trouser page with two tables, neither named for its fit): where
        // they give the same size other numbers, those numbers are suspended, not picked
        // by page order. What they agree on (often the inseam) stands.
        let rivals = tied.filter {
            $0.offset != top.offset && (!separateBases || $0.section.chart.kind == top.section.chart.kind)
        }.map(\.section)
        let suspended = conflicts(top.section.chart, with: rivals.map(\.chart))
        guard !suspended.isEmpty else { return top.section }
        var section = top.section
        section.chart = section.chart.suspending(suspended)
        return section
    }

    /// Measurements the rival charts give other values for, in a size they share.
    static func conflicts(_ chart: ParsedSizeChart, with rivals: [ParsedSizeChart]) -> Set<GarmentDimension> {
        var found = Set<GarmentDimension>()
        for rival in rivals {
            for size in chart.sizes {
                guard let other = rival.sizes.first(where: { $0.label.uppercased() == size.label.uppercased() }) else { continue }
                for (d, v) in size.values {
                    if let w = other.values[d], SizeChartParser.differs(v, w) { found.insert(d) }
                }
            }
        }
        return found
    }

    // MARK: - Rows and columns

    struct Column: Equatable {
        var centerX: Double
        var dimension: GarmentDimension?
        var boxes: [TextBox]
    }

    static func groupRows(_ boxes: [TextBox]) -> [[TextBox]] {
        let sorted = boxes.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }.sorted { $0.midY < $1.midY }
        var rows: [[TextBox]] = []
        for box in sorted {
            if let last = rows.last {
                let center = last.map(\.midY).reduce(0, +) / Double(last.count)
                let h = max(last.map(\.height).max() ?? 0, box.height)
                if abs(box.midY - center) < 0.5 * h {
                    rows[rows.count - 1].append(box)
                    continue
                }
            }
            rows.append([box])
        }
        return rows.map { $0.sorted { $0.minX < $1.minX } }
    }

    /// Words that head columns we read, plus columns we deliberately skip; both count
    /// as columns so that values stay aligned.
    private static let skippedColumns = ["etek", "yaka", "collar", "neck", "hem", "bilek", "kapanis",
                                         "kol genis", "sirt genis", "sleeve width", "back width", "pazu"]

    static func columns(_ boxes: [TextBox]) -> [Column] {
        var cols: [Column] = []
        for box in boxes.sorted(by: { $0.minX < $1.minX }) {
            let folded = SizeChartParser.fold(box.text)
            let dim = SizeChartParser.dimension(for: folded)
            let skipped = skippedColumns.contains(where: folded.contains)
            let center = box.minX + box.width / 2
            // Continuation line of a header cell ("Genişliği" under "Omuz").
            if dim == nil, !skipped, let idx = cols.firstIndex(where: { abs($0.centerX - center) < max(box.width, 0.03) }) {
                cols[idx].boxes.append(box)
                continue
            }
            guard dim != nil || skipped else { continue }
            if let idx = cols.firstIndex(where: { abs($0.centerX - center) < max(box.width, 0.03) }) {
                if cols[idx].dimension == nil { cols[idx].dimension = dim }
                cols[idx].boxes.append(box)
            } else {
                cols.append(Column(centerX: center, dimension: dim, boxes: [box]))
            }
        }
        return cols.sorted { $0.centerX < $1.centerX }
    }

    static func sizeLabel(_ row: [TextBox]) -> String? {
        guard let first = row.first else { return nil }
        let t = (first.text.components(separatedBy: " (").first ?? first.text).trimmingCharacters(in: .whitespaces).uppercased()
        if SizeChartParser.letterSizes.contains(t) { return t }
        // Numeric sizes (EU 34–60, waist 26–44) followed by measurements.
        if let n = Int(t), (24...64).contains(n), row.count >= 2 { return t }
        return nil
    }

    /// A "Beden"/"Size" cell with other cells level with it: the head of a table.
    static func hasSizeHeading(_ boxes: [TextBox]) -> Bool {
        let words: Set<String> = ["beden", "size", "numara", "eu", "beden/size", "size/beden"]
        return boxes.contains { box in
            let text = SizeChartParser.fold(box.text)
                .replacingOccurrences(of: #"\(.*?\)"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            return words.contains(text) && boxes.contains { $0 != box && abs($0.midY - box.midY) < 0.5 * box.height }
        }
    }

    static func fitStyle(_ title: String) -> FitStyle? {
        let t = SizeChartParser.fold(title)
        if t.contains("oversize") || t.contains("genis") { return .oversized }
        if t.contains("relax") || t.contains("bol") || t.contains("loose") { return .relaxed }
        if t.contains("slim") || t.contains("dar") || t.contains("skinny") { return .slim }
        if t.contains("regular") || t.contains("klasik") || t.contains("rlasik") || t.contains("normal") { return .regular }
        return nil
    }

    // MARK: - Values

    static func makeChart(header: [Column], rows: [(label: String, cells: [TextBox])], fullText: String) -> ParsedSizeChart? {
        var warnings: [ParsedSizeChart.Warning] = []
        var sizes: [SizeEntry] = []
        var conflicting = Set<GarmentDimension>()
        typealias Cell = (dimension: GarmentDimension, mid: Double, halfRange: Double, unit: ParsedSizeChart.Unit?, halved: Bool)
        let read: [(label: String, cells: [Cell])] = rows.map { row in
            (row.label, row.cells.compactMap { cell -> Cell? in
                guard let v = SizeChartParser.value(cell.text) else { return nil }
                let center = cell.minX + cell.width / 2
                guard let col = header.min(by: { abs($0.centerX - center) < abs($1.centerX - center) }),
                      let dim = col.dimension else { return nil }
                // The cell's own mark, else its column's heading ("Bel (inç)").
                let heading = col.boxes.map(\.text).joined(separator: " ")
                let unit = SizeChartParser.unit(of: cell.text) ?? SizeChartParser.unit(of: heading)
                let halved = SizeChartParser.containsAny(SizeChartParser.fold(heading), ["1/2", "½", "yarim", "half"])
                return (dim, v.mid, v.halfRange, unit, halved)
            })
        }
        let tableUnit = SizeChartParser.unit(ofTable: fullText, unmarked: read.flatMap(\.cells)
            .filter { $0.unit == nil }.map { ($0.dimension, $0.mid, $0.halved) })
        var inch = false
        for row in read {
            var values: [GarmentDimension: MeasuredValue] = [:]
            for cell in row.cells {
                guard let unit = cell.unit ?? tableUnit else {
                    conflicting.insert(cell.dimension)
                    continue
                }
                if unit == .inch { inch = true }
                let factor = unit == .inch ? 2.54 : 1
                let value = MeasuredValue(cm: cell.mid * factor, uncertaintyCm: max(cell.halfRange, 0.5) * factor,
                                          source: .manual)
                // Two columns of one name ("Bel" twice, one for the body, one for the
                // garment) with different numbers: neither is taken.
                if let earlier = values[cell.dimension], SizeChartParser.differs(earlier, value) {
                    conflicting.insert(cell.dimension)
                }
                values[cell.dimension] = value
            }
            // Kept even when empty here: `suspending` must record what was held back.
            if !row.cells.isEmpty { sizes.append(SizeEntry(label: row.label, values: values)) }
        }
        guard !sizes.isEmpty else { return nil }
        let named = SizeChartParser.units(in: fullText)
        if !named.cm && !named.inch { warnings.append(.unitAssumedCentimetres) }

        let kind = SizeChartParser.chartKind(SizeChartParser.fold(fullText))
        if kind == nil { warnings.append(.chartKindUnknown) }
        return ParsedSizeChart(sizes: sizes, kind: kind, unit: inch ? .inch : .cm, warnings: warnings)
            .suspending(conflicting).plausibilityChecked()
    }
}
