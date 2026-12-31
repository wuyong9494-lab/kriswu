import XCTest
@testable import ShiftCore

final class WuMindIdentityPolicyTests: XCTestCase {
    func testIdentityBoundarySurvivesUpgradeAndNeverReusesTheOtherProfilesWallet() {
        func valid(_ saved: String?, _ current: String?, role: String = "internal_duty",
                   linked: String? = nil) -> Bool {
            WuMindIdentityPolicy.matchesProfile(saved: saved, current: current, savedID: "WM-123456",
                                                externalID: linked, legacyRole: role)
        }
        XCTAssertTrue(valid(nil, ""))
        XCTAssertTrue(valid("", ""))
        XCTAssertFalse(valid(nil, "", role: "external"))
        XCTAssertFalse(valid(nil, "guest"))
        XCTAssertTrue(valid(nil, "ext-a", role: "external", linked: "WM-123456"))
        XCTAssertFalse(valid(nil, "ext-a", role: "external", linked: "WM-654321"))
        XCTAssertTrue(valid("ext-a", "ext-a"))
        XCTAssertFalse(valid("ext-a", "ext-b"))
        XCTAssertFalse(valid("ext-a", ""))
        XCTAssertFalse(valid("", "ext-a"))
        XCTAssertFalse(valid(nil, nil))
    }

    func testReconnectOnlyKnownGatewayAndOwner() {
        func allowed(_ saved: String = "", _ account: String = "WM-000007", bundled: String? = "test",
                     external: Bool = false, demo: Bool = false, busy: Bool = false) -> Bool {
            WuMindIdentityPolicy.mayReconnect(savedID: saved, requestedID: account, gateway: "test", bundled: bundled,
                                            external: external, demo: demo, busy: busy)
        }
        XCTAssertTrue(allowed())
        XCTAssertTrue(allowed("WM-000007"))
        XCTAssertTrue(allowed("WM-LOC-device"))
        XCTAssertFalse(allowed("WM-000008"))
        XCTAssertFalse(allowed("", "WM-１２３４５６"))
        XCTAssertFalse(allowed("", "WM-00000a"))
        XCTAssertFalse(allowed(bundled: nil))
        XCTAssertFalse(allowed(bundled: "different"))
        XCTAssertFalse(allowed(external: true))
        XCTAssertFalse(allowed(demo: true))
        XCTAssertFalse(allowed(busy: true))
    }

    func testBackupMustFitBeforeMergeAndMatchOwner() {
        typealias Policy = WuMindIdentityPolicy
        XCTAssertTrue(Policy.canMergeBackup(savedOwner: nil, currentOwner: "", hasSession: false))
        XCTAssertFalse(Policy.canMergeBackup(savedOwner: "", currentOwner: "", hasSession: true))
        XCTAssertFalse(Policy.canMergeBackup(savedOwner: "A", currentOwner: "B", hasSession: true))
        XCTAssertFalse(Policy.canMergeBackup(savedOwner: "A", currentOwner: "A", hasSession: false))
        XCTAssertTrue(Policy.canMergeBackup(savedOwner: "A", currentOwner: "A", hasSession: true))
        XCTAssertTrue(Policy.safeMergeCount(local: Array(0..<120), incoming: [1,119], limit: 120))
        XCTAssertFalse(Policy.safeMergeCount(local: Array(0..<120), incoming: [1,120], limit: 120))
    }

    func testReadsMayRetryAtMostOnce() {
        for path in ["/bootstrap","schedule-file"] {
            XCTAssertTrue(DutyReadPolicy.retry(method: "GET", path: path, attempt: 0, errorCode: .networkConnectionLost))
            XCTAssertFalse(DutyReadPolicy.retry(method: "GET", path: path, attempt: 1, errorCode: .dnsLookupFailed))
            XCTAssertFalse(DutyReadPolicy.retry(method: "POST", path: path, attempt: 0, errorCode: .cannotConnectToHost))
            XCTAssertFalse(DutyReadPolicy.retry(method: "GET", path: path, attempt: 0, errorCode: .cancelled))
        }
        XCTAssertFalse(DutyReadPolicy.retry(method: "GET", path: "/login", attempt: 0, errorCode: .dnsLookupFailed))
        XCTAssertEqual(DutyReadPolicy.validator("W/\"abc\""), "W/\"abc\"")
        XCTAssertNil(DutyReadPolicy.validator("\"a\r\nb\""))
        XCTAssertNil(DutyReadPolicy.validator("*"))
    }

    func testLongTranscriptRestoresAndCanReachEveryTurn() {
        typealias Window = WuMindTranscriptWindow
        XCTAssertEqual(Window.initial(count: 108),0)
        XCTAssertEqual(Window.initial(count: 1000),904)
        XCTAssertEqual(Window.start(count: 1000, retainedStart: nil, target: 6), 0)
        XCTAssertEqual(Window.start(count: 1001, retainedStart: 904), 904)
        for i in 0..<1000 {
            XCTAssertLessThanOrEqual(Window.start(count: 1000, retainedStart: 904, target: i), i)
        }
        XCTAssertEqual(Window.start(count: 0, retainedStart: 904), 0)
    }
}
