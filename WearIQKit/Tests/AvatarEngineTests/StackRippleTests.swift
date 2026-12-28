import Testing
@testable import AvatarEngine

/// The bunching of extra length at hems and cuffs is drawn by pushing mesh vertices out,
/// so the mesh has to be fine enough to carry it: vertices a cell apart, joined by flat
/// faces, must still trace the ripple, wherever they fall on it.
@Suite struct StackRippleTests {
    @Test(arguments: [Avatar.Detail.standard.garment, Avatar.Detail.preview.garment])
    func theMeshCarriesTheRipple(cell: Float) {
        let length: Float = 0.09
        func ripple(_ along: Float) -> Float { BodyModel.stackRipple(along: along, length: length, cell: cell) }
        var worst: Float = 0
        for phase in stride(from: Float(0), to: 1, by: 0.1) {
            var a = phase * cell
            while a + cell <= length {
                for t in stride(from: Float(0), through: 1, by: 0.1) {
                    let flat = ripple(a) * (1 - t) + ripple(a + cell) * t
                    worst = max(worst, abs(flat - ripple(a + t * cell)))
                }
                a += cell
            }
        }
        // The ripple stands 7 mm proud.
        #expect(worst < 0.0013)
        #expect(ripple(0) > 0.006)
    }
}
