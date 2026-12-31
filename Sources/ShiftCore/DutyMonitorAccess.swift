import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// An explicit, foreground-only, read-only connection. No discovery, redirects,
/// query credentials, cookies, roster identifiers or app secrets.
enum DutyMonitorAccess {
    enum Failure: Error {
        case address, token, forbidden, limited, unavailable, response
    }

    struct Grant: Equatable, Sendable {
        let administrator: UUID
        let member: String
        let epoch: Int

        init?(administrator: UUID?, approvedMember: String?, epoch: Int,
              internalAccount: Bool, demo: Bool, adminRole: Bool) {
            guard internalAccount, !demo, adminRole, let administrator, let member = approvedMember,
                  !member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            self.administrator = administrator
            self.member = member
            self.epoch = epoch
        }
    }

    static func request(endpoint: String, bearer: String) throws -> URLRequest {
        let value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 1024,
              value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }), !value.contains("\\"),
              let parts = URLComponents(string: value), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(), !host.isEmpty,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
                  !part.isEmpty && part.count <= 63 && part.first != "-" && part.last != "-" &&
                  part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }), !value.contains("%"), (1...65535).contains(parts.port ?? 443),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              let url = parts.url else { throw Failure.address }
        let token = bearer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4096).contains(token.utf8.count), token.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || "-._~+/=".contains($0))
        }) else { throw Failure.token }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return request
    }

    static func validate(status: Int, type: String?, length: Int64) throws {
        switch status {
        case 401, 403: throw Failure.forbidden
        case 429: throw Failure.limited
        case 200: break
        case 500...599: throw Failure.unavailable
        default: throw Failure.response
        }
        guard type?.lowercased() == "application/json", length <= 65536 else { throw Failure.response }
    }

    /// Only fixed wording and counts may leave the private, unlocked detail page.
    static func announcement(_ events: [DutyMonitor.Event]) -> String? {
        let open = events.filter { $0.state == .active }
        let critical = open.filter { $0.level == .critical }.count
        let closed = events.count - open.count
        var lines = [String]()
        if critical > 0 { lines.append("紧急告警 \(critical) 条") }
        if open.count > critical { lines.append("异常提醒 \(open.count - critical) 条") }
        if closed > 0 { lines.append("已恢复 \(closed) 条") }
        return lines.isEmpty ? nil : "遥测监控，" + lines.joined(separator: "，") + "。请核对监控平台。"
    }
}
