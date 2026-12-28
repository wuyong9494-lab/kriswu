import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftReminder

/// All traffic, including any unexpected host or redirect, is intercepted.
private final class SatOpsFixture: URLProtocol, @unchecked Sendable {
    enum Mode { case normal, cookieOnly, change, bootstrapChange, mismatched, wrongPasswordSubject, pending, denied, redirect, expired, html, stalled }

    final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var mode = Mode.normal
        private var requests: [String] = []

        func reset(_ newMode: Mode) {
            lock.lock()
            defer { lock.unlock() }
            mode = newMode
            requests.removeAll()
        }

        func record(_ path: String) -> Mode {
            lock.lock()
            defer { lock.unlock() }
            requests.append(path)
            return mode
        }

        var paths: [String] {
            lock.lock()
            defer { lock.unlock() }
            return requests
        }
    }

    static let script = Script()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func bodyFields() throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let input = request.httpBodyStream {
            input.open()
            defer { input.close() }
            var buffer = [UInt8](repeating: 0, count: 512)
            while true {
                let length = input.read(&buffer, maxLength: buffer.count)
                if length <= 0 { break }
                data.append(contentsOf: buffer.prefix(length))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    override func startLoading() {
        guard let url = request.url else { return XCTFail("Missing API URL") }
        let path = (request.httpMethod ?? "") + " " + url.path
        let mode = Self.script.record(path)
        XCTAssertEqual(url.host, "satops.jl1.cn")
        XCTAssertEqual(url.scheme, "http")
        XCTAssertNil(url.query)
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == nil)
        var headers = ["Content-Type": "application/json"]
        var body = #"{"ok":true}"#
        var status = 200
        switch path {
        case "POST /api/login":
            XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie") == nil)
            body = #"{"user":{"id":"u1","must_change_password":false}}"#
            headers["Set-Cookie"] = "session=" + UUID().uuidString + "; Path=/api; HttpOnly"
            if mode == .cookieOnly { body = #"{"ok":true}"# }
            if mode == .change { body = #"{"user":{"id":"u1","must_change_password":true}}"# }
            if mode == .denied { status = 401; body = #"{"error":"untrusted-account-text"}"# }
            if mode == .redirect { status = 307; headers["Location"] = "https://example.invalid/" }
        case "GET /api/session":
            body = #"{"user":{"id":"u1","must_change_password":false}}"#
        case "GET /api/bootstrap":
            if mode == .stalled { return }
            let id = mode == .mismatched || mode == .wrongPasswordSubject ? "u2" : "u1"
            body = """
            {"session":{"user":{"id":"\(id)","must_change_password":\(mode == .bootstrapChange || mode == .wrongPasswordSubject)}},
             "profiles":[{"id":1,"user_id":"\(id)","display_name":"演示","role":"admin","active":true,"approved":\(mode != .pending)}],
             "groups":[],"works":[],"meetings":[],"logs":[]}
            """
            if mode == .expired { status = 401 }
        case "POST /api/carry-over":
            body = #"{"count":2}"#
        case "POST /api/works", "PUT /api/works/7":
            if let fields = try? bodyFields() {
                XCTAssertNil(fields["created_by"])
                XCTAssertEqual(fields.keys.contains("updated_at"), path.hasPrefix("PUT"))
                if fields["progress"] as? Int == 25 {
                    XCTAssertTrue(fields["meeting_note"] is NSNull)
                    XCTAssertNil(fields["completed_date"])
                }
            } else { XCTFail("Missing JSON body") }
            if mode == .html { body = "<html>Login</html>" }
        default: break
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class SatOpsClientTests: XCTestCase {
    private let api = SatOpsPlannerClient(protocolClasses: [SatOpsFixture.self])
    private let password = UUID().uuidString

    override func setUp() { SatOpsFixture.script.reset(.normal) }

    private func login() async throws -> Bool {
        try await api.signIn(username: "demo", password: password)
    }

    func testCookieOnlyResponseChecksSessionWithoutRepeatingLogin() async throws {
        SatOpsFixture.script.reset(.cookieOnly)
        let mustChange = try await login()
        XCTAssertFalse(mustChange)
        let snapshot = try await api.fetchSnapshot()
        XCTAssertEqual(snapshot.currentUserID, "u1")
        XCTAssertEqual(SatOpsFixture.script.paths, ["POST /api/login", "GET /api/session", "GET /api/bootstrap"])
    }

    func testNativeReadEditAndManagementRoutes() async throws {
        let required = try await login()
        XCTAssertFalse(required)
        let snapshot = try await api.fetchSnapshot()
        XCTAssertEqual(snapshot.currentUserID, "u1")
        let work = WorkBuddyWorkWritePayload(ownerID: "u1", ownerName: "演示", groupID: nil,
            weekKey: "2026-W25", itemType: .plan, title: "测试工作", description: nil, status: .inProgress,
            plannedDate: nil, completedDate: nil, progress: 5, priority: .normal, createdBy: "u1")
        try await api.addWork(work)
        try await api.updateWork(id: 7, payload: work)
        try await api.updateWork(id: 7, patch: WorkBuddyWorkPatch(progress: 25, meetingNote: .some(nil)))
        try await api.saveMeeting(weekKey: "2026-W25", meetingDate: nil, location: nil, hostUserID: nil, notes: "备注")
        let count = try await api.carryOverWorks(fromWeek: "2026-W25", toWeek: "2026-W26")
        XCTAssertEqual(count, 2)
        try await api.addGroup(name: "测试", description: nil)
        try await api.updateGroup(id: 3, name: "演示", description: nil)
        try await api.setMemberProfile(targetUID: "u2", role: .member, groupID: "3", managedGroupIDs: [])
        try await api.renameMember(targetUID: "u2", newName: "演示")
        try await api.approveMember(targetUID: "u2", pass: true)
        try await api.deleteMember(targetUID: "u2")
        try await api.restoreMember(targetUID: "u2")
        try await api.deleteGroup(id: 3)
        try await api.deleteWork(id: 7)
        await api.logAction(action: "测试", target: "", detail: "")
        await api.signOut()
        XCTAssertEqual(SatOpsFixture.script.paths, [
            "POST /api/login", "GET /api/bootstrap", "POST /api/works", "PUT /api/works/7", "PUT /api/works/7",
            "PUT /api/meetings/2026-W25", "POST /api/carry-over", "POST /api/groups", "PUT /api/groups/3",
            "PUT /api/profiles/u2/role", "PUT /api/profiles/u2/rename", "PUT /api/profiles/u2/approve",
            "PUT /api/profiles/u2/delete", "PUT /api/profiles/u2/restore", "DELETE /api/groups/3",
            "DELETE /api/works/7", "POST /api/logs", "POST /api/logout"
        ])
    }

    func testUnverifiedExpiredAndDifferentUserCannotWrite() async throws {
        for mode in [SatOpsFixture.Mode.mismatched, .wrongPasswordSubject, .expired] {
            SatOpsFixture.script.reset(mode)
            _ = try await login()
            do { try await api.deleteWork(id: 7); XCTFail() } catch WorkBuddyPlannerError.notSignedIn {}
            do { _ = try await api.fetchSnapshot(); XCTFail() } catch WorkBuddyPlannerError.sessionExpired {}
            do { try await api.deleteWork(id: 7); XCTFail() } catch WorkBuddyPlannerError.notSignedIn {}
            XCTAssertEqual(SatOpsFixture.script.paths, ["POST /api/login", "GET /api/bootstrap"])
        }
    }

    func testPendingAccountIsReadOnly() async throws {
        SatOpsFixture.script.reset(.pending)
        _ = try await login()
        let workspace = try await api.fetchSnapshot()
        XCTAssertEqual(workspace.currentProfile?.approved, false)
        do { try await api.deleteWork(id: 7); XCTFail() } catch WorkBuddyPlannerError.notSignedIn {}
        XCTAssertEqual(SatOpsFixture.script.paths, ["POST /api/login", "GET /api/bootstrap"])
    }

    func testForcedPasswordChangeBeforeBootstrapAndWrites() async throws {
        for mode in [SatOpsFixture.Mode.change, .bootstrapChange] {
            SatOpsFixture.script.reset(mode)
            let required = try await login()
            XCTAssertEqual(required, mode == .change)
            do { _ = try await api.fetchSnapshot(); XCTFail() } catch SatOpsPayloadError.passwordChangeRequired {}
            do { try await api.deleteWork(id: 7); XCTFail() } catch SatOpsPayloadError.passwordChangeRequired {}
            XCTAssertFalse(SatOpsFixture.script.paths.contains("DELETE /api/works/7"))
            SatOpsFixture.script.reset(.normal)
            try await api.changePassword(old: password, new: UUID().uuidString)
            _ = try await api.fetchSnapshot()
            XCTAssertEqual(SatOpsFixture.script.paths, ["POST /api/change-password", "GET /api/bootstrap"])
        }
    }

    func testNoRedirectRetryOrPrivateServerErrorText() async throws {
        for mode in [SatOpsFixture.Mode.redirect, .denied] {
            SatOpsFixture.script.reset(mode)
            do { _ = try await login(); XCTFail() } catch {
                XCTAssertFalse(error.localizedDescription.contains("untrusted-account-text"))
            }
            XCTAssertEqual(SatOpsFixture.script.paths, ["POST /api/login"])
        }
    }

    func testRejectHTMLResponseAndInvalidPathsWithoutResubmitting() async throws {
        SatOpsFixture.script.reset(.html)
        _ = try await login()
        _ = try await api.fetchSnapshot()
        do {
            try await api.updateWork(id: 7, patch: .init(progress: 30))
            XCTFail()
        } catch WorkBuddyPlannerError.decodingError {}
        do { try await api.deleteMember(targetUID: "../x"); XCTFail() } catch WorkBuddyPlannerError.invalidEndpoint {}
        XCTAssertEqual(SatOpsFixture.script.paths, ["POST /api/login", "GET /api/bootstrap", "PUT /api/works/7"])
    }

    func testChangingLoginInvalidatesAnInFlightBootstrap() async throws {
        SatOpsFixture.script.reset(.stalled)
        _ = try await login()
        let previous = Task { try await api.fetchSnapshot() }
        for _ in 0..<100 where !SatOpsFixture.script.paths.contains("GET /api/bootstrap") {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(SatOpsFixture.script.paths.contains("GET /api/bootstrap"))
        SatOpsFixture.script.reset(.normal)
        _ = try await login()
        do { _ = try await previous.value; XCTFail() } catch is CancellationError {}
        let current = try await api.fetchSnapshot()
        XCTAssertEqual(current.currentUserID, "u1")
    }
}
