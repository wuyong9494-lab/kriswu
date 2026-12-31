#if SWIFT_PACKAGE || HOURS_CLOUDBASE_TRIAL
import Foundation

/// A Testing session never authorizes the general gateway or the WeChat form.
enum DutyHoursAdminAccess {
    static let origin = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev"

    static func allows(_ action: String, url: URL?, method: String?, base: String) -> Bool {
        base == origin && method == "POST" && ["access", "wx-grant"].contains(action)
            && url?.absoluteString == origin + "/v1/hours/" + action
    }

    struct Ticket: Decodable, Sendable {
        let token: String
        let expiresAt: Int

        func usable(at now: Int) -> Bool {
            expiresAt > now + 5 && expiresAt <= now + 1860 &&
                (40...1024).contains(token.utf8.count) && token.hasPrefix("ha1.") &&
                token.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                    (97...122).contains($0) || [45, 46, 95].contains($0) }
        }
    }
}
#endif
