import XCTest
@testable import ShiftCore

final class DutyMonitorAccessTests: XCTestCase {
    private typealias API = DutyMonitorAccess
    func testReadOnlyAndIsolated() throws {
        let request = try API.request(endpoint: "https://monitor.invalid:8443/alerts", bearer: UUID().uuidString)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.url?.absoluteString, "https://monitor.invalid:8443/alerts")
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
    }
    func testBlocksUnsafeRoutesAndInvalidCredentialSyntax() {
        for route in ["http://monitor.invalid", "https://monitor.invalid#x", "https://monitor.invalid/?x",
                      "https://a@monitor.invalid", "https://monitor.invalid:70000", "https://monitor.invalid/../b",
                      "https://monitor.invalid/%2F", "https://monitor.invalid\\x", "file:///tmp", ""] {
            XCTAssertThrowsError(try API.request(endpoint: route, bearer: UUID().uuidString))
        }
        for bearer in ["", "a b", "a\nb", "a\rb", String(repeating: "a", count: 4097)] {
            XCTAssertThrowsError(try API.request(endpoint: "https://monitor.invalid", bearer: bearer))
        }
    }
    func testRejectsRedirectAuthenticationFailureAndUnexpectedContent() {
        for status in [204, 301, 302, 307, 401, 403, 429, 503] {
            XCTAssertThrowsError(try API.validate(status: status, type: "application/json", length: 0))
        }
        XCTAssertThrowsError(try API.validate(status: 200, type: "text/html", length: 50))
        XCTAssertThrowsError(try API.validate(status: 200, type: "application/json", length: 65537))
        XCTAssertNoThrow(try API.validate(status: 200, type: "application/json", length: -1))
    }
    func testAnnouncementNeverReadsRemoteContent() {
        let event = DutyMonitor.Event(id: "private-id", revision: 2, level: .critical,
                                      state: .active, occurredAt: Date(), code: "private-code")
        let recovered = DutyMonitor.Event(id: "old-id", revision: 3, level: .warning,
                                          state: .recovered, occurredAt: Date(), code: "private-code")
        XCTAssertEqual(API.announcement([event, recovered]), "遥测监控，紧急告警 1 条，已恢复 1 条。请核对监控平台。")
    }
    func testNoImplicitPermission() {
        let login = UUID()
        func grant(_ internalUser: Bool = true, _ demo: Bool = false, _ admin: Bool = true,
                   _ member: String? = "member", _ key: UUID? = login) -> API.Grant? {
            API.Grant(administrator: key, approvedMember: member, epoch: 1,
                      internalAccount: internalUser, demo: demo, adminRole: admin)
        }
        XCTAssertNil(grant(false))
        XCTAssertNil(grant(true, true))
        XCTAssertNil(grant(true, false, false))
        XCTAssertNil(grant(true, false, true, nil))
        XCTAssertNil(grant(true, false, true, " ", login))
        XCTAssertNil(grant(true, false, true, "member", nil))
        XCTAssertNotNil(grant())
        XCTAssertNotEqual(grant(), grant(true, false, true, "member", UUID()))
        XCTAssertNotEqual(grant(), grant(true, false, true, "another"))
        XCTAssertNil(API.announcement([]))
    }
}
