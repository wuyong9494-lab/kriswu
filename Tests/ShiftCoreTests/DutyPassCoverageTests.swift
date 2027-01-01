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

    func testImminentReservationSurvivesRescheduleAndConsumesOneSlot() throws {
        let passes = (1...9).map { pass($0, delta: Double($0) * 600) }
        let slot = try XCTUnwrap(NotificationPlanner.upcomingSlots(passes: passes, leadMinutes: 5,
                                                                   now: now, calendar: cal).first)
        let kept = DutyPassCoverage.Request(id: "pass-upcoming-4", fire: slot.fire,
                                            title: slot.notification.title, body: slot.notification.body)
        let check = slot.fire.addingTimeInterval(-10)
        let result = DutyPassCoverage(passes, lead: 5, enabled: true, authorized: true,
                                      pending: [kept], now: check, calendar: cal)
        XCTAssertTrue(result.removals.isEmpty)
        XCTAssertEqual(result.additions.count, 7)
        XCTAssertEqual(Set(result.additions.map(\.id) + [kept.id]).count, 8)
        XCTAssertEqual(result.rows.first?.status, .registered)
        XCTAssertEqual(result.rows.last?.status, .queued)
        // With no matching request there must be no last-second registration.
        let missing = DutyPassCoverage(passes, lead: 5, enabled: true, authorized: true,
                                       pending: [], now: check, calendar: cal)
        XCTAssertEqual(missing.rows.first?.status, .late)
        XCTAssertEqual(missing.additions.count, 8)
        XCTAssertFalse(missing.additions.contains { $0.body == kept.body })
    }

    func testImminentMatchRequiresFireAndPayloadAndEnabledActiveBatch() throws {
        let passes = [pass(1, delta: 600)]
        let slot = try XCTUnwrap(NotificationPlanner.upcomingSlots(passes: passes, leadMinutes: 5,
                                                                   now: now, calendar: cal).first)
        func request(_ id: Int, offset: Double = 0, title: String? = nil, body: String? = nil) -> DutyPassCoverage.Request {
            .init(id: "pass-upcoming-\(id)", fire: slot.fire.addingTimeInterval(offset),
                  title: title ?? slot.notification.title, body: body ?? slot.notification.body)
        }
        let good = request(1)
        let stale = [request(2, offset: 60), request(3, title: "another satellite"), request(4, body: "obsolete")]
        let unrelated = DutyPassCoverage.Request(id: "task-other", fire: slot.fire, title: good.title, body: good.body)
        let check = slot.fire.addingTimeInterval(-1)
        let result = DutyPassCoverage(passes, lead: 5, enabled: true, authorized: true,
                                      pending: stale + [good, unrelated], now: check, calendar: cal)
        XCTAssertEqual(result.removals, stale.map(\.id))
        XCTAssertTrue(result.additions.isEmpty)
        XCTAssertEqual(result.rows.first?.status, .registered)
        for (batch, enabled, authorized) in [(passes, false, true), (passes, true, false), ([], true, true)] {
            let clear = DutyPassCoverage(batch, lead: 5, enabled: enabled, authorized: authorized,
                                         pending: [good, unrelated], now: check, calendar: cal)
            XCTAssertEqual(clear.removals, [good.id])
            XCTAssertTrue(clear.additions.isEmpty)
        }
    }

    func testSameFutureRequestsNeedNoRewriteAndMayMoveBetweenSlots() {
        let passes = (1...8).map { pass($0, delta: Double($0) * 600) }
        let slots = NotificationPlanner.upcomingSlots(passes: passes, leadMinutes: 5, now: now, calendar: cal)
        let pending = slots.enumerated().map { index, slot in
            DutyPassCoverage.Request(id: "pass-upcoming-\(7 - index)", fire: slot.fire,
                                     title: slot.notification.title, body: slot.notification.body)
        }
        let result = DutyPassCoverage(passes, lead: 5, enabled: true, authorized: true,
                                      pending: pending, now: now, calendar: cal)
        XCTAssertTrue(result.removals.isEmpty)
        XCTAssertTrue(result.additions.isEmpty)
        XCTAssertTrue(result.rows.allSatisfy { $0.status == .registered })
        let changed = DutyPassCoverage(Array(passes.dropFirst()) + [pass(9, delta: 5400)],
                                       lead: 5, enabled: true, authorized: true,
                                       pending: pending, now: now, calendar: cal)
        XCTAssertEqual(changed.removals, ["pass-upcoming-7"])
        XCTAssertEqual(changed.additions.map(\.id), changed.removals)
        XCTAssertNotEqual(changed.additions.first?.body, pending.first?.body)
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
