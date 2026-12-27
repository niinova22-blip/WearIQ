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
}
