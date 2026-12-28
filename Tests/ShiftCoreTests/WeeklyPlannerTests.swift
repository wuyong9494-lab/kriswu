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

    func testReportDefaultAndResetUseTheNewSiteWithoutSharingWorkBuddyState() throws {
        let expected = "http://satops.jl1.cn/"
        XCTAssertEqual(WeeklyPlannerEndpoint.defaultURLString, expected)
        for value: String? in [nil, expected, " http://SATOPS.JL1.CN ", "http://satops.jl1.cn:80/"] {
            let url = try XCTUnwrap(WeeklyPlannerEndpoint.reportURL(value))
            XCTAssertEqual(url.absoluteString, expected)
            XCTAssertNil(url.query)
            XCTAssertNil(WeeklyPlannerEndpoint.workBuddyEndpoint(url.absoluteString))
        }
        XCTAssertNil(WeeklyPlannerEndpoint.reportURL(WeeklyPlannerEndpoint.workBuddyURLString))
        XCTAssertNotNil(WeeklyPlannerEndpoint.workBuddyEndpoint(WeeklyPlannerEndpoint.workBuddyURLString))
    }

    func testReportCustomAddressValidationAndAuthIsolation() {
        let custom = "https://department.example.org/weekly"
        XCTAssertEqual(WeeklyPlannerEndpoint.reportURL(custom)?.absoluteString, custom)
        for raw in ["http://satops.jl1.cn.evil.test/", "http://satops.jl1.cn:8090/",
                    "https://user@department.example.org", "http://satops.jl1.cn/?sharecode=legacy",
                    "http://satops.jl1.cn/other", "https://department.example.org/#session",
                    "https://department.example.org/?key=value", "javascript:alert(1)", "", "file:///private"] {
            XCTAssertNil(WeeklyPlannerEndpoint.reportURL(raw), raw)
        }
        for raw in ["http://satops.jl1.cn/?sharecode=legacy", "https://SATOPS.JL1.CN./login",
                    "http://satops.jl1.cn:80"] {
            XCTAssertNil(WeeklyPlannerEndpoint.workBuddyEndpoint(raw), raw)
        }
        let native = WeeklyPlannerEndpoint.workBuddyEndpoint("https://custom.example.org/?sharecode=custom")
        XCTAssertEqual(native?.sharecode, "custom")
        XCTAssertEqual(native?.origin, "https://custom.example.org")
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
            // 1. On-time completed (planned <= today, completed <= today) -> counts in due & actualDone & onTime
            WeeklyWork(id: 1, ownerID: "u1", ownerName: "甲", groupID: "1", weekKey: "2026-W50",
                       itemType: .work, title: "按时项", status: .completed,
                       plannedDate: "2026-12-09", completedDate: "2026-12-08", progress: 100),
            // 2. Late completed (planned <= today, completed <= today) -> counts in due & actualDone & lateDone
            WeeklyWork(id: 2, ownerID: "u1", ownerName: "甲", groupID: "1", weekKey: "2026-W50",
                       itemType: .work, title: "超期完成项", status: .completed,
                       plannedDate: "2026-12-08", completedDate: "2026-12-10", progress: 100),
            // 3. Delayed overdue (planned <= today, status delayed) -> counts in due & delayed & overdue
            WeeklyWork(id: 3, ownerID: "u2", ownerName: "乙", groupID: "2", weekKey: "2026-W50",
                       itemType: .work, title: "延期项", status: .delayed,
                       plannedDate: "2026-12-09", progress: 40),
            // 4. Future planning item (planned > today) -> NOT in due denominator, counted in futurePlanCount & planningCount!
            WeeklyWork(id: 4, ownerID: "u2", ownerName: "乙", groupID: "2", weekKey: "2026-W50",
                       itemType: .plan, title: "未来计划", status: .inProgress,
                       plannedDate: "2026-12-12", progress: 20),
            // 5. Stopped item -> excluded from due, futurePlanCount, and pending
            WeeklyWork(id: 5, ownerID: "u1", ownerName: "甲", groupID: "1", weekKey: "2026-W50",
                       itemType: .plan, title: "取消项", status: .stopped,
                       plannedDate: "2026-12-08", progress: 0),
            // 6. No planned date + inProgress -> counts in due AND planningCount (matches Web)
            WeeklyWork(id: 6, ownerID: "u2", ownerName: "乙", groupID: "2", weekKey: "2026-W50",
                       itemType: .plan, title: "未填计划时间进行中", status: .inProgress,
                       plannedDate: nil, progress: 10),
        ]

        let kpi = WeeklyPlannerAnalytics.kpi(for: works, todayISO: today)
        XCTAssertEqual(kpi.total, 6)
        XCTAssertEqual(kpi.done, 2)
        XCTAssertEqual(kpi.overallRate, 33)
        XCTAssertEqual(kpi.planningCount, 2)     // #4 & #6
        XCTAssertEqual(kpi.delayed, 1)
        XCTAssertEqual(kpi.stopped, 1)
        XCTAssertEqual(kpi.futurePlanCount, 1)   // #4 only
        XCTAssertEqual(kpi.dueCount, 4)          // #1, #2, #3, #6 (excludes #4 future & #5 stopped)
        XCTAssertEqual(kpi.actualDoneCount, 2)   // #1 & #2
        XCTAssertEqual(kpi.onTimeCount, 1)       // #1 only
        XCTAssertEqual(kpi.lateDoneCount, 1)     // #2 only
        XCTAssertEqual(kpi.planCompletionRate, 50) // round(2/4*100)
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[0], todayISO: today), "按时完成")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[1], todayISO: today), "超期完成")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[2], todayISO: today), "应完成未完成")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[3], todayISO: today), "计划中")
        XCTAssertEqual(WeeklyPlannerAnalytics.timingLabel(for: works[4], todayISO: today), "已停止")
        XCTAssertEqual(WeeklyPlannerAnalytics.dateDisplayText(for: works[0]), "12-09 → 2026-12-08")
        XCTAssertEqual(WeeklyPlannerAnalytics.dateDisplayText(for: works[3]), "2026-12-12")
        XCTAssertEqual(WeeklyPlannerAnalytics.dateDisplayText(for: works[5]), "—")
    }

    func testWebDashboardW50ExactParity() {
        let today = "2026-12-08"
        let groups = [
            WeeklyGroup(id: 1, name: "任务规划系统组"),
            WeeklyGroup(id: 2, name: "地面站网组"),
            WeeklyGroup(id: 3, name: "算法组"),
            WeeklyGroup(id: 4, name: "调度组"),
            WeeklyGroup(id: 5, name: "遥测遥控系统组"),
            WeeklyGroup(id: 6, name: "长管组"),
        ]
        var nextID = 1
        var works: [WeeklyWork] = []
        func add(group: String, count: Int, status: WeeklyWorkStatus, planned: String?, completed: String?) {
            for _ in 0..<count {
                works.append(WeeklyWork(
                    id: nextID, ownerID: "u-\(group)", ownerName: "成员\(group)", groupID: group,
                    weekKey: "2026-W50", itemType: .plan, title: "项\(nextID)",
                    status: status, plannedDate: planned, completedDate: completed,
                    progress: status == .completed ? 100 : 30
                ))
                nextID += 1
            }
        }
        // Reproduce exact Web 2026-W50 breakdown:
        // G1 任务规划系统组: total 16, done 7, due 9, actual 7 (78%) -> 7 done, 2 due-inProg (no plan), 7 future-inProg
        add(group: "1", count: 7, status: .completed, planned: "2026-12-08", completed: "2026-12-08")
        add(group: "1", count: 2, status: .inProgress, planned: nil, completed: nil)
        add(group: "1", count: 7, status: .inProgress, planned: "2026-12-12", completed: nil)
        // G2 地面站网组: total 32, done 5, due 10, actual 5 (50%) -> 5 done, 5 due-inProg (1 planned<=today, 4 nil), 21 future-inProg, 1 stopped
        add(group: "2", count: 5, status: .completed, planned: nil, completed: "2026-12-07")
        add(group: "2", count: 1, status: .inProgress, planned: "2026-12-08", completed: nil)
        add(group: "2", count: 4, status: .inProgress, planned: nil, completed: nil)
        add(group: "2", count: 21, status: .inProgress, planned: "2026-12-12", completed: nil)
        add(group: "2", count: 1, status: .stopped, planned: nil, completed: nil)
        // G3 算法组: total 15, done 7, due 10, actual 7 (70%) -> 7 done, 3 due-inProg (nil), 5 future-inProg
        add(group: "3", count: 7, status: .completed, planned: "2026-12-07", completed: "2026-12-07")
        add(group: "3", count: 3, status: .inProgress, planned: nil, completed: nil)
        add(group: "3", count: 5, status: .inProgress, planned: "2026-12-11", completed: nil)
        // G4 调度组: total 11, done 6, due 6, actual 6 (100%) -> 6 done, 5 future-inProg
        add(group: "4", count: 6, status: .completed, planned: "2026-12-08", completed: "2026-12-08")
        add(group: "4", count: 5, status: .inProgress, planned: "2026-12-12", completed: nil)
        // G5 遥测遥控系统组: total 11, done 4, due 5, actual 4 (80%) -> 4 done, 1 due-inProg (nil), 6 future-inProg
        add(group: "5", count: 4, status: .completed, planned: "2026-12-08", completed: "2026-12-08")
        add(group: "5", count: 1, status: .inProgress, planned: nil, completed: nil)
        add(group: "5", count: 6, status: .inProgress, planned: "2026-12-13", completed: nil)
        // G6 长管组: total 10, done 3 (incl. 1 early-completed with planned 12-13 > today!), due 2, actual 2 (100%) -> 2 done, 1 future-done, 7 future-inProg
        add(group: "6", count: 2, status: .completed, planned: nil, completed: "2026-12-04")
        add(group: "6", count: 1, status: .completed, planned: "2026-12-13", completed: "2026-12-08")
        add(group: "6", count: 7, status: .inProgress, planned: "2026-12-12", completed: nil)

        let kpi = WeeklyPlannerAnalytics.kpi(for: works, todayISO: today)
        XCTAssertEqual(kpi.total, 95)
        XCTAssertEqual(kpi.done, 32)
        XCTAssertEqual(kpi.overallRate, 34)
        XCTAssertEqual(kpi.inProgress, 62)
        XCTAssertEqual(kpi.planningCount, 61)
        XCTAssertEqual(kpi.delayed, 0)
        XCTAssertEqual(kpi.stopped, 1)
        XCTAssertEqual(kpi.dueCount, 42)
        XCTAssertEqual(kpi.actualDoneCount, 31)
        XCTAssertEqual(kpi.futurePlanCount, 52)
        XCTAssertEqual(kpi.planCompletionRate, 74)

        let stats = WeeklyPlannerAnalytics.groupStats(works: works, groups: groups, profiles: [], todayISO: today)
        XCTAssertEqual(stats.map(\.completionRate), [78, 50, 70, 100, 80, 100])
        XCTAssertEqual(stats.map(\.due), [9, 10, 10, 6, 5, 2])
        XCTAssertEqual(stats.map(\.actualDone), [7, 5, 7, 6, 4, 2])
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

        // 吴庸本人（即便云端角色为员工）在客户端始终拥有全员内容修改与组织管理权限
        let wuYongMember = WeeklyProfile(id: 99, userID: "u-wuyong", displayName: "吴庸", role: .member, groupID: "1")
        XCTAssertTrue(WeeklyPermissions.isPrivilegedOwner(wuYongMember))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: wuYongMember, work: workG2))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: wuYongMember, work: workG3))
        XCTAssertTrue(WeeklyPermissions.canAddForOthers(me: wuYongMember))
        XCTAssertTrue(WeeklyPermissions.canManageSettings(me: wuYongMember))
        XCTAssertTrue(WeeklyPermissions.canRemoveMember(me: wuYongMember))

        // 其他普通员工依然不可修改他人工作或管理组织
        let regularOther = WeeklyProfile(id: 100, userID: "u-zhang", displayName: "张三", role: .member, groupID: "1")
        XCTAssertFalse(WeeklyPermissions.isPrivilegedOwner(regularOther))
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: regularOther, work: workG2))
        XCTAssertFalse(WeeklyPermissions.canManageSettings(me: regularOther))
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
        XCTAssertTrue(digest.contains("计划完成率"))
    }
}
