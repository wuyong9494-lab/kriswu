import XCTest
@testable import ShiftCore

final class DutyWorldFootprintTests: XCTestCase {
    private typealias Pose = DutyImagingAttitude
    private typealias Point = DutyGlobe.Point
    private typealias Frame = DutyWorldFootprint
    private func t(_ offset: Double) -> Date { Date(timeIntervalSince1970:1_767_225_600+offset) }
    private func moving(_ meridian: Double = 0) -> DutyGlobe.Track {
        .init(name:"S",samples:[-100.0,100.0].map {
            let longitude = (meridian + $0/20).remainder(dividingBy:360)
            return .init(date:t($0),point:.init(latitude:0,longitude:longitude,altitude:500))
        })
    }
    private func opportunity(_ angle: Double? = 4, duration: Double? = nil,
                             lat: Double = 0, lon: Double = 0, height: Double = 0) throws -> DutyImaging.Candidate {
        let point = Point(latitude:lat,longitude:lon,altitude:height)
        let report = try DutyImaging.solve(tracks:[moving(lon)],targets:[.init(name:"P",point:point)],
                                           interval:t(-100)...t(100),limits:.init(left:45,right:45,pitch:90,sun:-90),
                                           sharedSensor:angle.map { .init(halfAngle:$0,scanSeconds:duration) })
        return try XCTUnwrap(report.candidates.first)
    }
    private func rotation(_ end: String) throws -> Pose {
        let lines = [Pose.rotationHeader,"S,2026-01-01T00:00:00Z,0,0,0,1","S,2026-01-01T00:00:10Z,"+end]
        return try Pose(Data(lines.joined(separator:"\n").utf8))
    }

    func testPreservesSensorTwistAndQuaternionSign() throws {
        // This 120° rotation cyclically permutes the axes. Halfway through,
        // both +X and +Z differ from an interpolation of boresights alone.
        for last in ["0.5,0.5,0.5,0.5","-0.5,-0.5,-0.5,-0.5"] {
            let pose = try rotation(last)
            let sample = try XCTUnwrap(pose.orientation("S",at:t(5)))
            XCTAssertEqual(sample.gap,10)
            XCTAssertEqual(sample.value.x,2.0/3,accuracy:1e-10)
            XCTAssertEqual(sample.value.y,-1.0/3,accuracy:1e-10)
            XCTAssertEqual(try XCTUnwrap(sample.across).y,2.0/3,accuracy:1e-10)
            XCTAssertEqual(pose.axis("S",at:t(5))?.value,sample.value)
            XCTAssertNil(pose.orientation("S",at:t(11)))
        }
        XCTAssertNil(try rotation("0,1,0,0").orientation("S",at:t(5)))
        XCTAssertEqual(try rotation("0,0,0,-1").orientation("S",at:t(5))?.across?.x,1)
    }

    func testEllipsoidConeAtReferenceHeightAcrossDateline() throws {
        let row = try opportunity(lat:1,lon:180,height:2)
        let view = try XCTUnwrap(Frame.project(row,track:moving(180),at:row.instant))
        XCTAssertEqual(view.source,.tracking)
        XCTAssertEqual(view.path.count,65)
        XCTAssertEqual(view.path.first?.longitude,view.path.last?.longitude)
        XCTAssertLessThan(try XCTUnwrap(view.roll),0)
        XCTAssertEqual(try XCTUnwrap(view.offset),0,accuracy:1e-6)
        XCTAssertTrue(view.path.contains { $0.longitude < -179 })
        XCTAssertTrue(view.path.contains { $0.longitude > 179 })
        let origin = row.best.satellite.ecef
        let direction = (row.target.point.ecef-origin)/row.best.range
        for p in view.path {
            XCTAssertEqual(p.altitude,2)
            let ray = p.ecef-origin
            XCTAssertEqual(acos((direction*ray).sum()/sqrt((ray*ray).sum()))/DutyGlobe.radians,4,accuracy:1e-6)
        }
    }

    func testPushbroomMatchesCandidateBoundaryWithoutRetargeting() throws {
        let row = try opportunity(duration:10,lat:-1)
        let strip = try XCTUnwrap(row.swath)
        let first = try XCTUnwrap(Frame.project(row,track:moving(),at:strip.start))
        XCTAssertEqual(first.source,.fixed)
        XCTAssertTrue(first.line)
        XCTAssertEqual(first.path.count,17)
        XCTAssertNil(first.inside)
        XCTAssertGreaterThan(try XCTUnwrap(first.roll),0)
        XCTAssertEqual(try XCTUnwrap(first.roll),row.best.roll,accuracy:1e-9)
        XCTAssertGreaterThan(try XCTUnwrap(first.offset),1)
        let halfway = try XCTUnwrap(Frame.project(row,track:moving(),at:row.instant))
        let ring = halfway.outline(strip)
        XCTAssertLessThan(ring.count,strip.boundary.count)
        XCTAssertGreaterThan(ring.count,halfway.path.count)
        XCTAssertEqual(ring.first?.longitude,ring.last?.longitude)
        XCTAssertTrue(ring.contains { $0.latitude == halfway.path[8].latitude && $0.longitude == halfway.path[8].longitude })
        let edge = try XCTUnwrap(first.path.first)
        XCTAssertEqual(edge.latitude,strip.boundary[0].latitude,accuracy:1e-8)
        XCTAssertEqual(edge.longitude,strip.boundary[0].longitude,accuracy:1e-8)
        let end = try XCTUnwrap(Frame.project(row,track:moving(),at:strip.end))
        XCTAssertGreaterThan(try XCTUnwrap(end.center?.longitude),try XCTUnwrap(first.center?.longitude))
        XCTAssertEqual(Frame.project(row,track:moving(),at:strip.end.addingTimeInterval(1))?.limit,.outOfScan)
    }

    func testImportedCameraDoesNotInventFieldOrLine() throws {
        let line = try opportunity(duration:10,lat:-1)
        let pose = try Pose(Data((Pose.vectorHeader+"\nS,2026-01-01T00:00:00Z,-1,0,0").utf8))
        let unknown = try XCTUnwrap(Frame.project(line,track:moving(),at:t(0),attitude:pose))
        XCTAssertEqual(unknown.limit,.transverse)
        XCTAssertEqual(unknown.source,.vector)
        XCTAssertTrue(unknown.path.isEmpty)
        XCTAssertEqual(try XCTUnwrap(unknown.center?.latitude),0,accuracy:1e-8)
        let absent = try XCTUnwrap(Frame.project(line,track:moving(),at:t(1),attitude:pose))
        XCTAssertNil(absent.center)
        XCTAssertEqual(absent.limit,.gap)
        let q = "S,2026-01-01T00:00:00Z,0,-0.707106781,0,0.707106781"
        let rotation = try Pose(Data((Pose.rotationHeader+"\n"+q).utf8))
        let measured = try XCTUnwrap(Frame.project(line,track:moving(),at:t(0),attitude:rotation))
        XCTAssertEqual(measured.source,.rotation)
        XCTAssertEqual(measured.path.count,17)
        XCTAssertEqual(measured.outline(line.swath).count,measured.path.count)
        XCTAssertGreaterThan(try XCTUnwrap(measured.path.last?.latitude),0)
        XCTAssertNil(measured.inside)
        XCTAssertEqual(Frame.project(try opportunity(nil),track:moving(),at:t(0))?.limit,.missing)
        XCTAssertEqual(Frame.project(try opportunity(lat:1),track:moving(),at:t(0),attitude:pose)?.inside,false)
    }

    func testNoInventedRaysAtLimbOrAboveHorizon() throws {
        let row = try opportunity(12)
        let csv = Pose.vectorHeader+"\nS,2026-01-01T00:00:00Z,-0.5,0.86602540378,0\nS,2026-01-01T00:00:01Z,1,0,0"
        let pose = try Pose(Data(csv.utf8))
        let limb = try XCTUnwrap(Frame.project(row,track:moving(),at:t(0),attitude:pose))
        XCTAssertNotNil(limb.center)
        XCTAssertTrue(limb.path.isEmpty)
        XCTAssertEqual(limb.limit,.limb)
        let missing = try XCTUnwrap(Frame.project(row,track:moving(),at:t(1),attitude:pose))
        XCTAssertNil(missing.center)
        XCTAssertEqual(missing.limit,.axis)
        XCTAssertNil(Frame.project(row,track:moving(),at:t(-101)))
    }
}
