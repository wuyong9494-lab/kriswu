import Foundation
import XCTest
@testable import ShiftCore

final class WuMindSpotlightAndActivityPolicyTests: XCTestCase {
    func testDeepLinkRoundTripAndRejection() {
        let cid = UUID()
        let chatLink = WuMindDeepLink.conversation(cid)
        XCTAssertEqual(WuMindDeepLink.parse(chatLink.url), chatLink)

        let workLink = WuMindDeepLink.work("WRK-ABC 123")
        XCTAssertEqual(WuMindDeepLink.parse(workLink.url), workLink)

        let worksLink = WuMindDeepLink.works
        XCTAssertEqual(WuMindDeepLink.parse(worksLink.url), worksLink)
        XCTAssertEqual(WuMindDeepLink.parse(WuMindDeepLink.newChat.url), .newChat)
        XCTAssertEqual(WuMindDeepLink.parse(WuMindDeepLink.voice.url), .voice)
        XCTAssertEqual(WuMindDeepLink.parse(WuMindDeepLink.studio("image").url), .studio("image"))

        // Must never match Duty links or unknown schemes.
        XCTAssertNil(WuMindDeepLink.parse(URL(string: "shiftreminder://day/2026-12-01")!))
        XCTAssertNil(WuMindDeepLink.parse(URL(string: "shiftreminder://capture/photo")!))
        XCTAssertNil(WuMindDeepLink.parse(URL(string: "https://example.com/wumind/works")!))
        XCTAssertNil(WuMindDeepLink.parse(URL(string: "shiftreminder://wumind/chat/not-a-uuid")!))
        XCTAssertNil(WuMindDeepLink.parse(URL(string: "shiftreminder://wumind/unknown")!))
    }

    func testSpotlightIdentifierEnforcesAccountBoundary() {
        let cid = UUID()
        let chatID = WuMindSpotlightPolicy.conversationIdentifier(ownerID: "WM-111111", conversationID: cid)
        let parsedChat = WuMindSpotlightPolicy.parseUniqueIdentifier(chatID)
        XCTAssertEqual(parsedChat, .init(ownerID: "WM-111111", target: .conversation(cid)))
        XCTAssertTrue(WuMindSpotlightPolicy.canOpen(parsedChat!, activeOwnerID: "WM-111111"))
        XCTAssertFalse(WuMindSpotlightPolicy.canOpen(parsedChat!, activeOwnerID: "WM-222222"))
        XCTAssertFalse(WuMindSpotlightPolicy.canOpen(parsedChat!, activeOwnerID: "local"))

        let workID = WuMindSpotlightPolicy.workIdentifier(ownerID: "WM-111111", workID: "WRK-V2-99.extra")
        let parsedWork = WuMindSpotlightPolicy.parseUniqueIdentifier(workID)
        XCTAssertEqual(parsedWork, .init(ownerID: "WM-111111", target: .work("WRK-V2-99.extra")))
        XCTAssertTrue(WuMindSpotlightPolicy.canOpen(parsedWork!, activeOwnerID: "WM-111111"))
        XCTAssertFalse(WuMindSpotlightPolicy.canOpen(parsedWork!, activeOwnerID: "WM-222222"))

        XCTAssertEqual(WuMindSpotlightPolicy.domainIdentifier(for: "WM-111111"), "wumind.account.WM-111111")
        XCTAssertNotEqual(
            WuMindSpotlightPolicy.domainIdentifier(for: "WM-111111"),
            WuMindSpotlightPolicy.domainIdentifier(for: "WM-222222")
        )
        XCTAssertFalse(WuMindSpotlightPolicy.shouldIndex(ownerID: "WM-111111", isDemo: true))
        XCTAssertTrue(WuMindSpotlightPolicy.shouldIndex(ownerID: "WM-111111", isDemo: false))
    }

    func testSpotlightSnippetRedactsSecretsAndClampsLength() {
        let raw = "## 摘要\n使用 **DeepSeek** 密钥 sk-live-secret123 和 wm_tok_999 以及 Bearer eyJhbGciOiJIUzI1NiJ9 正常文本"
        let snippet = WuMindSpotlightPolicy.sanitizedSnippet(from: raw, limit: 180)
        XCTAssertFalse(snippet.contains("sk-live-secret123"))
        XCTAssertFalse(snippet.contains("wm_tok_999"))
        XCTAssertFalse(snippet.contains("eyJhbGciOiJIUzI1NiJ9"))
        XCTAssertTrue(snippet.contains("DeepSeek"))
        XCTAssertTrue(snippet.contains("正常文本"))

        let longText = String(repeating: "甲", count: 300)
        let clamped = WuMindSpotlightPolicy.sanitizedSnippet(from: longText, limit: 60)
        XCTAssertEqual(clamped.count, 60)
        XCTAssertTrue(clamped.hasSuffix("…"))
        XCTAssertTrue(clamped.hasPrefix("甲甲甲"))

        let opaqueBlob = String(repeating: "AbCd1234", count: 12)
        let redactedBlob = WuMindSpotlightPolicy.sanitizedSnippet(from: "结果 \(opaqueBlob) 完成", limit: 180)
        XCTAssertFalse(redactedBlob.contains(opaqueBlob))
        XCTAssertTrue(redactedBlob.contains("[已隐藏]"))
    }

    func testJobLiveActivityPolicyMapping() {
        XCTAssertTrue(WuMindJobLiveActivityPolicy.shouldTrack(workType: .video))
        XCTAssertTrue(WuMindJobLiveActivityPolicy.shouldTrack(workType: .image))
        XCTAssertTrue(WuMindJobLiveActivityPolicy.shouldTrack(workType: .ppt))
        XCTAssertTrue(WuMindJobLiveActivityPolicy.shouldTrack(workType: .scene3d))
        XCTAssertFalse(WuMindJobLiveActivityPolicy.shouldTrack(workType: .code))
        XCTAssertFalse(WuMindJobLiveActivityPolicy.shouldTrack(workType: .document))

        XCTAssertEqual(WuMindJobLiveActivityPolicy.phase(forWorkStatus: "queued"), .queued)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.phase(forWorkStatus: "in_progress"), .running)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.phase(forWorkStatus: "completed"), .completed)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.phase(forWorkStatus: "failed"), .failed)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.phase(forWorkStatus: "status_unknown"), .unconfirmed)

        XCTAssertEqual(WuMindJobLiveActivityPolicy.clampedProgress(0, phase: .running), 5)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.clampedProgress(100, phase: .running), 99)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.clampedProgress(40, phase: .completed), 100)
        XCTAssertEqual(WuMindJobLiveActivityPolicy.clampedProgress(80, phase: .failed), 0)

        XCTAssertTrue(WuMindJobLiveActivityPolicy.statusText(phase: .running, progress: 62, workTypeTitle: "视频").contains("62%"))
        XCTAssertTrue(WuMindJobLiveActivityPolicy.isTerminal(.completed))
        XCTAssertTrue(WuMindJobLiveActivityPolicy.isTerminal(.failed))
        XCTAssertFalse(WuMindJobLiveActivityPolicy.isTerminal(.running))
        XCTAssertFalse(WuMindJobLiveActivityPolicy.isTerminal(.unconfirmed))
    }
}
