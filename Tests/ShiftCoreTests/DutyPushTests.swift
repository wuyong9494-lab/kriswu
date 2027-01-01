import XCTest
@testable import ShiftCore

final class DutyPushTests: XCTestCase {
    let url = "https://test.invalid/v1/subscriptions"
    let bearer = UUID().uuidString
    let token = Data(repeating: 0xAB, count: 32)
    func testLeaseProtocolOnlyContainsRegistrationFields() throws {
        let req = try DutyPush.make(endpoint: url, bearer: bearer, token: token)
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.absoluteString, url)
        XCTAssertFalse(req.httpShouldHandleCookies)
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer " + bearer)
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(req.httpBody))
        XCTAssertEqual(body, ["device": String(repeating: "ab",count: 32), "kind": DutyPush.kind])
        let revoke = try DutyPush.make(endpoint: url, bearer: bearer, token: nil, revoke: true)
        XCTAssertNil(revoke.httpBody)
        XCTAssertEqual(revoke.httpMethod, "DELETE")
    }
    func testMalformedEndpoints() {
        for bad in ["http://test.invalid/v1/subscriptions",url + "?token=test",url + "#a",url + "/extra", "https://test.invalid/v1/events"] {
            XCTAssertThrowsError(try DutyPush.make(endpoint: bad, bearer: bearer, token: token))
        }
        XCTAssertThrowsError(try DutyPush.make(endpoint: url, bearer: bearer, token: Data()))
        XCTAssertThrowsError(try DutyPush.make(endpoint: url, bearer: "", token: token))
    }
    func testCancelledOrStaleGrant() throws {
        let now = Date(timeIntervalSince1970: 100)
        func reply(_ n: Int, malformed: Bool = false) throws -> DutyPush.Lease {
            let raw = try JSONSerialization.data(withJSONObject: ["expires": n, "cancellation": String(repeating: malformed ? "z" : "e",count:64)])
            return try DutyPush.decode(raw,endpoint:url,now:now)
        }
        XCTAssertTrue(try reply(3700).active(at: now))
        XCTAssertFalse(try reply(3700).active(at: now.addingTimeInterval(3600)))
        XCTAssertThrowsError(try reply(100))
        XCTAssertThrowsError(try reply(4000))
        XCTAssertThrowsError(try reply(130,malformed:true))
    }
}
