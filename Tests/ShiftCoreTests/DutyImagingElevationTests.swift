import XCTest
@testable import ShiftCore

final class DutyImagingElevationTests: XCTestCase {
    private typealias Grid = DutyImagingElevation
    private typealias Point = DutyGlobe.Point
    private typealias Station = DutyGlobe.Station
    private let json = """
        {"crs":"EPSG:4979","row0_lat_deg":1,"column0_lon_deg":-1,
        "delta_lat_deg":-2,"delta_lon_deg":2,
        "no_data_value":-100,"ellipsoid_height_m":[[0,100],[200,500]]}
        """
    private func grid() throws -> Grid { try Grid(data: Data(json.utf8)) }
    private func point(_ y: Double, _ x: Double) -> Point { .init(latitude: y, longitude: x, altitude: 3) }

    func testBilinearAndGridBoundaryNoExtrapolation() throws {
        let g = try grid()
        XCTAssertEqual(g.heightMetres(at: point(1,-1)),0)
        XCTAssertEqual(g.heightMetres(at: point(-1,1)),500)
        XCTAssertEqual(g.heightMetres(at: point(0,0)),200)
        XCTAssertEqual(g.heightMetres(at: point(0.5,0)),125)
        XCTAssertEqual(g.heightMetres(at: point(1,0)),50)
        XCTAssertNil(g.heightMetres(at: point(-1.000001,0)))
        XCTAssertNil(g.heightMetres(at: point(0,.nan)))
        XCTAssertNil(g.heightMetres(at: point(1.01,1)))
    }

    func testDatelineAndReverseLongitudeAxis() throws {
        let input = json.replacingOccurrences(of: ":-1,", with: ":-179,")
            .replacingOccurrences(of: "lon_deg\":2", with: "lon_deg\":-2")
        let g = try Grid(data: Data(input.utf8))
        XCTAssertEqual(g.heightMetres(at: point(0,180)),200)
        XCTAssertEqual(g.heightMetres(at: point(0,-180)),200)
        XCTAssertEqual(g.heightMetres(at: point(-1,179)),500)
        XCTAssertNil(g.heightMetres(at: point(-1,0)))
    }

    func testRejectMixedDatumMissingValuesAndInvalidGrids() {
        for (input, replacement) in [("EPSG:4979","EPSG:4326"),("200,500","200"),("200,500","200,null"),
                                      ("200,500","-100,500"),("200,500","-600,500"),("200,500","200,10001"),
                                      ("lat_deg\":-2","lat_deg\":0"),("lon_deg\":2","lon_deg\":180"),
                                      ("lat_deg\":1","lat_deg\":91"),("200,500","200,true")] {
            let data = Data(json.replacingOccurrences(of: input, with: replacement).utf8)
            XCTAssertThrowsError(try Grid(data: data),replacement)
        }
        XCTAssertThrowsError(try Grid(data: Data(count: Grid.maxBytes+1)))
    }

    func testDerivedTargetsDoNotModifyOriginalAndRequireFullCoverage() throws {
        let g = try grid()
        let original = Station(name:"P",point:point(0,0))
        let applied = try g.applying(to: [original])
        XCTAssertEqual(applied.first?.point.altitude,0.2)
        XCTAssertEqual(original.point.altitude,3)
        XCTAssertThrowsError(try g.applying(to: [original,.init(name:"Q",point:point(8,0))]))
        XCTAssertEqual(original.point.altitude,3)
    }

    func testSolverUsesGridHeightOnlyForPointTargets() throws {
        let zero = Date(timeIntervalSince1970: 1_767_225_600)
        let a = zero.addingTimeInterval(-50), b = zero.addingTimeInterval(50)
        let track = DutyGlobe.Track(name:"A",samples:[
            .init(date:a,point:.init(latitude:0,longitude:-3,altitude:500)),
            .init(date:b,point:.init(latitude:0,longitude:3,altitude:500))
        ])
        let limits = DutyImaging.Limits(left:30,right:30,pitch:30,sun:-90)
        let target = Station(name:"P",point:point(0,0))
        let report = try DutyImaging.solve(tracks:[track],targets:[target],interval:a...b,limits:limits,elevation:grid())
        XCTAssertTrue(report.usedElevationGrid)
        XCTAssertEqual(try XCTUnwrap(report.candidates.first).best.range,499.8,accuracy:1e-7)
        XCTAssertEqual(target.point.altitude,3)
        let region = try DutyImagingRegion([point(-1,0),point(1,0),point(0,1)])
        XCTAssertThrowsError(try DutyImaging.solve(tracks:[track],targets:[],interval:a...b,limits:limits,
                                                   region:region,elevation:grid()))
    }

    func testEqualAreaInverseRoundTripAtHighLatitudeAndDateline() throws {
        let reference = point(82,179.8)
        let projection = DutyImagingCoverage.Projection(reference:reference)
        for sample in [point(84,-179),point(79,-179.96),point(82,179.8)] {
            let recovered = projection.coordinate(projection.project(sample))
            XCTAssertEqual(recovered.latitude, sample.latitude, accuracy:1e-10)
            XCTAssertEqual(recovered.longitude, sample.longitude, accuracy:1e-10)
            XCTAssertEqual(recovered.altitude, sample.altitude)
        }
    }

    func testVeryNarrowPolygonStillHasReferencePoint() throws {
        let shape = try DutyImagingRegion([point(0,0),point(1,1),point(1,1.0002),point(0,0.0002)])
        XCTAssertGreaterThan(shape.ellipsoidAreaKM2,0)
        XCTAssertFalse(shape.samples.isEmpty)
        XCTAssertEqual(shape.center.point.latitude,0.5,accuracy:0.0001)
    }

    func testPolarCutIsRejectedButOrdinaryAntimeridianIsSupported() {
        let projection = DutyImagingCoverage.Projection(reference:point(84,179.9))
        XCTAssertFalse(projection.supports([point(84,-170),point(87,-1),point(87,1),point(84,170)]))
        XCTAssertTrue(projection.supports([point(84,-179),point(85,179),point(84,179)]))
    }
}
