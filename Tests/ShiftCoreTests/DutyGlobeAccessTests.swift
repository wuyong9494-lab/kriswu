import XCTest
@testable import ShiftCore

final class DutyGlobeAccessTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_767_225_600)
    private let station = DutyGlobe.Station(name: "站", point: .init(latitude: 0, longitude: 0))

    private func at(_ second: Double) -> Date { epoch.addingTimeInterval(second) }

    private func track(_ samples: [(Double, Double)], name: String = "A") -> DutyGlobe.Track {
        .init(name: name, samples: samples.map {
            .init(date: at($0.0), point: .init(latitude: 0, longitude: $0.1, altitude: 500))
        })
    }

    private func solve(_ tracks: [DutyGlobe.Track], _ range: ClosedRange<Double>,
                       minimum: Double = 10) throws -> DutyGlobeAccess.Report {
        try DutyGlobeAccess.solve(tracks: tracks, stations: [station],
                                  interval: at(range.lowerBound)...at(range.upperBound), minimum: minimum)
    }

    func testWGS84KnownLocalEastNorthUpAndStationHeight() throws {
        let ground = DutyGlobe.Station(name: "B", point: .init(latitude: 40, longitude: 116, altitude: 1.5))
        let point = DutyGlobe.Point(latitude: 51, longitude: 129, altitude: 750)
        // Reference via the ECEF difference rotated into local east, north and up.
        XCTAssertEqual(point.elevation(at: ground.point), 16.805227040911287, accuracy: 1e-10)
        let orbit = DutyGlobe.Track(name: "A", samples: [.init(date: epoch, point: point), .init(date: at(30), point: point)])
        let result = try DutyGlobeAccess.solve(tracks: [orbit], stations: [ground], interval: epoch...at(30), minimum: 16)
        let window = try XCTUnwrap(result.windows.first)
        XCTAssertEqual(window.rangeKM, 1_831.25823930095, accuracy: 1e-8)
        XCTAssertTrue(window.clippedStart && window.clippedEnd)
        XCTAssertTrue(result.partial.isEmpty)
    }

    func testEquatorialAnalyticRisePeakAndSet() throws {
        let orbit = track([(0, -36), (240, 24)])
        let report = try solve([orbit], 0...240)
        XCTAssertEqual(report.windows.count, 1)
        let pass = try XCTUnwrap(report.windows.first)
        let angle = acos(cos(10 * DutyGlobe.radians) * 6_378.137 / 6_878.137) / DutyGlobe.radians - 10
        XCTAssertEqual(pass.start.timeIntervalSince(epoch), 144 - 4 * angle, accuracy: 1e-5)
        XCTAssertEqual(pass.end.timeIntervalSince(epoch), 144 + 4 * angle, accuracy: 1e-5)
        XCTAssertEqual(pass.peak.timeIntervalSince(epoch), 144, accuracy: 1e-5)
        XCTAssertEqual(pass.elevation, 90, accuracy: 1e-5)
        XCTAssertEqual(pass.rangeKM, 500, accuracy: 1e-6)
        XCTAssertFalse(pass.clippedStart || pass.clippedEnd)
        let clipped = try XCTUnwrap(solve([orbit], 125.5...139.75).windows.first)
        XCTAssertEqual(clipped.start, at(125.5))
        XCTAssertEqual(clipped.end, at(139.75))
        XCTAssertEqual(clipped.peak, clipped.end)
        XCTAssertTrue(clipped.clippedStart && clipped.clippedEnd)
    }

    func testNarrowInteriorPassCloseToLeftEdgeAndAcrossAntimeridian() throws {
        let orbit = track([(0, 179.999), (18, -177)])
        let ground = DutyGlobe.Station(name: "B", point: .init(latitude: 0, longitude: 180))
        let result = try DutyGlobeAccess.solve(tracks: [orbit], stations: [ground],
                                              interval: epoch...at(18), minimum: 89.999)
        let pass = try XCTUnwrap(result.windows.first)
        XCTAssertEqual(pass.peak.timeIntervalSince(epoch), 18 * 0.001 / 3.001, accuracy: 1e-5)
        XCTAssertLessThan(pass.end.timeIntervalSince(pass.start), 0.001)
        XCTAssertTrue(pass.start > epoch && pass.start < pass.peak && pass.peak < pass.end)
    }

    func testGrazingPeakBetweenSamplesAndNoFalsePositiveAboveIt() throws {
        let ground = DutyGlobe.Station(name: "B", point: .init(latitude: 10, longitude: 0))
        let orbit = track([(0, -1.24), (25, 1.76)])
        let top = DutyGlobe.Point(latitude: 0, longitude: 0, altitude: 500).elevation(at: ground.point)
        func windows(_ minimum: Double) throws -> [DutyGlobeAccess.Window] {
            try DutyGlobeAccess.solve(tracks: [orbit], stations: [ground],
                                      interval: epoch...at(25), minimum: minimum).windows
        }
        let pass = try XCTUnwrap(windows(top - 1e-7).first)
        XCTAssertEqual(pass.elevation, top, accuracy: 1e-8)
        XCTAssertEqual(pass.peak.timeIntervalSince(epoch), 25 * 1.24 / 3, accuracy: 1e-4)
        XCTAssertLessThan(pass.end.timeIntervalSince(pass.start), 0.05)
        XCTAssertTrue(try windows(top + 1e-7).isEmpty)
    }

    func testCoverageGapsNeverJoinedAndNoExtrapolation() throws {
        let broken = track([(0, 0), (10, 0), (311, 0), (320, 0)])
        let unavailable = track([(1, 0), (2, 180)], name: "B")
        let outside = track([(400, 0), (500, 0)], name: "C")
        let hidden = track([(-10, 100), (100, 100), (330, 100)], name: "D")
        let report = try solve([broken, unavailable, outside, hidden], -10...330)
        XCTAssertEqual(report.unavailable, ["B", "C"])
        XCTAssertEqual(report.partial, ["A"])
        XCTAssertEqual(report.windows.map(\.start), [at(0), at(311)])
        XCTAssertEqual(report.windows.map(\.end), [at(10), at(320)])
        XCTAssertTrue(report.windows.allSatisfy { $0.clippedStart && $0.clippedEnd })
        XCTAssertEqual(try solve([broken], 10...311).unavailable, ["A"])
    }

    func testMultipleStationsTracksOrderAndPeakAcrossKnots() throws {
        let samples = [(0.0, 5.0), (10, 1), (20, 2), (30, 0), (40, 3)]
        let result = try DutyGlobeAccess.solve(
            tracks: [track(samples, name: "B"), track(samples)],
            stations: [.init(name: "B", point: station.point), .init(name: "A", point: station.point)],
            interval: epoch...at(40), minimum: 10)
        XCTAssertEqual(result.windows.map(\.track), ["A", "A", "B", "B"])
        XCTAssertEqual(result.windows.map(\.station.name), ["A", "B", "A", "B"])
        XCTAssertEqual(Set(result.windows.map(\.id)).count, 4)
        XCTAssertTrue(result.windows.allSatisfy { $0.peak == at(30) })
    }

    func testHermiteInteriorMaximumAndDipInOneSegment() throws {
        // Y(t) = 100 + 240t(1-t)(1-2t), with t in [0,1]. Both endpoint slopes agree.
        let state = DutyGlobeOEM.State(segment: 1, position: .init(6_878.137, 100, 0),
                                       velocity: .init(0, 8, 0))
        let orbit = DutyGlobe.Track(name: "A", samples: [epoch, at(30)].map {
            .init(date: $0, point: DutyGlobeOEM.State.geodetic(state.position), state: state)
        })
        let pass = try XCTUnwrap(solve([orbit], 0...30, minimum: 80).windows.first)
        XCTAssertEqual(pass.peak.timeIntervalSince(epoch), 15 + 5 * sqrt(3.0), accuracy: 1e-4)
        XCTAssertEqual(pass.rangeKM, hypot(500, 100 - 40 / sqrt(3.0)), accuracy: 1e-7)
        let split = try solve([orbit], 0...30, minimum: 78)
        XCTAssertEqual(split.windows.count, 2)
        XCTAssertEqual(split.windows.map(\.clippedStart), [true, false])
        XCTAssertEqual(split.windows.map(\.clippedEnd), [false, true])
    }

    func testWindowLimitDoesNotSilentlyTruncateResults() throws {
        let stations = (0..<64).map { DutyGlobe.Station(name: String($0), point: station.point) }
        let points = (0..<157).flatMap { i -> [(Double, Double)] in
            let start = Double(i) * 302
            return [(start, 0), (start + 1, 0)]
        }
        XCTAssertThrowsError(try DutyGlobeAccess.solve(tracks: [track(points)], stations: stations,
                                                        interval: epoch...at(50_000), minimum: 90)) {
            XCTAssertTrue($0.localizedDescription.contains("10,000"))
        }
    }

    func testInvalidRequestsAndCancellation() async throws {
        let orbit = track([(0, 0), (300, 0)], name: "PRIVATE")
        for invalid in [-1, 91, Double.nan, .infinity] {
            XCTAssertThrowsError(try solve([orbit], 0...100, minimum: invalid)) {
                XCTAssertFalse($0.localizedDescription.contains("PRIVATE"))
            }
        }
        XCTAssertThrowsError(try solve([], 0...1))
        XCTAssertThrowsError(try solve([orbit], 0...0))
        XCTAssertThrowsError(try solve([orbit], 0...604_801))
        let range = epoch...at(60), observer = station
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try DutyGlobeAccess.solve(tracks: [orbit], stations: [observer], interval: range, minimum: 0)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
