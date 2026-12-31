import Foundation
import XCTest
@testable import ShiftCore

final class DutySatelliteCatalogTests: XCTestCase {
    // Standard SGP4 verification orbit used with fixture names solely to exercise parser branches.
    private let one = "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753"
    private let two = "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"
    private func parse(_ name: String = "", publicOnly: Bool = true) throws -> DutySatelliteCatalog.Snapshot {
        try DutySatelliteCatalog.parse(Data((name + "\r\n" + one + "\r\n" + two + "\r\n").utf8), publicOnly: publicOnly, received: .distantPast)
    }

    func testNamedCandidatesSearchAndAge() throws {
        let row = try XCTUnwrap(parse("0 JILIN-01 KUANFU 02B 3   ").items.first)
        XCTAssertEqual(row.display, "吉林一号 宽幅 02B 3")
        XCTAssertTrue(row.matches("宽幅"))
        XCTAssertTrue(row.matches("00005"))
        XCTAssertTrue(row.matches("kuanfu"))
        XCTAssertFalse(row.provisional)
        XCTAssertTrue(try parse("JILIN GAOFEN OBJECT A").items.first!.provisional)
        XCTAssertTrue(row.eligible(row.epoch))
        XCTAssertFalse(row.eligible(row.epoch.addingTimeInterval(7 * 86400)))
        XCTAssertThrowsError(try parse("JILIN-13"))
        XCTAssertThrowsError(try parse("UNRELATED"))
        XCTAssertThrowsError(try parse())
        XCTAssertEqual(try parse(publicOnly: false).items.first?.name, "NORAD 00005")
    }

    func testRejectPartialCacheAndInvalidPayloads() throws {
        let input = "JILIN-1\n" + one + "\n" + two + "\n"
        let now = Date()
        let result = try DutySatelliteCatalog.parse(Data((input + input + "WRONG\n" + one).utf8), publicOnly: true, received: now)
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.rejected, 1)
        XCTAssertTrue(result.fresh(at: now))
        XCTAssertFalse(result.fresh(at: now.addingTimeInterval(-1)))
        XCTAssertFalse(result.fresh(at: now.addingTimeInterval(7200)))
        XCTAssertThrowsError(try DutySatelliteCatalog.parse(Data("<html>retry</html>".utf8), publicOnly: true, received: now))
        XCTAssertThrowsError(try DutySatelliteCatalog.parse(Data(count: 524289), publicOnly: false, received: now))
    }

    func testPropagationEndPointsRotationAndWindowBounds() throws {
        let orbit = try XCTUnwrap(parse("JILIN-1 GAOFEN 3A").items.first)
        let dataset = try DutySatelliteCatalog.forecast([orbit], from: orbit.epoch)
        let track = try XCTUnwrap(dataset.tracks.first)
        XCTAssertEqual(track.samples.count, 1441)
        XCTAssertEqual(track.samples.last?.date, orbit.epoch.addingTimeInterval(86400))
        XCTAssertNil(track.position(at: orbit.epoch.addingTimeInterval(-1)))
        let ecef = try XCTUnwrap(track.samples.first?.point.ecef)
        let teme = try orbit.model.position(at: orbit.epoch).position
        XCTAssertEqual(sqrt((ecef * ecef).sum()), sqrt((teme * teme).sum()), accuracy: 1e-7)
        XCTAssertEqual(ecef.z, teme.z, accuracy: 1e-7)
        XCTAssertThrowsError(try DutySatelliteCatalog.forecast([orbit], from: orbit.epoch.addingTimeInterval(86400 * 8)))
        XCTAssertThrowsError(try DutySatelliteCatalog.forecast([orbit, orbit], from: orbit.epoch))
        XCTAssertThrowsError(try DutySatelliteCatalog.forecast([], from: orbit.epoch))
    }
}
