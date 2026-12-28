import Foundation
import WearIQCore

/// Result of reading a size chart from OCR text. Anything uncertain is surfaced in
/// `warnings` so the UI can ask the user to confirm instead of guessing silently.
public struct ParsedSizeChart: Equatable, Sendable {
    public var sizes: [SizeEntry]
    /// `nil` when the text doesn't say whether these are body or garment measurements.
    public var kind: SizeChartKind?
    public var unit: Unit
    public var warnings: [Warning]

    public init(sizes: [SizeEntry], kind: SizeChartKind?, unit: Unit = .cm, warnings: [Warning] = []) {
        self.sizes = sizes; self.kind = kind; self.unit = unit; self.warnings = warnings
    }

    public enum Unit: String, Equatable, Sendable { case cm, inch }

    public enum Warning: Equatable, Sendable {
        case unitAssumedCentimetres
        case chartKindUnknown
        case halfMeasurementsDoubled(GarmentDimension)
        case rowValueCountMismatch(label: String)
        case unrecognisedRow(String)
        /// A column whose values can't be that measurement (e.g. shoulder seam length
        /// labelled "Omuz") was dropped.
        case implausibleColumnDropped(GarmentDimension)
        /// The store had no chart; typical measurements for the size labels were used.
        case standardChartUsed
        /// The standard chart was aligned to the model, who wears this size.
        case anchoredToModel(size: String)
        /// The chart didn't say whether it lists body or garment measurements; decided
        /// from which measurements it has.
        case chartKindGuessed(SizeChartKind)
        /// The page gives two different values for this measurement of the same size
        /// (two tables neither of which is surely this product's, or two columns of the
        /// same name). Left out rather than guessed; the rest of the chart stands.
        case conflictingValuesSuspended(GarmentDimension)
    }

    /// What the numbers for `dimension` measure: the body, the garment round, or the
    /// garment laid flat (halved, and doubled here). Nil when the chart doesn't say.
    /// Leg openings and rises are always the garment's: a body has neither.
    public func basis(for dimension: GarmentDimension) -> MeasurementBasis? {
        if warnings.contains(.halfMeasurementsDoubled(dimension)) { return .flatLay }
        if dimension == .legOpening || dimension == .frontRise { return .garment }
        switch kind {
        case .body: return .body
        case .garment: return .garment
        case nil: return nil
        }
    }
}

extension ParsedSizeChart {
    /// Stamp the final, filtered cells before the parser's warnings are discarded.
    public func attributedSizes(property: SizeChartSection.StructuredProperty? = nil) -> [SizeEntry] {
        sizes.map { size in
            var row = size
            var origins: [GarmentDimension: SizeEntry.Origin] = [:]
            for dimension in size.values.keys {
                if warnings.contains(.standardChartUsed) {
                    origins[dimension] = .statistical
                } else if basis(for: dimension) == .flatLay {
                    origins[dimension] = .flatWidth
                } else {
                    origins[dimension] = switch property {
                    case .hasMeasurement: .declaredGarment
                    case .suggestedMeasurement: .suggestedBody
                    case nil: .chart
                    }
                }
            }
            row.origins = origins
            return row
        }
    }

    /// The chart without `dimensions`, each marked as suspended: told two ways, so not
    /// told. Sizes left with nothing are dropped by the plausibility check.
    public func suspending(_ dimensions: Set<GarmentDimension>) -> ParsedSizeChart {
        guard !dimensions.isEmpty else { return self }
        var chart = self
        for i in chart.sizes.indices {
            for d in dimensions { chart.sizes[i].values[d] = nil }
        }
        for d in dimensions.sorted(by: { $0.rawValue < $1.rawValue }) where !chart.warnings.contains(.conflictingValuesSuspended(d)) {
            chart.warnings.append(.conflictingValuesSuspended(d))
        }
        return chart
    }

    /// The chart with the kind that text around it states ("Ürün ölçüleri", "Body
    /// measurements"), when the chart itself didn't say: a title above a table that
    /// was read without it.
    public func kind(statedIn text: String) -> ParsedSizeChart {
        guard let stated = SizeChartParser.chartKind(SizeChartParser.fold(text)) else { return self }
        var chart = self
        let guessed = chart.warnings.contains { if case .chartKindGuessed = $0 { true } else { false } }
        guard chart.kind == nil || guessed else { return self }
        chart.kind = stated
        chart.warnings.removeAll { w in
            if case .chartKindGuessed = w { return true }
            return w == .chartKindUnknown
        }
        return chart
    }

    /// Store charts follow different conventions; this normalises the common ones.
    /// - Flat-lay charts give half girths: a 52 cm "chest" can only be half of a garment,
    ///   unless the source explicitly identifies the body or already reports full girths.
    /// - Widths that no adult garment has are a different measurement under the same name.
    public func plausibilityChecked(inferHalfGirths: Bool = true) -> ParsedSizeChart {
        var chart = self
        let limits: [(GarmentDimension, Double)] = [(.chest, 70), (.waist, 55), (.hip, 65), (.thigh, 40)]
        let isHalf = inferHalfGirths && chart.kind != .body && limits.contains { dim, limit in
            guard !chart.warnings.contains(.halfMeasurementsDoubled(dim)) else { return false }
            return chart.sizes.compactMap { $0.values[dim]?.cm }.max().map { $0 < limit } ?? false
        }
        if isHalf {
            for (dim, _) in limits where chart.sizes.contains(where: { $0.values[dim] != nil }) {
                guard !chart.warnings.contains(.halfMeasurementsDoubled(dim)) else { continue }
                for i in chart.sizes.indices {
                    if let v = chart.sizes[i].values[dim] {
                        chart.sizes[i].values[dim] = MeasuredValue(cm: v.cm * 2, uncertaintyCm: v.uncertaintyCm * 2, source: v.source)
                    }
                }
                chart.warnings.append(.halfMeasurementsDoubled(dim))
            }
        }
        // A leg opening is a garment's width round the hem: a skinny jean's is 28–32 cm
        // round, a wide leg's 50–60; a chart whose widest is under 26 gives it flat.
        if let widest = chart.sizes.compactMap({ $0.values[.legOpening]?.cm }).max(), widest < 26,
           !chart.warnings.contains(.halfMeasurementsDoubled(.legOpening)) {
            for i in chart.sizes.indices {
                if let v = chart.sizes[i].values[.legOpening] {
                    chart.sizes[i].values[.legOpening] = MeasuredValue(cm: v.cm * 2, uncertaintyCm: v.uncertaintyCm * 2, source: v.source)
                }
            }
            chart.warnings.append(.halfMeasurementsDoubled(.legOpening))
        }
        if chart.kind == nil, chart.warnings.contains(where: {
            if case .halfMeasurementsDoubled = $0 { return true }
            return false
        }) {
            chart.kind = .garment
            chart.warnings.removeAll { $0 == .chartKindUnknown }
        }
        let minimum: [GarmentDimension: Double] = [.shoulderWidth: 25, .sleeveLength: 15, .bodyLength: 30, .inseam: 30, .outseam: 50,
                                                    .legOpening: 18, .frontRise: 15]
        for (dim, min) in minimum {
            let vals = chart.sizes.compactMap { $0.values[dim]?.cm }
            guard let maxVal = vals.max(), maxVal < min else { continue }
            for i in chart.sizes.indices { chart.sizes[i].values[dim] = nil }
            chart.warnings.append(.implausibleColumnDropped(dim))
        }
        // Values no garment has are something else (a person's height, weight, a price).
        let maximum: [GarmentDimension: Double] = [.chest: 180, .waist: 180, .hip: 190, .thigh: 100,
                                                    .shoulderWidth: 70, .sleeveLength: 100, .bodyLength: 120,
                                                    .inseam: 110, .outseam: 135, .legOpening: 90, .frontRise: 45]
        for (dim, max) in maximum {
            guard let maxVal = chart.sizes.compactMap({ $0.values[dim]?.cm }).max(), maxVal > max else { continue }
            for i in chart.sizes.indices { chart.sizes[i].values[dim] = nil }
            chart.warnings.append(.implausibleColumnDropped(dim))
        }
        // A size label appears once in a real chart.
        var seen = Set<String>()
        chart.sizes = chart.sizes.filter { seen.insert($0.label.uppercased()).inserted }
        chart.sizes.removeAll { $0.values.isEmpty }
        // Garment lengths (sleeve, garment length, shoulder seam to seam) only appear in
        // charts that measure the garment; charts with girths only describe bodies.
        if chart.kind == nil, !chart.sizes.isEmpty {
            let lengths: [GarmentDimension] = [.sleeveLength, .bodyLength, .shoulderWidth]
            // Girths given as ranges ("Göğüs 88-92") are the bodies a size is for: a
            // garment has one width. Tommy's body chart also lists "Kol 84-85" (the arm).
            let girths = chart.sizes.flatMap { s in [GarmentDimension.chest, .waist, .hip].compactMap { s.values[$0] } }
            let ranged = girths.count >= 4 && girths.filter { $0.uncertaintyCm >= 1 }.count * 2 >= girths.count
            let kind: SizeChartKind = !ranged && chart.sizes.contains { s in lengths.contains { s.values[$0] != nil } }
                ? .garment : .body
            chart.kind = kind
            chart.warnings.removeAll { $0 == .chartKindUnknown }
            chart.warnings.append(.chartKindGuessed(kind))
        }
        // A body chart's "Kol" over 75 cm runs from the back of the neck to the wrist (Tommy's
        // 84–97), not the arm the app measures from the shoulder point.
        if chart.kind == .body, let longest = chart.sizes.compactMap({ $0.values[.sleeveLength]?.cm }).max(), longest > 75 {
            for i in chart.sizes.indices { chart.sizes[i].values[.sleeveLength] = nil }
            chart.warnings.append(.implausibleColumnDropped(.sleeveLength))
        }
        return chart
    }
}

/// Parses the tabular text OCR returns for size charts, e.g.
///
///     Beden   S    M    L
///     Göğüs   96   100  104
///     Bel     80-84 84-88 88-92
///
/// Supports Turkish and English labels, cm/inch, ranges ("96-100" → midpoint ± half
/// range), decimal commas and half (flat-lay) measurements.
public struct SizeChartParser: Sendable {
    public init() {}

    /// The first table in the text.
    public func parse(_ text: String) -> ParsedSizeChart {
        let charts = Self.tableBlocks(text).map { chart(lines: $0.lines, text: text) }
        return charts.first { !$0.sizes.isEmpty } ?? charts.first ?? chart(lines: [], text: text)
    }

    /// Every table in the text, one per size header, never merged.
    public func parseSections(_ text: String) -> [SizeChartSection] {
        Self.tableBlocks(text).compactMap { block in
            let chart = chart(lines: block.lines, text: text)
            guard !chart.sizes.isEmpty else { return nil }
            return SizeChartSection(title: block.title, fitStyle: block.title.flatMap(SizeTableReader.fitStyle), chart: chart)
        }
    }

    /// A table's size header. A struct, not a tuple: the optional tuple crashed the
    /// optimising compiler on CI ("SIL verification failed").
    private struct SizeHeader {
        var labels: [String]
        /// "eu", "us"… when the header names its system.
        var system: String?
        /// Whether measurements have followed it.
        var hasData = false
    }

    /// The text cut before each size header after the first. A line naming a garment just
    /// above a header titles its table.
    static func tableBlocks(_ text: String) -> [(title: String?, lines: [String])] {
        var blocks: [(title: String?, lines: [String])] = []
        var previous: String?
        var current: SizeHeader?
        for line in text.split(whereSeparator: \.isNewline).map({ String($0) }) {
            let tokens = tokens(line)
            guard !tokens.isEmpty else { continue }
            let named = previous.flatMap { dimension(for: fold($0)) == nil && GarmentClassifier.category(namedIn: $0) != nil ? $0 : nil }
            var header = sizeHeader(tokens)
            let system = tokens.prefix(2).map(fold).first { ["eu", "us", "uk", "fr", "it", "de", "jp"].contains($0) }
            if let current, let labels = header {
                // A later header is mostly labels; "the model wears S, also M" is not one.
                if dimension(for: fold(line)) != nil || labels.count * 2 < tokens.count { header = nil }
                // "EU 36 38 40" inside a table is the same sizes in another system, unless
                // it follows measurements and is plainly another table's.
                else if system != nil, !(current.hasData && (named != nil || labels.count != current.labels.count
                                                              || (system == current.system && labels != current.labels))) {
                    header = nil
                }
            }
            if let header {
                if current == nil { blocks.removeAll() }
                blocks.append((named, [line]))
                current = SizeHeader(labels: header, system: system)
            } else {
                if blocks.isEmpty { blocks.append((nil, [line])) } else { blocks[blocks.count - 1].lines.append(line) }
                if dimension(for: fold(line)) != nil { current?.hasData = true }
            }
            previous = line
        }
        return blocks
    }

    /// One table's lines; `text` is everything around them, for units and kind.
    private func chart(lines: [String], text: String) -> ParsedSizeChart {
        let lower = Self.fold(text)

        var warnings: [ParsedSizeChart.Warning] = []
        let named = Self.units(in: text)
        if !named.cm && !named.inch { warnings.append(.unitAssumedCentimetres) }
        var rows: [(dimension: GarmentDimension, values: [(mid: Double, halfRange: Double)],
                    unit: ParsedSizeChart.Unit?, doubled: Bool)] = []

        let kind = Self.chartKind(lower)
        if kind == nil { warnings.append(.chartKindUnknown) }

        var sizeLabels: [String] = []
        var columns: [[GarmentDimension: MeasuredValue]] = []
        var conflicting = Set<GarmentDimension>()

        for line in lines {
            let tokens = Self.tokens(line)
            guard !tokens.isEmpty else { continue }

            if sizeLabels.isEmpty, let labels = Self.sizeHeader(tokens) {
                sizeLabels = labels
                columns = Array(repeating: [:], count: labels.count)
                continue
            }
            guard !sizeLabels.isEmpty else { continue }

            let lineLower = Self.fold(line)
            guard let dim = Self.dimension(for: lineLower) else {
                if tokens.contains(where: { Self.number($0) != nil }) { warnings.append(.unrecognisedRow(line)) }
                continue
            }
            var values = tokens.compactMap(Self.value)
            // Labels like "1/2 Göğüs" produce a stray value; drop leading extras.
            if values.count > sizeLabels.count { values = Array(values.suffix(sizeLabels.count)) }
            guard values.count == sizeLabels.count else {
                warnings.append(.rowValueCountMismatch(label: line))
                continue
            }

            let isHalf = Self.containsAny(lineLower, ["1/2", "½", "yarim", "half", "across"])
                || lineLower.range(of: #"\ben\b"#, options: .regularExpression) != nil
            let doubleWidth = isHalf && Self.isGirth(dim)
            if doubleWidth && kind == .body {
                conflicting.insert(dim)
                continue
            }
            if doubleWidth { warnings.append(.halfMeasurementsDoubled(dim)) }
            rows.append((dim, values, Self.unit(of: line), doubleWidth))
        }

        let tableUnit = Self.unit(ofTable: text, unmarked: rows.filter { $0.unit == nil }
            .flatMap { row in row.values.map { (row.dimension, $0.mid, row.doubled) } })
        var unit: ParsedSizeChart.Unit = .cm
        for row in rows {
            let dim = row.dimension
            guard let rowUnit = row.unit ?? tableUnit else {
                conflicting.insert(dim)
                continue
            }
            if rowUnit == .inch { unit = .inch }
            let factor = (rowUnit == .inch ? 2.54 : 1) * (row.doubled ? 2 : 1)

            for (i, v) in row.values.enumerated() {
                let value = MeasuredValue(cm: v.mid * factor, uncertaintyCm: max(v.halfRange * factor, 0.5 * factor),
                                          source: .manual)
                // A second row of the same name with other numbers ("Bel" for the body,
                // then "Bel" for the garment): which is which can't be told from here.
                if let earlier = columns[i][dim], Self.differs(earlier, value) { conflicting.insert(dim) }
                columns[i][dim] = value
            }
        }

        let sizes = zip(sizeLabels, columns).compactMap { label, vals in
            vals.isEmpty ? nil : SizeEntry(label: label, values: vals)
        }
        return ParsedSizeChart(sizes: sizes, kind: kind, unit: unit, warnings: warnings)
            .suspending(conflicting).plausibilityChecked()
    }

    // MARK: - Units

    /// Which units a cell, heading or table names. A quotation mark is inches only after
    /// a number or alone in brackets; feet-and-inches (a model's height) don't count.
    static func units(in text: String) -> (cm: Bool, inch: Bool) {
        let t = text.replacingOccurrences(of: "İ", with: "i").lowercased()
            .replacingOccurrences(of: #"\d\s*['’′]\s*\d{1,2}\s*["″”]"#, with: "", options: .regularExpression)
        let cm = t.range(of: #"(?<![a-z])cm(?![a-z])|santim"#, options: .regularExpression) != nil
        let inch = t.range(of: #"(?<!\p{L})(inch|inches|inç)(?!\p{L})|\(\s*(in|inc|["″”])\s*\)|(?<!\p{L})in\)|\d\s*["″”]"#,
                           options: .regularExpression) != nil
        return (cm, inch)
    }

    /// The unit named, when exactly one is.
    static func unit(of text: String) -> ParsedSizeChart.Unit? {
        let named = units(in: text)
        return named.cm == named.inch ? nil : named.cm ? .cm : .inch
    }

    /// The unit of values that neither their cell nor their column names. A table naming
    /// both (a "cm / inch" switch) is read from its girths: centimetres when one is too
    /// large to be inches, inches when they are too small to be anything else, and nil
    /// (don't read them) when a flat width or a child's size could be either.
    static func unit(ofTable text: String,
                     unmarked: [(dimension: GarmentDimension, value: Double, halved: Bool)]) -> ParsedSizeChart.Unit? {
        let named = units(in: text)
        guard named.inch else { return .cm }
        guard named.cm else { return .inch }
        // The largest girth sold in inches, and the least that may be centimetres
        // (a flat width, a child's body).
        let limits: [GarmentDimension: (inchMax: Double, cmMin: Double)] = [.chest: (68, 44), .waist: (58, 36), .hip: (72, 44)]
        var inches = false, either = false
        for (dimension, limit) in limits {
            let rows = unmarked.filter { $0.dimension == dimension }
            let full = rows.map { $0.halved ? $0.value * 2 : $0.value }
            guard let least = full.min(), let most = full.max() else { continue }
            if most > limit.inchMax { return .cm }
            // A half width marked as one has been doubled: no longer mistaken for flat.
            if !rows.contains(where: \.halved), least >= limit.cmMin { either = true } else { inches = true }
        }
        if inches { return .inch }
        // Only lengths: left as printed.
        return either ? nil : .cm
    }

    /// Two readings of one measurement of one size that are not the same number: more
    /// apart than rounding or a range's ends would put them.
    static func differs(_ a: MeasuredValue, _ b: MeasuredValue) -> Bool {
        abs(a.cm - b.cm) > max(1.5, a.uncertaintyCm, b.uncertaintyCm)
    }

    /// Whether folded chart text says the values are body or garment measurements.
    static func chartKind(_ folded: String) -> SizeChartKind? {
        if containsAny(folded, ["vucut olc", "body measure", "beden olculeri", "to fit", "fits body"]) { return .body }
        if containsAny(folded, ["urun olc", "garment", "product measure", "flat", "duz olc", "duz serim", "giysi olc"]) { return .garment }
        return nil
    }

    // MARK: - Tokenising

    static func tokens(_ line: String) -> [String] {
        // Normalise en/em dashes and "to" so ranges become a single token.
        var s = line.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        s = s.replacingOccurrences(of: #"(\d)\s*-\s*(\d)"#, with: "$1-$2", options: .regularExpression)
        return s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "|" || $0 == ";" }).map(String.init)
    }

    static let letterSizes: Set<String> = ["XXXS", "XXS", "XS", "S", "M", "L", "XL", "XXL", "XXXL", "2XL", "3XL", "4XL", "5XL"]

    /// A header row is mostly size labels (letter sizes or EU/waist numbers).
    static func sizeHeader(_ tokens: [String]) -> [String]? {
        let upper = tokens.map { $0.uppercased() }
        let letters = upper.filter { letterSizes.contains($0) }
        if letters.count >= 2 { return letters }
        let lower = tokens.first.map(fold) ?? ""
        let headerWords = ["beden", "size", "eu", "boyut", "numara"]
        if headerWords.contains(where: lower.hasPrefix) {
            let rest = tokens.dropFirst().filter { Int($0) != nil || $0.contains("/") }
            if rest.count >= 2 { return rest.map { $0 } }
        }
        return nil
    }

    /// The Turkish–English textile dictionary: what each row or column heading means.
    /// Lines are folded (no case, no Turkish dots or accents) before matching.
    private static let labelMap: [(GarmentDimension, [String])] = [
        (.shoulderWidth, ["omuz", "shoulder", "schulter", "epaule", "hombro", "spalla"]),
        (.sleeveLength, ["kol", "sleeve", "armel", "manche", "manga", "manica"]),
        (.chest, ["gogus", "chest", "bust", "brust", "poitrine", "pecho", "petto"]),
        (.waist, ["bel", "waist", "taillen", "tour de taille", "cintura", "girovita"]),
        (.hip, ["kalca", "basen", "hip", "seat", "huft", "hanches", "cadera", "fianchi"]),
        (.thigh, ["uyluk", "baldir", "thigh"]),
        (.inseam, ["ic bacak", "ic boy", "ic dikis", "inseam", "inside leg", "inner leg", "paca boyu",
                  "innenbein", "entrejambe", "entrepierna"]),
        (.outseam, ["dis bacak", "dis boy", "dis dikis", "outseam", "outside leg"]),
        // After the lengths: "paça boyu" is the inseam, "paça" alone the hem's width.
        (.legOpening, ["paca genis", "paca eni", "paca acik", "paca cevre", "leg opening", "leg width at hem",
                       "bottom opening", "hem opening"]),
        (.frontRise, ["on ag", "bel yuksek", "front rise"]),
        (.bodyLength, ["boy", "length", "uzunluk", "lange", "longueur", "lunghezza"]),
    ]

    /// Order matters: "iç bacak" must win over the generic "boy"/"length".
    /// Rows that name a body part but measure something we don't use (sleeve or leg
    /// opening width, back width); without this "Kol genişliği" would be read as sleeve length.
    private static let notMeasured = ["kol evi", "kolevi", "armhole", "kol oyun", "kol agzi", "manchette", "kol genis", "sleeve width", "bicep", "pazu",
                                      "etek genis", "bilek", "sirt genis", "back width", "yaka",
                                      // The back rise isn't the front one, and a rise isn't the waist.
                                      "arka ag", "back rise", "arka bel yuksek", "arkadan bel yuksek", "kasik",
                                      // The neck ("Boyun"), not the length ("Boy").
                                      "boyun", "neck", "collar"]

    static func dimension(for line: String) -> GarmentDimension? {
        if notMeasured.contains(where: line.contains) { return nil }
        // "Koltuk altı" (armpit to armpit) is the chest's width; it starts like "kol", the sleeve.
        if ["koltuk alti", "koltukalti", "pit to pit", "armpit"].contains(where: line.contains) { return .chest }
        // "Paça" and "Rise" alone head a column or a row: the hem's width and the front
        // rise. Inside a name ("Dar Paça Jean", "High Rise Skinny") they are the cut.
        if line.range(of: #"^\s*paca\b(?!\s*boy)[^a-z]*$|^\s*paca\b(?!\s*boy)\s*[\d(]"#, options: .regularExpression) != nil {
            return .legOpening
        }
        if line.range(of: #"^\s*rise\b[^a-z]*$|^\s*rise\b\s*[\d(]"#, options: .regularExpression) != nil { return .frontRise }
        // Lengths and the leg's widths before the generic "boy"/"length": "iç boy",
        // "paça boyu" and "front rise" are not the garment's length.
        for (dim, keys) in [labelMap[6], labelMap[7], labelMap[8], labelMap[9]] + labelMap where keys.contains(where: line.contains) {
            // "Boy" alone in a height-based chart means body height, which we don't map.
            if dim == .bodyLength, line.contains("vucut boyu") || line.contains("height") { return nil }
            return dim
        }
        return nil
    }

    /// Case- and diacritic-insensitive form that treats Turkish İ/ı like i, so
    /// "GÖĞÜS", "göğüs" and "Inseam" all match plain ASCII keys.
    /// Lower-cased, without Turkish dots and accents, for matching words in names.
    public static func foldForMatching(_ s: String) -> String { fold(s) }

    static func fold(_ s: String) -> String {
        s.replacingOccurrences(of: "İ", with: "i")
            .replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func isGirth(_ d: GarmentDimension) -> Bool { d.isGirth }

    /// A number as a cell prints it: "96", "96 cm", "38\"", "38 inç", "96,5".
    static func number(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: #"(?i)\s*(cm|inches|inch|inç|inc|in|"|″|”)\.?\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func value(_ token: String) -> (mid: Double, halfRange: Double)? {
        let parts = token.split(whereSeparator: { "-–—".contains($0) }).map(String.init)
        if parts.count == 2, let a = number(parts[0]), let b = number(parts[1]), b >= a {
            return ((a + b) / 2, (b - a) / 2)
        }
        if parts.count == 1, let v = number(parts[0]), v > 0 { return (v, 0) }
        return nil
    }

    static func containsAny(_ s: String, _ needles: [String]) -> Bool {
        needles.contains(where: s.contains)
    }
}
