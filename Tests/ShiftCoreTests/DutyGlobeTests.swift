import XCTest
@testable import ShiftCore

final class DutyGlobeTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_767_225_600)
    private let header = DutyGlobeCSV.header + "\n"

    private func parse(_ rows: String) throws -> DutyGlobe.Dataset {
        try DutyGlobeCSV.parse(Data((header + rows).utf8))
    }

    func testGeographicAxesAndSolstice() throws {
        let axis = DutyGlobe.Point(latitude: 0, longitude: 90).normal
        XCTAssertEqual(axis.x, 1, accuracy: 1e-10)
        XCTAssertEqual(axis.z, 0, accuracy: 1e-10)
        let iso = ISO8601DateFormatter()
        let date = try XCTUnwrap(iso.date(from: "2026-06-21T12:00:00Z"))
        let sun = DutyGlobe.sun(at: date)
        XCTAssertEqual(sun.latitude, 23.44, accuracy: 0.1)
        XCTAssertEqual(sun.longitude, 0.45, accuracy: 0.2)
        XCTAssertLessThan(sun.normal.dot(DutyGlobe.sun(at: date.addingTimeInterval(43_200)).normal), -0.65)
    }

    func testVisibilityAtNadirHorizonAndAntipode() {
        let point = DutyGlobe.Point(latitude: 0, longitude: 0, altitude: 520)
        XCTAssertEqual(point.elevation(at: .init(latitude: 0, longitude: 0)), 90, accuracy: 0.001)
        XCTAssertEqual(point.elevation(at: .init(latitude: 0, longitude: 180)), -90, accuracy: 0.001)
        let angle = point.footprintAngle(minimumElevation: 10)
        XCTAssertLessThan(angle, point.footprintAngle(minimumElevation: 0))
        for edge in point.circle(angle: angle) {
            XCTAssertEqual(edge.dot(edge), 1, accuracy: 1e-12)
            // The drawing uses a spherical footprint. Elevation uses the WGS84 ellipsoid.
            XCTAssertEqual(point.elevation(at: edge.coordinate()), 10, accuracy: 0.2)
        }
    }

    func testDemoOrbitsStableAcrossSevenDays() throws {
        let demo = DutyGlobe.Dataset.demo(epoch: epoch)
        XCTAssertNil(demo.interval)
        XCTAssertEqual(demo.stations.count, 3)
        for track in demo.tracks {
            for offset in stride(from: 0, through: 604_800, by: 9_000) {
                let point = try XCTUnwrap(track.position(at: epoch.addingTimeInterval(Double(offset))))
                XCTAssertTrue((-90...90).contains(point.latitude))
                XCTAssertTrue((-180...180).contains(point.longitude))
                XCTAssertEqual(point.normal.dot(point.normal), 1, accuracy: 1e-10)
            }
        }
        let point = try XCTUnwrap(demo.tracks.first?.position(at: epoch))
        XCTAssertGreaterThan(point.elevation(at: demo.stations[0].point), 10)
    }

    func testBundledExampleCanRoundTripAsImportedData() throws {
        var bytes = Data([0xef, 0xbb, 0xbf])
        bytes.append(DutyGlobeCSV.example(epoch: epoch))
        let result = try DutyGlobeCSV.parse(bytes)
        XCTAssertEqual(result.tracks.count, 3)
        XCTAssertEqual(result.stations.count, 3)
        XCTAssertEqual(result.tracks[0].samples.count, 61)
        XCTAssertEqual(result.interval?.lowerBound, epoch)
        XCTAssertEqual(result.interval?.upperBound, epoch.addingTimeInterval(3_600))
        XCTAssertNil(result.tracks[0].position(at: epoch.addingTimeInterval(-0.01)))
        XCTAssertNil(result.tracks[0].position(at: epoch.addingTimeInterval(3_601)))
        XCTAssertNotNil(result.tracks[0].position(at: epoch.addingTimeInterval(3_600)))
        XCTAssertNil(result.tracks[0].simulation)
    }

    func testSortedAntimeridianAndSubsecondSamples() throws {
        let dataset = try parse("""
        satellite,A,2026-01-01T00:01:00.500Z,0,-179,510
        satellite,A,2026-01-01T00:00:00.500Z,0,179,500
        """)
        let track = try XCTUnwrap(dataset.tracks.first)
        let midpoint = try XCTUnwrap(track.position(at: epoch.addingTimeInterval(30.5)))
        XCTAssertEqual(abs(midpoint.longitude), 180, accuracy: 1e-6)
        XCTAssertEqual(midpoint.altitude, 505, accuracy: 1e-6)
        XCTAssertEqual(track.path(around: epoch).first?.count, 2)
    }

    func testHolesDoNotInventOrConnectCoordinates() throws {
        let dataset = try parse("""
        satellite,A,2026-01-01T00:00:00Z,0,0,500
        satellite,A,2026-01-01T00:05:00Z,0,5,500
        satellite,A,2026-01-01T00:10:01Z,0,10,500
        satellite,A,2026-01-01T00:11:00Z,0,11,500
        """)
        let track = try XCTUnwrap(dataset.tracks.first)
        XCTAssertNotNil(track.position(at: epoch.addingTimeInterval(60)))
        XCTAssertNil(track.position(at: epoch.addingTimeInterval(301)))
        XCTAssertNotNil(track.position(at: epoch.addingTimeInterval(601)))
        XCTAssertEqual(track.path(around: epoch).map(\.count), [2, 2])
        let opposite = try parse("""
        satellite,A,2026-01-01T00:00:00Z,0,0,500
        satellite,A,2026-01-01T00:01:00Z,0,180,500
        """)
        XCTAssertNil(opposite.tracks[0].position(at: epoch.addingTimeInterval(30)))
        XCTAssertEqual(opposite.tracks[0].path(around: epoch).count, 0)
    }

    func testNoImportedStationOverwriteOfLocalData() throws {
        let csv = try parse("station,P,,15,-140,\nstation,R,,90,180,")
        let existing = DutyGlobe.Station(name: "P", point: .init(latitude: -38, longitude: 130))
        let combined = csv.addingStations([existing, .init(name: "Q", point: .init(latitude: 0, longitude: 0))])
        XCTAssertEqual(combined.stations.map(\.name), ["P", "R", "Q"])
        XCTAssertEqual(combined.stations[0].point.latitude, 15)
        XCTAssertEqual(existing.point.latitude, -38)
        XCTAssertEqual(csv.stations.count, 2)
    }

    func testRejectDamagedOrAmbiguousDataWithoutEcho() {
        let good = "satellite,PRIVATE,2026-01-01T00:00:00Z,15,90,500"
        for row in [
            "", good, good + "\n" + good, "bad,PRIVATE,,10,10,",
            "station,PRIVATE,,91,0,", "station,PRIVATE,,NaN,90,", "station,PRIVATE,,0,-181,",
            "station,PRIVATE,,0,90,\nstation,PRIVATE,,0,91,", "station,PRIVATE,,0,90,500",
            "station,,,0,90,", "station,\"PRIVATE\",,0,90,", "station,PRI,VATE,,0,90,",
            good + "\nsatellite,PRIVATE,2026-01-01T00:01:00Z,14,88,NaN",
            good + "\nsatellite,PRIVATE,2026-02-30T00:01:00Z,14,88,520",
            good + "\nsatellite,PRIVATE,2026-01-01T00:01:00,14,88,520",
            good + "\nsatellite,PRIVATE,2026-01-01T00:01:00Z,14,88,51000"
        ] {
            XCTAssertThrowsError(try parse(row)) { error in
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
            }
        }
        XCTAssertThrowsError(try DutyGlobeCSV.parse(Data(repeating: 0, count: DutyGlobeCSV.limit + 1)))
        XCTAssertThrowsError(try DutyGlobeCSV.parse(Data([0xff])))
        XCTAssertThrowsError(try parse((0...64).map { "station,S\($0),,0,0," }.joined(separator: "\n")))
    }

    func testScrubSeekHorizonAndPlaybackLimits() {
        var clock = DutyGlobe.Clock(at: epoch)
        clock.scrub(to: -60)
        XCTAssertEqual(clock.date, epoch)
        clock.resize(to: .week)
        clock.scrub(to: 604_900)
        XCTAssertEqual(clock.offset, 604_800)
        clock.resize(to: .threeDays)
        XCTAssertEqual(clock.offset, 0)
        XCTAssertEqual(clock.end.timeIntervalSince(clock.date), 259_200)
        clock.seek(epoch)
        XCTAssertEqual(clock.start, epoch)
        let stop = epoch.addingTimeInterval(50)
        XCTAssertTrue(clock.advance(seconds: 10, until: stop))
        XCTAssertFalse(clock.advance(seconds: 90, until: stop))
        XCTAssertEqual(clock.date, stop)
        clock.restart(at: epoch)
        XCTAssertFalse(clock.advance(seconds: 1_000_000, until: nil))
        XCTAssertEqual(clock.date, clock.end)
    }
}
