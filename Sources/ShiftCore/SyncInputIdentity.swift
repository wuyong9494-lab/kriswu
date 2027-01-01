import Foundation

/// 一轮排班同步实际使用的输入。成功时间、提示文字等记账字段不会让本轮失效。
public struct SyncInputIdentity: Equatable, Sendable {
    public let aliases: [String]
    public let sourceURL: String
    public let sourceUsername: String
    public let syncViaWeb: Bool

    public init(aliases: [String], sourceURL: String, sourceUsername: String, syncViaWeb: Bool) {
        self.aliases = aliases
        self.sourceURL = sourceURL
        self.sourceUsername = sourceUsername
        self.syncViaWeb = syncViaWeb
    }

    /// 每次异步等待回来后，旧结果只有在输入没变、任务没取消时才能继续提交。
    public func canCommit(current: Self, isCancelled: Bool) -> Bool {
        !isCancelled && self == current
    }

    /// A verified personal response can complete the first binding without
    /// replacing any dates with the (potentially shorter) team roster.
    func identifyingFirstUser(mine: [DayKey: String], roster: Roster, matcher: ShiftMatcher) -> Self? {
        guard aliases.isEmpty, let name = RosterExtractor.identify(mine: mine, roster: roster, matcher: matcher),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Self(aliases: [name], sourceURL: sourceURL, sourceUsername: sourceUsername, syncViaWeb: syncViaWeb)
    }

    func canCommitDesktop(current: Self, requestedPage: String, currentPage: String,
                          isCancelled: Bool, restricted: Bool) -> Bool {
        !restricted && requestedPage == currentPage && canCommit(current: current, isCancelled: isCancelled)
    }

    /// 等待中的调用方是否还需要一次新同步。已取消的任务即使输入相同也不能吞掉新请求。
    public func requiresNewRun(after previous: Self?, previousCancelled: Bool,
                               userInitiated: Bool, previousUserInitiated: Bool) -> Bool {
        previousCancelled || previous != self || (userInitiated && !previousUserInitiated)
    }
}

/// 值班站与周报是两个独立来源。这里只识别已发布的旧默认入口和它的站内页面。
public enum DutySite {
    public static let defaultAddress = "https://cgtelemetrymobile.jl1.cn/duty/"

    public static func origin(_ source: String) -> String? {
        let raw = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.contains("\\"), let parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              parts.user == nil, parts.password == nil, let host = parts.host?.lowercased(),
              !host.isEmpty, !host.contains("%"), !host.contains("/") else { return nil }
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { return nil }
        let standard = (scheme == "https" ? 443 : 80) == port
        return scheme + "://" + host + (standard ? "" : ":\(port)")
    }

    public static func sameOrigin(_ url: URL?, as source: String) -> Bool {
        guard let url, let expected = origin(source) else { return false }
        return origin(url.absoluteString) == expected
    }

    public static func isLegacyDefault(_ source: String) -> Bool {
        let raw = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard origin(raw) == "http://1.92.90.60:58961",
              let parts = URLComponents(string: raw), parts.query == nil,
              ["", "/"].contains(parts.percentEncodedPath) else { return false }
        return ["", "/", "/duty", "/duty/", "/mine", "/mine/"].contains(parts.percentEncodedFragment ?? "")
    }

    public static func effectiveAddress(_ source: String) -> String {
        let raw = source.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty || isLegacyDefault(raw) ? defaultAddress : source
    }

    public static func desktopURL(_ source: String) -> URL? {
        let raw = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let address = effectiveAddress(raw)
        guard origin(address) != nil, var parts = URLComponents(string: address) else { return nil }
        parts.query = nil
        if origin(address) == origin(defaultAddress) {
            // 新站由 /duty/ 提供应用入口，不退回站点根路径或把旧版 hash 路由拼两次。
            parts.path = "/duty/"
            parts.fragment = nil
        } else {
            if parts.path.isEmpty { parts.path = "/" }
            parts.fragment = "/duty"
        }
        return parts.url
    }
}
