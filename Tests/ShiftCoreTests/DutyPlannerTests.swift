import XCTest
@testable import ShiftCore

final class DutyPlannerTests: XCTestCase {
    private let day = DayKey(year: 2026, month: 12, day: 31)
    private let cal = Calendar.dayMath
    private let handover = ClockTime(hour: 8, minute: 30)
    private let matcher = ShiftMatcher(types: ShiftType.defaults)
    private var now: Date { day.date(calendar: cal, hour: 23, minute: 55) }
    private var tomorrow: DayKey { day.adding(days: 1, calendar: cal) }

    func testCrossMidnightAndYearCarryOverWithHalfOpenBounds() throws {
        let rows: [PassPlanRow] = [
            .init(satellite: "A", start: "12-31 23:50:10", end: "00:05"),
            .init(satellite: "B", start: "01-01 00:05", end: "01-01 00:10"),
            .init(satellite: "C", start: "2027/01/01T00:10", end: "00:20"),
            .init(satellite: "D", start: "23:15", end: "23:55")
        ]
        let batch = DutyPlanner.passes(rows: rows, batchDate: now, now: now)
        XCTAssertEqual(batch.events.map(\.satellite), ["D", "A", "B", "C"])
        XCTAssertEqual(batch.between(now, tomorrow.date(calendar: cal, minute: 10)).map(\.satellite), ["A", "B"])
        XCTAssertEqual(batch.events[1].end, batch.events[2].start)
        XCTAssertTrue(batch.between(now, now).isEmpty)
    }

    func testNoInferredTimesForOldUnknownFutureOrInvalidRows() {
        let rows: [PassPlanRow] = [
            .init(start: "23:59"),
            .init(start: "2026-02-29 07:00"),
            .init(start: "01-01 24:01"),
            .init(start: "01-01 00:00", status: "已取消"),
            .init(start: "01-01 00:00", status: "test"),
            .init(start: "01-01 00:00", testStatusDetected: true),
            .init(start: "2027-01-01 00:00", end: "2026-12-31 23:59")
        ]
        for anchor in [nil, now.addingTimeInterval(60)] as [Date?] {
            let result = DutyPlanner.passes(rows: rows, batchDate: anchor, now: now)
            XCTAssertEqual(result.events.count, 1)
            XCTAssertEqual(result.missingStart, 3)
            XCTAssertNil(result.events.first?.end)
        }
        let old = DutyPlanner.passes(rows: rows, batchDate: now.addingTimeInterval(-86400), now: now)
        XCTAssertEqual(old.between(now, now.addingTimeInterval(3600)).count, 1)
    }

    func testNestedOverlapsFlagBothResourcesButNotBoundariesOrUnknowns() {
        let rows: [PassPlanRow] = [
            .init(satelliteID: "001", station: "站-1", start: "23:56", end: "00:20"),
            .init(satelliteID: "002", station: "站－１", start: "23:57", end: "23:58"),
            .init(satelliteID: "001", station: "站 - 1", start: "23:58", end: "23:59"),
            .init(satelliteID: "002", station: "站-1", start: "01-01 00:20", end: "00:22"),
            .init(start: "01-01 00:20", end: "00:21"),
            .init(start: "01-01 00:20", end: "00:21"),
            .init(station: "站-1", start: "01-01 00:21")
        ]
        let list = DutyPlanner.passes(rows: rows, batchDate: now, now: now).events
        XCTAssertEqual(list.map(\.overlaps), [["同星", "同站"], ["同站"], ["同站", "同星"], [], [], [], []])
    }

    private func sample(_ date: DayKey, published: Bool = true) -> DutyPlanner.Shift? {
        DutyPlanner.shift(day: date, rows: [("遥测", ["甲"]), ("休息", ["甲"])],
                          published: published, personal: "遥测", done: 2, todo: ["核对计划"],
                          matcher: matcher, handover: handover)
    }

    func testUnpublishedNotGapAndConflictingLeaveFlagged() throws {
        let unknown = try XCTUnwrap(sample(day, published: false))
        XCTAssertFalse(unknown.gap)
        XCTAssertTrue(unknown.operators.isEmpty)
        XCTAssertTrue(unknown.contradictions.isEmpty)
        let active = try XCTUnwrap(sample(day))
        XCTAssertEqual(active.contradictions, ["甲"])
        XCTAssertEqual(active.end, tomorrow.date(calendar: cal, hour: 8, minute: 30))
        let noTelemetry = DutyPlanner.shift(day: day, rows: [("组A", ["甲"])], published: true,
                                            personal: nil, matcher: matcher, handover: handover)
        XCTAssertEqual(noTelemetry?.gap, true)
    }

    func testSimulationNoCandidateAndTwoWaySwapPreservesInput() {
        let roster: Roster = ["甲": [day: "组A+组B", tomorrow: "休息"], "乙": [day: "休息", tomorrow: "组C"], "丙": [day: "组A"]]
        let candidate = SwapCandidate(name: "乙", thatDay: "休息", owesMe: 0, pastSwaps: 0, recentWork: 7,
                                      consecutiveStreak: 6, returnDays: [tomorrow], reasons: [])
        func trial(_ substitute: String?, _ target: DayKey?) -> DutyPlanner.Trial {
            DutyPlanner.trial(day: day, me: "甲", substitute: substitute, eligible: [candidate], returnDay: target,
                              mine: roster["甲"] ?? [:], roster: roster, published: [day, tomorrow], matcher: matcher, today: day)
        }
        XCTAssertEqual(trial(nil, nil).changes.map(\.after), [1, 0])
        XCTAssertEqual(trial("丙", nil).changes.map(\.after), [1, 0])
        let result = trial("乙", tomorrow)
        XCTAssertEqual(result.changes.map(\.after), [2, 1, 1])
        XCTAssertEqual(result.changes.map(\.to), ["乙", "乙", "甲"])
        XCTAssertTrue(result.warnings.contains { $0.contains("6 天") })
        XCTAssertEqual(roster["甲"]?[day], "组A+组B")
        XCTAssertEqual(trial("乙", day).changes.count, 2)
    }

    func testOvernightAnswerAndDraftNeverClaimAttendanceOrInventPasses() throws {
        let active = try XCTUnwrap(sample(day))
        let batch = DutyPlanner.passes(rows: [.init(satellite: "A", start: "01-01 00:30", end: "00:40"),
                                             .init(satellite: "B", start: "01-01 08:30")], batchDate: now, now: now)
        let draft = DutyPlanner.draft(shift: active, next: nil, passes: batch, now: now)
        XCTAssertTrue(draft.contains("核对计划"))
        XCTAssertTrue(draft.contains("A ·"))
        XCTAssertFalse(draft.contains("B ·"))
        XCTAssertTrue(draft.contains("待核对"))
        func answer(_ text: String, personal: Bool = true) -> String? {
            DutyPlanner.localAnswer(text, now: tomorrow.date(calendar: cal, minute: 5), date: tomorrow, passes: batch,
                                    calendar: cal, handover: handover, personal: personal, shift: { self.sample($0) })
        }
        XCTAssertTrue(answer("本班还有什么任务？")?.contains(day.description) == true)
        XCTAssertTrue(answer("下一班谁值班？")?.contains(tomorrow.description) == true)
        XCTAssertFalse(answer("今天的任务", personal: false)?.contains("核对计划") == true)
        XCTAssertTrue(answer("今天的数传计划")?.contains("A ·") == true)
        XCTAssertNil(answer("今天谁实际到岗值班？"))
        XCTAssertNil(answer("今天天气如何？"))
    }

    func testMatchUnnamedIDOnlyWhenSatelliteNameIsUnambiguous() {
        var rows = [
            PassPlanRow(satelliteID: "01", satellite: "甲", start: "23:56", end: "23:59"),
            PassPlanRow(satellite: "甲", start: "23:56", end: "23:58")
        ]
        let matched = DutyPlanner.passes(rows: rows, batchDate: now, now: now)
        XCTAssertEqual(matched.events.map(\.overlaps), [["同星"], ["同星"]])
        rows.append(PassPlanRow(satelliteID: "02", satellite: "甲", start: "23:56", end: "23:58"))
        let ambiguous = DutyPlanner.passes(rows: rows, batchDate: now, now: now)
        XCTAssertTrue(ambiguous.events.allSatisfy { $0.overlaps.isEmpty })
    }

    func testRejectedDateAndStaleCandidateNeverProduceSuccess() {
        let answer = DutyPlanner.localAnswer("2026年2月30日谁值班？", now: now, date: day,
                                             passes: DutyPlanner.passes(rows: [], batchDate: nil, now: now),
                                             calendar: cal, handover: handover, personal: true,
                                             shift: { _ in XCTFail("不应读取错误日期"); return nil })
        XCTAssertTrue(answer?.contains("未能确认日期") == true)
        let roster: Roster = ["甲": [day: "组A"], "乙": [day: "请假", tomorrow: "组B"]]
        let stale = SwapCandidate(name: "乙", thatDay: "休息", owesMe: 0, pastSwaps: 0, recentWork: 2,
                                  returnDays: [tomorrow], reasons: [])
        let trial = DutyPlanner.trial(day: day, me: "甲", substitute: "乙", eligible: [stale], returnDay: tomorrow,
                                      mine: roster["甲"] ?? [:], roster: roster, published: [day, tomorrow], matcher: matcher, today: day)
        XCTAssertEqual(trial.changes.map(\.after), [0])
        XCTAssertTrue(trial.warnings.contains { $0.contains("还班日期不可用") })
    }
}
