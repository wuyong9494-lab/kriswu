import Foundation

// MARK: - WorkBuddy「部门周工作台」核心领域模型与纯计算引擎

public enum WeeklyRole: String, Codable, CaseIterable, Hashable, Sendable {
    case admin
    case chief
    case director
    case leader
    case member

    public var label: String {
        switch self {
        case .admin: return "管理员"
        case .chief: return "主任"
        case .director: return "副主任"
        case .leader: return "组长"
        case .member: return "员工"
        }
    }

    public var sortRank: Int {
        switch self {
        case .admin: return 0
        case .chief: return 1
        case .director: return 2
        case .leader: return 3
        case .member: return 4
        }
    }

    public var canHostMeeting: Bool {
        self == .chief || self == .director || self == .leader
    }
}

public enum WeeklyWorkStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case inProgress = "in_progress"
    case completed
    case delayed
    case stopped

    public var label: String {
        switch self {
        case .inProgress: return "进行中"
        case .completed: return "已完成"
        case .delayed: return "延期"
        case .stopped: return "停止"
        }
    }
}

public enum WeeklyItemType: String, Codable, CaseIterable, Hashable, Sendable {
    case plan
    case work

    public var shortLabel: String {
        switch self {
        case .plan: return "计划"
        case .work: return "任务"
        }
    }

    public var fullLabel: String {
        switch self {
        case .plan: return "工作计划"
        case .work: return "工作任务"
        }
    }
}

public enum WeeklyPriority: String, Codable, CaseIterable, Hashable, Sendable {
    case high
    case normal
    case low

    public var label: String {
        switch self {
        case .high: return "高"
        case .normal: return "普通"
        case .low: return "低"
        }
    }
}

public struct WeeklyProfile: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var userID: String
    public var displayName: String
    public var role: WeeklyRole
    public var groupID: String?
    public var managedGroupIDs: [String]
    /// SatOps permissions come entirely from the signed-in account and group assignments.
    /// Older, independently stored WorkBuddy snapshots do not have this marker.
    public internal(set) var usesServerRolesOnly = false
    public var active: Bool
    public var approved: Bool
    public var deleted: Bool
    public var createdAt: String?
    public var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case displayName = "display_name"
        case role
        case groupID = "group_id"
        case managedGroupIDs = "managed_group_ids"
        case usesServerRolesOnly
        case active
        case approved
        case deleted
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(id: Int, userID: String, displayName: String, role: WeeklyRole,
                groupID: String? = nil, managedGroupIDs: [String] = [],
                active: Bool = true, approved: Bool = true, deleted: Bool = false,
                createdAt: String? = nil, updatedAt: String? = nil) {
        self.id = id
        self.userID = userID
        self.displayName = displayName
        self.role = role
        self.groupID = groupID
        self.managedGroupIDs = managedGroupIDs
        self.active = active
        self.approved = approved
        self.deleted = deleted
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        userID = try c.decodeIfPresent(String.self, forKey: .userID) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        if let rawRole = try? c.decodeIfPresent(String.self, forKey: .role),
           let parsed = WeeklyRole(rawValue: rawRole) {
            role = parsed
        } else {
            role = .member
        }
        groupID = Self.decodeFlexibleString(from: c, forKey: .groupID)
        if let list = try? c.decodeIfPresent([String].self, forKey: .managedGroupIDs) {
            managedGroupIDs = list
        } else if let ints = try? c.decodeIfPresent([Int].self, forKey: .managedGroupIDs) {
            managedGroupIDs = ints.map(String.init)
        } else {
            managedGroupIDs = []
        }
        usesServerRolesOnly = try c.decodeIfPresent(Bool.self, forKey: .usesServerRolesOnly) ?? false
        active = (try? c.decodeIfPresent(Bool.self, forKey: .active)) ?? true
        approved = (try? c.decodeIfPresent(Bool.self, forKey: .approved)) ?? false
        deleted = (try? c.decodeIfPresent(Bool.self, forKey: .deleted)) ?? false
        createdAt = try? c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
    }

    private static func decodeFlexibleString(from c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> String? {
        if let s = try? c.decodeIfPresent(String.self, forKey: key) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let i = try? c.decodeIfPresent(Int.self, forKey: key) {
            return String(i)
        }
        return nil
    }
}

public struct WeeklyGroup: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var name: String
    public var description: String?
    public var leaderUserID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case description
        case leaderUserID = "leader_user_id"
    }

    public var idString: String { String(id) }

    public init(id: Int, name: String, description: String? = nil, leaderUserID: String? = nil) {
        self.id = id
        self.name = name
        self.description = description
        self.leaderUserID = leaderUserID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? c.decode(Int.self, forKey: .id) {
            self.id = intID
        } else if let strID = try? c.decode(String.self, forKey: .id), let intID = Int(strID) {
            self.id = intID
        } else {
            self.id = 0
        }
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.description = try? c.decodeIfPresent(String.self, forKey: .description)
        self.leaderUserID = try? c.decodeIfPresent(String.self, forKey: .leaderUserID)
    }
}

public struct WeeklyWork: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var ownerID: String
    public var ownerName: String?
    public var groupID: String?
    public var weekKey: String
    public var itemType: WeeklyItemType
    public var title: String
    public var description: String?
    public var meetingNote: String?
    public var status: WeeklyWorkStatus
    public var plannedDate: String?
    public var completedDate: String?
    public var progress: Int
    public var priority: WeeklyPriority
    public var carriedFrom: Int?
    public var meetingID: Int?
    public var createdBy: String?
    public var createdAt: String
    public var updatedAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case ownerID = "owner_id"
        case ownerName = "owner_name"
        case groupID = "group_id"
        case weekKey = "week_key"
        case itemType = "item_type"
        case title
        case description
        case meetingNote = "meeting_note"
        case status
        case plannedDate = "planned_date"
        case completedDate = "completed_date"
        case progress
        case priority
        case carriedFrom = "carried_from"
        case meetingID = "meeting_id"
        case createdBy = "created_by"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(id: Int, ownerID: String, ownerName: String? = nil, groupID: String? = nil,
                weekKey: String, itemType: WeeklyItemType = .plan, title: String,
                description: String? = nil, meetingNote: String? = nil,
                status: WeeklyWorkStatus = .inProgress, plannedDate: String? = nil,
                completedDate: String? = nil, progress: Int = 0, priority: WeeklyPriority = .normal,
                carriedFrom: Int? = nil, meetingID: Int? = nil, createdBy: String? = nil,
                createdAt: String = "", updatedAt: String = "") {
        self.id = id
        self.ownerID = ownerID
        self.ownerName = ownerName
        self.groupID = groupID
        self.weekKey = weekKey
        self.itemType = itemType
        self.title = title
        self.description = description
        self.meetingNote = meetingNote
        self.status = status
        self.plannedDate = plannedDate
        self.completedDate = completedDate
        self.progress = progress
        self.priority = priority
        self.carriedFrom = carriedFrom
        self.meetingID = meetingID
        self.createdBy = createdBy
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        ownerID = try c.decodeIfPresent(String.self, forKey: .ownerID) ?? ""
        ownerName = try? c.decodeIfPresent(String.self, forKey: .ownerName)
        if let s = try? c.decodeIfPresent(String.self, forKey: .groupID) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            groupID = trimmed.isEmpty ? nil : trimmed
        } else if let i = try? c.decodeIfPresent(Int.self, forKey: .groupID) {
            groupID = String(i)
        } else {
            groupID = nil
        }
        weekKey = try c.decodeIfPresent(String.self, forKey: .weekKey) ?? ""
        if let rawType = try? c.decodeIfPresent(String.self, forKey: .itemType),
           let parsed = WeeklyItemType(rawValue: rawType) {
            itemType = parsed
        } else {
            itemType = .plan
        }
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        meetingNote = try? c.decodeIfPresent(String.self, forKey: .meetingNote)
        if let rawStatus = try? c.decodeIfPresent(String.self, forKey: .status),
           let parsed = WeeklyWorkStatus(rawValue: rawStatus) {
            status = parsed
        } else {
            status = .inProgress
        }
        plannedDate = Self.nonEmptyDate(try? c.decodeIfPresent(String.self, forKey: .plannedDate))
        completedDate = Self.nonEmptyDate(try? c.decodeIfPresent(String.self, forKey: .completedDate))
        progress = max(0, min(100, (try? c.decodeIfPresent(Int.self, forKey: .progress)) ?? 0))
        if let rawPriority = try? c.decodeIfPresent(String.self, forKey: .priority),
           let parsed = WeeklyPriority(rawValue: rawPriority) {
            priority = parsed
        } else {
            priority = .normal
        }
        carriedFrom = try? c.decodeIfPresent(Int.self, forKey: .carriedFrom)
        meetingID = try? c.decodeIfPresent(Int.self, forKey: .meetingID)
        createdBy = try? c.decodeIfPresent(String.self, forKey: .createdBy)
        createdAt = (try? c.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
        updatedAt = (try? c.decodeIfPresent(String.self, forKey: .updatedAt)) ?? ""
    }

    private static func nonEmptyDate(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t.count >= 10 ? String(t.prefix(10)) : t
    }
}

public struct WeeklyMeeting: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var weekKey: String
    public var meetingDate: String?
    public var location: String?
    public var hostUserID: String?
    public var notes: String?

    enum CodingKeys: String, CodingKey {
        case id
        case weekKey = "week_key"
        case meetingDate = "meeting_date"
        case location
        case hostUserID = "host_user_id"
        case notes
    }

    public init(id: Int = 0, weekKey: String, meetingDate: String? = nil,
                location: String? = nil, hostUserID: String? = nil, notes: String? = nil) {
        self.id = id
        self.weekKey = weekKey
        self.meetingDate = meetingDate
        self.location = location
        self.hostUserID = hostUserID
        self.notes = notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let intID = try? c.decode(Int.self, forKey: .id) {
            self.id = intID
        } else if let strID = try? c.decode(String.self, forKey: .id), let intID = Int(strID) {
            self.id = intID
        } else {
            self.id = 0
        }
        self.weekKey = (try? c.decodeIfPresent(String.self, forKey: .weekKey)) ?? ""
        self.meetingDate = try? c.decodeIfPresent(String.self, forKey: .meetingDate)
        self.location = try? c.decodeIfPresent(String.self, forKey: .location)
        self.hostUserID = try? c.decodeIfPresent(String.self, forKey: .hostUserID)
        self.notes = try? c.decodeIfPresent(String.self, forKey: .notes)
    }
}

public struct WeeklyAuditLog: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var actorID: String
    public var actorName: String?
    public var action: String
    public var target: String?
    public var detail: String?
    public var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case actorID = "actor_id"
        case actorName = "actor_name"
        case action
        case target
        case detail
        case createdAt = "created_at"
    }

    public init(id: Int, actorID: String, actorName: String? = nil, action: String,
                target: String? = nil, detail: String? = nil, createdAt: String = "") {
        self.id = id
        self.actorID = actorID
        self.actorName = actorName
        self.action = action
        self.target = target
        self.detail = detail
        self.createdAt = createdAt
    }
}

public struct WeeklyPlannerSnapshot: Codable, Equatable, Sendable {
    public var profiles: [WeeklyProfile]
    public var groups: [WeeklyGroup]
    public var works: [WeeklyWork]
    public var meetings: [WeeklyMeeting]
    public var logs: [WeeklyAuditLog]
    public var currentUserID: String?

    public init(profiles: [WeeklyProfile] = [], groups: [WeeklyGroup] = [],
                works: [WeeklyWork] = [], meetings: [WeeklyMeeting] = [],
                logs: [WeeklyAuditLog] = [], currentUserID: String? = nil) {
        self.profiles = profiles
        self.groups = groups
        self.works = works
        self.meetings = meetings
        self.logs = logs
        self.currentUserID = currentUserID
    }

    public var currentProfile: WeeklyProfile? {
        guard let uid = currentUserID, !uid.isEmpty else { return nil }
        return profiles.first { $0.userID == uid && !$0.deleted }
    }

    public func groupName(for id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return groups.first { $0.idString == id }?.name
    }

    public func profile(for userID: String?) -> WeeklyProfile? {
        guard let userID, !userID.isEmpty else { return nil }
        return profiles.first { $0.userID == userID }
    }
}

// MARK: - WorkBuddy URL 解析（支持任意自部署 WorkBuddy 应用地址与 sharecode）

public struct WeeklyPlannerEndpoint: Equatable, Sendable {
    public var origin: String
    public var sharecode: String?

    public init(origin: String, sharecode: String? = nil) {
        self.origin = origin
        self.sharecode = sharecode
    }

    public var shareURLString: String {
        guard let sharecode, !sharecode.isEmpty else { return origin }
        return "\(origin)/?sharecode=\(sharecode)"
    }

    /// The department website and the optional WorkBuddy sync service have
    /// independent sign-in flows. Never append a WorkBuddy share link here.
    public static let defaultURLString = "http://satops.jl1.cn/"
    public static let workBuddyURLString = "https://dept-weekly-planner.app.workbuddy.host/?sharecode=OJWQWVKKUT"

    public static func isReportHost(_ host: String?) -> Bool {
        host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == "satops.jl1.cn"
    }

    /// Custom report pages use HTTPS. The supplied HTTP site is restricted to
    /// its exact origin and root. Reject embedded credentials and share links.
    public static func reportURL(_ raw: String? = nil) -> URL? {
        let text = (raw ?? defaultURLString).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\\"),
              let parts = URLComponents(string: text),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        if parts.scheme?.lowercased() == "http" {
            guard host.lowercased() == "satops.jl1.cn", parts.port == nil || parts.port == 80,
                  parts.path.isEmpty || parts.path == "/" else { return nil }
            return URL(string: defaultURLString)
        }
        guard parts.scheme?.lowercased() == "https" else { return nil }
        return parts.url
    }

    /// Old installations store their native connection as plannerURL. A URL
    /// pasted into the old field must not turn the report site into an auth host.
    public static func workBuddyEndpoint(_ raw: String) -> WeeklyPlannerEndpoint? {
        guard let host = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines))?.host,
              !isReportHost(host) else { return nil }
        return parse(raw)
    }

    public static func parse(_ raw: String) -> WeeklyPlannerEndpoint? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        var origin = "\(scheme)://\(host)"
        if let port = comps.port {
            origin += ":\(port)"
        }
        let code = comps.queryItems?.first(where: { $0.name.lowercased() == "sharecode" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return WeeklyPlannerEndpoint(origin: origin, sharecode: (code?.isEmpty == false) ? code : nil)
    }
}

// MARK: - ISO-8601 周次工具（与 WorkBuddy utils.ts 完全同口径）

public enum WeeklyWeek {
    public static var isoCalendar: Calendar {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return cal
    }

    /// 返回 ISO 周次，如 `2026-W49`
    public static func weekKey(of date: Date, timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current) -> String {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        let comps = local.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return "" }
        return weekKey(year: y, month: m, day: d)
    }

    public static func weekKey(year: Int, month: Int, day: Int) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = utc.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return "" }
        let iso = isoCalendar
        let weekYear = iso.component(.yearForWeekOfYear, from: date)
        let week = iso.component(.weekOfYear, from: date)
        return String(format: "%04d-W%02d", weekYear, week)
    }

    public static func weekKey(ofISO isoDate: String) -> String? {
        let trimmed = isoDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = trimmed.count >= 10 ? String(trimmed.prefix(10)) : trimmed
        let parts = prefix.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        let k = weekKey(year: y, month: m, day: d)
        return k.isEmpty ? nil : k
    }

    public static func mondayDate(of weekKey: String) -> Date? {
        let parts = weekKey.split(separator: "W")
        guard parts.count == 2,
              let y = Int(parts[0].replacingOccurrences(of: "-", with: "")),
              let w = Int(parts[1]), w >= 1, w <= 53 else { return nil }
        var comps = DateComponents()
        comps.yearForWeekOfYear = y
        comps.weekOfYear = w
        comps.weekday = 2 // ISO Monday
        comps.hour = 12
        return isoCalendar.date(from: comps)
    }

    public static func mondayDayKey(of weekKey: String) -> DayKey? {
        guard let mon = mondayDate(of: weekKey) else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = utc.dateComponents([.year, .month, .day], from: mon)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return DayKey(year: y, month: m, day: d)
    }

    public static func shift(_ weekKey: String, by deltaWeeks: Int) -> String {
        guard let mon = mondayDate(of: weekKey),
              let shifted = isoCalendar.date(byAdding: .day, value: deltaWeeks * 7, to: mon) else {
            return weekKey
        }
        let iso = isoCalendar
        return String(format: "%04d-W%02d",
                      iso.component(.yearForWeekOfYear, from: shifted),
                      iso.component(.weekOfYear, from: shifted))
    }

    public static func range(of weekKey: String) -> (start: String, end: String, label: String)? {
        guard let mon = mondayDate(of: weekKey),
              let sun = isoCalendar.date(byAdding: .day, value: 6, to: mon) else {
            return nil
        }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let mc = utc.dateComponents([.year, .month, .day], from: mon)
        let sc = utc.dateComponents([.year, .month, .day], from: sun)
        guard let my = mc.year, let mm = mc.month, let md = mc.day,
              let sy = sc.year, let sm = sc.month, let sd = sc.day else { return nil }
        let start = String(format: "%04d-%02d-%02d", my, mm, md)
        let end = String(format: "%04d-%02d-%02d", sy, sm, sd)
        return (start, end, "\(mm)/\(md) - \(sm)/\(sd)")
    }

    public static func weeksBetween(from weekFrom: String, to weekTo: String) -> [String] {
        guard !weekFrom.isEmpty, !weekTo.isEmpty, weekFrom <= weekTo else {
            return weekFrom.isEmpty ? [] : [weekFrom]
        }
        var out: [String] = []
        var cur = weekFrom
        var guardCount = 0
        while cur <= weekTo && guardCount < 104 {
            out.append(cur)
            let next = shift(cur, by: 1)
            if next == cur { break }
            cur = next
            guardCount += 1
        }
        return out
    }

    public static func sundayDate(of weekKey: String) -> Date? {
        guard let mon = mondayDate(of: weekKey) else { return nil }
        return isoCalendar.date(byAdding: .day, value: 6, to: mon)
    }

    public static func availableWeeks(from works: [WeeklyWork], around anchorWeek: String) -> [String] {
        var set = Set(works.map(\.weekKey).filter { !$0.isEmpty })
        for delta in -8...4 {
            let wk = shift(anchorWeek, by: delta)
            if !wk.isEmpty { set.insert(wk) }
        }
        return set.sorted(by: >)
    }

    public static func rangeSummaryText(from weekFrom: String, to weekTo: String) -> String {
        let start = range(of: weekFrom)?.start ?? weekFrom
        let end = range(of: weekTo)?.end ?? weekTo
        let span = (weekFrom == weekTo) ? weekFrom : "\(weekFrom) ~ \(weekTo)"
        return "\(start) ~ \(end) (\(span))"
    }

    public static func todayISO(_ date: Date = Date(), timeZone: TimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }
}

// MARK: - 角色权限判定（与 WorkBuddy data.ts / Admin.tsx 完全一致）

public enum WeeklyPermissions {
    /// The app administrator and the signed-in department member are separate identities.
    /// Department leaders, display names and local/demo profiles grant no hours access.
    public static func hoursDepartmentID(appAdministrator: Bool, internalAccount: Bool, demo: Bool,
                                         signedInToDepartment: Bool, needsLogin: Bool,
                                         profile: WeeklyProfile?) -> String? {
        guard appAdministrator, internalAccount, !demo, signedInToDepartment, !needsLogin,
              let profile, profile.usesServerRolesOnly, profile.active, profile.approved, !profile.deleted,
              !profile.userID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return profile.userID
    }

    private static func eligible(_ profile: WeeklyProfile) -> Bool {
        !profile.deleted && (!profile.usesServerRolesOnly ||
            (profile.active && profile.approved && !profile.userID.isEmpty))
    }

    /// 兼容原 WorkBuddy 工作台的本机规则。SatOps 禁止按显示名提权。
    public static func isPrivilegedOwner(_ me: WeeklyProfile?) -> Bool {
        guard let me, eligible(me) else { return false }
        guard !me.usesServerRolesOnly else { return false }
        let normalized = me.displayName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        return normalized == "吴庸"
    }

    public static func canEditWork(me: WeeklyProfile?, work: WeeklyWork) -> Bool {
        guard let me, eligible(me) else { return false }
        if isPrivilegedOwner(me) { return true }
        if me.userID == work.ownerID { return true }
        if me.role == .admin || me.role == .chief { return true }
        if me.role == .director {
            if me.managedGroupIDs.isEmpty { return true }
            return work.groupID.map { me.managedGroupIDs.contains($0) } ?? false
        }
        if me.role == .leader {
            if let gid = work.groupID, me.groupID == gid { return true }
            if let gid = work.groupID, me.managedGroupIDs.contains(gid) { return true }
        }
        return false
    }

    public static func canManageSettings(me: WeeklyProfile?) -> Bool {
        guard let me, eligible(me) else { return false }
        if isPrivilegedOwner(me) { return true }
        return me.role == .admin || me.role == .chief || me.role == .director
    }

    public static func canAddForOthers(me: WeeklyProfile?) -> Bool {
        guard let me, eligible(me) else { return false }
        if isPrivilegedOwner(me) { return true }
        return me.role == .admin || me.role == .chief || me.role == .director || me.role == .leader
    }

    public static func canRemoveMember(me: WeeklyProfile?) -> Bool {
        guard let me, eligible(me) else { return false }
        if isPrivilegedOwner(me) { return true }
        return me.role == .admin || me.role == .chief
    }

    public static func managedGroupsLabel(for profile: WeeklyProfile, groups: [WeeklyGroup]) -> String {
        if profile.role == .chief && profile.managedGroupIDs.isEmpty {
            return "全部分组"
        }
        var ids: [String] = []
        if profile.role == .leader, let gid = profile.groupID, !gid.isEmpty {
            ids.append(gid)
        }
        for gid in profile.managedGroupIDs where !ids.contains(gid) {
            ids.append(gid)
        }
        let names = ids.compactMap { gid in groups.first(where: { $0.idString == gid })?.name }
        return names.isEmpty ? "—" : names.joined(separator: "、")
    }
}

// MARK: - 看板统计引擎（与 WorkBuddy Dashboard.tsx 100% 同口径）

public enum WeeklyPlannerAnalytics {
    public struct KPI: Equatable, Sendable {
        public var total: Int
        public var done: Int
        public var inProgress: Int
        public var delayed: Int
        public var stopped: Int
        public var overallRate: Int
        /// 计划中：未完成且未延期/未到期（与网页版「计划中」卡片完全一致）
        public var planningCount: Int
        /// 应统计：非停止项中排除计划时间晚于今天的项（包含无计划时间项与计划时间 ≤ 今天项）
        public var dueCount: Int
        /// 实际完成（完成时间 ≤ 今天）：应统计范围内已完成且完成时间 ≤ 今天（无完成时间按已完成计）
        public var actualDoneCount: Int
        /// 未来计划不计：非停止项中计划时间晚于今天的项（不计入完成率分母）
        public var futurePlanCount: Int
        /// 按时完成数（计划时间与完成时间均存在且 完成时间 ≤ 计划时间），供明细与旧调用兼容
        public var onTimeCount: Int
        public var lateDoneCount: Int
        /// 计划完成率 = round(actualDoneCount / dueCount * 100)，与网页版 100% 一致
        public var planCompletionRate: Int

        public init(
            total: Int,
            done: Int,
            inProgress: Int,
            delayed: Int,
            stopped: Int,
            overallRate: Int,
            planningCount: Int,
            dueCount: Int,
            actualDoneCount: Int,
            futurePlanCount: Int,
            onTimeCount: Int,
            lateDoneCount: Int,
            planCompletionRate: Int
        ) {
            self.total = total
            self.done = done
            self.inProgress = inProgress
            self.delayed = delayed
            self.stopped = stopped
            self.overallRate = overallRate
            self.planningCount = planningCount
            self.dueCount = dueCount
            self.actualDoneCount = actualDoneCount
            self.futurePlanCount = futurePlanCount
            self.onTimeCount = onTimeCount
            self.lateDoneCount = lateDoneCount
            self.planCompletionRate = planCompletionRate
        }
    }

    public struct GroupStat: Equatable, Identifiable, Sendable {
        public var id: Int
        public var name: String
        public var total: Int
        public var done: Int
        /// 应统计（排除停止与计划时间 > 今天）
        public var due: Int
        /// 实际完成（完成时间 ≤ 今天，属应统计范围）
        public var actualDone: Int
        /// 兼容旧调用点（等同于 actualDone）
        public var onTime: Int
        public var completionRate: Int
    }

    public struct WeekStat: Equatable, Identifiable, Sendable {
        public var id: String { weekKey }
        public var weekKey: String
        public var total: Int
        public var done: Int
        public var delayed: Int
        public var due: Int
        public var actualDone: Int
        public var completionRate: Int
    }

    public struct PersonRollup: Equatable, Identifiable, Sendable {
        public var id: String { ownerID }
        public var ownerID: String
        public var name: String
        public var total: Int
        public var matched: Int
        public var delayed: Int
        public var progressSum: Int = 0

        public var ratio: Double {
            guard total > 0 else { return 0 }
            return min(1.0, max(0.0, Double(matched) / Double(total)))
        }

        public var ratioPercent: Int {
            Int((ratio * 100.0).rounded())
        }

        public var avgProgress: Int {
            guard total > 0 else { return 0 }
            return Int((Double(progressSum) / Double(total)).rounded())
        }
    }

    public static func isPending(_ w: WeeklyWork) -> Bool {
        w.status != .completed && w.status != .stopped
    }

    public static func isOverdue(_ w: WeeklyWork, todayISO: String) -> Bool {
        guard isPending(w) else { return false }
        if w.status == .delayed { return true }
        if let planned = w.plannedDate, !planned.isEmpty, planned <= todayISO { return true }
        return false
    }

    /// 计划时间晚于今天（非停止项）：网页版统计为「未来计划 X 项不计」，不进入完成率分母。
    public static func isFuturePlanned(_ w: WeeklyWork, todayISO: String) -> Bool {
        guard w.status != .stopped, let planned = w.plannedDate, !planned.isEmpty else { return false }
        return planned > todayISO
    }

    /// 应统计项（与 WorkBuddy Dashboard.tsx 100% 同口径）：
    /// 非停止项中，排除计划时间晚于今天的未来计划项（无计划时间或计划时间 ≤ 今天均计入应统计）。
    public static func isDue(_ w: WeeklyWork, todayISO: String) -> Bool {
        guard w.status != .stopped else { return false }
        return !isFuturePlanned(w, todayISO: todayISO)
    }

    /// 实际完成（完成时间 ≤ 今天）：属于应统计范围、状态已完成，且完成时间未晚于今天（无完成时间则按已完成计）。
    public static func isActualCompleted(_ w: WeeklyWork, todayISO: String) -> Bool {
        guard isDue(w, todayISO: todayISO), w.status == .completed else { return false }
        if let completed = w.completedDate, !completed.isEmpty {
            return completed <= todayISO
        }
        return true
    }

    public static func isOnTimeCompleted(_ w: WeeklyWork) -> Bool {
        guard w.status == .completed,
              let planned = w.plannedDate, !planned.isEmpty,
              let completed = w.completedDate, !completed.isEmpty else { return false }
        return completed <= planned
    }

    /// 计划清单命中判定：计划完成时间未到、当前尚未完成的工作（对应网页版「计划清单」）。
    public static func isPendingFuturePlan(_ w: WeeklyWork, todayISO: String) -> Bool {
        isPending(w) && !isOverdue(w, todayISO: todayISO)
    }

    public static func timingLabel(for w: WeeklyWork, todayISO: String) -> String {
        switch w.status {
        case .completed:
            guard let planned = w.plannedDate, !planned.isEmpty else { return "已完成（无计划时间）" }
            guard let completed = w.completedDate, !completed.isEmpty else { return "已完成（无完成时间）" }
            return completed <= planned ? "按时完成" : "超期完成"
        case .stopped:
            return "已停止"
        case .inProgress, .delayed:
            guard let planned = w.plannedDate, !planned.isEmpty else { return "计划中（未填计划时间）" }
            return planned <= todayISO ? "应完成未完成" : "计划中"
        }
    }

    /// 日期变更展示文本（与网页版「历史与记录」一致，如 `12-13 → 2026-12-08`、`— → 2026-12-04`、`2026-12-11`、`—`）
    public static func dateDisplayText(for w: WeeklyWork) -> String {
        let planned = w.plannedDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let completed = w.completedDate?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasP = (planned?.isEmpty == false)
        let hasC = (completed?.isEmpty == false)
        if hasP, let p = planned, hasC, let c = completed {
            let shortP = p.count >= 10 ? String(p.suffix(5)) : p
            return "\(shortP) → \(c)"
        }
        if hasC, let c = completed {
            return "— → \(c)"
        }
        if hasP, let p = planned {
            return p
        }
        return "—"
    }

    public static func worksInRange(_ works: [WeeklyWork], from weekFrom: String, to weekTo: String) -> [WeeklyWork] {
        works.filter { $0.weekKey >= weekFrom && $0.weekKey <= weekTo }
    }

    public static func kpi(for works: [WeeklyWork], todayISO: String) -> KPI {
        let total = works.count
        var done = 0, inProgress = 0, delayed = 0, stopped = 0
        for w in works {
            switch w.status {
            case .completed: done += 1
            case .inProgress: inProgress += 1
            case .delayed: delayed += 1
            case .stopped: stopped += 1
            }
        }
        let overallRate = total > 0 ? Int((Double(done) / Double(total) * 100.0).rounded()) : 0
        let dueItems = works.filter { isDue($0, todayISO: todayISO) }
        let futurePlanCount = works.filter { isFuturePlanned($0, todayISO: todayISO) }.count
        let actualDone = dueItems.filter { isActualCompleted($0, todayISO: todayISO) }.count
        let onTime = dueItems.filter { isOnTimeCompleted($0) }.count
        let doneWithPlanInDue = dueItems.filter {
            $0.status == .completed && ($0.plannedDate?.isEmpty == false) && ($0.completedDate?.isEmpty == false)
        }.count
        let lateDone = max(0, doneWithPlanInDue - onTime)
        let planRate = dueItems.isEmpty ? 0 : Int((Double(actualDone) / Double(dueItems.count) * 100.0).rounded())
        let planningCount = works.filter { isPendingFuturePlan($0, todayISO: todayISO) }.count

        return KPI(
            total: total,
            done: done,
            inProgress: inProgress,
            delayed: delayed,
            stopped: stopped,
            overallRate: overallRate,
            planningCount: planningCount,
            dueCount: dueItems.count,
            actualDoneCount: actualDone,
            futurePlanCount: futurePlanCount,
            onTimeCount: onTime,
            lateDoneCount: lateDone,
            planCompletionRate: planRate
        )
    }

    public static func groupStats(works: [WeeklyWork], groups: [WeeklyGroup],
                                  profiles: [WeeklyProfile], todayISO: String) -> [GroupStat] {
        groups.compactMap { g in
            let memberIDs = Set(profiles.filter { !$0.deleted && $0.groupID == g.idString }.map(\.userID))
            let ws = works.filter { w in
                if let gid = w.groupID, !gid.isEmpty {
                    return gid == g.idString
                }
                return memberIDs.contains(w.ownerID)
            }
            guard !ws.isEmpty else { return nil }
            let due = ws.filter { isDue($0, todayISO: todayISO) }
            let actualDone = due.filter { isActualCompleted($0, todayISO: todayISO) }.count
            let rate = due.isEmpty ? 0 : Int((Double(actualDone) / Double(due.count) * 100.0).rounded())
            return GroupStat(
                id: g.id,
                name: g.name,
                total: ws.count,
                done: ws.filter { $0.status == .completed }.count,
                due: due.count,
                actualDone: actualDone,
                onTime: actualDone,
                completionRate: rate
            )
        }
    }

    public static func weeklyStats(works: [WeeklyWork], weekList: [String], todayISO: String) -> [WeekStat] {
        weekList.compactMap { wk in
            let ws = works.filter { $0.weekKey == wk }
            guard !ws.isEmpty else { return nil }
            let due = ws.filter { isDue($0, todayISO: todayISO) }
            let actualDone = due.filter { isActualCompleted($0, todayISO: todayISO) }.count
            let rate = due.isEmpty ? 0 : Int((Double(actualDone) / Double(due.count) * 100.0).rounded())
            return WeekStat(
                weekKey: wk,
                total: ws.count,
                done: ws.filter { $0.status == .completed }.count,
                delayed: ws.filter { $0.status == .delayed }.count,
                due: due.count,
                actualDone: actualDone,
                completionRate: rate
            )
        }
    }

    public static func personRollups(works: [WeeklyWork], matching predicate: (WeeklyWork) -> Bool) -> [PersonRollup] {
        var map: [String: PersonRollup] = [:]
        for w in works {
            var entry = map[w.ownerID] ?? PersonRollup(
                ownerID: w.ownerID,
                name: (w.ownerName?.isEmpty == false ? w.ownerName! : "未知"),
                total: 0, matched: 0, delayed: 0, progressSum: 0
            )
            entry.total += 1
            entry.progressSum += max(0, min(100, w.progress))
            if predicate(w) {
                entry.matched += 1
                if w.status == .delayed { entry.delayed += 1 }
            }
            map[w.ownerID] = entry
        }
        return map.values
            .filter { $0.matched > 0 }
            .sorted { ($0.matched, $0.delayed, $0.total, $1.name) > ($1.matched, $1.delayed, $1.total, $0.name) }
    }
}

// MARK: - 导出（CSV / 周例会纪要 / 微信周报摘要）与旧版模块投影

public enum WeeklyPlannerFormatter {
    private static func csvCell(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    /// 完整 22 列 UTF-8 BOM CSV（与 WorkBuddy History.tsx 导出表头完全一致）
    public static func exportWorksCSV(works: [WeeklyWork], profiles: [WeeklyProfile],
                                      groups: [WeeklyGroup], todayISO: String) -> String {
        let headers = [
            "序号", "工作ID", "周次", "周起始日期", "周结束日期", "组别", "人员姓名", "职务", "类型",
            "工作内容", "完成情况/备注", "状态", "进度(%)", "计划完成时间", "实际完成时间", "时间判定",
            "优先级", "顺延自工作ID", "周会ID", "创建人", "创建时间", "更新时间",
        ]
        let sorted = works.sorted {
            if $0.weekKey != $1.weekKey { return $0.weekKey > $1.weekKey }
            return $0.createdAt > $1.createdAt
        }
        var lines: [String] = [headers.map(csvCell).joined(separator: ",")]
        for (idx, w) in sorted.enumerated() {
            let p = profiles.first { $0.userID == w.ownerID }
            let creator = profiles.first { $0.userID == w.createdBy }
            let gid = w.groupID ?? p?.groupID
            let groupName: String = groups.first { $0.idString == gid }?.name ?? ""
            let rng = WeeklyWeek.range(of: w.weekKey)
            let startStr: String = rng?.start ?? ""
            let endStr: String = rng?.end ?? ""
            let ownerStr: String = w.ownerName ?? p?.displayName ?? ""
            let roleStr: String = p?.role.label ?? ""
            let descStr: String = w.description ?? ""
            let plannedStr: String = w.plannedDate ?? ""
            let completedStr: String = w.completedDate ?? ""
            let timingStr: String = WeeklyPlannerAnalytics.timingLabel(for: w, todayISO: todayISO)
            let carriedStr: String = w.carriedFrom.map(String.init) ?? ""
            let meetingStr: String = w.meetingID.map(String.init) ?? ""
            let creatorStr: String = creator?.displayName ?? ""
            let row: [String] = [
                String(idx + 1),
                String(w.id),
                w.weekKey,
                startStr,
                endStr,
                groupName,
                ownerStr,
                roleStr,
                w.itemType.fullLabel,
                w.title,
                descStr,
                w.status.label,
                String(w.progress),
                plannedStr,
                completedStr,
                timingStr,
                w.priority.label,
                carriedStr,
                meetingStr,
                creatorStr,
                w.createdAt,
                w.updatedAt,
            ]
            lines.append(row.map(csvCell).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n")
    }

    /// 周例会纪要纯文本（可直接复制或分享到微信群）
    public static func meetingMinutesText(weekKey: String, meeting: WeeklyMeeting?,
                                          works: [WeeklyWork], profiles: [WeeklyProfile],
                                          groups: [WeeklyGroup]) -> String {
        let rng = WeeklyWeek.range(of: weekKey)?.label ?? weekKey
        let hostName = profiles.first { $0.userID == meeting?.hostUserID }?.displayName ?? "—"
        var lines: [String] = []
        lines.append("【部门周例会纪要 · \(weekKey)（\(rng)）】")
        if let date = meeting?.meetingDate, !date.isEmpty { lines.append("会议日期：\(date)") }
        if let loc = meeting?.location, !loc.isEmpty { lines.append("会议地点：\(loc)") }
        lines.append("主持人：\(hostName)")
        if let notes = meeting?.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            lines.append("")
            lines.append("一、会议决议 / 纪要")
            lines.append(notes)
        }
        lines.append("")
        lines.append("二、本周工作清单（共 \(works.count) 项）")
        let grouped = Dictionary(grouping: works) { w -> String in
            let gid = w.groupID ?? profiles.first { $0.userID == w.ownerID }?.groupID
            return groups.first { $0.idString == gid }?.name ?? "未分组"
        }
        for groupName in grouped.keys.sorted() {
            guard let items = grouped[groupName], !items.isEmpty else { continue }
            lines.append("")
            lines.append("【\(groupName)】（\(items.count) 项）")
            for (i, w) in items.enumerated() {
                let owner = w.ownerName ?? profiles.first { $0.userID == w.ownerID }?.displayName ?? "未知"
                var line = "\(i + 1). [\(w.status.label) \(w.progress)%] \(w.title)（\(owner)）"
                if let desc = w.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                    line += "\n   进展：\(desc)"
                }
                if let note = w.meetingNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                    line += "\n   例会备注：\(note)"
                }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 周例会纪要 CSV（含会议信息与例会备注）
    public static func meetingMinutesCSV(weekKey: String, meeting: WeeklyMeeting?,
                                         works: [WeeklyWork], profiles: [WeeklyProfile],
                                         groups: [WeeklyGroup]) -> String {
        let headers = ["周次", "分组", "负责人", "类型", "工作内容", "进展说明", "状态", "进度(%)", "计划完成", "实际完成", "例会备注"]
        let hostName: String = profiles.first { $0.userID == meeting?.hostUserID }?.displayName ?? ""
        let meetingDateStr: String = meeting?.meetingDate ?? ""
        let locationStr: String = meeting?.location ?? ""
        let notesStr: String = meeting?.notes ?? ""
        var lines: [String] = []
        let metaRow: [String] = ["会议信息", weekKey, meetingDateStr, locationStr, hostName, notesStr]
        lines.append(metaRow.map(csvCell).joined(separator: ","))
        lines.append(headers.map(csvCell).joined(separator: ","))
        for w in works {
            let p = profiles.first { $0.userID == w.ownerID }
            let gid = w.groupID ?? p?.groupID
            let groupName: String = groups.first { $0.idString == gid }?.name ?? "未分组"
            let ownerStr: String = w.ownerName ?? p?.displayName ?? "未知"
            let descStr: String = w.description ?? ""
            let plannedStr: String = w.plannedDate ?? ""
            let completedStr: String = w.completedDate ?? ""
            let noteStr: String = w.meetingNote ?? ""
            let row: [String] = [
                w.weekKey, groupName, ownerStr,
                w.itemType.shortLabel, w.title, descStr,
                w.status.label, String(w.progress),
                plannedStr, completedStr, noteStr,
            ]
            lines.append(row.map(csvCell).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n")
    }

    /// 微信推送摘要（用于每周自动推送到微信 / 群里）
    public static func wechatDigest(snapshot: WeeklyPlannerSnapshot, weekKey: String, todayISO: String) -> String {
        let weekWorks = snapshot.works.filter { $0.weekKey == weekKey }
        let kpi = WeeklyPlannerAnalytics.kpi(for: weekWorks, todayISO: todayISO)
        let rng = WeeklyWeek.range(of: weekKey)?.label ?? weekKey
        var lines: [String] = [
            "部门周工作台（\(weekKey) · \(rng)）",
            "共 \(kpi.total) 项：已完成 \(kpi.done)（\(kpi.overallRate)%）· 计划中 \(kpi.planningCount) · 延期 \(kpi.delayed) · 计划完成率 \(kpi.planCompletionRate)%（\(kpi.actualDoneCount)/\(kpi.dueCount)）",
        ]
        let groupStats = WeeklyPlannerAnalytics.groupStats(
            works: weekWorks, groups: snapshot.groups, profiles: snapshot.profiles, todayISO: todayISO
        )
        if !groupStats.isEmpty {
            lines.append("")
            lines.append("【各分组完成情况】")
            for gs in groupStats {
                lines.append("· \(gs.name)：\(gs.completionRate)%（已完成 \(gs.done)/\(gs.total)，实际完成 \(gs.actualDone)/应统计 \(gs.due)）")
            }
        }
        let overdue = weekWorks.filter { WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO) }
        if !overdue.isEmpty {
            lines.append("")
            lines.append("【需重点关注 / 延期未完成（\(overdue.count) 项）】")
            for w in overdue.prefix(8) {
                let owner = w.ownerName ?? snapshot.profile(for: w.ownerID)?.displayName ?? "未知"
                lines.append("· [\(w.status.label) \(w.progress)%] \(w.title)（\(owner)）")
            }
            if overdue.count > 8 {
                lines.append("· 还有 \(overdue.count - 8) 项")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 演示模式与预览用内置完整示例数据
    public static func demoSnapshot(now: Date = Date()) -> WeeklyPlannerSnapshot {
        let thisWeek = WeeklyWeek.weekKey(of: now)
        let prevWeek = WeeklyWeek.shift(thisWeek, by: -1)
        let rng = WeeklyWeek.range(of: thisWeek)
        let start = rng?.start ?? WeeklyWeek.todayISO(now)
        let end = rng?.end ?? WeeklyWeek.todayISO(now)
        let today = WeeklyWeek.todayISO(now)

        let groups = [
            WeeklyGroup(id: 1, name: "运控调度组", description: "任务调度与值班协调", leaderUserID: "u-wu"),
            WeeklyGroup(id: 2, name: "测控数传组", description: "地面站数传与遥测保障", leaderUserID: "u-chen"),
            WeeklyGroup(id: 3, name: "系统研发组", description: "自动化工具与平台维护", leaderUserID: "u-lin"),
        ]
        let profiles = [
            WeeklyProfile(id: 1, userID: "u-wu", displayName: "吴庸", role: .chief, groupID: "1", managedGroupIDs: [], active: true, approved: true),
            WeeklyProfile(id: 2, userID: "u-chen", displayName: "陈晨", role: .leader, groupID: "2", managedGroupIDs: ["2"], active: true, approved: true),
            WeeklyProfile(id: 3, userID: "u-lin", displayName: "林远", role: .leader, groupID: "3", managedGroupIDs: ["3"], active: true, approved: true),
            WeeklyProfile(id: 4, userID: "u-zhou", displayName: "周航", role: .member, groupID: "1", managedGroupIDs: [], active: true, approved: true),
            WeeklyProfile(id: 5, userID: "u-new", displayName: "赵明", role: .member, groupID: "2", managedGroupIDs: [], active: true, approved: false, createdAt: "\(today)T09:15:00Z"),
        ]
        let works = [
            WeeklyWork(id: 101, ownerID: "u-wu", ownerName: "吴庸", groupID: "1", weekKey: thisWeek,
                       itemType: .work, title: "完成本周多星过境排班复核与交班口径统一",
                       description: "已同步至全部 5 个值班小组", meetingNote: "下周继续保持周一早 8 点前发布",
                       status: .completed, plannedDate: today, completedDate: today, progress: 100, priority: .high,
                       createdBy: "u-wu", createdAt: "\(start)T08:30:00Z", updatedAt: "\(today)T10:00:00Z"),
            WeeklyWork(id: 102, ownerID: "u-wu", ownerName: "吴庸", groupID: "1", weekKey: thisWeek,
                       itemType: .plan, title: "梳理节假日值班替班补偿细则并组织评审",
                       description: "初稿完成 70%，待各组长会签", meetingNote: "周五前收集各组反馈",
                       status: .inProgress, plannedDate: end, completedDate: nil, progress: 70, priority: .high,
                       createdBy: "u-wu", createdAt: "\(start)T09:00:00Z", updatedAt: "\(today)T11:20:00Z"),
            WeeklyWork(id: 103, ownerID: "u-chen", ownerName: "陈晨", groupID: "2", weekKey: thisWeek,
                       itemType: .work, title: "排查二号地面站夜间数传链路偶发丢帧",
                       description: "定位到馈源切换延时，等待备件到货更换", meetingNote: "已升级为重点跟踪项",
                       status: .delayed, plannedDate: start, completedDate: nil, progress: 55, priority: .high,
                       carriedFrom: 95, createdBy: "u-chen", createdAt: "\(start)T10:00:00Z", updatedAt: "\(today)T09:40:00Z"),
            WeeklyWork(id: 104, ownerID: "u-lin", ownerName: "林远", groupID: "3", weekKey: thisWeek,
                       itemType: .work, title: "值班 App 接入 WorkBuddy 部门周工作台双向同步",
                       description: "看板、我的工作、部门总览与周例会现场全部上线",
                       status: .completed, plannedDate: end, completedDate: today, progress: 100, priority: .normal,
                       createdBy: "u-lin", createdAt: "\(start)T11:00:00Z", updatedAt: "\(today)T14:00:00Z"),
            WeeklyWork(id: 105, ownerID: "u-zhou", ownerName: "周航", groupID: "1", weekKey: thisWeek,
                       itemType: .plan, title: "更新新入职值班员操作手册与演练题库",
                       description: "已完成大纲整理", status: .inProgress, plannedDate: end, progress: 35, priority: .normal,
                       createdBy: "u-zhou", createdAt: "\(start)T13:00:00Z", updatedAt: "\(today)T15:00:00Z"),
            WeeklyWork(id: 95, ownerID: "u-chen", ownerName: "陈晨", groupID: "2", weekKey: prevWeek,
                       itemType: .work, title: "排查二号地面站夜间数传链路偶发丢帧",
                       description: "上周初查，顺延本周闭环", status: .delayed, plannedDate: start, progress: 30, priority: .high,
                       createdBy: "u-chen", createdAt: "\(start)T08:00:00Z", updatedAt: "\(start)T08:00:00Z"),
            WeeklyWork(id: 96, ownerID: "u-lin", ownerName: "林远", groupID: "3", weekKey: prevWeek,
                       itemType: .work, title: "完成站网告警日志归档与压缩策略优化",
                       status: .completed, plannedDate: start, completedDate: start, progress: 100, priority: .normal,
                       createdBy: "u-lin", createdAt: "\(start)T08:00:00Z", updatedAt: "\(start)T08:00:00Z"),
        ]
        let meetings = [
            WeeklyMeeting(id: 1, weekKey: thisWeek, meetingDate: today, location: "三楼指挥大厅 / 线上腾讯会议",
                          hostUserID: "u-wu", notes: "1. 重点跟进二号地面站备件更换进度；\n2. 节假日替班补偿细则周五前定稿。")
        ]
        let logs = [
            WeeklyAuditLog(id: 1, actorID: "u-wu", actorName: "吴庸", action: "保存周会信息", target: thisWeek, detail: "三楼指挥大厅", createdAt: "\(today)T10:10:00Z"),
            WeeklyAuditLog(id: 2, actorID: "u-chen", actorName: "陈晨", action: "顺延工作", target: thisWeek, detail: "从 \(prevWeek) 顺延 1 项", createdAt: "\(start)T09:05:00Z"),
        ]
        return WeeklyPlannerSnapshot(
            profiles: profiles, groups: groups, works: works,
            meetings: meetings, logs: logs, currentUserID: "u-wu"
        )
    }
}
