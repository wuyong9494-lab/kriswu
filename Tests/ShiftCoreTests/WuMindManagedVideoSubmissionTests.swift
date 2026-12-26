import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindManagedVideoSubmissionTests: XCTestCase {
    private let gateway = "https://worker.example/fixtures"
    private let key = "vid-studio-1"

    func testLostReceiptSurvivesRelaunchAndNeverResubmits() async throws {
        actor Transport {
            var requests: [String] = []
            func send(_ request: URLRequest) throws -> (Data, URLResponse) {
                let url = try XCTUnwrap(request.url)
                requests.append("\(request.httpMethod ?? "") \(url.path)")
                if request.httpMethod == "POST" {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "vid-studio-1")
                    // The upstream has already accepted the job when the connection drops.
                    throw URLError(.networkConnectionLost)
                }
                let body: String
                if url.path.hasSuffix("/recovery") {
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "vid-studio-1")
                    body = requests.count == 2
                        ? #"{"idempotencyKey":"vid-studio-1","job":null}"#
                        : #"{"idempotencyKey":"vid-studio-1","job":{"id":"VID-actual","model":"fixture","status":"queued"}}"#
                } else {
                    body = #"{"id":"VID-actual","model":"fixture","status":"completed"}"#
                }
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }
        let transport = Transport()
        let client = WuMindGatewayClient(dataTransport: { try await transport.send($0) },
                                         streamTransport: { _, _, _ in XCTFail("Unexpected stream") })
        let receipt = try XCTUnwrap(WuMindManagedVideoSubmission(gateway: gateway, accountID: "A", idempotencyKey: key))
        let persisted = try JSONEncoder().encode(receipt)
        do {
            _ = try await client.submitManagedVideo(gatewayURL: gateway, userToken: "fixture", modelID: "fixture",
                                                    prompt: "日出", seconds: 4, size: "1280x720", idempotencyKey: key)
            XCTFail("Expected a lost receipt")
        } catch {
            XCTAssertFalse(WuMindManagedVideoSubmission.isDefinitiveRejection(error))
        }
        let restored = try JSONDecoder().decode(WuMindManagedVideoSubmission.self, from: persisted)
        for (address, account, requestKey) in [
            (gateway + "/other", "A", key), (gateway, "B", key), (gateway, "A", "other")
        ] {
            let blocked = try await restored.recover(gateway: address, accountID: account, idempotencyKey: requestKey,
                                                     token: "fixture", client: client)
            XCTAssertNil(blocked)
        }
        let pending = try await restored.recover(gateway: gateway, accountID: "A", idempotencyKey: key,
                                                 token: "fixture", client: client)
        XCTAssertNil(pending)
        let recovered = try await restored.recover(gateway: gateway + "/", accountID: "A", idempotencyKey: key,
                                                   token: "fixture", client: client)
        let jobID = try XCTUnwrap(recovered?.id)
        let origin = WuMindVideoJobOrigin(gateway: gateway, accountID: "A", jobID: jobID)
        let status = try await WuMindBackgroundVideoRecovery.fetchOriginalStatus(
            origin: origin, gateway: gateway, accountID: "A", jobID: jobID, token: "fixture", client: client
        )
        XCTAssertEqual(status?.status, "completed")
        let requests = await transport.requests
        XCTAssertEqual(requests, [
            "POST /fixtures/v1/videos", "GET /fixtures/v1/videos/recovery",
            "GET /fixtures/v1/videos/recovery", "GET /fixtures/v1/videos/VID-actual"
        ])
    }

    func testOnlyDefinitivePostRejectionsAllowRetry() {
        typealias Failure = WuMindGatewayClient.GatewayError
        let ambiguous: [Error] = [
            CancellationError(), URLError(.timedOut), Failure.network, Failure.invalidResponse,
            Failure.serverMessage("HTTP 502"), Failure.serverMessage("duplicate_in_flight")
        ]
        for error in ambiguous {
            XCTAssertFalse(WuMindManagedVideoSubmission.isDefinitiveRejection(error))
        }
        for error in [Failure.unauthorized, .insufficientBalance, .modelNotEnabled("disabled"),
                      .upstreamAuthFailed("auth"), .upstreamBalanceInsufficient("balance"), .invalidGatewayURL] {
            XCTAssertTrue(WuMindManagedVideoSubmission.isDefinitiveRejection(error))
        }
    }

    func testReceiptRejectsMissingOrAmbiguousIdentifiers() {
        for invalidKey in ["", " ", " x", String(repeating: "x", count: 97)] {
            XCTAssertNil(WuMindManagedVideoSubmission(gateway: gateway, accountID: "A", idempotencyKey: invalidKey))
        }
        XCTAssertNil(WuMindManagedVideoSubmission(gateway: gateway, accountID: "", idempotencyKey: key))
        XCTAssertNil(WuMindManagedVideoSubmission(gateway: "invalid", accountID: "A", idempotencyKey: key))
    }
}
