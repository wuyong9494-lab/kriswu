import Foundation
import XCTest
@testable import ShiftCore

final class SatOpsPayloadTests: XCTestCase {
    private typealias Row = [String: Any]

    private func member(_ role: String = "member") -> Row {
        ["user_id": "19", "id": "7", "display_name": "同名员工", "role": role,
         "active": 1, "approved": true, "deleted": false, "group_id": 3, "managed_group_ids": [2, "4"]]
    }

    private func bootstrap(profile: Row? = nil) -> Row {
        ["session": ["user": ["id": 19, "must_change_password": 0]],
         "profiles": [profile ?? member()],
         "groups": [["id": "3", "name": "测试组", "leader_user_id": 19]],
         "works": [["id": "21", "owner_id": 19, "week_key": "2026-W52", "group_id": 3,
                    "title": "工作项", "item_type": "work", "description": NSNull(), "priority": "high",
                    "progress": "70", "status": "in_progress", "meeting_id": "5", "carried_from": 8,
                    "created_by": 12, "planned_date": "2026-12-27T00:00:00Z", "completed_date": ""] as Row],
         "meetings": [["id": 5, "week_key": "2026-W52", "host_user_id": 19, "notes": NSNull()] as Row],
         "logs": [["actor_id": 19, "action": "更新工作", "actor_name": "测试用户"] as Row]]
    }

    private func data(_ row: Row) throws -> Data { try JSONSerialization.data(withJSONObject: row) }
    private func decode(_ row: Row) throws -> WeeklyPlannerSnapshot { try SatOpsPayload.decodeBootstrap(data(row)) }
    private func expect(_ error: SatOpsPayloadError, _ row: Row, line: UInt = #line) {
        XCTAssertThrowsError(try decode(row), line: line) { XCTAssertEqual($0 as? SatOpsPayloadError, error, line: line) }
    }

    func testLoginAndBootstrapHaveDifferentSessionEnvelopes() throws {
        let login: Row = ["user": ["id": "staff-15", "must_change_password": "1"]]
        XCTAssertEqual(try SatOpsPayload.userID(data(login)), "staff-15")
        XCTAssertTrue(try SatOpsPayload.mustChangePassword(data(login)))
        XCTAssertFalse(try SatOpsPayload.mustChangePassword(data(["user": ["id": 19]])))
        expect(.passwordChangeRequired, ["session": login])
        XCTAssertThrowsError(try SatOpsPayload.decodeBootstrap(data(["session": login]), expectedUserID: "different")) {
            XCTAssertEqual($0 as? SatOpsPayloadError, .unauthenticated)
        }
        XCTAssertEqual(try SatOpsPayload.decodeBootstrap(data(bootstrap()), expectedUserID: "19").currentUserID, "19")
        for invalid in [["user": NSNull()] as Row, ["user": ["id": ""]], [:]] {
            XCTAssertThrowsError(try SatOpsPayload.userID(data(invalid))) {
                XCTAssertEqual($0 as? SatOpsPayloadError, .unauthenticated)
            }
            XCTAssertThrowsError(try SatOpsPayload.mustChangePassword(data(invalid))) {
                XCTAssertEqual($0 as? SatOpsPayloadError, .unauthenticated)
            }
            expect(.unauthenticated, ["session": invalid])
        }
        XCTAssertThrowsError(try SatOpsPayload.userID(data(["user": ["id": true]])))
        XCTAssertThrowsError(try SatOpsPayload.mustChangePassword(data(["user": ["id": "1", "must_change_password": "maybe"]])))
    }

    func testBootstrapPreservesForeignKeysAndNulls() throws {
        let snap = try decode(bootstrap())
        XCTAssertEqual(snap.currentUserID, "19")
        XCTAssertEqual(snap.currentProfile?.id, 7)
        XCTAssertEqual(snap.currentProfile?.managedGroupIDs, ["2", "4"])
        XCTAssertEqual(snap.groups.first?.leaderUserID, "19")
        XCTAssertEqual(snap.meetings.first?.hostUserID, "19")
        XCTAssertEqual(snap.logs.first?.actorID, "19")
        let w = try XCTUnwrap(snap.works.first)
        XCTAssertEqual(w.id, 21)
        XCTAssertEqual(w.ownerID, "19")
        XCTAssertEqual(w.createdBy, "12")
        XCTAssertEqual(w.itemType, .work)
        XCTAssertEqual(w.priority, .high)
        XCTAssertEqual(w.progress, 70)
        XCTAssertEqual(w.plannedDate, "2026-12-27")
        XCTAssertNil(w.completedDate)
        XCTAssertNil(w.description)
        XCTAssertEqual(w.meetingID, 5)
        XCTAssertEqual(w.carriedFrom, 8)
        XCTAssertEqual(snap.groupName(for: w.groupID), "测试组")
    }

    func testMissingTablesAndAmbiguousRowsCannotReplaceExistingData() throws {
        for key in ["groups", "profiles", "works", "meetings", "logs"] {
            var input = bootstrap()
            let rows = try XCTUnwrap(input[key] as? [Row])
            input.removeValue(forKey: key)
            expect(.malformed, input)
            var copy = rows[0]
            copy["id"] = "3"
            input[key] = [copy, copy]
            expect(.malformed, input)
        }
        var input = bootstrap()
        var duplicate = member("admin")
        duplicate["id"] = 8
        duplicate["user_id"] = 19
        input["profiles"] = [member(), duplicate]
        expect(.malformed, input)
        input = bootstrap()
        input["session"] = ["user": ["id": 99]]
        expect(.unauthenticated, input)
        XCTAssertThrowsError(try SatOpsPayload.decodeBootstrap(Data("<html/>".utf8))) {
            XCTAssertEqual($0 as? SatOpsPayloadError, .malformed)
        }
    }

    func testNoFallbackForEditableResourceIDs() throws {
        for value: Any in [NSNull(), false, 0, 2.5, "too-large", "01"] {
            var input = bootstrap()
            var work = try XCTUnwrap((input["works"] as? [Row])?.first)
            work["id"] = value
            input["works"] = [work]
            expect(.malformed, input)
        }
    }

    func testNoActiveDataForDisabledOrPendingUser() throws {
        var row = member("admin")
        row["active"] = false
        expect(.unauthenticated, bootstrap(profile: row))
        row["active"] = true
        row["deleted"] = "1"
        expect(.unauthenticated, bootstrap(profile: row))
        row["deleted"] = false
        row["approved"] = false
        let snap = try decode(bootstrap(profile: row))
        XCTAssertTrue(snap.works.isEmpty && snap.logs.isEmpty && snap.groups.isEmpty && snap.meetings.isEmpty)
        XCTAssertEqual(snap.currentProfile?.approved, false)
        XCTAssertFalse(WeeklyPermissions.canManageSettings(me: snap.currentProfile))
        XCTAssertFalse(WeeklyPermissions.canRemoveMember(me: snap.currentProfile))
    }

    func testDisplayNameNeverConfersSatOpsPrivilegesEvenAfterCaching() throws {
        var row = member()
        row["display_name"] = "吴庸"
        row["usesServerRolesOnly"] = false
        let original = try decode(bootstrap(profile: row))
        let cached = try JSONDecoder().decode(WeeklyPlannerSnapshot.self, from: JSONEncoder().encode(original))
        for snapshot in [original, cached] {
            let me = try XCTUnwrap(snapshot.currentProfile)
            var work = try XCTUnwrap(snapshot.works.first)
            XCTAssertFalse(WeeklyPermissions.isPrivilegedOwner(me))
            XCTAssertTrue(WeeklyPermissions.canEditWork(me: me, work: work))
            work.ownerID = "other"
            XCTAssertFalse(WeeklyPermissions.canEditWork(me: me, work: work))
            XCTAssertFalse(WeeklyPermissions.canAddForOthers(me: me))
            XCTAssertFalse(WeeklyPermissions.canManageSettings(me: me))
            XCTAssertFalse(WeeklyPermissions.canRemoveMember(me: me))
        }
    }

    func testDirectorScopesAndLeaderMembershipArePreserved() throws {
        var row = member("director")
        let snap = try decode(bootstrap(profile: row))
        var work = try XCTUnwrap(snap.works.first)
        work.ownerID = "another"
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: snap.currentProfile, work: work))
        let leader = try decode(bootstrap(profile: member("leader"))).currentProfile
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: leader, work: work))
        work.groupID = "4"
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: snap.currentProfile, work: work))
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: leader, work: work))
        work.groupID = "6"
        XCTAssertFalse(WeeklyPermissions.canEditWork(me: leader, work: work))
        XCTAssertTrue(WeeklyPermissions.canManageSettings(me: snap.currentProfile))
        XCTAssertFalse(WeeklyPermissions.canRemoveMember(me: snap.currentProfile))
        row["managed_group_ids"] = [] as [String]
        let unscoped = try decode(bootstrap(profile: row)).currentProfile
        XCTAssertTrue(WeeklyPermissions.canEditWork(me: unscoped, work: work))
        row["managed_group_ids"] = [2, NSNull()] as [Any]
        expect(.malformed, bootstrap(profile: row))
        row["managed_group_ids"] = nil
        expect(.malformed, bootstrap(profile: row))
    }
}
