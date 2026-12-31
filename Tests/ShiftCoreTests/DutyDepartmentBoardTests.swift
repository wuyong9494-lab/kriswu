import Foundation
import XCTest
@testable import ShiftCore

final class DutyDepartmentBoardTests: XCTestCase {
    private typealias Board = WeeklyPlannerBoard
    private typealias Progress = DepartmentToolProgress
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var january: Date {
        DayKey(year: 2027, month: 1, day: 2).date(calendar: .dayMath)
    }

    private var snapshot: WeeklyPlannerSnapshot {
        let works = [
            WeeklyWork(id: 1, ownerID: "a", weekKey: "2026-W53", title: "一月计划", plannedDate: "2027-01-02",
                       progress: 20, priority: .high),
            WeeklyWork(id: 2, ownerID: "b", ownerName: "成员二", weekKey: "2026-W53", title: "结项",
                       meetingNote: "结项复核", status: .completed, plannedDate: "2026-12-29",
                       completedDate: "2027-01-01", progress: 100),
            WeeklyWork(id: 3, ownerID: "a", weekKey: "2026-W53", title: "顺延", status: .delayed),
            WeeklyWork(id: 4, ownerID: "b", weekKey: "2027-W01", title: "停办", status: .stopped),
            WeeklyWork(id: 5, ownerID: "a", weekKey: "2027-W01", title: "未指定日期",
                       plannedDate: "2027-02-31")
        ]
        let meetings = [
            WeeklyMeeting(id: 1, weekKey: "2026-W53", meetingDate: "2027-01-01", notes: "跨年纪要"),
            WeeklyMeeting(id: 2, weekKey: "2027-W05", meetingDate: "2027-02-03", notes: "二月纪要")
        ]
        return WeeklyPlannerSnapshot(profiles: [.init(id: 1, userID: "a", displayName: "成员一", role: .member)],
                                     works: works, meetings: meetings, currentUserID: "a")
    }

    func testWeekFollowsSourceAndAllViewsHaveSameMembership() {
        let view = Board(snapshot: snapshot, anchor: january, period: .week, today: "2027-01-02")
        XCTAssertEqual(view.week, "2026-W53")
        XCTAssertEqual(view.due, 2)
        XCTAssertEqual(view.pending.count, 2)
        XCTAssertEqual(view.complete, 1)
        XCTAssertEqual(view.lanes(.schedule).map(\.title), ["2027-01-01", "2027-01-02", "未定日期"])
        XCTAssertEqual(view.lanes(.owner).count, 2)
        for layout in Board.Layout.allCases {
            XCTAssertEqual(view.lanes(layout).flatMap(\.items).map(\.id).sorted(), [1, 2, 3])
        }
    }

    func testMonthCountsCrossYearWorkOnceAndPreservesUndatedRows() throws {
        let jan = Board(snapshot: snapshot, anchor: january, period: .month)
        let dec = Board(snapshot: snapshot, anchor: january.addingTimeInterval(-7 * 86400), period: .month)
        XCTAssertEqual(jan.items.map(\.id).sorted(), [1, 2, 4, 5])
        XCTAssertEqual(dec.items.map(\.id), [3])
        XCTAssertNil(jan.items.first { $0.id == 5 }?.milestone)
        let text = try XCTUnwrap(jan.draft(reminder: false))
        XCTAssertTrue(text.contains("2027-01 · 月报"))
        XCTAssertTrue(text.contains("跨年纪要"))
        XCTAssertTrue(text.contains("结项复核"))
        XCTAssertFalse(text.contains("二月纪要"))
        XCTAssertFalse(text.contains("顺延"))
    }

    func testFilteredReportAndReminderExcludeOtherMembersAndMinutes() throws {
        let one = Board(snapshot: snapshot, anchor: january, period: .week, focus: .priority, query: " 成员一 ")
        XCTAssertEqual(one.items.map(\.id), [1])
        let report = try XCTUnwrap(one.draft(reminder: false))
        XCTAssertTrue(report.contains("筛选结果"))
        XCTAssertFalse(report.contains("成员二"))
        XCTAssertFalse(report.contains("纪要"))
        let reminder = try XCTUnwrap(Board(snapshot: snapshot, anchor: january, period: .month).draft(reminder: true))
        XCTAssertTrue(reminder.contains("一月计划"))
        XCTAssertFalse(reminder.contains("停办"))
        XCTAssertFalse(reminder.contains("结项"))
        XCTAssertFalse(reminder.contains("纪要"))
    }

    func testEmptyAndMeetingsOnlyDoNotInventResults() {
        let empty = Board(snapshot: .init(), anchor: january, period: .week)
        XCTAssertNil(empty.draft(reminder: true))
        XCTAssertNil(empty.draft(reminder: false))
        let meetings = Board(snapshot: .init(meetings: snapshot.meetings), anchor: january, period: .week)
        XCTAssertNil(meetings.draft(reminder: true))
        XCTAssertEqual(meetings.meetings.count, 1)
        XCTAssertTrue(meetings.draft(reminder: false)?.contains("跨年纪要") == true)
    }

    func testDepartmentAndAppAccessNeverConferEachOthersRights() throws {
        var member = try XCTUnwrap(snapshot.currentProfile)
        member.usesServerRolesOnly = true
        func allowed(_ admin: Bool, _ internalAccount: Bool, _ signedIn: Bool, _ expired: Bool) -> Bool {
            WeeklyPermissions.hoursDepartmentID(appAdministrator: admin, internalAccount: internalAccount, demo: false,
                                               signedInToDepartment: signedIn, needsLogin: expired, profile: member) != nil
        }
        XCTAssertTrue(allowed(true, true, true, false))
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: member, work: snapshot.works[1]))
        XCTAssertFalse(allowed(false, true, true, false))
        XCTAssertFalse(allowed(true, false, true, false))
        XCTAssertFalse(allowed(true, true, false, false))
        XCTAssertFalse(allowed(true, true, true, true))
        member.approved = false
        XCTAssertFalse(allowed(true, true, true, false))
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: member, work: snapshot.works[0]))
    }

    private func form() throws -> DepartmentToolForm {
        try Progress.form(tasks: 3, members: 4, deadline: now.addingTimeInterval(7 * 86400), now: now)
    }

    private func submission(_ form: DepartmentToolForm, progress: Int, at: Int, member: Int = 0) -> DepartmentToolSubmission {
        let selections = [0, member, progress, progress < 10 ? 1 : 0]
        let values = Dictionary(uniqueKeysWithValues: zip(form.fields, selections).map { ($0.id, $0.options[$1]) })
        return .init(values: values, createdAt: Int(now.timeIntervalSince1970) + at)
    }

    func testTrialSchemaContainsNoPersonnelOrWorkAndRejectsCustomAndMalformedAnswers() throws {
        var test = try form()
        XCTAssertTrue(Progress.recognizes(test))
        XCTAssertFalse(Progress.recognizes(DepartmentToolForm(template: .progress, now: now)))
        XCTAssertTrue(test.fields.allSatisfy { $0.kind == .choice && $0.required })
        let json = String(decoding: try JSONEncoder().encode(test), as: UTF8.self)
        for token in ["姓名", "工号", "一月计划", "成员一", "跨年纪要"] { XCTAssertFalse(json.contains(token)) }
        var bad = submission(test, progress: 5, at: 0)
        bad.values[test.fields[2].id] = "101%"
        XCTAssertThrowsError(try test.checked(bad.values))
        test.fields[1].options[0] = "真实成员"
        XCTAssertFalse(Progress.recognizes(test))
        XCTAssertThrowsError(try Progress.form(tasks: 1, members: 100, deadline: now, now: now))
    }

    func testSyncAndApprovalOnlyLatestAcceptedPerPairAndRejectionRestoresEarlier() throws {
        let test = try form()
        let early = submission(test, progress: 3, at: 10)
        let newest = submission(test, progress: 10, at: 30)
        let other = submission(test, progress: 7, at: 12, member: 1)
        var revision = DepartmentToolRevision(form: test, state: .online)
        let remote = DepartmentToolRevision.Snapshot(id: test.id, items: [newest, early, other], closed: false)
        try revision.merge(remote)
        XCTAssertTrue(Progress.summarize(revision)?.latest.isEmpty == true)
        for item in [other, newest, early] {
            let record = try XCTUnwrap(revision.records.first { $0.id == item.id })
            try revision.review(record, status: .approved, comment: "")
        }
        try revision.merge(remote)
        let accepted = try XCTUnwrap(Progress.summarize(revision))
        XCTAssertEqual(accepted.latest.map(\.percent), [100, 70])
        XCTAssertEqual(accepted.tasks.first?.completed, 1)
        XCTAssertEqual(accepted.needsHelp.map(\.id), [other.id])
        XCTAssertEqual(accepted.unreported, ["模拟任务 02", "模拟任务 03"])
        let previous = try XCTUnwrap(revision.records.first { $0.id == newest.id })
        try revision.review(previous, status: .declined, comment: "误填")
        XCTAssertEqual(Progress.summarize(revision)?.latest.map(\.percent), [30, 70])
        XCTAssertThrowsError(try revision.review(previous, status: .pending, comment: "过期"))
    }

    func testSameSecondConflictAndClosedRevisionsRemainReviewable() throws {
        let test = try form()
        let pair = [submission(test, progress: 0, at: 10), submission(test, progress: 10, at: 10)]
        var revision = DepartmentToolRevision(form: test, state: .online)
        try revision.merge(.init(id: test.id, items: pair, closed: true), closing: true)
        for record in revision.records {
            try revision.review(record, status: .approved, comment: "")
        }
        XCTAssertEqual(Progress.summarize(revision)?.conflicts.count, 2)
        XCTAssertTrue(Progress.summarize(revision)?.latest.isEmpty == true)
        try revision.review(revision.records[0], status: .declined, comment: "误填")
        XCTAssertEqual(Progress.summarize(revision)?.latest.count, 1)
        XCTAssertTrue(Progress.summarize(revision)?.conflicts.isEmpty == true)
        XCTAssertThrowsError(try revision.merge(.init(id: test.id, items: pair, closed: false)))
    }

    func testMeetingDraftSurvivesWeekSwitchAndMustReconcileNewServerVersion() {
        var buffer = WeeklyMeetingBuffer()
        let original = WeeklyMeeting(id: 3, weekKey: "2027-W01", location: "A", notes: "原文")
        var draft = original
        draft.notes = "本机正在编辑"
        var changed = original
        changed.notes = "其他同事已更新"
        let otherWeek = WeeklyMeeting(weekKey: "2027-W02")
        XCTAssertEqual(buffer.select(original.weekKey, latest: original, editing: otherWeek), original)
        XCTAssertNil(buffer.select(otherWeek.weekKey, latest: nil, editing: draft))
        XCTAssertEqual(buffer.select(original.weekKey, latest: changed, editing: otherWeek), draft)
        XCTAssertTrue(buffer.conflicts(latest: changed, editing: draft))
        buffer.acknowledge(changed)
        XCTAssertFalse(buffer.conflicts(latest: changed, editing: draft))
        XCTAssertEqual(buffer.select(draft.weekKey, latest: draft, editing: draft), draft)
        XCTAssertEqual(buffer.select(original.weekKey, latest: original, editing: draft), original)
    }
}
