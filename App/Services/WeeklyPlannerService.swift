import Foundation

/// Both backends use the same weekly domain objects. The session chooses the
/// transport once, so even a suspended edit can never move to another account.
protocol WeeklyPlannerService: Sendable {
    func fetchSnapshot() async throws -> WeeklyPlannerSnapshot
    func addWork(_ payload: WorkBuddyWorkWritePayload) async throws
    @discardableResult func updateWork(id: Int, patch: WorkBuddyWorkPatch) async throws -> WeeklyWork?
    @discardableResult func updateWork(id: Int, payload: WorkBuddyWorkWritePayload) async throws -> WeeklyWork?
    func deleteWork(id: Int) async throws
    func saveMeeting(weekKey: String, meetingDate: String?, location: String?, hostUserID: String?, notes: String?) async throws
    func addGroup(name: String, description: String?) async throws
    func updateGroup(id: Int, name: String, description: String?) async throws
    func deleteGroup(id: Int) async throws
    func bootstrapProfile(displayName: String, groupID: String?) async throws
    func carryOverWorks(fromWeek: String, toWeek: String) async throws -> Int
    func setMemberProfile(targetUID: String, role: WeeklyRole, groupID: String?, managedGroupIDs: [String]) async throws
    func renameMember(targetUID: String, newName: String) async throws
    func approveMember(targetUID: String, pass: Bool) async throws
    func deleteMember(targetUID: String) async throws
    func restoreMember(targetUID: String) async throws
    func logAction(action: String, target: String, detail: String) async
}

extension WorkBuddyPlannerClient: WeeklyPlannerService {}
