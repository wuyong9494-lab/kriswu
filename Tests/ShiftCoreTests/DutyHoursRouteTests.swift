import XCTest
@testable import ShiftCore

final class DutyHoursRouteTests: XCTestCase {
    private func file(_ flag: Bool?) -> DutyHoursCollection {
        let invitation = DutyHoursCollection.Invitation(
            id: String(repeating: "a", count: 32), months: [.init(key: "2026-12", days: 21)],
            deadline: 500, members: [])
        return DutyHoursCollection(invitation: invitation,
            participants: [.init(id: "a", name: "甲", employeeID: "01", rows: [4])],
            created: Date(timeIntervalSince1970: 0), digest: "sample", originalName: "sample.xlsx",
            useWeChat: flag)
    }

    private func saved(_ task: DutyHoursCollection) throws -> DutyHoursCollection {
        let data = try JSONEncoder().encode(task)
        return try JSONDecoder().decode(DutyHoursCollection.self, from: data).restored()
    }

    func testUnconfirmedCreateRetainsRouteAcrossRestartWithoutChangingInvitation() throws {
        let legacy = file(nil)
        let current = file(true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let oldObject = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(legacy)) as? [String: Any])
        XCTAssertNil(oldObject["useWeChat"])
        XCTAssertNil(try saved(legacy).useWeChat)
        XCTAssertEqual(try saved(file(false)).useWeChat, false)
        let restored = try saved(current)
        XCTAssertEqual(restored.useWeChat, true)
        XCTAssertNil(restored.status)
        XCTAssertEqual(try encoder.encode(legacy.invitation), try encoder.encode(restored.invitation))
    }

    func testRouteIsPartOfExportIdentityAndSurvivesStatusUpdates() throws {
        var legacy = file(nil), chat = file(true), explicitLegacy = file(false)
        let report = DutyHoursCollection.Status(id: chat.id, deadline: 500, closed: true, members: [
            .init(ref: "a", version: 1, submittedAt: 1, returned: false, values: [[21]])
        ])
        try legacy.receive(report)
        try chat.receive(report)
        try explicitLegacy.receive(report)
        let restored = try saved(chat)
        XCTAssertTrue(restored.matchesForExport(chat))
        XCTAssertFalse(restored.matchesForExport(legacy))
        XCTAssertTrue(explicitLegacy.matchesForExport(legacy))
        XCTAssertEqual(restored.useWeChat, true)
    }
}
