import Foundation
import XCTest
@testable import ShiftCore

final class DutyHoursAdminAccessTests: XCTestCase {
    typealias Gate = DutyHoursAdminAccess

    func testTicketOnlyGoesToTheTwoPinnedManagementEndpoints() {
        func allowed(_ action: String, base: String = Gate.origin, suffix: String = "", method: String = "POST") -> Bool {
            Gate.allows(action, url: URL(string: base + "/v1/hours/" + action + suffix), method: method, base: base)
        }
        for operation in ["access", "wx-grant"] {
            XCTAssertTrue(allowed(operation))
            XCTAssertFalse(allowed(operation, base: "https://other.invalid"))
            XCTAssertFalse(allowed(operation, suffix: "?next=redirect"))
            XCTAssertFalse(allowed(operation, method: "GET"))
        }
        for route in ["admin-session", "relocate", "form", "submit", "status", "create", "../account/me"] {
            XCTAssertFalse(allowed(route))
        }
    }

    func testExpiredMalformedAndOverlongTicketsFailClosed() {
        let sample = "ha1." + String(repeating: "a", count: 64)
        let now = 123456
        func accepts(_ value: String, seconds: Int) -> Bool {
            Gate.Ticket(token: value, expiresAt: now + seconds).usable(at: now)
        }
        XCTAssertTrue(accepts(sample, seconds: 1800))
        for duration in [-1, 0, 5, 3600] { XCTAssertFalse(accepts(sample, seconds: duration)) }
        for value in ["", "ha1.", "other." + sample, sample + "\r\n", sample + " ", String(repeating: sample, count: 20)] {
            XCTAssertFalse(accepts(value, seconds: 120))
        }
    }
}
