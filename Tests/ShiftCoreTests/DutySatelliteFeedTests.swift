import Foundation
import XCTest
@testable import ShiftCore

final class DutySatelliteFeedTests: XCTestCase {
    private typealias Catalog = DutySatelliteCatalog
    // Public Vallado SGP4 verification orbit. Labels below exercise the JILIN
    // filtering rules, never application data.
    private let one = "1 00005U 58002B   00179.78495062  .00000023  00000-0  28098-4 0  4753"
    private let two = "2 00005  34.2682 348.7242 1859667 331.7664  19.3264 10.82419157413667"
    private let header = "OBJECT_NAME,OBJECT_ID,EPOCH,MEAN_MOTION,ECCENTRICITY,INCLINATION,RA_OF_ASC_NODE,ARG_OF_PERICENTER,MEAN_ANOMALY,EPHEMERIS_TYPE,CLASSIFICATION_TYPE,NORAD_CAT_ID,ELEMENT_SET_NO,REV_AT_EPOCH,BSTAR,MEAN_MOTION_DOT,MEAN_MOTION_DDOT"
    private let record = "JILIN-1 GAOFEN 3A,1958-002B,2000-06-27T18:50:19.733568,10.82419157,0.1859667,34.2682,348.7242,331.7664,19.3264,0,U,5,475,41366,.28098e-4,.00000023,0"
    private let now = Date(timeIntervalSince1970: 962_131_819.733568)

    private func gp(_ row: String, keys: String? = nil, onlyPublic: Bool = true) throws -> Catalog.Snapshot {
        try Catalog.parse(Data(("\u{feff}" + (keys ?? header) + "\r\n" + row + "\r\n").utf8),
                          publicOnly: onlyPublic, received: now)
    }

    func testOMMGPMatchesTLEIncludingPropagationAndDisplayConversion() throws {
        let input = try gp(record)
        let entry = try XCTUnwrap(input.items.first)
        XCTAssertEqual(entry.id, "00005")
        XCTAssertTrue(entry.matches("吉林一号高分3a"))
        XCTAssertEqual(entry.original, header + "\n" + record)
        XCTAssertEqual(entry.epoch.timeIntervalSince1970, now.timeIntervalSince1970, accuracy: 1e-6)
        let converted = try XCTUnwrap(entry.convertedTLE).components(separatedBy: "\n")
        XCTAssertEqual(converted.count, 2)
        let classic = try DutySGP4(line1: one, line2: two)
        let roundTrip = try DutySGP4(line1: converted[0], line2: converted[1])
        for time in [now, now.addingTimeInterval(86400)] {
            let a = try classic.position(at: time)
            for model in [entry.model, roundTrip] {
                let b = try model.position(at: time)
                for i in 0..<3 {
                    XCTAssertEqual(a.position[i], b.position[i], accuracy: 1e-5)
                    XCTAssertEqual(a.velocity[i], b.velocity[i], accuracy: 1e-8)
                }
            }
        }
    }

    func testSixToNineDigitIDsAndPrecisionAreNeverTruncated() throws {
        for id in ["100001", "799123456"] {
            let snapshot = try gp(record.replacingOccurrences(of: ",U,5,", with: ",U," + id + ","))
            let entry = try XCTUnwrap(snapshot.items.first)
            XCTAssertEqual(entry.id, id)
            XCTAssertNil(entry.convertedTLE)
            XCTAssertEqual(try Catalog.forecast([entry], from: now).tracks.first?.samples.count, 1441)
        }
        for (old, new) in [("34.2682", "34.2682123"), ("41366", "141366"), (".733568", ".733789"),
                           ("10.82419157", "10.824191579"), (".28098e-4", ".28098911e-4"),
                           (",475,", ",12345,")] {
            let snapshot = try gp(record.replacingOccurrences(of: old, with: new))
            XCTAssertNil(snapshot.items.first?.convertedTLE, new)
        }
    }

    func testCSVValidationAndExplicitFrames() throws {
        let fields = ",CENTER_NAME,REF_FRAME,TIME_SYSTEM,MEAN_ELEMENT_THEORY"
        XCTAssertEqual(try gp(record + ",EARTH,TEME,UTC,SGP4", keys: header + fields).items.count, 1)
        for values in [",EARTH,TEME,TAI,SGP4", ",EARTH,ITRF,UTC,SGP4",
                       ",MARS,TEME,UTC,SGP4", ",EARTH,TEME,UTC,OTHER"] {
            XCTAssertThrowsError(try gp(record + values, keys: header + fields))
        }
        for (old, new) in [("06-27", "02-31"), (".733568", ".12-02:00"), (".28098e-4", "NaN"),
                           ("34.2682", "-1.0"), ("0.1859667", "1.0"), (",U,5,", ",U,0,"),
                           (",U,5,", ",U,1234567890,"), ("JILIN-1", "JILIN-15"),
                           ("10.82419157", "1.1"), ("18:50", "25:50"),
                           ("331.7664", "360.0"), ("GAOFEN", "GAOFEN\"")] {
            XCTAssertThrowsError(try gp(record.replacingOccurrences(of: old, with: new)), new)
        }
        XCTAssertThrowsError(try gp(record + ",1", keys: header + ",BSTAR"))
        XCTAssertThrowsError(try gp(record + ",1"))
        let quoted = record.replacingOccurrences(of: "JILIN-1 GAOFEN 3A", with: "\"Test, one\"")
        XCTAssertEqual(try gp(quoted, onlyPublic: false).items.first?.name, "Test, one")
        XCTAssertThrowsError(try gp(quoted))
    }

    func testSatNOGSFiltersBeforeCachingAndValidatesNORADAndChecksum() throws {
        func payload(title: String, cat: Int = 5, first: String? = nil) throws -> Data {
            let rows: [[String: Any]] = [
                ["tle0": "0 UNRELATED", "norad_cat_id": 50, "tle1": "discard me", "tle2": "other"],
                ["tle0": title, "tle1": first ?? one, "tle2": two, "norad_cat_id": cat]
            ]
            return try JSONSerialization.data(withJSONObject: rows)
        }
        for label in ["JILIN-1-03", "JILIN-01-08", "JILIN 1", "JILIN-01 GAOFEN 2D"] {
            let text = try Catalog.satNOGSText(payload(title: "0 " + label))
            XCTAssertEqual(String(decoding: text, as: UTF8.self), label + "\n" + one + "\n" + two + "\n")
            let result = try Catalog.parse(text, publicOnly: true, received: now)
            XCTAssertEqual(result.items.count, 1)
            XCTAssertTrue(result.items[0].display.hasPrefix("吉林一号"))
        }
        XCTAssertThrowsError(try Catalog.satNOGSText(payload(title: "0 JILIN 13")))
        XCTAssertThrowsError(try Catalog.satNOGSText(payload(title: "0 JILIN 1", cat: 9)))
        XCTAssertThrowsError(try Catalog.satNOGSText(payload(title: "0 JILIN 1\nother")))
        XCTAssertThrowsError(try Catalog.satNOGSText(Data(count: Catalog.Origin.satNOGS.responseLimit + 1)))
        let bad = try Catalog.satNOGSText(payload(title: "0 JILIN 1", first: String(one.dropLast()) + "0"))
        XCTAssertThrowsError(try Catalog.parse(bad, publicOnly: true, received: now))
    }

    func testNoCacheRollbackOrReplacementByExpiredRemoteData() throws {
        let stored = try gp(record)
        let older = try gp(record.replacingOccurrences(of: "06-27", with: "06-26"))
        XCTAssertThrowsError(try older.validateUpdate(from: stored))
        let stale = try gp(record.replacingOccurrences(of: "06-27", with: "06-11"))
        XCTAssertTrue(stale.usable(at: now).isEmpty)
        XCTAssertThrowsError(try stale.validateUpdate(from: nil))
        let partial = try gp(record.replacingOccurrences(of: ",U,5,", with: ",U,8,") + "\ntruncated")
        XCTAssertThrowsError(try partial.validateUpdate(from: stored))
        let next = try gp(record + "\n" + record.replacingOccurrences(of: "06-27", with: "06-28"))
        XCTAssertNoThrow(try next.validateUpdate(from: stored))
        XCTAssertEqual(next.items.count, 1)
        XCTAssertGreaterThan(next.items[0].epoch, now)
    }

    func testOnlyFixedPublicRequestsAndNon200Backoff() {
        XCTAssertNil(Catalog.Origin.local.url)
        XCTAssertEqual(Catalog.Origin.celesTrak.url?.absoluteString, "https://celestrak.org/NORAD/elements/gp.php?NAME=JILIN&FORMAT=CSV")
        XCTAssertEqual(Catalog.Origin.satNOGS.url?.absoluteString, "https://db.satnogs.org/api/tle/?format=json")
        XCTAssertEqual(Catalog.backoff(status: 500, retryAfter: 5), 900)
        XCTAssertEqual(Catalog.backoff(status: 503, retryAfter: 3600), 3600)
        XCTAssertEqual(Catalog.backoff(status: 403, retryAfter: nil), 7200)
        XCTAssertEqual(Catalog.backoff(status: 429, retryAfter: 9000), 9000)
        XCTAssertEqual(Catalog.backoff(status: 200, retryAfter: nil), 7200)
    }
}
