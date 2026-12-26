import XCTest
@testable import ShiftCore

final class WuMindGatewayCredentialTests: XCTestCase {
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
