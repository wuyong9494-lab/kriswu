import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftCore

final class WuMindOwnVideoRecoveryTests: XCTestCase {
    private static func reply(_ request: URLRequest, _ body: Data, status: Int = 200) -> (Data, URLResponse) {
        (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func testDiscoveryRetainsTwoBillingRoutesForOneModelID() throws {
        let data = Data(#"{"data":[{"id":"gemini-omni-1.2-flash"},{"id":"veo-3.1-generate-preview"}]}"#.utf8)
        let official = AIVideoTool.parseDiscoveredVideoModels(from: data, provider: .gemini, isRelay: false)
        let relay = AIVideoTool.parseDiscoveredVideoModels(from: data, provider: .openAI, isRelay: true)
        let merged = AIVideoTool.videoChoices(discovered: official + relay + official)
        XCTAssertEqual(Set(merged.map(\.videoChoiceID)).count, merged.count)
        for model in official {
            XCTAssertEqual(model.provider, .gemini)
            XCTAssertFalse(model.requiresOpenAIRelay)
            let pair = merged.filter { $0.id == model.id }
            XCTAssertEqual(pair.count, 2)
            XCTAssertEqual(pair.filter(\.requiresOpenAIRelay).map(\.provider), [.openAI])
        }
        let drama = WuMindDramaRoute.options(engine: .veo3, ark: "", kling: "", discovered: official + relay)
        XCTAssertEqual(Set(drama.filter { $0.modelID == official.first?.id }.map(\.relay)), [true, false])
    }

    func testKlingPairSelectionSurvivesOldSingleAndNeverFallsBack() throws {
        let single = UUID().uuidString, access = UUID().uuidString, secret = UUID().uuidString
        let c = KlingOfficialVideoClient.selectedCredentials(single: single, access: access, secret: secret, preference: "pair")
        XCTAssertTrue(c?.apiKey.isEmpty == true && c?.accessKey == access)
        let legacy = KlingOfficialVideoClient.selectedCredentials(single: single, access: access, secret: secret, preference: nil)
        XCTAssertTrue(legacy?.apiKey == single)
        XCTAssertNil(KlingOfficialVideoClient.selectedCredentials(single: single, access: access, secret: nil, preference: "pair"))
        XCTAssertNil(KlingOfficialVideoClient.selectedCredentials(single: nil, access: access, secret: secret, preference: "single"))
        XCTAssertTrue(KlingOfficialVideoClient.modelIDs.allSatisfy(KlingOfficialVideoClient.validModelID))
        XCTAssertFalse(KlingOfficialVideoClient.validModelID(" "))
        XCTAssertTrue(KlingOfficialVideoClient.isOfficialEndpoint(""))
        XCTAssertTrue(KlingOfficialVideoClient.isOfficialEndpoint("https://api-beijing.klingai.com:443/v1/videos"))
        for base in ["https://api.klingai.com.example.org", "https://api.klingai.com:5443", "https://aihubmix.com/v1",
                     "https://api.klingai.com?redirect=1", "https://api.klingai.com/manage", "http://api.klingai.com"] {
            XCTAssertFalse(KlingOfficialVideoClient.isOfficialEndpoint(base))
        }
    }

    func testClipReceiptRequiresTaskOwnerCredentialAndEndpoint() throws {
        let receipt = WuMindOwnClipReceipt(owner: "local", binding: "binding", model: "kling-v3", provider: "kling",
            mode: "std", endpoint: KlingOfficialVideoClient.defaultBaseURL, imageToVideo: true)
        let saved = try JSONDecoder().decode(WuMindOwnClipReceipt.self, from: JSONEncoder().encode(receipt))
        XCTAssertTrue(saved.canResume(owner: "local", binding: "binding", endpoint: "", taskID: "old"))
        XCTAssertFalse(saved.canResume(owner: "other", binding: "binding", endpoint: "", taskID: "old"))
        XCTAssertFalse(saved.canResume(owner: "local", binding: "new", endpoint: "", taskID: "old"))
        XCTAssertFalse(saved.canResume(owner: "local", binding: "binding", endpoint: "", taskID: nil))
        XCTAssertFalse(saved.canResume(owner: "local", binding: "binding", endpoint: "https://api.klingai.com", taskID: "old"))
    }

    func testUnifiedAndStandardRecoveryOnlyReadOriginalVideo() async throws {
        let model = try XCTUnwrap(AIVideoTool.models.first { $0.id == "kling-v3-omni" })
        let clip = Data([0,0,0,24]) + Data("ftypisom".utf8) + Data(repeating: 0, count: 32)
        for unified in [true, false] {
            let expected = (unified ? "/ai" : "") + "/v1/videos/old"
            let tool = AIVideoTool(pollIntervalNanoseconds: 0, maxPollAttempts: 1) { req in
                XCTAssertEqual(req.httpMethod, "GET")
                if req.url?.path == expected {
                    return Self.reply(req, Data(#"{"id":"old","status":"completed"}"#.utf8))
                }
                XCTAssertEqual(req.url?.path, expected + "/content")
                return Self.reply(req, clip)
            }
            let result = try await tool.resume(model: model, apiKey: UUID().uuidString, taskID: "old",
                baseURL: "https://aihubmix.com/v1", unifiedVideoAPI: unified)
            XCTAssertEqual(result, clip)
        }
    }

    func testFailedReadNeverResubmitsOrAcceptsDifferentJob() async throws {
        let model = try XCTUnwrap(AIVideoTool.models.first { $0.id == "kling-v3-omni" })
        let tool = AIVideoTool(pollIntervalNanoseconds: 0, maxPollAttempts: 2) { req in
            XCTAssertEqual(req.httpMethod, "GET")
            XCTAssertEqual(req.url?.path, "/v1/videos/old")
            return Self.reply(req, Data(#"{"id":"other","status":"completed"}"#.utf8))
        }
        for id in ["", "../video", "video/error", "old"] {
            do {
                _ = try await tool.resume(model: model, apiKey: UUID().uuidString, taskID: id,
                        baseURL: "https://aihubmix.com/v1", unifiedVideoAPI: false)
                XCTFail("Different task was accepted")
            } catch { XCTAssertEqual(error as? AIVideoToolError, .invalidJobResponse) }
        }
    }

    func testAmbiguousServerResponseCannotSwitchProtocolAndBillTwice() async throws {
        let model = try XCTUnwrap(AIVideoTool.models.first { $0.id == "kling-v3-omni" })
        let tool = AIVideoTool(pollIntervalNanoseconds: 0, maxPollAttempts: 1) { req in
            XCTAssertEqual(req.url?.path, "/v1/videos")
            return Self.reply(req, Data(#"{"error":{"message":"gateway failure at /ai/v1/videos"}}"#.utf8), status: 502)
        }
        do {
            _ = try await tool.generate(model: model, apiKey: UUID().uuidString, prompt: "城市",
                options: .init(durationSeconds: 5, customBaseURL: "https://aihubmix.com/v1"))
            XCTFail("Ambiguous POST was replayed")
        } catch { XCTAssertEqual((error as? AIProviderToolDiagnosticError)?.statusCode, 502) }
    }
}

extension WuMindOwnVideoRecoveryTests {
    func testLivePickerUsesTestingRealtimeCatalogWithoutSubstitution() throws {
        let realtime = WuMindCatalogModel(id: "model-b", displayName: "B", capabilities: ["realtime_voice"],
            pricingMode: "per_minute", unitPriceYuan: 0.5, enabled: true, probeStatus: "unverified")
        var config = WuMindCommercialConfig(pricing: [])
        var textOnly = realtime
        textOnly.id = "model-text"
        textOnly.capabilities = ["chat"]
        var unavailable = realtime
        unavailable.id = "model-a"
        unavailable.enabled = false
        let catalog = [textOnly, unavailable, realtime, realtime]
        XCTAssertEqual(AILiveProtocol.voiceModels(managed: true, config: config, catalog: catalog), AILiveProtocol.managedModels)
        config.testingCatalogStatus = "listed"
        XCTAssertEqual(AILiveProtocol.voiceModels(managed: true, config: config, catalog: catalog).map(\.id), ["model-b"])
        XCTAssertTrue(AILiveProtocol.voiceModels(managed: true, config: config, catalog: []).isEmpty)
        XCTAssertEqual(AILiveProtocol.voiceModels(managed: false, config: config, catalog: catalog), AILiveProtocol.models)
    }

    func testKlingSubmissionWaitsForDurableReceipt() async throws {
        let client = KlingOfficialVideoClient(pollIntervalNanoseconds: 0) { _ in
            XCTFail("A failed local save must prevent POST")
            throw URLError(.badURL)
        }
        struct Full: Error {}
        do {
            _ = try await client.generate(prompt: "远景", config: .init(apiKey: UUID().uuidString),
                                          onWillSubmit: { throw Full() })
            XCTFail("Expected save failure")
        } catch { XCTAssertTrue(error is Full) }
    }

    func testNoAcknowledgementKeepsShotLockedAndCannotBindTwice() throws {
        var shot = WuMindDramaShot(title: "开场", visualPrompt: "远景", dialogue: "")
        let initial = WuMindOwnKlingReceipt(taskID: "", modelID: "kling-v3", endpoint: KlingOfficialVideoClient.defaultBaseURL,
            imageToVideo: true, workID: "local", estimatedYuan: 3.0, ownerID: "owner", projectID: UUID(), shotID: shot.id)
        shot.pendingOwnKling = initial
        let restored = try JSONDecoder().decode(WuMindDramaShot.self, from: JSONEncoder().encode(shot))
        XCTAssertTrue(restored.hasPendingVideo)
        let receipt = try XCTUnwrap(restored.pendingOwnKling)
        XCTAssertTrue(receipt.awaitingTaskID)
        for badID in ["", "  ", "../other", "id?next=1"] { XCTAssertThrowsError(try receipt.bindingTask(badID)) }
        let confirmed = try receipt.bindingTask("  task_11  ")
        XCTAssertEqual(confirmed.taskID, "task_11")
        XCTAssertFalse(confirmed.awaitingTaskID)
        XCTAssertThrowsError(try confirmed.bindingTask("other"))
    }
}
