import XCTest
@testable import ShiftCore

final class DutyTodayLayoutTests: XCTestCase {
    func testCompactAndExpandedHaveSameLeadingActionsWithoutDuplicateLinks() {
        let overview = DutyTodayLayout(stored: [], hidden: [], expanded: false, restWarning: false, hasTurn: true)
        XCTAssertEqual(overview.leading, [.meeting, .stats])
        XCTAssertTrue(overview.remaining.isEmpty && overview.canExpand)
        XCTAssertTrue(overview.showNextMetric)
        XCTAssertFalse(overview.showDepartmentShortcut)
        let expanded = DutyTodayLayout(stored: [], hidden: [], expanded: true, restWarning: false, hasTurn: true)
        XCTAssertEqual(expanded.leading, overview.leading)
        XCTAssertEqual(expanded.remaining.count, TodayCard.allCases.count - 2)
        XCTAssertFalse(expanded.showDepartmentShortcut || expanded.showNextMetric)
        XCTAssertTrue(expanded.remaining.contains(.workLog))
    }

    func testExistingOrderWinsAndUnavailableCardsAreNotRestored() {
        let old = ["games", "gone", "tasks", "tasks", "stats", "week", "workLog", "dutyInsight",
                   "changes", "meeting", "favorites", "upcoming", "syncStatus"]
        let expanded = DutyTodayLayout(stored: old, hidden: ["games", "changes", "dutyInsight", "meeting"],
                                       expanded: true, restWarning: true, hasTurn: true)
        XCTAssertEqual(expanded.leading, [.tasks, .stats])
        XCTAssertEqual(expanded.remaining, [.week, .workLog, .favorites, .upcoming, .syncStatus])
        XCTAssertTrue(expanded.showDepartmentShortcut && expanded.showNextMetric)
    }

    func testWeekRespectsExistingOrderAndIsNeverInsertedTwice() {
        let layouts = [[], ["week", "tasks", "meeting", "stats"]]
        for stored in layouts {
            for hidden in [[], ["meeting"], ["stats"], ["meeting", "stats"], ["week"]] {
                for expanded in [true, false] {
                    let layout = DutyTodayLayout(stored: stored, hidden: hidden, expanded: expanded,
                                                 restWarning: false, hasTurn: true)
                    let visible = layout.leading + layout.remaining
                    let allowed = DutyTodayLayout.order(stored: stored).filter { !hidden.contains($0.rawValue) }
                    XCTAssertEqual(visible, expanded ? allowed : Array(allowed.prefix(2)))
                    XCTAssertLessThanOrEqual(visible.filter { $0 == .week }.count, 1)
                }
            }
        }
        let hidden = TodayCard.allCases.filter { $0 != .week }.map(\.rawValue)
        let week = DutyTodayLayout(stored: [], hidden: hidden, expanded: false, restWarning: true, hasTurn: true)
        XCTAssertEqual(week.leading, [.week])
        XCTAssertFalse(week.canExpand)
    }

    func testImportantWarningsAreNotFoldedAndAppearOnce() {
        let compact = DutyTodayLayout(stored: [], hidden: [], expanded: false, restWarning: true, hasTurn: true)
        XCTAssertEqual(compact.leading, [.meeting, .stats, .dutyInsight])
        XCTAssertTrue(compact.warningsOnly && compact.showNextMetric)
        let expanded = DutyTodayLayout(stored: [], hidden: [], expanded: true, restWarning: true, hasTurn: true)
        XCTAssertEqual((expanded.leading + expanded.remaining).filter { $0 == .dutyInsight }.count, 1)
        XCTAssertFalse(expanded.warningsOnly || expanded.showNextMetric)
    }

    func testAllHiddenAndTwoSelectedCardsNeedNoDisclosure() {
        let hidden = TodayCard.allCases.map(\.rawValue)
        let none = DutyTodayLayout(stored: [], hidden: hidden, expanded: true, restWarning: true, hasTurn: true)
        XCTAssertTrue(none.leading.isEmpty && none.remaining.isEmpty)
        XCTAssertFalse(none.canExpand)
        let choices = hidden.filter { $0 != "stats" && $0 != "dutyInsight" }
        for hasTurn in [true, false] {
            let pair = DutyTodayLayout(stored: [], hidden: choices, expanded: false, restWarning: true, hasTurn: hasTurn)
            XCTAssertEqual(pair.leading, [.stats, .dutyInsight])
            XCTAssertFalse(pair.canExpand || pair.warningsOnly)
            XCTAssertEqual(pair.showNextMetric, !hasTurn)
        }
    }
}
