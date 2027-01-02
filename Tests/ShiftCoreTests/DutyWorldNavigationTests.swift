import XCTest
@testable import ShiftCore

final class DutyWorldNavigationTests: XCTestCase {
    private typealias Nav = DutyWorldNavigation
    private typealias Point = DutyGlobe.Point
    private let base = Date(timeIntervalSince1970:1_800_000_000)
    private func time(_ offset: Double) -> Date { base.addingTimeInterval(offset) }
    private func track(_ values: [(Double,Double,Double)]) -> DutyGlobe.Track {
        let samples = values.map { t,lat,lon in
            DutyGlobe.Sample(date:time(t),point:Point(latitude:lat,longitude:lon,altitude:500))
        }
        return .init(name:"轨迹",samples:samples)
    }

    func testReverseAndForwardStopAtExactBoundary() {
        let span = base...time(10)
        XCTAssertEqual(Nav.prepare(base,reverse:true,range:span),time(10))
        XCTAssertEqual(Nav.prepare(time(10),reverse:false,range:span),base)
        XCTAssertEqual(Nav.prepare(time(5),reverse:true,range:span),time(5))
        let (end,playing) = Nav.elapsed(time(1),2,rate:60,reverse:false,range:span)
        XCTAssertEqual(end,time(10)); XCTAssertFalse(playing)
        let (start,reverse) = Nav.elapsed(time(7),3,rate:4,reverse:true,range:span)
        XCTAssertEqual(start,base); XCTAssertFalse(reverse)
        let (next,go) = Nav.elapsed(time(1),0.001,rate:1,reverse:true,range:span)
        XCTAssertEqual(next.timeIntervalSince(base),0.999,accuracy:1e-6)
        XCTAssertTrue(go)
    }

    func testCrossingsUseBracketsAndExcludeGaps() throws {
        let stream = track([(0,-1,179),(20,1,-179),(90,-1,0),(410,1,0),(500,-1,0),(510,0,0),(520,1,0)])
        let events = try Nav.crossings(track:stream,range:time(1)...time(511))
        XCTAssertEqual(events.count,2)
        XCTAssertEqual(try XCTUnwrap(events.first).timeIntervalSince(base),10,accuracy:0.001)
        XCTAssertEqual(try XCTUnwrap(events.last).timeIntervalSince(base),510,accuracy:0.001)
        XCTAssertTrue(try Nav.crossings(track:stream,range:time(11)...time(506)).isEmpty)
    }

    func testEclipseAtAltitudeAndLimb() {
        let sun = Point(latitude:0,longitude:0)
        XCTAssertFalse(Nav.inShadow(.init(latitude:0,longitude:0,altitude:500),sun:sun))
        XCTAssertFalse(Nav.inShadow(.init(latitude:0,longitude:100,altitude:500),sun:sun))
        XCTAssertTrue(Nav.inShadow(.init(latitude:0,longitude:180,altitude:500),sun:sun))
        XCTAssertTrue(Nav.inShadow(.init(latitude:-88,longitude:90,altitude:500),sun:.init(latitude:88,longitude:-90)))
    }

    func testGroundSpeedAndVideoRangeStayWithinSegment() throws {
        let stream = track([(0,0,179),(40,0,-179),(100,0,-176),(460,0,-172),(500,0,-170)])
        XCTAssertEqual(try XCTUnwrap(Nav.groundSpeed(track:stream,at:time(20))),5.56597,accuracy:1e-4)
        XCTAssertNil(Nav.groundSpeed(track:stream,at:time(230)))
        XCTAssertEqual(Nav.videoSpan(track:stream,at:time(95),range:nil),base...time(100))
        XCTAssertNil(Nav.videoSpan(track:stream,at:time(95),range:time(50)...time(480)))
        XCTAssertEqual(Nav.videoSpan(track:stream,at:time(485),range:nil),time(460)...time(500))
        let demo = try XCTUnwrap(DutyGlobe.Dataset.demo(epoch:base).tracks.first)
        XCTAssertNil(Nav.videoSpan(track:demo,at:base,range:nil))
    }

    func testVideoTimelineHasNoAntimeridianJumpOrGapBridge() throws {
        let stream = track([(0,0,179),(40,0,-179),(500,0,-170)])
        let scene = try DutyWorldClip(track:stream,range:time(1)...time(39),candidate:nil,count:3)
        XCTAssertEqual(scene.frames.count,3)
        XCTAssertEqual(scene.frames[1].date,time(20))
        XCTAssertEqual(scene.frames[1].point.x,0,accuracy:0.0001)
        XCTAssertLessThan(scene.scaleKM,120)
        XCTAssertNil(scene.frames[0].look)
        XCTAssertTrue(scene.frames[0].coverage.isEmpty)
        XCTAssertThrowsError(try DutyWorldClip(track:stream,range:base...time(500),candidate:nil))
    }

    func testTerrainCrossingDatelinePreservesSourceHeightsAndGrid() throws {
        let json = """
        {"crs":"EPSG:4979","row0_lat_deg":1,"column0_lon_deg":179,
         "delta_lat_deg":-2,"delta_lon_deg":2,"ellipsoid_height_m":[[100,300],[600,1000]]}
        """
        let terrain = try DutyWorldTerrain(grid:.init(data:Data(json.utf8)))
        XCTAssertEqual(abs(terrain.center.longitude),180)
        XCTAssertEqual(terrain.center.latitude,0)
        XCTAssertEqual(terrain.center.altitude,0.5,accuracy:1e-8)
        XCTAssertEqual(terrain.vertices.count,4)
        XCTAssertEqual(terrain.triangles.count,6)
        XCTAssertEqual(terrain.low,100)
        XCTAssertEqual(terrain.high,1000)
        XCTAssertEqual(terrain.perimeter.count,5)
        XCTAssertLessThan(terrain.vertices[0].x,terrain.vertices[1].x)
        XCTAssertLessThan(terrain.vertices[0].z,terrain.vertices[2].z)
        XCTAssertNil(terrain.grid.heightMetres(at:.init(latitude:0,longitude:0)))
    }
}
