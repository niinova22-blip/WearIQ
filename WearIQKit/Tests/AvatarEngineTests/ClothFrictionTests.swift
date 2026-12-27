import Foundation
import Testing
@testable import AvatarEngine

/// A small patch of cloth on an inclined plane: Coulomb friction holds it where the
/// slope is gentler than the friction angle (tan θ < μ) and lets it slide, gathering
/// speed, where it's steeper.
@Suite struct ClothFrictionTests {
    /// How far the patch's centre has moved after one second on a slope of `degrees`.
    func slid(degrees: Float, friction: Float) -> Float {
        let angle = degrees * .pi / 180
        let origin = Vec3(0, 3, 0)
        let up = Vec3(sin(angle), cos(angle), 0)      // the plane's normal
        let down = Vec3(cos(angle), -sin(angle), 0)   // steepest descent
        var fabric = Fabric.cottonShirting
        fabric.friction = friction
        var mesh = Mesh()
        let n = 6
        for i in 0..<n {
            for j in 0..<n {
                mesh.positions.append(origin + up * fabric.thickness + down * (Float(i) * 0.014)
                                      + Vec3(0, 0, Float(j) * 0.014))
            }
        }
        for i in 0..<(n - 1) {
            for j in 0..<(n - 1) {
                let a = UInt32(i * n + j), b = a + 1, c = a + UInt32(n), d = c + 1
                mesh.indices += [a, b, c, b, d, c]
            }
        }
        var cloth = TriangleCloth(mesh)
        var motion = TriangleCloth.Motion.settle
        motion.steps = 60
        motion.damping = 1
        cloth.drape(body: { up.dot($0 - origin) }, fabric: fabric,
                    pinned: [Bool](repeating: false, count: mesh.positions.count), motion: motion)
        let moved = zip(cloth.positions, mesh.positions).reduce(Float(0)) { $0 + ($1.0 - $1.1).dot(down) }
        return moved / Float(mesh.positions.count)
    }

    @Test func holdsOnAGentleSlope() {
        // tan 15° = 0.27, under μ = 0.5.
        #expect(slid(degrees: 15, friction: 0.5) < 0.005)
    }

    @Test func slidesDownASteepSlope() {
        // tan 45° = 1: it accelerates at g (sin θ − μ cos θ) = 3.5 m/s², 1.7 m in a second.
        let distance = slid(degrees: 45, friction: 0.5)
        #expect(distance > 1.4)
        #expect(distance < 2.1)
    }

    @Test func gripSlowsTheSlide() {
        #expect(slid(degrees: 45, friction: 0.7) < slid(degrees: 45, friction: 0.3) - 0.4)
    }
}
