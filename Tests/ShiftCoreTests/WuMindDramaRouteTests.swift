import XCTest
@testable import ShiftCore

final class WuMindDramaRouteTests: XCTestCase {
    func testOfficialAndRelayKlingNeverShareSelection() throws {
        let options = WuMindDramaRoute.options(engine: .kling, ark: "", kling: "kling-v3-omni", discovered: [])
        XCTAssertEqual(options.map(\.id), ["official", "relay:kling-v3-omni"])
        XCTAssertEqual(options.map(\.relay), [false, true])
        XCTAssertNil(options.first?.model)
        XCTAssertEqual(options.last?.model?.supportedDurations, [5, 10])
    }

    func testOnlyExplicitlyDiscoveredSoraAndNoDuplicate() throws {
        let baseline = WuMindDramaRoute.options(engine: .sora2, ark: "", kling: "", discovered: [])
        XCTAssertFalse(baseline.contains { $0.modelID == "sora-2" })
        XCTAssertTrue(baseline.contains { $0.modelID == "wan2.6-t2v" && $0.relay })
        let choices = WuMindDramaRoute.options(engine: .sora2, ark: "", kling: "", discovered: AIVideoTool.models)
        XCTAssertEqual(choices.filter { $0.id == "relay:sora-2" }.count, 1)
        XCTAssertTrue(choices.allSatisfy(\.relay))
    }

    func testDurableKlingJobBlocksResubmissionAndClears() throws {
        var shot = WuMindDramaShot(title: "片头", visualPrompt: "室内", dialogue: "")
        let endpoint = try XCTUnwrap(WuMindOwnKlingReceipt.endpoint("https://api-beijing.klingai.com:443/"))
        XCTAssertEqual(endpoint, WuMindOwnKlingReceipt.endpoint(""))
        XCTAssertNil(WuMindOwnKlingReceipt.endpoint("https://example.com/?q=1"))
        let receipt = WuMindOwnKlingReceipt(taskID: "job_1", modelID: "kling-v3-omni", endpoint: endpoint,
            imageToVideo: true, workID: "work", estimatedYuan: 3, ownerID: "owner", projectID: UUID(), shotID: shot.id)
        shot.pendingOwnKling = receipt
        var loaded = try JSONDecoder().decode(WuMindDramaShot.self, from: JSONEncoder().encode(shot))
        XCTAssertEqual(loaded.pendingOwnKling, receipt)
        XCTAssertEqual(loaded.pendingVideoDescription, "自有 · 可灵 · kling-v3-omni · 原预估 ¥3.00")
        XCTAssertTrue(loaded.hasPendingVideo)
        XCTAssertNil(loaded.pendingGatewayJobID)
        loaded.clearPendingVideo()
        XCTAssertFalse(loaded.hasPendingVideo)
        XCTAssertEqual(loaded.pendingVideoDescription, "")
    }
}
