import XCTest
@testable import ShiftCore

final class WeeklyBriefDocumentTests: XCTestCase {
    let week = "2027-W01"
    private func item(_ status: WeeklyWorkStatus, next: Bool = false) -> WeeklyWork {
        WeeklyWork(id: next ? 2 : 1, ownerID: "employee", weekKey: next ? WeeklyWeek.shift(week, by: 1) : week,
                   title: "internal-title", meetingNote: "private-comment", status: status)
    }

    func testDataRevisionsKeepManualTextUntilSeparateDecisions() throws {
        var draft = WeeklyBrief.Document([item(.inProgress)], week: week)
        draft.pages[0] = "edited"
        draft.pages[1] += "\n人工结论"
        draft.refresh([item(.completed), item(.delayed, next: true)], week: week)
        XCTAssertEqual(draft.changes, [0, 1, 3])
        XCTAssertEqual(Set(draft.pending.keys), [0, 1])
        XCTAssertEqual(draft.pages[3], "下周已选 1 项工作")
        XCTAssertEqual(draft.pages[0], "edited")
        XCTAssertTrue(draft.pages[1].contains("推进中 1"))
        let snapshot = draft
        draft.refresh([], week: week)
        XCTAssertEqual(draft, snapshot)
        draft.resolve(0, decision: .replaceSummary)
        XCTAssertNotNil(draft.pending[0])
        draft.resolve(0, decision: .keep)
        draft.resolve(1, decision: .replaceSummary)
        XCTAssertEqual(draft.pages[0], "edited")
        XCTAssertEqual(draft.pages[1], "已完成 1 项\n推进中 0 项\n人工结论")
        XCTAssertTrue(draft.pending.isEmpty)
        draft.refresh([], week: week)
        draft.resolve(0, decision: .reset)
        XCTAssertEqual(draft.pages[0], "本周纳入 0 项工作，已完成 0 项")
    }

    func testLayoutRoundTripDoesNotRetainIdentitiesOrReportText() throws {
        let layout = WeeklyBrief.Layout(theme: .minimalIvory, spacious: true, chart: true)
        let data = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(WeeklyBrief.Layout.self, from: data), layout)
        XCTAssertEqual(Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys),
                       ["theme", "spacious", "chart"])
        let rows = [item(.delayed), item(.completed, next: true)]
        let report = try XCTUnwrap(WeeklyBrief.paginatedDeck(week: week, paragraphs: WeeklyBrief.summary(rows, week: week),
                                                              layout: layout, selection: rows, context: ["工时汇总 61 人天"]))
        XCTAssertEqual(report.theme, .minimalIvory)
        XCTAssertEqual(report.slides[0].bullets.last, "工时汇总 61 人天")
        XCTAssertEqual(report.slides[2].chart?.series.first?.values, [0, 0, 1, 0])
        let encoded = try WuMindPPTXExporter.make(deck: report)
        for name in ["employee", "internal-title", "private-comment"] {
            XCTAssertNil(encoded.range(of: Data(name.utf8)))
        }
        XCTAssertNotNil(encoded.range(of: Data("ppt/charts/chart1.xml".utf8)))
        // Some Office readers route the square emoji's entire run through a font without CJK glyphs.
        XCTAssertNil(encoded.range(of: Data("▪ ".utf8)))
        XCTAssertNotNil(encoded.range(of: Data("•  工时汇总 61 人天".utf8)))
    }

    func testLongAndMixedTextFlowsToAdditionalSlidesWithoutDataLoss() throws {
        let line = String(repeating: "计划🛰️", count: 112)
        let paragraphs = ["一", line, "1\n2\n3\n4\n5\n6", "计划"]
        let report = try XCTUnwrap(WeeklyBrief.paginatedDeck(week: week, paragraphs: paragraphs, layout: .init(), selection: []))
        XCTAssertEqual(report.slides.map(\.id), Array(1...7))
        XCTAssertEqual(report.slides[1...3].flatMap(\.bullets).joined(), line)
        XCTAssertEqual(report.slides[5].bullets, ["6"])
        XCTAssertTrue(report.slides.allSatisfy { $0.bullets.count <= 5 && $0.bullets.allSatisfy { $0.count <= 32 } })
        XCTAssertNil(WeeklyBrief.paginatedDeck(week: week, paragraphs: ["", "A", "B", "C"], layout: .init(), selection: []))
        XCTAssertNil(WeeklyBrief.paginatedDeck(week: week, paragraphs: ["A", "B", "C", String(repeating: "A\n", count: 211)],
                                               layout: .init(), selection: []))
    }
}
