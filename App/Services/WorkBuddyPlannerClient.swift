import Foundation
import SwiftUI
import WebKit

/// WorkBuddy「部门周工作台」本机安全会话凭证（保存在系统钥匙串）
struct WorkBuddySessionCredentials: Codable, Equatable, Sendable {
    var origin: String
    var sharecode: String?
    var publishableKey: String
    var shareCookie: String
    /// 从 WKWebView 完整捕获的同域 Cookie 串（兼容 HttpOnly 会话 Cookie 与 __wb_rsc）
    var cookieHeader: String? = nil
    var accessToken: String
    var refreshToken: String
    /// 过期时间戳（毫秒）
    var expiresAtMs: Double
    var userID: String

    static func normalizeEpochMs(_ raw: Double) -> Double {
        guard raw.isFinite && raw > 0 else { return 0 }
        return raw > 1e12 ? raw : raw * 1000.0
    }

    var effectiveCookieHeader: String? {
        if let header = cookieHeader?.trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty {
            if !shareCookie.isEmpty && !header.contains("__wb_rsc=") {
                return "\(header); __wb_rsc=\(shareCookie)"
            }
            return header
        }
        return shareCookie.isEmpty ? nil : "__wb_rsc=\(shareCookie)"
    }

    var isUsable: Bool {
        !origin.isEmpty && !publishableKey.isEmpty && !accessToken.isEmpty
    }

    var needsRefresh: Bool {
        guard !refreshToken.isEmpty else { return false }
        let normalizedExp = Self.normalizeEpochMs(expiresAtMs)
        guard normalizedExp > 1e11 else { return false }
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        return nowMs >= (normalizedExp - 90_000.0)
    }

    static func loadFromKeychain() -> WorkBuddySessionCredentials? {
        guard let raw = Keychain.get(.workBuddyPlannerSession),
              !raw.isEmpty,
              let data = raw.data(using: .utf8),
              var decoded = try? JSONDecoder().decode(WorkBuddySessionCredentials.self, from: data) else { return nil }
        decoded.expiresAtMs = normalizeEpochMs(decoded.expiresAtMs)
        return decoded
    }

    func saveToKeychain() {
        var copy = self
        copy.expiresAtMs = Self.normalizeEpochMs(copy.expiresAtMs)
        guard let data = try? JSONEncoder().encode(copy),
              let raw = String(data: data, encoding: .utf8) else { return }
        Keychain.set(raw, for: .workBuddyPlannerSession)
    }

    static func clearKeychain() {
        Keychain.set("", for: .workBuddyPlannerSession)
    }
}

enum WorkBuddyPlannerError: LocalizedError, Sendable {
    case notSignedIn
    case invalidEndpoint
    case sessionExpired
    case serverError(Int, String)
    case decodingError(String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "尚未登录部门周工作台，请先完成一次登录。"
        case .invalidEndpoint:
            return "工作台链接格式无效，请检查后重试。"
        case .sessionExpired:
            return "登录状态已过期，请点击「重新登录」刷新会话。"
        case .serverError(let code, let msg):
            return msg.isEmpty ? "云端返回异常（HTTP \(code)）" : "云端返回异常（\(code)）：\(msg)"
        case .decodingError(let detail):
            return "数据解析失败：\(detail)"
        case .networkError(let detail):
            return "网络连接失败：\(detail)"
        }
    }
}

/// 新增 / 编辑工作项请求体（严格对齐 WorkBuddy works 表字段）
struct WorkBuddyWorkWritePayload: Encodable, Sendable {
    var ownerID: String
    var ownerName: String
    var groupID: String?
    var weekKey: String
    var itemType: WeeklyItemType
    var title: String
    var description: String?
    var status: WeeklyWorkStatus
    var plannedDate: String?
    var completedDate: String?
    var progress: Int
    var priority: WeeklyPriority
    var createdBy: String

    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case ownerName = "owner_name"
        case groupID = "group_id"
        case weekKey = "week_key"
        case itemType = "item_type"
        case title
        case description
        case status
        case plannedDate = "planned_date"
        case completedDate = "completed_date"
        case progress
        case priority
        case createdBy = "created_by"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ownerID, forKey: .ownerID)
        try c.encode(ownerName, forKey: .ownerName)
        if let groupID, !groupID.isEmpty { try c.encode(groupID, forKey: .groupID) } else { try c.encodeNil(forKey: .groupID) }
        try c.encode(weekKey, forKey: .weekKey)
        try c.encode(itemType.rawValue, forKey: .itemType)
        try c.encode(title, forKey: .title)
        if let description, !description.isEmpty { try c.encode(description, forKey: .description) } else { try c.encodeNil(forKey: .description) }
        try c.encode(status.rawValue, forKey: .status)
        if let plannedDate, !plannedDate.isEmpty { try c.encode(plannedDate, forKey: .plannedDate) } else { try c.encodeNil(forKey: .plannedDate) }
        if let completedDate, !completedDate.isEmpty { try c.encode(completedDate, forKey: .completedDate) } else { try c.encodeNil(forKey: .completedDate) }
        try c.encode(progress, forKey: .progress)
        try c.encode(priority.rawValue, forKey: .priority)
        try c.encode(createdBy, forKey: .createdBy)
    }
}

/// 局部更新工作项请求体（严格 Sendable，供 actor 跨并发边界安全传递）
struct WorkBuddyWorkPatch: Encodable, Sendable {
    var status: WeeklyWorkStatus?
    var progress: Int?
    /// `nil` = 不改；`.some(nil)` = 清空为 null；`.some(date)` = 写入日期
    var completedDate: String??
    /// `nil` = 不改；`.some(nil)` = 清空为 null；`.some(note)` = 写入备注
    var meetingNote: String??
    var updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case status
        case progress
        case completedDate = "completed_date"
        case meetingNote = "meeting_note"
        case updatedAt = "updated_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let status { try c.encode(status.rawValue, forKey: .status) }
        if let progress { try c.encode(progress, forKey: .progress) }
        if let completedDate {
            if let value = completedDate, !value.isEmpty {
                try c.encode(value, forKey: .completedDate)
            } else {
                try c.encodeNil(forKey: .completedDate)
            }
        }
        if let meetingNote {
            if let value = meetingNote, !value.isEmpty {
                try c.encode(value, forKey: .meetingNote)
            } else {
                try c.encodeNil(forKey: .meetingNote)
            }
        }
        if let updatedAt { try c.encode(updatedAt, forKey: .updatedAt) }
    }
}

private struct WorkBuddyWorkUpdateEnvelope: Encodable, Sendable {
    let payload: WorkBuddyWorkWritePayload
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case ownerID = "owner_id"
        case ownerName = "owner_name"
        case groupID = "group_id"
        case weekKey = "week_key"
        case itemType = "item_type"
        case title
        case description
        case status
        case plannedDate = "planned_date"
        case completedDate = "completed_date"
        case progress
        case priority
        case createdBy = "created_by"
        case updatedAt = "updated_at"
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(payload.ownerID, forKey: .ownerID)
        try c.encode(payload.ownerName, forKey: .ownerName)
        if let gid = payload.groupID, !gid.isEmpty { try c.encode(gid, forKey: .groupID) } else { try c.encodeNil(forKey: .groupID) }
        try c.encode(payload.weekKey, forKey: .weekKey)
        try c.encode(payload.itemType.rawValue, forKey: .itemType)
        try c.encode(payload.title, forKey: .title)
        if let desc = payload.description, !desc.isEmpty { try c.encode(desc, forKey: .description) } else { try c.encodeNil(forKey: .description) }
        try c.encode(payload.status.rawValue, forKey: .status)
        if let planned = payload.plannedDate, !planned.isEmpty { try c.encode(planned, forKey: .plannedDate) } else { try c.encodeNil(forKey: .plannedDate) }
        if let completed = payload.completedDate, !completed.isEmpty { try c.encode(completed, forKey: .completedDate) } else { try c.encodeNil(forKey: .completedDate) }
        try c.encode(payload.progress, forKey: .progress)
        try c.encode(payload.priority.rawValue, forKey: .priority)
        try c.encode(payload.createdBy, forKey: .createdBy)
        try c.encode(updatedAt, forKey: .updatedAt)
    }
}

/// 纯原生 Swift 并发客户端：直连 WorkBuddy Cloud `/.cloud/database/rest` 与 `/.cloud/auth/v1/token`
actor WorkBuddyPlannerClient {
    static let shared = WorkBuddyPlannerClient()

    private let session: URLSession
    private var cachedCreds: WorkBuddySessionCredentials?
    private var inFlightRefresh: Task<WorkBuddySessionCredentials, Error>?

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 45
        cfg.httpShouldSetCookies = false
        self.session = URLSession(configuration: cfg)
    }

    func setCredentials(_ creds: WorkBuddySessionCredentials?) {
        cachedCreds = creds
        if let creds {
            creds.saveToKeychain()
        } else {
            WorkBuddySessionCredentials.clearKeychain()
        }
    }

    func currentCredentials() -> WorkBuddySessionCredentials? {
        if let cachedCreds, cachedCreds.isUsable { return cachedCreds }
        let loaded = WorkBuddySessionCredentials.loadFromKeychain()
        cachedCreds = loaded
        return loaded
    }

    /// 校验从 WebView 提取的凭证是否真实可用（防止自动拾取本地过期旧凭证导致反复弹窗）
    func verifyCredentials(_ candidate: WorkBuddySessionCredentials) async -> WorkBuddySessionCredentials? {
        var creds = candidate
        if creds.shareCookie.isEmpty, let code = creds.sharecode, !code.isEmpty {
            if let cookie = await fetchShareCookie(origin: creds.origin, sharecode: code) {
                creds.shareCookie = cookie
            }
        }
        let status = await probeProfilesStatus(with: creds)
        if (200...299).contains(status) {
            return creds
        }
        if status == 401 && !creds.refreshToken.isEmpty {
            if let refreshed = try? await performRefreshAccessToken(creds, persist: false) {
                let retryStatus = await probeProfilesStatus(with: refreshed)
                if (200...299).contains(retryStatus) {
                    return refreshed
                }
            }
        }
        return nil
    }

    private func probeProfilesStatus(with creds: WorkBuddySessionCredentials) async -> Int {
        guard var comps = URLComponents(string: "\(creds.origin)/.cloud/database/rest/profiles") else { return 0 }
        comps.queryItems = [
            URLQueryItem(name: "select", value: "id"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = comps.url else { return 0 }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        req.setValue(creds.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookie = creds.effectiveCookieHeader {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        guard let (_, resp) = try? await session.data(for: req) else { return 0 }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0
    }

    // MARK: - 全量拉取（5 张表并行，先单次解析会话避免并发抢刷 refresh_token）

    func fetchSnapshot() async throws -> WeeklyPlannerSnapshot {
        let creds = try await activeCredentials()
        async let profilesData = restRequest(method: "GET", path: "/profiles", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "display_name.asc"),
        ], preResolvedCreds: creds)
        async let groupsData = restRequest(method: "GET", path: "/groups", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "name.asc"),
        ], preResolvedCreds: creds)
        async let worksData = restRequest(method: "GET", path: "/works", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.desc"),
        ], preResolvedCreds: creds)
        async let meetingsData = restRequest(method: "GET", path: "/meetings", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "week_key.desc"),
        ], preResolvedCreds: creds)
        async let logsData = restRequest(method: "GET", path: "/audit_logs", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "200"),
        ], preResolvedCreds: creds)

        let (pRaw, gRaw, wRaw, mRaw, lRaw) = try await (profilesData, groupsData, worksData, meetingsData, logsData)
        let activeUID = cachedCreds?.userID ?? creds.userID
        let decoder = JSONDecoder()
        do {
            let profiles = try decoder.decode([WeeklyProfile].self, from: pRaw)
            let groups = try decoder.decode([WeeklyGroup].self, from: gRaw)
            let works = try decoder.decode([WeeklyWork].self, from: wRaw)
            let meetings = try decoder.decode([WeeklyMeeting].self, from: mRaw)
            let logs = (try? decoder.decode([WeeklyAuditLog].self, from: lRaw)) ?? []
            return WeeklyPlannerSnapshot(
                profiles: profiles,
                groups: groups,
                works: works,
                meetings: meetings,
                logs: logs,
                currentUserID: activeUID
            )
        } catch {
            throw WorkBuddyPlannerError.decodingError(error.localizedDescription)
        }
    }

    // MARK: - 工作项 CRUD

    func addWork(_ payload: WorkBuddyWorkWritePayload) async throws {
        let body = try JSONEncoder().encode(payload)
        _ = try await restRequest(method: "POST", path: "/works", query: [], body: body, returnRepresentation: true)
    }

    func updateWork(id: Int, patch: WorkBuddyWorkPatch) async throws {
        var outgoing = patch
        outgoing.updatedAt = ISO8601DateFormatter().string(from: Date())
        let body = try JSONEncoder().encode(outgoing)
        _ = try await restRequest(
            method: "PATCH",
            path: "/works",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: body,
            returnRepresentation: true
        )
    }

    func updateWork(id: Int, payload: WorkBuddyWorkWritePayload) async throws {
        let envelope = WorkBuddyWorkUpdateEnvelope(
            payload: payload,
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
        let body = try JSONEncoder().encode(envelope)
        _ = try await restRequest(
            method: "PATCH",
            path: "/works",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: body,
            returnRepresentation: true
        )
    }

    func deleteWork(id: Int) async throws {
        _ = try await restRequest(
            method: "DELETE",
            path: "/works",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: nil,
            returnRepresentation: false
        )
    }

    // MARK: - 周例会信息

    func saveMeeting(weekKey: String, meetingDate: String?, location: String?,
                     hostUserID: String?, notes: String?) async throws {
        let existingData = try await restRequest(method: "GET", path: "/meetings", query: [
            URLQueryItem(name: "select", value: "id"),
            URLQueryItem(name: "week_key", value: "eq.\(weekKey)"),
        ])
        let existing = (try? JSONSerialization.jsonObject(with: existingData) as? [[String: Any]]) ?? []
        var patch: [String: Any] = [
            "meeting_date": (meetingDate?.isEmpty == false) ? meetingDate! : NSNull(),
            "location": (location?.isEmpty == false) ? location! : NSNull(),
            "host_user_id": (hostUserID?.isEmpty == false) ? hostUserID! : NSNull(),
            "notes": (notes?.isEmpty == false) ? notes! : NSNull(),
        ]
        if !existing.isEmpty {
            let body = try JSONSerialization.data(withJSONObject: patch)
            _ = try await restRequest(
                method: "PATCH",
                path: "/meetings",
                query: [URLQueryItem(name: "week_key", value: "eq.\(weekKey)")],
                body: body,
                returnRepresentation: true
            )
        } else {
            patch["week_key"] = weekKey
            let body = try JSONSerialization.data(withJSONObject: patch)
            _ = try await restRequest(
                method: "POST",
                path: "/meetings",
                query: [],
                body: body,
                returnRepresentation: true
            )
        }
    }

    // MARK: - 分组管理

    func addGroup(name: String, description: String?) async throws {
        let payload: [String: Any] = [
            "name": name,
            "description": (description?.isEmpty == false) ? description! : NSNull(),
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await restRequest(method: "POST", path: "/groups", query: [], body: body, returnRepresentation: true)
    }

    func updateGroup(id: Int, name: String, description: String?) async throws {
        let payload: [String: Any] = [
            "name": name,
            "description": (description?.isEmpty == false) ? description! : NSNull(),
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await restRequest(
            method: "PATCH",
            path: "/groups",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: body,
            returnRepresentation: true
        )
    }

    func deleteGroup(id: Int) async throws {
        _ = try await callRPC("delete_group", args: ["p_id": id])
    }

    // MARK: - RPC 业务方法

    func bootstrapProfile(displayName: String, groupID: String?) async throws {
        let grp: Any = (groupID?.isEmpty == false) ? groupID! : NSNull()
        _ = try await callRPC("bootstrap_profile", args: ["display": displayName, "grp": grp])
    }

    func carryOverWorks(fromWeek: String, toWeek: String) async throws -> Int {
        let data = try await callRPC("carry_over_works", args: ["from_week": fromWeek, "to_week": toWeek])
        if let n = try? JSONDecoder().decode(Int.self, from: data) { return n }
        if let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let n = Int(s) { return n }
        return 0
    }

    func setMemberProfile(targetUID: String, role: WeeklyRole, groupID: String?, managedGroupIDs: [String]) async throws {
        let grp: Any = (groupID?.isEmpty == false) ? groupID! : NSNull()
        _ = try await callRPC("set_member_profile", args: [
            "target_uid": targetUID,
            "p_role": role.rawValue,
            "p_group": grp,
            "p_managed": managedGroupIDs,
        ])
    }

    func renameMember(targetUID: String, newName: String) async throws {
        _ = try await callRPC("rename_member", args: ["target_uid": targetUID, "new_name": newName])
    }

    func approveMember(targetUID: String, pass: Bool) async throws {
        _ = try await callRPC("approve_member", args: ["target_uid": targetUID, "pass": pass])
    }

    func deleteMember(targetUID: String) async throws {
        _ = try await callRPC("delete_member", args: ["target_uid": targetUID])
    }

    func restoreMember(targetUID: String) async throws {
        _ = try await callRPC("restore_member", args: ["target_uid": targetUID])
    }

    func logAction(action: String, target: String, detail: String) async {
        _ = try? await callRPC("log_action", args: [
            "p_action": action,
            "p_target": target,
            "p_detail": detail,
        ])
    }

    // MARK: - 底层 HTTP & 合并自动续期

    private func callRPC(_ name: String, args: [String: Any]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: args)
        return try await restRequest(method: "POST", path: "/rpc/\(name)", query: [], body: body, returnRepresentation: false)
    }

    private func restRequest(method: String, path: String, query: [URLQueryItem],
                             body: Data? = nil, returnRepresentation: Bool = false,
                             allowRetryAfterRefresh: Bool = true,
                             preResolvedCreds: WorkBuddySessionCredentials? = nil) async throws -> Data {
        let creds: WorkBuddySessionCredentials
        if let preResolvedCreds {
            creds = preResolvedCreds
        } else {
            creds = try await activeCredentials()
        }
        guard var comps = URLComponents(string: "\(creds.origin)/.cloud/database/rest\(path)") else {
            throw WorkBuddyPlannerError.invalidEndpoint
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw WorkBuddyPlannerError.invalidEndpoint }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        req.setValue(creds.publishableKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if returnRepresentation {
            req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        }
        if let cookie = creds.effectiveCookieHeader {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw WorkBuddyPlannerError.networkError(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && allowRetryAfterRefresh {
            if let latest = cachedCreds, latest.isUsable, latest.accessToken != creds.accessToken {
                return try await restRequest(
                    method: method, path: path, query: query,
                    body: body, returnRepresentation: returnRepresentation,
                    allowRetryAfterRefresh: false,
                    preResolvedCreds: latest
                )
            }
            if let refreshed = try? await coalescedRefresh(from: creds) {
                return try await restRequest(
                    method: method, path: path, query: query,
                    body: body, returnRepresentation: returnRepresentation,
                    allowRetryAfterRefresh: false,
                    preResolvedCreds: refreshed
                )
            }
            throw WorkBuddyPlannerError.sessionExpired
        }
        if (200...299).contains(status) {
            return data
        }
        let msg = extractErrorMessage(from: data)
        if status == 401 || (status == 403 && msg.lowercased().contains("jwt")) {
            throw WorkBuddyPlannerError.sessionExpired
        }
        throw WorkBuddyPlannerError.serverError(status, msg)
    }

    private func activeCredentials() async throws -> WorkBuddySessionCredentials {
        guard var creds = currentCredentials(), creds.isUsable else {
            throw WorkBuddyPlannerError.notSignedIn
        }
        if creds.shareCookie.isEmpty, let code = creds.sharecode, !code.isEmpty {
            if let cookie = await fetchShareCookie(origin: creds.origin, sharecode: code) {
                creds.shareCookie = cookie
                setCredentials(creds)
            }
        }
        if creds.needsRefresh {
            if let refreshed = try? await coalescedRefresh(from: creds) {
                return refreshed
            }
        }
        return creds
    }

    private func coalescedRefresh(from creds: WorkBuddySessionCredentials) async throws -> WorkBuddySessionCredentials {
        if let latest = cachedCreds, latest.isUsable, latest.accessToken != creds.accessToken, !latest.needsRefresh {
            return latest
        }
        if let existing = inFlightRefresh {
            return try await existing.value
        }
        let task = Task<WorkBuddySessionCredentials, Error> {
            try await self.performRefreshAccessToken(creds, persist: true)
        }
        inFlightRefresh = task
        defer { inFlightRefresh = nil }
        return try await task.value
    }

    private func performRefreshAccessToken(_ creds: WorkBuddySessionCredentials, persist: Bool) async throws -> WorkBuddySessionCredentials {
        guard !creds.refreshToken.isEmpty else {
            throw WorkBuddyPlannerError.sessionExpired
        }
        let candidateEndpoints = [
            "\(creds.origin)/.cloud/auth/v1/token?grant_type=refresh_token",
            "\(creds.origin)/.cloud/auth/v1/token",
        ]
        var lastStatus = 0
        for (idx, endpoint) in candidateEndpoints.enumerated() {
            guard let url = URL(string: endpoint) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
            req.setValue(creds.publishableKey, forHTTPHeaderField: "apikey")
            if let cookie = creds.effectiveCookieHeader {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            let payload: [String: String] = [
                "grant_type": "refresh_token",
                "refresh_token": creds.refreshToken,
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)

            guard let (data, response) = try? await session.data(for: req) else {
                continue
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            lastStatus = status
            if (200...299).contains(status),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let newAccess = (json["access_token"] as? String) ?? (json["accessToken"] as? String) ?? ""
                guard !newAccess.isEmpty else { throw WorkBuddyPlannerError.sessionExpired }
                let newRefresh = (json["refresh_token"] as? String) ?? (json["refreshToken"] as? String) ?? creds.refreshToken
                let newExpiresMs: Double = {
                    if let d = json["expires_at"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
                    if let i = json["expires_at"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
                    if let d = json["expiresAt"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
                    if let i = json["expiresAt"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
                    if let exp = Self.extractJWTExpMs(from: newAccess) { return exp }
                    let expiresIn = (json["expires_in"] as? Double) ?? Double((json["expires_in"] as? Int) ?? 3600)
                    return Date().timeIntervalSince1970 * 1000.0 + expiresIn * 1000.0
                }()
                let uid = Self.extractUserID(from: json, jwt: newAccess) ?? creds.userID

                var updated = creds
                updated.accessToken = newAccess
                updated.refreshToken = newRefresh
                updated.expiresAtMs = newExpiresMs
                updated.userID = uid
                if persist {
                    setCredentials(updated)
                }
                return updated
            }
            if idx == 0 && (status == 400 || status == 404 || status == 405) {
                continue
            }
            break
        }
        _ = lastStatus
        throw WorkBuddyPlannerError.sessionExpired
    }

    private func fetchShareCookie(origin: String, sharecode: String) async -> String? {
        guard let url = URL(string: "\(origin)/?sharecode=\(sharecode)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        guard let (_, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse else { return nil }
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { acc, pair in
            if let k = pair.key as? String, let v = pair.value as? String { acc[k] = v }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        return cookies.first(where: { $0.name == "__wb_rsc" })?.value
    }

    private func extractErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["message", "error_description", "error", "hint", "details"] {
                if let s = json[key] as? String, !s.isEmpty { return s }
            }
        }
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String(raw.prefix(180))
    }

    nonisolated static func extractJWTExpMs(from jwt: String) -> Double? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let payloadData = Data(base64Encoded: b64),
              let payload = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else { return nil }
        if let exp = payload["exp"] as? Double, exp > 0 {
            return WorkBuddySessionCredentials.normalizeEpochMs(exp)
        }
        if let exp = payload["exp"] as? Int, exp > 0 {
            return WorkBuddySessionCredentials.normalizeEpochMs(Double(exp))
        }
        return nil
    }

    nonisolated static func extractUserID(from json: [String: Any], jwt: String) -> String? {
        if let user = json["user"] as? [String: Any] {
            for key in ["id", "uid", "sub", "user_id"] {
                if let s = user[key] as? String, !s.isEmpty { return s }
            }
        }
        // Fallback: parse JWT payload `sub`
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let payloadData = Data(base64Encoded: b64),
              let payload = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else { return nil }
        for key in ["sub", "uid", "user_id", "id"] {
            if let s = payload[key] as? String, !s.isEmpty { return s }
        }
        return nil
    }
}

// MARK: - 内置 WebView 一次登录桥接器（真实验证会话 + 清理旧缓存防死循环）

@MainActor
final class WorkBuddyWebAuthModel: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published var isLoading = false
    @Published var currentTitle = "登录部门周工作台"
    @Published var statusText = "请完成微信或 WorkBuddy 登录；验证成功后将自动同步到原生工作台"

    var onSessionCaptured: ((WorkBuddySessionCredentials) -> Void)?
    private var endpoint: WeeklyPlannerEndpoint?
    private(set) var didCapture = false
    private var isProbing = false
    private var didAutoReloadAfterPurge = false
    private var rejectedTokens = Set<String>()

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        // 被动监听前端请求头，兼容 WorkBuddy Cloud 令牌存内存或更换 localStorage key 的场景
        let observerJS = """
        (() => {
          if (window.__wbHeaderObserverInstalled) return;
          window.__wbHeaderObserverInstalled = true;
          window.__wbCapturedHeaders = { accessToken: '', publishableKey: '' };
          const capture = (k, v) => {
            if (!k || !v) return;
            const lk = String(k).toLowerCase();
            const sv = String(v);
            if (lk === 'authorization' && sv.toLowerCase().startsWith('bearer ')) {
              const tok = sv.slice(7).trim();
              if (tok.length > 16) window.__wbCapturedHeaders.accessToken = tok;
            } else if (lk === 'x-wb-webapp-access-key' || lk === 'apikey') {
              if (sv.length > 8) window.__wbCapturedHeaders.publishableKey = sv;
            }
          };
          const origFetch = window.fetch;
          if (typeof origFetch === 'function') {
            window.fetch = function(input, init) {
              try {
                const h = init && init.headers;
                if (h instanceof Headers) { h.forEach((v, k) => capture(k, v)); }
                else if (Array.isArray(h)) { h.forEach(p => { if (p && p.length >= 2) capture(p[0], p[1]); }); }
                else if (h && typeof h === 'object') { Object.keys(h).forEach(k => capture(k, h[k])); }
              } catch (e) {}
              return origFetch.apply(this, arguments);
            };
          }
          const origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
          XMLHttpRequest.prototype.setRequestHeader = function(k, v) {
            try { capture(k, v); } catch (e) {}
            return origSetHeader.apply(this, arguments);
          };
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: observerJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        self.webView.allowsBackForwardNavigationGestures = true
    }

    func load(urlString: String, clearStaleSession: Bool = false, rejectedAccessToken: String? = nil) {
        didCapture = false
        didAutoReloadAfterPurge = false
        rejectedTokens.removeAll()
        if let rejectedAccessToken, !rejectedAccessToken.isEmpty {
            rejectedTokens.insert(rejectedAccessToken)
        }
        guard let ep = WeeklyPlannerEndpoint.parse(urlString),
              let url = URL(string: ep.shareURLString) else {
            statusText = "工作台链接无效，请返回检查地址"
            return
        }
        self.endpoint = ep
        if clearStaleSession {
            statusText = "正在清理过期登录态，请稍候重新完成登录…"
            Task {
                await purgeHostWebsiteData(origin: ep.origin)
                self.statusText = "请完成微信或 WorkBuddy 登录；验证成功后将自动同步到原生工作台"
                self.webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// 仅清理当前 WorkBuddy 工作台域名的本地存储与旧会话，不影响微信等第三方 OAuth 域
    func resetAndReload() {
        guard let ep = endpoint, let url = URL(string: ep.shareURLString) else { return }
        didCapture = false
        didAutoReloadAfterPurge = false
        statusText = "已重置页面登录缓存，请重新登录…"
        Task {
            await purgeHostWebsiteData(origin: ep.origin)
            self.webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    private func purgeHostWebsiteData(origin: String) async {
        let store = webView.configuration.websiteDataStore
        let host = URL(string: origin)?.host?.lowercased() ?? ""
        let types: Set<String> = [
            WKWebsiteDataTypeLocalStorage,
            WKWebsiteDataTypeSessionStorage,
            WKWebsiteDataTypeIndexedDBDatabases,
            WKWebsiteDataTypeCookies,
        ]
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { rec in
            let name = rec.displayName.lowercased()
            return !host.isEmpty && (host.contains(name) || name.contains(host))
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
        let jsClear = """
        (() => {
          try {
            const keys = [];
            for (let i = 0; i < localStorage.length; i++) {
              const k = localStorage.key(i);
              if (k && (k.indexOf('workbuddy-cloud.session.') === 0 || k.indexOf('sb-') === 0 || k.indexOf('supabase') !== -1)) {
                keys.push(k);
              }
            }
            keys.forEach(k => localStorage.removeItem(k));
            if (window.__wbCapturedHeaders) {
              window.__wbCapturedHeaders = { accessToken: '', publishableKey: '' };
            }
          } catch (e) {}
        })()
        """
        _ = try? await webView.evaluateJavaScript(jsClear)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        if let t = webView.title, !t.isEmpty { currentTitle = t }
        Task { await probeSession(silent: true) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    /// 从 WKWebView 的 localStorage、拦截请求头与 Cookie 中提取并**实网验证** WorkBuddy Cloud 会话
    @discardableResult
    func probeSession(silent: Bool) async -> Bool {
        guard !didCapture, !isProbing, let ep = endpoint else { return false }
        isProbing = true
        defer { isProbing = false }

        let js = """
        (() => {
          const out = { items: [], headers: window.__wbCapturedHeaders || { accessToken: '', publishableKey: '' } };
          try {
            for (let i = 0; i < localStorage.length; i++) {
              const k = localStorage.key(i);
              if (!k) continue;
              const v = localStorage.getItem(k) || '';
              if (k.indexOf('workbuddy-cloud.session.') === 0 || (v.indexOf('access_token') !== -1 || v.indexOf('accessToken') !== -1)) {
                out.items.push({ key: k, value: v });
              }
            }
          } catch (e) {}
          return JSON.stringify(out);
        })()
        """
        guard let jsonStr = try? await webView.evaluateJavaScript(js) as? String,
              let data = jsonStr.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if !silent {
                statusText = "尚未检测到已登录状态，请先在上方页面完成登录后再点「同步登录状态」"
            }
            return false
        }

        let items = (root["items"] as? [[String: String]]) ?? []
        let headers = (root["headers"] as? [String: String]) ?? [:]
        let prefix = "workbuddy-cloud.session."

        var publishableKey = headers["publishableKey"] ?? ""
        var accessToken = ""
        var refreshToken = ""
        var parsedDict: [String: Any] = [:]

        // 优先匹配标准 workbuddy-cloud.session.<key> 条目
        let orderedItems = items.sorted { a, b in
            let ap = (a["key"] ?? "").hasPrefix(prefix)
            let bp = (b["key"] ?? "").hasPrefix(prefix)
            return ap && !bp
        }

        for entry in orderedItems {
            guard let key = entry["key"],
                  let valStr = entry["value"],
                  let valData = valStr.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: valData) as? [String: Any] else { continue }
            let nested = (parsed["currentSession"] as? [String: Any])
                ?? (parsed["session"] as? [String: Any])
                ?? parsed
            let tok = (nested["accessToken"] as? String) ?? (nested["access_token"] as? String) ?? ""
            if tok.isEmpty { continue }
            accessToken = tok
            refreshToken = (nested["refreshToken"] as? String) ?? (nested["refresh_token"] as? String) ?? ""
            if key.hasPrefix(prefix) {
                publishableKey = String(key.dropFirst(prefix.count))
            }
            parsedDict = nested
            break
        }

        if accessToken.isEmpty, let capturedTok = headers["accessToken"], !capturedTok.isEmpty {
            accessToken = capturedTok
        }

        guard !publishableKey.isEmpty, !accessToken.isEmpty else {
            if !silent {
                statusText = "尚未检测到已登录状态，请先在上方页面完成登录后再点「同步登录状态」"
            }
            return false
        }

        // 已明确验证失效的旧令牌，直接忽略，避免陷入反复自动关闭循环
        if rejectedTokens.contains(accessToken) {
            if !silent {
                statusText = "上方页面仍停留在已过期的旧登录态，请先完成重新登录（或点左下角重置登录态）"
            }
            return false
        }

        let expiresAtMs: Double = {
            if let d = parsedDict["expiresAt"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
            if let i = parsedDict["expiresAt"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
            if let d = parsedDict["expires_at"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
            if let i = parsedDict["expires_at"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
            if let exp = WorkBuddyPlannerClient.extractJWTExpMs(from: accessToken) { return exp }
            return Date().timeIntervalSince1970 * 1000.0 + 3600_000.0
        }()

        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let host = URL(string: ep.origin)?.host?.lowercased() ?? ""
        let hostCookies = cookies.filter { c in
            let dom = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host.isEmpty || host == dom || host.hasSuffix(".\(dom)")
        }
        let rsc = hostCookies.first { $0.name == "__wb_rsc" }?.value ?? ""
        let cookieHeader: String? = hostCookies.isEmpty
            ? nil
            : hostCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

        let uid = WorkBuddyPlannerClient.extractUserID(from: parsedDict, jwt: accessToken) ?? ""
        let candidate = WorkBuddySessionCredentials(
            origin: ep.origin,
            sharecode: ep.sharecode,
            publishableKey: publishableKey,
            shareCookie: rsc,
            cookieHeader: cookieHeader,
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAtMs: expiresAtMs,
            userID: uid
        )

        statusText = "检测到登录态，正在验证云端权限…"
        guard let verified = await WorkBuddyPlannerClient.shared.verifyCredentials(candidate) else {
            rejectedTokens.insert(accessToken)
            await purgeHostWebsiteData(origin: ep.origin)
            if silent && !didAutoReloadAfterPurge, let url = URL(string: ep.shareURLString) {
                didAutoReloadAfterPurge = true
                statusText = "已自动清除过期旧会话，请在页面中重新登录"
                webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            } else {
                statusText = "检测到的是过期旧会话并已清理，请在上方页面重新完成登录"
            }
            return false
        }

        didCapture = true
        statusText = "验证通过，正在加载部门周工作台…"
        onSessionCaptured?(verified)
        return true
    }
}

/// 嵌入式网页登录 / 兜底完整网页浏览弹窗
struct WorkBuddyAuthSheet: View {
    let urlString: String
    /// `captureAndDismiss == true` 用于登录取凭证后自动回到原生页面；`false` 用于直接查看网页版完整后台
    var captureAndDismiss: Bool = true
    /// 若因为会话过期重新登录，打开弹窗前自动清理该域名旧会话缓存，防止反复拾取过期凭证
    var clearStaleSession: Bool = false
    /// 已知失效的旧 accessToken，拦截防止误捕获
    var rejectedAccessToken: String? = nil
    var onSignedIn: ((WorkBuddySessionCredentials) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = WorkBuddyWebAuthModel()
    @State private var probing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(DS.Palette.accent)
                }
                WebView(webView: model.webView)
                if captureAndDismiss {
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(DS.Palette.accent)
                        Text(model.statusText)
                            .font(DS.Font.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.xs)
                    .background(.thinMaterial)
                }
            }
            .navigationTitle(captureAndDismiss ? "登录部门周工作台" : "网页版工作台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { model.webView.goBack() } label: {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel("后退")
                    Button { model.webView.reload() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新页面")
                    if captureAndDismiss {
                        Button {
                            model.resetAndReload()
                        } label: {
                            Image(systemName: "trash.slash")
                        }
                        .accessibilityLabel("重置登录缓存")
                    }
                    if let url = URL(string: urlString) {
                        Link(destination: url) {
                            Image(systemName: "safari")
                        }
                        .accessibilityLabel("在浏览器中打开")
                    }
                    Spacer()
                    if captureAndDismiss {
                        Button(probing ? "验证中…" : "已完成登录 · 同步到 App") {
                            probing = true
                            Task {
                                let ok = await model.probeSession(silent: false)
                                probing = false
                                if ok { dismiss() }
                            }
                        }
                        .bold()
                        .disabled(probing)
                    }
                }
            }
            .onAppear {
                if captureAndDismiss {
                    model.onSessionCaptured = { creds in
                        onSignedIn?(creds)
                        dismiss()
                    }
                }
                model.load(
                    urlString: urlString,
                    clearStaleSession: clearStaleSession,
                    rejectedAccessToken: rejectedAccessToken
                )
            }
            .task {
                guard captureAndDismiss else { return }
                while !Task.isCancelled && !model.didCapture {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard !Task.isCancelled && !model.didCapture else { break }
                    _ = await model.probeSession(silent: true)
                }
            }
        }
    }
}
