import Foundation

/// Deep links into WUMIND conversations and works (used by Lock Screen Live Activities & Spotlight).
/// Distinct from Duty deep links (`shiftreminder://day/...`, `shiftreminder://capture/...`), so both
/// internal and external WUMIND users can open their own WUMIND links while Duty stays isolated.
public enum WuMindDeepLink: Equatable, Sendable {
    case conversation(UUID)
    case work(String)
    case works
    case newChat
    case voice
    case studio(String)

    public var url: URL {
        switch self {
        case .conversation(let id):
            return URL(string: "shiftreminder://wumind/chat/\(id.uuidString)")!
        case .work(let id):
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
            let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
            return URL(string: "shiftreminder://wumind/work/\(encoded)")!
        case .works:
            return URL(string: "shiftreminder://wumind/works")!
        case .newChat:
            return URL(string: "shiftreminder://wumind/new")!
        case .voice:
            return URL(string: "shiftreminder://wumind/voice")!
        case .studio(let name):
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
            let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
            return URL(string: "shiftreminder://wumind/studio/\(encoded)")!
        }
    }

    public static func parse(_ url: URL) -> WuMindDeepLink? {
        guard url.scheme?.lowercased() == "shiftreminder",
              url.host?.lowercased() == "wumind" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let kind = parts.first?.lowercased() else { return nil }
        switch kind {
        case "chat":
            guard parts.count >= 2, let uuid = UUID(uuidString: parts[1]) else { return nil }
            return .conversation(uuid)
        case "work":
            guard parts.count >= 2 else { return nil }
            let workID = parts[1].removingPercentEncoding ?? parts[1]
            let clean = workID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count <= 128 else { return nil }
            return .work(clean)
        case "works":
            return .works
        case "new":
            return .newChat
        case "voice":
            return .voice
        case "studio":
            guard parts.count >= 2 else { return nil }
            let studioID = (parts[1].removingPercentEncoding ?? parts[1])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !studioID.isEmpty, studioID.count <= 32 else { return nil }
            return .studio(studioID)
        default:
            return nil
        }
    }
}

/// Pure-Swift policy for per-account WUMIND CoreSpotlight indexing.
///
/// Privacy & isolation invariants:
/// - Only WUMIND conversations and completed works are ever indexed (never internal Duty schedules,
///   work logs, roster data, or TenderShareInbox items).
/// - Domain and unique identifiers always carry the sanitized account `ownerID`.
/// - Opening a Spotlight result verifies `parsed.ownerID == sanitizedActiveOwnerID` before navigating,
///   so even a lingering Spotlight entry on a shared device can never open another account's data.
/// - Snippets strip Markdown noise and redact accidental secret tokens (`sk-`, `wm_`, `Bearer `).
public enum WuMindSpotlightPolicy: Sendable {
    public enum Target: Equatable, Sendable {
        case conversation(UUID)
        case work(String)
    }

    public struct ParsedIdentifier: Equatable, Sendable {
        public let ownerID: String
        public let target: Target

        public init(ownerID: String, target: Target) {
            self.ownerID = ownerID
            self.target = target
        }
    }

    private static let domainPrefix = "wumind.account."
    private static let chatPrefix = "wumind.chat."
    private static let workPrefix = "wumind.work."

    public static let maxIndexedConversations = 80
    public static let maxIndexedWorks = 60

    public static func domainIdentifier(for ownerID: String) -> String {
        domainPrefix + WuMindAccountStorageScope.sanitize(ownerID)
    }

    public static func conversationIdentifier(ownerID: String, conversationID: UUID) -> String {
        "\(chatPrefix)\(WuMindAccountStorageScope.sanitize(ownerID)).\(conversationID.uuidString)"
    }

    public static func workIdentifier(ownerID: String, workID: String) -> String {
        "\(workPrefix)\(WuMindAccountStorageScope.sanitize(ownerID)).\(workID)"
    }

    public static func parseUniqueIdentifier(_ raw: String) -> ParsedIdentifier? {
        if raw.hasPrefix(chatPrefix) {
            let rest = String(raw.dropFirst(chatPrefix.count))
            guard let dot = rest.firstIndex(of: ".") else { return nil }
            let owner = String(rest[..<dot])
            let idPart = String(rest[rest.index(after: dot)...])
            guard !owner.isEmpty, let uuid = UUID(uuidString: idPart) else { return nil }
            return ParsedIdentifier(ownerID: owner, target: .conversation(uuid))
        }
        if raw.hasPrefix(workPrefix) {
            let rest = String(raw.dropFirst(workPrefix.count))
            guard let dot = rest.firstIndex(of: ".") else { return nil }
            let owner = String(rest[..<dot])
            let workID = String(rest[rest.index(after: dot)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !owner.isEmpty, !workID.isEmpty, workID.count <= 128 else { return nil }
            return ParsedIdentifier(ownerID: owner, target: .work(workID))
        }
        return nil
    }

    /// Returns `true` only if the parsed Spotlight item belongs to the currently active WUMIND account.
    public static func canOpen(_ parsed: ParsedIdentifier, activeOwnerID: String) -> Bool {
        parsed.ownerID == WuMindAccountStorageScope.sanitize(activeOwnerID)
    }

    /// Never write Spotlight entries in Demo mode.
    public static func shouldIndex(ownerID: String, isDemo: Bool) -> Bool {
        guard !isDemo else { return false }
        return !WuMindAccountStorageScope.sanitize(ownerID).isEmpty
    }

    /// Produces a compact, single-line Spotlight description with Markdown decoration stripped and
    /// accidental API keys / session tokens redacted so secrets never leak into system Spotlight UI.
    public static func sanitizedSnippet(from raw: String, limit: Int = 180) -> String {
        guard limit > 0 else { return "" }
        let collapsed = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .replacingOccurrences(of: "```", with: " ")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "##", with: "")
            .split(whereSeparator: \.isWhitespace)
            .map { token -> String in
                let s = String(token)
                let lower = s.lowercased()
                if lower.hasPrefix("sk-") || lower.hasPrefix("wm_") || lower.hasPrefix("ghp_") || lower.hasPrefix("gho_") {
                    return "[已隐藏]"
                }
                if lower == "bearer" {
                    return "[凭证]"
                }
                if s.count > 64 && !s.contains("http://") && !s.contains("https://") && isLikelyOpaqueSecret(s) {
                    return "[已隐藏]"
                }
                return s
            }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Redact the token immediately following a Bearer marker if present.
        let tokens = collapsed.split(separator: " ").map(String.init)
        var cleaned: [String] = []
        cleaned.reserveCapacity(tokens.count)
        var redactNext = false
        for tok in tokens {
            if redactNext {
                cleaned.append("[已隐藏]")
                redactNext = false
                continue
            }
            if tok == "[凭证]" {
                cleaned.append(tok)
                redactNext = true
            } else {
                cleaned.append(tok)
            }
        }
        let joined = cleaned.joined(separator: " ")
        guard joined.count > limit else { return joined }
        return String(joined.prefix(max(1, limit - 1))) + "…"
    }

    private static func isLikelyOpaqueSecret(_ token: String) -> Bool {
        // Strictly ASCII-only base64/hex/JWT blob (never match Unicode CJK prose).
        for scalar in token.unicodeScalars {
            let v = scalar.value
            let isASCIIAlnum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            let isTokenPunct = v == 0x2B || v == 0x2F || v == 0x3D || v == 0x2D || v == 0x5F || v == 0x2E
            if !(isASCIIAlnum || isTokenPunct) {
                return false
            }
        }
        return true
    }
}

/// Pure-Swift presentation & lifecycle rules for WUMIND studio generation Live Activities.
public enum WuMindJobLiveActivityPolicy: Sendable {
    public enum Phase: String, Codable, Hashable, Sendable {
        case queued
        case running
        case completed
        case failed
        case unconfirmed
    }

    /// Studio tasks that take long enough to benefit from Dynamic Island / Lock Screen tracking.
    public static func shouldTrack(workType: WuMindWorkType) -> Bool {
        switch workType {
        case .video, .image, .ppt, .scene3d:
            return true
        case .document, .code:
            return false
        }
    }

    public static func phase(forWorkStatus status: String) -> Phase {
        switch status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "completed":
            return .completed
        case "failed":
            return .failed
        case "status_unknown":
            return .unconfirmed
        case "in_progress":
            return .running
        default:
            return .queued
        }
    }

    public static func isTerminal(_ phase: Phase) -> Bool {
        phase == .completed || phase == .failed
    }

    public static func clampedProgress(_ raw: Int, phase: Phase) -> Int {
        switch phase {
        case .completed:
            return 100
        case .failed:
            return 0
        case .queued:
            return max(5, min(20, raw))
        case .running, .unconfirmed:
            return max(5, min(99, raw))
        }
    }

    public static func statusText(phase: Phase, progress: Int, workTypeTitle: String) -> String {
        switch phase {
        case .queued:
            return "\(workTypeTitle)排队中"
        case .running:
            let pct = clampedProgress(progress, phase: .running)
            return "\(workTypeTitle)生成中 \(pct)%"
        case .completed:
            return "\(workTypeTitle)已完成 · 点按查看"
        case .failed:
            return "\(workTypeTitle)生成失败"
        case .unconfirmed:
            return "等待确认生成结果"
        }
    }
}
