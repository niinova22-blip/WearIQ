import Foundation
import Testing
@testable import ProductMeasurementParser
import WearIQCore

@Suite struct SizeTableParsingBugTests {
    @Test func cellsWithUnitsAndSpacedRanges() throws {
        let sections = HTMLSizeTables.sections(fromGrid: [
            ["Beden", "Göğüs", "Bel"],
            ["S", "96 cm", "80 - 84"],
            ["M", "100 cm", "84–88"],
        ])
        let chart = try #require(sections.first).chart
        #expect(chart.sizes.map(\.label) == ["S", "M"])
        #expect(chart.sizes.first?.values[.chest]?.cm == 96)
        #expect(chart.sizes.first?.values[.waist]?.cm == 82)
        #expect(chart.sizes.last?.values[.waist]?.cm == 86)
    }

    @Test func oneColumnTrouserTableIsNotReadUnderTheTShirtHeader() throws {
        let sections = HTMLSizeTables.sections(fromGrid: [
            ["Beden", "Göğüs", "Boy"],
            ["S", "100", "68"],
            ["M", "106", "70"],
            ["Beden", "Bel"],
            ["S", "78"],
            ["M", "82"],
        ])
        #expect(sections.count == 2)
        let top = try #require(sections.first).chart
        #expect(top.sizes.map(\.label) == ["S", "M"])
        #expect(top.sizes.last?.values[.chest]?.cm == 106)
        #expect(top.sizes.last?.values[.waist] == nil)
        #expect(sections.last?.chart.sizes.last?.values[.waist]?.cm == 82)
    }

    @Test func oneColumnNumericTrouserTableIsRead() throws {
        let chart = try #require(HTMLSizeTables.sections(fromGrid: [["Beden", "Bel"], ["30", "78"], ["32", "83"]]).first).chart
        #expect(chart.sizes.map(\.label) == ["30", "32"])
        #expect(chart.sizes.last?.values[.waist]?.cm == 83)
    }

    @Test func rowsOfAnUnreadableTableAreNotAddedToTheOneAbove() throws {
        let sections = HTMLSizeTables.sections(fromGrid: [
            ["Beden", "Göğüs", "Bel"],
            ["S", "96", "80"],
            ["Beden", "Ayak"],
            ["M", "25"],
        ])
        #expect(sections.first?.chart.sizes.map(\.label) == ["S"])
    }

    @Test func secondHeaderInPageTextStartsAnotherTable() throws {
        let text = """
        Tişört
        Beden S M L
        Göğüs 100 106 112
        Pantolon
        Beden S M L
        Bel 76 80 84
        Kalça 96 100 104
        """
        let sections = SizeChartParser().parseSections(text)
        #expect(sections.count == 2)
        #expect(sections.first?.chart.sizes.first?.values[.waist] == nil)
        #expect(sections.last?.title == "Pantolon")
        #expect(SizeChartParser().parse(text).sizes.first?.values[.waist] == nil)
    }

    private func section(_ title: String?, _ grid: [[String]]) throws -> SizeChartSection {
        var s = try #require(HTMLSizeTables.sections(fromGrid: grid).first)
        s.title = title ?? s.title
        return s
    }

    @Test func trouserTableIsNotAcceptedForATShirt() throws {
        let trousers = try section(nil, [["Beden", "Bel", "Kalça"], ["S", "76", "96"], ["M", "80", "100"]])
        #expect(SizeTableReader.best([trousers], fit: nil, category: .tshirt, audience: nil) == nil)
        #expect(SizeTableReader.best([trousers], fit: nil, category: .pants, audience: nil) == trousers)

        var info = ProductInfo()
        info.name = "Basic Tişört"
        info.category = .tshirt
        info.availableSizes = ["S", "M"]
        info.sizeChartSections = [trousers]
        let made = try #require(ProductSpec.make(from: info))
        #expect(made.source == .standard)
    }

    @Test func tShirtTableIsNotAcceptedForTrousers() throws {
        let tee = try section(nil, [["Beden", "Göğüs", "Bel", "Boy"], ["S", "100", "96", "68"], ["M", "106", "102", "70"]])
        #expect(SizeTableReader.best([tee], fit: nil, category: .pants, audience: nil) == nil)
        #expect(SizeTableReader.best([tee], fit: nil, category: .tshirt, audience: nil) == tee)
        let titled = try section("Pantolon", [["Beden", "Göğüs", "Bel"], ["S", "92", "76"], ["M", "98", "82"]])
        #expect(SizeTableReader.best([titled], fit: nil, category: .tshirt, audience: nil) == nil)
    }

    private func chest(_ grid: [[String]], _ label: String = "M") throws -> Double {
        let chart = try #require(HTMLSizeTables.sections(fromGrid: grid).first).chart
        return try #require(chart.sizes.first { $0.label == label }?.values[.chest]).cm.rounded()
    }

    @Test func quotationMarksAreNotInches() {
        let chart = SizeChartParser().parse("""
        "Slim Fit" (cm)
        Beden S M L
        Göğüs 96 100 104
        """)
        #expect(chart.unit == .cm)
        #expect(chart.sizes.first?.values[.chest]?.cm == 96)
    }

    @Test func inchColumnsAreConverted() throws {
        #expect(try chest([["Beden", "Göğüs (inç)", "Bel (inç)"], ["S", "36", "30"], ["M", "38", "32"]]) == 97)
        #expect(try chest([["Beden", "Göğüs (\")", "Bel (\")"], ["S", "36", "30"], ["M", "38", "32"]]) == 97)
        #expect(try chest([["Beden", "Göğüs", "Bel"], ["S", "36\"", "30\""], ["M", "38\"", "32\""]]) == 97)
    }

    @Test func inchNamedInTheCornerCellIsConverted() throws {
        #expect(try chest([["Ölçüler inç", "Göğüs", "Bel"], ["S", "36", "30"], ["M", "38", "32"]]) == 97)
    }

    @Test func unitToggleDoesNotConvertCentimetresAgain() throws {
        #expect(try chest([["cm / inch", "Göğüs", "Bel"], ["S", "92", "76"], ["M", "98", "82"]]) == 98)
        #expect(try chest([["cm / inch", "Göğüs", "Bel"], ["S", "36", "30"], ["M", "38", "32"]]) == 97)
        let chart = SizeChartParser().parse("cm | inch\nBeden S M L\nGöğüs 96 100 104")
        #expect(chart.sizes.first?.values[.chest]?.cm == 96)
    }

    @Test func eachColumnHasItsOwnUnit() throws {
        let chart = try #require(HTMLSizeTables.sections(fromGrid: [
            ["Beden", "Göğüs (cm)", "Bel (inch)"], ["S", "92", "30"], ["M", "98", "32"],
        ]).first).chart
        #expect(chart.sizes.last?.values[.chest]?.cm == 98)
        #expect(chart.sizes.last?.values[.waist]?.cm.rounded() == 81)
        let rows = SizeChartParser().parse("Beden S M L\nGöğüs (cm) 96 100 104\nBel (inç) 30 32 34")
        #expect(rows.sizes.first?.values[.chest]?.cm == 96)
        #expect(rows.sizes.first?.values[.waist]?.cm.rounded() == 76)
    }

    @Test func bothUnitsSideBySideAgree() throws {
        let chart = try #require(HTMLSizeTables.sections(fromGrid: [
            ["Beden", "Göğüs (cm)", "Göğüs (inch)"], ["S", "92", "36"], ["M", "96.5", "38"],
        ]).first).chart
        #expect(chart.sizes.last?.values[.chest]?.cm.rounded() == 97)
    }
}
