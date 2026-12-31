import XCTest
@testable import ShiftCore

final class WuMindCatalogSelectionTests: XCTestCase {
    private func model(_ id: String) -> WuMindCatalogModel {
        .init(id: id, displayName: id, inputPricePerMillion: 1, outputPricePerMillion: 2, enabled: true)
    }

    func testProbesPricingCapabilityAndSelectionAreSeparate() {
        let chat = model("gpt-4.1-mini")
        var denied = model("denied"), retired = model("retired"), unpriced = model("pending"), off = model("off")
        denied.probeStatus = "permission_denied"
        retired.deprecated = true
        unpriced.pricingStatus = "pending_pricing"
        off.enabled = false
        let video = WuMindCatalogModel(id: "kling-v3", displayName: "Kling", capabilities: ["video"],
                                       pricingMode: "per_second", unitPriceYuan: 1, enabled: true)
        let options = WuMindCatalogSelection.options([chat, chat, video, denied, retired, off, unpriced])
        XCTAssertEqual(options.map(\.id), [chat.id, video.id])
        XCTAssertFalse(options[0].isVerified)
        XCTAssertFalse(options[1].supportsChat)
        XCTAssertEqual(WuMindCatalogSelection.brand("deepseek-v4-flash", vendor: "aihubmix"), "deepSeek")
        XCTAssertEqual(WuMindCatalogSelection.brand("claude-sonnet-4-6", vendor: "aihubmix"), "claude")
    }
    func testSameSizeReplacementRequiresExplicitSelectionAndNewPrice() {
        let item = WuMindPricingItem(id:"old",provider:"openAI",displayName:"Old",inputPricePerMillion:2,outputPricePerMillion:4)
        var revised = item
        revised.outputPricePerMillion = 8
        XCTAssertEqual(WuMindCatalogSelection.current("", in: [item]), item)
        XCTAssertEqual(WuMindCatalogSelection.current("old", in: [revised])?.outputPricePerMillion, 8)
        revised.id = "new"
        XCTAssertNil(WuMindCatalogSelection.current("old", in: [revised]))
        XCTAssertNil(WuMindCatalogSelection.current("", in: []))
    }
}
