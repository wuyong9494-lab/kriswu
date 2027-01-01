import XCTest
@testable import ShiftCore

final class DutyImagingTests: XCTestCase {
    typealias Point = DutyGlobe.Point
    typealias Track = DutyGlobe.Track
    typealias Station = DutyGlobe.Station
    private let epoch = Date(timeIntervalSince1970: 1_767_225_600)
    private func t(_ offset: Double = 0) -> Date { epoch.addingTimeInterval(offset) }
    private var interval: ClosedRange<Date> { t(-100)...t(100) }

    private func p(_ lat: Double = 0, _ lon: Double = 0, _ h: Double = 0) -> Point {
        .init(latitude: lat, longitude: lon, altitude: h)
    }

    private func arc(_ a: Point? = nil, _ b: Point? = nil, name: String = "A", span: Double = 100) -> Track {
        .init(name: name, samples: [
            .init(date: t(-span), point: a ?? p(0,-5,500)),
            .init(date: t(span), point: b ?? p(0,5,500))
        ])
    }

    private func geometry(_ orbit: Track, _ target: Point, _ second: Double = 0) throws -> DutyImaging.Geometry {
        try XCTUnwrap(DutyImaging.geometry(track: orbit, target: target, at: t(second)))
    }

    func testRightPositiveWhileFlyingNorthAndReversal() throws {
        let a = p(-5,0,500), b = p(5,0,500), station = p(0,1)
        let east = try geometry(arc(a,b), station)
        let west = try geometry(arc(b,a), station)
        let r = 6_378.137, angle = Double.pi / 180
        let expected = atan2(r * sin(angle), 500 + r * (1 - cos(angle))) / angle
        XCTAssertEqual(east.roll, expected, accuracy: 1e-8)
        XCTAssertEqual(west.roll, -expected, accuracy: 1e-8)
        XCTAssertEqual(east.pitch, 0, accuracy: 1e-8)
        XCTAssertEqual(east.offNadir, expected, accuracy: 1e-8)
        XCTAssertEqual(east.incidence, expected + 1, accuracy: 1e-8)
        XCTAssertTrue(east.rollText.contains("右摆"))
        XCTAssertTrue(west.rollText.contains("左摆"))
    }

    func testPositivePitchLookingForwardAndZeroRoll() throws {
        let g = try geometry(arc(), p(0,1))
        XCTAssertEqual(g.roll, 0, accuracy: 1e-10)
        XCTAssertEqual(g.pitch, g.offNadir, accuracy: 1e-10)
        XCTAssertGreaterThan(g.pitch, 0)
        let behind = try geometry(arc(), p(0,-1))
        XCTAssertEqual(g.pitch, -behind.pitch, accuracy: 1e-10)
        let nadir = try geometry(arc(), p(0,0,1))
        XCTAssertEqual(nadir.range, 499, accuracy: 1e-7)
        XCTAssertEqual(nadir.incidence, 0, accuracy: 1e-7)
        XCTAssertEqual(nadir.offNadir, 0, accuracy: 1e-7)
        XCTAssertTrue(nadir.rollText.contains("无侧摆"))
    }

    func testPitchRollComposeOffNadirAndSun() throws {
        let g = try geometry(arc(), p(-2,1))
        let r = DutyGlobe.radians
        XCTAssertGreaterThan(g.roll, 0)
        XCTAssertGreaterThan(g.pitch, 0)
        XCTAssertEqual(cos(g.offNadir*r), cos(g.pitch*r) * cos(g.roll*r), accuracy: 1e-10)
        XCTAssertGreaterThan(g.offNadir, g.roll)
        XCTAssertLessThan(g.sunElevation, 0)
        XCTAssertTrue((0..<360).contains(try XCTUnwrap(g.sunAzimuth)))
    }

    func testAntimeridianAndTargetBehindEarth() throws {
        let eastbound = arc(p(0,175,500),p(0,-175,500))
        let g = try geometry(eastbound, p(1,180))
        XCTAssertLessThan(g.roll, 0)
        XCTAssertEqual(g.pitch, 0, accuracy: 1e-8)
        XCTAssertNil(DutyImaging.geometry(track: eastbound, target: p(), at: epoch))
    }

    func testNoExtrapolationAndNoHeadingFromStationarySatellite() throws {
        let site = p(0,0,500)
        XCTAssertNil(DutyImaging.geometry(track: arc(site,site), target: p(), at: epoch))
        XCTAssertNil(DutyImaging.geometry(track: arc(), target: p(), at: t(-101)))
        XCTAssertNil(DutyImaging.geometry(track: arc(span: 151), target: p(), at: epoch))
        XCTAssertNil(DutyImaging.geometry(track: arc(span: 151), target: p(), at: t(151)))
        XCTAssertNotNil(try geometry(arc(), p(), -100))
        XCTAssertNotNil(try geometry(arc(), p(), 100))
        XCTAssertNil(DutyImaging.geometry(track: arc(), target: p(.nan), at: epoch))
    }

    func testCandidateAtClosestTimeAndDisjointFilters() throws {
        let stations = [Station(name:"A", point:p(0,1)), Station(name:"B",point:p(3,0))]
        let report = try DutyImaging.solve(tracks:[arc()], targets:stations, interval:interval, maxRoll:10)
        XCTAssertEqual(report.passes, 2)
        XCTAssertEqual(report.rejectedByRoll, 1)
        let first = try XCTUnwrap(report.candidates.first)
        XCTAssertEqual(first.target.name,"A")
        XCTAssertEqual(first.instant.timeIntervalSince(epoch), 20, accuracy:0.001)
        XCTAssertLessThan(first.best.offNadir, 0.001)
        let dayOnly = try DutyImaging.solve(tracks:[arc()], targets:stations, interval:interval, maxRoll:10, minSun:0)
        XCTAssertEqual(dayOnly.rejectedBySun, 1)
        XCTAssertEqual(dayOnly.rejectedByRoll, 1)
        XCTAssertTrue(dayOnly.candidates.isEmpty)
    }

    func testDemoAndMultipleSatellitesCanReplay() throws {
        let tracks = DutyGlobe.Dataset.demo(epoch:epoch).tracks
        let site = Station(name:"星下",point:p(try XCTUnwrap(tracks[0].position(at:epoch)).latitude,
                                           try XCTUnwrap(tracks[0].position(at:epoch)).longitude))
        let report = try DutyImaging.solve(tracks:tracks, targets:[site],interval:epoch...t(86400),maxRoll:35)
        XCTAssertFalse(report.candidates.isEmpty)
        let row = try XCTUnwrap(report.candidates.first)
        XCTAssertEqual(row.instant,epoch)
        XCTAssertEqual(row.best.range,520,accuracy:0.0001)
        XCTAssertEqual(row.best.roll,0,accuracy:0.0001)
        let angles = DutyImaging.Order.roll.ordered(report.candidates).map { abs($0.best.roll) }
        XCTAssertEqual(angles,angles.sorted())
        for order in DutyImaging.Order.allCases {
            XCTAssertEqual(Set(order.ordered(report.candidates).map(\.id)),Set(report.candidates.map(\.id)))
        }
    }

    func testPartialUnavailableAndIndeterminateDoNotProduceInventedResults() throws {
        let still = p(0,0,500)
        let partial = try DutyImaging.solve(tracks: [arc(still,still),arc(name:"B",span:180)],
                                             targets:[.init(name:"site",point:p())],interval:t(-150)...t(200),maxRoll:90)
        XCTAssertEqual(partial.partial, ["A"])
        XCTAssertEqual(partial.missing, ["B"])
        XCTAssertEqual(partial.indeterminate, 1)
        XCTAssertEqual(partial.candidates.count,0)
    }

    func testRejectDuplicateIDsAndUnboundedAnalysis() {
        let sites = [Station(name:"A",point:p())]
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[arc(),arc()], targets:sites, interval:interval,maxRoll:30))
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[arc()],targets:sites+sites,interval:interval,maxRoll:30))
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[arc()],targets:sites,interval:t()...t(604801),maxRoll:30))
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[arc()],targets:sites,interval:interval,maxRoll:.nan))
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[arc()],targets:sites,interval:interval,maxRoll:30,cone:0.1))
    }

    func testGridEstimateIsOptInAndRepeatsSeparateFromUnion() throws {
        let region = try DutyImagingRegion(DutyImagingRegion.rectangle(p(-0.5,-0.5),p(0.5,0.5)))
        XCTAssertEqual(region.samples.count,64)
        XCTAssertEqual(region.area,12364,accuracy:2)
        let noCone = try DutyImaging.solve(tracks:[arc()],targets:[],interval:interval,maxRoll:30,region:region)
        XCTAssertNil(noCone.candidates.first?.footprint)
        let pair = try DutyImaging.solve(tracks:[arc(),arc(name:"B")],targets:[],interval:interval,maxRoll:30,region:region,cone:3)
        let bits = pair.coverage.union
        XCTAssertGreaterThan(bits.nonzeroBitCount,0)
        XCTAssertLessThan(bits.nonzeroBitCount,64)
        XCTAssertEqual(bits,pair.coverage.overlap)
        XCTAssertEqual(region.footprint(at:p(0,0,500),halfAngle:20),UInt64.max)
        XCTAssertEqual(region.footprint(at:p(0,180,500),halfAngle:20),0)
    }

    func testAntimeridianRegionAndBadBoundaries() throws {
        let region = try DutyImagingRegion(DutyImagingRegion.rectangle(p(-1,179.5),p(1,-179.5)))
        XCTAssertEqual(abs(region.center.point.longitude),180,accuracy:1e-8)
        XCTAssertEqual(region.area,24727,accuracy:3)
        XCTAssertThrowsError(try DutyImagingRegion([p(),p(1,1),p(1,0),p(0,1)]))
        XCTAssertThrowsError(try DutyImagingRegion([p(),p(),p(1,1)]))
        XCTAssertThrowsError(try DutyImagingRegion([p(),p(0,1),p(0,2)]))
        XCTAssertThrowsError(try DutyImagingRegion([p(),p(25,0),p(20,1)]))
    }

    func testGeoJSONCoordinatesAndValidation() throws {
        func read(_ value: String) throws -> DutyImagingImport { try DutyImagingImport.parse(Data(value.utf8)) }
        let group = #"{"type":"FeatureCollection","features":[{"type":"Feature","geometry":{"type":"Point","coordinates":[121,30,300]}},{"type":"Feature","geometry":{"type":"MultiPoint","coordinates":[[122,32],[123,33]]}}]}"#
        guard case let .points(sites) = try read(group) else { return XCTFail() }
        XCTAssertEqual(sites.count,3)
        XCTAssertEqual(sites[0].latitude,30)
        XCTAssertEqual(sites[0].longitude,121)
        XCTAssertEqual(sites[0].altitude,0.3)
        let ring = #"{"type":"Polygon","coordinates":[[[0,0],[0,1],[1,1],[0,0]]]}"#
        guard case let .polygon(region) = try read(ring) else { return XCTFail() }
        XCTAssertEqual(region.vertices.count,3)
        XCTAssertThrowsError(try read(#"{"type":"Polygon","coordinates":[[[0,0],[0,1],[1,1],[0,1]]]}"#))
        XCTAssertThrowsError(try read(#"{"type":"Polygon","coordinates":[[[0,0],[0,1],[1,1],[0,0]],[[0,0],[0,1],[1,1],[0,0]]]}"#))
        XCTAssertThrowsError(try read(#"{"type":"Point","coordinates":[123,91]}"#))
        XCTAssertThrowsError(try read(#"{"type":"Point","coordinates":[true,30]}"#))
        XCTAssertThrowsError(try read(#"{"type":"Point","coordinates":[1,1],"crs":"other"}"#))
        XCTAssertThrowsError(try DutyImagingImport.parse(Data(count:DutyImagingImport.maxBytes+1)))
    }
}
