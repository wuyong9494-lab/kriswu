import XCTest
@testable import ShiftCore

final class DutyImagingWindowTests: XCTestCase {
    private typealias Track = DutyGlobe.Track
    private typealias Point = DutyGlobe.Point
    private typealias Site = DutyGlobe.Station
    private typealias Limits = DutyImaging.Limits
    private typealias Payload = DutyImaging.Sensor

    private let zero = Date(timeIntervalSince1970: 1_767_225_600)
    private func t(_ offset: Double) -> Date { zero.addingTimeInterval(offset) }
    private var interval: ClosedRange<Date> { t(-100)...t(100) }
    private var broad: Limits { .init(left: 45, right: 45, pitch: 90, sun: -90) }

    private func p(_ y: Double = 0, _ x: Double = 0, _ z: Double = 0) -> Point {
        Point(latitude: y, longitude: x, altitude: z)
    }

    private func arc(_ name: String = "A", shift: Double = 0) -> Track {
        Track(name: name, samples: [
            .init(date: t(-100+shift), point: p(0,-5,500)),
            .init(date: t(100+shift), point: p(0,5,500))
        ])
    }

    private func run(_ limits: Limits, _ point: Point? = nil, payload: Payload? = nil) throws -> DutyImaging.Report {
        try DutyImaging.solve(tracks: [arc()], targets: [Site(name: "P", point: point ?? p())],
                             interval: interval, limits: limits, sharedSensor: payload)
    }

    func testPitchBoundariesMatchClosedFormEquatorialSolution() throws {
        let pitch = 10.0, theta = pitch * DutyGlobe.radians
        let limits = Limits(left: 20, right: 20, pitch: pitch, sun: -90)
        let row = try XCTUnwrap(run(limits).candidates.first)
        // At the equator sin(delta+pitch) = (R+h)/R * sin(pitch) and longitude(t) = 0.05 t degrees.
        let delta = asin((Point.wgs84A + 500) / Point.wgs84A * sin(theta)) - theta
        let dt = delta / DutyGlobe.radians / 0.05
        XCTAssertEqual(row.window.start.timeIntervalSince(zero), -dt, accuracy: 0.00001)
        XCTAssertEqual(row.window.end.timeIntervalSince(zero), dt, accuracy: 0.00001)
        XCTAssertEqual(row.instant.timeIntervalSince(zero), 0, accuracy: 0.00001)
        XCTAssertFalse(row.window.clippedStart)
        XCTAssertFalse(row.window.clippedEnd)
        XCTAssertTrue(row.pass.clippedEnd)
    }

    func testSubsecondWindowFoundBetweenSamplingTimes() throws {
        let limits = Limits(left: 30, right: 30, pitch: 0.005, sun: -90)
        let row = try XCTUnwrap(run(limits, payload: Payload(pitchBias: 7.333)).candidates.first)
        XCTAssertGreaterThan(row.duration, 0.001)
        XCTAssertLessThan(row.duration, 0.03)
        XCTAssertLessThan(row.window.end, t(-1))
        let first = try XCTUnwrap(DutyImaging.geometry(track: arc(), target: p(), at: row.window.start))
        let final = try XCTUnwrap(DutyImaging.geometry(track: arc(), target: p(), at: row.window.end))
        XCTAssertEqual(first.pitch, 7.338, accuracy: 1e-6)
        XCTAssertEqual(final.pitch, 7.328, accuracy: 1e-6)
    }

    func testAsymmetricRollAndOffsetAppliedOnCorrectSide() throws {
        let limits = Limits(left: 5, right: 15, pitch: 15, sun: -90)
        XCTAssertEqual(try run(limits, p(1,0)).rejectedByRoll, 1)
        let southern = try XCTUnwrap(run(limits, p(-1,0)).candidates.first)
        XCTAssertGreaterThan(southern.best.roll, 10)
        let compensated = try XCTUnwrap(run(limits, p(1,0), payload: Payload(rollBias: -10)).candidates.first)
        XCTAssertLessThan(compensated.best.roll, -10)
    }

    func testTrackingSpeedCanSplitOnePassIntoTwoWindows() throws {
        let report = try run(broad, payload: Payload(trackingRate: 0.45))
        XCTAssertEqual(report.passes, 1)
        let rows = report.candidates
        XCTAssertEqual(rows.count, 2)
        guard rows.count == 2 else { return }
        XCTAssertLessThan(rows[0].window.end, zero)
        XCTAssertGreaterThan(rows[1].window.start, zero)
        XCTAssertNotEqual(rows[0].id, rows[1].id)
        XCTAssertEqual(rows[0].duration, rows[1].duration, accuracy: 0.001)
        let revisit = try XCTUnwrap(report.revisits.first)
        XCTAssertEqual(revisit.windows, 2)
        XCTAssertEqual(revisit.longestOutage, rows[1].window.start.timeIntervalSince(rows[0].window.end), accuracy: 0.001)
    }

    func testNonzeroStabilizationDurationAndPushbroomCenter() throws {
        var limits = broad
        limits.settle = 120
        let payload = Payload(halfAngle: 4, scanSeconds: 10)
        let row = try XCTUnwrap(run(limits, payload: payload).candidates.first)
        XCTAssertEqual(row.window.start, t(20))
        XCTAssertEqual(row.instant, t(25))
        XCTAssertEqual(row.swath?.start, row.window.start)
        XCTAssertEqual(row.swath?.end, t(30))
        limits.duration = 81
        XCTAssertEqual(try run(limits, payload: payload).rejectedByTime, 1)
        limits.duration = 0
        XCTAssertEqual(try run(limits, payload: Payload(halfAngle: 4, scanSeconds: 81)).rejectedByTime, 1)
    }

    func testGroundSamplingOptInAndPerTrackReplacement() throws {
        var limits = broad
        let ideal = Payload(focalMM: 1_000, pixelMicrons: 4)
        let noProfile = try XCTUnwrap(run(limits).candidates.first)
        XCTAssertNil(noProfile.swath)
        XCTAssertNil(noProfile.groundSampleM)
        limits.maxGSD = 2.01
        XCTAssertEqual(try run(limits).rejectedBySensor, 1)
        let report = try DutyImaging.solve(tracks: [arc(),arc("B")], targets: [Site(name: "P", point: p())],
            interval: interval, limits: limits, sharedSensor: ideal, sensors: ["A": Payload(halfAngle: 3)])
        XCTAssertEqual(report.candidates.map(\.track), ["B"])
        let row = try XCTUnwrap(report.candidates.first)
        XCTAssertEqual(try XCTUnwrap(row.groundSampleM), 2, accuracy: 1e-6)
        XCTAssertLessThan(row.duration, 200)
        XCTAssertEqual(report.rejectedBySensor, 1)
    }

    func testUnionRevisitExcludesConcurrentDuplicates() throws {
        let report = try DutyImaging.solve(tracks: [arc(),arc("B"),arc("C", shift: 300)],
              targets: [Site(name: "P", point: p())], interval: t(-200)...t(450), limits: broad)
        let summary = try XCTUnwrap(report.revisits.first)
        XCTAssertEqual(summary.trackCount, 3)
        XCTAssertEqual(summary.windows, 2)
        XCTAssertEqual(summary.available, 400, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(summary.meanSpacing), 300, accuracy: 1e-5)
        XCTAssertEqual(summary.longestOutage, 100, accuracy: 1e-5)
    }

    func testDirectionUsesActualOEMVelocityAtKnot() throws {
        let position = p(0,0,500)
        let state = DutyGlobeOEM.State(segment: 0, position: position.ecef, velocity: SIMD3(0,0,7.5))
        let orbit = Track(name: "O", samples: [.init(date: zero, point: position, state: state)])
        let frame = try XCTUnwrap(DutyImaging.geometry(track: orbit, target: p(0,1), at: zero))
        XCTAssertEqual(frame.direction, "升轨")
        XCTAssertEqual(frame.basis.forward.z, 1, accuracy: 1e-12)
        XCTAssertGreaterThan(frame.roll, 0)
        XCTAssertNil(DutyImaging.geometry(track: orbit, target: p(0,1), at: t(0.1)))
    }

    func testRayIntersectionGeodeticAltitudeAndNoFarLimb() throws {
        let origin = p(62,178,650).ecef
        let aim = p(61,-179,1.731)
        let inward = aim.ecef - origin
        let strike = try XCTUnwrap(DutyImagingSwath.intersect(origin: origin, ray: inward, height: aim.altitude))
        XCTAssertEqual(strike.latitude, aim.latitude, accuracy: 1e-8)
        XCTAssertEqual(strike.longitude, aim.longitude, accuracy: 1e-8)
        XCTAssertEqual(strike.altitude, aim.altitude, accuracy: 1e-8)
        XCTAssertNil(DutyImagingSwath.intersect(origin: origin, ray: -inward, height: 0))
        XCTAssertNil(DutyImagingSwath.intersect(origin: origin, ray: .zero, height: 0))
    }

    func testPolygonCoverageUsesEllipsoidalAreaAndRetainsTinyFootprint() throws {
        let shape = try DutyImagingRegion(DutyImagingRegion.rectangle(p(-0.5,-0.5), p(0.5,0.5)))
        let report = try DutyImaging.solve(tracks: [arc(),arc("B")], targets: [], interval: interval, limits: broad,
                                           region: shape, sharedSensor: Payload(halfAngle: 0.1))
        let result = try XCTUnwrap(report.combined)
        XCTAssertEqual(result.scenes, 2)
        XCTAssertEqual(result.areaKM2, 12_308.92, accuracy: 0.1)
        XCTAssertGreaterThan(result.coveragePercent, 0)
        XCTAssertEqual(result.coveragePercent, result.overlapPercent, accuracy: 1e-8)
        XCTAssertEqual(result.coveragePercent, result.plan.map(\.percent).reduce(0,+), accuracy: 1e-8)
        // Near nadir, compare the projected frame area against the plane limit.
        let expected = Double.pi * pow(500 * tan(0.1 * DutyGlobe.radians), 2)
        XCTAssertEqual(result.areaKM2 * result.coveragePercent / 100, expected, accuracy: 0.001)
        XCTAssertEqual(report.coverage.union, 0) // the previous 8 by 8 check missed this footprint
        XCTAssertNil(result.completedAt)
    }

    func testAntimeridianSwathAndFullCoverage() throws {
        let shape = try DutyImagingRegion(DutyImagingRegion.rectangle(p(-0.1,179.9),p(0.1,-179.9)))
        let orbit = Track(name: "X", samples: [.init(date: t(-100),point: p(0,175,500)),
                                              .init(date: t(100),point: p(0,-175,500))])
        let report = try DutyImaging.solve(tracks: [orbit], targets: [], interval: interval, limits: broad,
                                           region: shape, sharedSensor: Payload(halfAngle: 4, scanSeconds: 30))
        let result = try XCTUnwrap(report.combined)
        XCTAssertEqual(result.coveragePercent, 100, accuracy: 1e-6)
        XCTAssertEqual(result.overlapPercent, 0, accuracy: 1e-6)
        XCTAssertNotNil(result.completedAt)
        XCTAssertEqual(result.scenes, 1)
        let swath = try XCTUnwrap(report.candidates.first?.swath)
        XCTAssertTrue(swath.boundary.allSatisfy { abs($0.longitude) > 175 })
        XCTAssertEqual(try XCTUnwrap(swath.coveragePercent), 100, accuracy: 1e-6)
    }

    func testCoverageUnionOfTwoCrossingRectangles() throws {
        let region = try DutyImagingRegion(DutyImagingRegion.rectangle(p(-1,-1),p(1,1)))
        var rows = try DutyImaging.solve(tracks: [arc(),arc("B")], targets: [], interval: interval, limits: broad,
                                         region: region).candidates
        XCTAssertEqual(rows.count, 2)
        guard rows.count == 2 else { return }
        rows[0].swath = .init(boundary: DutyImagingRegion.rectangle(p(-2,-1),p(2,0)), start: zero, end: zero)
        rows[1].swath = .init(boundary: DutyImagingRegion.rectangle(p(0,-2),p(2,2)), start: zero, end: zero)
        let stats = try XCTUnwrap(DutyImagingCoverage.analyze(region: region, rows: &rows))
        XCTAssertEqual(stats.coveragePercent, 75, accuracy: 1e-8)
        XCTAssertEqual(stats.overlapPercent, 25, accuracy: 1e-8)
        XCTAssertEqual(stats.plan.map(\.percent).reduce(0,+), 75, accuracy: 1e-8)
        for row in rows { XCTAssertEqual(try XCTUnwrap(row.swath?.coveragePercent), 50, accuracy: 1e-8) }
    }

    func testRejectInvalidOptionalParameters() throws {
        for invalid in [Payload(halfAngle: .nan),Payload(scanSeconds: 0.2),Payload(pixelMicrons: 0.5),
                        Payload(focalMM: 1, pixelMicrons: .infinity),Payload(rollBias: 93),Payload(trackingRate: 0)] {
            XCTAssertThrowsError(try run(broad,payload:invalid))
        }
        var invalid = broad
        invalid.maxGSD = 0
        XCTAssertThrowsError(try run(invalid))
        invalid.maxGSD = nil
        invalid.settle = 3800
        XCTAssertThrowsError(try run(invalid))
    }

    func testDemoLaunchHasNamedTargetAndSignedRoll() throws {
        let dataset = DutyGlobe.Dataset.demo(epoch: zero)
        let site = try XCTUnwrap(dataset.stations.first)
        let track = try XCTUnwrap(dataset.tracks.first)
        let report = try DutyImaging.solve(tracks:[track], targets:[site], interval:zero...t(86_400), maxRoll:35)
        let row = try XCTUnwrap(report.candidates.first)
        XCTAssertGreaterThan(abs(row.best.roll), 0.0005)
        XCTAssertEqual(site.name,"模拟站 A")
    }

    func testAuditRetainsAllSelectedPairsEvenWithoutOpportunities() throws {
        let tracks = [arc(),arc("B",shift: 800)]
        let sites = [Site(name: "P",point: p()), Site(name: "Q",point: p(0,180))]
        let report = try DutyImaging.solve(tracks: tracks,targets: sites,interval:interval,limits:broad)
        XCTAssertEqual(report.candidates.count,1)
        XCTAssertEqual(report.trackNames,["A","B"])
        XCTAssertEqual(report.targetNames,["P","Q"])
        let missing = try XCTUnwrap(report.revisits.first { $0.target.name == "Q" })
        XCTAssertEqual(missing.windows,0)
        XCTAssertNil(missing.next)
        XCTAssertEqual(missing.longestOutage,200)
        XCTAssertEqual(missing.available,0)
    }
}
