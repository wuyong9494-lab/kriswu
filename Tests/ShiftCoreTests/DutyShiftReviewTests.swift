import XCTest
@testable import ShiftCore

final class DutyShiftReviewTests: XCTestCase {
    private let shiftDay = DayKey(year: 2026, month: 12, day: 31)
    private let cal = Calendar.dayMath
    private var start: Date { shiftDay.date(calendar: cal, hour: 8, minute: 30) }
    private var end: Date { start.addingTimeInterval(86400) }
    private var window: DutyWorkbench.Window {
        .init(day: shiftDay, label: "遥测", start: start, end: end)
    }
    private var row: PassPlanRow {
        .init(orbit: "012", satellite: "A", station: "TEST", start: "23:55", end: "00:06")
    }
    private func snapshot(_ created: Date, _ rows: [PassPlanRow], owner: String = "me") -> PassPlanBatchSnapshot {
        .init(createdAt: created, label: "快照", rows: rows,
              executionOwner: owner, importedAt: start.addingTimeInterval(-60))
    }
    private func make(_ history: [PassPlanBatchSnapshot], now: Date? = nil,
                      reports: [String: DutyExecution.Report]? = [:], edits: [RosterEdit] = [],
                      draft: Date? = nil) throws -> DutyShiftReview {
        try XCTUnwrap(DutyShiftReview(window: window, now: now ?? end, owner: "me", history: history, reports: reports,
                                      personalChanges: edits, draftDate: draft, calendar: cal))
    }

    func testCrossYearPlaybackAndExactShiftBoundaries() throws {
        var next = row
        next.start = "2027-01-01 08:30"
        next.end = "08:35"
        var earlier = row
        earlier.start = "08:23"
        earlier.end = "08:30"
        let snap = snapshot(start, [row, next, earlier])
        let replay = try make([snap, snapshot(end, [next])], draft: end)
        XCTAssertLessThan(replay.through, end)
        XCTAssertEqual(replay.versions.count, 1)
        let visible = try XCTUnwrap(replay.version(at: end))
        XCTAssertEqual(visible.items.map(\.pass.row), [row])
        XCTAssertEqual(visible.items.first?.pass.end, shiftDay.adding(days: 1, calendar: cal).date(calendar: cal, hour: 0, minute: 6))
        XCTAssertEqual(replay.events.map(\.kind), [.version])
        XCTAssertEqual(replay.marks, [start, replay.through])
    }

    func testActiveScopeOnlyAndOnlySavedEvidence() throws {
        let first = snapshot(start.addingTimeInterval(-2), [row])
        var changed = row
        changed.orbit = "013"
        let later = snapshot(start.addingTimeInterval(45), [changed])
        let future = snapshot(start.addingTimeInterval(88), [row])
        let wrong = snapshot(start.addingTimeInterval(52), [row], owner: "other")
        var broken = snapshot(start, [row])
        broken.importedAt = nil
        let replay = try make([broken, future, wrong, later, first, later], now: start.addingTimeInterval(60))
        XCTAssertEqual(replay.versions.map(\.id), [later.id, first.id])
        XCTAssertEqual(replay.skippedVersions, 1)
        XCTAssertEqual(replay.version(at: start)?.id, first.id)
        XCTAssertEqual(replay.version(at: later.createdAt)?.id, later.id)
        XCTAssertEqual(replay.version(at: future.createdAt)?.id, later.id)
        XCTAssertNil(replay.version(at: first.createdAt))
        XCTAssertTrue(replay.versions[0].visibleItems(at: start).isEmpty)
        XCTAssertNil(DutyShiftReview(window: window, now: start, owner: "", history: [first], reports: [:],
                                     personalChanges: [], draftDate: nil, calendar: cal))
        XCTAssertNil(DutyShiftReview(window: window, now: start.addingTimeInterval(-1), owner: "me",
                                     history: [first], reports: [:], personalChanges: [], draftDate: nil, calendar: cal))
    }

    func testRecordedResultIsNotVisibleBeforeItWasWrittenOrAfterChangedPlan() throws {
        var moved = row
        moved.end = "00:12"
        let first = snapshot(start, [row])
        let key = try XCTUnwrap(make([first]).versions.first?.items.first?.key)
        let recorded = end.addingTimeInterval(-3600)
        let result = try XCTUnwrap(DutyExecution.Report(outcome: .confirmed, note: "本人确认", recordedAt: recorded))
        let second = snapshot(start.addingTimeInterval(30), [row])
        let third = snapshot(recorded.addingTimeInterval(1), [moved])
        let replay = try make([first, second, third], reports: [key: result])
        let previous = try XCTUnwrap(replay.version(at: recorded))
        XCTAssertNil(previous.visibleItems(at: recorded.addingTimeInterval(-1)).first?.report)
        XCTAssertEqual(previous.visibleItems(at: recorded).first?.report, result)
        XCTAssertNil(replay.version(at: third.createdAt)?.items.first?.report)
        XCTAssertEqual(replay.events.filter { $0.kind == .confirmed }.count, 1)
        XCTAssertFalse(replay.events.contains { $0.detail.contains("本人确认") })
        XCTAssertEqual(replay.events.first { $0.kind == .confirmed }?.versionID, second.id)
        let past = try make([first], now: recorded.addingTimeInterval(-1), reports: [key: result])
        XCTAssertFalse(past.events.contains { $0.kind == .confirmed })
        XCTAssertNil(past.versions.first?.items.first?.report)
    }

    func testCancelledLastPassDoesNotReviveOlderVersion() throws {
        var cancelled = row
        cancelled.status = "已取消"
        let old = snapshot(start.addingTimeInterval(-30), [row])
        let revision = snapshot(start.addingTimeInterval(-5), [cancelled])
        let replay = try make([revision, old])
        XCTAssertEqual(replay.version(at: start)?.id, revision.id)
        XCTAssertTrue(try XCTUnwrap(replay.version(at: start)).items.isEmpty)
        XCTAssertEqual(replay.versions.last?.items.count, 1)
    }

    func testOnlyKnownEventsAndNoFakeEmptyStateWhenLocked() throws {
        func edit(_ stamp: Date) -> RosterEdit {
            RosterEdit(at: stamp, day: shiftDay, name: "本人", old: "A", new: "B", source: "本机")
        }
        let draft = start.addingTimeInterval(45)
        let replay = try make([], reports: nil, edits: [edit(start), edit(end), edit(start.addingTimeInterval(-2))], draft: draft)
        XCTAssertFalse(replay.ledgerAvailable)
        XCTAssertEqual(replay.events.map(\.kind), [.assignment, .draft])
        XCTAssertEqual(replay.marks, [start, draft, replay.through])
        XCTAssertNil(replay.version(at: draft))
    }

    func testFiltersReconcileRowsIncludingUnmatchedDuplicateAndUnplacedTimes() throws {
        var missing = row, cancelled = row, duplicate = row
        missing.start = "bad"
        cancelled.status = "已取消"
        duplicate.orbit = "013"
        let snap = snapshot(start, [row, missing, cancelled, duplicate, duplicate])
        let key = try XCTUnwrap(make([snap]).versions.first?.items.first?.key)
        let report = try XCTUnwrap(DutyExecution.Report(outcome: .issue, note: "待复核", recordedAt: start))
        let replay = try make([snap], reports: [key: report])
        let latest = try XCTUnwrap(replay.version(at: start))
        XCTAssertEqual(latest.missingStart, 1)
        XCTAssertEqual(latest.items.count, 3)
        XCTAssertEqual(DutyShiftReview.Filter.allCases.map { category in
            latest.visibleItems(at: start).filter { category.includes($0, at: start) }.count
        }, [3, 0, 1, 2])
    }
}
