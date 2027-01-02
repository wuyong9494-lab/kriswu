import XCTest
@testable import ShiftCore

final class DutyFlightDeskTests: XCTestCase {
    private func file(_ type:String = "P", scale:String = "UTC", offsets:[Int] = [0,10,20,30], frame:String = "IGS20") -> Data {
        var rows = ["#d\(type)2026  1  1  0  0  0.00000000     \(offsets.count) ORBIT \(frame) FIT TST",
                    "## 2000 0.0 10.00000000 60000 0.0","%c M  cc \(scale) ccc"]
        for sec in offsets {
            rows.append("*  2026  1  1  0  0  \(sec).00000000")
            rows.append("PL01" + String(format:"%14.6f%14.6f%14.6f",7000.0,Double(sec)*7.5,0.0))
            if type == "V" { rows.append("VL01" + String(format:"%14.6f%14.6f%14.6f",0.0,75000.0,0.0)) }
        }
        return Data((rows+["EOF"]).joined(separator:"\n").utf8)
    }

    func testSP3TimeSystemsAndVelocityUnits() throws {
        let utc = try XCTUnwrap(DutyGlobeCSV.parse(file()).tracks.first)
        let gps = try XCTUnwrap(DutyGlobeCSV.parse(file("V",scale:"GPS")).tracks.first)
        XCTAssertEqual(utc.name,"L01")
        XCTAssertTrue(utc.precisionLabel.contains("SP3"))
        XCTAssertEqual(utc.samples[0].date.timeIntervalSince(gps.samples[0].date),18)
        for t in [utc,gps] {
            let a = t.samples[0].date
            for offset in [0.0,5,10,17.5,30] {
                let s = try XCTUnwrap(t.state(at:a.addingTimeInterval(offset)))
                XCTAssertEqual(s.velocity.y,7.5,accuracy:1e-8)
                XCTAssertEqual(s.position.y,7.5*offset,accuracy:1e-8)
            }
            XCTAssertNil(t.position(at:a.addingTimeInterval(-0.1)))
        }
    }

    func testSP3RefusesUnknownReferenceAndBrokenInput() {
        for file in [file(scale:"TAI"),file(frame:"TEME"),file(offsets:[0,10,10]),file(offsets:[0,10]),
                     file(offsets:[0,10,40]),file(offsets:[0,10,60]),file().dropLast(5)] {
            XCTAssertThrowsError(try DutyGlobeCSV.parse(file))
        }
    }

    func testCurrentOrbitAndDirection() throws {
        let start = Date(timeIntervalSince1970:1_760_000_000)
        let track = try XCTUnwrap(DutyGlobe.Dataset.demo(epoch:start).tracks.first)
        let runs = DutyArcFilter.path(track,at:start,span:.revolution,leg:.both)
        let run = try XCTUnwrap(runs.first)
        XCTAssertEqual(runs.count,1)
        XCTAssertLessThanOrEqual(run[0].date,start)
        XCTAssertGreaterThan(run.last!.date,start)
        XCTAssertEqual(run[0].point.latitude,0,accuracy:0.001)
        XCTAssertEqual(run.last!.point.latitude,0,accuracy:0.001)
        for leg in [DutyArcFilter.Leg.north,.south] {
            let parts = DutyArcFilter.path(track,at:start,span:.revolution,leg:leg)
            XCTAssertFalse(parts.isEmpty)
            for arc in parts {
                for (a,b) in zip(arc,arc.dropFirst()) {
                    XCTAssertTrue(leg == .north ? a.point.latitude < b.point.latitude : a.point.latitude > b.point.latitude)
                }
            }
        }
        let sparse = try XCTUnwrap(DutyGlobeCSV.parse(file()).tracks.first)
        XCTAssertTrue(DutyArcFilter.path(sparse,at:sparse.samples[1].date,span:.revolution,leg:.both).isEmpty)
    }

    func testOnlyPublishedNonConflictingSuccessorCanBeNamed() {
        let matcher = ShiftMatcher(types:ShiftType.defaults)
        let people = [(post:"遥测",names:["A","B","A"])]
        let ok = DutyRosterStrip.evidence(rows:people,matcher:matcher,published:true,stale:false)
        XCTAssertEqual(ok.relay,"A、B")
        XCTAssertEqual(DutyRosterStrip.evidence(rows:people,matcher:matcher,published:false,stale:false).relay,"名单未发布")
        XCTAssertEqual(DutyRosterStrip.evidence(rows:people,matcher:matcher,published:true,stale:true).relay,"排班待核对")
        let issue = DutyRosterStrip.evidence(rows:people + [(post:"休息",names:["A"])],matcher:matcher,published:true,stale:false)
        XCTAssertTrue(issue.relay.contains("冲突"))
        XCTAssertEqual(DutyRosterStrip.status(assigned:nil,covered:false,stale:false),"未发布")
        XCTAssertEqual(DutyRosterStrip.status(assigned:nil,covered:true,stale:true),"待核")
        XCTAssertEqual(DutyRosterStrip.status(assigned:"休息",covered:true,stale:true),"休息")
    }
}
