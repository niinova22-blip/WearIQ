import Testing
@testable import AvatarEngine

@Suite struct PrintMappingTests {
    @Test func frontCentreStartsThePattern() {
        #expect(abs(PrintMapping.uv(Vec3(0, 0, 0.15)).x) < 1e-5)
    }

    /// No seam: the two sides of the back's centre line read the same place.
    @Test func backCentreHasNoSeam() {
        let left = PrintMapping.uv(Vec3(0.001, 1, -0.15)), right = PrintMapping.uv(Vec3(-0.001, 1, -0.15))
        #expect(abs(left.x - right.x) < 0.01)
    }

    /// A quarter turn at the reference radius is that much cloth, in tiles.
    @Test func distanceRoundTheBodyIsInRealUnits() {
        let side = PrintMapping.uv(Vec3(0.2, 0, 0))
        let cloth: Float = .pi / 2 * PrintMapping.radius
        #expect(abs(side.x - cloth / PrintMapping.tile) < 1e-5)
    }

    /// Image rows run downwards, heights upwards.
    @Test func upOnTheBodyIsUpInThePicture() {
        #expect(PrintMapping.uv(Vec3(0, 1.3, 0.15)).y < PrintMapping.uv(Vec3(0, 1.0, 0.15)).y)
        #expect(abs(PrintMapping.uv(Vec3(0, PrintMapping.tile, 0.15)).y + 1) < 1e-5)
    }
}
