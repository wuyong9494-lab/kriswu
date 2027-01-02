import XCTest
@testable import ShiftCore

final class DutyShiftAuditTests: XCTestCase {
    private let cal = Calendar.dayMath
    private let day = DayKey(year: 2026, month: 12, day: 31)
    private let matcher = ShiftMatcher(types: ShiftType.defaults)
    private var now: Date { day.date(calendar: cal, hour: 6) }
    private var tomorrow: DayKey { day.adding(days: 1, calendar: cal) }

    private var plan: [PlannedNotification] {
        var planner = NotificationPlanner(morning: ClockTime(hour: 8, minute: 0),
                                          evening: ClockTime(hour: 19, minute: 0),
                                          notifyWhenEmpty: false, matcher: matcher, calendar: cal)
        planner.dutyLeadMinutes = 600
        return planner.plan(schedule: [day: "休息", tomorrow: "遥测"], now: now)
    }

    private func registration(_ item: PlannedNotification) -> DutyShiftAudit.Registered {
        .init(id: item.id, fire: item.day.date(calendar: cal, hour: item.time.hour, minute: item.time.minute),
              title: item.title, body: item.body, route: "day:\(DutyShiftAudit.about(item, calendar: cal))")
    }

    func testConfirmedQueueIsIdempotentAndUsesShiftDateForNightBeforeAndLead() {
        let notices = plan
        let receipts = notices.map(registration)
        let audit = DutyShiftAudit(plan: notices, registered: receipts.reversed(), now: now, calendar: cal)
        XCTAssertEqual(audit, DutyShiftAudit(plan: notices, registered: receipts, now: now, calendar: cal))
        XCTAssertEqual(audit.rows.count, 4)
        XCTAssertEqual(audit.rows.filter { $0.day == tomorrow }.count, 3)
        XCTAssertEqual(audit.rows.first { $0.kind == "接班前" }?.expected, day.date(calendar: cal, hour: 22, minute: 30))
        XCTAssertTrue(audit.rows.allSatisfy { $0.status == .registered })
        XCTAssertTrue(audit.removeIDs.isEmpty)
        XCTAssertTrue(audit.writeIDs.isEmpty)
    }

    func testWrongContentsTimeMissingRouteAreReplacedWithoutRemovingIDs() {
        let notices = plan
        var receipts = notices.map(registration)
        receipts[0].route = "day:2026-12-01"
        receipts[1].body += "old shift"
        receipts[2].fire = now.addingTimeInterval(1)
        receipts.removeLast()
        let audit = DutyShiftAudit(plan: notices, registered: receipts, now: now, calendar: cal)
        XCTAssertEqual(audit.writeIDs, Set(notices.map(\.id)))
        XCTAssertTrue(audit.removeIDs.isEmpty)
        XCTAssertEqual(audit.rows.filter { $0.status == .outdated }.count, 2)
        XCTAssertEqual(audit.rows.filter { $0.status == .rescheduled }.count, 1)
        XCTAssertEqual(audit.rows.filter { $0.status == .missing }.count, 1)
    }

    func testStrictIDsStaleAliasesAndDuplicateRegistrations() throws {
        let notices = plan
        let item = try XCTUnwrap(notices.first { $0.id == "shift-morning-2027-01-01" })
        var duplicate = registration(item)
        duplicate.id = "shift-morning-2027-1-1"
        var expired = registration(item)
        expired.id = "shift-evening-2026-12-30"
        expired.fire = nil
        let foreign = ["shift-tasks", "shift-weekly-2026-12-31", "shift-morning-2026-13-01",
                       "shift-morning-2026-12-31-snooze", "pass-upcoming-0", "task-deadline-2026-12-31",
                       "duty-snooze-" + item.id].map { id in
            DutyShiftAudit.Registered(id: id, fire: now, title: "", body: "", route: "")
        }
        let receipts = notices.map(registration) + [duplicate, expired, registration(item)] + foreign
        let audit = DutyShiftAudit(plan: notices, registered: receipts, now: now, calendar: cal)
        XCTAssertEqual(audit.writeIDs, [item.id])
        XCTAssertEqual(audit.removeIDs, [expired.id, duplicate.id])
        XCTAssertEqual(audit.rows.filter { $0.status == .duplicate }.count, 2)
        XCTAssertEqual(audit.rows.filter { $0.status == .stale }.count, 1)
    }

    func testWindowIsHalfOpenByFireTimeAndDoesNotRemoveLaterPlans() {
        var planner = NotificationPlanner(morning: ClockTime(hour: 8, minute: 0), evening: nil,
                                          notifyWhenEmpty: false, matcher: matcher, calendar: cal)
        planner.dutyLeadMinutes = 600
        let endDay = day.adding(days: 7, calendar: cal)
        let later = day.adding(days: 8, calendar: cal)
        let future = planner.plan(schedule: [endDay: "遥测", later: "组A"], now: now)
        var stray = DutyShiftAudit.Registered(id: "shift-week-\(endDay)", fire: endDay.date(calendar: cal), title: "", body: "", route: "")
        let receipts = future.filter { $0.day >= endDay }.map(registration) + [stray]
        let audit = DutyShiftAudit(plan: future, registered: receipts, now: now, calendar: cal)
        XCTAssertEqual(audit.writeIDs, ["shift-lead-\(endDay)"])
        XCTAssertEqual(audit.rows.count, 1)
        XCTAssertTrue(audit.removeIDs.isEmpty)
        stray.fire = endDay.date(calendar: cal).addingTimeInterval(-1)
        let obsolete = DutyShiftAudit(plan: [], registered: [stray], now: now, calendar: cal)
        XCTAssertEqual(obsolete.removeIDs, [stray.id])
    }

    func testShiftCrossesYearEvenAtMidnightAndNeverCreatesASecondShift() throws {
        for hour in [0, 8, 23] {
            let handover = ClockTime(hour: hour, minute: 0)
            let schedule = [day: "遥测", tomorrow: "值班交接前"]
            let first = DutyShiftContinuity.touching(day, schedule: schedule, matcher: matcher, handover: handover, calendar: cal)
            let next = DutyShiftContinuity.touching(tomorrow, schedule: schedule, matcher: matcher, handover: handover, calendar: cal)
            XCTAssertEqual(first, next)
            let span = try XCTUnwrap(next.first)
            XCTAssertEqual(span.day, day)
            XCTAssertEqual(span.end, tomorrow.date(calendar: cal, hour: hour))
            XCTAssertFalse(span.contains(span.end))
        }
    }

    func testUnpublishedRestMakeupAndMissingEvidenceNeverProduceSyntheticShifts() {
        let weekend = DayKey(year: 2026, month: 2, day: 14)
        for shifts: [DayKey: String] in [[:], [weekend: "组A"], [weekend: "调休"], [weekend: "待定遥测"]] {
            XCTAssertTrue(DutyShiftContinuity.touching(weekend, schedule: shifts, matcher: matcher,
                                                        handover: .init(hour: 8, minute: 30), calendar: cal).isEmpty)
        }
    }

    func testPartialScheduleRequiresReviewEvenForShortOrHistoricRanges() {
        let first = ScheduleChange(day: day, old: "遥测", new: nil)
        let hole = ScheduleChange(day: tomorrow, old: "组A", new: nil)
        let adjustment = ScheduleChange(day: tomorrow, old: "组A", new: "调休")
        XCTAssertTrue(DutyShiftContinuity.needsDeletionReview([hole, first], calendar: cal))
        XCTAssertFalse(DutyShiftContinuity.needsDeletionReview([adjustment, first], calendar: cal))
        XCTAssertFalse(DutyShiftContinuity.needsDeletionReview([first, first], calendar: cal))
    }
}
