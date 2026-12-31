import XCTest
@testable import ShiftCore

final class WuMindGatewayCredentialTests: XCTestCase {
    func testRecoveryCandidateIsAnInternalWalletFromThisGatewayOnly() throws {
        let id = "WM-123456"
        let address = "https://gateway.example/test"
        func recovered(_ account: String, _ marker: String, at target: String = "https://gateway.example/test") throws -> String? {
            let credential = try XCTUnwrap(WuMindGatewayCredential(gateway: address, accountID: account, token: marker))
            let saved = try JSONEncoder().encode(credential)
            return try JSONDecoder().decode(WuMindGatewayCredential.self, from: saved).rosterCandidate(for: target)
        }
        XCTAssertEqual(try recovered(id, "wm_live_fixture", at: "https://GATEWAY.example:443/test/"), id)
        XCTAssertNil(try recovered(id, "wm_live_fixture", at: "https://gateway.example/production"))
        XCTAssertNil(try recovered(id, "wm_live_fixture", at: "https://other.example/test"))
        XCTAssertNil(try recovered(id, "wm_live_fixture", at: ""))
        for marker in ["wm_ext_fixture", "wm_live_", "unknown"] {
            XCTAssertNil(try recovered(id, marker))
        }
        for account in ["WM-LOC-123456", "WM-12345", "WM-abcdef", "guest"] {
            XCTAssertNil(try recovered(account, "wm_live_fixture"))
        }
    }

    func testAutomaticRegistrationRequiresBothFreshIdentityAndMissingKeychainItem() {
        for account in ["", "WM-LOC-123456"] {
            XCTAssertTrue(WuMindGatewayCredential.permitsFirstRegistration(accountID: account, slotIsMissing: true))
            XCTAssertFalse(WuMindGatewayCredential.permitsFirstRegistration(accountID: account, slotIsMissing: false))
        }
        for saved in ["WM-123456", "unrecognized", " "] {
            for missing in [true, false] {
                XCTAssertFalse(WuMindGatewayCredential.permitsFirstRegistration(accountID: saved, slotIsMissing: missing))
            }
        }
    }

    func testManagedResponseRequiresOriginalWalletTokenAndLoginEvenAfterSwitchingBack() {
        let generation = UUID()
        let request = WuMindManagedRequest(gateway: "https://a.example", accountID: "alice",
                                           sessionID: generation, token: "fixture")
        func matches(_ userID: String? = nil, gateway: String = "https://a.example",
                     account: String = "alice", session: UUID? = nil, token: String? = "fixture") -> Bool {
            request.matches(gateway: gateway, accountID: account, sessionID: session ?? generation,
                            token: token, responseUserID: userID)
        }
        XCTAssertTrue(matches())
        XCTAssertTrue(matches("alice"))
        XCTAssertFalse(matches("bob"))
        XCTAssertFalse(matches(gateway: "https://a.example/test"))
        XCTAssertFalse(matches(account: "bob"))
        XCTAssertFalse(matches(token: nil))
        XCTAssertFalse(matches(token: "rotated"))
        XCTAssertFalse(matches(session: UUID()))
    }

    func testSessionSurvivesReloadOnlyOnItsIssuingGatewayAndAccount() throws {
        let session = try XCTUnwrap(WuMindGatewayCredential(gateway: "https://A.example:443/test/", accountID: "alice", token: "fixture"))
        let restored = try JSONDecoder().decode(WuMindGatewayCredential.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(restored.token(for: "https://a.example/test", accountID: "alice"), "fixture")
        XCTAssertNil(restored.token(for: "https://b.example/test", accountID: "alice"))
        XCTAssertNil(restored.token(for: "https://a.example/prod", accountID: "alice"))
        XCTAssertNil(restored.token(for: "https://a.example/test", accountID: "bob"))
        XCTAssertNil(WuMindGatewayCredential(gateway: "", accountID: "alice", token: "fixture"))
    }
}
