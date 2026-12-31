import XCTest
@testable import ShiftCore

final class DutyClassicalOrbitTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 946_728_000) // J2000 noon, UTC ≈ UT1

    private func orbit(name: String = "A", date: Date? = nil, a: Double = 7_000, e: Double = 0,
                       i: Double = 0, node: Double = 0, w: Double = 0,
                       anomaly: Double = 0, mean: Bool = false) throws -> DutyGlobe.Track {
        try DutyClassicalOrbit.track(name: name, epoch: date ?? epoch, semiMajorKM: a, eccentricity: e,
                                     inclination: i, raan: node, argument: w, anomaly: anomaly, meanAnomaly: mean)
    }

    func testJ2000SiderealAngleAndStationaryVelocity() {
        let radius = 42_164.0
        let state = DutyClassicalOrbit.earthFixed(position: .init(radius, 0, 0),
                                                   velocity: .init(0, radius * 7.29211514670698e-5, 0), at: epoch)
        let point = DutyGlobeOEM.State.geodetic(state.position)
        XCTAssertEqual(point.longitude, 360 - 280.460618375, accuracy: 1e-10)
        XCTAssertEqual(point.latitude, 0, accuracy: 1e-10)
        XCTAssertEqual(point.altitude, radius - 6_378.137, accuracy: 1e-9)
        XCTAssertEqual(state.velocity.x, 0, accuracy: 1e-12)
        XCTAssertEqual(state.velocity.y, 0, accuracy: 1e-12)
        XCTAssertEqual(state.velocity.z, 0, accuracy: 1e-12)
    }

    func testRetrogradeStateFromIndependentCartesianElements() throws {
        // Inertial r = (-6045, -3490, 2500) km, v = (-3.457, 6.618, 2.533) km/s.
        // Inverted using angular momentum and eccentricity vectors, μ = 398600.4418.
        let date = Date(timeIntervalSince1970: 1_767_225_600)
        let track = try orbit(date: date, a: 8_788.08176727967, e: 0.17121118195416915,
                              i: 153.2492285182475, node: 255.27928533439618,
                              w: 20.068139973005408, anomaly: 28.445804984192076)
        let state = try XCTUnwrap(track.samples.first?.state)
        XCTAssertEqual(state.position.x, -2_311.463918329, accuracy: 1e-6)
        XCTAssertEqual(state.position.y, 6_586.293309158, accuracy: 1e-6)
        XCTAssertEqual(state.position.z, 2_500, accuracy: 1e-8)
        XCTAssertEqual(state.velocity.x, 7.623578235191, accuracy: 1e-9)
        XCTAssertEqual(state.velocity.y, 2.341585820017, accuracy: 1e-9)
        XCTAssertEqual(state.velocity.z, 2.533, accuracy: 1e-10)
    }

    func testCircularOrbitCoveragePeriodAndHermiteMidpoint() throws {
        let a = cbrt(398_600.4418 * pow(6_000 / (2 * Double.pi), 2))
        let date = epoch.addingTimeInterval(0.125)
        let track = try orbit(name: "  A  ", date: date, a: a)
        XCTAssertEqual(track.name, "A")
        XCTAssertNil(track.simulation)
        XCTAssertEqual(track.samples.count, 2_881)
        XCTAssertTrue(track.samples.enumerated().allSatisfy { i, sample in
            sample.date == date.addingTimeInterval(Double(i * 30)) && sample.state != nil
        })
        XCTAssertNil(track.position(at: date.addingTimeInterval(-0.01)))
        XCTAssertNil(track.position(at: date.addingTimeInterval(86_400.01)))
        let start = try XCTUnwrap(track.position(at: date))
        let rotation = 360.9856473662862 / 86_400
        for seconds in [15.0, 1_500, 6_000] {
            let point = try XCTUnwrap(track.position(at: date.addingTimeInterval(seconds)))
            let angle = start.longitude + seconds * (360 / 6_000 - rotation)
            XCTAssertEqual(point.longitude, angle.remainder(dividingBy: 360), accuracy: 1e-7)
            XCTAssertEqual(point.altitude, a - 6_378.137, accuracy: 0.0001)
        }
    }

    func testHighEccentricityPolarPerigeeAndApogee() throws {
        let a = cbrt(398_600.4418 * pow(43_200 / (2 * Double.pi), 2))
        let track = try orbit(a: a, e: 0.74, i: 90, w: 90)
        let perigee = try XCTUnwrap(track.position(at: epoch))
        let apogee = try XCTUnwrap(track.position(at: epoch.addingTimeInterval(21_600)))
        XCTAssertEqual(perigee.latitude, 90, accuracy: 1e-8)
        XCTAssertEqual(apogee.latitude, -90, accuracy: 1e-8)
        XCTAssertEqual(perigee.altitude, a * 0.26 - 6_356.752314245, accuracy: 1e-7)
        XCTAssertEqual(apogee.altitude, a * 1.74 - 6_356.752314245, accuracy: 1e-7)
    }

    func testGeneratedTrackPassesOverGreenwichAtTenMinutes() throws {
        let a = cbrt(398_600.4418 * pow(6_000 / (2 * Double.pi), 2))
        let gmst = 280.460618375 + 360.9856473662862 * 600 / 86_400
        let track = try orbit(a: a, node: gmst - 36)
        let station = DutyGlobe.Station(name: "S", point: .init(latitude: 0, longitude: 0))
        let report = try DutyGlobeAccess.solve(tracks: [track], stations: [station],
                                              interval: epoch...epoch.addingTimeInterval(1_200), minimum: 10)
        XCTAssertEqual(report.windows.count, 1)
        let pass = try XCTUnwrap(report.windows.first)
        XCTAssertEqual(pass.peak.timeIntervalSince(epoch), 600, accuracy: 0.001)
        XCTAssertEqual(pass.elevation, 90, accuracy: 1e-6)
        XCTAssertEqual(pass.rangeKM, a - 6_378.137, accuracy: 1e-5)
        XCTAssertFalse(pass.clippedStart || pass.clippedEnd)
    }

    func testTrueAndMeanAnomalyGiveSameEllipticTrajectory() throws {
        // e = 1/2, E = π/2 imply ν = 120°, M = π/2 − 1/2.
        let fromTrue = try orbit(a: 15_000, e: 0.5, i: 70, node: 88, w: 210, anomaly: 120)
        let fromMean = try orbit(a: 15_000, e: 0.5, i: 70, node: 88, w: 210,
                                 anomaly: 90 - 90 / .pi, mean: true)
        for index in [0, 10, 111, 2_880] {
            let lhs = try XCTUnwrap(fromTrue.samples[index].state)
            let rhs = try XCTUnwrap(fromMean.samples[index].state)
            for axis in 0...2 {
                XCTAssertEqual(lhs.position[axis], rhs.position[axis], accuracy: 1e-7)
                XCTAssertEqual(lhs.velocity[axis], rhs.velocity[axis], accuracy: 1e-10)
            }
        }
    }

    func testInvalidElementsHeightAndEpochDoNotEchoData() {
        XCTAssertThrowsError(try orbit(name: "private\nname")) { error in
            XCTAssertFalse(error.localizedDescription.contains("private"))
        }
        XCTAssertThrowsError(try orbit(name: " "))
        XCTAssertThrowsError(try orbit(date: Date(timeIntervalSince1970: .infinity)))
        XCTAssertThrowsError(try orbit(date: Date(timeIntervalSince1970: 253_402_214_400)))
        XCTAssertThrowsError(try orbit(a: .nan))
        XCTAssertThrowsError(try orbit(a: 6_458))
        XCTAssertThrowsError(try orbit(a: 7_000, e: 0.1))
        XCTAssertThrowsError(try orbit(a: 56_379))
        XCTAssertThrowsError(try orbit(a: 56_370, i: 90))
        XCTAssertThrowsError(try orbit(e: 1))
        XCTAssertThrowsError(try orbit(e: -0.001))
        XCTAssertThrowsError(try orbit(i: 181))
        XCTAssertThrowsError(try orbit(node: .nan))
        XCTAssertThrowsError(try orbit(w: 361))
        XCTAssertThrowsError(try orbit(anomaly: -1))
    }

    func testCancelledPropagation() async throws {
        let date = epoch
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DutyClassicalOrbit.track(name: "A", epoch: date, semiMajorKM: 7_000, eccentricity: 0.01,
                                                inclination: 90, raan: 0, argument: 0, anomaly: 0, meanAnomaly: false)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
