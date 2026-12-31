import XCTest
@testable import ShiftCore

final class DutyWorkloadRankingTests: XCTestCase {
    private func person(_ name: String, factor: Int = 1) -> PersonWorkload {
        PersonWorkload(name: name, dutyDays: factor, dutyRestDays: 2 * factor, regularDays: 3 * factor,
                       offDays: 4 * factor, holidayDays: 5 * factor, tripDays: 6 * factor,
                       holidayWorkedDays: 7 * factor, posts: ["组A": factor],
                       unassignedDays: 8 * factor, attendanceDays: 9 * factor, blankWorkDays: 10 * factor)
    }

    func testMetricLabelsAndExistingCounters() {
        let values: [Int?] = [12, 21, 1, 7, 3, 10, 2, 6, 4, 5, 9, 8, -2, nil]
        XCTAssertEqual(DutyWorkloadMetric.allCases.map(\.id),
                       ["工作量", "上班天数", "遥测", "节假日上班", "日常", "没排岗位", "值班调休",
                        "出差", "休息", "节假日放假", "上班未计工作量", "未排班", "待休", "姓名"])
        XCTAssertEqual(DutyWorkloadMetric.allCases.map { $0.value(person("张"), rest: ["张": -2]) }, values)
        XCTAssertNil(DutyWorkloadMetric.rest.value(person("张"), rest: [:]))
    }

    func testEveryNumericMetricHonorsDirectionWithNameAscendingForTies() {
        let rows = [person("张"), person("王", factor: 2), person("李"), person("陈", factor: 0)]
        let rest = ["张": 1, "李": 1, "王": 2, "陈": 0]
        for metric in DutyWorkloadMetric.allCases where metric != .name {
            XCTAssertEqual(metric.ranked(rows, rest: rest, ascending: true).map(\.name), ["陈", "李", "张", "王"], metric.rawValue)
            XCTAssertEqual(metric.ranked(rows, rest: rest, ascending: false).map(\.name), ["王", "李", "张", "陈"], metric.rawValue)
        }
    }

    func testUnknownRestAlwaysLastAfterZeroAndNegativeValues() {
        let rows = ["赵", "陈", "王", "张", "李"].map { person($0) }
        let rest = ["王": 0, "张": -2, "李": 3]
        XCTAssertEqual(DutyWorkloadMetric.rest.ranked(rows, rest: rest, ascending: true).map(\.name), ["张", "王", "李", "陈", "赵"])
        XCTAssertEqual(DutyWorkloadMetric.rest.ranked(rows, rest: rest, ascending: false).map(\.name), ["李", "王", "张", "陈", "赵"])
    }

    func testChineseNameAndFilteredSubsetPreserveOriginalRows() {
        let rows = [person("张", factor: 0), person("陈"), person("王", factor: 2), person("李")]
        let subset = rows.filter { $0.name != "陈" }
        let rest = ["陈": 7, "张": -1]
        XCTAssertEqual(DutyWorkloadMetric.name.ranked(subset, rest: rest, ascending: true), [rows[3], rows[2], rows[0]])
        XCTAssertEqual(DutyWorkloadMetric.name.ranked(subset, rest: rest, ascending: false), [rows[0], rows[2], rows[3]])
        XCTAssertEqual(DutyWorkloadMetric.rest.ranked(subset, rest: rest, ascending: true), [rows[0], rows[3], rows[2]])
        XCTAssertEqual(subset, [rows[0], rows[2], rows[3]])
        XCTAssertTrue(DutyWorkloadMetric.work.ranked([], rest: rest, ascending: false).isEmpty)
    }

    func testPostSortingCountsOnlySelectedPostAndTreatsMissingAsZero() {
        var missing = person("陈", factor: 3)
        missing.posts = ["组B": 3]
        let rows = [person("张"), missing, person("王", factor: 0), person("李")]
        XCTAssertEqual(DutyWorkloadMetric.rankedByPost("组A", people: rows, ascending: true).map(\.name),
                       ["陈", "王", "李", "张"])
        XCTAssertEqual(DutyWorkloadMetric.rankedByPost("组A", people: rows, ascending: false).map(\.name),
                       ["李", "张", "陈", "王"])
        XCTAssertEqual(DutyWorkloadMetric.rankedByPost("组B", people: rows, ascending: false).first, missing)
        XCTAssertNil(rows[1].posts["组A"])
    }
}
