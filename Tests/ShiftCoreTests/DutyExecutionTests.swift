import XCTest
@testable import ShiftCore

final class DutyExecutionTests: XCTestCase {
    private let cal = Calendar.dayMath
    private var now: Date { DayKey(year: 2026, month: 12, day: 31).date(calendar: cal, hour: 23, minute: 55) }
    private let row = PassPlanRow(orbit: "001", satellite: "A", station: "S", start: "23:50", end: "00:05")

    func testEligibilityClosesOnExactBoundaryAndRejectsUnknownOrFuture() {
        XCTAssertFalse(DutyExecution.eligible(importedAt: nil, now: now))
        XCTAssertFalse(DutyExecution.eligible(importedAt: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(DutyExecution.eligible(importedAt: now.addingTimeInterval(-86399), now: now))
        XCTAssertFalse(DutyExecution.eligible(importedAt: now.addingTimeInterval(-86400), now: now))
    }

    func testReminderDatesSurviveMidnightWithoutAdvancingOldClocks() {
        let old = PassPlanRow(satellite: "B", station: "S", start: "23:30", end: "23:45")
        let next = PassPlanRow(satellite: "C", station: "S", start: "01-01 01:30", end: "01:45")
        let later = now.addingTimeInterval(360)
        let batch = DutyPlanner.passes(rows: [old, row, next], batchDate: now, now: later)
        let rows = DutyExecution.reminderRows(batch, now: later, calendar: cal)
        XCTAssertEqual(rows.map(\.start), ["2026-12-31 23:50:00", "2027-01-01 01:30:00"])
        let parsed = PassPlanSchedule.extractUpcomingPasses(from: rows, referenceDate: later, calendar: cal)
        XCTAssertEqual(parsed.map(\.start), batch.events.dropFirst().map(\.start))
        XCTAssertEqual(parsed.first?.end, now.addingTimeInterval(600))
        XCTAssertTrue(DutyExecution.reminderRows(batch, now: now.addingTimeInterval(86400), calendar: cal).isEmpty)
    }

    func testIssueResolutionUndoAndReimportRespectsChangedRows() throws {
        let other = PassPlanRow(satellite: "B", station: "S", start: "23:10", end: "23:30")
        func items(_ rows: [PassPlanRow], reports: [String: DutyExecution.Report]) -> [DutyExecution.Item] {
            DutyExecution.items(DutyPlanner.passes(rows: rows, batchDate: now, now: now), reports: reports, now: now)
        }
        let list = items([row, other], reports: [:])
        XCTAssertEqual(list.map { $0.phase(at: now) }, [.elapsed, .active])
        let key = try XCTUnwrap(list.last?.key)
        XCTAssertNil(DutyExecution.Report(outcome: .issue, note: "  ", recordedAt: now))
        XCTAssertNil(DutyExecution.Report(outcome: .issue, note: String(repeating: "X", count: 301), recordedAt: now))
        let issue = try XCTUnwrap(DutyExecution.Report(outcome: .issue, note: " investigate ", recordedAt: now))
        var reports = [key: issue]
        let flagged = items([other, row], reports: reports)
        XCTAssertEqual(flagged.last?.phase(at: now), .issue)
        let briefing = try XCTUnwrap(DutyExecution.handover(flagged, from: now.addingTimeInterval(-3600),
                                                        until: now.addingTimeInterval(3600), now: now, calendar: cal))
        XCTAssertTrue(briefing.contains("含异常 1 圈"))
        XCTAssertFalse(briefing.contains("investigate"))
        reports[key] = DutyExecution.Report(outcome: .confirmed, note: "", recordedAt: now)
        XCTAssertEqual(items([row], reports: reports).first?.phase(at: now), .confirmed)
        var changed = row
        changed.end = "00:08"
        XCTAssertEqual(items([changed], reports: reports).first?.phase(at: now), .active)
        reports.removeValue(forKey: key)
        XCTAssertEqual(items([row], reports: reports).first?.phase(at: now), .active)
        XCTAssertNil(DutyExecution.handover(flagged, from: now.addingTimeInterval(-3600), until: now, now: now, calendar: cal))
    }

    func testDuplicateAmbiguousCancelledAndUnverifiedDoNotAlert() {
        var cancelled = row, bad = row, missing = row, test = row
        cancelled.status = "已取消"
        bad.recognitionIssues = ["time"]
        bad.orbit = "002"
        missing.end = ""
        test.testStatusDetected = true
        let batch = DutyPlanner.passes(rows: [row, row, bad, missing, cancelled, test], batchDate: now, now: now)
        let items = DutyExecution.items(batch, reports: [:], now: now)
        XCTAssertEqual(items.count, 4)
        XCTAssertTrue(items.allSatisfy { $0.phase(at: now) == .review && !$0.canConfirm(at: now) })
        XCTAssertTrue(DutyExecution.reminderRows(batch, now: now, calendar: cal).isEmpty)
    }

    func testPlaceholderIdentifiersDoNotAuthorizeExecutionOrReminders() throws {
        for placeholder in ["-", " —— ", "未知", " 未标站 ", "N/a", "null", "   "] {
            var noStation = row, noSatellite = row
            noStation.station = placeholder
            noSatellite.satellite = "未知卫星"
            noSatellite.satelliteID = placeholder
            let passes = DutyPlanner.passes(rows: [noStation, noSatellite], batchDate: now, now: now)
            let items = DutyExecution.items(passes, reports: [:], now: now)
            XCTAssertEqual(items.count, 2)
            XCTAssertTrue(items.allSatisfy { $0.phase(at: now) == .review && !$0.canConfirm(at: now) })
            XCTAssertTrue(DutyExecution.reminderRows(passes, now: now, calendar: cal).isEmpty)
        }

        var idOnly = row
        idOnly.satellite = "未知卫星"
        idOnly.satelliteID = "S-01"
        let passes = DutyPlanner.passes(rows: [idOnly], batchDate: now, now: now)
        let item = try XCTUnwrap(DutyExecution.items(passes, reports: [:], now: now).first)
        XCTAssertTrue(item.canConfirm(at: now))
        XCTAssertEqual(item.pass.satellite, "S-01")
        XCTAssertEqual(DutyExecution.reminderRows(passes, now: now, calendar: cal).first?.satellite, "S-01")
        XCTAssertEqual(passes.events.first?.row.satellite, "未知卫星")
    }

    func testCannotCompleteAnUpcomingPassOrReadFutureRecord() throws {
        let early = now.addingTimeInterval(-600)
        let passes = DutyPlanner.passes(rows: [row], batchDate: early, now: early)
        let item = try XCTUnwrap(DutyExecution.items(passes, reports: [:], now: early).first)
        XCTAssertFalse(item.canConfirm(at: early))
        XCTAssertEqual(item.phase(at: early), .scheduled)
        let report = try XCTUnwrap(DutyExecution.Report(outcome: .confirmed, note: "", recordedAt: now))
        XCTAssertNil(DutyExecution.items(passes, reports: [item.key:report], now: early).first?.report)
    }

    func testSnapshotOwnershipAndLegacyDecoding() throws {
        var snapshot = PassPlanBatchSnapshot(createdAt: now, label: "old", rows: [row])
        let archive = try JSONDecoder().decode(PassPlanBatchSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertNil(archive.executionOwner)
        XCTAssertNil(archive.importedAt)
        snapshot.executionOwner = "A"
        snapshot.importedAt = now
        var list = PassPlanBatchHistory.append(snapshot, to: [archive])
        XCTAssertEqual(list.count, 2)
        snapshot.executionOwner = "B"
        list = PassPlanBatchHistory.append(snapshot, to: list)
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(PassPlanBatchHistory.append(snapshot, to: list).count, 3)
    }

    func testIdenticalWindowsStayMatchedOnReorderAndOnlyChangedFieldsSurface() {
        var later = row
        later.start = "23:58"
        let reorder = PassPlanBatchDiff.compare(previous: [row, later], current: [later, row])
        XCTAssertTrue(reorder.isEmpty)
        XCTAssertEqual(reorder.unchangedCount, 2)
        var edited = later
        edited.end = "00:07"
        edited.emergencyBadge = true
        let diff = PassPlanBatchDiff.compare(previous: [row, later], current: [edited, row])
        XCTAssertEqual(diff.unchangedCount, 1)
        XCTAssertEqual(diff.modified.first?.before, later)
        XCTAssertEqual(diff.modified.first?.changedFields, ["应急标记", "结束时间"])
    }

    func testTerminalStatusesCannotReturnToReminderQueue() {
        let rows = ["已失效", "已撤销", "已过期", "expired", " REVOKED ", "test", "已作废"].map { status in
            var value = row
            value.status = status
            return value
        }
        let batch = DutyPlanner.passes(rows: rows, batchDate: now, now: now)
        XCTAssertTrue(batch.events.isEmpty)
        XCTAssertTrue(DutyExecution.reminderRows(batch, now: now, calendar: cal).isEmpty)
    }

    func testConfirmedWindowIsNotStillListedAsAnOpenHandover() throws {
        let batch = DutyPlanner.passes(rows: [row], batchDate: now, now: now)
        let item = try XCTUnwrap(DutyExecution.items(batch, reports: [:], now: now).first)
        let value = try XCTUnwrap(DutyExecution.Report(outcome: .confirmed, note: "private", recordedAt: now))
        let confirmed = DutyExecution.items(batch, reports: [item.key: value], now: now)
        let text = try XCTUnwrap(DutyExecution.handover(confirmed, from: now.addingTimeInterval(-600),
                                                      until: now.addingTimeInterval(900), now: now, calendar: cal))
        XCTAssertTrue(text.contains("已由本人确认"))
        XCTAssertFalse(text.contains("private"))
        XCTAssertFalse(text.contains("待跟进"))
    }
}
