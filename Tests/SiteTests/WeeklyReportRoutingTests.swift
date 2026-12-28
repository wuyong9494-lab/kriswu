import Foundation
import XCTest
@testable import ShiftReminder

final class WeeklyReportRoutingTests: XCTestCase {
    private struct PreviousPlannerState: Codable {
        var plannerURL: String
        var snapshot: WeeklyPlannerSnapshot
        var lastSync: Date?
        var lastError: String?
        var pushedWeekKey: String?
    }

    func testNewInstallAndUpgradeKeepReportSeparateFromNativeConnection() throws {
        let report = "http://satops.jl1.cn/"
        XCTAssertEqual(WeeklyPlannerState().reportURL?.absoluteString, report)
        for origin in [WeeklyPlannerEndpoint.workBuddyURLString, "https://team.example.org/?sharecode=custom"] {
            let legacy = PreviousPlannerState(plannerURL: origin, snapshot: WeeklyPlannerFormatter.demoSnapshot(),
                                              lastSync: Date(timeIntervalSince1970: 1234),
                                              lastError: nil, pushedWeekKey: "2026-W15")
            var current = try JSONDecoder().decode(WeeklyPlannerState.self, from: JSONEncoder().encode(legacy))
            XCTAssertEqual(current.reportURL?.absoluteString, report)
            XCTAssertNil(current.reportURL?.query)
            XCTAssertEqual(current.nativeConnectionURL, origin)
            XCTAssertEqual(current.snapshot, legacy.snapshot)
            XCTAssertEqual(current.lastSync, legacy.lastSync)
            XCTAssertEqual(current.pushedWeekKey, legacy.pushedWeekKey)

            current.reportURLOverride = "https://custom.example.org/weekly"
            let data = try JSONEncoder().encode(current)
            current = try JSONDecoder().decode(WeeklyPlannerState.self, from: data)
            XCTAssertEqual(current.reportURL?.absoluteString, "https://custom.example.org/weekly")
            XCTAssertEqual(current.nativeConnectionURL, origin)
            current.plannerURL = "https://another.example.org"
            XCTAssertEqual(current.reportURL?.absoluteString, "https://custom.example.org/weekly")
            current.reportURLOverride = nil
            XCTAssertEqual(current.reportURL?.absoluteString, report)
            XCTAssertEqual(current.nativeConnectionURL, "https://another.example.org")
        }
    }

    func testReportPastedIntoLegacyFieldNeverBecomesAnAuthenticationOrigin() {
        let state = WeeklyPlannerState(plannerURL: "http://satops.jl1.cn/?sharecode=legacy")
        XCTAssertEqual(state.nativeConnectionURL, WeeklyPlannerEndpoint.workBuddyURLString)
        XCTAssertEqual(state.reportURL?.absoluteString, "http://satops.jl1.cn/")
    }
}
