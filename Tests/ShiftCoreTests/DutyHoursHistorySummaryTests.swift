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
}
