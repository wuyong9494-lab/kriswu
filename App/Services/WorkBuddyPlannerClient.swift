import Foundation
import SwiftUI
import UIKit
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
            guard !shareCookie.isEmpty else { return header }
            var parts = header
                .split(separator: ";")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.hasPrefix("__wb_rsc=") }
            parts.append("__wb_rsc=\(shareCookie)")
            return parts.joined(separator: "; ")
        }
        return shareCookie.isEmpty ? nil : "__wb_rsc=\(shareCookie)"
    }

    var isUsable: Bool {
        WeeklyPlannerEndpoint.workBuddyEndpoint(origin) != nil && !publishableKey.isEmpty && !accessToken.isEmpty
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

    @discardableResult
    func saveToKeychain() -> Bool {
        var copy = self
        copy.expiresAtMs = Self.normalizeEpochMs(copy.expiresAtMs)
        guard let data = try? JSONEncoder().encode(copy),
              let raw = String(data: data, encoding: .utf8) else { return false }
        return Keychain.setWorkBuddySession(raw)
    }

    static func clearKeychain() {
        _ = Keychain.setWorkBuddySession("")
    }
}

/// 实网凭证校验结果：明确区分有效、服务端明确拒签（401）与临时网络/网关抖动，绝不误删刚登录的新会话
enum WorkBuddyVerifyResult: Sendable {
    case valid(WorkBuddySessionCredentials)
    case unauthorized(status: Int, detail: String)
    case transientError(status: Int, detail: String)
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
    private var sessionEpoch: Int = 0
    private var lastNonAuthRefreshFailure: (token: String, at: Date)?

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 35
        cfg.httpShouldSetCookies = false
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCache = nil
        self.session = URLSession(configuration: cfg)
    }

    @discardableResult
    func setCredentials(_ creds: WorkBuddySessionCredentials?) -> Bool {
        sessionEpoch &+= 1
        inFlightRefresh?.cancel()
        inFlightRefresh = nil
        lastNonAuthRefreshFailure = nil
        cachedCreds = creds
        if let creds {
            return creds.saveToKeychain()
        } else {
            WorkBuddySessionCredentials.clearKeychain()
            return true
        }
    }

    func currentCredentials() -> WorkBuddySessionCredentials? {
        if let cachedCreds, cachedCreds.isUsable { return cachedCreds }
        let loaded = WorkBuddySessionCredentials.loadFromKeychain()
        cachedCreds = loaded
        return loaded
    }

    /// 登出时尽力通知远端销毁会话，不阻塞本地退出
    func signOutRemoteBestEffort() async {
        guard let creds = currentCredentials(), creds.isUsable,
              let url = URL(string: "\(creds.origin)/.cloud/auth/v1/user/signout") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        if let cookie = creds.effectiveCookieHeader {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        req.httpBody = Data("{}".utf8)
        _ = try? await session.data(for: req)
    }

    /// 校验从 WebView 提取的凭证是否真实可用：
    /// 优先调用官方 SDK 端点 `GET /.cloud/auth/v1/user/me`（匿名或过期必返 401，有效则返回用户 `sub`），
    /// 并严格区分 401 失效与网络/5xx 临时抖动，绝不因瞬时波动误删用户刚登录的新会话。
    func verifyCredentials(_ candidate: WorkBuddySessionCredentials) async -> WorkBuddyVerifyResult {
        var creds = candidate
        if creds.shareCookie.isEmpty, let code = creds.sharecode, !code.isEmpty {
            if let cookie = await fetchShareCookie(origin: creds.origin, sharecode: code) {
                creds.shareCookie = cookie
            }
        }

        let first = await probeUserMe(with: creds)
        switch first {
        case .valid(let verified):
            return .valid(verified)
        case .transientError(let st, let msg):
            return .transientError(status: st, detail: msg)
        case .unauthorized(let st, let msg):
            guard !creds.refreshToken.isEmpty else {
                return .unauthorized(status: st, detail: msg)
            }
            do {
                let refreshed = try await performRefreshAccessToken(creds, persist: false)
                return await probeUserMe(with: refreshed)
            } catch WorkBuddyPlannerError.sessionExpired {
                return .unauthorized(status: st, detail: msg)
            } catch {
                return .transientError(status: 0, detail: error.localizedDescription)
            }
        }
    }

    private func probeUserMe(with creds: WorkBuddySessionCredentials) async -> WorkBuddyVerifyResult {
        guard let url = URL(string: "\(creds.origin)/.cloud/auth/v1/user/me") else {
            return .transientError(status: 0, detail: "无效工作台地址")
        }
        // 先携带干净的 SDK 请求头（不带可能冲突的第三方 Cookie），若遇代理网关 403/502 再带 __wb_rsc Cookie 重试
        let cookieVariants: [String?] = {
            let cleanShare = creds.shareCookie.isEmpty ? nil : "__wb_rsc=\(creds.shareCookie)"
            var list: [String?] = [cleanShare]
            if let full = creds.effectiveCookieHeader, full != cleanShare {
                list.append(full)
            }
            if cleanShare != nil {
                list.append(nil)
            }
            return list
        }()

        var lastResult: WorkBuddyVerifyResult = .transientError(status: 0, detail: "无法连接工作台")
        for cookieValue in cookieVariants {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
            req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(creds.origin, forHTTPHeaderField: "Origin")
            req.setValue("\(creds.origin)/", forHTTPHeaderField: "Referer")
            if let cookieValue, !cookieValue.isEmpty {
                req.setValue(cookieValue, forHTTPHeaderField: "Cookie")
            }

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: req)
            } catch {
                lastResult = .transientError(status: 0, detail: error.localizedDescription)
                continue
            }

            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(status) {
                var enriched = creds
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let isAnon = (json["is_anonymous"] as? Bool == true) || ((json["scope"] as? String) == "anonymous")
                    if isAnon {
                        return .unauthorized(status: 401, detail: "当前为匿名访客会话")
                    }
                    if let uid = Self.extractUserID(from: json, jwt: creds.accessToken), !uid.isEmpty {
                        enriched.userID = uid
                    }
                }
                return .valid(enriched)
            }
            let msg = extractErrorMessage(from: data)
            if status == 401 {
                return .unauthorized(status: status, detail: msg)
            }
            if status == 404 {
                // 兼容极老版本 WorkBuddy 后端：回退探查 profiles REST 接口
                return await probeProfilesFallback(with: creds)
            }
            lastResult = .transientError(status: status, detail: msg.isEmpty ? "HTTP \(status)" : msg)
        }
        return lastResult
    }

    private func probeProfilesFallback(with creds: WorkBuddySessionCredentials) async -> WorkBuddyVerifyResult {
        guard var comps = URLComponents(string: "\(creds.origin)/.cloud/database/rest/profiles") else {
            return .transientError(status: 0, detail: "无效工作台地址")
        }
        comps.queryItems = [
            URLQueryItem(name: "select", value: "user_id"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = comps.url else { return .transientError(status: 0, detail: "无效工作台地址") }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookie = creds.effectiveCookieHeader {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(status) {
                var enriched = creds
                if enriched.userID.isEmpty, let uid = Self.extractUserID(from: [:], jwt: enriched.accessToken) {
                    enriched.userID = uid
                }
                return .valid(enriched)
            }
            let msg = extractErrorMessage(from: data)
            if status == 401 { return .unauthorized(status: status, detail: msg) }
            return .transientError(status: status, detail: msg.isEmpty ? "HTTP \(status)" : msg)
        } catch {
            return .transientError(status: 0, detail: error.localizedDescription)
        }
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
        // audit_logs 对未审批新成员可能返回 403 RLS，降级为空数组但不吞掉 401 会话过期
        async let logsDataOpt: Data? = {
            do {
                return try await restRequest(method: "GET", path: "/audit_logs", query: [
                    URLQueryItem(name: "select", value: "*"),
                    URLQueryItem(name: "order", value: "created_at.desc"),
                    URLQueryItem(name: "limit", value: "200"),
                ], preResolvedCreds: creds)
            } catch WorkBuddyPlannerError.sessionExpired {
                throw WorkBuddyPlannerError.sessionExpired
            } catch {
                return nil
            }
        }()

        let (pRaw, gRaw, wRaw, mRaw, lRaw) = try await (profilesData, groupsData, worksData, meetingsData, logsDataOpt)
        let activeUID = cachedCreds?.userID ?? creds.userID
        let decoder = JSONDecoder()
        do {
            let profiles = try decoder.decode([WeeklyProfile].self, from: pRaw)
            let groups = try decoder.decode([WeeklyGroup].self, from: gRaw)
            let works = try decoder.decode([WeeklyWork].self, from: wRaw)
            let meetings = try decoder.decode([WeeklyMeeting].self, from: mRaw)
            let logs = lRaw.flatMap { try? decoder.decode([WeeklyAuditLog].self, from: $0) } ?? []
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

    @discardableResult
    func updateWork(id: Int, patch: WorkBuddyWorkPatch) async throws -> WeeklyWork? {
        var outgoing = patch
        outgoing.updatedAt = ISO8601DateFormatter().string(from: Date())
        let body = try JSONEncoder().encode(outgoing)
        let data = try await restRequest(
            method: "PATCH",
            path: "/works",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: body,
            returnRepresentation: true
        )
        return try verifyPatchedWorkResponse(data)
    }

    @discardableResult
    func updateWork(id: Int, payload: WorkBuddyWorkWritePayload) async throws -> WeeklyWork? {
        let envelope = WorkBuddyWorkUpdateEnvelope(
            payload: payload,
            updatedAt: ISO8601DateFormatter().string(from: Date())
        )
        let body = try JSONEncoder().encode(envelope)
        let data = try await restRequest(
            method: "PATCH",
            path: "/works",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: body,
            returnRepresentation: true
        )
        return try verifyPatchedWorkResponse(data)
    }

    /// PostgREST 在 RLS 拒绝写权限时仍可能返回 HTTP 200 + `[]`；显式校验至少更新了一行并返回权威记录。
    private func verifyPatchedWorkResponse(_ data: Data) throws -> WeeklyWork? {
        guard !data.isEmpty else { return nil }
        let rlsHint = "云端未更新该记录：若您的云端角色仍为「员工」，WorkBuddy 服务端行级权限（RLS）会拦截修改他人内容；请管理员在网页端将您的云端角色设为「管理员 / 主任」后即可同步修改全员内容。"
        if let rows = try? JSONDecoder().decode([WeeklyWork].self, from: data) {
            if rows.isEmpty {
                throw WorkBuddyPlannerError.serverError(403, rlsHint)
            }
            return rows.first
        }
        if let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any], rawArray.isEmpty {
            throw WorkBuddyPlannerError.serverError(403, rlsHint)
        }
        return nil
    }

    func deleteWork(id: Int) async throws {
        let data = try await restRequest(
            method: "DELETE",
            path: "/works",
            query: [URLQueryItem(name: "id", value: "eq.\(id)")],
            body: nil,
            returnRepresentation: true
        )
        _ = try verifyPatchedWorkResponse(data)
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
                             allowCookieRefresh: Bool = true,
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
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.httpBody = body
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(creds.origin, forHTTPHeaderField: "Origin")
        req.setValue("\(creds.origin)/", forHTTPHeaderField: "Referer")
        if body != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if returnRepresentation {
            req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        }
        if let cookie = creds.effectiveCookieHeader {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        // 前后台切换/Wi-Fi↔5G 瞬断时 iOS 会回收空闲 HTTP/2 连接（-1005/-1009），对 GET 最多重试 2 次、写操作对陈旧连接重试 1 次
        let maxAttempts = (method == "GET") ? 3 : 2
        var data = Data()
        var response: URLResponse = URLResponse()
        for attempt in 1...maxAttempts {
            do {
                (data, response) = try await session.data(for: req)
                break
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                let code = (error as? URLError)?.code
                // session 已开启 waitsForConnectivity，.timedOut / .notConnectedToInternet 说明持续无网，不再叠加 3×35s 重试
                let isTransientSocket: Bool = (method == "GET")
                    ? (code == .networkConnectionLost || code == .cannotConnectToHost)
                    : (code == .networkConnectionLost)
                if attempt < maxAttempts && isTransientSocket {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 350_000_000)
                    if Task.isCancelled { throw CancellationError() }
                    continue
                }
                throw WorkBuddyPlannerError.networkError(error.localizedDescription)
            }
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && allowRetryAfterRefresh {
            if let latest = cachedCreds, latest.isUsable, latest.accessToken != creds.accessToken {
                return try await restRequest(
                    method: method, path: path, query: query,
                    body: body, returnRepresentation: returnRepresentation,
                    allowRetryAfterRefresh: false,
                    allowCookieRefresh: allowCookieRefresh,
                    preResolvedCreds: latest
                )
            }
            if inFlightRefresh == nil {
                // 刚收到实时 HTTP 401 说明网络已恢复畅通，清除此前旧连接抖动留下的刷新冷却
                lastNonAuthRefreshFailure = nil
            }
            let refreshed = try await coalescedRefresh(from: creds)
            return try await restRequest(
                method: method, path: path, query: query,
                body: body, returnRepresentation: returnRepresentation,
                allowRetryAfterRefresh: false,
                allowCookieRefresh: allowCookieRefresh,
                preResolvedCreds: refreshed
            )
        }
        // 分享网关 Cookie (__wb_rsc) 过期时可能返回 403 或 HTML 拦截页；自动续签一次分享 Cookie 后重试
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let isGatewayIntercept = (status == 403 || contentType.contains("text/html"))
        if isGatewayIntercept && allowCookieRefresh, let code = creds.sharecode, !code.isEmpty {
            if let freshCookie = await fetchShareCookie(origin: creds.origin, sharecode: code), !freshCookie.isEmpty {
                var updated = creds
                updated.shareCookie = freshCookie
                persistUpdatedShareCookie(updated)
                return try await restRequest(
                    method: method, path: path, query: query,
                    body: body, returnRepresentation: returnRepresentation,
                    allowRetryAfterRefresh: allowRetryAfterRefresh,
                    allowCookieRefresh: false,
                    preResolvedCreds: updated
                )
            }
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

    private func persistUpdatedShareCookie(_ updated: WorkBuddySessionCredentials) {
        // 仅回写 shareCookie，不递增 sessionEpoch，绝不取消正在进行的 refresh_token 任务
        if var existing = cachedCreds, existing.accessToken == updated.accessToken {
            existing.shareCookie = updated.shareCookie
            cachedCreds = existing
            _ = existing.saveToKeychain()
        } else {
            cachedCreds = updated
            _ = updated.saveToKeychain()
        }
    }

    private func activeCredentials() async throws -> WorkBuddySessionCredentials {
        guard var creds = currentCredentials(), creds.isUsable else {
            throw WorkBuddyPlannerError.notSignedIn
        }
        if creds.shareCookie.isEmpty, let code = creds.sharecode, !code.isEmpty {
            if let cookie = await fetchShareCookie(origin: creds.origin, sharecode: code) {
                creds.shareCookie = cookie
                persistUpdatedShareCookie(creds)
            }
        }
        if creds.needsRefresh {
            do {
                return try await coalescedRefresh(from: creds)
            } catch WorkBuddyPlannerError.sessionExpired {
                throw WorkBuddyPlannerError.sessionExpired
            } catch {
                // 临时网络/网关抖动时不误清登录态，沿用当前凭证继续尝试
                return creds
            }
        }
        return creds
    }

    private func coalescedRefresh(from creds: WorkBuddySessionCredentials) async throws -> WorkBuddySessionCredentials {
        if let latest = cachedCreds, latest.isUsable, latest.accessToken != creds.accessToken, !latest.needsRefresh {
            return latest
        }
        // 短冷却（4 秒）防止 5 路并行瞬时重试风暴，同时绝不把用户手动下拉刷新锁死 60 秒！
        if let fail = lastNonAuthRefreshFailure,
           fail.token == creds.refreshToken,
           Date().timeIntervalSince(fail.at) < 4 {
            throw WorkBuddyPlannerError.networkError("网络波动，请稍后重试刷新会话")
        }
        if let existing = inFlightRefresh {
            return try await existing.value
        }
        let startEpoch = sessionEpoch
        let task = Task<WorkBuddySessionCredentials, Error> {
            try await self.performRefreshAccessToken(creds, persist: true, expectedEpoch: startEpoch)
        }
        inFlightRefresh = task
        defer { inFlightRefresh = nil }
        return try await task.value
    }

    private func performRefreshAccessToken(_ creds: WorkBuddySessionCredentials, persist: Bool,
                                           expectedEpoch: Int? = nil) async throws -> WorkBuddySessionCredentials {
        guard !creds.refreshToken.isEmpty else {
            throw WorkBuddyPlannerError.sessionExpired
        }
        // 官方 @tencent-ai/workbuddy-cloud-sdk 端点：POST /.cloud/auth/v1/token（不带 query，JSON body 传 grant_type）
        let candidateEndpoints = [
            "\(creds.origin)/.cloud/auth/v1/token",
            "\(creds.origin)/.cloud/auth/v1/token?grant_type=refresh_token",
        ]
        var lastError: Error = WorkBuddyPlannerError.networkError("刷新会话失败")
        for (idx, endpoint) in candidateEndpoints.enumerated() {
            guard let url = URL(string: endpoint) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
            req.setValue(creds.origin, forHTTPHeaderField: "Origin")
            req.setValue("\(creds.origin)/", forHTTPHeaderField: "Referer")
            if let cookie = creds.effectiveCookieHeader {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            let payload: [String: String] = [
                "grant_type": "refresh_token",
                "refresh_token": creds.refreshToken,
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: payload)

            var fetchedData: Data?
            var fetchedResponse: URLResponse?
            for attempt in 1...2 {
                do {
                    (fetchedData, fetchedResponse) = try await session.data(for: req)
                    break
                } catch {
                    if error is CancellationError || (error as? URLError)?.code == .cancelled {
                        throw CancellationError()
                    }
                    // 后台切回前台时旧 HTTP/2 连接被 iOS 回收会报 -1005，自动换新连接重试一次再记冷却
                    if attempt == 1, (error as? URLError)?.code == .networkConnectionLost {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                        continue
                    }
                    lastNonAuthRefreshFailure = (creds.refreshToken, Date())
                    lastError = WorkBuddyPlannerError.networkError(error.localizedDescription)
                    break
                }
            }
            guard let data = fetchedData, let response = fetchedResponse else {
                break
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(status),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let newAccess = (json["access_token"] as? String) ?? (json["accessToken"] as? String) ?? ""
                guard !newAccess.isEmpty else { throw WorkBuddyPlannerError.sessionExpired }
                let newRefresh = (json["refresh_token"] as? String) ?? (json["refreshToken"] as? String) ?? creds.refreshToken
                // 优先采用服务端相对 TTL (expires_in)，完全免疫 iPhone 系统时钟偏差
                let newExpiresMs: Double = {
                    if let sec = json["expires_in"] as? Double, sec > 0 {
                        return Date().timeIntervalSince1970 * 1000.0 + sec * 1000.0
                    }
                    if let sec = json["expires_in"] as? Int, sec > 0 {
                        return Date().timeIntervalSince1970 * 1000.0 + Double(sec) * 1000.0
                    }
                    if let d = json["expires_at"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
                    if let i = json["expires_at"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
                    if let d = json["expiresAt"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
                    if let i = json["expiresAt"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
                    if let exp = Self.extractJWTExpMs(from: newAccess) { return exp }
                    return Date().timeIntervalSince1970 * 1000.0 + 3600_000.0
                }()
                let uid = Self.extractUserID(from: json, jwt: newAccess) ?? creds.userID

                var updated = creds
                updated.accessToken = newAccess
                updated.refreshToken = newRefresh
                updated.expiresAtMs = newExpiresMs
                updated.userID = uid
                lastNonAuthRefreshFailure = nil
                if persist {
                    // 若期间已触发新的登录/登出代际，禁止旧刷新任务覆写新凭证
                    if expectedEpoch == nil || expectedEpoch == sessionEpoch {
                        cachedCreds = updated
                        _ = updated.saveToKeychain()
                    }
                }
                return updated
            }
            let msg = extractErrorMessage(from: data)
            let lowerMsg = msg.lowercased()
            if status == 401 || lowerMsg.contains("invalid_grant") || lowerMsg.contains("invalid_client") {
                throw WorkBuddyPlannerError.sessionExpired
            }
            if idx == 0 && (status == 400 || status == 404 || status == 405) {
                lastError = WorkBuddyPlannerError.serverError(status, msg)
                continue
            }
            lastNonAuthRefreshFailure = (creds.refreshToken, Date())
            lastError = WorkBuddyPlannerError.serverError(status, msg)
            break
        }
        throw lastError
    }

    private func fetchShareCookie(origin: String, sharecode: String) async -> String? {
        guard var comps = URLComponents(string: origin) else { return nil }
        comps.path = "/"
        comps.queryItems = [URLQueryItem(name: "sharecode", value: sharecode)]
        guard let url = comps.url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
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
        // WorkBuddy /v1/token 与 /v1/user/me 直接把用户 ID 放在顶层 sub / uid
        for key in ["sub", "uid", "user_id", "id"] {
            if let s = json[key] as? String, !s.isEmpty { return s }
        }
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

// MARK: - 内置 WebView 一次登录桥接器（对齐官方 SDK、绝不误删 OAuth 新会话）

@MainActor
final class WorkBuddyWebAuthModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    @Published var isLoading = false
    @Published var currentTitle = "登录部门周工作台"
    @Published var statusText = "请完成微信或 WorkBuddy 登录；验证成功后将自动同步到原生工作台"

    var onSessionCaptured: (@MainActor (WorkBuddySessionCredentials) async -> Void)?
    var passiveSyncOnly = false
    private var endpoint: WeeklyPlannerEndpoint?
    private(set) var didCapture = false
    private var isPurging = false
    private var didAutoReloadAfterPurge = false
    private var rejectedTokens = Set<String>()
    private var lastSyncedAccessToken: String?
    private var inFlightProbeTask: Task<Bool, Never>?

    private static let mobileSafariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// 退出登录时清理 WorkBuddy 宿主域名的本地认证缓存，绝不破坏第三方 OAuth 域或 PKCE sessionStorage
    static func clearHostAuthStorage(origin: String) async {
        let store = WKWebsiteDataStore.default()
        let host = URL(string: origin)?.host?.lowercased() ?? ""
        let types: Set<String> = [WKWebsiteDataTypeLocalStorage]
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { rec in
            let name = rec.displayName.lowercased()
            return !host.isEmpty && (host == name || host.hasSuffix(".\(name)") || name.hasSuffix(".\(host)"))
        }
        if !matching.isEmpty {
            await store.removeData(ofTypes: types, for: matching)
        }
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        // 被动监听同域 /.cloud/ 请求头（同时检查 Request.headers 与 init.headers），
        // 仅捕获官方 SDK 头部 x-wb-webapp-access-key 与 /.cloud/ 的 Bearer Token，防止第三方 OAuth 污染
        let observerJS = """
        (() => {
          if (window.__wbHeaderObserverInstalled) return;
          window.__wbHeaderObserverInstalled = true;
          window.__wbCapturedHeaders = { accessToken: '', publishableKey: '' };
          const isCloudURL = (u) => {
            if (!u) return false;
            const s = String(u);
            return s.indexOf('/.cloud/') !== -1 || s.indexOf('workbuddy') !== -1;
          };
          const capture = (k, v, allowBearer) => {
            if (!k || !v) return;
            const lk = String(k).toLowerCase();
            const sv = String(v).trim();
            if (allowBearer && lk === 'authorization' && sv.toLowerCase().startsWith('bearer ')) {
              const tok = sv.slice(7).trim();
              if (tok.length > 16) window.__wbCapturedHeaders.accessToken = tok;
            } else if (lk === 'x-wb-webapp-access-key' || (lk === 'apikey' && sv.startsWith('wbpk_'))) {
              if (sv.length > 8) window.__wbCapturedHeaders.publishableKey = sv;
            }
          };
          const scanHeaders = (h, allowBearer) => {
            if (!h) return;
            if (h instanceof Headers) { h.forEach((v, k) => capture(k, v, allowBearer)); }
            else if (Array.isArray(h)) { h.forEach(p => { if (p && p.length >= 2) capture(p[0], p[1], allowBearer); }); }
            else if (typeof h === 'object') { Object.keys(h).forEach(k => capture(k, h[k], allowBearer)); }
          };
          const origFetch = window.fetch;
          if (typeof origFetch === 'function') {
            window.fetch = function(input, init) {
              try {
                const reqUrl = (typeof input === 'string') ? input : (input && input.url ? input.url : '');
                const allowBearer = isCloudURL(reqUrl);
                if (typeof Request !== 'undefined' && input instanceof Request && input.headers) {
                  scanHeaders(input.headers, allowBearer);
                }
                if (init && init.headers) {
                  scanHeaders(init.headers, allowBearer);
                }
              } catch (e) {}
              return origFetch.apply(this, arguments);
            };
          }
          const origOpen = XMLHttpRequest.prototype.open;
          XMLHttpRequest.prototype.open = function(method, url) {
            try { this.__wbReqUrl = url ? String(url) : ''; } catch (e) {}
            return origOpen.apply(this, arguments);
          };
          const origSetHeader = XMLHttpRequest.prototype.setRequestHeader;
          XMLHttpRequest.prototype.setRequestHeader = function(k, v) {
            try { capture(k, v, isCloudURL(this.__wbReqUrl || '')); } catch (e) {}
            return origSetHeader.apply(this, arguments);
          };
        })();
        """
        config.userContentController.addUserScript(
            WKUserScript(source: observerJS, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.webView.customUserAgent = Self.mobileSafariUA
        self.webView.navigationDelegate = self
        self.webView.uiDelegate = self
        self.webView.allowsBackForwardNavigationGestures = true
    }

    func load(urlString: String, clearStaleSession: Bool = false, rejectedAccessToken: String? = nil) {
        didCapture = false
        didAutoReloadAfterPurge = false
        rejectedTokens.removeAll()
        if let rejectedAccessToken, !rejectedAccessToken.isEmpty {
            rejectedTokens.insert(rejectedAccessToken)
        }
        guard let ep = WeeklyPlannerEndpoint.workBuddyEndpoint(urlString),
              let url = URL(string: ep.shareURLString) else {
            statusText = "工作台链接无效，请返回检查地址"
            return
        }
        self.endpoint = ep
        if clearStaleSession {
            statusText = "正在清理过期登录态，请稍候重新完成登录…"
            Task {
                await purgeLocalAuthStorage(origin: ep.origin)
                self.statusText = "请完成微信或 WorkBuddy 登录；验证成功后将自动同步到原生工作台"
                self.webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        } else {
            webView.load(URLRequest(url: url))
        }
    }

    /// 仅清理当前 WorkBuddy 工作台域名的旧 localStorage 认证键（绝不清理 sessionStorage PKCE 或 __wb_rsc Cookie）
    func resetAndReload() {
        guard let ep = endpoint, let url = URL(string: ep.shareURLString) else { return }
        didCapture = false
        didAutoReloadAfterPurge = false
        statusText = "已重置页面登录缓存，请重新登录…"
        Task {
            await purgeLocalAuthStorage(origin: ep.origin)
            self.webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
    }

    private func purgeLocalAuthStorage(origin: String) async {
        isPurging = true
        defer { isPurging = false }
        let expectedHost = URL(string: origin)?.host?.lowercased() ?? ""
        if let currentHost = webView.url?.host?.lowercased(), !expectedHost.isEmpty, currentHost == expectedHost {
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
        await Self.clearHostAuthStorage(origin: origin)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        if WeeklyPlannerEndpoint.isReportHost(url.host) {
            statusText = "请返回部门周工作台，选择「打开部门周报」。"
            isLoading = false
            decisionHandler(.cancel)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if ["http", "https", "about", "blob", "data", "javascript"].contains(scheme) || scheme.isEmpty {
            decisionHandler(.allow)
            return
        }
        // 支持跳转微信 / 企业微信 / WorkBuddy 客户端完成 App 授权登录
        if ["weixin", "wechat", "wxwork", "mqq", "workbuddy"].contains(scheme) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        if let t = webView.title, !t.isEmpty { currentTitle = t }
        Task { await probeSession(silent: true, allowPassiveSync: passiveSyncOnly) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        let nsErr = error as NSError
        if nsErr.code == NSURLErrorCancelled || nsErr.code == 102 { return }
        statusText = "页面加载受阻：\(error.localizedDescription)，可点底部刷新重试"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        let nsErr = error as NSError
        if nsErr.code == NSURLErrorCancelled || nsErr.code == 102 { return }
        statusText = "连接工作台失败：\(error.localizedDescription)，可点底部刷新重试"
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target="_blank" 或 OAuth 弹窗直接在当前 WebView 打开，避免点击登录无响应
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @Sendable () -> Void) {
        guard let presenter = Self.topViewController() else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: "提示", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        presenter.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard let presenter = Self.topViewController() else {
            completionHandler(false)
            return
        }
        let alert = UIAlertController(title: "确认", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in completionHandler(true) })
        presenter.present(alert, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }

    // MARK: - 会话探测与实网双重校验

    /// 从 WKWebView 的同源 storage、拦截请求头与 Cookie 中提取并校验 WorkBuddy Cloud 会话；
    /// 合并并发探查避免用户点击「已完成登录 · 同步到 App」被定时轮询吞掉。
    @discardableResult
    func probeSession(silent: Bool, allowPassiveSync: Bool = false) async -> Bool {
        if let existing = inFlightProbeTask {
            let previous = await existing.value
            if previous || silent { return previous }
        }
        let task = Task<Bool, Never> { @MainActor in
            await self.performProbeSession(silent: silent, allowPassiveSync: allowPassiveSync)
        }
        inFlightProbeTask = task
        let result = await task.value
        inFlightProbeTask = nil
        return result
    }

    private func performProbeSession(silent: Bool, allowPassiveSync: Bool) async -> Bool {
        guard (!didCapture || allowPassiveSync), !isPurging, let ep = endpoint else { return false }

        // 1. 严格限定当前页面位于目标工作台域名，且不在 OAuth 回调兑换中（避免破坏 PKCE）
        let expectedHost = URL(string: ep.origin)?.host?.lowercased() ?? ""
        guard let currentURL = webView.url,
              let currentHost = currentURL.host?.lowercased(),
              !expectedHost.isEmpty,
              currentHost == expectedHost else {
            if !silent {
                statusText = "当前正处于第三方授权页，请完成授权跳转回部门周工作台后再同步"
            }
            return false
        }

        if let comps = URLComponents(url: currentURL, resolvingAgainstBaseURL: false) {
            let oauthParamNames: Set<String> = ["code", "state", "provider", "ticket", "auth_code"]
            let inCallback = (comps.queryItems ?? []).contains { item in
                oauthParamNames.contains(item.name.lowercased()) && !(item.value ?? "").isEmpty
            }
            if inCallback {
                if !silent {
                    statusText = "正在完成云端授权回调，请稍候 1–2 秒…"
                }
                return false
            }
        }

        let js = """
        (() => {
          const out = { items: [], headers: window.__wbCapturedHeaders || { accessToken: '', publishableKey: '' } };
          const collect = (storage) => {
            if (!storage) return;
            try {
              for (let i = 0; i < storage.length; i++) {
                const k = storage.key(i);
                if (!k) continue;
                const v = storage.getItem(k) || '';
                if (k.indexOf('workbuddy-cloud.session.') === 0 || (v.indexOf('access_token') !== -1 || v.indexOf('accessToken') !== -1)) {
                  out.items.push({ key: k, value: v });
                }
              }
            } catch (e) {}
          };
          collect(window.localStorage);
          collect(window.sessionStorage);
          return JSON.stringify(out);
        })()
        """
        guard let jsonStr = try? await webView.evaluateJavaScript(js) as? String,
              let data = jsonStr.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if !silent {
                statusText = "尚未检测到已登录状态，请先在上方页面完成登录后再点「同步到 App」"
            }
            return false
        }

        let items = (root["items"] as? [[String: String]]) ?? []
        let headers = (root["headers"] as? [String: String]) ?? [:]
        let prefix = "workbuddy-cloud.session."

        let headerPubKey = headers["publishableKey"] ?? ""
        let headerAccessToken = headers["accessToken"] ?? ""

        // 优先检查标准 workbuddy-cloud.session.<publishableKey> 条目，跳过匿名/已拒绝条目
        let orderedItems = items.sorted { a, b in
            let ap = (a["key"] ?? "").hasPrefix(prefix)
            let bp = (b["key"] ?? "").hasPrefix(prefix)
            return ap && !bp
        }

        struct CandidateEntry {
            var publishableKey: String
            var accessToken: String
            var refreshToken: String
            var parsedDict: [String: Any]
        }

        var chosen: CandidateEntry?
        var sawOnlyRejected = false

        for entry in orderedItems {
            guard let key = entry["key"],
                  let valStr = entry["value"],
                  let valData = valStr.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: valData) as? [String: Any] else { continue }
            let nested = (parsed["currentSession"] as? [String: Any])
                ?? (parsed["session"] as? [String: Any])
                ?? parsed
            let userObj = (nested["user"] as? [String: Any]) ?? (parsed["user"] as? [String: Any])
            let isAnon = (nested["isAnonymous"] as? Bool == true)
                || (nested["is_anonymous"] as? Bool == true)
                || (userObj?["isAnonymous"] as? Bool == true)
                || (userObj?["is_anonymous"] as? Bool == true)
                || ((nested["scope"] as? String) == "anonymous")
            if isAnon { continue }

            let tok = (nested["accessToken"] as? String) ?? (nested["access_token"] as? String) ?? ""
            if tok.isEmpty { continue }
            if rejectedTokens.contains(tok) {
                sawOnlyRejected = true
                continue
            }
            let rtok = (nested["refreshToken"] as? String) ?? (nested["refresh_token"] as? String) ?? ""
            let pk = key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : headerPubKey
            if pk.isEmpty { continue }
            chosen = CandidateEntry(publishableKey: pk, accessToken: tok, refreshToken: rtok, parsedDict: nested)
            break
        }

        if chosen == nil, !headerPubKey.isEmpty, !headerAccessToken.isEmpty {
            if rejectedTokens.contains(headerAccessToken) {
                sawOnlyRejected = true
            } else {
                chosen = CandidateEntry(
                    publishableKey: headerPubKey,
                    accessToken: headerAccessToken,
                    refreshToken: "",
                    parsedDict: [:]
                )
            }
        }

        guard let picked = chosen else {
            if !silent {
                statusText = sawOnlyRejected
                    ? "上方页面仍停留在已过期的旧登录态，请先完成重新登录（或点左下角重置登录缓存）"
                    : "尚未检测到已登录状态，请先在上方页面完成登录后再点「同步到 App」"
            }
            return false
        }

        if allowPassiveSync && picked.accessToken == lastSyncedAccessToken {
            return false
        }

        let expiresAtMs: Double = {
            if let d = picked.parsedDict["expiresAt"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
            if let i = picked.parsedDict["expiresAt"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
            if let d = picked.parsedDict["expires_at"] as? Double { return WorkBuddySessionCredentials.normalizeEpochMs(d) }
            if let i = picked.parsedDict["expires_at"] as? Int { return WorkBuddySessionCredentials.normalizeEpochMs(Double(i)) }
            if let exp = WorkBuddyPlannerClient.extractJWTExpMs(from: picked.accessToken) { return exp }
            return Date().timeIntervalSince1970 * 1000.0 + 3600_000.0
        }()

        // 过滤已过期 Cookie 并按名称去重（精确 host / 更长 path 优先）
        let now = Date()
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let matchingCookies = cookies.filter { c in
            if let exp = c.expiresDate, exp <= now { return false }
            let dom = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return expectedHost.isEmpty || expectedHost == dom || expectedHost.hasSuffix(".\(dom)")
        }
        var dedupByName: [String: HTTPCookie] = [:]
        for c in matchingCookies {
            if let existing = dedupByName[c.name] {
                let existingExact = existing.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == expectedHost
                let newExact = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == expectedHost
                if (!existingExact && newExact) || (existingExact == newExact && c.path.count > existing.path.count) {
                    dedupByName[c.name] = c
                }
            } else {
                dedupByName[c.name] = c
            }
        }
        let dedupedCookies = dedupByName.values.sorted { $0.name < $1.name }
        let rsc = dedupByName["__wb_rsc"]?.value ?? ""
        let cookieHeader: String? = dedupedCookies.isEmpty
            ? nil
            : dedupedCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")

        let uid = WorkBuddyPlannerClient.extractUserID(from: picked.parsedDict, jwt: picked.accessToken) ?? ""
        let candidate = WorkBuddySessionCredentials(
            origin: ep.origin,
            sharecode: ep.sharecode,
            publishableKey: picked.publishableKey,
            shareCookie: rsc,
            cookieHeader: cookieHeader,
            accessToken: picked.accessToken,
            refreshToken: picked.refreshToken,
            expiresAtMs: expiresAtMs,
            userID: uid
        )

        if !allowPassiveSync {
            statusText = "检测到登录态，正在验证云端权限…"
        }

        let verifyResult = await WorkBuddyPlannerClient.shared.verifyCredentials(candidate)
        switch verifyResult {
        case .valid(let verified):
            return await finishCapturedSession(verified, allowPassiveSync: allowPassiveSync)

        case .transientError(_, let detail):
            // 绝不把网络抖动或网关 5xx 当成过期会话，也不清缓存、不刷新页面
            if !allowPassiveSync {
                statusText = "已检测到登录态，但验证接口暂时波动（\(detail)），请稍候或点右下角重试"
            }
            return false

        case .unauthorized(_, _):
            // 二次兜底：在 WKWebView 自身上下文直接调用 /.cloud/auth/v1/user/me 交叉验证；
            // 防止 URLSession 代理/Cookie 差异误杀刚刚登录成功的新会话！
            let inPageCheck = await crossCheckUserMeInWebView(
                publishableKey: candidate.publishableKey,
                accessToken: candidate.accessToken
            )
            switch inPageCheck {
            case .confirmedValid(let pageUserID):
                var verified = candidate
                if let pageUserID, !pageUserID.isEmpty { verified.userID = pageUserID }
                return await finishCapturedSession(verified, allowPassiveSync: allowPassiveSync)

            case .inconclusive(let detail):
                if !allowPassiveSync {
                    statusText = "校验暂时未能完成（\(detail)），请稍候再点右下角同步"
                }
                return false

            case .confirmedUnauthorized:
                if allowPassiveSync { return false }
                rejectedTokens.insert(picked.accessToken)
                await purgeLocalAuthStorage(origin: ep.origin)
                if silent && !didAutoReloadAfterPurge, let url = URL(string: ep.shareURLString) {
                    didAutoReloadAfterPurge = true
                    statusText = "已自动清除过期旧会话，请在页面中重新登录"
                    webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
                } else {
                    statusText = "检测到的是过期旧会话并已清理，请在上方页面重新完成登录"
                }
                return false
            }
        }
    }

    private func finishCapturedSession(_ verified: WorkBuddySessionCredentials, allowPassiveSync: Bool) async -> Bool {
        lastSyncedAccessToken = verified.accessToken
        if allowPassiveSync {
            await onSessionCaptured?(verified)
            return true
        }
        didCapture = true
        statusText = "验证通过，正在加载部门周工作台…"
        await onSessionCaptured?(verified)
        return true
    }

    private enum InPageUserMeResult {
        case confirmedValid(userID: String?)
        case confirmedUnauthorized
        case inconclusive(String)
    }

    /// 在 WKWebView 自身同源上下文调用官方 SDK `GET /.cloud/auth/v1/user/me` 进行二次交叉验证
    private func crossCheckUserMeInWebView(publishableKey: String, accessToken: String) async -> InPageUserMeResult {
        let js = """
        const resp = await fetch('/.cloud/auth/v1/user/me', {
          method: 'GET',
          credentials: 'include',
          headers: {
            'Accept': 'application/json',
            'x-wb-webapp-access-key': pk,
            'Authorization': 'Bearer ' + tok
          }
        });
        const text = await resp.text();
        return JSON.stringify({ status: resp.status, body: text });
        """
        do {
            let raw = try await webView.callAsyncJavaScript(
                js,
                arguments: ["pk": publishableKey, "tok": accessToken],
                in: nil,
                contentWorld: .page
            )
            guard let str = raw as? String,
                  let data = str.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let status = obj["status"] as? Int else {
                return .inconclusive("页面校验无响应")
            }
            if (200...299).contains(status) {
                let bodyStr = (obj["body"] as? String) ?? ""
                if let bodyData = bodyStr.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                    let isAnon = (json["is_anonymous"] as? Bool == true) || ((json["scope"] as? String) == "anonymous")
                    if isAnon { return .confirmedUnauthorized }
                    let uid = WorkBuddyPlannerClient.extractUserID(from: json, jwt: accessToken)
                    return .confirmedValid(userID: uid)
                }
                return .confirmedValid(userID: nil)
            }
            if status == 401 {
                return .confirmedUnauthorized
            }
            return .inconclusive("HTTP \(status)")
        } catch {
            return .inconclusive(error.localizedDescription)
        }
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
    var onAppearanceChange: ((Bool) -> Void)? = nil
    var onSignedIn: (@MainActor (WorkBuddySessionCredentials) async -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = WorkBuddyWebAuthModel()
    @State private var probing = false
    @State private var hasLoadedInitialURL = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(DS.Palette.accent)
                        .accessibilityLabel("正在加载工作台")
                }
                WebView(webView: model.webView)
                if captureAndDismiss {
                    BrowserStatusNote(text: model.statusText)
                }
            }
            .navigationTitle(captureAndDismiss ? "登录部门周工作台" : "网页版工作台")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if captureAndDismiss {
                        Menu {
                            if let url = URL(string: urlString) {
                                Link(destination: url) {
                                    Label("在浏览器中打开", systemImage: "safari")
                                }
                            }
                            Button { model.resetAndReload() } label: {
                                Label("重置登录缓存", systemImage: "trash.slash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多网页操作")
                    } else if let url = URL(string: urlString) {
                        Link(destination: url) { Image(systemName: "safari") }
                            .accessibilityLabel("在浏览器中打开")
                    }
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
                    Spacer()
                    if captureAndDismiss {
                        Button(probing ? "验证中…" : "同步到 App") {
                            probing = true
                            Task {
                                _ = await model.probeSession(silent: false, allowPassiveSync: false)
                                probing = false
                            }
                        }
                        .bold()
                        .disabled(probing)
                    }
                }
            }
            .onAppear {
                onAppearanceChange?(true)
                model.passiveSyncOnly = !captureAndDismiss
                if captureAndDismiss {
                    model.onSessionCaptured = { creds in
                        await onSignedIn?(creds)
                        dismiss()
                    }
                } else {
                    model.onSessionCaptured = { creds in
                        await onSignedIn?(creds)
                    }
                }
                guard !hasLoadedInitialURL else { return }
                hasLoadedInitialURL = true
                model.load(
                    urlString: urlString,
                    clearStaleSession: clearStaleSession,
                    rejectedAccessToken: rejectedAccessToken
                )
            }
            .onDisappear {
                onAppearanceChange?(false)
            }
            .task {
                if captureAndDismiss {
                    while !Task.isCancelled && !model.didCapture {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled && !model.didCapture else { break }
                        _ = await model.probeSession(silent: true, allowPassiveSync: false)
                    }
                } else {
                    // 网页版兜底模式：定期把网页端可能刷新轮换后的新令牌同步回本机钥匙串，防止原生端被踢下线
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        guard !Task.isCancelled else { break }
                        _ = await model.probeSession(silent: true, allowPassiveSync: true)
                    }
                }
            }
        }
    }
}
