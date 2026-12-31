import XCTest
@testable import ShiftCore

final class DutyAgendaTests: XCTestCase {
    private let day = DayKey(year: 2026, month: 10, day: 9)
    private let cal = Calendar.dayMath
    private let matcher = ShiftMatcher(types: ShiftType.defaults)

    func testNextPublishedShiftSkipsLeaveAndGuesses() {
        let days = (0...7).map { day.adding(days: $0, calendar: cal) }
        let schedule = Dictionary(uniqueKeysWithValues: zip(days, ["遥测", "请假", "待定遥测", "遥测", "调休", "休息", "组A", "遥测"]))
        var published = Set(days)
        published.remove(days[3])
        XCTAssertEqual(DutyAgenda.nextWork(after: day, schedule: schedule, knownDays: published, matcher: matcher), days[6])
        XCTAssertNil(DutyAgenda.nextWork(after: days[6], schedule: schedule, knownDays: [], matcher: matcher))
    }

    func testAgendaUsesCurrentWindowOnlyAndRejectsFloatingClockFromOldBatch() {
        let now = day.date(calendar: cal, hour: 10)
        let rows: [PassPlanRow] = [
            .init(satellite: "D", start: "2026-10-09 11:00"),
            .init(satellite: "B", start: "10:10"),
            .init(satellite: "C", start: "2026-10-09 10:20"),
            .init(satellite: "A", start: "2026-10-09 09:55", end: "10:02"),
            .init(satellite: "E", start: "2026-10-09 09:25", end: "09:30")
        ]
        let end = now.addingTimeInterval(3600)
        func names(_ at: Date?) -> [String] {
            DutyAgenda.nextPasses(rows, batchDate: at, now: now, until: end, calendar: cal).map(\.satellite)
        }
        XCTAssertEqual(names(nil), ["A", "C"])
        XCTAssertEqual(names(now.addingTimeInterval(-86400)), ["A", "C"])
        XCTAssertEqual(names(now), ["A", "B"])
        XCTAssertTrue(DutyAgenda.nextPasses([rows[0]], batchDate: now, now: now, until: end, calendar: cal).isEmpty)
    }

    func testHandoffSnapshotBoundsAcrossMidnight() {
        let start = day.date(calendar: cal, hour: 8, minute: 30)
        let end = start.addingTimeInterval(86400)
        let window = DutyWorkbench.Window(day: day, label: "遥测", start: start, end: end)
        let rows = [-1, 0, 70000, 80000, 86400].map { offset in
            PassPlanBatchSnapshot(createdAt: start.addingTimeInterval(Double(offset)), label: String(offset), rows: [])
        }
        XCTAssertNil(DutyAgenda.latestSnapshot([rows[0], rows[4]], window: window, now: end))
        XCTAssertEqual(DutyAgenda.latestSnapshot(rows, window: window, now: start.addingTimeInterval(72000))?.label, "70000")
    }

    func testWeeklyFocusUsesAnalyticsForOverdueAndIdentifiesInconsistencies() {
        var work = WeeklyWork(id: 1, ownerID: "test", weekKey: "2026-W39", title: "检查", plannedDate: "2026-10-07")
        func matches(_ focus: WeeklyWorkFocus) -> Bool { focus.matches(work, todayISO: "2026-10-09") }
        XCTAssertTrue(matches(.overdue))
        XCTAssertTrue(matches(.pending))
        XCTAssertFalse(matches(.review))
        work.progress = 100
        XCTAssertTrue(matches(.review))
        work.status = .completed
        XCTAssertTrue(matches(.review))
        work.completedDate = "2026-10-09"
        XCTAssertFalse(matches(.review))
        XCTAssertFalse(matches(.pending))
        work.status = .stopped
        XCTAssertFalse(matches(.overdue))
        XCTAssertFalse(matches(.review))
    }
}

extension DutyAgendaTests {
    func testOnlyAmbiguousRulesConflict() {
        let existing = PassPlan.OperatorRule(name: "A", prefixes: ["北站"], exactStations: ["X—01"])
        var draft = PassPlan.OperatorRule(name: "B", prefixes: ["北站二"], exactStations: ["北站"])
        XCTAssertNil(PassPlan.conflictingStationAlias(for: draft, replacing: nil, in: [existing]))
        draft.prefixes = ["北 站"]
        XCTAssertEqual(PassPlan.conflictingStationAlias(for: draft, replacing: nil, in: [existing])?.exact, false)
        draft.exactStations = ["X-01"]
        XCTAssertEqual(PassPlan.conflictingStationAlias(for: draft, replacing: nil, in: [existing])?.exact, true)
        XCTAssertNil(PassPlan.conflictingStationAlias(for: draft, replacing: 0, in: [existing]))
    }
}

extension DutyAgendaTests {
    func testFirstActionRespectsOvernightAndUpcomingAssignments() {
        let start = day.date(calendar: cal, hour: 8)
        let window = DutyWorkbench.Window(day: day, label: "遥测", start: start, end: start.addingTimeInterval(86400))
        let now = window.end.addingTimeInterval(-1800)
        let pass = UpcomingPass(id: "1", satellite: "A", station: "B", orbit: "", start: now.addingTimeInterval(300), end: nil, info: "")
        let later = UpcomingPass(id: "2", satellite: "C", station: "D", orbit: "", start: now.addingTimeInterval(1200), end: nil, info: "")
        func focus(_ events: [UpcomingPass]) -> DutyAgenda.Focus {
            DutyAgenda.focus(now: now, active: window, passes: events, next: nil, work: nil, stale: false)
        }
        XCTAssertEqual(focus([later, pass]), .pass(pass))
        XCTAssertEqual(focus([later]), .handover(window))
        XCTAssertEqual(focus([]), .handover(window))
        let yesterday = day.adding(days: -1, calendar: cal)
        XCTAssertEqual(DutyAgenda.focus(now: start.addingTimeInterval(-3600), active: nil, passes: [], next: window, work: nil, stale: true), .verify)
        XCTAssertEqual(DutyAgenda.focus(now: start.addingTimeInterval(-3600), active: nil, passes: [], next: window, work: nil, stale: false), .upcoming(window))
        XCTAssertEqual(DutyAgenda.focus(now: yesterday.date(calendar: cal), active: nil, passes: [], next: window, work: yesterday, stale: false), .work(yesterday))
        XCTAssertEqual(DutyAgenda.countdown(to: window.end, now: now), "30 分钟")
        XCTAssertEqual(DutyAgenda.countdown(to: window.end, now: window.end), "已到时间")
    }

    func testConflictingRosterRequiresLeavePlusWork() {
        let rows = [("遥测", ["甲","乙"]), ("组A", ["甲"]), ("请假", ["乙","丙"]), ("待定", ["丙"])]
        XCTAssertEqual(DutyAgenda.conflicts(rows: rows, matcher: matcher), Set(["乙"]))
    }

    func testAnnualSummaryIgnoresMissingMonthsAndIncludesZero() {
        let missing = DutyPeriodTotals(id: 1, work: 100, telemetry: 1, covered: 0)
        let measured = DutyPeriodTotals(id: 2, work: 0, telemetry: 0, covered: 12)
        XCTAssertNil(DutyPeriodTotals.total([missing]))
        XCTAssertEqual(DutyPeriodTotals.total([missing, measured]), .init(id: 0, work: 0, telemetry: 0, covered: 12))
    }
}
