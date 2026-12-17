/// Sparse luma and edge checks for the camera's upright BGRA stream.
/// Thresholds are provisional. A low-detail scene can also be out of focus.
public enum FrameQuality: Sendable {
    case dark, washedOut, lowDetail

    public static func issue(bgra: UnsafeRawBufferPointer, width: Int, height: Int,
                             bytesPerRow: Int) -> Self? {
        guard width >= 32, height >= 32, bytesPerRow > 0,
              width <= bytesPerRow / 4, height <= bgra.count / bytesPerRow else { return nil }
        func luma(_ offset: Int) -> Int {
            (Int(bgra[offset]) + 2 * Int(bgra[offset + 1]) + Int(bgra[offset + 2])) / 4
        }
        let dx = max(1, width / 480), dy = max(1, height / 800)
        var dark = 0, bright = 0, edges = 0, samples = 0
        for y in stride(from: height / 10, to: height - height / 10, by: max(1, height / 80)) {
            for x in stride(from: width / 6, to: width - width / 6, by: max(1, width / 64)) {
                let index = y * bytesPerRow + 4 * x
                let v = luma(index)
                samples += 1
                if v < 35 { dark += 1 }
                if v > 245 { bright += 1 }
                if abs(v - luma(index + 4 * dx)) + abs(v - luma(index + bytesPerRow * dy)) >= 18 {
                    edges += 1
                }
            }
        }
        if dark * 100 > 94 * samples { return .dark }
        if bright * 100 > 94 * samples { return .washedOut }
        return edges * 1000 < samples ? .lowDetail : nil
    }
}
