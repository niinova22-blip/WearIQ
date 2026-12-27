import Foundation
import ProductMeasurementParser
import UIKit
import WearIQCore

/// A product page plus its size chart, when the store links one as an image.
struct ProductLookup {
    var info: ProductInfo
    var chart: SizeChartScan?
}

protocol ProductDataServicing {
    func product(at url: URL) async throws -> ProductLookup
}

enum ProductDataError: LocalizedError, Equatable {
    case invalidURL
    case blocked(statusCode: Int)
    case notAProductPage
    case offline

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            String(localized: "That doesn't look like a product link.")
        case .blocked:
            String(localized: "This store doesn't allow its product pages to be read automatically.")
        case .notAProductPage:
            String(localized: "No product information was found on this page.")
        case .offline:
            String(localized: "You appear to be offline.")
        }
    }
}

/// Fetches a product page and reads the structured data the store publishes, plus the
/// size chart image the page links to (read on-device with OCR).
/// No private APIs, no login, no bypassing bot protection: if a store doesn't publish
/// data, the user is offered the size chart screenshot route instead.
struct ProductDataService: ProductDataServicing {
    var session: URLSession = .shared
    var parser = ProductPageParser()
    var chartReader = OCRService()

    /// Stores serve their regular mobile page to a mobile browser; some serve an empty
    /// shell or an error to unknown clients.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let maxChartBytes = 8_000_000

    static func normalizedURL(from input: String) -> URL? {
        // Share sheets often paste "Product name https://…"; take the first link.
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(input.startIndex..., in: input)
        guard let url = detector?.firstMatch(in: input, range: range)?.url,
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    func product(at url: URL) async throws -> ProductLookup {
        var info: ProductInfo?
        var directError: Error?
        var renderedPage: WebPageLoader.Page?
        do {
            info = try await fetchDirect(url)
        } catch ProductDataError.offline {
            throw ProductDataError.offline
        } catch {
            directError = error
        }

        // Many stores render sizes and charts with JavaScript, or answer plain HTTP
        // clients with a browser check. Load those like Safari does.
        try Task.checkCancellation()
        if info.map(Self.lacksSizeData) ?? true {
            let page = await WebPageLoader.load(url) { page in
                let info = parser.parse(html: page.html, pageURL: page.url)
                if !Self.lacksSizeData(info) { return true }
                if !info.sizeChartImageURLs.isEmpty, page.elapsed >= 3 { return true }
                // Zara and the other Inditex stores: the guide is one request away.
                if !info.isEmpty, InditexSizeGuide.url(html: page.html, pageURL: page.url) != nil { return true }
                // Product found but no size guide button after a few seconds: nothing more will come.
                return !info.isEmpty && page.sizeGuideControls == 0 && page.elapsed > 8
            }
            try Task.checkCancellation()
            if let page {
                var rendered = parser.parse(html: page.html, pageURL: page.url)
                let shown = SizeOptions.labels(from: page.sizeGroups, category: rendered.category ?? info?.category)
                if !shown.isEmpty, rendered.sizeSource.map({ $0 > .pageButtons }) ?? true {
                    rendered.availableSizes = shown
                    rendered.sizeSource = .pageButtons
                }
                if rendered.modelFit == nil {
                    rendered.modelFit = ModelFitParser.parse(page.text, audience: rendered.audience ?? info?.audience,
                                                             category: rendered.category ?? info?.category)
                }
                if rendered.material == nil { rendered.material = FabricAdvice.compositionText(in: page.text) }
                if let direct = info {
                    info = Self.merge(direct, rendered)
                } else if !rendered.isEmpty { info = rendered }
                renderedPage = page
            }
        }

        guard var info else { throw directError ?? ProductDataError.notAProductPage }
        // The store's own guide data first (Zara's "Ürün boyutları"), over tables read from
        // the rendered panel, whose "EU 36 (US 29)" columns the text reader can't take apart.
        if let page = renderedPage, let section = await inditexGuide(page, category: info.category) {
            info.sizeChartSections = [section]
            return ProductLookup(info: info, chart: SizeChartScan(sections: [section], chosen: section))
        }
        if let chart = await readChart(info) { return ProductLookup(info: info, chart: chart) }
        if let chart = await readRenderedGuide(renderedPage, info: info) { return ProductLookup(info: info, chart: chart) }
        return ProductLookup(info: info, chart: await readProse(info, page: renderedPage))
    }

    /// The very last: measurements the description gives in sentences, proposed by the
    /// on-device language model and checked by rules (iOS 26 with Apple Intelligence).
    private func readProse(_ info: ProductInfo, page: WebPageLoader.Page?) async -> SizeChartScan? {
        guard let text = info.measurementText ?? page.flatMap({ TextMeasurements.sentences(in: $0.text) }),
              let chart = await MeasurementTextReader.chart(text: text, sizes: info.availableSizes) else { return nil }
        let section = SizeChartSection(title: nil, fitStyle: nil, chart: chart)
        return SizeChartScan(sections: [section], chosen: section)
    }

    /// Last resorts for size guides that aren't tables or linked images: the page's
    /// visible text, then OCR of a snapshot of the opened guide.
    private func readRenderedGuide(_ page: WebPageLoader.Page?, info: ProductInfo) async -> SizeChartScan? {
        guard let page else { return nil }
        let text = page.text.replacingOccurrences(of: "\t", with: "  ")
        func pick(_ sections: [SizeChartSection]) -> SizeChartScan? {
            let tables = SizeTableReader.suitable(sections, category: info.category)
            guard let chosen = SizeTableReader.best(tables, fit: info.fitStyle, category: info.category,
                                                    audience: info.audience) ?? tables.first else { return nil }
            return SizeChartScan(sections: tables, chosen: chosen)
        }
        if let scan = pick(SizeChartParser().parseSections(text).filter { $0.chart.sizes.count >= 2 }) { return scan }
        if let snapshot = page.snapshot,
           let scan = try? await chartReader.readSections(from: snapshot, fit: info.fitStyle) {
            return pick(scan.sections)
        }
        return nil
    }

    /// The page's structured data only (a plain request): enough to follow price and
    /// stock, and safe to run in the background.
    func structuredInfo(at url: URL) async throws -> ProductInfo {
        try await fetchDirect(url)
    }

    private func fetchDirect(_ url: URL) async throws -> ProductInfo {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue(Locale.preferredLanguages.prefix(2).joined(separator: ","), forHTTPHeaderField: "Accept-Language")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .notConnectedToInternet {
            throw ProductDataError.offline
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ProductDataError.blocked(statusCode: http.statusCode)
        }
        let info = parser.parse(html: String(decoding: data, as: UTF8.self), pageURL: response.url ?? url)
        if info.isEmpty { throw ProductDataError.notAProductPage }
        return info
    }

    /// No size chart yet: the rendered page may have one behind a button.
    static func lacksSizeData(_ info: ProductInfo) -> Bool {
        guard !info.isEmpty, let category = info.category else { return true }
        let key: GarmentDimension = category.isBottom ? .waist : .chest
        return !SizeTableReader.suitable(info.sizeChartSections, category: category).contains { section in
            section.chart.sizes.contains { $0.values[key] != nil }
        }
    }

    /// Fills what the plain fetch missed from the rendered page.
    static func merge(_ a: ProductInfo, _ b: ProductInfo) -> ProductInfo {
        var m = a
        m.name = a.name ?? b.name
        m.brand = a.brand ?? b.brand
        m.imageURL = a.imageURL ?? b.imageURL
        m.gtin = a.gtin ?? b.gtin
        m.sku = a.sku ?? b.sku
        m.categoryText = a.categoryText ?? b.categoryText
        m.material = a.material ?? b.material
        m.measurementText = a.measurementText ?? b.measurementText
        if a.price == nil {
            m.price = b.price
            m.currency = b.currency
        } else if a.currency == nil && a.price == b.price {
            m.currency = b.currency
        }
        // The better-sourced size list wins: the rendered page's visible size buttons
        // over sizes found loose in the plain page's script data (a carousel's).
        if a.availableSizes.isEmpty || (b.sizeSource.map { bs in a.sizeSource.map { bs < $0 } ?? true } ?? false
                                        && !b.availableSizes.isEmpty) {
            m.availableSizes = b.availableSizes
            m.sizeSource = b.sizeSource
        }
        let labels = Set(m.availableSizes)
        m.sizeStock = a.sizeStock.merging(b.sizeStock) { _, latest in latest }.filter { labels.contains($0.key) }
        if m.variantIDs.isEmpty { m.variantIDs = b.variantIDs }
        for image in b.sizeChartImageURLs where !m.sizeChartImageURLs.contains(image) { m.sizeChartImageURLs.append(image) }
        for table in b.sizeChartSections where !m.sizeChartSections.contains(table) { m.sizeChartSections.append(table) }
        m.category = a.category ?? b.category
        m.fitStyle = a.fitStyle ?? b.fitStyle
        m.legCut = a.legCut ?? b.legCut
        m.stretch = a.stretch ?? m.material.flatMap(GarmentClassifier.stretch(fromComposition:)) ?? b.stretch
        m.audience = a.audience ?? b.audience
        m.modelFit = a.modelFit ?? b.modelFit
        return m
    }

    /// Zara's size guide, asked of the store's catalogue the way its product page asks.
    private func inditexGuide(_ page: WebPageLoader.Page, category: GarmentCategory?) async -> SizeChartSection? {
        if let data = page.guideData, let chart = InditexSizeGuide.chart(from: data, category: category) {
            return SizeChartSection(title: nil, fitStyle: nil, chart: chart)
        }
        guard let url = InditexSizeGuide.url(html: page.html, pageURL: page.url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(page.url.absoluteString, forHTTPHeaderField: "Referer")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              let chart = InditexSizeGuide.chart(from: data, category: category) else { return nil }
        return SizeChartSection(title: nil, fitStyle: nil, chart: chart)
    }

    /// Tries the linked chart images in page order; a chart that can't be read is not an
    /// error, the user can still add one by hand.
    private func readChart(_ info: ProductInfo) async -> SizeChartScan? {
        var sections = info.sizeChartSections
        func best() -> SizeChartScan? {
            let tables = SizeTableReader.suitable(sections, category: info.category)
            guard !tables.isEmpty else { return nil }
            return SizeChartScan(sections: tables, chosen: SizeTableReader.best(tables, fit: info.fitStyle,
                                     category: info.category, audience: info.audience))
        }
        if !Self.lacksSizeData(info) { return best() }
        for imageURL in info.sizeChartImageURLs.prefix(4) {
            guard !Task.isCancelled else { return nil }
            var request = URLRequest(url: imageURL, timeoutInterval: 15)
            request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await session.data(for: request),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  data.count <= Self.maxChartBytes,
                  let image = UIImage(data: data),
                  let scan = try? await chartReader.readSections(from: image, fit: info.fitStyle) else { continue }
            for table in scan.sections where !sections.contains(table) { sections.append(table) }
            if let category = info.category {
                let key: GarmentDimension = category.isBottom ? .waist : .chest
                if best()?.chosen?.chart.sizes.contains(where: { $0.values[key] != nil }) == true { break }
            }
        }
        return best()
    }
}
