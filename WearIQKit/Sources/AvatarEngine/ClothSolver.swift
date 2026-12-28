import Foundation

/// A garment as a triangle mesh settled on the body with extended position-based
/// dynamics (XPBD; Macklin, Müller & Chentanez 2016). The rest shape is the garment as
/// cut. Every mesh edge keeps its cut length as a distance constraint with the fabric's
/// stretch compliance; the vertices across each pair of triangles resist folding into
/// each other (bending, push only: cloth buckles rather than compressing), with a
/// compliance from the drape coefficient. Each vertex carries its share of the fabric's
/// weight. Gravity pulls it down; contacts with the body are resolved along the distance
/// field's gradient with Coulomb friction (it holds until the pull along the body beats
/// the fabric's grip times the press); fabric too close to itself that isn't neighbouring in the mesh is
/// pushed apart, so layers don't pass through each other; and where it hangs from
/// (shoulders, waistband) stays put. What's left stretched past its cut length is the
/// strain; where it presses on the body is the contact.
struct TriangleCloth {
    var positions: [Vec3]
    let rest: [Vec3]
    let indices: [UInt32]
    /// Per vertex after draping: stretch past the cut, as a fraction.
    private(set) var stretch: [Float] = []
    /// Per vertex after draping: resting on the body.
    private(set) var contact: [Bool] = []
    /// Per vertex after draping: distance from the skin, metres (0 where touching).
    private(set) var gap: [Float] = []
    /// Positions while it falls and settles, when asked for (`Motion.recordEvery`).
    private(set) var frames: [[Vec3]] = []
    /// Per vertex, the axis of the body part it goes round (straight up for the torso
    /// and trouser legs, along the arm for a sleeve). Only edges running round that
    /// axis count towards `stretch`: tightness pulls fabric round the body, while its
    /// own weight stretches it along the axis, which is no tightness.
    var axes: [Vec3] = []

    /// How the garment is put on.
    struct Motion {
        /// Raised this far above where it ends up, then let go: it falls onto the body
        /// under gravity, swings and settles. 0 settles it in place.
        var lift: Float = 0
        /// Which way each vertex is raised (unit vectors), when not straight up: sleeves
        /// go up their arm, so a sleeve round a raised arm isn't lifted into it.
        var directions: [Vec3]? = nil
        /// Simulated steps of 1/60 s.
        var steps = 18
        /// Velocity kept per step. Air drag on a garment is small; the heavy default
        /// settles quickly without showing the motion.
        var damping: Float = 0.6
        /// Steps over which the held parts (shoulders, waistband) are lowered into place.
        var lowering = 0
        /// Keep every n-th step's positions in `frames`; 0 keeps none.
        var recordEvery = 0

        static let settle = Motion()
        /// Dropped from 8 cm up, over two seconds, recorded at 30 frames a second.
        static let dressing = Motion(lift: 0.08, steps: 120, damping: 0.985, lowering: 24, recordEvery: 2)
    }

    private struct Link { let a: Int, b: Int, length: Float }
    private let edges: [Link]
    private let bends: [Link]
    /// Vertex area (a third of each triangle around it), m².
    private let area: [Float]
    /// Vertices one or two edges away, which may sit close without colliding.
    private let nearby: [Set<Int>]
    private let meanEdge: Float
    /// Mesh edges where two pattern pieces are sewn together (vertex pairs).
    private(set) var seamEdges: [(Int, Int)] = []

    /// `panels`, when given, names the pattern piece of each triangle: the garment is
    /// then sewn from flat pieces. Inside a piece the fabric's bending rests flat (the
    /// distance across two triangles laid open), as cloth cut from a flat bolt does, so
    /// it hangs and folds under its weight instead of keeping the moulded shape it was
    /// cut in; a seam keeps the angle it was sewn at (a sleeve set into its armhole, the
    /// side of a trouser leg). Lengths stay as cut.
    init(_ mesh: Mesh, panels: [Int]? = nil) {
        positions = mesh.positions
        rest = mesh.positions
        indices = mesh.indices
        var edgeTriangles: [Int: [Int]] = [:]
        var area = [Float](repeating: 0, count: mesh.positions.count)
        for t in stride(from: 0, to: indices.count - 2, by: 3) {
            for e in 0..<3 {
                let a = Int(indices[t + e]), b = Int(indices[t + (e + 1) % 3])
                edgeTriangles[min(a, b) << 32 | max(a, b), default: []].append(t)
            }
            let a = Int(indices[t]), b = Int(indices[t + 1]), c = Int(indices[t + 2])
            let third = (mesh.positions[b] - mesh.positions[a]).cross(mesh.positions[c] - mesh.positions[a]).length / 6
            area[a] += third; area[b] += third; area[c] += third
        }
        var edges: [Link] = [], bends: [Link] = []
        var ring = [Set<Int>](repeating: [], count: mesh.positions.count)
        let rest = mesh.positions, indices = mesh.indices
        // In a fixed order: dictionary order changes from run to run, and the order the
        // constraints are solved in moves the result a little.
        var seams: [(Int, Int)] = []
        for (key, triangles) in edgeTriangles.sorted(by: { $0.key < $1.key }) {
            let a = key >> 32, b = key & 0xFFFF_FFFF
            edges.append(Link(a: a, b: b, length: (rest[a] - rest[b]).length))
            ring[a].insert(b); ring[b].insert(a)
            guard triangles.count == 2 else { continue }
            let opposite: [Int] = triangles.map { (t: Int) -> Int in
                let corners: [Int] = [Int(indices[t]), Int(indices[t + 1]), Int(indices[t + 2])]
                return corners.first { $0 != a && $0 != b } ?? a
            }
            if let panels {
                guard panels[triangles[0] / 3] == panels[triangles[1] / 3] else {
                    // A seam holds the angle it was sewn at (the seam allowance stiffens
                    // it): a free hinge there let a trouser leg fold flat at its seams.
                    seams.append((a, b))
                    bends.append(Link(a: opposite[0], b: opposite[1], length: (rest[opposite[0]] - rest[opposite[1]]).length))
                    continue
                }
                bends.append(Link(a: opposite[0], b: opposite[1],
                                  length: Self.unfolded(rest[a], rest[b], rest[opposite[0]], rest[opposite[1]])))
            } else {
                bends.append(Link(a: opposite[0], b: opposite[1], length: (rest[opposite[0]] - rest[opposite[1]]).length))
            }
        }
        seamEdges = seams
        self.edges = edges
        self.bends = bends
        self.area = area
        nearby = ring.indices.map { i in ring[i].reduce(into: ring[i]) { $0.formUnion(ring[$1]) } }
        meanEdge = edges.isEmpty ? 0.01 : edges.reduce(0) { $0 + $1.length } / Float(edges.count)
    }

    /// The distance between `c` and `d`, the far corners of triangles (a, b, c) and
    /// (a, b, d), when the two are laid flat on either side of their shared edge.
    static func unfolded(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3) -> Float {
        let l = (b - a).length
        guard l > 1e-7 else { return (c - d).length }
        func place(_ p: Vec3) -> (Float, Float) {
            let ap = (p - a).length, bp = (p - b).length
            let x = (ap * ap - bp * bp + l * l) / (2 * l)
            return (x, max(0, ap * ap - x * x).squareRoot())
        }
        let (xc, yc) = place(c), (xd, yd) = place(d)
        let dx = xc - xd, dy = yc + yd
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Settles the cloth on the body. `pinned` vertices don't fall or get pulled, but are
    /// still pushed out of the body.
    /// `exact`, when given, is the same field as `body` without approximation, for
    /// measuring the final contact.
    mutating func drape(body: (Vec3) -> Float, exact: ((Vec3) -> Float)? = nil, fabric: Fabric, pinned: [Bool],
                        motion: Motion = .settle, iterations: Int = 4) {
        let steps = motion.steps
        let thickness = fabric.thickness
        let dt: Float = 1.0 / 60
        let gravity = Vec3(0, -9.81 * dt * dt, 0)
        // Inverse masses: each vertex carries the fabric over its area.
        let kgPerM2 = fabric.density / 1000
        let inverseMass = positions.indices.map { i -> Float in
            pinned[i] ? 0 : 1 / max(1e-7, kgPerM2 * max(area[i], 1e-6))
        }
        let free = inverseMass.filter { $0 > 0 }
        let typicalW = free.isEmpty ? 1 : free.reduce(0, +) / Float(free.count)
        // Compliances (inverse stiffness, m/N). Stretch: a fabric that gives more under
        // the same pull is softer; under a garment's own weight both are nearly rigid, so
        // the stretch that remains comes from the body pushing out the cut. Bending:
        // chosen so a step's correction is the share 0.1 + 0.5·drape of a rigid one at
        // this mesh's typical mass, so stiff fabrics keep their shape and fluid ones fold.
        let stretchCompliance = fabric.stretchLimit * 0.02
        let bendShare: Float = 0.1 + 0.5 * fabric.drape
        let bendCompliance = 2 * typicalW * (1 - bendShare) / bendShare * dt * dt
        var velocity = [Vec3](repeating: Vec3(0, 0, 0), count: positions.count)
        var touching = [Bool](repeating: false, count: positions.count)
        var normal = [Vec3](repeating: Vec3(0, 0, 0), count: positions.count)
        // How far each vertex was pushed out of what it rests on during this step: the
        // normal force friction is proportional to.
        var depth = [Float](repeating: 0, count: positions.count)
        var stretchLambda = [Float](repeating: 0, count: edges.count)
        var bendLambda = [Float](repeating: 0, count: bends.count)

        func solve(_ links: [Link], compliance: Float, lambda: inout [Float], pushOnly: Bool) {
            let alpha = compliance / (dt * dt)
            for k in links.indices {
                let l = links[k]
                let d = positions[l.b] - positions[l.a]
                let len = d.length
                guard len > 1e-6, !(pushOnly && len > l.length) else { continue }
                let wa = inverseMass[l.a], wb = inverseMass[l.b]
                guard wa + wb > 0 else { continue }
                let c = len - l.length
                let dLambda = (-c - alpha * lambda[k]) / (wa + wb + alpha)
                lambda[k] += dLambda
                let n = d * (1 / len)
                positions[l.a] = positions[l.a] - n * (dLambda * wa)
                positions[l.b] = positions[l.b] + n * (dLambda * wb)
            }
        }
        // Long-range attachments (Kim, Chentanez & Müller 2012): every free vertex stays
        // within its rest distance of the nearest held vertex, so the fabric can't creep
        // longer under its own weight, as a real one doesn't.
        let held = positions.indices.filter { pinned[$0] }
        var tethers = [(anchor: Int, length: Float)?](repeating: nil, count: positions.count)
        if !held.isEmpty {
            for i in positions.indices where !pinned[i] {
                var best = held[0], bestD = Float.greatestFiniteMagnitude
                for j in held {
                    let d = (rest[i] - rest[j]).length
                    if d < bestD { best = j; bestD = d }
                }
                tethers[i] = (best, bestD)
            }
        }
        func collide() {
            for i in positions.indices {
                if let tether = tethers[i] {
                    let d = positions[i] - positions[tether.anchor]
                    let len = d.length
                    if len > tether.length { positions[i] = positions[tether.anchor] + d * (tether.length / len) }
                }
                if positions[i].y < thickness {
                    depth[i] += thickness - positions[i].y
                    positions[i].y = thickness
                    touching[i] = true
                    normal[i] = Vec3(0, 1, 0)
                }
                let d = body(positions[i]) - thickness
                guard d < 0 else { continue }
                let g = gradient(body, at: positions[i])
                positions[i] = positions[i] - g * d
                depth[i] -= d
                touching[i] = true
                normal[i] = g
            }
        }
        // Fabric against itself: a spatial hash with cells the size of the minimum
        // distance; pairs closer than it that aren't mesh neighbours are pushed apart.
        // The hash is a flat table (counting sort of the vertices by cell hash) rebuilt
        // each step, rather than a dictionary of arrays, which allocated thousands of
        // buckets a step; the cheap distance test comes before the neighbour lookup.
        let selfDistance = 0.5 * meanEdge
        let inverseSelf = 1 / selfDistance
        var tableSize = 1
        while tableSize < 2 * max(1, positions.count) { tableSize <<= 1 }
        let mask = tableSize - 1
        var bucketStart = [Int32](repeating: 0, count: tableSize + 1)
        var bucketFill = [Int32](repeating: 0, count: tableSize)
        var sortedVertices = [Int32](repeating: 0, count: positions.count)
        var vertexCell = [SIMD3<Int32>](repeating: .zero, count: positions.count)
        @inline(__always) func hash(_ c: SIMD3<Int32>) -> Int {
            let h = (Int(c.x) &* 73_856_093) ^ (Int(c.y) &* 19_349_663) ^ (Int(c.z) &* 83_492_791)
            return h & mask
        }
        func separate() {
            for k in bucketStart.indices { bucketStart[k] = 0 }
            for i in positions.indices {
                let p = positions[i]
                let c = SIMD3(Int32((p.x * inverseSelf).rounded(.down)), Int32((p.y * inverseSelf).rounded(.down)),
                              Int32((p.z * inverseSelf).rounded(.down)))
                vertexCell[i] = c
                bucketStart[hash(c) + 1] += 1
            }
            for k in 0..<tableSize { bucketStart[k + 1] += bucketStart[k] }
            for k in 0..<tableSize { bucketFill[k] = bucketStart[k] }
            for i in positions.indices {
                let h = hash(vertexCell[i])
                sortedVertices[Int(bucketFill[h])] = Int32(i)
                bucketFill[h] += 1
            }
            var visited = [Int](repeating: -1, count: 27)
            for i in positions.indices {
                let c = vertexCell[i]
                var seen = 0
                for dx: Int32 in -1...1 {
                    for dy: Int32 in -1...1 {
                        for dz: Int32 in -1...1 {
                            let h = hash(c &+ SIMD3(dx, dy, dz))
                            // Two neighbouring cells can share a hash: visit it once.
                            var again = false
                            for v in 0..<seen where visited[v] == h { again = true; break }
                            guard !again else { continue }
                            visited[seen] = h
                            seen += 1
                            for slot in Int(bucketStart[h])..<Int(bucketStart[h + 1]) {
                                let j = Int(sortedVertices[slot])
                                guard j > i else { continue }
                                let d = positions[j] - positions[i]
                                let len = d.length
                                guard len < selfDistance, len > 1e-7, !nearby[i].contains(j) else { continue }
                                let wa = inverseMass[i], wb = inverseMass[j]
                                guard wa + wb > 0 else { continue }
                                let push = d * ((selfDistance - len) / len / (wa + wb))
                                positions[i] = positions[i] - push * wa
                                positions[j] = positions[j] + push * wb
                            }
                        }
                    }
                }
            }
        }
        func project() {
            solve(edges, compliance: stretchCompliance, lambda: &stretchLambda, pushOnly: false)
            solve(bends, compliance: bendCompliance, lambda: &bendLambda, pushOnly: true)
            collide()
        }
        func resetLambdas() {
            for k in stretchLambda.indices { stretchLambda[k] = 0 }
            for k in bendLambda.indices { bendLambda[k] = 0 }
        }

        // Raised to start with; the held parts come down with the hands putting it on.
        let lifts = positions.indices.map { i -> Vec3 in
            let d = motion.directions.map { $0.indices.contains(i) ? $0[i] : Vec3(0, 1, 0) } ?? Vec3(0, 1, 0)
            return d * motion.lift
        }
        if motion.lift > 0 { positions = positions.indices.map { positions[$0] + lifts[$0] } }
        frames = []
        collide()
        if motion.recordEvery > 0 { frames.append(positions) }
        for step in 0..<steps {
            let start = positions
            if motion.lift > 0 {
                let f = motion.lowering > 0 ? min(1, Float(step + 1) / Float(motion.lowering)) : 1
                let eased = f * f * (3 - 2 * f)
                for i in positions.indices where pinned[i] { positions[i] = rest[i] + lifts[i] * (1 - eased) }
            }
            touching = [Bool](repeating: false, count: positions.count)
            resetLambdas()
            for k in depth.indices { depth[k] = 0 }
            for i in positions.indices where !pinned[i] {
                positions[i] = positions[i] + velocity[i] * dt + gravity
            }
            for _ in 0..<iterations { project() }
            separate()
            collide()
            for i in positions.indices {
                // Coulomb friction (as in Macklin et al. 2014, "Unified particle physics"):
                // of the slide along the body this step, up to μ times the depth pushed
                // out is undone, all of it when that covers it, so cloth holds where the
                // pull along is under μ times the press and slides where it's more.
                if touching[i], !pinned[i] {
                    let n = normal[i]
                    let moved = positions[i] - start[i]
                    let along = moved - n * moved.dot(n)
                    let length = along.length
                    if length > 0 { positions[i] = positions[i] - along * min(1, fabric.friction * depth[i] / length) }
                }
                var v = (positions[i] - start[i]) * (1 / dt)
                if touching[i] {
                    // Motion into the body is gone.
                    let n = normal[i]
                    v = v - n * min(0, v.dot(n))
                }
                velocity[i] = v * motion.damping
            }
            if motion.recordEvery > 0, (step + 1) % motion.recordEvery == 0 { frames.append(positions) }
        }
        // At rest: let the constraints settle what the last steps' weight left unresolved,
        // still against the body: settled without it, fabric pulled round the body sinks
        // into the skin, and the skin shows through.
        resetLambdas()
        for _ in 0..<8 {
            for _ in 0..<iterations { project() }
            touching = [Bool](repeating: false, count: positions.count)
            collide()
        }
        if motion.recordEvery > 0 { frames.append(positions) }
        // Resting on the body: pushed back out of it just now, or lying within 1.5 mm of it.
        let clearance = positions.indices.map { i -> Float in
            (exact.map { $0(positions[i]) } ?? body(positions[i])) - thickness
        }
        contact = positions.indices.map { touching[$0] || clearance[$0] < 0.0015 }
        gap = positions.indices.map { contact[$0] ? 0 : max(0, clearance[$0]) }

        // The most stretched edge at each vertex: a garment pulled round the body
        // stretches across, not along, so edges running along the part's axis (within
        // about 65° of it) are left out: a sleeve or leg hanging from the shoulder or seat
        // pulls its diagonal edges too.
        var most = [Float](repeating: 0, count: positions.count)
        for l in edges where l.length > 1e-6 {
            if axes.count == positions.count {
                let along = abs((rest[l.a] - rest[l.b]).normalized.dot(axes[l.a]))
                if along > 0.42 { continue }
            }
            let e = max(0, (positions[l.a] - positions[l.b]).length / l.length - 1)
            most[l.a] = max(most[l.a], e); most[l.b] = max(most[l.b], e)
        }
        stretch = most
    }
}
