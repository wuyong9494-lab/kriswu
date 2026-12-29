import XCTest
@testable import ShiftCore

final class DutyHoursAccessTests: XCTestCase {
    private var member: WeeklyProfile {
        var profile = WeeklyProfile(id: 10, userID: "dept-member", displayName: "成员", role: .member,
                                    groupID: nil, managedGroupIDs: [], active: true, approved: true)
        profile.usesServerRolesOnly = true
        return profile
    }

    private func permitted(_ profile: WeeklyProfile?, admin: Bool = true, internalUser: Bool = true,
                           demo: Bool = false, connected: Bool = true, expired: Bool = false) -> String? {
        WeeklyPermissions.hoursDepartmentID(appAdministrator: admin, internalAccount: internalUser, demo: demo,
            signedInToDepartment: connected, needsLogin: expired, profile: profile)
    }

    func testAdministratorNeedsApprovedDepartmentMembershipButNotDepartmentLeadership() {
        XCTAssertEqual(permitted(member), "dept-member")
        var chief = member
        chief.role = .chief
        XCTAssertNil(permitted(chief, admin: false))
        XCTAssertNil(permitted(member, admin: false))
        XCTAssertNil(permitted(member, internalUser: false))
        XCTAssertNil(permitted(member, demo: true))
    }

    func testMissingExpiredAndLocalProfilesStayLocked() {
        XCTAssertNil(permitted(nil))
        XCTAssertNil(permitted(member, connected: false))
        XCTAssertNil(permitted(member, expired: true))
        var local = member
        local.usesServerRolesOnly = false
        XCTAssertNil(permitted(local))
        local = member
        local.userID = "  "
        XCTAssertNil(permitted(local))
    }

    func testRevokedMembershipEvenForDepartmentChief() {
        var chief = member
        chief.role = .chief
        chief.approved = false
        XCTAssertNil(permitted(chief))
        chief.approved = true
        chief.active = false
        XCTAssertNil(permitted(chief))
        chief.active = true
        chief.deleted = true
        XCTAssertNil(permitted(chief))
    }
}
