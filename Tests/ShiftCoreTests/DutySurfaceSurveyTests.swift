import XCTest
@testable import ShiftCore

final class DutySurfaceSurveyTests: XCTestCase {
    typealias Survey = DutySurfaceSurvey
    private func p(_ lat: Double, _ lon: Double) -> DutyGlobe.Point {
        .init(latitude: lat, longitude: lon)
    }

    func testWGS84Baseline() throws {
        let east = Survey.leg(p(0,0), p(0,1))
        XCTAssertEqual(east.distance, 111.319490793, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(east.bearing), 90, accuracy: 0.000001)
        let north = Survey.leg(p(0,0), p(90,0))
        XCTAssertEqual(north.distance, 10001.965729, accuracy: 0.000001)
        XCTAssertFalse(north.approximate)
        let oblique = Survey.leg(p(-37.95103,144.42487), p(-37.6528,143.9265))
        XCTAssertEqual(oblique.distance, 54.973, accuracy: 0.01)
    }

    func testWrapAndDegeneracies() {
        XCTAssertEqual(Survey.leg(p(0,179.5), p(0,-179.5)).distance, 111.319490793, accuracy: 0.000001)
        XCTAssertNil(Survey.leg(p(85,120), p(85,120)).bearing)
        XCTAssertEqual(Survey.leg(p(90,0), p(90,-180)).distance, 0)
        XCTAssertTrue(Survey.leg(p(0,0), p(0.0001,179.999)).approximate)
        XCTAssertTrue(Survey.arc(p(0,0), p(0,180)).isEmpty)
        let path = Survey.arc(p(70,170), p(70,-170))
        XCTAssertTrue(path.allSatisfy { abs($0.longitude) >= 169.999 })
        XCTAssertGreaterThan(path.map(\.latitude).max() ?? 0, 70)
    }

    func testTrajectoryHitRejectsDiscontinuities() throws {
        let hit = try XCTUnwrap(Survey.hit(.init(x: 4,y: 1), from: .zero, to: .init(x: 10,y: 0)))
        XCTAssertEqual(hit.fraction, 0.4, accuracy: 1e-10)
        XCTAssertEqual(hit.distance, 1, accuracy: 1e-10)
        XCTAssertNil(Survey.hit(.zero, from: .zero, to: .zero))
        XCTAssertNil(Survey.hit(.zero, from: .init(x: -178,y: 2), to: .init(x: 179,y: 5), wrap: 360))
    }

    func testSurveyKeepsExactClosedAreaUntilUndo() throws {
        var sketch = DutyOrbitSurvey(active: true)
        sketch.append(p(30,179.97))
        sketch.append(p(30.01,-179.97))
        sketch.append(p(30.03,-179.95))
        let shape = try DutyImagingRegion(sketch.points)
        XCTAssertNil(sketch.region)
        XCTAssertEqual(sketch.lines.count, 2)
        sketch.closeLoop()
        XCTAssertTrue(sketch.closed)
        XCTAssertEqual(try XCTUnwrap(sketch.region).ellipsoidAreaKM2, shape.ellipsoidAreaKM2, accuracy: 1e-8)
        XCTAssertEqual(sketch.lines.count, 3)
        sketch.append(p(20,20))
        XCTAssertEqual(sketch.points.count, 3)
        sketch.undo()
        XCTAssertNil(sketch.region)
        XCTAssertEqual(sketch.points.count, 3)
        sketch.undo()
        sketch.append(p(30.01,-179.97))
        XCTAssertEqual(sketch.points.count, 2)
    }

    func testSurveyRejectsIntersectingAndAmbiguousSegments() {
        var sketch = DutyOrbitSurvey(active: true)
        sketch.append(p(0,0))
        sketch.append(p(0,180))
        XCTAssertEqual(sketch.points.count, 1)
        XCTAssertNotNil(sketch.issue)
        sketch.append(p(1,1))
        sketch.append(p(1,0))
        sketch.append(p(0,1))
        sketch.closeLoop()
        XCTAssertNil(sketch.region)
        XCTAssertNotNil(sketch.issue)
    }
}
