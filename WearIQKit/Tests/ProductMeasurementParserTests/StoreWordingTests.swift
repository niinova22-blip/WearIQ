import Testing
@testable import ProductMeasurementParser
import WearIQCore

/// Headings as stores write them: Turkish trade words that look like another measurement,
/// and the languages imported labels come in.
@Suite struct StoreWordingTests {
    private func dimension(_ heading: String) -> GarmentDimension? {
        SizeChartParser.dimension(for: SizeChartParser.fold(heading))
    }

    @Test(arguments: ["Koltuk Altı", "Koltuk altı genişliği", "Koltukaltı (cm)", "Pit to pit", "Armpit to armpit"])
    func armpitWidthIsTheChest(heading: String) {
        #expect(dimension(heading) == .chest)
    }

    @Test(arguments: ["Kol Evi", "Kolevi derinliği", "Armhole", "Kol Ağzı", "Kol oyuntusu"])
    func armholeAndCuffAreNotSleeveLength(heading: String) {
        #expect(dimension(heading) == nil)
    }

    @Test func sleeveLengthStillReads() {
        for heading in ["Kol Boyu", "Kol", "Sleeve length", "Ärmellänge", "Longueur de manche", "Largo de manga"] {
            #expect(dimension(heading) == .sleeveLength, "\(heading)")
        }
    }

    @Test(arguments: [("Brustweite", GarmentDimension.chest), ("Tour de poitrine", .chest), ("Pecho", .chest),
                      ("Taillenweite", .waist), ("Tour de taille", .waist), ("Cintura", .waist),
                      ("Hüftweite", .hip), ("Tour de hanches", .hip), ("Cadera", .hip),
                      ("Schulterbreite", .shoulderWidth), ("Largeur d'épaules", .shoulderWidth),
                      ("Innenbeinlänge", .inseam), ("Entrejambe", .inseam),
                      ("Länge", .bodyLength), ("Longueur", .bodyLength)])
    func importedLabels(heading: String, expected: GarmentDimension) {
        #expect(dimension(heading) == expected)
    }

    /// "Taille" alone is French for size: it must not be read as the waist.
    @Test func frenchSizeColumnIsNotTheWaist() {
        #expect(dimension("Taille") == nil)
    }
}
