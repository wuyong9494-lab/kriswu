import Foundation
import XCTest
@testable import ShiftCore

final class WeeklyPlannerTests: XCTestCase {
    func testISOWeekKeyAndRange() {
        XCTAssertEqual(WeeklyWeek.weekKey(year: 2026, month: 12, day: 7), "2026-W50")
        XCTAssertEqual(WeeklyWeek.weekKey(ofISO: "2026-12-07"), "2026-W50")
        XCTAssertEqual(WeeklyWeek.shift("2026-W50", by: -1), "2026-W49")
        XCTAssertEqual(WeeklyWeek.shift("2026-W50", by: 1), "2026-W51")
        let rng = WeeklyWeek.range(of: "2026-W50")
        XCTAssertEqual(rng?.start, "2026-12-07")
        XCTAssertEqual(rng?.end, "2026-12-13")
        XCTAssertEqual(rng?.label, "12/7 - 12/13")
        XCTAssertEqual(WeeklyWeek.mondayDayKey(of: "2026-W50"), DayKey(year: 2026, month: 12, day: 7))
        XCTAssertEqual(WeeklyWeek.weeksBetween(from: "2026-W49", to: "2026-W51"), ["2026-W49", "2026-W50", "2026-W51"])
    }

    func testEndpointParsing() {
        let ep = WeeklyPlannerEndpoint.parse("https://dept-weekly-planner.app.workbuddy.host/?sharecode=OJWQWVKKUT")
        XCTAssertEqual(ep?.origin, "https://dept-weekly-planner.app.workbuddy.host")
        XCTAssertEqual(ep?.sharecode, "OJWQWVKKUT")
        XCTAssertEqual(ep?.shareURLString, "https://dept-weekly-planner.app.workbuddy.host/?sharecode=OJWQWVKKUT")

        let noCode = WeeklyPlannerEndpoint.parse("https://example.workbuddy.host/path")
        XCTAssertEqual(noCode?.origin, "https://example.workbuddy.host")
        XCTAssertNil(noCode?.sharecode)
        XCTAssertNil(WeeklyPlannerEndpoint.parse("not-a-url"))
    }

    func testFlexibleJSONDecoding() throws {
        let json = """
        {
          "id": 42,
          "owner_id": "u-1",
          "owner_name": "张三",
          "group_id": 3,
          "week_key": "2026-W50",
          "item_type": "work",
          "title": "完成验收",
          "status": "in_progress",
          "planned_date": "2026-12-10T00:00:00Z",
          "progress": 65,
          "priority": "high"
        }
        """
        let work = try JSONDecoder().decode(WeeklyWork.self, from: Data(json.utf8))
        XCTAssertEqual(work.id, 42)
        XCTAssertEqual(work.groupID, "3")
        XCTAssertEqual(work.plannedDate, "2026-12-10")
        XCTAssertEqual(work.priority, .high)
        XCTAssertEqual(work.status, .inProgress)
    }

    func testDashboardKPIMatchesWorkBuddyFormula() {
        let today = "2026-12-10"
        let works: [WeeklyWork] = [
            // 1. On-time completed (due <= today, completed <= planned) -> counts in due & onTime
            WeeklyWork(id: 1, ownerID: "u1", ownerName: "甲", groupID: "1", weekKey: "2026-W50",
                       itemType: .work, title: "按时项", status: .completed,
                       plannedDate: "2026-12-09", completedDate: "2026-12-08", progress: 100),
            // 2. Late completed (due <= today, completed > planned) -> counts in due & lateDone, NOT onTime
            WeeklyWork(id: 2, ownerID: "u1", ownerName: "甲", groupID: "1", weekKey: "2026-W50",
                       itemType: .work, title: "超期完成项", status: .completed,
                       plannedDate: "2026-12-08", completedDate: "2026-12-10", progress: 100),
            // 3. Delayed overdue (due <= today, status delayed) -> counts in due & delayed & overdue
            WeeklyWork(id: 3, ownerID: "u2", ownerName: "乙", groupID: "2", weekKey: "2026-W50",
                       itemType: .work, title: "延期项", status: .delayed,
                       plannedDate: "2026-12-09", progress: 40),
            // 4. Future planning item (planned > today) -> NOT in due denominator!
            WeeklyWork(id: 4, ownerID: "u2", ownerName: "乙", groupID: "2", weekKey: "2026-W50",
                       itemType: .plan, title: "未来计划", status: .inProgress,
                       plannedDate: "2026-12-12", progress: 20),
            // 5. Stopped item -> excluded from due and pending
            WeeklyWork(id: 5, ownerID: "u1", ownerName: "甲", groupID: "1", weekKey: "2026-W50",
                       itemType: .plan, title: "取消项", status: .stopped,
                       plannedDate: "2026-12-08", progress: 0),
        ]

        let kpi = WeeklyPlannerAnalytics.kpi(for: works, todayISO: today)
        XCTAssertEqual(kpi.total, 5)
        XCTAssertEqual(kpi.done, 2)
        XCTAssertEqual(kpi.overallRate, 40)
        XCTAssertEqual(kpi.planningCount, 1)
        XCTAssertEqual(kpi.delayed, 1)
        XCTAssertEqual(kpi.dueCount, 3)      // #1, #2, #3 (excludes #4 future & #5 stopped)
        XCTAssertEqual(kpi.onTimeCount, 1)   // #1 only
        XCTAssertEqual(kpi.lateDoneCount, 1) // #2 only
        XCTAssertEqual(kpi.planCompletionRate, 33) // round(1/3*100)
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[0], todayISO: today), "按时完成")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[1], todayISO: today), "超期完成")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[2], todayISO: today), "应完成未完成")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[3], todayISO: today), "计划中")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[4], todayISO: today), "已停止")
    }

    func testRolePermissions() {
        let chief = WeeklyProfile(id: 1, userID: "u-chief", displayName: "主任", role: .chief, groupID: "1")
        let directorScoped = WeeklyProfile(id: 2, userID: "u-dir", displayName: "副主任", role: .director, groupID: "1", managedGroupIDs: ["2"])
        let leader = WeeklyProfile(id: 3, userID: "u-lead", displayName: "组长", role: .leader, groupID: "1", managedGroupIDs: ["3"])
        let member = WeeklyProfile(id: 4, userID: "u-mem", displayName: "员工", role: .member, groupID: "1")

        let workG1 = WeeklyWork(id: 10, ownerID: "u-mem", groupID: "1", weekKey: "2026-W50", title: "G1")
        let workG2 = WeeklyWork(id: 11, ownerID: "u-other", groupID: "2", weekKey: "2026-W50", title: "G2")
        let workG3 = WeeklyWork(id: 12, ownerID: "u-other", groupID: "3", weekKey: "2026-W50", title: "G3")

        XCTAssertTrue(WeeklyPermissions.canEditWork(me: chief, work: workG2))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: directorScoped, work: workG2))
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: directorScoped, work: workG1))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: leader, work: workG1))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: leader, work: workG3))
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: leader, work: workG2))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: member, work: workG1))
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: member, work: workG2))

        XCTAssertTrue(WeeklyPermissions.canManageSettings(me: directorScoped))
        XCTAssertFalse(WeeklyPermissions.canManageSettings(me: leader))
        XCTAssertTrue(WeeklyPermissions.canRemoveMember(me: chief))
        XCTAssertFalse(WeeklyPermissions.canRemoveMember(me: directorScoped))
    }

    func testCSVExportDigestAndProjection() {
        let snap = WeeklyPlannerFormatter.demoSnapshot()
        let wk = WeeklyWeek.weekKey(of: Date())
        let today = WeeklyWeek.todayISO()
        let csv = WeeklyPlannerFormatter.exportWorksCSV(works: snap.works, profiles: snap.profiles, groups: snap.groups, todayISO: today)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}序号,工作ID,周次,周起始日期"))
        XCTAssertTrue(csv.contains("运控调度组"))

        let digest = WeeklyPlannerFormatter.wechatDigest(snapshot: snap, weekKey: wk, todayISO: today)
        XCTAssertTrue(digest.contains("部门周工作台"))
        XCTAssertTrue(digest.contains("按时完成率"))

        let projected = WeeklyPlannerFormatter.projectedMeetingIssues(from: snap, weekKey: wk, todayISO: today)
        XCTAssertFalse(projected.isEmpty)
        XCTAssertTrue(projected.contains { $0.status == .open })
        XCTAssertTrue(projected.contains { $0.status == .resolved })
    }
}
