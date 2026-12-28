import Foundation
import Testing
@testable import BodyMeasurementEngine
import WearIQCore

/// The way from a mask to the model's features, on drawn figures; the girths themselves are
/// checked on simulated people in AvatarEngineTests (`TwoPoseAccuracyTests`).
@Suite struct TwoPoseScanTests {
    static let width = 720, height = 1280

    /// A figure 900 px tall, its hips' column 20 px right of the middle: a head, then a torso
    /// `torso` px wide, drawn as a phone held `roll` degrees off sees it.
    static func figure(torso: Double = 160, roll: Double = 0, top: Double = 200) -> BinaryMask {
        let c = cos(roll * .pi / 180), s = sin(roll * .pi / 180)
        var bits = [Bool](repeating: false, count: width * height)
        for py in 0..<height {
            for px in 0..<width {
                let dx = Double(px) + 0.5 - 360, dy = Double(py) + 0.5 - 640
                let x = dx * c + dy * s + 360, y = dy * c - dx * s + 640
                let half = y < top + 120 ? 40 : torso / 2
                bits[py * width + px] = y >= top && y < top + 900 && abs(x - 380) < half
            }
        }
        return BinaryMask(width: width, height: height, bits: bits)
    }

    /// Joints of that figure, turned with the picture; `facing` the nose's side of the neck.
    static func joints(span: Double = 180, facing: Double = 0, roll: Double = 0) -> [BodyJoint: Point2D] {
        let c = cos(roll * .pi / 180), s = sin(roll * .pi / 180)
        func at(_ x: Double, _ y: Double) -> Point2D {
            let dx = x - 360, dy = y - 640
            return Point2D((360 + dx * c - dy * s) / 720, (640 + dx * s + dy * c) / 1280)
        }
        return [.leftShoulder: at(380 + span / 2, 380), .rightShoulder: at(380 - span / 2, 380), .root: at(380, 632),
                .neck: at(380, 364), .nose: at(380 + facing, 270)]
    }

    static let level = PhoneTilt(pitchDegrees: 0, rollDegrees: 0)

    static func picture(torso: Double = 160, span: Double = 180, facing: Double = 0, tilt: PhoneTilt = level,
                        seconds: Double = 0) -> ScanPicture? {
        ScanPicture(mask: figure(torso: torso), joints: joints(span: span, facing: facing), tilt: tilt, verticalFOVDegrees: 74, seconds: seconds)
    }

    /// Ten facing, twenty while turning, ten side-on.
    static let scan: TwoPoseScan = {
        let front = picture(), side = picture(torso: 110, span: 40, facing: 40)
        let turning = (0..<20).compactMap { i in
            picture(torso: 160 - 2.5 * Double(i), span: 180 * max(0.27, cos(Double(i) / 19 * .pi / 2)), seconds: 1 + 0.1 * Double(i))
        }
        return TwoPoseScan(front: Array(repeating: front, count: 10).compactMap { $0 }, turning: turning,
                           side: Array(repeating: side, count: 10).compactMap { $0 })
    }()

    /// Core Motion's axes: x to the screen's right, y to its top, z out of the screen.
    @Test func tiltFromGravity() throws {
        let standing = try #require(PhoneTilt(gravityX: 0, y: -1, z: 0, camera: .front))
        #expect(standing.pitchDegrees == 0 && standing.rollDegrees == 0)
        // Leaning back against a wall, the screen looks up, and the front camera with it.
        let lean = 10 * Double.pi / 180
        let leaning = try #require(PhoneTilt(gravityX: 0, y: -cos(lean), z: -sin(lean), camera: .front))
        #expect(abs(leaning.pitchDegrees - 10) < 1e-9)
        #expect(abs(try #require(PhoneTilt(gravityX: 0, y: -cos(lean), z: -sin(lean), camera: .back)).pitchDegrees + 10) < 1e-9)
        // The phone turned anticlockwise, seen from its screen: down is towards its left edge,
        // and a person's head towards its right.
        #expect(abs(try #require(PhoneTilt(gravityX: -sin(lean), y: -cos(lean), z: 0, camera: .front)).rollDegrees - 10) < 1e-9)
        #expect(PhoneTilt(gravityX: 0, y: 0, z: 0, camera: .front) == nil)
        #expect(PhoneTilt(gravityX: .nan, y: -1, z: 0, camera: .back) == nil)
        // In g, not in m/s².
        #expect(PhoneTilt(gravityX: 0, y: -9.81, z: 0, camera: .back) == nil)
    }

    @Test func readsTheOutline() throws {
        let p = try #require(Self.picture())
        #expect(p.frame.top == 200.0 / 1280 && p.frame.floor == 1100.0 / 1280)
        #expect(p.frame.edges.count == TwoViewGirthModel.rows.count)
        for e in p.frame.edges {
            let e = try #require(e)
            #expect(abs(e.left * 900 + 80) < 1e-6 && abs(e.right * 900 - 80) < 1e-6)
        }
    }

    /// The picture of a phone held off level, turned upright by its reading, is the level one's.
    @Test(arguments: [-5.0, -2, 3, 5]) func turnsUpright(roll: Double) throws {
        let straight = try #require(Self.picture())
        let p = try #require(ScanPicture(mask: Self.figure(roll: roll), joints: Self.joints(roll: roll),
                                         tilt: PhoneTilt(pitchDegrees: 0, rollDegrees: roll), verticalFOVDegrees: 74, seconds: 0))
        #expect(abs(p.frame.top - straight.frame.top) * 1280 < 2 && abs(p.frame.floor - straight.frame.floor) * 1280 < 2)
        for (a, b) in zip(p.frame.edges, straight.frame.edges) {
            let a = try #require(a), b = try #require(b)
            #expect(abs(a.left - b.left) * 900 < 2 && abs(a.right - b.right) * 900 < 2)
        }
        for (joint, at) in straight.joints { #expect(try #require(p.joints[joint]).distance(to: at) < 1e-9) }
    }

    @Test func unusablePictures() {
        let joints = Self.joints(), mask = Self.figure()
        func picture(_ m: BinaryMask = mask, _ j: [BodyJoint: Point2D] = joints, tilt: PhoneTilt = Self.level, fov: Double = 74, at: Double = 0) -> ScanPicture? {
            ScanPicture(mask: m, joints: j, tilt: tilt, verticalFOVDegrees: fov, seconds: at)
        }
        #expect(picture() != nil)
        #expect(picture(BinaryMask(width: 720, height: 1280, bits: [Bool](repeating: false, count: 720 * 1280))) == nil)
        // Cut by the picture's top or bottom edge.
        #expect(picture(Self.figure(top: -5)) == nil && picture(Self.figure(top: 390)) == nil)
        #expect(picture(mask, joints.filter { $0.key != .root }) == nil)
        #expect(picture(mask, [.root: Point2D(.nan, 0.5)]) == nil)
        #expect(picture(fov: 0) == nil && picture(fov: .nan) == nil && picture(at: .nan) == nil)
        #expect(picture(tilt: PhoneTilt(pitchDegrees: 0, rollDegrees: 90)) == nil)
        #expect(picture(tilt: PhoneTilt(pitchDegrees: .nan, rollDegrees: 0)) == nil)
    }

    @Test func putsTheScanTogether() throws {
        let c = try #require(Self.scan.capture(heightCm: 175))
        #expect(c.sideFacesRight && c.front.count == 10 && c.passing.count == 20 && c.side.count == 10)
        #expect(abs(try #require(c.passing[0].spanRatio) - 1) < 1e-9)
        #expect(TwoViewGirthModel.features(c, heightCm: 175, weightKg: 75, sex: .male)[.waist]?.count == TwoViewGirthModel.passingFeatureCount)
        // The joints' rows as heights on the body: 380 and 632 of 200 to 1100.
        let chest = try #require(c.levelRatios[.chest]), hip = try #require(c.levelRatios[.hip])
        #expect(abs(chest - 0.73) < 0.02 && abs(hip - 0.51) < 0.02)
    }

    /// Whatever is missing, no guess.
    @Test func nothingFromAnIncompleteScan() throws {
        func broken(_ change: (inout TwoPoseScan) -> Void) -> Bool {
            var s = Self.scan
            change(&s)
            return s.capture(heightCm: 175) == nil && s.girths(heightCm: 175, weightKg: 75, sex: .male).isEmpty
        }
        #expect(TwoPoseScan().girths(heightCm: 175, weightKg: 75, sex: .male).isEmpty)
        #expect(broken { $0.front = Array($0.front.prefix(4)) })
        #expect(broken { $0.side = [] })
        #expect(broken { $0.turning = Array($0.turning.prefix(9)) })
        // No telling which way they face.
        let faceless = ScanPicture(mask: Self.figure(torso: 110), joints: Self.joints().filter { $0.key != .nose }, tilt: Self.level,
                                   verticalFOVDegrees: 74, seconds: 0)
        #expect(broken { $0.side = Array(repeating: faceless, count: 10).compactMap { $0 } })
        let shoulderless = ScanPicture(mask: Self.figure(), joints: Self.joints().filter { $0.key != .leftShoulder }, tilt: Self.level,
                                       verticalFOVDegrees: 74, seconds: 0)
        #expect(broken { $0.front = Array(repeating: shoulderless, count: 10).compactMap { $0 } })
        // The phone slipped between the poses.
        let slipped = Self.picture(torso: 110, span: 40, facing: 40, tilt: PhoneTilt(pitchDegrees: 6, rollDegrees: 0))
        #expect(broken { $0.side = Array(repeating: slipped, count: 10).compactMap { $0 } })
        for height in [0, -170, Double.nan, .infinity] {
            #expect(Self.scan.girths(heightCm: height, weightKg: 75, sex: .male).isEmpty)
        }
        for weight in [0, -70, Double.nan, .infinity] {
            #expect(Self.scan.girths(heightCm: 175, weightKg: weight, sex: .male).isEmpty)
        }
    }

    @Test func weightsAreBundledAndChecked() throws {
        #expect(TwoViewGirthModel.isTrained)
        for (_, model) in TwoViewGirthModel.trained {
            #expect(model.networks.count == 4 && model.mean.count == TwoViewGirthModel.passingFeatureCount)
            #expect(model.sdCm > 1 && model.sdCm < 8)
            // At the training set's mean, about its mean girth; far outside it, nothing.
            let typical = model.mean.map(Double.init)
            #expect(abs(log(try #require(model.predict(typical)).cm) - Double(model.centre)) < 0.3)
            var odd = typical
            odd[62] = Double(model.high[62] + 2 * (model.high[62] - model.low[62]))
            #expect(model.predict(odd) == nil)
            #expect(model.predict([.nan] + typical.dropFirst()) == nil && model.predict([]) == nil)
        }
        #expect(TwoViewGirthModel.models(Data()) == nil)
        #expect(TwoViewGirthModel.models(Data("TWOV".utf8) + Data(count: 400)) == nil)
    }
}
