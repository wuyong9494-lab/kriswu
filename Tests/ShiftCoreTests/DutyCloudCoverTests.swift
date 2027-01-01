import XCTest
@testable import ShiftCore

final class DutyCloudCoverTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_798_734_600)
    // Open-Meteo nearest-grid current response for the public test coordinate (0, 0).
    private let response = """
    {"latitude":-0.035149384,"longitude":0.0,"utc_offset_seconds":0,"timezone":"GMT",
     "current_units":{"time":"unixtime","interval":"seconds","cloud_cover":"%",
     "cloud_cover_low":"%","cloud_cover_mid":"%","cloud_cover_high":"%"},
     "current":{"time":1798734600,"interval":900,"cloud_cover":74,
     "cloud_cover_low":27,"cloud_cover_mid":3,"cloud_cover_high":64}}
    """

    private func read(_ text: String, age: Double = 60, longitude: Double = 0) throws -> DutyCloudCover.Snapshot {
        let query = try XCTUnwrap(DutyCloudCover.Query(.init(latitude: 0, longitude: longitude)))
        return try DutyCloudCover.parse(Data(text.utf8), for: query, now: epoch.addingTimeInterval(age))
    }

    func testFixedEndpointContainsOnlyCoarseCoordinatesAndWeatherFields() throws {
        let point = DutyGlobe.Point(latitude: -23.947265, longitude: 127.788897, altitude: 11.032051)
        let query = try XCTUnwrap(DutyCloudCover.Query(point))
        XCTAssertEqual(query.latitude, "-23.9")
        XCTAssertEqual(query.longitude, "127.8")
        let url = try XCTUnwrap(URLComponents(url: query.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "api.open-meteo.com")
        XCTAssertEqual(url.path, "/v1/forecast")
        XCTAssertEqual(url.queryItems?.map(\.name), ["latitude", "longitude", "current", "timeformat", "cell_selection", "hourly", "forecast_days"])
        XCTAssertEqual(url.queryItems?.compactMap(\.value), ["-23.9", "127.8",
            "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high", "unixtime", "nearest",
            "cloud_cover,cloud_cover_low,cloud_cover_mid,cloud_cover_high", "8"])
        XCTAssertEqual(DutyCloudCover.Query(.init(latitude: -0.04, longitude: 0))?.latitude, "0.0")
        XCTAssertNil(DutyCloudCover.Query(.init(latitude: .nan, longitude: 0)))
        XCTAssertNil(DutyCloudCover.Query(.init(latitude: 91, longitude: 0)))
        XCTAssertNil(DutyCloudCover.Query(.init(latitude: 0, longitude: -181)))
    }

    func testIndependentCloudLayersAndModelTime() throws {
        let value = try read(response)
        XCTAssertEqual(value.total, 74)
        XCTAssertEqual(value.low, 27)
        XCTAssertEqual(value.mid, 3)
        XCTAssertEqual(value.high, 64)
        XCTAssertEqual(value.time, epoch)
        XCTAssertEqual(value.intervalMinutes, 15)
        let missing = response.replacingOccurrences(of: "27,", with: "null,")
        XCTAssertNil(try read(missing).low)
        XCTAssertEqual(try read(response.replacingOccurrences(of: "27,", with: "0,")).low, 0)
    }

    func testFreshnessBoundariesAndClockSkew() throws {
        let value = try read(response)
        XCTAssertEqual(value.age(at: epoch.addingTimeInterval(1_799)), .fresh)
        XCTAssertEqual(value.age(at: epoch.addingTimeInterval(1_800)), .stale)
        XCTAssertEqual(value.age(at: epoch.addingTimeInterval(5_401)), .expired)
        for age in [-301.0, 5_401] {
            XCTAssertThrowsError(try read(response, age: age)) {
                XCTAssertEqual($0 as? DutyCloudCover.Issue, .expired)
            }
        }
    }

    func testRejectBadUnitsRangesOversizedOrUnrelatedGrid() throws {
        for bad in [
            "PRIVATE", String(repeating: " ", count: DutyCloudCover.byteLimit) + response,
            response.replacingOccurrences(of: "unixtime", with: "iso8601"),
            response.replacingOccurrences(of: "%", with: "fraction"),
            response.replacingOccurrences(of: "900,", with: "0,"),
            response.replacingOccurrences(of: "74,", with: "101,"),
            response.replacingOccurrences(of: "27,", with: "-0.1,"),
            response.replacingOccurrences(of: "74,", with: "null,"),
            response.replacingOccurrences(of: "-0.035149384", with: "30")
        ] {
            XCTAssertThrowsError(try read(bad)) {
                XCTAssertEqual($0 as? DutyCloudCover.Issue, .invalid)
                XCTAssertFalse($0.localizedDescription.contains("PRIVATE"))
            }
        }
        let nearby = response.replacingOccurrences(of: "\"longitude\":0.0", with: "\"longitude\":-179.96")
        XCTAssertEqual(try read(nearby, longitude: 180).total, 74)
    }

    func testQuotaIncludesFailedAttemptsAndBackoff() {
        var quota = DutyCloudCover.Quota()
        XCTAssertTrue(quota.reserve(at: epoch))
        XCTAssertFalse(quota.reserve(at: epoch.addingTimeInterval(59)))
        XCTAssertTrue(quota.reserve(at: epoch.addingTimeInterval(60)))
        quota.throttle(at: epoch.addingTimeInterval(61))
        XCTAssertFalse(quota.reserve(at: epoch.addingTimeInterval(960)))
        XCTAssertTrue(quota.reserve(at: epoch.addingTimeInterval(961)))
    }

    func testHourlyAtPeakDoesNotSubstituteCurrentOrStaleValues() throws {
        let hour = Int(epoch.timeIntervalSince1970 / 3600) * 3600 + 3600
        let first = Date(timeIntervalSince1970: Double(hour))
        let text = String(response.trimmingCharacters(in: .whitespacesAndNewlines).dropLast()) + """
        ,"hourly_units":{"time":"unixtime","cloud_cover":"%","cloud_cover_low":"%","cloud_cover_mid":"%","cloud_cover_high":"%"},
        "hourly":{"time":[\(hour),\(hour+3600),\(hour+10800)],"cloud_cover":[9,null,0],"cloud_cover_low":[12,13,null],
        "cloud_cover_mid":[null,10,0],"cloud_cover_high":[50,79,109]}}
        """
        let value = try read(text)
        XCTAssertEqual(value.forecasts.count, 3)
        XCTAssertEqual(value.forecast(at: first.addingTimeInterval(1799), now: epoch)?.total, 9)
        XCTAssertEqual(value.forecast(at: first.addingTimeInterval(1800), now: epoch)?.low, 13)
        XCTAssertNil(value.forecast(at: first.addingTimeInterval(1800), now: epoch)?.total)
        XCTAssertNil(value.forecast(at: first.addingTimeInterval(7200), now: epoch))
        XCTAssertEqual(value.forecast(at: first.addingTimeInterval(10800), now: epoch)?.total, 0)
        XCTAssertNil(value.forecast(at: first.addingTimeInterval(10800), now: epoch)?.high)
        XCTAssertNil(value.forecast(at: first.addingTimeInterval(10800), now: epoch.addingTimeInterval(1800)))
        XCTAssertNil(value.forecast(at: epoch.addingTimeInterval(-1200), now: epoch))
        for broken in [text.replacingOccurrences(of: "9,null,0", with: "9,0"),
                       text.replacingOccurrences(of: "\(hour+3600)", with: "\(hour)"),
                       text.replacingOccurrences(of: "\(hour+3600)", with: "\(hour+3601)")] {
            let result = try read(broken)
            XCTAssertTrue(result.forecasts.isEmpty)
            XCTAssertEqual(result.total, 74)
        }
    }
}
