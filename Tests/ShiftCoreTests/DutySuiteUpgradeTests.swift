import XCTest
@testable import ShiftCore

final class DutySuiteUpgradeTests: XCTestCase {
    private func makeRow(
        orbit: String = "100",
        satelliteID: String = "SAT-1",
        satellite: String = "试验一号",
        station: String = "甲站-01",
        start: String = "2026-12-22 10:00:00",
        end: String = "2026-12-22 10:12:00",
        info: String = "通道1：900M",
        status: String = "待执行",
        testDetected: Bool? = nil
    ) -> PassPlanRow {
        PassPlanRow(
            orbit: orbit,
            satelliteID: satelliteID,
            satellite: satellite,
            station: station,
            start: start,
            end: end,
            info: info,
            status: status,
            testStatusDetected: testDetected
        )
    }

    func testPassPlanBatchDiffDetectsAddedModifiedRemovedAndAffectedOperators() {
        let rules = [
            PassPlan.OperatorRule(name: "运营商A", prefixes: ["甲站"]),
            PassPlan.OperatorRule(name: "运营商B", prefixes: ["乙站"]),
        ]
        let prev = [
            makeRow(orbit: "100", station: "甲站-01", start: "2026-12-22 10:00:00", end: "2026-12-22 10:12:00"),
            makeRow(orbit: "101", station: "乙站-01", start: "2026-12-22 11:00:00", end: "2026-12-22 11:10:00"),
            makeRow(orbit: "102", station: "乙站-02", start: "2026-12-22 12:00:00", end: "2026-12-22 12:10:00", status: "test", testDetected: true),
        ]
        let curr = [
            makeRow(orbit: "100", station: "甲站-01", start: "2026-12-22 10:05:00", end: "2026-12-22 10:17:00"),
            makeRow(orbit: "103", station: "甲站-02", start: "2026-12-22 14:00:00", end: "2026-12-22 14:12:00"),
        ]
        let diff = PassPlanBatchDiff.compare(previous: prev, current: curr)
        XCTAssertEqual(diff.added.count, 1)
        XCTAssertEqual(diff.modified.count, 1)
        XCTAssertEqual(diff.removed.count, 1) // test row ignored
        XCTAssertEqual(diff.modified[0].changedFields, ["开始时间", "结束时间"])
        XCTAssertEqual(diff.affectedOperators(rules: rules), Set(["运营商A", "运营商B"]))
        let msgA = diff.deltaMessage(forOperator: "运营商A", rules: rules)
        XCTAssertTrue(msgA.contains("新增 1 圈"))
        XCTAssertTrue(msgA.contains("调整 1 圈"))
    }

    func testPassPlanAliasDictionaryLearnsAndAppliesWhileIgnoringNoise() {
        var dict = PassPlanAliasDictionary()
        let before = makeRow(satellite: "试验1号", station: "甲站O1")
        let after = makeRow(satellite: "试验一号", station: "甲站01")
        let learned = dict.recordCorrection(before: before, after: after)
        XCTAssertEqual(learned.count, 2)

        // Short / numeric noise should be ignored
        let noiseLearned = dict.recordCorrection(
            before: makeRow(satellite: "123", station: "A"),
            after: makeRow(satellite: "456", station: "B")
        )
        XCTAssertTrue(noiseLearned.isEmpty)

        let applied = dict.apply(to: [makeRow(satellite: "试验1号", station: "甲站o1")])
        XCTAssertEqual(applied.appliedCount, 2)
        XCTAssertEqual(applied.rows[0].satellite, "试验一号")
        XCTAssertEqual(applied.rows[0].station, "甲站01")
    }

    func testPassPlanOperationalAuditsAreNonBlocking() {
        let rows = [
            makeRow(orbit: "100", start: "2026-12-22 10:00:00", end: "2026-12-22 10:10:00"),
            makeRow(orbit: "101", start: "2026-12-22 10:13:00", end: "2026-12-22 10:25:00"), // 3m tight gap
            makeRow(orbit: "150", start: "2026-12-22 12:00:00", end: "2026-12-22 16:00:00"), // > 3h + orbit jump
            makeRow(orbit: "149", start: "2026-12-22 17:00:00", end: "2026-12-22 17:10:00"), // orbit regression
        ]
        let audits = PassPlan.operationalAudits(rows)
        XCTAssertTrue(audits[0]?.contains { $0.message.contains("间隔仅") } == true)
        XCTAssertTrue(audits[1]?.contains { $0.message.contains("间隔仅") } == true)
        XCTAssertTrue(audits[2]?.contains { $0.message.contains("超过 3 小时") } == true)
        XCTAssertTrue(audits[2]?.contains { $0.message.contains("圈号跳变") } == true)
        XCTAssertTrue(audits[3]?.contains { $0.message.contains("圈号跳变") } == true)
    }

    func testUpcomingPassExtractionAndReminderBudgetCap() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 9, minute: 0))!
        var rows: [PassPlanRow] = [
            makeRow(orbit: "99", start: "08:00:00", end: "08:10:00"), // past
            makeRow(orbit: "100", start: "09:30:00", end: "09:45:00"), // future
            makeRow(orbit: "101", start: "23:55:00", end: "00:10:00"), // midnight rollover
            makeRow(orbit: "102", start: "2026-12-22 10:00:00", end: "2026-12-22 10:15:00", status: "test", testDetected: true),
        ]
        for h in 11...20 {
            rows.append(makeRow(orbit: "\(110 + h)", start: String(format: "2026-12-22 %02d:00:00", h),
                                end: String(format: "2026-12-22 %02d:10:00", h)))
        }
        let passes = PassPlanSchedule.extractUpcomingPasses(from: rows, referenceDate: now, calendar: cal)
        XCTAssertFalse(passes.contains { $0.orbit == "99" })
        XCTAssertFalse(passes.contains { $0.orbit == "102" })
        XCTAssertTrue(passes.contains { $0.orbit == "101" })

        let planned = NotificationPlanner.planUpcomingPassReminders(passes: passes, leadMinutes: 10, now: now, maxCount: 8, calendar: cal)
        XCTAssertEqual(planned.count, 8)
        XCTAssertEqual(planned.first?.id, "pass-upcoming-0")
    }

    func testSwapFairnessWeightingAndIneligibleExplainer() {
        let day = DayKey(year: 2026, month: 12, day: 25)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let matcher = ShiftMatcher(types: ShiftType.defaults)
        let roster: Roster = [
            "我": [day: "遥测"],
            "张三": [day: "休"],
            "李四": [day: "休"],
            "王五": [day: "组A"],
            "赵六": [day.adding(days: -1, calendar: cal): "遥测"],
        ]
        let c1 = SwapCandidate(name: "张三", thatDay: "休", owesMe: 0, pastSwaps: 0, recentWork: 14, recentDutyCount: 2, consecutiveStreak: 2, isUnpublishedDay: false, returnDays: [], reasons: [])
        let c2 = SwapCandidate(name: "李四", thatDay: "休", owesMe: 0, pastSwaps: 0, recentWork: 14, recentDutyCount: 2, consecutiveStreak: 2, isUnpublishedDay: false, returnDays: [], reasons: [])

        let ranked = DutyIntelligenceEngine.recommendSwaps(
            day: day,
            myPostDisplay: "遥测",
            candidates: [c1, c2],
            roster: roster,
            matcher: matcher,
            topCount: 2,
            fairnessDiffByName: ["张三": -2.0, "李四": 2.5],
            restBalanceByName: ["张三": 3.0, "李四": 0.0]
        )
        XCTAssertEqual(ranked.first?.candidate.name, "张三")
        XCTAssertTrue(ranked.first?.summaryReason.contains("均衡") == true)

        let ineligible = DutyIntelligenceEngine.explainIneligibleSwapColleagues(
            day: day,
            roster: roster,
            eligibleNames: Set(["张三", "李四"]),
            excludeNames: Set(["我"]),
            matcher: matcher,
            calendar: cal
        )
        XCTAssertEqual(ineligible.first(where: { $0.name == "王五" })?.reason, "当天已排班（组A）")
        XCTAssertTrue(ineligible.first(where: { $0.name == "赵六" })?.reason.contains("需补休") == true)
    }

    func testEnhancedHandoverBriefIncludesPassPlanAndOpenIncidents() {
        let input = DutyIntelligenceEngine.HandoverInput(
            shiftLabel: "遥测",
            windowText: "12/22 08:30 ～ 12/23 08:30",
            doneTasks: ["巡检"],
            todoTasks: [],
            workLogHighlights: ["文字：机房正常"],
            openIncidents: ["试验一号 三亚站：偶发丢包"],
            passPlanSummary: "当前批次 12 条，已确认收到 3 家"
        )
        let brief = DutyIntelligenceEngine.buildWeChatHandoverBrief(input)
        XCTAssertTrue(brief.contains("数传计划：当前批次 12 条"))
        XCTAssertTrue(brief.contains("未闭环故障（1）"))
        XCTAssertTrue(brief.contains("留痕要点：文字：机房正常"))
        XCTAssertFalse(brief.contains("无未闭环异常"))
    }

    func testIncidentKnowledgeMatcherParsesRanksAndSearches() {
        let draft = IncidentKnowledgeMatcher.parseQuickDraft(
            from: "试验一号 三亚站 遥测中断 重启解调器后恢复",
            knownSatellites: ["试验一号", "高分二号"],
            knownStations: ["三亚站", "密云站"]
        )
        XCTAssertEqual(draft.satellite, "试验一号")
        XCTAssertEqual(draft.station, "三亚站")
        XCTAssertEqual(draft.category, .telemetry)
        XCTAssertTrue(draft.resolution.contains("重启"))

        let openItem = DutyIncident(satellite: "试验一号", station: "三亚站", category: .telemetry, symptom: "遥测中断告警", resolution: "", status: .open)
        let resolvedItem = DutyIncident(satellite: "试验一号", station: "三亚站", category: .telemetry, symptom: "遥测中断帧失锁", resolution: "重启解调器", status: .resolved)
        let similar = IncidentKnowledgeMatcher.similarIncidents(query: "遥测中断", satellite: "试验一号", station: "三亚站", in: [openItem, resolvedItem])
        XCTAssertEqual(similar.first?.id, resolvedItem.id)

        let onlyOpen = IncidentKnowledgeMatcher.search("遥测", status: .open, in: [openItem, resolvedItem])
        XCTAssertEqual(onlyOpen.map(\.id), [openItem.id])
    }
}
