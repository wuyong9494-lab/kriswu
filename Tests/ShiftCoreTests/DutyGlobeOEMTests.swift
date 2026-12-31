import XCTest
@testable import ShiftCore

final class DutyGlobeOEMTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_767_225_600)
    private let header = """
    CCSDS_OEM_VERS = 2.0
    CREATION_DATE = 2026-01-01T00:00:00
    ORIGINATOR = TEST
    COMMENT All samples are synthetic.

    """

    private func segment(name: String = "PRIVATE", id: String = "2026-001A",
                         start: String = "2026-001T00:00:00", stop: String = "2026-001T00:01:00",
                         a: String = "7.0E+03 0 0 0 7.5 0", b: String = "6985 449 30 -0.5 7.46 1") -> String {
        """
        META_START
        OBJECT_NAME = \(name)
        OBJECT_ID = \(id)
        CENTER_NAME = EARTH
        REF_FRAME = ITRF2014
        TIME_SYSTEM = UTC
        START_TIME = \(start)
        STOP_TIME = \(stop)
        INTERPOLATION = HERMITE
        INTERPOLATION_DEGREE = 3
        META_STOP
        \(start) \(a)
        \(stop) \(b)

        """
    }

    private func parse(_ body: String) throws -> DutyGlobe.Dataset {
        let source = "\u{feff}\n" + header + body
        return try DutyGlobeCSV.parse(Data(source.replacingOccurrences(of: "\n", with: "\r\n").utf8))
    }

    func testCubicHermiteUsesRotatingFrameVelocitiesAndEpochFractions() throws {
        let data = try parse(segment(start: "2026-001T00:00:00.123456", stop: "2026-01-01T00:01:00.123456000Z"))
        let start = epoch.addingTimeInterval(0.123456)
        XCTAssertEqual(data.interval?.lowerBound, start)
        XCTAssertEqual(data.interval?.upperBound, start.addingTimeInterval(60))
        XCTAssertTrue(data.stations.isEmpty)
        let track = try XCTUnwrap(data.tracks.first)
        XCTAssertTrue(track.isOEM)
        XCTAssertNil(track.simulation)
        XCTAssertNil(track.position(at: start.addingTimeInterval(-0.001)))
        XCTAssertNil(track.position(at: start.addingTimeInterval(60.001)))
        XCTAssertEqual(track.position(at: start)?.latitude, 0)
        let middle = try XCTUnwrap(track.position(at: start.addingTimeInterval(30)))
        // At t=1/2 the two endpoint derivatives carry weights +span/8 and -span/8.
        XCTAssertEqual(middle.ecef.x, 6996.25, accuracy: 1e-8)
        XCTAssertEqual(middle.ecef.y, 224.8, accuracy: 1e-8)
        XCTAssertEqual(middle.ecef.z, 7.5, accuracy: 1e-8)
        let path = try XCTUnwrap(track.sampledPath(around: start.addingTimeInterval(30), span: 40).first)
        XCTAssertEqual(path.map { $0.date.timeIntervalSince(start) }, [10, 30, 50])
        XCTAssertEqual(path[1].point.altitude, middle.altitude, accuracy: 1e-8)
    }

    func testSyntheticEquatorialOverflightMatchesAnalyticZenithAndMaskCrossings() throws {
        // Circular prograde orbit with a uniformly rotating Earth. Zenith halfway through the file.
        let earth = 6_378.137, radius = earth + 500
        let rate = sqrt(398_600.4418 / pow(radius, 3)) - 2 * Double.pi / 86_164.0905
        let rows = stride(from: 0, through: 1200, by: 30).map { seconds -> String in
            let t = String(format: "2026-001T00:%02d:%02d", seconds / 60, seconds % 60)
            let angle = rate * Double(seconds - 600)
            let x = radius * cos(angle), y = radius * sin(angle)
            return "\(t) \(x) \(y) 0 \(-rate * y) \(rate * x) 0"
        }
        let file = try parse("""
        META_START
        OBJECT_NAME = SIM-EQUATOR
        OBJECT_ID = 2026-001A
        CENTER_NAME = EARTH
        REF_FRAME = ITRF2014
        TIME_SYSTEM = UTC
        START_TIME = 2026-001T00:00:00
        STOP_TIME = 2026-001T00:20:00
        META_STOP
        \(rows.joined(separator: "\n"))
        """)
        let origin = DutyGlobe.Station(name: "Origin", point: .init(latitude: 0, longitude: 0))
        let interval = try XCTUnwrap(file.interval)
        let report = try DutyGlobeAccess.solve(tracks: file.tracks, stations: [origin], interval: interval, minimum: 10)
        let window = try XCTUnwrap(report.windows.first)
        let mask = 10.0 * Double.pi / 180
        let halfPass = (acos(cos(mask) * earth / radius) - mask) / rate
        XCTAssertEqual(report.windows.count, 1)
        XCTAssertEqual(window.start.timeIntervalSince(epoch), 600 - halfPass, accuracy: 0.0001)
        XCTAssertEqual(window.end.timeIntervalSince(epoch), 600 + halfPass, accuracy: 0.0001)
        XCTAssertEqual(window.peak.timeIntervalSince(epoch), 600, accuracy: 0.0001)
        XCTAssertEqual(window.elevation, 90, accuracy: 1e-6)
        XCTAssertEqual(window.rangeKM, 500, accuracy: 1e-6)
    }

    func testMultipleSatellitesWGS84EllipsoidPolesAndLeapYear() throws {
        let a = "-4308.428049062054 2979.960725127836 -4890.079339328727 0 0 0"
        let b = "0 0 6856.752314245179 0 0 0"
        let first = segment(name: "星乙", start: "2024-366T23:59:00", stop: "2025-001T00:00:00", a: a, b: a)
        let pole = segment(name: "A", id: "2026-001B", a: b, b: b).replacingOccurrences(of: "ITRF2014", with: "WGS84")
        let parsed = try parse(first + pole)
        XCTAssertEqual(parsed.tracks.map(\.name), ["A", "星乙"])
        let polar = try XCTUnwrap(parsed.tracks[0].position(at: epoch))
        XCTAssertEqual(polar.latitude, 90, accuracy: 1e-10)
        XCTAssertEqual(polar.longitude, 0)
        XCTAssertEqual(polar.altitude, 500, accuracy: 1e-8)
        let point = try XCTUnwrap(parsed.tracks[1].samples.first?.point)
        XCTAssertEqual(point.latitude, -43.2, accuracy: 1e-10)
        XCTAssertEqual(point.longitude, 145.33, accuracy: 1e-10)
        XCTAssertEqual(point.altitude, 798.125, accuracy: 1e-8)
        XCTAssertEqual(parsed.interval?.lowerBound, ISO8601DateFormatter().date(from: "2024-12-31T23:59:00Z"))
    }

    func testShortSegmentBreaksAndLongHolesRemainUnavailable() throws {
        let pair = segment() + segment(start: "2026-001T00:01:02", stop: "2026-001T00:01:04",
                                       a: "7000 0 0 0 0 0", b: "7000 0 0 0 0 0")
        let hole = segment(start: "2026-001T00:02:00", stop: "2026-001T00:07:01")
        let track = try XCTUnwrap(parse(pair + hole).tracks.first)
        XCTAssertEqual(track.path(around: epoch).map(\.count), [4, 2])
        XCTAssertNil(track.position(at: epoch.addingTimeInterval(61)))
        XCTAssertNotNil(track.position(at: epoch.addingTimeInterval(63)))
        XCTAssertNotNil(track.position(at: epoch.addingTimeInterval(120)))
        XCTAssertNil(track.position(at: epoch.addingTimeInterval(121)))
        XCTAssertNotNil(track.position(at: epoch.addingTimeInterval(421)))
        XCTAssertTrue(track.path(around: epoch.addingTimeInterval(61), span: 1).isEmpty)
    }

    func testRejectUnsupportedAmbiguousOrTruncatedDataWithoutEchoingNames() {
        let base = segment()
        let changes = [
            ("ITRF2014", "J2000"), ("ITRF2014", "GCRF"), ("ITRF2014", "TEME"), ("ITRF2014", "ITRF_BAD"),
            ("UTC", "TAI"), ("EARTH", "MARS"), ("2026-001", "2026-366"), ("2026-001", "2026-02-29"),
            ("00:00:00", "00:00:60"), ("00:00:00", "00:00:00+01:00"), ("00:01:00", "00:00:00"),
            ("00:01:00 6985", "00:01:01 6985"), ("00:00:00 7.0", "00:00:01 7.0"),
            ("7.0E+03", "1.0"), ("7.0E+03", "7000000"), ("7.0E+03", "NaN"), ("7.5", "1e999"),
            ("7.5", "21"), ("7.5", "0x1p0"), ("6985", "-6985"), ("7.46 1", "7.46 1 1 2 3"),
            ("META_STOP", "TIME_SYSTEM = UTC\nMETA_STOP"), ("META_STOP", "USEABLE_STOP_TIME = 2026-001T00:00:50\nMETA_STOP"),
            ("META_STOP", ""), ("META_START", ""), ("OBJECT_NAME", "UNKNOWN")
        ]
        var bad = changes.map { base.replacingOccurrences(of: $0.0, with: $0.1) }
        bad += ["", base + base, base + "META_START", base + "COVARIANCE_START",
                base + segment(name: "B"), base + segment(id: "2026-001B"),
                String(base.dropLast(45)), base + String(repeating: "x", count: 513)]
        for text in bad {
            XCTAssertThrowsError(try parse(text)) { error in
                XCTAssertTrue(error is DutyGlobeCSV.Problem)
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
            }
        }
    }

    func testRejectEarthCrossingHermiteArcWithValidKnots() {
        let arc = segment(stop: "2026-001T00:05:00", a: "6800 0 0 -8 0 0", b: "6800 0 0 8 0 0")
        XCTAssertThrowsError(try parse(arc))
    }

    func testOEMImportLimitsIncludeMetadataAndWholeFile() throws {
        let full = (1...64).map { segment(name: "S\($0)", id: "ID\($0)") }.joined()
        XCTAssertEqual(try parse(full).tracks.count, 64)
        XCTAssertThrowsError(try parse(full + segment()))
        XCTAssertThrowsError(try parse(String(repeating: "\n", count: DutyGlobeCSV.maxRows) + segment()))
    }

    func testCSVStationHeightIsOptionalAndBounded() throws {
        let header = DutyGlobeCSV.header + "\n"
        let stations = try DutyGlobeCSV.parse(Data((header + "station,S,,0,0,\nstation,T,,0,0,2.25").utf8)).stations
        XCTAssertEqual(stations.map { $0.point.altitude }, [0, 2.25])
        for height in ["-1", "11", "NaN", "Inf"] {
            XCTAssertThrowsError(try DutyGlobeCSV.parse(Data((header + "station,S,,0,0," + height).utf8)))
        }
    }
}
