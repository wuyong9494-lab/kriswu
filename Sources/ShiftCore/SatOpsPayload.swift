import CoreFoundation
import Foundation

public enum SatOpsPayloadError: Error, Equatable {
    case passwordChangeRequired
    case unauthenticated
    case malformed
}

/// SatOps returns its own session and one coherent set of department tables.
/// Never infer a user from a name, array position, or the legacy WorkBuddy cache.
public enum SatOpsPayload {
    private typealias Row = [String: Any]
    private static let invalid = SatOpsPayloadError.malformed

    public static func userID(_ data: Data) throws -> String {
        try session(in: object(data)).id
    }

    public static func mustChangePassword(_ data: Data) throws -> Bool {
        try session(in: object(data)).mustChange
    }

    public static func decodeBootstrap(_ data: Data, expectedUserID: String? = nil) throws -> WeeklyPlannerSnapshot {
        let root = try object(data)
        let auth = try session(in: root["session"])
        if let expectedUserID, auth.id != expectedUserID { throw SatOpsPayloadError.unauthenticated }
        guard !auth.mustChange else { throw SatOpsPayloadError.passwordChangeRequired }

        let profiles = try table(root, "profiles", decode: profile)
        guard Set(profiles.map(\.userID)).count == profiles.count else { throw invalid }
        guard let me = profiles.first(where: { $0.userID == auth.id }), me.active, !me.deleted else {
            throw SatOpsPayloadError.unauthenticated
        }
        guard me.approved else {
            // Only the pending-approval screen may be displayed in this state.
            return WeeklyPlannerSnapshot(profiles: [me], currentUserID: auth.id)
        }
        let groups = try table(root, "groups") { row, _ in
            WeeklyGroup(id: try positiveID(row["id"]), name: try required(row["name"]),
                        description: row["description"] as? String,
                        leaderUserID: try optionalID(row["leader_user_id"]))
        }
        let works = try table(root, "works", decode: work)
        let meetings = try table(root, "meetings") { row, index in
            WeeklyMeeting(id: try displayID(row["id"], index), weekKey: try week(row["week_key"]),
                          meetingDate: date(row["meeting_date"]), location: row["location"] as? String,
                          hostUserID: try optionalID(row["host_user_id"]), notes: row["notes"] as? String)
        }
        guard Set(meetings.map(\.weekKey)).count == meetings.count else { throw invalid }
        let logs = try table(root, "logs") { row, index in
            WeeklyAuditLog(id: try displayID(row["id"], index), actorID: try optionalID(row["actor_id"]) ?? "",
                           actorName: row["actor_name"] as? String, action: try required(row["action"]),
                           target: row["target"] as? String, detail: row["detail"] as? String,
                           createdAt: row["created_at"] as? String ?? "")
        }
        return WeeklyPlannerSnapshot(profiles: profiles, groups: groups, works: works,
                                     meetings: meetings, logs: logs, currentUserID: auth.id)
    }

    private static func object(_ data: Data) throws -> Row {
        guard let row = try? JSONSerialization.jsonObject(with: data) as? Row else { throw invalid }
        return row
    }

    private static func session(in value: Any?) throws -> (id: String, mustChange: Bool) {
        guard let row = value as? Row, let user = row["user"] as? Row,
              let id = try optionalID(user["id"]) else { throw SatOpsPayloadError.unauthenticated }
        return (id, try flag(user["must_change_password"], default: false))
    }

    private static func table<T: Identifiable>(_ root: Row, _ key: String,
                                              decode: (Row, Int) throws -> T) throws -> [T] {
        guard let rows = root[key] as? [Row] else { throw invalid }
        var seen = Set<T.ID>()
        return try rows.enumerated().map { index, row in
            let item = try decode(row, index)
            guard seen.insert(item.id).inserted else { throw invalid }
            return item
        }
    }

    private static func profile(_ row: Row, _ index: Int) throws -> WeeklyProfile {
        guard let uid = try optionalID(row["user_id"]),
              let role = WeeklyRole(rawValue: try required(row["role"])) else { throw invalid }
        let managed: [String]
        if let ids = row["managed_group_ids"] as? [Any] {
            managed = try ids.map { value in
                guard let id = try optionalID(value) else { throw invalid }
                return id
            }
        } else {
            // An explicitly empty list means department-wide access for a director.
            // Do not convert absent or corrupt scopes into that grant.
            guard role != .director, absent(row["managed_group_ids"]) else { throw invalid }
            managed = []
        }
        var member = WeeklyProfile(
            id: try displayID(row["id"], index), userID: uid, displayName: try required(row["display_name"]),
            role: role, groupID: try optionalID(row["group_id"]), managedGroupIDs: managed,
            active: try flag(row["active"], default: false), approved: try flag(row["approved"], default: false),
            deleted: try flag(row["deleted"], default: false), createdAt: row["created_at"] as? String,
            updatedAt: row["updated_at"] as? String)
        member.usesServerRolesOnly = true
        return member
    }

    private static func work(_ row: Row, _: Int) throws -> WeeklyWork {
        guard let owner = try optionalID(row["owner_id"]),
              let type = WeeklyItemType(rawValue: row["item_type"] as? String ?? "plan"),
              let status = WeeklyWorkStatus(rawValue: row["status"] as? String ?? "in_progress"),
              let priority = WeeklyPriority(rawValue: row["priority"] as? String ?? "normal") else { throw invalid }
        let progress = absent(row["progress"]) ? 0 : try integer(row["progress"])
        return WeeklyWork(id: try positiveID(row["id"]), ownerID: owner, ownerName: row["owner_name"] as? String,
                          groupID: try optionalID(row["group_id"]), weekKey: try week(row["week_key"]),
                          itemType: type, title: try required(row["title"]), description: row["description"] as? String,
                          meetingNote: row["meeting_note"] as? String, status: status, plannedDate: date(row["planned_date"]),
                          completedDate: date(row["completed_date"]), progress: min(100, max(0, progress)), priority: priority,
                          carriedFrom: try reference(row["carried_from"]), meetingID: try reference(row["meeting_id"]),
                          createdBy: try optionalID(row["created_by"]), createdAt: row["created_at"] as? String ?? "",
                          updatedAt: row["updated_at"] as? String ?? "")
    }

    private static func date(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return String(text.prefix(10))
    }

    private static func week(_ value: Any?) throws -> String {
        let key = try required(value)
        guard key.utf8.count == 8, key.dropFirst(4).hasPrefix("-W"),
              WeeklyWeek.mondayDate(of: key) != nil else { throw invalid }
        return key
    }

    private static func required(_ value: Any?) throws -> String {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw invalid
        }
        return text
    }

    private static func absent(_ value: Any?) -> Bool { value == nil || value is NSNull }

    private static func flag(_ value: Any?, default fallback: Bool) throws -> Bool {
        if absent(value) { return fallback }
        switch (value as? NSNumber)?.stringValue ?? (value as? String) {
        case "true", "1": return true
        case "false", "0": return false
        default: throw invalid
        }
    }

    private static func integer(_ value: Any?) throws -> Int {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
           let int = Int(number.stringValue) { return int }
        if let text = value as? String, let int = Int(text), String(int) == text { return int }
        throw invalid
    }

    private static func positiveID(_ value: Any?) throws -> Int {
        let id = try integer(value)
        guard id > 0 && id < Int.max else { throw invalid }
        return id
    }

    // These rows use user_id / week_key for edits, or are read-only. Missing
    // presentation IDs get local negative keys, never usable as resource IDs.
    private static func displayID(_ value: Any?, _ index: Int) throws -> Int {
        absent(value) ? -(index + 1) : try positiveID(value)
    }

    private static func reference(_ value: Any?) throws -> Int? {
        absent(value) || (value as? String) == "" ? nil : try positiveID(value)
    }

    private static func optionalID(_ value: Any?) throws -> String? {
        if absent(value) { return nil }
        if let text = value as? String {
            if text.isEmpty { return nil }
            guard text == text.trimmingCharacters(in: .whitespacesAndNewlines),
                  text.rangeOfCharacter(from: .controlCharacters) == nil else { throw invalid }
            return text
        }
        return String(try positiveID(value))
    }
}
