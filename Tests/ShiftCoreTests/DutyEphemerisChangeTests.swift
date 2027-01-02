import Foundation
import XCTest
@testable import ShiftCore

final class DutyEphemerisChangeTests: XCTestCase {
    typealias D = DutyEphemerisChange
    typealias W = DutyWindowChange
    let t = Date(timeIntervalSince1970:1767225600)
    private func time(_ seconds:Double) -> Date { t.addingTimeInterval(seconds) }
    private var interval: ClosedRange<Date> { t...time(3600) }

    func testWorkbookExportsSmallRollShiftsAsNumbers() throws {
        for x in [-7.75978566132e-5,1e-7,-2.1e-12,1e12,0.0,4.271] {
            let literal = D.workbookNumber(x)
            XCTAssertFalse(literal.lowercased().contains("e"))
            XCTAssertEqual(try XCTUnwrap(Double(literal)),x,accuracy:abs(x)*1e-11)
        }
        XCTAssertEqual(D.workbookNumber(nil),"")
        XCTAssertEqual(D.workbookNumber(.infinity),"")
    }

    func testLargestShiftKeepsSignAndIgnoresUncertainMatches() throws {
        var row = D.Change(id:"101234",old:nil,new:nil,status:.computed)
        row.imaging = try W.compare(old:[window(20,100,roll:-2),window(500,540,roll:8),
                                         window(900,920,roll:7),window(1400,1450,roll:16,left:true)],
                                    new:[window(21,101,roll:2),window(497,537,roll:-3),
                                         window(980,1000,roll:37),window(1410,1460,roll:49)],interval:interval)
        XCTAssertNil(row.accessShift)
        XCTAssertEqual(row.imagingShift,-3)
        XCTAssertEqual(row.rollShift,-11)
        XCTAssertTrue(row.needsReview)
    }

    private func source(_ angle:Double=0,id:Int=50000,launch:String="2026-001A",name:String="GAOFEN") throws -> D.Catalog.Snapshot {
        let text = """
        OBJECT_NAME,OBJECT_ID,NORAD_CAT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,BSTAR
        JILIN-1 \(name),\(launch),\(id),2026-01-01T00:00:00,15,0.001,97.3,359.8,0,\(angle),0
        """
        return try D.Catalog.parse(Data(text.utf8),publicOnly:false,received:t)
    }
    private func window(_ a:Double,_ b:Double,roll:Double?=nil,name:String="NORAD 101234",
                        site:String="X",left:Bool=false,right:Bool=false) -> W.Window {
        .init(track:name,target:site,start:time(a),peak:time((a+b)/2),end:time(b),roll:roll,
              clippedStart:left,clippedEnd:right)
    }

    func testWindowShiftsAndBoundaries() throws {
        let old = [window(0,20,left:true),window(100,200,roll:12),window(3580,3600,right:true)]
        let new = [window(4,24),window(90,180,roll:-6,name:"JILIN · A1234",site:"x"),window(3570,3590)]
        let events = try W.compare(old:old.reversed(),new:new,interval:interval)
        XCTAssertEqual(events.map(\.kind),[.matched,.matched,.matched])
        XCTAssertTrue(events[0].clipped)
        XCTAssertNil(events[0].startDelta)
        XCTAssertNil(events[0].peakDelta)
        XCTAssertEqual(events[0].endDelta,4)
        XCTAssertEqual(events[1].startDelta,-10)
        XCTAssertEqual(events[1].endDelta,-20)
        XCTAssertEqual(events[1].peakDelta,-15)
        XCTAssertEqual(events[1].rollDelta,-18)
        XCTAssertNil(events[2].endDelta)
        XCTAssertNil(events[2].rollDelta)
    }

    func testWindowComponents() throws {
        let a = [window(30,110),window(200,250),window(260,310),window(400,460),window(470,500)]
        let b = [window(20,45),window(50,120),window(196,295),window(405,420),window(440,490)]
        let groups = try W.compare(old:a,new:b,interval:interval)
        XCTAssertEqual(groups.map(\.kind),[.split,.merged,.ambiguous])
        XCTAssertEqual(groups.flatMap(\.old),a)
        XCTAssertEqual(groups.flatMap(\.new),b)
        XCTAssertTrue(groups.allSatisfy { $0.peakDelta == nil })
        let dup = try W.compare(old:[a[0],a[0]],new:b,interval:interval)
        XCTAssertEqual(dup.map(\.kind),[.ambiguous])
    }

    func testUniqueProximityAndInvalidInput() throws {
        let a = [window(10,20),window(200,210),window(800,810),window(860,870)]
        let b = [window(20,30),window(500,510),window(830,840)]
        let groups = try W.compare(old:a,new:b,interval:interval)
        XCTAssertEqual(groups.map(\.kind),[.matched,.removed,.added,.ambiguous])
        XCTAssertTrue(groups[0].nearbyOnly)
        XCTAssertEqual(groups[0].peakDelta,10)
        XCTAssertEqual(try W.compare(old:[a[0]],new:[window(10,20,site:"Other")],interval:interval).count,2)
        XCTAssertEqual(try W.compare(old:[a[0]],new:[window(10,20,name:"NORAD 12345")],interval:interval).count,2)
        XCTAssertThrowsError(try W.compare(old:a,new:b,interval:interval,maximumShift:-1))
        XCTAssertThrowsError(try W.compare(old:[window(-1,0)],new:b,interval:interval))
        XCTAssertThrowsError(try W.compare(old:[window(1,2,roll:.nan)],new:b,interval:interval))
    }

    func testRTNUnitsAndAxes() throws {
        let x = try D.components(position:.init(7000,0,0),velocity:.init(0,7,0),other:.init(7001,2,3),date:t)
        XCTAssertEqual(x.radial,1000)
        XCTAssertEqual(x.along,2000)
        XCTAssertEqual(x.normal,3000)
        XCTAssertEqual(x.distance,sqrt(14)*1000,accuracy:1e-8)
        XCTAssertThrowsError(try D.components(position:.zero,velocity:.zero,other:.zero,date:t))
        XCTAssertThrowsError(try D.components(position:.init(7,0,0),velocity:.init(1,0,0),other:.zero,date:t))
    }

    func testCatalogScopeAndCoverage() throws {
        let a = try source(), b = try source(name:"KUANFU")
        let starts = try XCTUnwrap(D.starts(old:a,new:b,selection:[],hours:1,table:nil))
        XCTAssertEqual(starts,t.addingTimeInterval(-604800)...time(604800-3600))
        let equal = try D.compare(old:a,new:b,reference:"A",candidate:"B",start:t,hours:1)
        XCTAssertEqual(equal.computed,1)
        XCTAssertEqual(equal.needsReview,0)
        XCTAssertEqual(equal.rows[0].samples.count,61)
        XCTAssertEqual(equal.rows[0].maximum?.distance,0)
        XCTAssertEqual(equal.rows[0].rms,0)
        XCTAssertNil(equal.rows[0].imaging)
        XCTAssertEqual(try D.compare(old:a,new:b,reference:"A",candidate:"B",start:time(604800)).rows[0].status,.outside)
        XCTAssertEqual(try D.compare(old:a,new:source(id:50001),reference:"A",candidate:"B",start:t).rows.map(\.status),[.onlyOld,.onlyNew])
        XCTAssertEqual(try D.compare(old:a,new:source(launch:"2026-001B"),reference:"A",candidate:"B",start:t).rows[0].status,.conflict)
        XCTAssertThrowsError(try D.compare(old:a,new:b,reference:"A",candidate:"B",start:t,hours:25))
    }

    func testPhysicalPropagationAndWindows() throws {
        let a = try source(), b = try source(0.02)
        let state = try XCTUnwrap(a.items[0].state(at:time(1800),table:nil))
        var p = DutyGlobeOEM.State.geodetic(state.position)
        p.altitude = 0
        let site = DutyGlobe.Station(name:"X",point:p)
        let o = D.Observation(site:site,minimum:10,imaging:.init(left:35,right:35,pitch:35,sun:-90))
        let report = try D.compare(old:a,new:b,reference:"A",candidate:"B",start:t,hours:1,observation:o)
        let row = try XCTUnwrap(report.rows.first)
        XCTAssertNil(row.note)
        XCTAssertEqual(row.status,.computed)
        XCTAssertGreaterThan(try XCTUnwrap(row.rms),2000)
        XCTAssertLessThan(try XCTUnwrap(row.rms),3000)
        let pass = try XCTUnwrap(row.access?.first)
        let opportunity = try XCTUnwrap(row.imaging?.first)
        XCTAssertEqual(pass.kind,.matched)
        XCTAssertLessThan(try XCTUnwrap(pass.peakDelta),0)
        XCTAssertEqual(opportunity.kind,.matched)
        XCTAssertNotNil(opportunity.rollDelta)
        let sheets = try D.sheets(report)
        XCTAssertEqual(sheets.count,3)
        XCTAssertGreaterThanOrEqual(sheets[1].rows.count,4)
        for sheet in sheets+[D.samples(row)] {
            XCTAssertTrue(sheet.rows.allSatisfy { $0.count == sheet.headers.count })
        }
        XCTAssertEqual(D.samples(row).rows.count,61)
        XCTAssertTrue(sheets[2].rows.contains(["目标","X"]))
    }
}
