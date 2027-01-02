import XCTest
@testable import ShiftCore

final class DutyMonthAuditTests: XCTestCase {
    private let who = "版本核对样本"
    private let matcher = ShiftMatcher(types: ShiftType.defaults)
    private func day(_ n: Int, month: Int = 10) -> DayKey { DayKey(year: 2026, month: month, day: n) }
    private func report(_ input: [DayKey: String], _ days: [DayKey], month: Int = 10) throws -> DutyReport {
        let end = day(20, month: month)
        return try DutyReport.build(period: .month, anchor: end, today: end, published: Set(days),
            roster: [who: input], matcher: matcher, forced: nil, calendar: .dayMath)
    }

    func testSameMonthEvidenceCanRoundTripAndExplainNetDeltaWithoutOverwriting() throws {
        let a = try XCTUnwrap(report([day(1): "遥测", day(9): "组A"], [day(1), day(9)]).monthly)
        let bytes = try PropertyListEncoder().encode(a)
        let copy = try PropertyListDecoder().decode(DutyMonthVersion.self, from: bytes)
        XCTAssertTrue(copy.matches(a))
        XCTAssertEqual(copy.work, 2)
        XCTAssertEqual(copy.people[who]?[day(1)]?.holiday, true)
        XCTAssertEqual(copy.rules.count, 2)
        let b = try XCTUnwrap(report([day(1): "休息", day(9): "组A", day(10): "遥测"], [day(1), day(9), day(10)]).monthly)
        XCTAssertFalse(copy.matches(b))
        let changes = try XCTUnwrap(b.differences(from: copy))
        XCTAssertEqual(changes.map(\.day), [day(1),day(10)])
        XCTAssertEqual(changes.map(\.delta), [-1,1])
        XCTAssertEqual(changes.first?.factors, ["班表"])
        XCTAssertTrue(changes.last?.factors.contains("无法归因") == true)
        XCTAssertEqual(changes.map(\.delta).reduce(0,+), b.work - a.work)
        XCTAssertEqual(copy.people[who]?[day(1)]?.raw, "遥测")
        let nextDay = day(1, month: 11)
        let other = try XCTUnwrap(report([nextDay: "遥测"], [nextDay], month: 11).monthly)
        XCTAssertNil(other.differences(from: copy))
        XCTAssertNil(try report([:], []).monthly)
    }

    func testRolesRulesHolidaysAndCorrectionsAreDistinctEvidence() throws {
        let previous = WorkloadCounter.overrides
        let profiles = WorkloadCounter.profiles
        let rules = WorkloadCounter.rules
        let history = WorkloadCounter.ruleHistory
        let calendar = ChinaHolidays.customOff
        defer {
            WorkloadCounter.overrides = previous
            WorkloadCounter.profiles = profiles
            WorkloadCounter.rules = rules
            WorkloadCounter.ruleHistory = history
            ChinaHolidays.customOff = calendar
        }
        let key = day(12)
        WorkloadCounter.ruleHistory = []
        ChinaHolidays.customOff = []
        let original = try XCTUnwrap(report([key: "遥测"], [key]).monthly)
        WorkloadCounter.profiles = [who: PersonProfile(name: who, spans: [.init(from: nil, role: .group)])]
        WorkloadCounter.overrides = [who: [key: WorkloadCounter.Kind.off.rawValue]]
        WorkloadCounter.rules.blankWorkdayIsWork.toggle()
        ChinaHolidays.customOff = [key.description]
        let changed = try XCTUnwrap(report([key: "遥测"], [key]).monthly)
        let diff = try XCTUnwrap(changed.differences(from: original)?.first)
        XCTAssertEqual(Set(diff.factors), ["人员档案", "统计规则", "节假日历", "手动纠正"])
        XCTAssertEqual(diff.delta, -1)
    }

    func testMetricDrilldownReconcilesAllContributingDatesAndDoesNotDoubleCountMultiplePosts() throws {
        let days = (1...16).map { day($0) }
        let raw = [day(1): "遥测+组A", day(3): "休息", day(5): "出差",
                   day(7): "遥测", day(9): "遥测", day(16): "组B"]
        let result = try report(raw, days)
        let member = try XCTUnwrap(result.members[who])
        for metric in DutyWorkloadMetric.allCases where ![.rest, .name].contains(metric) {
            let matching = result.days.filter {
                metric.includes(member.calendar[$0]?.kind, holiday: ChinaHolidays.isHoliday($0),
                                raw: raw[$0], matcher: matcher)
            }
            XCTAssertEqual(matching.count, metric.value(member.summary, rest: [:]), metric.rawValue)
        }
        XCTAssertEqual(member.summary.holidayDutyDays, 2)
        XCTAssertTrue(DutyWorkloadMetric.work.includes(.duty, holiday: true, raw: raw[day(1)], matcher: matcher, post: "组A"))
        XCTAssertFalse(DutyWorkloadMetric.work.includes(nil, holiday: true, raw: raw[day(1)], matcher: matcher, post: "组A"))
    }
}
