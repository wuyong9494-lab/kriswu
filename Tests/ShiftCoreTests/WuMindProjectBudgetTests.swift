import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindProjectBudgetTests: XCTestCase {
    private let gateway = "https://fixture.invalid/worker"

    func testScopedRequestsRequireValidCapAndIdempotencyWhileLegacyCallsStayUnchanged() throws {
        let id = UUID()
        for value: Double in [.nan, .infinity, .greatestFiniteMagnitude, -1, 0, 0.0000001] {
            XCTAssertThrowsError(try WuMindProjectBudget(projectID: id, capYuan: value, priorYuan: 0))
        }
        for value: Double in [.nan, .infinity, .greatestFiniteMagnitude, -0.01] {
            XCTAssertThrowsError(try WuMindProjectBudget(projectID: id, capYuan: nil, priorYuan: value))
        }
        let scoped = try WuMindProjectBudget(projectID: id, capYuan: nil, priorYuan: 0.1 + 0.2)
        func request(_ budget: WuMindProjectBudget?, _ key: String?) throws -> URLRequest {
            try WuMindGatewayClient().billableRequest(gatewayURL: gateway, userToken: "fixture", path: "/v1/videos",
                timeout: 20, idempotencyKey: key, projectBudget: budget)
        }
        for key in [nil, "", "a b", "bad\nkey", "界", String(repeating: "a", count: 97)] {
            XCTAssertThrowsError(try request(scoped, key))
        }
        let req = try request(scoped, "fixture-1")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-WuMind-Project-Prior-Micros"), "300000")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-WuMind-Project-Cap-Micros"), "0")
        XCTAssertEqual(req.url?.path, "/worker/v1/budgeted/videos")
        let existing = try request(nil, nil)
        XCTAssertNil(existing.value(forHTTPHeaderField: "X-WuMind-Project-ID"))
        XCTAssertNil(existing.value(forHTTPHeaderField: "Idempotency-Key"))
        XCTAssertEqual(existing.url?.path, "/worker/v1/videos")
    }

    func testAllPaidDramaRequestsFailClosedWithoutRetryingLegacyEndpoints() async throws {
        actor Recorder {
            var paths = [String]()
            func append(_ request: URLRequest, id: UUID) throws {
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-WuMind-Project-ID"), id.uuidString)
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-WuMind-Project-Prior-Micros"), "123456")
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-WuMind-Project-Cap-Micros"), "12300000")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), "fixture-1")
                paths.append(try XCTUnwrap(request.url).path)
            }
        }
        let log = Recorder()
        let budget = try WuMindProjectBudget(projectID: UUID(), capYuan: 12.30, priorYuan: 0.123456)
        let client = WuMindGatewayClient(dataTransport: { req in
            try await log.append(req, id: budget.projectID)
            return (Data(#"{"code":"project_budget_exceeded"}"#.utf8),
                    HTTPURLResponse(url: try XCTUnwrap(req.url), statusCode: 409, httpVersion: nil, headerFields: nil)!)
        }, streamTransport: { req, response, _ in
            try await log.append(req, id: budget.projectID)
            try response(404)
        })
        let routes = ["chat/completions", "images/generations", "images/edits", "videos", "videos/extend",
                      "videos/lip-sync", "audio/speech", "audio/transcriptions"]
        for route in routes {
            do {
                switch route {
                case "chat/completions":
                    for try await _ in client.streamChat(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        modelID: "model", messages: [.init(role: .user, text: "fixture")], systemPrompt: nil,
                        deepThinking: false, idempotencyKey: "fixture-1") { XCTFail("Unexpected event") }
                case "images/generations", "images/edits":
                    _ = try await client.generateManagedImages(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        modelID: "model", prompt: "fixture",
                        referenceImages: route.hasSuffix("edits") ? [.init(data: Data([1]))] : [], idempotencyKey: "fixture-1")
                case "videos":
                    _ = try await client.submitManagedVideo(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        modelID: "model", prompt: "fixture", seconds: 4, size: "720x1280", idempotencyKey: "fixture-1")
                case "videos/extend":
                    _ = try await client.submitManagedVideoExtend(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        sourceJobID: "VID-orig", prompt: "fixture", idempotencyKey: "fixture-1")
                case "videos/lip-sync":
                    _ = try await client.submitManagedVideoLipSync(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        sourceJobID: "VID-orig", text: "fixture", idempotencyKey: "fixture-1")
                case "audio/speech":
                    _ = try await client.synthesizeManagedSpeech(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        text: "fixture", idempotencyKey: "fixture-1")
                default:
                    _ = try await client.transcribeManagedAudio(gatewayURL: gateway, userToken: "fixture", projectBudget: budget,
                        audioData: Data([1]), filename: "f.m4a", mimeType: "audio/mp4", idempotencyKey: "fixture-1")
                }
                XCTFail("Unexpected success \(route)")
            } catch WuMindGatewayClient.GatewayError.budgetRejected(let refusal) {
                XCTAssertEqual(refusal, route == "chat/completions" ? .unsupported : .exceeded)
            }
        }
        let paths = await log.paths
        XCTAssertEqual(paths, routes.map { "/worker/v1/budgeted/" + $0 })
    }

    func testConflictsAndUncertainOutcomesPreserveVideoReceipt() {
        for code in ["project_request_conflict", "project_request_pending", "idempotency_in_progress",
                     "duplicate_in_flight", "duplicate_settled", ""] {
            let error = WuMindGatewayClient.mapHTTPError(statusCode: 409, data: Data("{\"code\":\"\(code)\"}".utf8))
            XCTAssertFalse(WuMindManagedVideoSubmission.isDefinitiveRejection(error))
        }
        for code in ["project_budget_exceeded", "project_budget_changed"] {
            let error = WuMindGatewayClient.mapHTTPError(statusCode: 409, data: Data("{\"code\":\"\(code)\"}".utf8))
            XCTAssertTrue(WuMindManagedVideoSubmission.isDefinitiveRejection(error))
        }
    }

    func testBudgetReadsWritesAndDeletingUserAudioCache() async throws {
        let id = UUID()
        let client = WuMindGatewayClient(dataTransport: { req in
            let url = try XCTUnwrap(req.url)
            let body: String
            let deleting = req.httpMethod == "DELETE"
            XCTAssertEqual(url.path, deleting ? "/worker/v1/audio/cache" : "/worker/v1/project-budget")
            XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
            XCTAssertEqual(req.value(forHTTPHeaderField: "X-WuMind-Project-ID"), deleting ? nil : id.uuidString)
            switch req.httpMethod {
            case "PUT":
                let data = try XCTUnwrap(req.httpBody)
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                XCTAssertTrue(json["capMicros"] is NSNull)
                XCTAssertEqual(json["priorMicros"] as? Int, 1500000)
                XCTAssertEqual(json["revision"] as? Int, 1)
                body = #"{"version":1,"projectID":"\#(id)","capMicros":null,"revision":2,"spentMicros":1500000,"reservedMicros":0}"#
            case "DELETE": body = #"{"ok":true,"cleared":3}"#
            default:
                XCTAssertEqual(req.httpMethod, "GET")
                body = #"{"version":1,"projectID":"\#(id)","capMicros":2300000,"revision":1,"spentMicros":1500000,"reservedMicros":200000}"#
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, streamTransport: { _, _, _ in XCTFail("Unexpected stream") })
        let original = try await client.projectBudgetStatus(gatewayURL: gateway, userToken: "fixture", projectID: id)
        XCTAssertEqual(original.capYuan, 2.30)
        XCTAssertEqual(original.reservedYuan, 0.20)
        XCTAssertEqual(original.spentYuan, 1.50)
        let disabled = try WuMindProjectBudget(projectID: id, capYuan: nil, priorYuan: original.spentYuan)
        let updated = try await client.updateProjectBudget(gatewayURL: gateway, userToken: "fixture", budget: disabled,
                                                            expectedRevision: original.revision)
        XCTAssertNil(updated.capYuan)
        XCTAssertEqual(updated.revision, 2)
        let count = try await client.clearAudioCache(gatewayURL: gateway, userToken: "fixture")
        XCTAssertEqual(count, 3)
    }

    func testMalformedOrCrossProjectStatusIsRejected() async {
        let id = UUID()
        for fields in [#""projectID":"\#(UUID())","capMicros":null"#, #""projectID":"\#(id)""#,
                       #""projectID":"\#(id)","capMicros":-1"#] {
            let client = WuMindGatewayClient(dataTransport: { req in
                let body = #"{\#(fields),"version":1,"revision":1,"spentMicros":1,"reservedMicros":2}"#
                return (Data(body.utf8), HTTPURLResponse(url: try XCTUnwrap(req.url), statusCode: 200,
                                                        httpVersion: nil, headerFields: nil)!)
            }, streamTransport: { _, _, _ in XCTFail("Unexpected stream") })
            do {
                _ = try await client.projectBudgetStatus(gatewayURL: gateway, userToken: "fixture", projectID: id)
                XCTFail("Invalid response accepted")
            } catch {}
        }
    }
}
