import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A short-lived TEST alert subscription. No schedule IDs or source records.
enum DutyPush {
    struct Lease: Codable, Equatable, Sendable {
        let endpoint: String
        let cancellation: String
        let expires: Int
        func active(at now: Date) -> Bool {
            let remaining = Double(expires) - now.timeIntervalSince1970
            return remaining > 0 && remaining <= 3610
        }
    }

    enum Problem: Error { case invalid, expired, unavailable, forbidden }

    static let kind = "duty.test.alert.v1"

    static func make(endpoint: String, bearer: String, token: Data?, revoke: Bool = false) throws -> URLRequest {
        var request = try DutyMonitorAccess.request(endpoint: endpoint, bearer: bearer)
        guard request.url?.path == "/v1/subscriptions" else { throw Problem.invalid }
        request.httpMethod = revoke ? "DELETE" : "POST"
        if !revoke {
            guard let token, (16...256).contains(token.count) else { throw Problem.invalid }
            let hex = token.map { String(format: "%02x", $0) }.joined()
            request.httpBody = try JSONEncoder().encode(["device": hex, "kind": kind])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func decode(_ data: Data, endpoint: String, now: Date) throws -> Lease {
        struct Grant: Decodable { let cancellation: String; let expires: Int }
        guard data.count <= 1024, let grant = try? JSONDecoder().decode(Grant.self, from: data),
              grant.cancellation.utf8.count == 64,
              grant.cancellation.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw Problem.invalid }
        let lease = Lease(endpoint: endpoint, cancellation: grant.cancellation, expires: grant.expires)
        guard lease.active(at: now) else { throw Problem.expired }
        return lease
    }
}
