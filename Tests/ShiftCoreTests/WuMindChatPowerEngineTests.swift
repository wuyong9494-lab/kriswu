import Foundation
import XCTest
@testable import ShiftCore

final class WuMindChatPowerEngineTests: XCTestCase {
    func testSlashCommandFilteringAndRoleBoundary() {
        let internalAll = WuMindSlashCommand.suggestions(for: "/", allowInternal: true)
        let externalAll = WuMindSlashCommand.suggestions(for: "/", allowInternal: false)
        XCTAssertTrue(internalAll.contains(where: { $0.action == .dutyBrief }))
        XCTAssertFalse(externalAll.contains(where: { $0.action == .dutyBrief }), "external users must not see Duty commands")

        let pptMatches = WuMindSlashCommand.suggestions(for: "/pp", allowInternal: false)
        XCTAssertEqual(pptMatches.map(\.action), [.buildPPT])

        let imgAlias = WuMindSlashCommand.suggestions(for: "/img", allowInternal: false)
        XCTAssertEqual(imgAlias.map(\.action), [.buildImage])

        // Once body text starts after a space, slash popup closes.
        XCTAssertTrue(WuMindSlashCommand.suggestions(for: "/ppt 季度汇报", allowInternal: true).isEmpty)
        XCTAssertEqual(WuMindSlashCommand.stripLeadingCommand(from: "/ppt 季度汇报"), "季度汇报")
        XCTAssertEqual(WuMindSlashCommand.stripLeadingCommand(from: "/ppt"), "")
    }

    func testTrailingAtMentionIgnoresEmailsAndReplacesCleanly() {
        XCTAssertNil(WuMindMentionQuery.trailingMention(in: "contact user@example.com"))
        let m1 = WuMindMentionQuery.trailingMention(in: "结合 @项目A")
        XCTAssertEqual(m1?.query, "项目A")
        XCTAssertEqual(
            WuMindMentionQuery.replacingTrailingMention(in: "结合 @项目A", with: ""),
            "结合 "
        )
        let m2 = WuMindMentionQuery.trailingMention(in: "@")
        XCTAssertEqual(m2?.query, "")
        XCTAssertEqual(m2?.tokenStartUTF16, 0)
    }

    func testTurnBranchingArchivesAndClamps() {
        let s1 = WuMindTurnBranchSnapshot(question: "Q1", answer: "A1", modelLabel: "M1")
        let (branches, active) = WuMindTurnBranchPolicy.archiveCurrentBeforeRegenerating(current: s1, existingBranches: [])
        XCTAssertEqual(branches, [s1])
        XCTAssertEqual(active, 1)
        XCTAssertEqual(WuMindTurnBranchPolicy.nextIndex(current: 1, delta: -1, total: 2), 0)
        XCTAssertEqual(WuMindTurnBranchPolicy.nextIndex(current: 0, delta: -1, total: 2), 0)
        XCTAssertEqual(WuMindTurnBranchPolicy.nextIndex(current: 1, delta: 1, total: 2), 1)
    }

    func testConversationExporterEscapesHTMLAndQuotesSnippet() {
        let turns = [
            WuMindExportTurn(question: "测 <script> & 1", answer: "第一行\n第二行", modelLabel: "DeepSeek", timestampText: "10:00")
        ]
        let md = WuMindConversationExporter.markdown(title: "测试对话", turns: turns)
        XCTAssertTrue(md.contains("# 测试对话"))
        XCTAssertTrue(md.contains("DeepSeek"))

        let html = WuMindConversationExporter.printableHTML(title: "A & B", turns: turns)
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;script&gt;"))
        XCTAssertTrue(html.contains("第一行<br/>第二行"))

        let quote = WuMindConversationExporter.quoteSnippet(from: "一段\n很长的回答", limit: 20)
        XCTAssertTrue(quote.hasPrefix("> 一段 很长的回答"))
    }

    func testSearchHighlightingAndRecentRing() {
        let spans = WuMindSearchHighlight.spans(in: "DeepSeek 季度汇报 PPT 方案", query: "deepseek ppt")
        let matches = spans.filter(\.isMatch).map(\.text)
        XCTAssertEqual(matches, ["DeepSeek", "PPT"])
        XCTAssertEqual(spans.map(\.text).joined(), "DeepSeek 季度汇报 PPT 方案")

        var recent = WuMindSearchHighlight.recordRecentQuery("PPT", into: [], limit: 3)
        recent = WuMindSearchHighlight.recordRecentQuery("视频", into: recent, limit: 3)
        recent = WuMindSearchHighlight.recordRecentQuery("ppt", into: recent, limit: 3)
        XCTAssertEqual(recent, ["ppt", "视频"])
    }
}
