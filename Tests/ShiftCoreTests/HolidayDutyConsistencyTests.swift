import XCTest
@testable import ShiftCore

final class HolidayDutyConsistencyTests: XCTestCase {
    private let matcher = ShiftMatcher(types: ShiftType.defaults)

    private func day(_ d: Int) -> DayKey { DayKey(year: 2026, month: 10, day: d) }

    @discardableResult
    private func check(_ roster: Roster, dates: Set<DayKey>) -> [HolidayDuty] {
        let stats = HolidayDutyStats.count(roster: roster, days: dates, matcher: matcher)
        let report = WorkloadCounter.count(roster: roster, days: dates.sorted(), matcher: matcher, calendar: .dayMath)
        XCTAssertEqual(Set(stats.map(\.name)), Set(report.filter { $0.holidayWorkedDays > 0 }.map(\.name)))
        for row in stats {
            let person = report.first { $0.name == row.name }
            XCTAssertEqual(row.dutyDays, person?.holidayDutyDays)
            XCTAssertEqual(row.workDays, person?.holidayWorkedDays)
            let classified = WorkloadCounter.explainedByMonth(name: row.name, history: roster[row.name] ?? [:],
                                                              days: dates.sorted(), matcher: matcher, calendar: .dayMath)
            XCTAssertEqual(row.dutyDates, dates.filter { ChinaHolidays.isHoliday($0) && classified[$0]?.kind == .duty }.sorted())
        }
        return stats
    }

    func testProfilesOverridesAndCompositePosts() {
        let profiles = WorkloadCounter.profiles, overrides = WorkloadCounter.overrides
        defer { WorkloadCounter.profiles = profiles; WorkloadCounter.overrides = overrides }
        WorkloadCounter.profiles = [
            "模拟甲": PersonProfile(name: "模拟甲", spans: [.init(from: nil, role: .daily), .init(from: day(4), role: .leader)],
                                   joined: day(2), left: day(5)),
            "模拟乙": PersonProfile(name: "模拟乙", spans: [], left: day(1))
        ]
        WorkloadCounter.overrides = ["模拟丙": [day(1): WorkloadCounter.excluded, day(2): WorkloadCounter.Kind.duty.rawValue,
                                            day(4): WorkloadCounter.Kind.regular.rawValue]]
        let roster: Roster = [
            "模拟甲": [day(1): "遥测", day(2): "组A+遥测", day(3): "值班交接前", day(4): "遥测", day(6): "遥测"],
            "模拟乙": [day(3): "遥测"],
            "模拟丙": [day(1): "遥测", day(2): "出差", day(3): "休息", day(4): "遥测", day(5): "出差"]
        ]
        let result = check(roster, dates: Set((1...10).map(day)))
        XCTAssertEqual(result.map(\.name), ["模拟丙", "模拟甲"])
        XCTAssertEqual(result.map(\.workDays), [3, 2])
        XCTAssertEqual(result.map(\.dutyDates), [[day(2)], [day(2)]])
    }

    func testCrossYearCarryAndCustomCalendarIncludingPastRules() {
        let off = ChinaHolidays.customOff, work = ChinaHolidays.customWork
        let rules = WorkloadCounter.rules, versions = WorkloadCounter.ruleHistory
        defer {
            ChinaHolidays.customOff = off
            ChinaHolidays.customWork = work
            WorkloadCounter.rules = rules
            WorkloadCounter.ruleHistory = versions
        }
        let prior = DayKey(year: 2025, month: 12, day: 31)
        let next = DayKey(year: 2026, month: 1, day: 1)
        ChinaHolidays.customOff = [prior.description, next.description, day(12).description]
        ChinaHolidays.customWork = [day(1).description]
        var old = WorkloadRules()
        old.holidayDutyRestCounts = true
        WorkloadCounter.rules = WorkloadRules()
        WorkloadCounter.ruleHistory = [RuleVersion(until: day(2), rules: old)]
        let roster: Roster = [
            "模拟一": [prior: "遥测", next: "休息", day(1): "遥测", day(12): "遥测"],
            "模拟二": [day(2): "遥测", day(3): "值班交接前"]
        ]
        let result = check(roster, dates: [next, day(1), day(3), day(12)])
        XCTAssertEqual(result.map(\.dutyDates), [[day(12)], []])
        XCTAssertEqual(result.map(\.workDays), [1, 1])
    }

    func testCompleteTiesUseChineseNamesAndNonHolidaysAreEmpty() {
        let roster: Roster = ["张": [day(1): "遥测"], "王": [day(1): "遥测"], "李": [day(1): "遥测"]]
        XCTAssertEqual(check(roster, dates: [day(1)]).map(\.name), ["李", "王", "张"])
        XCTAssertTrue(check(roster, dates: [day(9)]).isEmpty)
        XCTAssertTrue(check(roster, dates: []).isEmpty)
    }
}
