import Foundation
import XCTest
@testable import ShiftCore

final class DutySTKTests: XCTestCase {
    typealias S = DutySTK
    typealias E = DutyOrbitExchange
    let t = Date(timeIntervalSince1970: 1_767_225_600)
    let site = DutyGlobe.Station(name:"Origin", point:.init(latitude:0,longitude:0))
    func parse(_ s: String) throws -> S.Report { try S.parse(Data(s.utf8)) }

    // Analytical inputs only. No external STK results are bundled.
    func track(_ times: [Double] = [0,1,2], speed: Double = 7, z: Double = 0) -> DutyGlobe.Track {
        let samples = times.map { dt -> DutyGlobe.Sample in
            let xyz = SIMD3(7000,dt*speed,z)
            let state = DutyGlobeOEM.State(segment:1,position:xyz,velocity:SIMD3(0,speed,0))
            return .init(date:t.addingTimeInterval(dt),point:DutyGlobeOEM.State.geodetic(xyz),state:state)
        }
        return .init(name:"Test",samples:samples)
    }
    func testSTKUTCGFixedReportAndUnits() throws {
        let doc = try parse("""
        Satellite-Test: Cartesian Position / Fixed
              Time (UTCG)             x (km)     y (km)    z (km)
        -----------------------    ---------    -------   -------
          1 Jan 2026 00:00:01.000     7000.0       7.0      0.0
          1 Jan 2026 00:00:00.500     7000.0       3.5      0.0
        """)
        XCTAssertEqual(doc.rows.first?.time,t.addingTimeInterval(0.5))
        let result = try S.compare(doc,track:track())
        XCTAssertTrue(result.withinLimits)
        XCTAssertEqual(result.rows.first?.referenceLine,5)
        XCTAssertEqual(try XCTUnwrap(result.summary.first?.maximum),0,accuracy:1e-7)
        var time = S.Time()
        XCTAssertEqual(time.parse("1 OCT 2026 00:00:00.00012"),time.parse("2026-10-01T00:00:00.00012Z"))
        XCTAssertNil(time.parse("2026-01-01T00:00:60Z"))
        XCTAssertNil(time.parse("2026-01-01 08:00:00+08:00"))
    }
    func testSignedStateResidualAndThresholds() throws {
        let doc = try parse("""
        "Time (UTCG)",x (m),y (m),z (m),vx (m/sec),vy (m/sec),vz (m/sec)
        "1 Jan 2026 00:00:00.000",6999999,0,0,0,6999.99,0
        "1 Jan 2026 00:00:01.000",7000000,7000,-3,0,7000,0
        """)
        let result = try S.compare(doc,track:track())
        XCTAssertEqual(result.failed,1)
        XCTAssertEqual(result.rows[0].residuals[.radial],1)
        XCTAssertEqual(try XCTUnwrap(result.rows[1].residuals[.cross]),3,accuracy:0.00001)
        let p = try XCTUnwrap(result.summary.first { $0.metric == .position })
        XCTAssertEqual(p.p95,3)
        XCTAssertEqual(p.mean,2)
        XCTAssertEqual(p.rms,sqrt(5),accuracy:1e-8)
        XCTAssertEqual(p.worst,t.addingTimeInterval(1))
        let tables = E.audit(result)
        XCTAssertEqual(tables[0].rows[1].count,tables[0].headers.count)
        XCTAssertTrue(WuMindXLSXExporter.makeWorkbook(sheets:tables).starts(with:[80,75]))
    }
    func testAERZenithWrapAndMissingStation() throws {
        let aer = try parse("Time (UTCG)\tAzimuth (deg)\tElevation (rad)\tRange (km)\n1 Jan 2026 00:00:00\t0\t1.5707963267948966\t621.863")
        XCTAssertThrowsError(try S.compare(aer,track:track()))
        let result = try S.compare(aer,track:track(),site:site)
        XCTAssertEqual(result.flagged,1)
        XCTAssertNil(result.rows[0].residuals[.azimuth])
        XCTAssertEqual(try XCTUnwrap(result.rows[0].residuals[.range]),0,accuracy:0.00001)
        let north = try parse("UTCG,Azimuth (deg)\n1 Jan 2026 00:00:00,359.999")
        let compared = try S.compare(north,track:track(z:1),site:site)
        XCTAssertEqual(try XCTUnwrap(compared.rows[0].residuals[.azimuth]),0.001,accuracy:1e-6)
        XCTAssertTrue(compared.withinLimits)
    }
    func testGapsAreNotZeroOrInterpolated() throws {
        let demo = DutyGlobe.Track(name:"模拟星 01",samples:track().samples)
        XCTAssertThrowsError(try S.referenceTrack(demo))
        let a = try parse("Time UTC,x (km),y (km),z (km)\n\(S.stamp(t.addingTimeInterval(1))),7000,7,0")
        let r = try S.compare(a,track:track([0,302]))
        XCTAssertFalse(r.withinLimits)
        XCTAssertEqual(r.missing,1)
        XCTAssertTrue(r.summary.isEmpty)
        let v = try S.parse(E.states(track()))
        let llh = DutyGlobe.Track(name:"Test",samples:track().samples.map { .init(date:$0.date,point:$0.point) })
        XCTAssertFalse(try S.compare(v,track:llh).withinLimits)
        XCTAssertThrowsError(try E.states(llh))
    }
    func testRejectsBadFormatsFramesAndAmbiguity() throws {
        let time = S.stamp(t)
        for report in [
            "Time (UTCG),x (km),y (km)\n\(time),7000,0",
            "Cartesian J2000\nUTCG,x (km),y (km),z (km)\n\(time),7000,0,0",
            "Time (EpSec),Range (km)\n0,600",
            "Time (UTCG),Azimuth\n\(time),0",
            "Time (UTCG),Range (km)\n\(time),NaN",
            "UTCG,Range (m),Range (km)\n\(time),600,0.6",
            "UTCG,El (deg)\n\(time),20\n\(time),30",
            "Satellite,UTCG,Range (m)\nA,\(time),500\nB,\(S.stamp(t.addingTimeInterval(1))),500",
            "Start Time (UTCG),Stop Time (UTCG),Duration (sec)\n\(time),\(S.stamp(t.addingTimeInterval(10))),1"
        ] { XCTAssertThrowsError(try parse(report),report) }
        let mismatched = try parse("Satellite,UTCG,x (km),y (km),z (km)\nOther,\(time),7000,0,0")
        XCTAssertFalse(try S.compare(mismatched,track:track()).withinLimits)
    }
    func testAccessOverlapAndSign() throws {
        let d = { (s: Double) in self.t.addingTimeInterval(s) }
        let access = try parse("""
        Access,Start Time (UTCG),Stop Time (UTCG),Duration (sec),Roll (deg)
        1,\(S.stamp(d(1))),\(S.stamp(d(4))),3,12
        2,\(S.stamp(d(8))),\(S.stamp(d(11))),3,12
        """)
        func pass(_ a: Double, _ b: Double) -> S.Local {
            .init(window:.init(track:"Test",station:site,start:d(a),peak:d((a+b)/2),end:d(b),
                               elevation:0,rangeKM:700,clippedStart:false,clippedEnd:false),fields:[.roll:-12])
        }
        func score(_ actual: [S.Local], _ flip: Bool = true) throws -> S.Result {
            try S.align(access,local:actual,interval:t...d(20),conditions:[],warnings:[],leftPositive:flip)
        }
        XCTAssertTrue(try score([pass(8,11),pass(1.05,4)]).withinLimits)
        XCTAssertEqual(try score([pass(8,11),pass(1,4)],false).failed,2)
        let split = try score([pass(1,2),pass(2,4),pass(15,16)])
        XCTAssertEqual(split.extra,1)
        XCTAssertEqual(split.missing,1)
        XCTAssertEqual(split.flagged,3)
        XCTAssertTrue(split.summary.isEmpty)
        XCTAssertEqual(try score([pass(1,11)]).flagged,2)
        XCTAssertEqual(try score([pass(4,8)]).extra,1)
    }
    func testRoundTripAndSegmentBoundaries() throws {
        let tr = track([0,1,310,311],speed:0.01)
        let bytes = try E.states(tr,objectID:"2026-001A",created:t)
        let named = try E.states(DutyGlobe.Track(name:"手动轨道",samples:tr.samples),objectID:"2026-001A",objectName:"Local")
        XCTAssertEqual(try DutyGlobeCSV.parse(named).tracks.first?.name,"Local")
        let imported = try XCTUnwrap(DutyGlobeCSV.parse(bytes).tracks.first)
        XCTAssertNil(imported.position(at:t.addingTimeInterval(150)))
        XCTAssertTrue(try S.compare(S.parse(E.states(tr)),track:imported).withinLimits)
        XCTAssertThrowsError(try E.states(tr,objectID:"name\nMETA_START"))
        XCTAssertThrowsError(try E.states(track([0,1,304]),objectID:"2026-001A"))
        let csv = E.csv(.init(name:"a",headers:["text","number"],rows:[[" =SUM(1,2)","-9.2"]]))
        XCTAssertTrue(String(decoding:csv,as:UTF8.self).contains("\"' =SUM(1,2)\",-9.2"))
    }
    func testDatelineCutAndClosedGeoJSON() throws {
        let vertices = DutyImagingRegion.rectangle(.init(latitude:1,longitude:179),.init(latitude:2,longitude:-179))
        let rings = try E.rings(vertices)
        XCTAssertEqual(rings.count,2)
        for ring in rings {
            XCTAssertEqual(ring.first,ring.last)
            XCTAssertTrue(ring.allSatisfy { abs($0[0]) <= 180 })
            XCTAssertTrue(zip(ring,ring.dropFirst()).allSatisfy { abs($0[0]-$1[0]) <= 1 })
        }
    }

    func testEmptyLocalImagingStillScoresMissingOpportunities() throws {
        let far = DutyGlobe.Station(name:"Far",point:.init(latitude:0,longitude:179))
        let stored = try DutyImaging.solve(tracks:[track()],targets:[far],interval:t...t.addingTimeInterval(2),maxRoll:40)
        XCTAssertTrue(stored.candidates.isEmpty)
        XCTAssertEqual(stored.targetNames,["Far"])
        let access = try parse("Start UTC,Stop UTC\n\(S.stamp(t)),\(S.stamp(t.addingTimeInterval(2)))")
        let r = try S.imaging(access,computed:stored,track:"Test",target:"Far",leftPositive:false)
        XCTAssertEqual(r.missing,1)
        XCTAssertFalse(r.withinLimits)
    }
    func testExportImagingReportsNoInventedSensor() throws {
        let target = DutyGlobe.Station(name:"A & B",point:site.point)
        let result = try DutyImaging.solve(tracks:[track([-10,0,10])],targets:[target],
                                           interval:t.addingTimeInterval(-10)...t.addingTimeInterval(10),maxRoll:40)
        let sheets = E.imaging(result,source:"unit")
        let row = try XCTUnwrap(sheets[0].rows.first)
        XCTAssertEqual(sheets[0].headers.count,row.count)
        XCTAssertEqual(row[16],"")
        XCTAssertEqual(row[17],"")
        let geo = try E.map(result,source:"unit",format:"geojson")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with:geo) as? [String:Any])
        XCTAssertEqual((json["features"] as? [Any])?.count,result.candidates.count)
        let kml = try E.map(result,source:"unit",format:"kml")
        XCTAssertTrue(String(decoding:kml,as:UTF8.self).contains("A &amp; B"))
        XCTAssertTrue(try E.map(result,source:"unit",format:"kmz").starts(with:[80,75]))
    }
}
