import XCTest
import Foundation
@testable import ShiftCore

/// Synthetic analytic fixtures exercise provenance and presentation logic only.
/// They are not an STK precision acceptance dataset.
final class DutyOrbitReviewTests: XCTestCase {
    private typealias S = DutySTK
    private typealias B = DutySTKBatch
    private let digest = String(repeating:"ab",count:32)
    private let t = Date(timeIntervalSince1970:1_767_225_600)
    private let station = DutyGlobe.Station(name:"Point A",point:.init(latitude:0,longitude:0))

    private func stamp(_ offset:Double = 0) -> String { S.stamp(t.addingTimeInterval(offset)) }

    private func track() -> DutyGlobe.Track {
        let samples = [-10.0,0,1,10].map { offset -> DutyGlobe.Sample in
            let p = SIMD3<Double>(7000,7*offset,0)
            let state = DutyGlobeOEM.State(segment:1,position:p,velocity:.init(0,7,0))
            return .init(date:t.addingTimeInterval(offset),point:DutyGlobeOEM.State.geodetic(p),state:state)
        }
        let info = DutyPrecision.Info(label:"Source",epoch:t,frame:"Fixed",earthOrientation:"Reference EOP",method:"Hermite")
        return .init(name:"Track",samples:samples,precision:info)
    }

    private func window(_ start:Double,_ end:Double,_ track:String = "Track") -> DutyGlobeAccess.Window {
        .init(track:track,station:station,start:t.addingTimeInterval(start),
              peak:t.addingTimeInterval((start+end)/2),end:t.addingTimeInterval(end),
              elevation:40,rangeKM:800,clippedStart:false,clippedEnd:false)
    }

    func testTimeLabelsKeepInstantAndCarryAcrossYear() throws {
        let utc = DutyGlobe.DisplayTime.utc, china = DutyGlobe.DisplayTime.beijing
        let instant = t.addingTimeInterval(-7*3600)
        XCTAssertEqual(utc.stamp(instant),"2025-12-31 17:00:00.000")
        XCTAssertEqual(china.stamp(instant),"2026-01-01 01:00:00.000")
        XCTAssertEqual(utc.stamp(t.addingTimeInterval(-0.00045)),"2026-01-01 00:00:00.000")
        XCTAssertEqual(utc.stamp(t.addingTimeInterval(-1),milliseconds:false),"2025-12-31 23:59:59")
    }

    func testTimelineUsesSelectedStationAndNearestActiveWindow() {
        let report = DutyGlobeAccess.Report(windows:[window(9,14),window(3,7),window(0,5),window(6,15,"Other")],
                                           unavailable:[],partial:[])
        let items = report.windows(for:"Track",at:station)
        XCTAssertEqual(items.count,3)
        XCTAssertEqual(report.windows(for:"Other",at:nil).count,1)
        let elevated = DutyGlobe.Station(name:station.name,point:.init(latitude:0,longitude:0,altitude:0.1))
        XCTAssertTrue(report.windows(for:"Track",at:elevated).isEmpty)
        XCTAssertEqual(DutyGlobeAccess.Report.focused(items,time:t.addingTimeInterval(4))?.start,t.addingTimeInterval(3))
        XCTAssertEqual(DutyGlobeAccess.Report.focused(items,time:t.addingTimeInterval(8))?.start,t.addingTimeInterval(9))
        XCTAssertNil(DutyGlobeAccess.Report.focused(items,time:t.addingTimeInterval(15)))
    }

    func testReportsCompareInputsIndependentlyOfNumericAgreement() throws {
        let csv = """
        Satellite,UTC,x (m),y (m),z (m),SamplesSHA256,EpochUTC,Propagator,TimeScale,EarthOrientation,OutputFrame
        Track,\(stamp()),7000000,0,0,\(digest.uppercased()),\(stamp()),Hermite,UTCG,Reference EOP,ECEF
        Track,\(stamp(1)),7000000,7000,0,,,,,,
        """
        let report = try S.parse(Data(csv.utf8))
        XCTAssertTrue(report.ignored.isEmpty)
        let matching = try S.compare(report,track:track(),samples:digest)
        XCTAssertTrue(matching.withinLimits)
        XCTAssertEqual(matching.inputs.count,6)
        XCTAssertTrue(matching.inputs.allSatisfy { $0.state == .matches })
        let changed = csv.replacingOccurrences(of:"Hermite",with:"Other")
        let mismatch = try S.compare(S.parse(Data(changed.utf8)),track:track(),samples:String(repeating:"0",count:64))
        XCTAssertEqual(mismatch.differences.map(\.id),[.samples,.method])
        XCTAssertEqual(mismatch.failed,0)
        XCTAssertEqual(mismatch.matched,2)
        XCTAssertEqual(mismatch.matchRate,1)
        XCTAssertFalse(mismatch.withinLimits)
        XCTAssertTrue(mismatch.verdict.contains("输入条件不同"))
        XCTAssertTrue(DutyOrbitExchange.audit(mismatch)[2].rows.contains { $0[1].contains("Hermite") })
    }

    func testRejectsAmbiguousInvalidAndWrongTimeOrFrameClaims() throws {
        let base = "Satellite,UTC,x(m),y(m),z(m),"
        let row = "\nTrack,\(stamp()),7000000,0,0,"
        let more = "\nTrack,\(stamp(1)),7000000,7000,0,"
        for (column,bad) in [("TimeScale","TAI"),("OutputFrame","J2000"),("SamplesSHA256","00"),
                             ("EpochUTC","2027-15-02"),("Height(m)","nan"),("RollPositive","maybe")] {
            XCTAssertThrowsError(try S.parse(Data((base+column+row+bad).utf8)),column)
        }
        XCTAssertThrowsError(try S.parse(Data((base+"Propagator"+row+"One"+more+"Two").utf8)))
        let legacy = try S.parse(Data("UTC,x(m),y(m),z(m)\n\(stamp()),7000000,0,0".utf8))
        let checked = try S.compare(legacy,track:track())
        XCTAssertEqual(checked.inputs.first { $0.id == .samples }?.state,.unverified)
        XCTAssertFalse(checked.inputs.allSatisfy { $0.state == .matches })
        XCTAssertTrue(checked.withinLimits)
    }

    func testBatchKeepsDifferencesOutOfHistoryAndCachesFingerprintPerTrack() throws {
        let first = "Satellite,Target,UTC,Range(m),Height(m),SiteLat(deg),SiteLon(deg)\nTrack,Point A,\(stamp()),621863,0,0,0"
        let second = "Satellite,Target,UTC,Range(m),Height(m)\nTrack,Point A,\(stamp()),621800,42"
        let scope = B.Scope(tracks:[track()],sites:[station])
        let docs = try B.read([("A.csv",Data(first.utf8)),("B.csv",Data(second.utf8))],scope:scope)
        var calls = 0
        let result = try B.execute(docs,scope:scope,context:.init()) { _ in calls += 1; return self.digest }
        XCTAssertEqual(calls,1)
        XCTAssertEqual(result.successes,1)
        XCTAssertEqual(result.inconsistent,1)
        XCTAssertEqual(result.matchRate,1)
        XCTAssertEqual(result.worst?.id,0)
        let history = B.History(result,version:"test")
        XCTAssertEqual(history.metrics.first?.count,1)
        XCTAssertEqual(history.inconsistent,1)
        let archive = try JSONEncoder().encode(history)
        XCTAssertNil(archive.range(of:Data(digest.utf8)))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with:archive) as? [String:Any])
        for item in ["matched","referenceCount","inconsistent"] { json[item] = nil }
        let legacy = try JSONDecoder().decode(B.History.self,from:JSONSerialization.data(withJSONObject:json))
        XCTAssertNil(legacy.matched)
        XCTAssertEqual(legacy.version,"test")
    }

    func testWindowEvidenceKeepsStopsPeaksAndMissingSideSeparate() throws {
        let csv = """
        Start UTC,Peak UTC,Stop UTC
        \(stamp()),\(stamp(2)),\(stamp(4))
        \(stamp(5)),\(stamp(6)),\(stamp(7))
        """
        let report = try S.parse(Data(csv.utf8))
        let local = [S.Local(window:window(0,3.5),fields:[:]),S.Local(window:window(8,10),fields:[:])]
        let result = try S.align(report,local:local,interval:t...t.addingTimeInterval(12),conditions:[],warnings:[],leftPositive:false)
        XCTAssertEqual(result.matchRate,0.5)
        XCTAssertEqual(result.failed,1)
        XCTAssertEqual(result.missing,1)
        XCTAssertEqual(result.extra,1)
        XCTAssertEqual(result.rows[0].localWindow?.peak,t.addingTimeInterval(1.75))
        XCTAssertEqual(result.rows[0].referenceWindow?.end,t.addingTimeInterval(4))
        XCTAssertNil(result.rows[1].localWindow)
        XCTAssertNil(result.rows[2].referenceWindow)
        XCTAssertEqual(result.rows[2].windowColumns,["",stamp(9),"",stamp(10)])
    }

    func testImagingWithoutAttitudeShowsGeometryAndRollBoundsAreDirectional() throws {
        let site = DutyGlobe.Station(name:"North",point:.init(latitude:1,longitude:0))
        let report = try DutyImaging.solve(tracks:[track()],targets:[site],interval:t.addingTimeInterval(-10)...t.addingTimeInterval(10),maxRoll:40)
        let row = try XCTUnwrap(report.candidates.first)
        XCTAssertTrue(row.evidenceSummary.contains("仅几何机会"))
        let budget = row.budget(at:row.best,limits:report.limits)
        XCTAssertTrue(budget.within)
        XCTAssertLessThan(budget.ratio,0)
        XCTAssertFalse(budget.calibrated)
        let zero = row.budget(at:row.best,limits:.init(left:0,right:90,pitch:90,sun:-90))
        XCTAssertFalse(zero.within)
        XCTAssertEqual(zero.ratio,-1)
    }
}
