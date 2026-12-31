import XCTest
@testable import ShiftCore

final class DutySatelliteWeatherDataTests: XCTestCase {
    private typealias Frame = DutySatelliteWeatherData
    private let epoch = Date(timeIntervalSince1970: 1_767_225_600)
    private let header = "99 Default value used: time=2026-01-01T00:00:00.000Z ISO8601 (satellite:global_longwave_imagery_mosaic)"

    // Just the envelope checked by the portable preflight. ImageIO must additionally
    // decode a complete, non-blank image before the app can display it.
    private let envelope = Data([
        137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
        0, 0, 4, 0, 0, 0, 2, 0, 8, 4, 0, 0, 0, 182, 196, 214, 50,
        0, 0, 0, 0, 73, 68, 65, 84, 0, 0, 0, 0,
        0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130
    ])

    func testFixedWorldwideRequestDoesNotIncludeAPlaybackTime() throws {
        let parts = try XCTUnwrap(URLComponents(string: Frame.mapURL))
        XCTAssertEqual(parts.scheme, "https")
        XCTAssertEqual(parts.host, "nowcoast.noaa.gov")
        XCTAssertEqual(parts.path, "/geoserver/satellite/wms")
        let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["LAYERS"], "global_longwave_imagery_mosaic")
        XCTAssertEqual(query["FORMAT"], "image/png")
        XCTAssertEqual(query["TRANSPARENT"], "TRUE")
        XCTAssertEqual(query["BBOX"], "-180,-90,180,90")
        XCTAssertEqual(query["CRS"], "CRS:84")
        XCTAssertEqual(query["WIDTH"], "1024")
        XCTAssertEqual(query["HEIGHT"], "512")
        XCTAssertNil(query["TIME"])
    }

    func testSourceObservationAndFourHourBoundary() throws {
        let now = epoch.addingTimeInterval(14_399.999)
        let frame = try Frame(png: envelope, warning: header, now: now)
        XCTAssertEqual(frame.observed, epoch)
        XCTAssertTrue(Frame.usable(epoch, at: epoch))
        XCTAssertFalse(Frame.usable(epoch, at: epoch.addingTimeInterval(-1)))
        XCTAssertThrowsError(try Frame(png: envelope, warning: header, now: epoch.addingTimeInterval(14_400)))
        XCTAssertThrowsError(try Frame(png: envelope, warning: header, now: epoch.addingTimeInterval(-1)))
    }

    func testNoObservationTimeFallbackOrPrivateServerErrors() {
        for warning in [
            nil, "", "PRIVATE", header + ", " + header,
            header.replacingOccurrences(of: "longwave", with: "shortwave"),
            header.replacingOccurrences(of: "01-01", with: "02-30"),
            header.replacingOccurrences(of: "Z ", with: "+00:00 ")
        ] {
            XCTAssertThrowsError(try Frame(png: envelope, warning: warning, now: epoch)) { error in
                XCTAssertEqual(error as? Frame.Issue, .timestamp)
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
            }
        }
    }

    func testRejectOversizeTruncatedWrongSizeAndOpaqueFrames() {
        for data in [Data(), Data("<ServiceException/>".utf8), Data(envelope.dropLast()),
                     Data(repeating: 0, count: Frame.maximumBytes + 1)] {
            XCTAssertThrowsError(try Frame(png: data, warning: header, now: epoch))
        }
        for offset in [0, 12, 18, 22, 24, 25, 26, 27, 28] {
            var bytes = envelope
            bytes[offset] = 3
            XCTAssertThrowsError(try Frame(png: bytes, warning: header, now: epoch))
        }
    }
}
