import Foundation
import XCTest
@testable import ShiftCore

final class DutyJilinTests: XCTestCase {
    typealias J = DutyJilin
    let start = Date(timeIntervalSince1970:1767225600)
    func source(_ suffix: Int = 0) throws -> J.Catalog.Snapshot {
        let header = "OBJECT_NAME,OBJECT_ID,NORAD_CAT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,BSTAR"
        let lines = ["GAOFEN 3A","KUANFU 01","GAOFEN 2A","GAOFEN OBJECT D"].enumerated().map { i, name in
            "JILIN-1 \(name),2026-001A,5000\(i),2026-01-01T00:00:0\(suffix),15,0.001,97.3,\([359.8,0.1,50.0,1.97][i]),0,\(i*15),0"
        }
        return try J.Catalog.parse(Data(([header]+lines).joined(separator:"\n").utf8),publicOnly:true,received:start.addingTimeInterval(Double(suffix)))
    }
    func testIdentifiersAndTime() throws {
        let rows = try source().items
        XCTAssertEqual(rows.count,4)
        let entry = try XCTUnwrap(rows.first { $0.id == "50000" })
        XCTAssertEqual(entry.series,"高分")
        XCTAssertEqual(entry.internationalID,"2026-001A")
        XCTAssertNil(J.Catalog.validInternationalID("2026-001,"))
        XCTAssertEqual(J.Catalog.tleInternationalID("1 12345U 99099B  "),"1999-099B")
        XCTAssertEqual(entry.period,96,accuracy:0.001)
        XCTAssertTrue((500...600).contains(entry.meanAltitudeKM))
        XCTAssertNil(entry.state(at:start.addingTimeInterval(8*86400),table:nil))
    }
    func testCommonEpochClusteringAndRates() throws {
        let entries = try source().items
        let view = try J.snapshot(entries,at:start,table:nil)
        XCTAssertEqual(view.fixes.count,4)
        XCTAssertEqual(view.groups["50000"],view.groups["50001"])
        XCTAssertNotEqual(view.groups["50000"],view.groups["50002"])
        XCTAssertNotEqual(view.groups["50000"],view.groups["50003"])
        XCTAssertEqual(view.groups,try J.snapshot(entries.reversed(),at:start,table:nil).groups)
        let pairs = view.relatives(of:"50000")
        XCTAssertEqual(pairs.count,3)
        XCTAssertEqual(pairs.map(\.rangeKM),pairs.map(\.rangeKM).sorted())
        let pair = try XCTUnwrap(pairs.first)
        let reverse = try XCTUnwrap(view.relatives(of:pair.id).first { $0.id == "50000" })
        XCTAssertEqual(reverse.changeKMS,pair.changeKMS)
        XCTAssertEqual(reverse.rangeKM,pair.rangeKM)
        XCTAssertEqual(try J.snapshot(entries,at:start.addingTimeInterval(-8*86400),table:nil).count,0)
    }
    func testDistinctHistoricalElements() throws {
        let a = try J.Version(snapshot:source()), b = try J.Version(snapshot:source(3))
        let entries = J.changes([a,b,a],id:"50000")
        XCTAssertEqual(entries.count,2)
        XCTAssertEqual(entries.first?.epoch,b.id)
        XCTAssertTrue(J.changes([a],id:"absent").isEmpty)
    }
    func testProfileDoesNotInventLaunchDate() throws {
        let rows = try source().items
        func open(_ text:String) throws -> [String:J.Profile] {
            try J.Profile.parse(Data((J.Profile.header+"\n"+text).utf8),entries:rows)
        }
        XCTAssertThrowsError(try open("50000,样本,2026-02-29,光学"))
        XCTAssertThrowsError(try open("50000,甲,,\n50000,乙,,"))
        XCTAssertThrowsError(try open("55555,样本,,"))
        XCTAssertEqual(try open("50000,样本,,")["50000"]?.launch,"")
        XCTAssertEqual(try open("50000,样本,2024-02-29,光学")["50000"]?.payload,"光学")
    }
    func testBruteForceFullSphere() throws {
        let entries = try source().items
        let map = try J.heatmap(entries,start:start,hours:1,angle:50,step:120,table:nil)
        XCTAssertTrue(map.weighted > 0 && map.weighted < 100)
        XCTAssertEqual(map.cells.count,2592)
        XCTAssertEqual(map.table.rows.count,2592)
        var hits = Array(repeating:0,count:map.cells.count)
        var last = Array(repeating:-2,count:map.cells.count)
        for t in 0...30 {
            let date = start.addingTimeInterval(Double(t*120))
            for sat in entries {
                let pv = try XCTUnwrap(sat.state(at:date,table:nil))
                let foot = DutyGlobeOEM.State.geodetic(pv.position)
                let nadir = pv.position - DutyGlobe.Point(latitude:foot.latitude,longitude:foot.longitude).ecef
                for i in hits.indices where last[i] != t {
                    let p = J.Coverage.point(i), delta = pv.position - p.ecef
                    let up = DutyGlobe.Point(latitude:p.latitude,longitude:p.longitude,altitude:1).ecef-p.ecef
                    let c = (delta*nadir).sum()/sqrt((delta*delta).sum()*(nadir*nadir).sum())
                    if (delta*up).sum() > 0 && c >= cos(50*Double.pi/180) {
                        if last[i] != t-1 { hits[i] += 1 }
                        last[i] = t
                    }
                }
            }
        }
        XCTAssertEqual(map.cells.map(\.count),hits)
        XCTAssertTrue(map.cells.allSatisfy { $0.count != 0 || ($0.maximumGap == 3600 && $0.meanSpacing == nil) })
    }
    func testCoverageLimitsAndIntervals() throws {
        let entry = try XCTUnwrap(source().items.first)
        XCTAssertThrowsError(try J.heatmap([entry,entry],start:start,hours:1,angle:10,step:60,table:nil))
        XCTAssertThrowsError(try J.heatmap([entry],start:start,hours:1,angle:.nan,step:60,table:nil))
        XCTAssertThrowsError(try J.heatmap([entry],start:start,hours:2,angle:60,step:0,table:nil))
        XCTAssertThrowsError(try J.heatmap([entry],start:start.addingTimeInterval(604800),hours:1,angle:10,step:60,table:nil))
        var c = J.Coverage.Cell()
        for t in [0,0,15,45,60,90] { c.observe(start.addingTimeInterval(Double(t)),from:start,step:15) }
        XCTAssertEqual(c.count,3)
        XCTAssertEqual(c.maximumGap,30)
        XCTAssertEqual(c.meanSpacing,45)
    }
}
