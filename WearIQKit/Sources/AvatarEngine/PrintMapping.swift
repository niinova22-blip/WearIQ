import Foundation

/// Where each point of a top or dress reads the fabric's printed pattern: once round the
/// body from the front, mirrored left to right (so there is no seam down the back), and
/// straight down. The RealityKit shader (AvatarShaders.metal, `avatarPrint`) computes
/// the same from the model position: change both together.
public enum PrintMapping {
    /// The width and height of fabric one copy of the pattern covers, metres: about what
    /// the middle of a torso photo shows.
    public static let tile: Float = 0.24
    /// The radius distances round the body are measured at, metres.
    public static let radius: Float = 0.15

    /// In tiles; the texture repeats mirrored.
    public static func uv(_ p: Vec3) -> SIMD2<Float> {
        SIMD2(abs(atan2(p.x, p.z)) * radius / tile, -p.y / tile)
    }
}
