import Foundation
import Testing
@testable import BodyMeasurementEngine
import WearIQCore

/// The extra side photo after the turn: asked for only where the turn was unsure, and it
/// brings that girth closer to the tape.
@Suite struct FollowUpShotTests {
    @Test func cameraQualityOnPaddedRows() {
        let stride = 64 * 4 + 16
        func issue(_ pixels: [UInt8]) -> FrameQuality? {
            pixels.withUnsafeBytes { FrameQuality.issue(bgra: $0, width: 64, height: 96, bytesPerRow: stride) }
        }
        #expect(issue([]) == nil)
        #expect(issue(Array(repeating: 12, count: stride * 96)) == .dark)
        #expect(issue(Array(repeating: 255, count: stride * 96)) == .washedOut)
        var pixels = [UInt8](repeating: 128, count: stride * 96)
        #expect(issue(pixels) == .lowDetail)
        for y in 0..<96 {
            for i in 0..<128 { pixels[y * stride + i] = 60 }
        }
        #expect(issue(pixels) == nil)
    }

    /// Ellipse half-width a (seen from the front) and half-depth b, cm.
    let sections: [BodyLevel: (Double, Double)] = [.chest: (17, 12), .waist: (15, 11), .hip: (18, 13)]

    func width(_ level: BodyLevel, _ station: Int) -> Double {
        let (a, b) = sections[level]!
        let t = Double(station) * .pi / 4
        return 2 * (a * a * cos(t) * cos(t) + b * b * sin(t) * sin(t)).squareRoot()
    }

    func perimeter(_ level: BodyLevel) -> Double {
        let (a, b) = sections[level]!
        let h = (a - b) * (a - b) / ((a + b) * (a + b))
        return .pi * (a + b) * (1 + 3 * h / (10 + (4 - 3 * h).squareRoot()))
    }

    /// The side stops read 7% wide (the user swayed there), every frame fitted well
    /// except the waist's.
    func scan() -> StationScan {
        var scan = StationScan()
        for k in 0..<StationScan.stationCount {
            var w: [BodyLevel: Double] = [:]
            for level in sections.keys { w[level] = width(level, k) * (k % 4 == 2 ? 1.07 : 1) }
            scan.record(w, at: k)
        }
        for level in [BodyLevel.chest, .hip] {
            scan.everyFrame[level] = MeasuredValue(cm: perimeter(level), uncertaintyCm: 0.01 * perimeter(level), source: .scan)
        }
        scan.everyFrame[.waist] = MeasuredValue(cm: perimeter(.waist) * 1.04, uncertaintyCm: 0.04 * perimeter(.waist), source: .scan)
        return scan
    }

    @Test func asksForTheUnsureLevelOnly() {
        #expect(FollowUpShot.plan(scan()) == FollowUpShot(level: .waist))
        var sure = scan()
        sure.everyFrame[.waist] = MeasuredValue(cm: perimeter(.waist), uncertaintyCm: 0.01 * perimeter(.waist), source: .scan)
        // The stops' side widths disagree with the fit, but by under 3%: nothing to ask.
        #expect(FollowUpShot.plan(sure) == nil)
    }

    @Test func frontScaleNeedsStableFrames() {
        #expect(TurnRecording.frontReference([]) == nil)
        #expect(TurnRecording.frontReference([0.5, 0.7, .nan]) == nil)
        #expect(TurnRecording.frontReference([0.8, 0.9, 1.1]) == nil)
        #expect(TurnRecording.frontReference([0.99, 1, 1.01, .infinity]) == 1.01)
        var turn = TurnRecording()
        turn.add(.init(time: 1, spanRatio: 1, widths: [.waist: .nan, .hip: 30]))
        turn.add(.init(time: 0, spanRatio: 1, widths: [:]))
        #expect(turn.samples.count == 1)
        #expect(turn.samples.first?.widths == [.hip: 30])
    }

    @Test func retakeSweep() throws {
        var totalBefore = 0.0, totalAfter = 0.0
        for k in 0..<8 {
            var turn = StationScan()
            for i in 0..<8 {
                turn.record([.waist: width(.waist, i) * (i == k ? 1.25 : 1),
                             .hip: width(.hip, i)], at: i)
            }
            let before = try #require(turn.girths()[.waist])
            let hip = turn.girths()[.hip]
            let shot = try #require(FollowUpShot.plan(turn))
            #expect(shot.station % 4 == k % 4)
            let w = width(.waist, k)
            let row = LevelReading(y: 0.4, left: 0.4, right: 0.6, widthCm: w)
            var frame = FrameReading(top: 0.1, floor: 0.9, centerX: 0.5, levels: [.waist: row])
            let live: [BodyLevel: Double] = [.waist: w]
            let missingSpan = turn.confirm(shot, still: frame, live: live, spanReference: 1)
            #expect(!missingSpan)
            frame.armSpan = [1.0, 0.71, 0.3, 0.71][k % 4]
            let moved = turn.confirm(shot, still: frame, live: [.waist: w * 1.2], spanReference: 1)
            #expect(!moved)
            let accepted = turn.confirm(shot, still: frame, live: live, spanReference: 1)
            #expect(accepted)
            #expect(turn.requiredRetake == nil)
            #expect(turn.girths()[.hip] == hip)
            let after = try #require(turn.girths()[.waist])
            totalBefore += abs(before.cm - perimeter(.waist))
            totalAfter += abs(after.cm - perimeter(.waist))
        }
        print("Synthetic waist retake MAE (8 angles, cm)", totalBefore / 8, totalAfter / 8)
        #expect(totalAfter < totalBefore / 5)
    }

    @Test func sharedMaskErrorSurvivesFusion() throws {
        var turn = scan()
        turn.stills[2] = [.hip: width(.hip, 2)]
        let hip = try #require(turn.girths()[.hip])
        #expect(hip.uncertaintyCm >= 0.02 * hip.cm)
    }

    @Test func theStillBringsTheGirthCloser() throws {
        var scan = scan()
        let before = try #require(scan.girths()[.waist])
        scan.stills[2] = Dictionary(uniqueKeysWithValues: sections.keys.map { ($0, width($0, 2)) })
        let after = try #require(scan.girths()[.waist])
        let truth = perimeter(.waist)
        #expect(abs(after.cm - truth) < abs(before.cm - truth) / 2, "before \(before.cm) after \(after.cm) tape \(truth)")
        #expect(after.uncertaintyCm < before.uncertaintyCm)
    }
}
