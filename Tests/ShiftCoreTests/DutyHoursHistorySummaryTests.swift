import XCTest
@testable import ShiftCore

final class DutyHoursHistorySummaryTests: XCTestCase {
    typealias TaskFile = DutyHoursCollection
    typealias Summary = DutyHoursHistorySummary

    private func file(_ id: String, _ keys: [String], _ days: [Double]? = nil) throws -> TaskFile {
        let periods = keys.map { DutyHoursWorkbook.Month(key: $0, days: 22) }
        var task = TaskFile(invitation: .init(id: id, months: periods, deadline: 500, members: []),
                            participants: [.init(id: "a", name: "甲", employeeID: "01", rows: [4]),
                                           .init(id: "b", name: "乙", employeeID: "02", rows: [7])],
                            created: Date(), digest: "demo", originalName: "same.xlsx")
        if let days {
            try task.receive(.init(id: id, deadline: 500, closed: false, members: [
                .init(ref: "a", version: 1, submittedAt: 1, returned: false, values: [days]),
                .init(ref: "b", version: 0, submittedAt: 0, returned: false, values: nil)
            ]))
        }
        return task
    }

    func testReminderNeverSchedulesPastOrUnrecognizedOffsets() {
        let now = Date(timeIntervalSince1970: 123456789)
        let deadline = now.addingTimeInterval(24 * 3600 + 60)
        XCTAssertEqual(DutyHoursBrief.reminderDate(deadline: deadline, hours: 24, now: now), now.addingTimeInterval(60))
        XCTAssertNil(DutyHoursBrief.reminderDate(deadline: deadline, hours: 24, now: now.addingTimeInterval(1)))
        XCTAssertNil(DutyHoursBrief.reminderDate(deadline: deadline, hours: -1, now: now))
        XCTAssertNil(DutyHoursBrief.reminderDate(deadline: deadline, hours: 1, now: deadline))
    }

    func testBriefDistinguishesBlankZeroAndPartialWithoutNamesOrLinks() throws {
        let blank = try file("no-receipt", ["2026-03"])
        let zero = try file("one", ["2026-03"], [0])
        let partial = try file("two", ["2026-03"], [2.05])
        let history = DutyHoursHistory([blank, zero, partial])
        XCTAssertFalse(DutyHoursBrief(task: blank, history: history).report.contains("0 人天"))
        XCTAssertTrue(DutyHoursBrief(task: zero, history: history).report.contains("已报 0 人天"))
        let value = DutyHoursBrief(task: partial, history: history)
        XCTAssertTrue(value.report.contains("2.05 人天"))
        XCTAssertTrue(value.report.contains("待交 1 人"))
        XCTAssertFalse(value.report.contains("上月"))
        XCTAssertFalse(value.report.contains("甲"))
        XCTAssertFalse(value.report.contains("https"))
        XCTAssertNil(value.reminder)
    }

    func testBriefComparesOnlyCompleteSealedUnambiguousMonths() throws {
        var task = try file("t", ["2026-12", "2027-01"])
        let members: [TaskFile.Submission] = ["a","b"].map {
            .init(ref: $0, version: 1, submittedAt: 1, returned: false, values: [[22,22]])
        }
        try task.receive(.init(id: task.id, deadline: 500, closed: true, members: members))
        let value = DutyHoursBrief(task: task, history: DutyHoursHistory([task]))
        XCTAssertTrue(value.report.contains("与上月持平"))
        XCTAssertEqual(value.step, .export)
        let duplicate = try file("d", ["2026-12"], [22])
        XCTAssertFalse(DutyHoursBrief(task: task, history: DutyHoursHistory([task,duplicate])).report.contains("上月"))
    }

    func testColumnOrderYearBoundaryAndExactRounding() throws {
        let task = try file("one", ["2027-01", "2026-01", "2026-11"], [3.75, 0.1, 0.2])
        let history = DutyHoursHistory([task])
        let year = Summary(history, year: "2026")
        XCTAssertEqual(year.months.map(\.id), ["2026-11", "2026-01"])
        XCTAssertEqual(year.months.map(\.reportedHundredths), [20, 10])
        XCTAssertEqual(year.reportedMonths, 2)
        XCTAssertEqual(year.reportedHundredths, 30)
        XCTAssertEqual(Summary(history, year: "2027").reportedHundredths, 375)
        XCTAssertNil(Summary(history, year: "2025").reportedHundredths)
        XCTAssertEqual(history.tasks(in: "2026-01").first?.lastSync, task.lastSync)
    }

    func testConflictingMonthsStaySeparateWithoutHidingOtherColumns() throws {
        let first = try file("first", ["2026-01", "2026-02"], [20, 21])
        let second = try file("second", ["2026-02"], [10])
        let third = try file("third", ["2026-03"])
        let year = Summary(DutyHoursHistory([first, second, third]), year: "2026")
        XCTAssertEqual(year.months.map(\.state), [
            .unsynced, .multiple(2), .snapshot(submitted: 1, people: 2, hundredths: 2000)
        ])
        XCTAssertEqual(year.reportedHundredths, 2000)
        XCTAssertEqual(year.reportedMonths, 1)
        XCTAssertNil(Summary(DutyHoursHistory([second, second]), year: "2026").reportedHundredths)
    }

    func testZeroReturnedAndUnreadableAreDistinct() throws {
        var task = try file("one", ["2026-11"], [0])
        var year = Summary(DutyHoursHistory([task]), year: "2026")
        XCTAssertEqual(year.reportedHundredths, 0)
        XCTAssertEqual(year.reportedMonths, 1)
        try task.receive(.init(id: task.id, deadline: 500, closed: true, members: [
            .init(ref: "a", version: 2, submittedAt: 2, returned: true, values: [[23]]),
            .init(ref: "b", version: 1, submittedAt: 1, returned: false, values: [[22]], unreadable: true)
        ]))
        year = Summary(DutyHoursHistory([task]), year: "2026")
        XCTAssertEqual(year.months.first?.state, .snapshot(submitted: 0, people: 2, hundredths: 0))
        XCTAssertNil(year.reportedHundredths)
        XCTAssertEqual(year.reportedMonths, 0)
    }

    func testCalendarDistinguishesMissingZeroAndAmbiguousMonths() throws {
        let first = try file("a", ["2026-02","2026-05","2026-12"], [0, 21, 18])
        let second = try file("b", ["2026-05"], [22])
        let year = Summary(DutyHoursHistory([first, second]), year: "2026")
        XCTAssertEqual(year.calendar.count, 12)
        XCTAssertEqual(year.calendar.first?.id, "2026-01")
        XCTAssertEqual(year.calendar.first?.state, .missing)
        XCTAssertEqual(year.calendar[1].reportedHundredths, 0)
        XCTAssertEqual(year.calendar[4].state, .multiple(2))
        XCTAssertEqual(year.calendar.last?.reportedHundredths, 1800)
        XCTAssertEqual(year.reportedMonths, 2)
        XCTAssertEqual(year.reportedHundredths, 1800)
        let empty = Summary(DutyHoursHistory([]), year: "2025")
        XCTAssertTrue(empty.calendar.allSatisfy { $0.state == .missing })
        XCTAssertNil(empty.reportedHundredths)
    }

    func testImportMatchesSelectedMonthWithoutRenamingOrSplittingWorkbook() throws {
        let book = try file("a", ["2027-01","2026-12"])
        XCTAssertTrue(Summary.allowsImport(months: book.months, requested: nil))
        XCTAssertTrue(Summary.allowsImport(months: book.months, requested: "2026-12"))
        XCTAssertTrue(Summary.allowsImport(months: book.months, requested: "2027-01"))
        XCTAssertFalse(Summary.allowsImport(months: book.months, requested: "2027-12"))
        XCTAssertFalse(Summary.allowsImport(months: book.months, requested: "2026-01"))
    }

    func testNextImportRequiresUniqueLatestSealedMonthAndKeepsDecemberBoundary() throws {
        var prior = try file("a", ["2026-12", "2026-11"], [0, 21])
        XCTAssertNil(Summary.nextImportMonth(in: [prior]))
        let status = try XCTUnwrap(prior.status)
        try prior.receive(.init(id: prior.id, deadline: status.deadline, closed: true, members: status.members))
        XCTAssertEqual(Summary.nextImportMonth(in: [prior]), "2027-01")
        let samePeriod = try file("b", ["2026-12"])
        let later = try file("c", ["2027-02"])
        XCTAssertNil(Summary.nextImportMonth(in: [prior, samePeriod]))
        XCTAssertNil(Summary.nextImportMonth(in: [later, prior]))
        XCTAssertNil(Summary.nextImportMonth(in: []))
        var last = try file("d", ["2099-12"], [0])
        let lastStatus = try XCTUnwrap(last.status)
        try last.receive(.init(id: last.id, deadline: lastStatus.deadline, closed: true, members: lastStatus.members))
        XCTAssertNil(Summary.nextImportMonth(in: [last]))
    }

    func testYearSelectorUsesBeijingTimeAndKeepsOldYearsDiscoverable() throws {
        let boundary = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-31T16:00:00Z"))
        XCTAssertEqual(Summary.currentMonth(at: boundary), "2027-01")
        XCTAssertEqual(Summary.currentMonth(at: boundary.addingTimeInterval(-1)), "2026-12")
        XCTAssertEqual(Summary.yearChoices(known: ["2019", "2026"], selected: "2099", today: boundary),
                       ["2099", "2098", "2028", "2027", "2026", "2019"])
        XCTAssertFalse(Summary.yearChoices(known: [], selected: "2000", today: boundary).contains("1999"))
    }
}

extension DutyHoursHistorySummaryTests {
    func testMonthlyComparisonRequiresTwoReviewedUniqueSnapshots() throws {
        var task = try file("cross", ["2026-12", "2027-01"], [22, 22])
        XCTAssertNil(Summary.comparison(DutyHoursHistory([task]), selected: "2027-01"))
        try task.receive(.init(id: task.id, deadline: 500, closed: true, members: [
            .init(ref: "a", version: 1, submittedAt: 1, returned: false, values: [[22,22]]),
            .init(ref: "b", version: 1, submittedAt: 1, returned: false, values: [[22,0]])
        ]))
        XCTAssertNil(Summary.comparison(DutyHoursHistory([task]), selected: "2027-01"))
        try task.setReviewed(true, for: task.participants[1], version: 1)
        let delta = try XCTUnwrap(Summary.comparison(DutyHoursHistory([task]), selected: "2027-01"))
        XCTAssertEqual(delta.previous, "2026-12")
        XCTAssertEqual(delta.difference, -2200)
        XCTAssertTrue(delta.sameRoster)
        XCTAssertNil(Summary.comparison(DutyHoursHistory([task, task]), selected: "2027-01"))
        XCTAssertNil(Summary.comparison(DutyHoursHistory([task]), selected: "2027-13"))
    }

    func testDeliveryShowsWhyARecordChanged() throws {
        var task = try file("report", ["2027-01"], [22])
        task.rememberDelivery()
        XCTAssertNil(task.revisionReason(task.participants[0]))
        try task.receive(.init(id: task.id, deadline: 500, closed: false, members: [
            .init(ref: "a", version: 2, submittedAt: 2, returned: true, values: [[22]]),
            .init(ref: "b", version: 1, submittedAt: 2, returned: false, values: [[22]])
        ]))
        XCTAssertEqual(task.revisionReason(task.participants[0]), .returned)
        XCTAssertEqual(task.revisionReason(task.participants[1]), .newlySubmitted)
        task.rememberDelivery()
        try task.receive(.init(id: task.id, deadline: 500, closed: false, members: [
            .init(ref: "a", version: 3, submittedAt: 4, returned: false, values: [[21]]),
            .init(ref: "b", version: 1, submittedAt: 2, returned: false, values: [[22]])
        ]))
        XCTAssertEqual(task.revisionReason(task.participants[0]), .resubmitted)
        task.rememberDelivery()
        try task.setReviewed(true, for: task.participants[0], version: 3)
        XCTAssertEqual(task.revisionReason(task.participants[0]), .review)
    }
}
