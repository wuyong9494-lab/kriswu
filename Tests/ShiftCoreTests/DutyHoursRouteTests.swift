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

    func testReadbackKeepsVerifiedZeroAdditionsAndReviewAfterRestart() throws {
        var task = file(nil)
        let person = task.participants[0]
        var member = DutyHoursCollection.Submission(ref: "a", version: 2, submittedAt: 15, returned: false,
                                                    values: [[21], [0]], addedCount: 1, extrasBox: "fixture")
        member.changes = .init(departure: "2026-12-25", additions: [
            .init(code: "P2", title: "项目乙", start: "", end: "")])
        let report = DutyHoursCollection.Status(id: task.id, deadline: 650, closed: true, members: [member], enhanced: true)
        try task.receive(report)
        try task.setReviewed(true, for: person, version: 2)
        let marks = task.reviewMarks
        let before = task
        try task.acceptWeChatTransfer(report)
        let current = try saved(task)
        XCTAssertEqual(current.useWeChat, true)
        XCTAssertEqual(current.migratedToWeChat, true)
        XCTAssertEqual(current.id, before.id)
        XCTAssertEqual(current.digest, before.digest)
        XCTAssertEqual(current.participants, before.participants)
        XCTAssertEqual(current.reviewMarks, marks)
        XCTAssertTrue(current.isReviewed(person))
        XCTAssertEqual(current.submission(person), member)
        XCTAssertEqual(current.departure(person), "2026-12-25")
        XCTAssertFalse(current.matchesForExport(before))
        XCTAssertThrowsError(try task.acceptWeChatTransfer(report))
    }

    func testTransferRejectsMissingOrAlteredRepliesWithoutChangingSource() throws {
        var task = file(false)
        let original = DutyHoursCollection.Submission(ref: "a", version: 2, submittedAt: 10, returned: false, values: [[20]])
        let report = DutyHoursCollection.Status(id: task.id, deadline: 650, closed: true, members: [original])
        try task.receive(report)
        try task.setReviewed(true, for: task.participants[0], version: 2)
        let source = task
        let badMembers: [DutyHoursCollection.Submission] = [
            .init(ref: "b", version: 2, submittedAt: 10, returned: false, values: [[20]]),
            .init(ref: "a", version: 2, submittedAt: 10, returned: false, values: [[0]]),
            .init(ref: "a", version: 2, submittedAt: 10, returned: true, values: [[20]]),
            .init(ref: "a", version: 2, submittedAt: 11, returned: false, values: [[20]]),
            .init(ref: "a", version: 1, submittedAt: 10, returned: false, values: [[20]]),
            .init(ref: "a", version: 3, submittedAt: 0, returned: false, values: nil),
            .init(ref: "a", version: 3, submittedAt: 9, returned: false, values: [[20]])
        ]
        var invalid = badMembers.map {
            DutyHoursCollection.Status(id: task.id, deadline: 650, closed: true, members: [$0])
        }
        invalid += [.init(id: task.id, deadline: 650, closed: true, members: []),
                    .init(id: "different", deadline: 650, closed: true, members: [original]),
                    .init(id: task.id, deadline: 650, closed: false, members: [original]),
                    .init(id: task.id, deadline: 600, closed: true, members: [original])]
        for bad in invalid {
            XCTAssertThrowsError(try task.acceptWeChatTransfer(bad))
            XCTAssertEqual(task.useWeChat, false)
            XCTAssertNil(task.migratedToWeChat)
            XCTAssertTrue(task.matchesForExport(source))
            XCTAssertEqual(task.lastSync, source.lastSync)
        }
        try task.acceptWeChatTransfer(report)
        XCTAssertEqual(task.useWeChat, true)
    }

    func testTransferAcceptsNewerServerRevisionAndPreservesReturns() throws {
        var task = file(nil)
        let person = task.participants[0]
        let old = DutyHoursCollection.Submission(ref: "a", version: 1, submittedAt: 10, returned: false, values: [[20]])
        try task.receive(.init(id: task.id, deadline: 500, closed: false, members: [old]))
        try task.setReviewed(true, for: person, version: 1)
        let returned = DutyHoursCollection.Submission(ref: "a", version: 2, submittedAt: 10, returned: true, values: [[20]])
        try task.acceptWeChatTransfer(.init(id: task.id, deadline: 650, closed: false, members: [returned]))
        let restored = try saved(task)
        XCTAssertEqual(restored.submission(person), returned)
        XCTAssertEqual(restored.count, 0)
        XCTAssertNil(restored.reviewMarks)
        XCTAssertEqual(restored.status?.deadline, 650)
        XCTAssertEqual(restored.useWeChat, true)
        var unconfirmed = file(nil)
        try unconfirmed.acceptWeChatTransfer(.init(id: task.id, deadline: 650, closed: false, members: [old]))
        XCTAssertEqual(unconfirmed.count, 1)
    }
}
