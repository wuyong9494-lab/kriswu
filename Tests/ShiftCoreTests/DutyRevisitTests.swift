import XCTest
@testable import ShiftCore

final class DutyRevisitTests: XCTestCase {
    typealias Track = DutyGlobe.Track
    typealias Point = DutyGlobe.Point
    typealias Window = DutyGlobeAccess.Window
    private func t(_ delta:Double) -> Date { Date(timeIntervalSince1970:1_767_225_600+delta) }
    private var span: ClosedRange<Date> { t(-100)...t(100) }
    private var p: Point { Point(latitude:0,longitude:0) }
    private func arc(_ name:String = "A") -> Track {
        Track(name:name,samples:[
            .init(date:t(-100),point:Point(latitude:0,longitude:-5,altitude:500)),
            .init(date:t(100),point:Point(latitude:0,longitude:5,altitude:500))
        ])
    }
    private func w(_ name:String, _ start:Double, _ end:Double) -> Window {
        Window(track:name,station:.init(name:"X",point:p),start:t(start),peak:t((start+end)/2),end:t(end),
               elevation:70,rangeKM:600,clippedStart:false,clippedEnd:false)
    }

    func testEllipsoidCircleAcrossAntimeridian() throws {
        let center = Point(latitude:53,longitude:179.98,altitude:0.2)
        let circle = try DutyRevisit.circle(center:center,radiusKM:30)
        XCTAssertEqual(circle.vertices.count,64)
        XCTAssertTrue(circle.vertices.contains { $0.longitude < -179 })
        for q in circle.vertices {
            XCTAssertEqual(DutySurfaceSurvey.leg(center,q).distance,30,accuracy:1e-7)
            XCTAssertEqual(q.altitude,center.altitude)
        }
        XCTAssertEqual(circle.ellipsoidAreaKM2,900*Double.pi,accuracy:5)
    }

    func testRadiusAndLocationGuards() throws {
        for r in [0,0.099,240.001,Double.infinity,Double.nan] {
            XCTAssertThrowsError(try DutyRevisit.circle(center:p,radiusKM:r))
        }
        XCTAssertThrowsError(try DutyRevisit.circle(center:.init(latitude:-84.9,longitude:0),radiusKM:240))
        XCTAssertNoThrow(try DutyRevisit.circle(center:p,radiusKM:0.1))
        XCTAssertNoThrow(try DutyRevisit.circle(center:p,radiusKM:240))
    }

    func testSavedCircleAimAndOlderPolygonRoundTripWithoutReclassification() throws {
        let aim = Point(latitude:71.12345,longitude:175.12345,altitude:0.2)
        let circle = try DutyRevisit.circle(center:aim,radiusKM:120)
        let polygon = try DutyImagingRegion(circle.vertices)
        XCTAssertNil(polygon.circleRadiusKM)
        XCTAssertEqual(try XCTUnwrap(circle.circleRadiusKM),120,accuracy:1e-7)
        XCTAssertEqual(circle.center.point.latitude,aim.latitude)
        XCTAssertEqual(circle.center.point.longitude,aim.longitude)
        XCTAssertThrowsError(try DutyImagingRegion(circle.vertices,circleCenter:Point(latitude:71,longitude:175,altitude:0.2)))
        for region in [circle,polygon] {
            let report = try DutyImaging.solve(tracks:[arc()],targets:[],interval:span,maxRoll:30,region:region)
            let study = try DutyStudy(report:report,tracks:[arc()],points:[],shared:nil,sensors:[:],fingerprint:{ $0.name })
            let data = try JSONEncoder().encode(study)
            let decoded = try JSONDecoder().decode(DutyStudy.self,from:data)
            let recipe = try decoded.restore(available:["A"],grid:nil,axis:nil)
            let restored = try XCTUnwrap(recipe.region)
            XCTAssertEqual(restored.circleRadiusKM,region.circleRadiusKM)
            XCTAssertEqual(restored.center.name,region.center.name)
            XCTAssertEqual(restored.center.point.latitude,region.center.point.latitude)
            XCTAssertEqual(restored.center.point.longitude,region.center.point.longitude)
            XCTAssertEqual(decoded.version,1)
        }
    }

    func testPeriodsAreNotWaitTimes() {
        let timeline = DutyRevisit.Timeline([
            t(-150)...t(-90),t(-25)...t(-15),t(42)...t(43),t(-75)...t(-50),
            t(-95)...t(-75),t(-90)...t(-77),t(110)...t(120)
        ],interval:span)
        XCTAssertEqual(timeline.visits,[t(-100)...t(-50),t(-25)...t(-15),t(42)...t(43)])
        XCTAssertEqual(timeline.minPeriod,67)
        XCTAssertEqual(timeline.meanPeriod,71)
        XCTAssertEqual(timeline.maxWait,57)
        XCTAssertEqual(timeline.gaps.first,t(-15)...t(42))
    }

    func testEmptySingleAndInstantWindows() {
        let zero = DutyRevisit.Timeline([],interval:span)
        XCTAssertEqual(zero.maxWait,200)
        XCTAssertNil(zero.minPeriod)
        let one = DutyRevisit.Timeline([span],interval:span)
        XCTAssertEqual(one.maxWait,0)
        XCTAssertNil(one.meanPeriod)
        let two = DutyRevisit.Timeline([t(0)...t(0),t(0)...t(0),t(1)...t(1)],interval:span)
        XCTAssertEqual(two.visits.count,2)
        XCTAssertEqual(two.minPeriod,1)
    }

    func testSingleRemovalUnionAndDayRoll() throws {
        let windows = [w("A",-80,20),w("A",-60,-5),w("B",0,40)]
        let site = try DutyRevisit.site("X",tracks:["A","B","C"],passes:[windows[0]],windows:windows,interval:span)
        XCTAssertEqual(site.days.map(\.passes),[1,0])
        XCTAssertEqual(site.days.map(\.candidates),[2,1])
        XCTAssertEqual(site.timeline.visits.count,1)
        XCTAssertEqual(site.available,120)
        XCTAssertEqual(site.stars,2)
        XCTAssertEqual(site.changes.map(\.lostSeconds),[80,20,0])
        XCTAssertEqual(site.changes.map(\.waitWithout),[100,80,60])
        XCTAssertThrowsError(try DutyRevisit.site("X",tracks:[],passes:[],windows:[],interval:t(0)...t(0)))
    }

    func testNoImplicitOptics() throws {
        let region = try DutyRevisit.circle(center:p,radiusKM:30)
        let report = try DutyImaging.solve(tracks:[arc()],targets:[],interval:span,maxRoll:30,region:region)
        let result = try DutyRevisit.analyze(report,tracks:[arc(),arc("other")])
        let grid = try XCTUnwrap(result.geometric)
        XCTAssertEqual(grid.covered,grid.cells.count)
        XCTAssertEqual(grid.unique["A"],grid.cells.count)
        XCTAssertEqual(result.sites.count,1)
        XCTAssertEqual(result.sites.first?.changes.map(\.id),["A"])
        XCTAssertNil(result.projected)
        XCTAssertThrowsError(try DutyRevisit.remove("A",from:report))
        XCTAssertThrowsError(try DutyRevisit.analyze(report,tracks:[arc("other")]))
        XCTAssertThrowsError(try DutyRevisit.analyze(report,tracks:[arc(),arc()]))
    }

    func testRemovalIsNotFirstContribution() throws {
        let ring = try DutyRevisit.circle(center:p,radiusKM:10)
        let both = [arc(),arc("B")]
        let report = try DutyImaging.solve(tracks:both,targets:[],interval:span,maxRoll:30,region:ring,cone:4)
        let result = try DutyRevisit.analyze(report,tracks:both)
        let grid = try XCTUnwrap(result.projected)
        XCTAssertTrue(grid.unique.isEmpty)
        XCTAssertEqual(grid.covered,ring.samples.count)
        XCTAssertEqual(grid.peak,1)
        let change = try DutyRevisit.remove("A",from:report)
        XCTAssertEqual(change.loss,0,accuracy:1e-6)
        XCTAssertThrowsError(try DutyRevisit.remove("C",from:report))
        let single = try DutyImaging.solve(tracks:[arc()],targets:[],interval:span,maxRoll:30,region:ring,cone:4)
        let last = try DutyRevisit.remove("A",from:single)
        XCTAssertEqual(last.after,0)
        XCTAssertEqual(last.loss,100,accuracy:1e-6)
        XCTAssertEqual(report.candidates.count,2)
    }

    func testStatsAgreeWithExistingExportAndIncompleteTracks() throws {
        let targets = [DutyGlobe.Station(name:"X",point:p),DutyGlobe.Station(name:"Y",point:Point(latitude:1,longitude:2))]
        let tracks = [arc(),arc("B")]
        let report = try DutyImaging.solve(tracks:tracks,targets:targets,interval:t(-150)...t(110),maxRoll:40)
        let result = try DutyRevisit.analyze(report,tracks:tracks)
        XCTAssertTrue(result.incomplete)
        XCTAssertNil(result.geometric)
        XCTAssertEqual(result.sites.count,2)
        for site in result.sites {
            let old = try XCTUnwrap(report.revisits.first { $0.id == site.id })
            XCTAssertEqual(site.stars,old.trackCount)
            XCTAssertEqual(site.available,old.available,accuracy:1e-8)
            XCTAssertEqual(site.timeline.maxWait,old.longestOutage,accuracy:1e-8)
            XCTAssertEqual(site.timeline.meanPeriod,old.meanSpacing)
        }
        let sheets = DutyRevisit.sheets(result,report:report,source:"test")
        XCTAssertEqual(sheets[0].rows.count,2)
        XCTAssertEqual(sheets[1].rows.count,4)
        for sheet in sheets { XCTAssertTrue(sheet.rows.allSatisfy { $0.count == sheet.headers.count }) }
    }

    func testPayloadModelAndGeometryAreSeparated() throws {
        let region = try DutyRevisit.circle(center:p,radiusKM:30)
        let tracks = [arc(),arc("B")]
        let limits = DutyImaging.Limits(left:30,right:30,pitch:90,sun:-90)
        let report = try DutyImaging.solve(tracks:tracks,targets:[],interval:span,limits:limits,region:region,
                                           sensors:["A":.init(halfAngle:0.75)])
        let result = try DutyRevisit.analyze(report,tracks:tracks)
        let view = try XCTUnwrap(result.projected)
        XCTAssertEqual(view.valid,1)
        XCTAssertGreaterThan(view.covered,0)
        XCTAssertLessThan(view.covered,view.cells.count)
        XCTAssertEqual(view.unique["A"],view.covered)
        XCTAssertNil(view.counts["B"])
        XCTAssertEqual(result.geometric?.counts["B"],region.samples.count)
        let sheets = DutyRevisit.sheets(result,report:report,source:"test",removed:try DutyRevisit.remove("A",from:report))
        for sheet in sheets { XCTAssertTrue(sheet.rows.allSatisfy { $0.count == sheet.headers.count }) }
    }
}
