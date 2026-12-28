import FitEngine
import Foundation
import WearIQCore

extension FitRegion {
    var title: String {
        switch self {
        case .shoulder: String(localized: "Shoulders")
        case .sleeve: String(localized: "Sleeves")
        case .chest: String(localized: "Chest")
        case .waist: String(localized: "Waist")
        case .bodyLength: String(localized: "Length")
        case .hip: String(localized: "Hips")
        case .thigh: String(localized: "Thighs")
        case .inseam: String(localized: "Leg length")
        case .outseam: String(localized: "Outer leg length")
        }
    }

    /// The body measurement the region is judged against.
    var dimension: BodyDimension? {
        switch self {
        case .shoulder: .shoulderWidth
        case .sleeve: .armLength
        case .chest: .chest
        case .waist: .waist
        case .bodyLength: .torsoLength
        case .hip: .hip
        case .thigh: .thigh
        case .inseam: .inseam
        case .outseam: .outseam
        }
    }
}

extension FitVerdict {
    var title: String {
        switch self {
        case .tight: String(localized: "Tight")
        case .slightlyTight: String(localized: "Slightly tight")
        case .ideal: String(localized: "Good fit")
        case .slightlyLoose: String(localized: "Slightly loose")
        case .loose: String(localized: "Loose")
        case .short: String(localized: "Short")
        case .long: String(localized: "Long")
        case .insufficientData: String(localized: "Not enough data")
        }
    }
}

extension RegionFit {
    /// "about 2–3 cm" for mismatches; nil when there is nothing to quantify.
    var offsetText: String? {
        guard let r = estimatedOffsetCm else { return nil }
        let lo = Int(r.lowerBound.rounded())
        let hi = Int(r.upperBound.rounded())
        return lo == hi ? String(localized: "about \(hi) cm") : String(localized: "about \(lo)–\(hi) cm")
    }

    /// Room in the hips or thighs of trousers is comfort, not a fault: said as "roomy".
    var verdictTitle: String {
        // Outside the cut's range with an everyday fit's room: said against the cut.
        if byCutOnly == true {
            if verdict == .slightlyTight { return String(localized: "Closer than its cut") }
            if verdict == .slightlyLoose { return String(localized: "Roomier than its cut") }
        }
        if verdict == .slightlyLoose, region == .hip || region == .thigh { return String(localized: "Roomy") }
        return verdict.title
    }

    var detailText: String {
        switch verdict {
        case .insufficientData:
            missing == .bodyMeasurement
                ? String(localized: "Your profile lacks this measurement")
                : String(localized: "The size chart lacks this measurement")
        default:
            placementText ?? [verdictTitle, offsetText].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// Where a seam or an edge lands on the body, for the shoulders and lengths: "shoulder
    /// seams sit about 2 cm low" says more than "loose". Half the shoulder difference
    /// falls on each side.
    var placementText: String? {
        guard confidence != .low, let interval = easeInterval95Cm else { return nil }
        func cm(_ v: Double) -> String { String(Int(max(1, v.rounded()))) }
        let amount = estimatedOffsetCm.map { ($0.lowerBound + $0.upperBound) / 2 }
        switch (region, verdict) {
        case (.shoulder, .ideal):
            return String(localized: "Seams sit on your shoulders")
        case (.shoulder, .slightlyLoose), (.shoulder, .loose):
            guard let easeCm, interval.lowerBound > 0 else { return nil }
            return String(localized: "Shoulder seams sit about \(cm(easeCm / 2)) cm low")
        case (.shoulder, .slightlyTight), (.shoulder, .tight):
            guard let easeCm, interval.upperBound < 0 else { return nil }
            return String(localized: "Shoulder seams sit about \(cm(-easeCm / 2)) cm inside your shoulders")
        case (.bodyLength, .long):
            return amount.map { String(localized: "About \(cm($0)) cm longer than usual") }
        case (.bodyLength, .short):
            return amount.map { String(localized: "About \(cm($0)) cm shorter than usual") }
        default:
            return nil
        }
    }
}

extension SizeRecommendation {
    var headline: String {
        switch self {
        case let .size(label, _): String(localized: "Recommended size: \(label)")
        case let .between(smaller, larger): String(localized: "Between \(smaller) and \(larger)")
        case .insufficientData: String(localized: "Not enough data for a size recommendation")
        }
    }
}

extension FitAnalysis {
    /// The result's title: the recommendation, or, when no size fits where it matters,
    /// only the nearest one, said as such.
    var headline: String {
        if noSizeFits != nil, let best = recommendedSize {
            return String(localized: "No size fits well · nearest \(best.label)")
        }
        return recommendation.headline
    }
}

/// Plain-language summary built only from the engine's results.
enum FitExplanation {
    /// "leg length about 5–8 cm long." for one size: only what doesn't fit (the rows
    /// below list every region); nil when everything fits.
    static func regionSentence(_ size: SizeFit) -> String? {
        let parts = size.regions.filter { $0.verdict != .insufficientData && $0.severity != .good }.map { r -> String in
            let name = r.region.title.lowercased()
            let amount = r.offsetText.map { " (\($0))" } ?? ""
            return "\(name) \(r.verdictTitle.lowercased())\(amount)"
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ") + "."
    }

    static var estimatesSentence: String {
        String(localized: "This is from your height and weight only, and people of the same height and weight differ by a size. A scan or a tape measurement makes it sure.")
    }

    /// The regions that decide a garment of this kind, the most telling first.
    static func keyRegions(for category: GarmentCategory?) -> [FitRegion] {
        category?.isBottom == true ? [.waist, .hip, .thigh, .inseam] : [.chest, .shoulder, .waist, .sleeve]
    }

    /// One sentence for the result screen: what wearing `size` is like where it matters
    /// most. The whole explanation when no size fits or data is missing.
    static func reason(for analysis: FitAnalysis, size: SizeFit?, category: GarmentCategory?) -> String {
        if case .insufficientData = analysis.recommendation { return text(for: analysis) }
        guard analysis.noSizeFits == nil, let size else { return text(for: analysis) }
        let judged = keyRegions(for: category).compactMap { size.region($0) }.filter { $0.verdict != .insufficientData }
        guard let region = judged.first(where: { $0.verdict != .ideal }) ?? judged.first else { return text(for: analysis) }
        return region.wearNote(category: category)
    }

    static func text(for analysis: FitAnalysis) -> String {
        var sentences: [String] = []
        // Said first: no size of this garment fits, the size named is only the nearest.
        if let region = analysis.noSizeFits, let best = analysis.recommendedSize,
           let verdict = best.region(region)?.verdict, verdict == .tight || verdict == .loose {
            let name = region.title.lowercased()
            sentences.append(verdict == .tight
                ? String(localized: "No size of this garment fits your \(name): even \(best.label), the largest that comes closest, is tight there. Another brand or cut is a safer buy.")
                : String(localized: "No size of this garment fits your \(name): even \(best.label), the smallest that comes closest, is loose there. Another brand or cut is a safer buy."))
        }
        switch analysis.recommendation {
        case let .insufficientData(missing):
            let names = missing.map(\.title).joined(separator: ", ")
            return String(localized: "We need the \(names) measurement for both you and the garment to recommend a size.")
        case let .between(smaller, larger):
            sentences.append(String(localized: "\(smaller) and \(larger) fit about equally well. Pick \(smaller) for a closer fit or \(larger) for more room."))
            // What each of the two gets wrong, if anything.
            for label in [smaller, larger] {
                if let size = analysis.sizes.first(where: { $0.label == label }), let issues = regionSentence(size) {
                    sentences.append("\(label): " + issues)
                }
            }
        case .size:
            break
        }

        if let best = analysis.recommendedSize {
            if case .size = analysis.recommendation, let issues = regionSentence(best) {
                sentences.append("\(best.label): " + issues)
            }
            // Explain why the neighbouring smaller size lost, if it did on a key region.
            if let index = analysis.sizes.firstIndex(where: { $0.label == best.label }), index > 0 {
                let smaller = analysis.sizes[index - 1]
                if let tight = smaller.regions.first(where: { $0.verdict == .tight || $0.verdict == .slightlyTight }) {
                    sentences.append(String(localized: "\(smaller.label) would likely be tight in the \(tight.region.title.lowercased())."))
                }
            }
            if analysis.fromEstimates == true {
                sentences.append(estimatesSentence)
            } else if best.regions.contains(where: { $0.confidence == .low && $0.verdict != .insufficientData }) {
                sentences.append(String(localized: "Some of your measurements are estimates, so treat this as a guide."))
            }
        }
        return sentences.joined(separator: " ")
    }
}

extension RegionFit {
    /// A likely consequence of this particular region's verdict. Never infer
    /// another region from it (e.g. dropped shoulders from a loose waistband).
    func wearNote(category: GarmentCategory?) -> String {
        guard verdict != .insufficientData else { return detailText }
        guard confidence != .low else { return String(localized: "This is a rough estimate. Check the measurement before choosing.") }
        if byCutOnly == true {
            return verdict == .slightlyTight ? String(localized: "Less room than the cut suggests, but still within a regular fit.") : String(localized: "More room than the cut suggests, still within a regular fit.")
        }
        let bottom = category?.isBottom == true
        if let placementText, region != .sleeve && region != .inseam && region != .outseam {
            return placementText
        }
        switch (region, verdict) {
        case (.chest, .tight): return String(localized: "The fabric may pull across your chest when you reach forward.")
        case (.chest, .slightlyTight): return String(localized: "It may hug your chest without much extra room.")
        case (.chest, .ideal): return String(localized: "There should be room to move your arms without pulling at the chest.")
        case (.chest, .slightlyLoose): return String(localized: "The fabric should fall a little away from your chest.")
        case (.chest, .loose): return String(localized: "Expect a wide, boxy shape across your chest.")
        case (.waist, .tight): return bottom ? String(localized: "The waistband may dig in when you sit down.") : String(localized: "The fabric may pull around your middle when you sit.")
        case (.waist, .slightlyTight): return String(localized: "It may sit close around your waist, especially when seated.")
        case (.waist, .ideal): return bottom ? String(localized: "The waistband should stay in place without pinching.") : String(localized: "It should follow your waist without pulling.")
        case (.waist, .slightlyLoose): return String(localized: "Expect a small gap at the waist.")
        case (.waist, .loose): return category == .pants || category == .shorts ? String(localized: "The waistband may slide down. A belt could help.") : String(localized: "It may hang straight rather than follow your waist.")
        case (.hip, .tight): return String(localized: "It may pull across the hips when you sit or bend.")
        case (.hip, .slightlyTight): return String(localized: "It may trace your hips closely when you walk.")
        case (.hip, .ideal): return String(localized: "There should be room at the hips to sit comfortably.")
        case (.hip, .slightlyLoose): return String(localized: "Expect a little extra room across the hips.")
        case (.hip, .loose): return String(localized: "Extra fabric may fold around the hips.")
        case (.thigh, .tight): return String(localized: "It may restrict your stride or pull when you climb stairs.")
        case (.thigh, .slightlyTight): return String(localized: "It may skim your thighs as you walk.")
        case (.thigh, .ideal): return String(localized: "There should be room to take a full stride.")
        case (.thigh, .slightlyLoose): return String(localized: "The leg should fall loosely from the thigh.")
        case (.thigh, .loose): return String(localized: "Expect a wide leg with extra folds around the thigh.")
        case (.shoulder, .tight), (.shoulder, .slightlyTight): return String(localized: "It may pull when you reach across your body.")
        case (.shoulder, .loose), (.shoulder, .slightlyLoose): return String(localized: "The shoulder line may extend past your shoulder.")
        case (.sleeve, .short): return String(localized: "The cuffs may ride up when you bend your elbows.")
        case (.sleeve, .long): return String(localized: "The cuffs may cover part of your hands.")
        case (.sleeve, .ideal): return String(localized: "The sleeves should end near your wrists.")
        case (.bodyLength, .short): return String(localized: "The hem may lift when you raise your arms.")
        case (.bodyLength, .long): return String(localized: "The hem may sit lower on your hips.")
        case (.bodyLength, .ideal): return String(localized: "The hem should sit near the usual length for this cut.")
        case (.inseam, _), (.outseam, _):
            guard category == .pants else { return verdictTitle }
            switch verdict {
            case .short: return String(localized: "The hem may show your ankles.")
            case .long: return String(localized: "The hem may bunch up over your shoes.")
            default: return String(localized: "The hem should sit near the ankle.")
            }
        default: return verdictTitle
        }
    }
}
