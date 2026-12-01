import Foundation

/// Domains indexed by WUMIND's unified cross-module global search.
public enum WuMindGlobalSearchDomain: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case conversation
    case work
    case workLog

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .conversation: return "对话"
        case .work: return "作品"
        case .workLog: return "留痕"
        }
    }

    public var symbolName: String {
        switch self {
        case .conversation: return "bubble.left.and.text.bubble.right"
        case .work: return "square.stack.3d.up"
        case .workLog: return "doc.text.magnifyingglass"
        }
    }
}

/// Lightweight domain-neutral candidate fed into `WuMindGlobalSearchEngine`.
public struct WuMindGlobalSearchItem: Equatable, Sendable {
    public let domain: WuMindGlobalSearchDomain
    public let targetID: String
    public let title: String
    public let body: String
    public let badge: String
    public let timestamp: Date

    public init(
        domain: WuMindGlobalSearchDomain,
        targetID: String,
        title: String,
        body: String,
        badge: String = "",
        timestamp: Date
    ) {
        self.domain = domain
        self.targetID = targetID
        self.title = title
        self.body = body
        self.badge = badge
        self.timestamp = timestamp
    }
}

/// Ranked unified search result returned to SwiftUI & AppIntents consumers.
public struct WuMindGlobalSearchHit: Identifiable, Equatable, Sendable {
    public let id: String
    public let domain: WuMindGlobalSearchDomain
    public let targetID: String
    public let title: String
    public let snippet: String
    public let badge: String
    public let timestamp: Date
    public let score: Int

    public init(
        domain: WuMindGlobalSearchDomain,
        targetID: String,
        title: String,
        snippet: String,
        badge: String,
        timestamp: Date,
        score: Int
    ) {
        self.id = "\(domain.rawValue):\(targetID)"
        self.domain = domain
        self.targetID = targetID
        self.title = title
        self.snippet = snippet
        self.badge = badge
        self.timestamp = timestamp
        self.score = score
    }
}

/// Deterministic, Sendable cross-module search ranker across WUMIND conversations,
/// creative studio works, and (strictly internal-only) Duty WorkLogs.
public enum WuMindGlobalSearchEngine {

    /// Tokenizes a query by whitespace/newlines while preserving CJK & technical terms.
    public static func tokenize(_ query: String) -> [String] {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// Searches and ranks heterogeneous items across allowed domains.
    ///
    /// Security invariant: whenever `allowDutyData == false`, `.workLog` candidates are
    /// unconditionally stripped even if `.workLog` was passed in `allowedDomains`.
    public static func search(
        query: String,
        items: [WuMindGlobalSearchItem],
        allowedDomains: Set<WuMindGlobalSearchDomain> = Set(WuMindGlobalSearchDomain.allCases),
        allowDutyData: Bool,
        limit: Int = 60
    ) -> [WuMindGlobalSearchHit] {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, limit > 0 else { return [] }

        var effectiveDomains = allowedDomains
        if !allowDutyData {
            effectiveDomains.remove(.workLog)
        }
        guard !effectiveDomains.isEmpty else { return [] }

        let tokens = tokenize(cleaned)
        guard !tokens.isEmpty else { return [] }

        let loweredPhrase = cleaned.lowercased()
        let loweredTokens = tokens.map { $0.lowercased() }

        var hits: [WuMindGlobalSearchHit] = []
        hits.reserveCapacity(min(items.count, limit))

        for item in items where effectiveDomains.contains(item.domain) {
            let titleTrimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let bodyTrimmed = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let badgeTrimmed = item.badge.trimmingCharacters(in: .whitespacesAndNewlines)

            let titleLower = titleTrimmed.lowercased()
            let bodyLower = bodyTrimmed.lowercased()
            let badgeLower = badgeTrimmed.lowercased()

            var score = 0
            var matchedAll = true
            var firstBodyMatchToken: String?

            for token in loweredTokens {
                let inTitle = titleLower.contains(token)
                let inBody = bodyLower.contains(token)
                let inBadge = badgeLower.contains(token)
                if !inTitle && !inBody && !inBadge {
                    matchedAll = false
                    break
                }
                if inTitle { score += 24 }
                if inBody {
                    score += 12
                    if firstBodyMatchToken == nil { firstBodyMatchToken = token }
                }
                if inBadge { score += 8 }
            }

            guard matchedAll else { continue }

            if titleLower == loweredPhrase {
                score += 120
            } else if titleLower.hasPrefix(loweredPhrase) {
                score += 80
            } else if titleLower.contains(loweredPhrase) {
                score += 50
            }

            if bodyLower.contains(loweredPhrase) {
                score += 32
            }

            let snippet = extractSnippet(
                body: bodyTrimmed,
                preferredNeedle: bodyLower.contains(loweredPhrase) ? loweredPhrase : firstBodyMatchToken,
                maxChars: 96
            )

            hits.append(
                WuMindGlobalSearchHit(
                    domain: item.domain,
                    targetID: item.targetID,
                    title: titleTrimmed.isEmpty ? "未命名条目" : titleTrimmed,
                    snippet: snippet,
                    badge: badgeTrimmed,
                    timestamp: item.timestamp,
                    score: score
                )
            )
        }

        hits.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.timestamp != rhs.timestamp { return lhs.timestamp > rhs.timestamp }
            return lhs.id < rhs.id
        }

        if hits.count > limit {
            return Array(hits.prefix(limit))
        }
        return hits
    }

    private static func extractSnippet(body: String, preferredNeedle: String?, maxChars: Int) -> String {
        let singleLine = body
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !singleLine.isEmpty else { return "" }
        guard singleLine.count > maxChars else { return singleLine }

        if let needle = preferredNeedle, !needle.isEmpty,
           let range = singleLine.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            let matchStartOffset = singleLine.distance(from: singleLine.startIndex, to: range.lowerBound)
            let leadContext = min(matchStartOffset, 24)
            let startIdx = singleLine.index(range.lowerBound, offsetBy: -leadContext)
            let remaining = singleLine.distance(from: startIdx, to: singleLine.endIndex)
            let take = min(remaining, maxChars)
            let endIdx = singleLine.index(startIdx, offsetBy: take)
            let prefix = startIdx > singleLine.startIndex ? "…" : ""
            let suffix = endIdx < singleLine.endIndex ? "…" : ""
            return "\(prefix)\(singleLine[startIdx..<endIdx])\(suffix)"
        }

        let endIdx = singleLine.index(singleLine.startIndex, offsetBy: maxChars)
        return "\(singleLine[..<endIdx])…"
    }
}
