import XCTest
@testable import ShiftCore

final class DutyOrbitAuditTests: XCTestCase {
    private let origin = Date(timeIntervalSince1970: 1_767_225_600)
    private let zero = DutyGlobe.Station(name: "A", point: .init(latitude: 0, longitude: 0))
    private let far = DutyGlobe.Station(name: "B", point: .init(latitude: 50, longitude: 60))

    private func time(_ t: Double) -> Date { origin.addingTimeInterval(t) }

    private func orbit(_ name: String, _ values: [(Double, Double)] = [(0, -24), (240, 24)]) -> DutyGlobe.Track {
        .init(name: name, samples: values.map {
            .init(date: time($0.0), point: .init(latitude: 0, longitude: $0.1, altitude: 500))
        })
    }

    private func pass(_ id: Int, _ start: Double, _ end: Double?, name: String = "P", number: String = "",
                      station: String = "A", review: Bool = false) -> DutyPlanner.Pass {
        let row = PassPlanRow(satelliteID: number, satellite: name, station: station,
                              recognitionIssues: review ? ["?"] : nil)
        return .init(id: id, row: row, start: time(start), end: end.map(time))
    }

    private func check(_ passes: [DutyPlanner.Pass], tracks: [DutyGlobe.Track]? = nil,
                       stations: [DutyGlobe.Station]? = nil, settings: DutyOrbitAudit.Settings = .init()) throws -> [DutyOrbitAudit.Row] {
        try DutyOrbitAudit.compare(passes: .init(events: passes, missingStart: 0, batchDate: origin),
                                   data: .init(tracks: tracks ?? [orbit("P")], stations: stations ?? [zero]),
                                   minimum: 10, settings: settings)
    }

    func testBatchReturnsEveryRowUsingItsOwnStationAndSatellite() throws {
        let events = [pass(0, 60, 180), pass(1, 65, 170, name: "Q", station: "B"),
                      pass(2, 0, 240), pass(3, 120, nil), pass(4, 240, 300)]
        let result = try check(events, tracks: [orbit("P"), orbit("Q")], stations: [far, zero])
        XCTAssertEqual(result.map(\.id), [0, 1, 2, 3, 4])
        XCTAssertEqual(result.map(\.coverage), [.complete, .outside, .partial, .unknown, .unknown])
        XCTAssertEqual(result[1].missingSeconds, 105)
        XCTAssertNil(result[3].missingSeconds)
        let window = try XCTUnwrap(result[2].windows.first)
        XCTAssertEqual(window.peak.timeIntervalSince(origin), 120, accuracy: 1e-4)
        XCTAssertEqual(result[2].uncovered, [origin...window.start, window.end...time(240)])
        XCTAssertEqual(try XCTUnwrap(result[2].missingSeconds), 240 - window.end.timeIntervalSince(window.start), accuracy: 1e-5)
    }

    func testAliasesRequireExplicitBindingAndNeverAlterPlanOrOtherStation() throws {
        let events = [pass(0, 100, 120, name: "吉林", number: "001", station: "甲"),
                      pass(1, 120, 130, name: "吉林", number: "001", station: "乙")]
        XCTAssertEqual(try check(events).map(\.coverage), [.unknown, .unknown])
        var config = DutyOrbitAudit.Settings()
        config.satellites[.init(events[0].row)] = "P"
        config.stations["甲"] = "A"
        let results = try check(events, settings: config)
        XCTAssertEqual(results.map(\.coverage), [.complete, .unknown])
        XCTAssertEqual(results[0].pass.row.station, "甲")
        XCTAssertEqual(results[0].pass.row.satelliteID, "001")
        config.satellites[.init(events[0].row)] = "missing"
        XCTAssertEqual(try check(events, settings: config)[0].coverage, .unknown)
    }

    func testAmbiguityAndConflictingIdentifiersAreNeverGuessed() throws {
        let events = [pass(0, 60, 120, number: "001"), pass(1, 120, 180, number: "002"), pass(2, 130, 160)]
        XCTAssertEqual(try check(events).map(\.coverage), [.unknown, .unknown, .unknown])
        let byID = try check(events, tracks: [orbit("001"), orbit("002")])
        XCTAssertEqual(byID.map(\.coverage), [.complete, .complete, .unknown])
        let conflict = try check([events[0]], tracks: [orbit("P"), orbit("001")])
        XCTAssertEqual(conflict[0].coverage, .unknown)
        XCTAssertEqual(try check([events[2]], tracks: [orbit("P"), orbit("P")])[0].coverage, .unknown)
        XCTAssertEqual(try check([events[2]], stations: [zero, zero])[0].coverage, .unknown)
    }

    func testConflictingPinsRequireCoordinateSelectionEvenAfterGlobeMerge() throws {
        let alternate = DutyGlobe.Station(name: zero.name, point: far.point)
        let original = DutyGlobe.Dataset(tracks: [orbit("P")], stations: [zero]).addingStations([alternate])
        let resolved = DutyOrbitAudit.disambiguate(original, pins: [zero, alternate])
        XCTAssertEqual(original.stations.count, 1)
        XCTAssertEqual(resolved.stations.count, 2)
        let events = [pass(1, 60, 180)]
        XCTAssertEqual(try check(events, stations: resolved.stations)[0].coverage, .unknown)
        var config = DutyOrbitAudit.Settings()
        config.stations["A"] = resolved.stations[0].name
        XCTAssertEqual(try check(events, stations: resolved.stations, settings: config)[0].coverage, .complete)
        config.stations["A"] = resolved.stations[1].name
        XCTAssertEqual(try check(events, stations: resolved.stations, settings: config)[0].coverage, .outside)
    }

    func testDiscontinuitiesInsideAndOutsidePlanAreDistinguished() throws {
        let tracks = [orbit("P", [(-600, 0), (0, 0), (20, 0), (321, 0), (400, 0)])]
        let results = try check([pass(0, 0, 20), pass(1, 20, 321), pass(2, 0, 400), pass(3, 321, 400)], tracks: tracks)
        XCTAssertEqual(results.map(\.coverage), [.complete, .unknown, .unknown, .complete])
        XCTAssertEqual(results[0].windows.first?.end, time(20))
        XCTAssertNil(results[2].missingSeconds)
        XCTAssertTrue(results[2].windows.isEmpty)
    }

    func testRejectsDuplicatedPlansUnreviewedOCRAndSyntheticTracks() throws {
        let rows = [pass(0, 100, 120), pass(1, 100, 120), pass(2, 110, 120, review: true)]
        XCTAssertEqual(try check(rows).map(\.coverage), [.unknown, .unknown, .unknown])
        let demo = DutyGlobe.Dataset.demo(epoch: origin)
        XCTAssertEqual(try check([pass(0, 60, 90, name: demo.tracks[0].name)], tracks: demo.tracks)[0].coverage, .unknown)
    }

    func testMaskBoundsAndAzimuthOrientation() throws {
        XCTAssertNil(DutyGlobeAccess.Horizon([10]))
        XCTAssertNil(DutyGlobeAccess.Horizon(Array(repeating: 90, count: 8)))
        XCTAssertNil(DutyGlobeAccess.Horizon(Array(repeating: -1, count: 8)))
        let mask = try XCTUnwrap(DutyGlobeAccess.Horizon(Array(repeating: 5, count: 8)))
        XCTAssertEqual([0.0, 44.9, 45, 135, -1, 359, 360].map(mask.sector), [0, 0, 1, 3, 7, 7, 0])
        let observer = DutyGlobeAccess.Observer(zero.point)
        XCTAssertEqual(observer.azimuth(DutyGlobe.Point(latitude: 5, longitude: 0).ecef), 0, accuracy: 1e-9)
        XCTAssertEqual(observer.azimuth(DutyGlobe.Point(latitude: 0, longitude: 5).ecef), 90, accuracy: 1e-9)
        XCTAssertEqual(observer.azimuth(DutyGlobe.Point(latitude: -5, longitude: 0).ecef), 180, accuracy: 1e-9)
        XCTAssertEqual(observer.azimuth(DutyGlobe.Point(latitude: 0, longitude: -5).ecef), 270, accuracy: 1e-9)
    }

    func testEastMaskChangesSetOnlyAndDoesNotLowerBaseMinimum() throws {
        let events = [pass(0, 0, 240)]
        let baseline = try XCTUnwrap(check(events).first?.windows.first)
        var config = DutyOrbitAudit.Settings()
        config.horizons["A"] = .init([0, 0, 50, 0, 0, 0, 0, 0])
        let masked = try XCTUnwrap(check(events, settings: config).first?.windows.first)
        XCTAssertEqual(masked.start.timeIntervalSince(origin), baseline.start.timeIntervalSince(origin), accuracy: 1e-5)
        let angle = acos(cos(50 * DutyGlobe.radians) * 6_378.137 / 6_878.137) / DutyGlobe.radians - 50
        XCTAssertEqual(masked.end.timeIntervalSince(origin), 120 + 5 * angle, accuracy: 1e-4)
        XCTAssertLessThan(masked.end, baseline.end)
    }

    func testSectorBoundarySplitsOtherwiseContinuousVisiblePass() throws {
        let track = DutyGlobe.Track(name: "P", samples: [-8.0, 8.0].enumerated().map { i, lon in
            .init(date: time(Double(i * 120)), point: .init(latitude: 3, longitude: lon, altitude: 500))
        })
        var config = DutyOrbitAudit.Settings()
        config.horizons["A"] = .init([85, 0, 0, 0, 0, 0, 0, 0])
        let event = pass(0, 0, 120)
        XCTAssertEqual(try check([event], tracks: [track])[0].coverage, .complete)
        let row = try check([event], tracks: [track], settings: config)[0]
        XCTAssertEqual(row.coverage, .partial)
        XCTAssertEqual(row.windows.count, 2)
        XCTAssertEqual(row.uncovered.count, 1)
        let gap = try XCTUnwrap(row.uncovered.first)
        XCTAssertEqual(gap.lowerBound.timeIntervalSince(origin), 60, accuracy: 1e-4)
        XCTAssertGreaterThan(gap.upperBound.timeIntervalSince(origin), 80)
        XCTAssertLessThan(gap.upperBound.timeIntervalSince(origin), 85)
    }
}
