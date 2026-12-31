import XCTest
@testable import ShiftCore

final class DutyReportTests: XCTestCase {
    private func day(_ n: Int, month: Int = 10, year: Int = 2026) -> DayKey {
        DayKey(year: year, month: month, day: n)
    }

    private func report(_ roster: Roster, _ days: [DayKey], today: DayKey? = nil,
                        period: DutyReportPeriod = .month, forced: Set<String>? = nil) throws -> DutyReport {
        let last = today ?? day(15)
        return try DutyReport.build(period: period, anchor: last, today: last, published: Set(days), roster: roster,
                                    matcher: ShiftMatcher(types: ShiftType.defaults), forced: forced, calendar: .dayMath)
    }

    func testPeriodClippingAndLeapYears() {
        let first = day(1, month: 1)
        let week = DutyReportPeriod.week
        XCTAssertEqual(week.start(first), day(29, month: 12, year: 2025))
        XCTAssertEqual(week.offset(first, 1), day(5, month: 1))
        XCTAssertEqual(week.days(first, through: first).count, 4)
        XCTAssertEqual(DutyReportPeriod.month.days(day(2, month: 2, year: 2024), through: first).count, 29)
        XCTAssertEqual(DutyReportPeriod.year.days(day(1, year: 2024), through: first).count, 366)
        XCTAssertEqual(DutyReportPeriod.month.offset(first, -1), day(1, month: 12, year: 2025))
        XCTAssertEqual(DutyReportPeriod.year.offset(first, 1), day(1, month: 1, year: 2027))
        XCTAssertTrue(week.days(day(15), through: first).isEmpty)
    }

    func testNoPublishedRosterIsNotZero() throws {
        let roster = ["样例": [day(10): "遥测"]]
        let result = try report(roster, [day(16)])
        XCTAssertTrue(result.people.isEmpty)
        XCTAssertTrue(result.members.isEmpty)
        XCTAssertTrue(result.days.isEmpty)
        let empty = try report([:], [day(10)])
        XCTAssertTrue(empty.members.isEmpty)
    }

    func testPublishedGapsAndFutureExcludedFromDailyMonthlyAndWeeklyEvidence() throws {
        let roster = ["样例": [day(1): "遥测", day(2): "休息", day(3): "遥测", day(9): "遥测", day(10): "遥测"]]
        let days = [day(1), day(2), day(9), day(10)]
        let result = try report(roster, days, today: day(9))
        let member = try XCTUnwrap(result.members["样例"])
        XCTAssertEqual(member.dates, [day(1), day(2), day(9)])
        XCTAssertEqual(member.summary.dutyDays, 2)
        XCTAssertEqual(member.summary.holidayDutyDays, 1)
        XCTAssertEqual(member.summary.holidayWorkedDays, 2)
        XCTAssertEqual(member.longest, 2)
        XCTAssertEqual(member.individuallyAssigned, 3)
        XCTAssertNil(member.calendar[day(3)])
        XCTAssertEqual(member.calendar[day(1)]?.raw, "遥测")
        let month = try XCTUnwrap(result.months(for: member).first)
        XCTAssertEqual(month.expected, 9)
        XCTAssertEqual(month.work, member.summary.workDays)
        XCTAssertEqual(month.present, member.summary.presentDays)
        XCTAssertEqual(month.holidayDuty, 1)
        let week = try report(roster, days, today: day(9), period: .week)
        XCTAssertEqual(week.days, [day(9)])
        XCTAssertEqual(week.previous.expected.count, 5)
        XCTAssertEqual(week.previous.people["样例"]?.dutyDays, 1)
    }

    func testComparablePeopleMustShareEveryDayRolePostAndEligibility() throws {
        let oldProfiles = WorkloadCounter.profiles
        let oldOverrides = WorkloadCounter.overrides
        defer { WorkloadCounter.profiles = oldProfiles; WorkloadCounter.overrides = oldOverrides }
        let names = ["本人", "同岗", "异岗", "调岗", "调度", "离岗", "到岗", "领导", "限制", "排除"]
        var profiles: [String: PersonProfile] = [:]
        var roster: Roster = [:]
        for name in names {
            var spans = [RoleSpan(from: nil, role: .group)]
            if name == "调岗" { spans.append(.init(from: day(9), role: .daily)) }
            if name == "调度" { spans = [.init(from: nil, role: .dispatch)] }
            if name == "领导" { spans = [.init(from: nil, role: .leader)] }
            profiles[name] = PersonProfile(name: name, spans: spans, joined: name == "到岗" ? day(9) : nil, left: name == "离岗" ? day(8) : nil)
            roster[name] = [day(8): name == "异岗" ? "组B" : "组A", day(9): name == "本人" ? "遥测" : "休息"]
        }
        WorkloadCounter.profiles = profiles
        WorkloadCounter.overrides = ["排除": [day(8): WorkloadCounter.excluded]]
        let result = try report(roster, [day(8), day(9)], forced: ["限制"])
        let member = try XCTUnwrap(result.members["本人"])
        XCTAssertNil(result.members["领导"])
        XCTAssertEqual(result.members["离岗"]?.dates, [day(8)])
        XCTAssertEqual(result.members["到岗"]?.dates, [day(9)])
        XCTAssertEqual(result.members["排除"]?.dates, [day(9)])
        XCTAssertEqual(result.members["调岗"]?.calendar[day(9)]?.role, .daily)
        let all = try XCTUnwrap(result.comparison(for: member, post: nil, metric: .work))
        XCTAssertEqual(Set(all.names), ["同岗", "异岗"])
        XCTAssertEqual(all.average, 1.0)
        XCTAssertEqual(all.difference, 1.0)
        XCTAssertEqual(all.factors, ["遥测 +1.0"])
        let same = try XCTUnwrap(result.comparison(for: member, post: "组A", metric: .duty))
        XCTAssertEqual(same.names, ["同岗"])
        XCTAssertNil(result.comparison(for: member, post: "组B", metric: .work))
        XCTAssertNil(result.comparison(for: member, post: nil, metric: .rest))
    }

    func testPriorPeriodClipsAndNoPriorSample() throws {
        let old = day(9, month: 9)
        let late = day(18, month: 9)
        let result = try report(["样例": [old: "遥测", late: "遥测", day(1): "组A"]], [old, late, day(1)])
        let previous = try XCTUnwrap(result.previous.people["样例"])
        XCTAssertEqual(result.previous.expected.last, day(15, month: 9))
        XCTAssertEqual(result.previous.covered(previous), 1)
        XCTAssertEqual(previous.dutyDays, 1)
        let other = try report(["样例": [day(1): "组A"]], [day(1)])
        XCTAssertTrue(other.previous.people.isEmpty)
        XCTAssertFalse(other.draft(for: try XCTUnwrap(other.members["样例"])).text.contains("上期"))
    }

    func testUnknownHolidayCalendarDoesNotAssertZero() throws {
        let d = day(1, year: 2099)
        let result = try report(["样例": [d: "遥测"], "他人": [d: "遥测"]], [d], today: d)
        let member = try XCTUnwrap(result.members["样例"])
        XCTAssertTrue(result.unknownHolidays)
        XCTAssertNil(result.comparison(for: member, post: nil, metric: .holidayDuty))
        let draft = result.draft(for: member)
        XCTAssertFalse(draft.holidayKnown)
        XCTAssertFalse(draft.text.contains("节假日 0"))
        XCTAssertTrue(draft.text.contains("缺少节假日日历"))
    }

    func testDraftUsesOnlyPersonalCountsAndCoveredDates() throws {
        let d = day(9), outside = day(10)
        let result = try report(["本人": [d: "遥测"], "其他同事": [d: "组B"]], [d])
        let member = try XCTUnwrap(result.members["本人"])
        let empty = result.draft(for: member)
        XCTAssertFalse(empty.text.contains("留痕"))
        XCTAssertFalse(empty.text.contains("归档"))
        let record = TaskDayRecord(done: ["内部事项"], todo: ["另一事项"])
        let draft = result.draft(for: member, records: [d.description: record, outside.description: record], logDates: [d, d, outside])
        XCTAssertTrue(draft.text.contains("归档时已勾选 1 / 2 项"))
        XCTAssertTrue(draft.text.contains("留痕共 2 条，覆盖 1 天"))
        XCTAssertFalse(draft.text.contains("事项"))
        XCTAssertFalse(draft.text.contains("其他同事"))
        XCTAssertFalse(draft.text.contains("组B"))
    }

    func testYearIncludesUnobservedMonthsAndOfficeFormatsRetainEdits() throws {
        let a = day(1, month: 1), b = day(9)
        let roster = ["甲<&": [a: "遥测", b: "组B"]]
        let result = try report(roster, [a, b], period: .year)
        let member = try XCTUnwrap(result.members["甲<&"])
        var draft = result.draft(for: member)
        XCTAssertEqual(draft.months.count, 10)
        XCTAssertTrue(draft.months[6].days.isEmpty)
        XCTAssertEqual(draft.months.reduce(0) { $0 + $1.work }, member.summary.workDays)
        draft.text = "=1+2\u{2}修订<&>\n\n已核对全部月份。"
        for format in DutyReportDraft.Format.allCases {
            let bytes = try draft.export(format)
            XCTAssertEqual(Array(bytes.prefix(4)), [80, 75, 3, 4])
            let body = String(decoding: bytes, as: UTF8.self)
            XCTAssertTrue(body.contains("修订&lt;&amp;&gt;"))
            XCTAssertTrue(body.contains("已核对全部月份"))
            XCTAssertFalse(body.contains("1+2\u{2}"))
            if format == .excel {
                XCTAssertFalse(body.contains("<f>"))
                XCTAssertTrue(body.contains("—"))
            }
        }
        draft.text = "   \n"
        XCTAssertThrowsError(try draft.export(.word))
        draft.text = String(repeating: "长", count: 8001)
        XCTAssertThrowsError(try draft.export(.slides))
    }

    func testEvidenceReusesCanonicalSummaryAndStopsOnCancellation() throws {
        let days = (1...12).map { day($0) }
        let roster: Roster = [
            "甲": [day(1): "遥测+组A", day(2): "休息", day(8): "出差", day(10): "组A"],
            "乙": [day(1): "休息", day(10): "调度", day(11): "遥测"],
            "范围外": [day(1, year: 2020): "遥测"]
        ]
        let matcher = ShiftMatcher(types: ShiftType.defaults)
        let expected = WorkloadCounter.count(roster: roster, days: days, matcher: matcher, members: ["乙"], calendar: .dayMath)
        var seen: Set<String> = []
        let actual = WorkloadCounter.countWithEvidence(roster: roster, days: days, matcher: matcher,
                                                       members: ["乙"], calendar: .dayMath) { person, evidence in
            XCTAssertTrue(seen.insert(person.name).inserted)
            XCTAssertEqual(evidence, WorkloadCounter.explainedByMonth(name: person.name, history: roster[person.name]!,
                                                                     days: days, matcher: matcher, forced: person.name == "乙",
                                                                     calendar: .dayMath))
        }
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(seen, ["甲", "乙"])
        var attempts = 0
        XCTAssertThrowsError(try WorkloadCounter.countWithEvidence(roster: roster, days: days, matcher: matcher,
                                                                   members: nil, calendar: .dayMath) { _, _ in
            attempts += 1
            throw CancellationError()
        })
        XCTAssertEqual(attempts, 1)
    }
}
