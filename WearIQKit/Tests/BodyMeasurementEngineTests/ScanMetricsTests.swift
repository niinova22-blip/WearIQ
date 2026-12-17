import Foundation
import Testing
import WearIQCore
@testable import BodyMeasurementEngine

@Suite struct ScanMetricsTests {
    private let header = "subject,group,dimension,scanned,low,high,tape,system,split\n"

    @Test func nearestRankAndClusteredInterval() throws {
        let rows = (1...40).map { i in
            ScanValidation.Record(subject: "p\(i)", group: "skin", dimension: .chest,
                                  scanned: 100 + Double(i), tape: 100)
        }
        let score = try #require(ScanValidation.score(rows).values.first)
        #expect(score.p95 == 38)
        #expect(score.maximumAbsoluteError == 40)
        #expect(score.rmse == sqrt(553.5))
        #expect(score.meanAbsoluteError == 20.5)
        let interval = try #require(score.maeInterval95)
        let expectedUpper: Double = 20.5 + 1.96 * (41.0 / 12.0).squareRoot()
        let difference = abs(interval.upperBound - expectedUpper)
        #expect(difference < 1e-9)
        let repeated = try #require(ScanValidation.score(rows + rows).values.first)
        #expect(repeated.measuredCount == 80)
        #expect(repeated.measuredPeople == 40)
        #expect(repeated.maeInterval95 == interval)
        #expect(repeated.repeatSD == 0)
    }

    @Test func failuresAndUnusableReferences() throws {
        let rows: [ScanValidation.Record] = [
            .init(subject: "x", group: "skin", dimension: .waist, scanned: 90, tape: .nan),
            .init(subject: "y", group: "skin", dimension: .waist, scanned: .infinity, tape: 90),
            .init(subject: "z", group: "skin", dimension: .waist, scanned: nil, tape: 90)
        ]
        let score = try #require(ScanValidation.score(rows).values.first)
        #expect(score.count == 2)
        #expect(score.measuredCount == 0)
        #expect(score.failureRate == 1)
        #expect(score.rmse == nil)
        #expect(score.maximumAbsoluteError == nil)
        #expect(score.maeInterval95 == nil)
        #expect(ScanValidation.compare(rows, first: "current", second: "current").isEmpty)
    }

    @Test func repeatsAndFailuresInHeldOutData() throws {
        let csv = header + """
        a,skin,waist,100,,,80,camera,train
        b,skin,waist,100,,,80,camera,validation
        c,skin,waist,79,78,80,80,camera,test
        c,skin,waist,81,80,82,80,camera,test
        c,skin,waist,83,82,84,80,camera,test
        d,skin,waist,,,,80,camera,test
        """
        let test = try ScanValidation.heldOutRecords(csv: "\u{FEFF}" + csv.replacingOccurrences(of: "\n", with: "\r\n"))
        #expect(ScanValidation.records(csv: csv) == test)
        let score = try #require(ScanValidation.score(test).values.first)
        #expect(score.count == 4)
        #expect(score.failureRate == 0.25)
        #expect(score.coverage == 2.0 / 3)
        #expect(score.repeatability == 8.0 / 3)
        #expect(score.repeatSD == 2)
        #expect(score.bias == 1)
        #expect(score.maeInterval95 == nil)
    }

    @Test func rejectSplitLeaksAndBadData() {
        let csv = header + "a,skin,waist,79,,,80,camera,train\n A ,loose,hip,90,,,91,lidar,test"
        #expect(throws: ScanValidation.ImportError.mixedSplits(3)) {
            try ScanValidation.heldOutRecords(csv: csv)
        }
        for invalid in ["79,,,nan", "nan,,,80", "79,80,78,80", "79,78,,80", "-1,,,80", "79,,,0"] {
            #expect(throws: ScanValidation.ImportError.invalidRow(2)) {
                try ScanValidation.heldOutRecords(csv: header + "a,skin,waist,\(invalid),camera,test")
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["WEARIQ_SCAN_CSV"] != nil))
    func evaluateHeldOutCSV() throws {
        let path = try #require(ProcessInfo.processInfo.environment["WEARIQ_SCAN_CSV"])
        let rows = try ScanValidation.heldOutRecords(csv: String(contentsOfFile: path, encoding: .utf8))
        let scores = ScanValidation.score(rows)
        let goals: [BodyDimension: Double] = [
            .shoulderWidth: 0.5, .armLength: 0.7, .chest: 1, .waist: 1, .hip: 1, .torsoLength: 0.7, .inseam: 0.7
        ]
        func formatted(_ value: Double?) -> String {
            guard let value else { return "" }
            return String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var lines: [String] = []
        for (key, score) in scores {
            let label = [key.system, key.group, key.dimension.rawValue, String(score.count),
                         String(score.measuredCount), String(score.measuredPeople)]
            let valid = score.measuredCount > 0
            let values: [Double?] = [
                score.failureRate, score.coverage, goals[key.dimension], valid ? score.meanAbsoluteError : nil,
                score.maeInterval95?.lowerBound, score.maeInterval95?.upperBound, valid ? score.bias : nil,
                score.maximumAbsoluteError, score.rmse, valid ? score.p95 : nil, score.repeatability, score.repeatSD
            ]
            lines.append((label + values.map(formatted)).joined(separator: ","))
        }
        print("system,group,dimension,attempts,measured,peopleMeasured,failureRate,coverage,goalMAE,mae,maeLow95,maeHigh95,bias,maxAbs,rmse,p95,repeatMAD,repeatSD")
        print(lines.sorted().joined(separator: "\n"))
    }
}
