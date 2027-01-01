import XCTest
@testable import ShiftCore

final class DutyPassCoverageTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let cal = Calendar(identifier: .gregorian)

    func pass(_ index: Int, delta: TimeInterval) -> UpcomingPass {
        UpcomingPass(id: String(index), satellite: "S", station: "A", orbit: String(index),
                     start: now.addingTimeInterval(delta), end: nil, info: "")
    }

    func testEightRegisteredAndNinthDeferred() {
        let passes = (1...9).map { pass($0, delta: Double($0) * 900) }
        let slots = NotificationPlanner.upcomingSlots(passes: passes, leadMinutes: 5, now: now, calendar: cal)
        let receipts = slots.map { DutyPassCoverage.Request(id: $0.notification.id, fire: $0.fire,
                                                           title: $0.notification.title, body: $0.notification.body) }
        let report = DutyPassCoverage(passes, lead: 5, enabled: true, authorized: true, pending: receipts, now: now, calendar: cal)
        XCTAssertEqual(report.rows.map(\.status), Array(repeating: .registered, count: 8) + [.queued])
        XCTAssertEqual(report.unexpected, 0)
        let updated = DutyPassCoverage([pass(10, delta: 900)], lead: 5, enabled: true, authorized: true,
                                       pending: [receipts[0]], now: now, calendar: cal)
        XCTAssertEqual(updated.rows.first?.status, .unverified)
        XCTAssertEqual(updated.unexpected, 1)
    }

    func testPermissionAndMinuteRoundingBoundaries() {
        let passes = [pass(0, delta: 345), pass(1, delta: 360), pass(2, delta: 86401)]
        func report(_ enabled: Bool, _ allowed: Bool) -> [DutyPassCoverage.Status] {
            DutyPassCoverage(passes, lead: 5, enabled: enabled, authorized: allowed, pending: [],
                             now: now, calendar: cal).rows.map(\.status)
        }
        XCTAssertEqual(report(true, true), [.late, .unverified, .outside])
        XCTAssertEqual(report(true, false), [.denied, .denied, .denied])
        XCTAssertEqual(report(false, true), [.disabled, .disabled, .disabled])
    }

    func testAmbiguousMissingPassesDoNotGenerateCancellationOrders() {
        func row(_ time: String) -> PassPlanRow {
            PassPlanRow(orbit: "12", satelliteID: "S", satellite: "S", station: "地面站",
                        start: time, end: "16:00", info: "", status: "待执行")
        }
        let diff = PassPlanBatchDiff.compare(previous: [row("13:00"), row("13:40")],
                                             current: [row("14:00"), row("14:25")])
        XCTAssertTrue(diff.modified.isEmpty)
        XCTAssertEqual(diff.removed.count, 2)
        let rules = [PassPlan.OperatorRule(name: "地面", prefixes: ["地面站"])]
        let msg = diff.deltaMessage(forOperator: "地面", rules: rules)
        XCTAssertTrue(msg.contains("未匹配"))
        XCTAssertFalse(msg.contains("取消 2 圈"))
    }
}
