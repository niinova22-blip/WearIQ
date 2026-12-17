import Foundation
import Testing
import WearIQCore
@testable import ProductMeasurementParser

@Suite struct StructuredSizeGuideTests {
    private func product(_ json: String, extraHTML: String = "") -> ProductInfo {
        let html = #"<script type="application/ld+json">"# + json + "</script>" + extraHTML
        return ProductPageParser().parse(html: html, pageURL: nil)
    }

    @Test func declaredBodyAndGarmentRemainSeparate() throws {
        let info = product("""
        {"@type":"ProductGroup","name":"Regular fit shirt","hasVariant":[
          {"@type":"Product","size":{"@type":"SizeSpecification","name":"S",
           "hasMeasurement":[
             {"valueReference":"https://schema.org/WearableMeasurementChestOrBust","value":40,"unitCode":"INH"},
             {"valueReference":"WearableMeasurementSleeve","value":620,"unitCode":"MMT"}],
           "suggestedMeasurement":{"valueReference":"BodyMeasurementChest","minValue":88,"maxValue":92,"unitCode":"CMT"}}},
          {"@type":"Product","size":{"name":"M",
           "hasMeasurement":{"valueReference":{"@id":"https://schema.org/WearableMeasurementChestOrBust"},"value":"106,5","unitText":"cm"},
           "suggestedMeasurement":{"valueReference":"BodyMeasurementChest","minValue":92,"maxValue":96,"unitCode":"CMT"}}}
        ]}
        """)
        #expect(info.availableSizes == ["S", "M"])
        #expect(info.sizeChartSections.map(\.structuredProperty) == [.hasMeasurement, .suggestedMeasurement])
        let body = try #require(info.sizeChartSections.last?.chart)
        #expect(body.kind == .body)
        #expect(body.sizes[0].values[.chest]?.cm == 90)
        #expect(body.sizes[0].values[.chest]?.uncertaintyCm == 2)
        let (spec, source) = try #require(ProductSpec.make(from: info))
        #expect(source == .store)
        #expect(spec.chartKind == .garment)
        let saved = try JSONEncoder().encode(spec)
        let restored = try JSONDecoder().decode(GarmentSpec.self, from: saved)
        #expect(restored.sizes[0].origins?[.chest] == .declaredGarment)
        #expect(body.attributedSizes(property: .suggestedMeasurement)[0].origins?[.chest] == .suggestedBody)
        let chest = try #require(spec.sizes[0].values[.chest])
        #expect(abs(chest.cm - 101.6) < 0.001)
        #expect(spec.sizes[0].values[.sleeveLength]?.cm == 62)
        #expect(spec.sizes[1].values[.chest]?.cm == 106.5)
    }

    @Test func legacyRowAndStatisticalOrigin() throws {
        let old = Data(#"{"label":"S","values":[]}"#.utf8)
        let row = try JSONDecoder().decode(SizeEntry.self, from: old)
        #expect(row.origins == nil)
        let chart = try #require(StandardSizeCharts.chart(for: ["S", "M"], category: .shirt, audience: .men))
        #expect(chart.attributedSizes()[0].origins?[.chest] == .statistical)
    }

    @Test func malformedAndMismatchedValuesAreWithheld() throws {
        let info = product("""
        {"@type":"Product","name":"Pants","size":"M","hasMeasurement":[
          {"valueReference":"BodyMeasurementWaist","unitCode":"CMT","value":88},
          {"valueReference":"WearableMeasurementWaist","value":90},
          {"valueReference":"WearableMeasurementWaist","unitCode":"INH","unitText":"cm","value":30},
          {"valueReference":"WearableMeasurementWaist","unitCode":"KGM","value":45},
          {"valueReference":"WearableMeasurementWaist","unitCode":"CMT","minValue":84,"maxValue":78},
          {"valueReference":"WearableMeasurementWaist","unitCode":"CMT","value":"82-86"}],
         "suggestedMeasurement":{"valueReference":"BodyMeasurementWaist","unitCode":"CMT","minValue":76,"maxValue":80}}
        """)
        #expect(info.sizeChartSections.count == 1)
        let chart = try #require(info.sizeChartSections.first?.chart)
        #expect(chart.basis(for: .waist) == .body)
        #expect(chart.sizes.first?.values[.waist]?.cm == 78)
    }

    @Test func conflictingVariantSleeveDoesNotRemoveChest() throws {
        let info = product("""
        {"@type":"ProductGroup","name":"Shirt","hasVariant":[
          {"size":"M","hasMeasurement":[
             {"valueReference":"WearableMeasurementChestOrBust","unitCode":"CMT","value":108},
             {"valueReference":"WearableMeasurementSleeve","unitCode":"CMT","value":61}]},
          {"size":"M","hasMeasurement":{"valueReference":"WearableMeasurementSleeve","unitCode":"CMT","value":68}}
        ]}
        """)
        let chart = try #require(info.sizeChartSections.first?.chart)
        #expect(chart.warnings.contains(.conflictingValuesSuspended(.sleeveLength)))
        #expect(chart.sizes.first?.values[.sleeveLength] == nil)
        #expect(chart.sizes.first?.values[.chest]?.cm == 108)
    }

    @Test func productValueCannotBeAssignedToMultipleSizes() {
        let info = product("""
        {"@type":"Product","name":"Shirt","size":["S","M"],
         "hasMeasurement":{"valueReference":"WearableMeasurementChestOrBust","unitCode":"CMT","value":108}}
        """)
        #expect(info.sizeChartSections.isEmpty)
    }

    @Test func explicitBodyCaptionPreventsFlatLayConversion() throws {
        let html = """
        <table><caption>Vücut ölçüleri (cm)</caption>
        <tr><th>Beden</th><th>XS</th><th>S</th></tr>
        <tr><td>Bel</td><td>52</td><td>54</td></tr>
        <tr><td>Basen</td><td>80</td><td>84</td></tr></table>
        """
        let chart = try #require(HTMLSizeTables.sections(in: html).first?.chart)
        #expect(chart.kind == .body)
        #expect(chart.sizes[0].values[.waist]?.cm == 52)
        #expect(chart.sizes[0].values[.hip]?.cm == 80)
    }

    @Test func explicitlyDoubledRowIsNeverDoubledAgain() throws {
        let chart = SizeChartParser().parse("""
        Ürün ölçüleri (cm)
        Beden S M
        1/2 Göğüs 50 52
        Bel 40 42
        """)
        let first = try #require(chart.sizes.first)
        #expect(first.values[.chest]?.cm == 100)
        #expect(first.values[.waist]?.cm == 80)
        #expect(chart.plausibilityChecked() == chart)
    }
}
