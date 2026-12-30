import XCTest
@testable import ShiftCore

final class DutyOverviewTests: XCTestCase {
    func testWeeksAreMondayBasedAcrossYearAndMonthChanges() throws {
        let day = try XCTUnwrap(DayKey(string: "2027-01-03"))
        let week = DutyCalendarMode.week.days(containing: day, calendar: .dayMath)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.first?.description, "2026-12-28")
        XCTAssertEqual(week.last, day)
        XCTAssertEqual(DutyCalendarMode.week.days(containing: week[0], calendar: .dayMath), week)
        let feb = try XCTUnwrap(DayKey(string: "2028-02-29"))
        for mode in [DutyCalendarMode.timeline, .month] {
            XCTAssertEqual(mode.days(containing: feb, calendar: .dayMath).count, 29)
        }
    }

    func testOrderSurvivesMissingOrDuplicatedShortcuts() {
        XCTAssertEqual(DutyShortcut.read(""), DutyShortcut.allCases)
        let reset = DutyShortcut.read("all,swap,swap,unknown,department")
        XCTAssertEqual(Set(reset), Set(DutyShortcut.allCases))
        XCTAssertEqual(reset.first, .all)
        XCTAssertEqual(reset.count, DutyShortcut.allCases.count)
    }

    func testQuarterDoesNotTurnMissingMonthsIntoZeroes() {
        let result = DutyPeriodTotals.quarters(from: [
            .init(id: 1, work: 0, telemetry: 0, covered: 5), .init(id: 2, work: 4, telemetry: 1, covered: 6),
            .init(id: 6, work: 0, telemetry: 0, covered: 0), .init(id: 12, work: 3, telemetry: 0, covered: 4)
        ])
        XCTAssertEqual(result, [.init(id: 1, work: 4, telemetry: 1, covered: 11), .init(id: 4, work: 3, telemetry: 0, covered: 4)])
    }

    func testWeatherRejectsStaleFutureAndInvalidObservations() throws {
        let value = try JSONDecoder().decode(DutyCityConditions.self, from: Data(#"{"current":{"temperature_2m":-12.3,"weather_code":71,"time":20000}}"#.utf8))
        XCTAssertEqual(value.summary.label, "雪")
        XCTAssertTrue(value.usable(at: Date(timeIntervalSince1970: 20900)))
        XCTAssertFalse(value.usable(at: Date(timeIntervalSince1970: 30000)))
        XCTAssertFalse(value.usable(at: Date(timeIntervalSince1970: 15000)))
        XCTAssertFalse(DutyCityConditions(current: .init(temperature_2m: 200, weather_code: 0, time: 20000))
            .usable(at: Date(timeIntervalSince1970: 20000)))
    }
}

extension DutyOverviewTests {
    func testStationPositionValidation() throws {
        XCTAssertEqual(DutyStationPosition.parse(latitude: " −12,75 ", longitude: "164.5"),
                       DutyStationPosition(latitude: -12.75, longitude: 164.5))
        XCTAssertNil(DutyStationPosition.parse(latitude: "NaN", longitude: "-180"))
        XCTAssertNil(DutyStationPosition.parse(latitude: "90.1", longitude: "0"))
        XCTAssertNil(DutyStationPosition.parse(latitude: "0", longitude: "-180.001"))
        XCTAssertNil(DutyStationPosition.parse(latitude: "", longitude: "-180"))
    }
}
