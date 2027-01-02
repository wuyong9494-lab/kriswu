import XCTest
@testable import ShiftCore

final class DutyAttentionTests: XCTestCase {
    func testCompactHomeAlwaysShowsExactlyTheMostUrgentWarningAndExpansionLosesNone() {
        for mask in 0..<(1 << DutyAttention.allCases.count) {
            let ordered = DutyAttention.allCases.filter { mask & (1 << $0.rawValue) != 0 }
            let alerts = Set(ordered.reversed())
            XCTAssertEqual(DutyAttention.visible(alerts, expanded: false), Array(ordered.prefix(1)))
            XCTAssertEqual(DutyAttention.visible(alerts, expanded: true), ordered)
        }
        XCTAssertEqual(DutyAttention.visible([.notice, .handoff, .review], expanded: false), [.handoff])
        XCTAssertEqual(DutyAttention.visible([.notice, .review, .reminders], expanded: false), [.review])
    }

    func testFreshProfilesOnlyAndHiddenCardsStayHidden() {
        let fresh = DutyTodayLayout.recommendedOrder
        XCTAssertEqual(Set(fresh), Set(TodayCard.allCases.map(\.rawValue)))
        XCTAssertEqual(fresh.count, TodayCard.allCases.count)
        XCTAssertEqual(DutyTodayLayout.order(stored: []).prefix(2), [.meeting, .stats])
        let compact = DutyTodayLayout(stored: fresh, hidden: [], expanded: false, restWarning: false, hasTurn: true)
        XCTAssertEqual(compact.leading, [.week, .meeting])
        for card in TodayCard.allCases {
            let expanded = DutyTodayLayout(stored: fresh, hidden: [card.rawValue], expanded: true,
                                           restWarning: true, hasTurn: true)
            let all = (expanded.leading + expanded.remaining).map(\.rawValue)
            XCTAssertEqual(all, fresh.filter { $0 != card.rawValue })
        }
    }

    func testSyncHealthDistinguishesMissingPublicationFromIncompleteOrStale() {
        func health(_ hasToday: Bool = false, changes: Bool = false, login: Bool = false,
                    broken: Bool = false, failed: Bool = false, hasData: Bool = true,
                    confirmed: Bool = true, busy: Bool = false) -> DutySyncHealth {
            .init(syncing: busy, changes: changes, login: login, failed: failed, incomplete: broken,
                  hasData: hasData, hasToday: hasToday, confirmed: confirmed)
        }
        XCTAssertEqual(health(true), .current)
        XCTAssertEqual(health(), .notPublished)
        XCTAssertEqual(health(hasData: false), .empty)
        XCTAssertEqual(health(true, confirmed: false), .local)
        XCTAssertEqual(health(true, broken: true), .incomplete)
        XCTAssertEqual(health(true, broken: true, failed: true), .interrupted)
        XCTAssertEqual(health(true, changes: true), .changed)
        XCTAssertEqual(health(true, changes: true, login: true), .login)
        XCTAssertEqual(health(true, failed: true, busy: true), .syncing)
    }
}
