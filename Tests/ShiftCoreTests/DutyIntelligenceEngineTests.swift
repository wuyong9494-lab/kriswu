import Foundation
import XCTest
@testable import ShiftCore

final class DutyIntelligenceEngineTests: XCTestCase {
    func testWeChatHandoverBriefIncludesFactsAndHandlesCleanShift() {
        let rich = DutyIntelligenceEngine.buildWeChatHandoverBrief(.init(
            shiftLabel: "遥测",
            windowText: "12/01 08:30 ～ 12/02 08:30",
            doneTasks: ["巡检机房", "核对计划"],
            todoTasks: ["确认夜班报文"],
            outstandingMemo: "跟踪三号链路",
            planChangesMemo: "新增18:00圈次",
            anomaliesMemo: "天线风速告警已复位",
            workLogSummary: "14:20 录音：已完成核查",
            myOpenMeetingItems: ["完善交接清单"]
        ))
        XCTAssertTrue(rich.contains("【值班交班简报｜遥测】"))
        XCTAssertTrue(rich.contains("已完成 2/3"))
        XCTAssertTrue(rich.contains("确认夜班报文"))
        XCTAssertTrue(rich.contains("新增18:00圈次"))
        XCTAssertTrue(rich.contains("完善交接清单"))

        let clean = DutyIntelligenceEngine.buildWeChatHandoverBrief(.init(
            shiftLabel: "组D",
            windowText: "12/01"
        ))
        XCTAssertFalse(clean.contains("常规运行正常"))
        XCTAssertFalse(clean.contains("无未闭环异常"))
        XCTAssertTrue(clean.contains("请与接班人核对实际情况"))
    }

    func testHandoverShowsFullIncidentCountAndDisclosesOmittedDetails() {
        let brief = DutyIntelligenceEngine.buildWeChatHandoverBrief(.init(
            shiftLabel: "遥测", windowText: "12/01",
            openIncidents: ["甲站掉线", "乙站告警", "丙站断电", "丁站弱信号", "戊站待核对"]
        ))
        XCTAssertTrue(brief.contains("未闭环故障（5）：甲站掉线；乙站告警；丙站断电"))
        XCTAssertTrue(brief.contains("另有 2 条未列出"))
        XCTAssertFalse(brief.contains("丁站"))
        XCTAssertFalse(brief.contains("无未闭环异常"))
    }

    func testHandoverDoesNotContradictIncidentOnlyInLog() {
        let brief = DutyIntelligenceEngine.buildWeChatHandoverBrief(.init(
            shiftLabel: "遥测", windowText: "12/01", workLogHighlights: ["甲站掉线未恢复"]
        ))
        XCTAssertTrue(brief.contains("甲站掉线未恢复"))
        XCTAssertFalse(brief.contains("常规运行正常"))
        XCTAssertFalse(brief.contains("无未闭环异常"))
    }

    func testSwapAdvisorRanksFairnessAndBuildsPoliteMessage() {
        let day = DayKey(year: 2026, month: 12, day: 5)
        let ret = DayKey(year: 2026, month: 12, day: 9)
        let c1 = SwapCandidate(name: "张三", thatDay: "休息", owesMe: 0, pastSwaps: 0, recentWork: 12, returnDays: [], reasons: [])
        let c2 = SwapCandidate(name: "李四", thatDay: "没排班", owesMe: 1, pastSwaps: 2, recentWork: 4, returnDays: [ret], reasons: ["欠你 1 天"])
        let roster: Roster = ["李四": [ret: "组B"], "张三": [:]]

        let advice = DutyIntelligenceEngine.recommendSwaps(
            day: day,
            myPostDisplay: "遥测",
            candidates: [c1, c2],
            roster: roster,
            matcher: ShiftMatcher(types: []),
            topCount: 3
        )
        XCTAssertEqual(advice.count, 2)
        XCTAssertEqual(advice.first?.candidate.name, "李四")
        XCTAssertGreaterThan(advice[0].matchScore, advice[1].matchScore)
        XCTAssertTrue(advice[0].messageText.contains("李四你好"))
        XCTAssertTrue(advice[0].messageText.contains("12月9日"))
    }

    func testReminderSuggestionsFormatCleanly() {
        let meeting = DutyIntelligenceEngine.meetingIssueReminderSuggestion(
            groupName: "调度组", issueTitle: "更新应急手册", deadlineText: "周五"
        )
        XCTAssertTrue(meeting.title.contains("更新应急手册"))
        XCTAssertTrue(meeting.prompt.contains("调度组"))

        let change = DutyIntelligenceEngine.scheduleChangeInsight(
            dayText: "12月8日", oldShift: "休息", newShift: "遥测"
        )
        XCTAssertTrue(change.summary.contains("12月8日"))
        XCTAssertTrue(change.prompt.contains("遥测"))
    }
}
