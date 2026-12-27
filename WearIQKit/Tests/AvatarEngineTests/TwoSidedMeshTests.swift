import Testing
@testable import AvatarEngine

/// Cloth seen from inside (through a neckline, up a sleeve or a hem) needs faces of its
/// own there, lit from that side.
@Suite struct TwoSidedMeshTests {
    let triangle: Mesh = {
        var m = Mesh()
        m.positions = [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0)]
        m.indices = [0, 1, 2]
        m.strain = [0.1, 0.2, 0.3]
        m.tones = [.fits, .tight, .loose]
        m.toneWeight = [0, 0.5, 1]
        m.sway = [0, 0.4, 0.8]
        m.computeNormals()
        return m
    }()

    @Test func addsAFaceWoundAndLitTheOtherWay() {
        let both = triangle.twoSided
        #expect(both.indices.count == 6)
        #expect(both.positions.count == 6)
        func facing(_ first: Int) -> Vec3 {
            let p = (first..<(first + 3)).map { both.positions[Int(both.indices[$0])] }
            return (p[1] - p[0]).cross(p[2] - p[0]).normalized
        }
        #expect(facing(0).dot(facing(3)) < -0.99)
        for k in 0..<6 { #expect(both.normals[Int(both.indices[k])].dot(facing(k - k % 3)) > 0.99) }
    }

    @Test func theInsideKeepsColourAndSway() {
        let both = triangle.twoSided
        #expect(both.strain == triangle.strain + triangle.strain)
        #expect(both.tones == triangle.tones + triangle.tones)
        #expect(both.toneWeight == triangle.toneWeight + triangle.toneWeight)
        #expect(both.sway == triangle.sway + triangle.sway)
    }
}
