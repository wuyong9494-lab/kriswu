import XCTest
@testable import ShiftCore

final class DutyStudyTests: XCTestCase {
    private typealias Site = DutyGlobe.Station
    private typealias Track = DutyGlobe.Track
    private typealias Timeline = DutyImagingTimeline
    private let epoch = Date(timeIntervalSince1970:1_767_225_600)
    private func t(_ second:Double) -> Date { epoch.addingTimeInterval(second) }
    private var limits: DutyImaging.Limits { .init(left:35,right:32,pitch:25,sun:-90) }
    private var target: Site { Site(name:"P",point:.init(latitude:0,longitude:0)) }
    private var next: Site { Site(name:"Q",point:.init(latitude:0.02,longitude:0.02)) }
    private func track(_ name:String = "A · 12345", delay:Double = 0) -> Track {
        Track(name:name,samples:[-120.0,120.0].map { s in
            .init(date:t(s),point:.init(latitude:0,longitude:(s-delay)*0.05,altitude:500))
        })
    }
    private func study(_ orbit:Track, site:Site? = nil, route:DutyImagingRoute? = nil,
                       region:DutyImagingRegion? = nil, end:Double = 100,
                       sensor:DutyImaging.Sensor = .init(halfAngle:1)) throws -> DutyStudy {
        let targets = [site ?? target]
        let profiles = [orbit.name:sensor]
        let report = try DutyImaging.solve(tracks:[orbit],targets:targets,interval:t(-100.0133412)...t(end),
                                           limits:limits,region:region,sensors:profiles,route:route)
        return try DutyStudy(report:report,tracks:[orbit],points:targets,shared:nil,sensors:profiles,
                             fingerprint:{ $0.name+"-fixture" })
    }

    func testRoundTripRemapsSameNoradAndDetectsKnownDelay() throws {
        let original = try study(track()), renamed = track("B · 12345",delay:4)
        let data = try JSONEncoder().encode(original)
        let copy = try JSONDecoder().decode(DutyStudy.self,from:data)
        XCTAssertEqual(copy.start,original.start)
        XCTAssertEqual(copy.windows,original.windows)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertNil(keys["samples"])
        XCTAssertNil(keys["source"])
        XCTAssertNil(keys["weather"])
        let restore = try copy.restore(available:[renamed.name,"C · 98765"],grid:nil,axis:nil)
        XCTAssertEqual(restore.names,[renamed.name])
        XCTAssertEqual(restore.points.first?.name,target.name)
        XCTAssertEqual(restore.profiles[renamed.name]?.halfAngle,1)
        let new = try study(renamed)
        let changes = try copy.changes(to:new)
        let row = try XCTUnwrap(changes.first)
        XCTAssertEqual(changes.count,1)
        XCTAssertEqual(row.kind,.matched)
        XCTAssertEqual(try XCTUnwrap(row.peakDelta),4,accuracy:0.02)
        XCTAssertEqual(try XCTUnwrap(row.startDelta),4,accuracy:0.02)
        XCTAssertEqual(try XCTUnwrap(row.endDelta),4,accuracy:0.02)
    }

    func testRejectsAmbiguityAndIncompatibleConditions() throws {
        let old = try study(track())
        XCTAssertThrowsError(try old.restore(available:["B · 12345","C · 12345"],grid:nil,axis:nil))
        XCTAssertThrowsError(try old.restore(available:["B · 12346"],grid:nil,axis:nil))
        XCTAssertThrowsError(try old.changes(to:study(track(),site:.init(name:"P",point:next.point))))
        XCTAssertThrowsError(try old.changes(to:study(track(),end:99)))
        XCTAssertThrowsError(try old.changes(to:study(track(),sensor:.init(halfAngle:3))))
        let partial = try study(track(),end:121)
        XCTAssertTrue(partial.incomplete)
        XCTAssertThrowsError(try partial.changes(to:partial))
    }

    func testRouteAndAreaRecreateTargets() throws {
        let route = try DutyImagingRoute([target,next],step:1)
        let orbit = track()
        let line = try study(orbit,route:route)
        let recipe = try line.restore(available:[orbit.name],grid:nil,axis:nil)
        XCTAssertEqual(recipe.route?.step,1)
        XCTAssertEqual(recipe.points.map(DutyStudy.Anchor.init),line.targets)
        let region = try DutyImagingRegion(DutyImagingRegion.rectangle(target.point,next.point))
        let area = try study(orbit,region:region)
        let recipe2 = try area.restore(available:[orbit.name],grid:nil,axis:nil)
        XCTAssertNotNil(recipe2.region)
        XCTAssertTrue(recipe2.points.isEmpty)
        XCTAssertThrowsError(try line.changes(to:area))
    }

    func testNoDemoOrInventedSourceInStudy() throws {
        let orbit = track()
        let report = try DutyImaging.solve(tracks:[orbit],targets:[target],interval:t(-100)...t(100),limits:limits)
        var demo = orbit
        demo.simulation = .init(epoch:epoch,altitude:500,inclination:55,phase:0,node:0)
        for bad in [[],[demo],[track("Other")]] {
            XCTAssertThrowsError(try DutyStudy(report:report,tracks:bad,points:[target],shared:nil,sensors:[:],
                                               fingerprint:{ _ in XCTFail("must not hash"); return "" }))
        }
    }

    func testNestedIntervalsAndUnavailableLayers() throws {
        let orbit = track()
        let report = try DutyImaging.solve(tracks:[orbit],targets:[target],interval:t(-100)...t(100),limits:limits)
        let row = try XCTUnwrap(report.candidates.first)
        let local = try Timeline.measure(track:orbit,row:row,report:report,wholePass:false)
        let full = try Timeline.measure(track:orbit,row:row,report:report,wholePass:true)
        XCTAssertEqual(local.steps.first?.date,row.window.start)
        XCTAssertEqual(local.steps.last?.date,row.window.end)
        XCTAssertEqual(full.steps.first?.date,row.pass.start)
        XCTAssertEqual(full.steps.last?.date,row.pass.end)
        XCTAssertEqual(full.nearest(t(-1000)),0)
        XCTAssertEqual(full.nearest(t(1000)),full.steps.count-1)
        XCTAssertEqual(full.steps[0][.angles].status,.excluded)
        XCTAssertEqual(full.steps[full.nearest(epoch)][.angles].status,.within)
        XCTAssertTrue(full.steps.allSatisfy { $0[.axis].status == .missing && $0[.sensor].status == .missing &&
            $0[.terrain].status == .missing && $0[.light].status == .missing && $0[.sun].status == .reference })
        XCTAssertThrowsError(try Timeline.measure(track:track("B"),row:row,report:report,wholePass:true))
        let sheet = local.table()
        XCTAssertEqual(sheet.rows.count,local.steps.count)
        XCTAssertTrue(sheet.rows.allSatisfy { $0.count == sheet.headers.count })
        XCTAssertFalse(sheet.headers.joined().contains("云量"))
    }

    func testAxisGapAndTerrainAreNeverAssumedClear() throws {
        let orbit = track("A")
        let csv = [DutyImagingAttitude.vectorHeader,
                   "A,2026-01-01T00:00:00Z,-1,0,0",
                   "A,2026-01-01T00:00:04Z,0,1,0",
                   "A,2026-01-01T00:00:20Z,-1,0,0"].joined(separator:"\n")
        let axis = try DutyImagingAttitude(Data(csv.utf8))
        let raw = #"{"crs":"EPSG:4979","row0_lat_deg":-0.001,"column0_lon_deg":-0.001,"delta_lat_deg":0.001,"delta_lon_deg":0.001,"ellipsoid_height_m":[[0,0,0],[0,0,0],[0,0,0]]}"#
        let grid = try DutyImagingElevation(data:Data(raw.utf8))
        let report = try DutyImaging.solve(tracks:[orbit],targets:[target],interval:t(-100)...t(100),limits:limits,
                                           sharedSensor:.init(halfAngle:1),elevation:grid,attitude:axis)
        let row = try XCTUnwrap(report.candidates.first)
        let full = try Timeline.measure(track:orbit,row:row,report:report,wholePass:true)
        XCTAssertEqual(full.steps[full.nearest(epoch)][.axis].status,.within)
        XCTAssertEqual(full.steps[full.nearest(t(4))][.axis].status,.excluded)
        XCTAssertEqual(full.steps[full.nearest(t(11))][.axis].status,.missing)
        XCTAssertEqual(Timeline.Evidence.visibility(.partial).status,.missing)
        XCTAssertEqual(Timeline.Evidence.visibility(.blocked).status,.excluded)
        XCTAssertEqual(Timeline.Evidence.visibility(.clear).status,.within)
        #if canImport(CryptoKit)
        let saved = try DutyStudy(report:report,tracks:[orbit],points:[target],shared:.init(halfAngle:1),
                                  sensors:[:],fingerprint:{ _ in "test" })
        XCTAssertThrowsError(try saved.restore(available:["A"],grid:nil,axis:axis))
        XCTAssertThrowsError(try saved.restore(available:["A"],grid:grid,axis:nil))
        XCTAssertNoThrow(try saved.restore(available:["A"],grid:grid,axis:axis))
        #endif
    }
}
