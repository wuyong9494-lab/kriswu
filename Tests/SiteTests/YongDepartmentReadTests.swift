import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShiftReminder

/// Every request is intercepted. The second read returns a 304, then the server revokes approval.
private final class DepartmentFixtureProtocol: URLProtocol, @unchecked Sendable {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var current = 0
        func next(reset: Bool = false) -> Int {
            lock.lock()
            defer { lock.unlock() }
            current = reset ? 0 : current + 1
            return current
        }
    }
    private static let counter = Counter()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
        var body = ""
        var status = 200
        let etag = "\"sample-v1\""
        switch url.lastPathComponent {
        case "login":
            _ = Self.counter.next(reset: true)
            body = #"{"user":{"id":19,"must_change_password":0}}"#
        case "bootstrap":
            let number = Self.counter.next()
            let conditional = request.value(forHTTPHeaderField: "If-None-Match")
            if number == 1 {
                client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
                return
            }
            if number == 3 {
                guard conditional == etag else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
                status = 304
            } else {
                guard conditional == nil else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
                let approved = number == 2
                body = #"{"session":{"user":{"id":19}},"profiles":[{"id":7,"user_id":19,"display_name":"模拟","role":"member","active":true,"approved":\#(approved),"deleted":false}],"groups":[],"works":[],"meetings":[],"logs":[]}"#
            }
        case "logout": break
        default: status = 403
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                              headerFields: ["ETag": etag]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: Data(body.utf8)) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class YongDepartmentReadTests: XCTestCase {
    func testRetryThenConditionalReadAndFreshApproval() async throws {
        let client = SatOpsPlannerClient(protocolClasses: [DepartmentFixtureProtocol.self])
        for _ in 0..<2 {
            _ = try await client.signIn(username: "fixture", password: UUID().uuidString)
            let first = try await client.fetchSnapshot()
            XCTAssertEqual(first.currentProfile?.approved, true)
            let second = try await client.fetchSnapshot()
            XCTAssertEqual(first.currentProfile, second.currentProfile)
            await client.requireFreshMembership()
            let revoked = try await client.fetchSnapshot()
            XCTAssertEqual(revoked.currentProfile?.approved, false)
            let pending = try await client.fetchSnapshot()
            XCTAssertEqual(pending.currentProfile?.approved, false)
            await client.signOut()
        }
    }
}
