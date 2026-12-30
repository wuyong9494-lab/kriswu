import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The department service authenticates with its own session cookie. Never attach
/// a roster password, WorkBuddy token, or a cookie from the shared web view.
actor SatOpsPlannerClient: WeeklyPlannerService {
    private final class SameOriginOnly: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    private let protocolClasses: [AnyClass]?
    private var session: URLSession?
    private var subject: String?
    private var passwordChangeRequired = false
    private var snapshotVerified = false
    // Private to a single authenticated session, never cached to disk.
    private var checkedBootstrap: (validator: String, body: Data)?
    private var bootstrapGeneration = 0

    private func invalidateBootstrap() {
        bootstrapGeneration &+= 1
        checkedBootstrap = nil
    }

    // Explicit permission checks must request a fresh document, even within the auto-refresh window.
    func requireFreshMembership() {
        invalidateBootstrap()
    }

    init(protocolClasses: [AnyClass]? = nil) {
        self.protocolClasses = protocolClasses
    }

    deinit { session?.invalidateAndCancel() }

    private func newSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        // Each ephemeral configuration owns a fresh, in-memory cookie store.
        config.httpShouldSetCookies = true
        if let protocolClasses { config.protocolClasses = protocolClasses }
        return URLSession(configuration: config, delegate: SameOriginOnly(), delegateQueue: nil)
    }

    private func clearSession() {
        session?.invalidateAndCancel()
        session = nil
        invalidateBootstrap()
        subject = nil
        snapshotVerified = false
        passwordChangeRequired = false
    }

    /// The UI requires explicit consent for this unencrypted intranet endpoint.
    /// A new attempt never inherits or mutates another attempt's cookies.
    func signIn(username: String, password: String) async throws -> Bool {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !password.isEmpty else {
            throw WorkBuddyPlannerError.serverError(400, "请输入部门账号和密码")
        }
        clearSession()
        let fresh = newSession()
        session = fresh
        do {
            let result = try await request("POST", "/login", body: json(["username": name, "password": password]))
            guard session === fresh else { throw CancellationError() }
            // Some versions only return a cookie and confirmation on POST.
            // Resolve that same ephemeral session once, never repeat the login.
            let details: Data
            if result.isEmpty || (try? SatOpsPayload.userID(result)) == nil {
                details = try await request("GET", "/session")
                guard session === fresh else { throw CancellationError() }
            } else {
                details = result
            }
            subject = try SatOpsPayload.userID(details)
            passwordChangeRequired = try SatOpsPayload.mustChangePassword(details)
            return passwordChangeRequired
        } catch {
            guard session === fresh else { throw CancellationError() }
            clearSession()
            if error is SatOpsPayloadError { throw WorkBuddyPlannerError.decodingError("未确认部门账号，请重新登录") }
            throw error
        }
    }

    func changePassword(old: String, new: String) async throws {
        guard let current = session, subject != nil else { throw WorkBuddyPlannerError.notSignedIn }
        guard !old.isEmpty, new.count >= 8 else {
            throw WorkBuddyPlannerError.serverError(400, "请填写原密码，新密码至少 8 位")
        }
        try await request("POST", "/change-password", body: json(["oldPassword": old, "newPassword": new]))
        guard session === current else { throw CancellationError() }
        passwordChangeRequired = false
    }

    func signOut() async {
        let old = session
        let wasSignedIn = subject != nil
        session = nil
        invalidateBootstrap()
        subject = nil
        snapshotVerified = false
        passwordChangeRequired = false
        guard let old else { return }
        defer { old.invalidateAndCancel() }
        // Detach before suspending. A new login must never receive this reply.
        if wasSignedIn, let logout = try? makeRequest("POST", "/logout", body: nil) {
            _ = try? await old.data(for: logout)
        }
    }

    func fetchSnapshot() async throws -> WeeklyPlannerSnapshot {
        guard let current = session, let subject else { throw WorkBuddyPlannerError.notSignedIn }
        let previous = bootstrapGeneration
        let data = try await request("GET", "/bootstrap")
        guard previous == bootstrapGeneration else { throw CancellationError() }
        guard session === current else { throw CancellationError() }
        do {
            let snapshot = try SatOpsPayload.decodeBootstrap(data, expectedUserID: subject)
            snapshotVerified = snapshot.currentProfile.map { $0.approved && $0.active && !$0.deleted } ?? false
            if !snapshotVerified { checkedBootstrap = nil }
            return snapshot
        } catch SatOpsPayloadError.passwordChangeRequired {
            snapshotVerified = false
            checkedBootstrap = nil
            passwordChangeRequired = true
            throw SatOpsPayloadError.passwordChangeRequired
        } catch SatOpsPayloadError.unauthenticated {
            clearSession()
            throw WorkBuddyPlannerError.sessionExpired
        } catch {
            snapshotVerified = false
            checkedBootstrap = nil
            throw WorkBuddyPlannerError.decodingError("部门工作台数据格式异常，请刷新后再试")
        }
    }

    func addWork(_ payload: WorkBuddyWorkWritePayload) async throws {
        try await request("POST", "/works", body: workBody(payload, updating: false))
    }

    @discardableResult
    func updateWork(id: Int, payload: WorkBuddyWorkWritePayload) async throws -> WeeklyWork? {
        try await request("PUT", "/works/\(id)", body: workBody(payload, updating: true))
        // SatOps confirms writes by status. The shared store fetches a new
        // bootstrap snapshot rather than merging partial responses as works.
        return nil
    }

    @discardableResult
    func updateWork(id: Int, patch: WorkBuddyWorkPatch) async throws -> WeeklyWork? {
        try await request("PUT", "/works/\(id)", body: workBody(patch, updating: true))
        return nil
    }

    private func workBody<T: Encodable>(_ payload: T, updating: Bool) throws -> Data {
        let encoded = try JSONEncoder().encode(payload)
        guard var fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw WorkBuddyPlannerError.decodingError("请检查工作项内容")
        }
        // SatOps infers the author from the session, unlike the WorkBuddy table.
        fields.removeValue(forKey: "created_by")
        if updating {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            fields["updated_at"] = iso.string(from: Date())
        }
        return try json(fields)
    }

    func deleteWork(id: Int) async throws {
        try await request("DELETE", "/works/\(id)")
    }

    func saveMeeting(weekKey: String, meetingDate: String?, location: String?,
                     hostUserID: String?, notes: String?) async throws {
        try await request("PUT", "/meetings/\(segment(weekKey))", body: json([
            "meeting_date": nullable(meetingDate), "location": location ?? "",
            "host_user_id": nullable(hostUserID), "notes": notes ?? ""
        ]))
    }

    func carryOverWorks(fromWeek: String, toWeek: String) async throws -> Int {
        struct Result: Decodable { let count: Int }
        let response = try await request("POST", "/carry-over", body: json(["fromWeek": fromWeek, "toWeek": toWeek]))
        guard let result = try? JSONDecoder().decode(Result.self, from: response), result.count >= 0 else {
            throw WorkBuddyPlannerError.decodingError("未确认顺延数量，请先刷新核对")
        }
        return result.count
    }

    func addGroup(name: String, description: String?) async throws {
        try await request("POST", "/groups", body: json(["name": name, "description": nullable(description)]))
    }

    func updateGroup(id: Int, name: String, description: String?) async throws {
        try await request("PUT", "/groups/\(id)", body: json(["name": name, "description": nullable(description)]))
    }

    func deleteGroup(id: Int) async throws {
        try await request("DELETE", "/groups/\(id)")
    }

    func bootstrapProfile(displayName: String, groupID: String?) async throws {
        throw WorkBuddyPlannerError.serverError(403, "请联系部门管理员为当前账号建立成员档案")
    }

    func createMember(displayName: String, role: WeeklyRole, groupID: String?) async throws -> String {
        struct Result: Decodable { let username: String? }
        let response = try await request("POST", "/profiles", body: json([
            "display_name": displayName, "role": role.rawValue, "group_id": nullable(groupID)
        ]))
        return (try? JSONDecoder().decode(Result.self, from: response))?.username ?? displayName
    }

    func resetPassword(targetUID: String) async throws {
        try await request("PUT", "/profiles/\(segment(targetUID))/reset-password")
    }

    func setMemberProfile(targetUID: String, role: WeeklyRole, groupID: String?, managedGroupIDs: [String]) async throws {
        try await request("PUT", "/profiles/\(segment(targetUID))/role", body: json([
            "role": role.rawValue, "group_id": nullable(groupID), "managed_group_ids": managedGroupIDs
        ]))
    }

    func renameMember(targetUID: String, newName: String) async throws {
        try await request("PUT", "/profiles/\(segment(targetUID))/rename", body: json(["name": newName]))
    }

    func approveMember(targetUID: String, pass: Bool) async throws {
        try await request("PUT", "/profiles/\(segment(targetUID))/approve", body: json(["pass": pass]))
    }

    func deleteMember(targetUID: String) async throws {
        try await request("PUT", "/profiles/\(segment(targetUID))/delete")
    }

    func restoreMember(targetUID: String) async throws {
        try await request("PUT", "/profiles/\(segment(targetUID))/restore")
    }

    func logAction(action: String, target: String, detail: String) async {
        _ = try? await request("POST", "/logs", body: json(["action": action, "target": target, "detail": detail]))
    }

    private func segment(_ raw: String) throws -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        guard !raw.isEmpty, raw != ".", raw != "..", !raw.contains("/"), !raw.contains("\\"),
              let encoded = raw.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw WorkBuddyPlannerError.invalidEndpoint
        }
        return encoded
    }

    private func nullable(_ value: String?) -> Any {
        if let value, !value.isEmpty { return value }
        return NSNull()
    }

    private func json(_ fields: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: fields)
    }

    private func makeRequest(_ method: String, _ path: String, body: Data?) throws -> URLRequest {
        guard let url = URL(string: "http://satops.jl1.cn/api" + path) else {
            throw WorkBuddyPlannerError.invalidEndpoint
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body
        return req
    }

    @discardableResult
    private func request(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        guard let current = session else { throw WorkBuddyPlannerError.notSignedIn }
        if path != "/login" && path != "/session" {
            guard subject != nil else { throw WorkBuddyPlannerError.notSignedIn }
            if path != "/change-password" {
                guard !passwordChangeRequired else { throw SatOpsPayloadError.passwordChangeRequired }
                guard snapshotVerified || path == "/bootstrap" else { throw WorkBuddyPlannerError.notSignedIn }
            }
        }
        var req = try makeRequest(method, path, body: body)
        let isRead = method == "GET" && path == "/bootstrap"
        if method != "GET" { invalidateBootstrap() }
        let generation = bootstrapGeneration
        let previous = isRead ? checkedBootstrap : nil
        if let previous { req.setValue(previous.validator, forHTTPHeaderField: "If-None-Match") }
        let data: Data
        let response: URLResponse
        do {
            do {
                (data, response) = try await current.data(for: req)
            } catch let failure as URLError where DutyReadPolicy.retry(method: method, path: path, attempt: 0, errorCode: failure.code) {
                try await Task.sleep(nanoseconds: 600_000_000)
                guard session === current, generation == bootstrapGeneration else { throw CancellationError() }
                (data, response) = try await current.data(for: req)
            }
        } catch {
            guard session === current, !Task.isCancelled else { throw CancellationError() }
            throw WorkBuddyPlannerError.networkError("无法访问部门工作台，请核对可信网络后重试")
        }
        guard session === current else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse, http.url == req.url else {
            throw WorkBuddyPlannerError.invalidEndpoint
        }
        let code = http.statusCode
        if isRead {
            guard generation == bootstrapGeneration, !Task.isCancelled else { throw CancellationError() }
            if code == 304, let previous,
               http.value(forHTTPHeaderField: "ETag").map({ $0 == previous.validator }) ?? true {
                return previous.body
            }
            checkedBootstrap = nil
            // No suspension before fetchSnapshot validates the subject and approval.
            if code == 200, data.count <= 4 * 1024 * 1024,
               let validator = DutyReadPolicy.validator(http.value(forHTTPHeaderField: "ETag")) {
                checkedBootstrap = (validator, data)
            }
        }
        if path == "/login", [400, 401, 403].contains(code) {
            throw WorkBuddyPlannerError.serverError(code, "登录失败，请核对部门账号和密码")
        }
        switch code {
        case 200..<300: break
        case 300..<400: throw WorkBuddyPlannerError.invalidEndpoint
        case 401:
            clearSession()
            throw WorkBuddyPlannerError.sessionExpired
        case 403:
            throw WorkBuddyPlannerError.serverError(code, "无权执行此操作，请联系部门管理员")
        case 409: throw WorkBuddyPlannerError.serverError(code, "数据已变更，请刷新核对")
        case 429: throw WorkBuddyPlannerError.serverError(code, "操作频繁，请稍后再试")
        default: throw WorkBuddyPlannerError.serverError(code, "请检查输入或联系部门管理员")
        }
        // Never surface a raw error body: it may contain private account data.
        if !data.isEmpty && path != "/bootstrap" {
            guard let value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
                throw WorkBuddyPlannerError.decodingError("未能确认操作结果，请刷新核对")
            }
            if let object = value as? [String: Any],
               (object["error"] != nil && !(object["error"] is NSNull)) || (object["ok"] as? Bool) == false {
                throw WorkBuddyPlannerError.serverError(code, "操作未确认，请刷新核对")
            }
        }
        return data
    }
}
