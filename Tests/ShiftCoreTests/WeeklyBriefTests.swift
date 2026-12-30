import XCTest
@testable import ShiftCore

final class WeeklyBriefTests: XCTestCase {
    let week = "2026-W12"
    private func work(_ id: Int, _ status: WeeklyWorkStatus, owner: String = "self", next: Bool = false) -> WeeklyWork {
        WeeklyWork(id: id, ownerID: owner, weekKey: next ? WeeklyWeek.shift(week, by: 1) : week,
                   title: "private-note", meetingNote: "do-not-share", status: status)
    }

    func testPrivateFieldsOmittedAndOnlyLatestVersionCounted() throws {
        let me = WeeklyProfile(id: 1, userID: "self", displayName: "sample", role: .member)
        var old = work(1, .delayed)
        old.updatedAt = "2026-01-01"
        var latest = work(1, .completed)
        latest.updatedAt = "2026-01-02"
        let rows = [old, latest, work(2, .stopped), work(3, .delayed, owner: "someone"), work(4, .inProgress, next: true)]
        XCTAssertTrue(WeeklyBrief.candidates(rows, week: week, me: nil).isEmpty)
        var denied = me
        denied.approved = false
        XCTAssertTrue(WeeklyBrief.candidates(rows, week: week, me: denied).isEmpty)
        let items = WeeklyBrief.candidates(rows, week: week, me: me)
        XCTAssertEqual(items.count, 3)
        let text = WeeklyBrief.summary(items, week: week)
        XCTAssertEqual(text[0], "本周纳入 2 项工作，已完成 1 项")
        XCTAssertEqual(text[3], "下周已选 1 项工作")
        let deck = try XCTUnwrap(WeeklyBrief.deck(week: week, paragraphs: text))
        XCTAssertEqual(deck.slides.count, 4)
        let data = try JSONEncoder().encode(deck)
        for value in ["private-note", "do-not-share", "someone", "sample"] {
            XCTAssertNil(data.range(of: Data(value.utf8)))
        }
        let pptx = try WuMindPPTXExporter.make(deck: deck)
        XCTAssertTrue(pptx.starts(with: [0x50, 0x4b]))
        XCTAssertNotNil(pptx.range(of: Data("ppt/slides/slide4.xml".utf8)))
    }

    func testChangedOwnershipOrPeriodNeverRevivesAnOlderReportItem() {
        let me = WeeklyProfile(id: 1, userID: "self", displayName: "sample", role: .member)
        var old = work(5, .delayed)
        old.updatedAt = "2026-01-01"
        var changed = old
        changed.ownerID = "someone"
        for stamp in [old.updatedAt, "2026-01-02"] {
            changed.updatedAt = stamp
            for rows in [[old, changed], [changed, old]] {
                XCTAssertTrue(WeeklyBrief.candidates(rows, week: week, me: me).isEmpty)
            }
        }
        changed.ownerID = old.ownerID
        changed.weekKey = WeeklyWeek.shift(week, by: 2)
        XCTAssertTrue(WeeklyBrief.candidates([old, changed], week: week, me: me).isEmpty)
        var unambiguous = old
        unambiguous.updatedAt = "2026-01-03"
        XCTAssertEqual(WeeklyBrief.candidates([old, changed, unambiguous], week: week, me: me), [unambiguous])
    }

    func testEditingRejectsTruncation() {
        XCTAssertNil(WeeklyBrief.deck(week: week, paragraphs: ["Title"]))
        for invalid in [" ", "1\n2\n3\n4\n5\n6", String(repeating: "文", count: 33)] {
            XCTAssertNil(WeeklyBrief.deck(week: week, paragraphs: ["a", "b", "c", invalid]))
        }
    }
}
