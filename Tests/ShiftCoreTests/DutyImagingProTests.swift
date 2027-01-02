import XCTest
@testable import ShiftCore

final class DutyImagingProTests: XCTestCase {
    private typealias Track = DutyGlobe.Track
    private typealias Point = DutyGlobe.Point
    private typealias Site = DutyGlobe.Station
    private typealias Pose = DutyImagingAttitude
    private typealias Coverage = DutyImagingCoverage
    private let zero = Date(timeIntervalSince1970:1_767_225_600)
    private var limits: DutyImaging.Limits { .init(left:45,right:45,pitch:90,sun:-90) }
    private func t(_ sec:Double) -> Date { zero.addingTimeInterval(sec) }
    private var interval: ClosedRange<Date> { t(-100)...t(100) }
    private func p(_ lat:Double = 0,_ lon:Double = 0,_ z:Double = 0) -> Point {
        .init(latitude:lat,longitude:lon,altitude:z)
    }
    private func arc(_ name:String = "A") -> Track {
        Track(name:name,samples:[.init(date:t(-100),point:p(0,-5,500)),.init(date:t(100),point:p(0,5,500))])
    }
    private func grid(_ height:Int) throws -> DutyImagingElevation {
        let json = """
        {"crs":"EPSG:4979","row0_lat_deg":-0.01,"column0_lon_deg":-0.001,
         "delta_lat_deg":0.01,"delta_lon_deg":0.001,
         "ellipsoid_height_m":[[0,0,\(height)],[0,0,\(height)],[0,0,\(height)]]}
        """
        return try DutyImagingElevation(data:Data(json.utf8))
    }

    func testGeodesicRouteAcrossDateLine() throws {
        let ends = [Site(name:"W",point:p(0,179.95,0.1)),Site(name:"E",point:p(0,-179.95,0.3))]
        let route = try DutyImagingRoute(ends,step:6)
        XCTAssertEqual(route.kilometres,11.131949,accuracy:0.00001)
        XCTAssertEqual(route.targets.count,3)
        XCTAssertEqual(abs(route.targets[1].point.longitude),180,accuracy:1e-5)
        XCTAssertEqual(route.targets[1].point.altitude,0.2,accuracy:1e-5)
        XCTAssertEqual(route.chainage[1],route.kilometres/2,accuracy:1e-7)
        XCTAssertThrowsError(try DutyImagingRoute(ends,step:0.01))
        XCTAssertThrowsError(try DutyImagingRoute([ends[0],ends[0]],step:1))
        XCTAssertThrowsError(try DutyImagingRoute(ends,step:.nan))
    }

    func testLineFormatsAndMixedInputs() throws {
        let geo = #"{"type":"LineString","coordinates":[[0,0],[0.01,0.02,100]]}"#
        let kml = "<kml><Placemark><LineString><coordinates>0,0 0.01,0.02</coordinates></LineString></Placemark></kml>"
        for (content,ext) in [(geo,"geojson"),(kml,"kml")] {
            guard case .line(let points) = try DutyImagingImport.read(Data(content.utf8),extension:ext) else {
                return XCTFail("line expected")
            }
            XCTAssertEqual(points.count,2)
            XCTAssertEqual(points.last?.latitude,0.02)
        }
        let mixed = """
        {"type":"FeatureCollection","features":[{"type":"Feature","geometry":\(geo)},
        {"type":"Feature","geometry":{"type":"Point","coordinates":[0,0]}}]}
        """
        XCTAssertThrowsError(try DutyImagingImport.parse(Data(mixed.utf8)))
        let mixedKML = kml.replacingOccurrences(of:"</kml>",with:"<Point><coordinates>0,0</coordinates></Point></kml>")
        XCTAssertThrowsError(try DutyImagingImport.read(Data(mixedKML.utf8),extension:"kml"))
    }

    func testRoutePromotesSampledPointsAndUsesGrid() throws {
        let route = try DutyImagingRoute([Site(name:"A",point:p(0,-0.001)),Site(name:"B",point:p(0,0.001))],step:0.12)
        let report = try DutyImaging.solve(tracks:[arc()],targets:[],interval:interval,limits:limits,
                                           elevation:grid(100),route:route)
        XCTAssertEqual(report.targets.count,3)
        XCTAssertEqual(report.candidates.count,3)
        XCTAssertEqual(report.targets.last?.point.altitude,0.1)
        XCTAssertEqual(report.revisits.map(\.windows),[1,1,1])
        XCTAssertNotNil(report.candidates.first?.terrain)
        XCTAssertFalse(report.hasPointing)
    }

    func testElevationTraceDistinguishesPartialAndBlocked() throws {
        let slope = try XCTUnwrap(DutyImaging.geometry(track:arc(),target:p(),at:t(80)))
        let high = try grid(9000), flat = try grid(0)
        XCTAssertNil(high.node(row:-1,column:0))
        XCTAssertNil(high.node(row:0,column:3))
        XCTAssertEqual(high.node(row:1,column:2)?.altitude,9)
        let profile = high.profile(target:p(),geometry:slope)
        XCTAssertEqual(profile.visibility,.blocked)
        XCTAssertNotNil(profile.firstContact)
        XCTAssertTrue(profile.samples.contains(where:{ $0.ground > $0.line }))
        XCTAssertEqual(flat.profile(target:p(),geometry:slope).visibility,.partial)
        let overhead = try XCTUnwrap(DutyImaging.geometry(track:arc(),target:p(),at:t(0)))
        XCTAssertEqual(flat.profile(target:p(),geometry:overhead).visibility,.clear)
        XCTAssertEqual(flat.profile(target:p(),geometry:overhead).sunlight,.below)
    }

    func testSensorOrientationUnitVectorsAndGaps() throws {
        let first = "A,2026-01-01T00:00:00Z,-1,0,0"
        let last = "A,2026-01-01T00:00:10Z,0,-1,0"
        let pose = try Pose(Data([Pose.vectorHeader,last,first,"A,2026-01-01T00:00:21Z,0,1,0"].joined(separator:"\n").utf8))
        XCTAssertEqual(pose.count,3)
        let half = try XCTUnwrap(pose.axis("A",at:t(5)))
        XCTAssertEqual(half.gap,10)
        XCTAssertEqual(half.value.x,-sqrt(0.5),accuracy:1e-8)
        XCTAssertNil(pose.axis("A",at:t(15)))
        XCTAssertNil(pose.axis("A",at:t(-1)))
        XCTAssertNil(pose.axis("Other",at:t(5)))
        for invalid in [first + "\n" + first,"A,2026-01-01T00:00:00Z,0,0,0","A,2026-01-01T00:00:00Z,0,2,0"] {
            XCTAssertThrowsError(try Pose(Data((Pose.vectorHeader+"\n"+invalid).utf8)))
        }
    }

    func testQuaternionAndIndependentPointingCheck() throws {
        let q = "A,2026-01-01T00:00:00Z,0,-0.707106781,0,0.707106781"
        let pose = try Pose(Data((Pose.rotationHeader+"\n"+q).utf8))
        let report = try DutyImaging.solve(tracks:[arc()],targets:[Site(name:"P",point:p())],interval:interval,
                                           limits:limits,sharedSensor:.init(halfAngle:3),attitude:pose)
        let row = try XCTUnwrap(report.candidates.first)
        let check = try XCTUnwrap(row.pointing)
        XCTAssertEqual(check.offset,0,accuracy:1e-5)
        XCTAssertEqual(check.inside,true)
        XCTAssertEqual(try XCTUnwrap(check.missKM),0,accuracy:1e-5)
        XCTAssertGreaterThan(try XCTUnwrap(row.groundSpeed),5)
        XCTAssertGreaterThan(try XCTUnwrap(row.estimatedAreaKM2),100)
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[arc("B")],targets:[Site(name:"P",point:p())],
                                                  interval:interval,limits:limits,attitude:pose))
    }

    func testScanBoundaryPlayback() throws {
        let report = try DutyImaging.solve(tracks:[arc()],targets:[Site(name:"P",point:p())],interval:interval,
                                           limits:limits,sharedSensor:.init(halfAngle:4,scanSeconds:10))
        let swath = try XCTUnwrap(report.candidates.first?.swath)
        XCTAssertGreaterThan(try XCTUnwrap(swath.width),10)
        XCTAssertTrue(swath.boundary(until:t(-6)).isEmpty)
        let partial = swath.boundary(until:t(0))
        XCTAssertGreaterThan(partial.count,2)
        XCTAssertLessThan(partial.count,swath.boundary.count)
        XCTAssertEqual(swath.boundary(until:swath.end).count,swath.boundary.count)
        XCTAssertLessThan(try XCTUnwrap(partial.map(\.longitude).max()),try XCTUnwrap(swath.boundary.map(\.longitude).max()))
    }

    func testDisjointSelectionQualityAndBounds() throws {
        let segments: [UInt64: Double] = [3:10,5:10,2:1,4:1]
        let best = try XCTUnwrap(Coverage.select(indices:[1,3,4],partitions:segments,chronological:[20,1,1],
                                                  highDensity:false,percent:77))
        XCTAssertTrue(best.exact)
        XCTAssertEqual(best.rows,[3,4])
        XCTAssertEqual(best.percent,77)
        let approximate = try XCTUnwrap(Coverage.select(indices:[1,3,4],partitions:segments,chronological:[20,1,1],
                                                         highDensity:true,percent:77))
        XCTAssertFalse(approximate.exact)
        let large = try XCTUnwrap(Coverage.select(indices:Array(0..<65),partitions:[:],
                            chronological:[2,0,1]+Array(repeating:0.0,count:62),highDensity:false,percent:100))
        XCTAssertFalse(large.exact)
        XCTAssertEqual(large.rows,[0,2])
    }

    func testUnionIndexSliceAndTapAgree() throws {
        let region = try DutyImagingRegion(DutyImagingRegion.rectangle(p(-1,-1),p(1,1)))
        var rows = try DutyImaging.solve(tracks:[arc(),arc("B")],targets:[],interval:interval,limits:limits,
                                         region:region).candidates
        guard rows.count == 2 else { return XCTFail("2 windows expected") }
        rows[0].swath = .init(boundary:DutyImagingRegion.rectangle(p(-2,-1),p(2,0)),start:zero,end:zero)
        rows[1].swath = .init(boundary:DutyImagingRegion.rectangle(p(0,-2),p(2,2)),start:zero,end:t(10))
        let coverage = try XCTUnwrap(Coverage.analyze(region:region,rows:&rows))
        XCTAssertEqual(try XCTUnwrap(coverage.ownCoverage?["B"]),50,accuracy:1e-6)
        XCTAssertEqual(coverage.increments[1],25,accuracy:1e-6)
        XCTAssertEqual(coverage.selection?.rows,[0,1])
        XCTAssertEqual(coverage.hits(at:.init(-20,20)),[0,1])
        XCTAssertEqual(coverage.hits(at:.init(20,-20)),[])
        XCTAssertNil(coverage.hits(at:.init(500,500)))
        let one = coverage.slice(at:20,through:0,track:nil,scene:nil)
        XCTAssertEqual(one.map(\.count),[1,0])
        let two = coverage.slice(at:20,through:1,track:"B",scene:nil)
        XCTAssertEqual(two.map(\.count),[2,1])
        XCTAssertTrue(two.allSatisfy(\.highlight))
    }
}
