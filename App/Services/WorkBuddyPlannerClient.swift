import Foundation
import SwiftUI
import WebKit

/// WorkBuddy「部门周工作台」本机安全会话凭证（保存在系统钥匙串）
struct WorkBuddySessionCredentials: Codable, Equatable, Sendable {
    var origin: String
    var sharecode: String?
    var publishableKey: String
    var shareCookie: String
    var accessToken: String
    var refreshToken: String
    /// 过期时间戳（毫秒）
    var expiresAtMs: Double
    var userID: String

    var isUsable: Bool {
        !origin.isEmpty && !publishableKey.isEmpty && !accessToken.isEmpty
    }

    var needsRefresh: Bool {
        guard !refreshToken.isEmpty else { return false }
        let nowMs = Date().timeIntervalSince1970 * 1000.0
        return expiresAtMs > 0 && nowMs >= (expiresAtMs - 90_000.0)
    }

    static func loadFromKeychain() -> WorkBuddySessionCredentials? {
        guard let raw = Keychain.get(.workBuddyPlannerSession),
              !raw.isEmpty,
              let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WorkBuddySessionCredentials.self, from: data)
    }

    func saveToKeychain() {
        guard let data = try? JSONEncoder().encode(self),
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

    // MARK: - 全量拉取（5 张表并行）

    func fetchSnapshot() async throws -> WeeklyPlannerSnapshot {
        let creds = try await activeCredentials()
        async let profilesData = restRequest(method: "GET", path: "/profiles", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "display_name.asc"),
        ])
        async let groupsData = restRequest(method: "GET", path: "/groups", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "name.asc"),
        ])
        async let worksData = restRequest(method: "GET", path: "/works", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.desc"),
        ])
        async let meetingsData = restRequest(method: "GET", path: "/meetings", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "week_key.desc"),
        ])
        async let logsData = restRequest(method: "GET", path: "/audit_logs", query: [
            URLQueryItem(name: "select", value: "*"),
            URLQueryItem(name: "order", value: "created_at.desc"),
            URLQueryItem(name: "limit", value: "200"),
        ])

        let (pRaw, gRaw, wRaw, mRaw, lRaw) = try await (profilesData, groupsData, worksData, meetingsData, logsData)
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
                currentUserID: creds.userID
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

    // MARK: - 底层 HTTP & 自动续期

    private func callRPC(_ name: String, args: [String: Any]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: args)
        return try await restRequest(method: "POST", path: "/rpc/\(name)", query: [], body: body, returnRepresentation: false)
    }

    private func restRequest(method: String, path: String, query: [URLQueryItem],
                             body: Data? = nil, returnRepresentation: Bool = false,
                             allowRetryAfterRefresh: Bool = true) async throws -> Data {
        let creds = try await activeCredentials()
        guard var comps = URLComponents(string: "\(creds.origin)/.cloud/database/rest\(path)") else {
            throw WorkBuddyPlannerError.invalidEndpoint
        }
        if !query.isEmpty { comps.queryItems = query }
        guard let url = comps.url else { throw WorkBuddyPlannerError.invalidEndpoint }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if returnRepresentation {
            req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        }
        if !creds.shareCookie.isEmpty {
            req.setValue("__wb_rsc=\(creds.shareCookie)", forHTTPHeaderField: "Cookie")
        }

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw WorkBuddyPlannerError.networkError(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && allowRetryAfterRefresh {
            if (try? await refreshAccessToken(creds)) != nil {
                return try await restRequest(
                    method: method, path: path, query: query,
                    body: body, returnRepresentation: returnRepresentation,
                    allowRetryAfterRefresh: false
                )
            }
            throw WorkBuddyPlannerError.sessionExpired
        }
        if (200...299).contains(status) {
            return data
        }
        let msg = extractErrorMessage(from: data)
        if status == 401 || status == 403 && msg.lowercased().contains("jwt") {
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
            if let refreshed = try? await refreshAccessToken(creds) {
                return refreshed
            }
        }
        return creds
    }

    private func refreshAccessToken(_ creds: WorkBuddySessionCredentials) async throws -> WorkBuddySessionCredentials {
        guard !creds.refreshToken.isEmpty,
              let url = URL(string: "\(creds.origin)/.cloud/auth/v1/token") else {
            throw WorkBuddyPlannerError.sessionExpired
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(creds.publishableKey, forHTTPHeaderField: "x-wb-webapp-access-key")
        if !creds.shareCookie.isEmpty {
            req.setValue("__wb_rsc=\(creds.shareCookie)", forHTTPHeaderField: "Cookie")
        }
        let payload: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": creds.refreshToken,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WorkBuddyPlannerError.sessionExpired
        }
        let newAccess = (json["access_token"] as? String) ?? (json["accessToken"] as? String) ?? ""
        guard !newAccess.isEmpty else { throw WorkBuddyPlannerError.sessionExpired }
        let newRefresh = (json["refresh_token"] as? String) ?? (json["refreshToken"] as? String) ?? creds.refreshToken
        let expiresIn = (json["expires_in"] as? Double) ?? Double((json["expires_in"] as? Int) ?? 3600)
        let newExpiresMs = Date().timeIntervalSince1970 * 1000.0 + expiresIn * 1000.0
        let uid = Self.extractUserID(from: json, jwt: newAccess) ?? creds.userID

        var updated = creds
        updated.accessToken = newAccess
        updated.refreshToken = newRefresh
        updated.expiresAtMs = newExpiresMs
        updated.userID = uid
        setCredentials(updated)
        return updated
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

// MARK: - 内置 WebView 一次登录桥接器（自动提取 localStorage 会话 + __wb_rsc Cookie 写入钥匙串）

@MainActor
final class WorkBuddyWebAuthModel: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published var isLoading = false
    @Published var currentTitle = "登录部门周工作台"
    @Published var statusText = "请完成微信或 WorkBuddy 登录；登录成功后将自动同步到原生工作台"

    var onSessionCaptured: ((WorkBuddySessionCredentials) -> Void)?
    private var endpoint: WeeklyPlannerEndpoint?
    private(set) var didCapture = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        self.webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        self.webView.navigationDelegate = self
        self.webView.allowsBackForwardNavigationGestures = true
    }

    func load(urlString: String) {
        didCapture = false
        guard let ep = WeeklyPlannerEndpoint.parse(urlString),
              let url = URL(string: ep.shareURLString) else {
            statusText = "工作台链接无效，请返回检查地址"
            return
        }
        self.endpoint = ep
        webView.load(URLRequest(url: url))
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

    /// 从 WKWebView 的 localStorage 与 Cookie 中提取 WorkBuddy Cloud 会话
    @discardableResult
    func probeSession(silent: Bool) async -> Bool {
        guard !didCapture, let ep = endpoint else { return false }
        let js = """
        (() => {
          const out = [];
          try {
            for (let i = 0; i < localStorage.length; i++) {
              const k = localStorage.key(i);
              if (k && k.indexOf('workbuddy-cloud.session.') === 0) {
                out.push({ key: k, value: localStorage.getItem(k) || '' });
              }
            }
          } catch (e) {}
          return JSON.stringify(out);
        })()
        """
        guard let jsonStr = try? await webView.evaluateJavaScript(js) as? String,
              let data = jsonStr.data(using: .utf8),
              let items = try? JSONSerialization.jsonObject(with: data) as? [[String: String]],
              let first = items.first,
              let key = first["key"],
              let valStr = first["value"],
              let valData = valStr.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: valData) as? [String: Any] else {
            if !silent {
                statusText = "尚未检测到已登录状态，请先在上方页面完成登录后再点「同步登录状态」"
            }
            return false
        }

        let prefix = "workbuddy-cloud.session."
        let publishableKey = key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : ""
        let accessToken = (parsed["accessToken"] as? String) ?? (parsed["access_token"] as? String) ?? ""
        let refreshToken = (parsed["refreshToken"] as? String) ?? (parsed["refresh_token"] as? String) ?? ""
        let expiresAtMs: Double = {
            if let d = parsed["expiresAt"] as? Double { return d }
            if let i = parsed["expiresAt"] as? Int { return Double(i) }
            if let d = parsed["expires_at"] as? Double { return d > 1e12 ? d : d * 1000.0 }
            return Date().timeIntervalSince1970 * 1000.0 + 3600_000.0
        }()
        guard !publishableKey.isEmpty, !accessToken.isEmpty else {
            if !silent { statusText = "登录会话尚未就绪，请稍候两秒再点一次" }
            return false
        }

        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let host = URL(string: ep.origin)?.host?.lowercased() ?? ""
        let rsc = cookies.first { c in
            c.name == "__wb_rsc" && (host.isEmpty || host.hasSuffix(c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))))
        }?.value ?? ""

        let uid = WorkBuddyPlannerClient.extractUserID(from: parsed, jwt: accessToken) ?? ""
        let creds = WorkBuddySessionCredentials(
            origin: ep.origin,
            sharecode: ep.sharecode,
            publishableKey: publishableKey,
            shareCookie: rsc,
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAtMs: expiresAtMs,
            userID: uid
        )
        didCapture = true
        statusText = "登录成功，正在加载部门周工作台…"
        onSessionCaptured?(creds)
        return true
    }
}

/// 嵌入式网页登录 / 兜底完整网页浏览弹窗
struct WorkBuddyAuthSheet: View {
    let urlString: String
    /// `captureAndDismiss == true` 用于登录取凭证后自动回到原生页面；`false` 用于直接查看网页版完整后台
    var captureAndDismiss: Bool = true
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
                    if let url = URL(string: urlString) {
                        Link(destination: url) {
                            Image(systemName: "safari")
                        }
                        .accessibilityLabel("在浏览器中打开")
                    }
                    Spacer()
                    if captureAndDismiss {
                        Button(probing ? "同步中…" : "已完成登录 · 同步到 App") {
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
                model.load(urlString: urlString)
            }
            .task {
                guard captureAndDismiss else { return }
                while !Task.isCancelled && !model.didCapture {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled && !model.didCapture else { break }
                    _ = await model.probeSession(silent: true)
                }
            }
        }
    }
}
