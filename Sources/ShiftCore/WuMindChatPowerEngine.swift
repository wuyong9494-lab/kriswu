import Foundation

// MARK: - Slash Command Engine (`/ppt`, `/图`, `/视频`, `/3d`, `/调研`, `/交班`, ...)

public struct WuMindSlashCommand: Identifiable, Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case buildImage
        case buildVideo
        case buildPPT
        case build3D
        case buildCode
        case webResearch
        case dutyBrief
        case shortDrama
        case clearContext
    }

    public let id: String
    public let trigger: String
    public let aliases: [String]
    public let title: String
    public let subtitle: String
    public let icon: String
    public let action: Action
    public let internalOnly: Bool
    public let promptPrefix: String?

    public init(
        id: String,
        trigger: String,
        aliases: [String],
        title: String,
        subtitle: String,
        icon: String,
        action: Action,
        internalOnly: Bool = false,
        promptPrefix: String? = nil
    ) {
        self.id = id
        self.trigger = trigger
        self.aliases = aliases
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.action = action
        self.internalOnly = internalOnly
        self.promptPrefix = promptPrefix
    }

    public static let catalog: [WuMindSlashCommand] = [
        .init(id: "research", trigger: "/调研", aliases: ["/search", "/web", "/dy"], title: "联网深度调研",
              subtitle: "自动开启联网搜索并核验多源出处", icon: "globe", action: .webResearch,
              promptPrefix: "请联网核验最新信息并标注原文来源："),
        .init(id: "ppt", trigger: "/ppt", aliases: ["/幻灯片", "/演示"], title: "生成商业 PPT",
              subtitle: "切入 PPT 创作模式，直接产出可编辑幻灯片", icon: "rectangle.on.rectangle.angled", action: .buildPPT),
        .init(id: "image", trigger: "/图", aliases: ["/image", "/img", "/生图"], title: "创意生图",
              subtitle: "切入对话内生图模式，支持写实/插画/海报", icon: "photo.on.rectangle.angled", action: .buildImage),
        .init(id: "video", trigger: "/视频", aliases: ["/video", "/vid"], title: "AI 视频生成",
              subtitle: "切入视频生成流程并自动追踪后台进度", icon: "film.stack", action: .buildVideo),
        .init(id: "3d", trigger: "/3d", aliases: ["/空间", "/户型"], title: "3D 空间建模",
              subtitle: "生成可交互 3D 场景或户型空间", icon: "cube.transparent", action: .build3D),
        .init(id: "code", trigger: "/网页", aliases: ["/code", "/app", "/代码"], title: "交互网页 / 小应用",
              subtitle: "生成可离线预览的单文件交互应用", icon: "chevron.left.forwardslash.chevron.right", action: .buildCode),
        .init(id: "drama", trigger: "/短剧", aliases: ["/drama", "/分镜"], title: "短剧分镜工坊",
              subtitle: "进入短剧工坊编排剧本、分镜与发布包", icon: "sparkles.tv", action: .shortDrama),
        .init(id: "duty", trigger: "/交班", aliases: ["/duty", "/值班"], title: "值班交接简报",
              subtitle: "读取今日排班、任务与留痕生成交班摘要", icon: "calendar.badge.clock", action: .dutyBrief,
              internalOnly: true),
        .init(id: "new", trigger: "/新对话", aliases: ["/new", "/clear"], title: "开启新对话",
              subtitle: "清空当前上下文重新开始", icon: "square.and.pencil", action: .clearContext),
    ]

    /// Returns matching commands when the composer starts with `/`. Empty array when not in slash mode.
    public static func suggestions(for draft: String, allowInternal: Bool) -> [WuMindSlashCommand] {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") else { return [] }
        // Once the user typed a space after a command, stop showing the picker so they can write the body.
        if trimmed.contains(" ") || trimmed.contains("\n") { return [] }
        let query = trimmed.lowercased()
        let pool = catalog.filter { allowInternal || !$0.internalOnly }
        if query == "/" { return pool }
        return pool.filter { cmd in
            cmd.trigger.lowercased().hasPrefix(query)
                || cmd.aliases.contains(where: { $0.lowercased().hasPrefix(query) })
                || cmd.title.lowercased().contains(String(query.dropFirst()))
        }
    }

    /// Strips a leading `/command` token from `draft` and returns the remaining user text (if any).
    public static func stripLeadingCommand(from draft: String) -> String {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/") else { return trimmed }
        if let spaceIdx = trimmed.firstIndex(where: { $0 == " " || $0 == "\n" }) {
            return String(trimmed[trimmed.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }
}

// MARK: - `@` Mention Detection (`@项目` / `@技能` / `@作品` / `@今日值班`)

public struct WuMindMentionQuery: Equatable, Sendable {
    public let query: String
    public let tokenStartUTF16: Int

    public init(query: String, tokenStartUTF16: Int) {
        self.query = query
        self.tokenStartUTF16 = tokenStartUTF16
    }

    /// Detects an active trailing `@...` mention token at the end of `draft`.
    /// Ignores email addresses (character before `@` must be start-of-string or whitespace).
    public static func trailingMention(in draft: String) -> WuMindMentionQuery? {
        guard !draft.isEmpty else { return nil }
        // Scan backwards from the end until whitespace or `@`.
        var idx = draft.endIndex
        while idx > draft.startIndex {
            let prev = draft.index(before: idx)
            let ch = draft[prev]
            if ch == "@" {
                if prev == draft.startIndex || draft[draft.index(before: prev)].isWhitespace {
                    let query = String(draft[idx...])
                    let utf16Offset = draft.utf16.distance(from: draft.startIndex, to: prev)
                    return WuMindMentionQuery(query: query, tokenStartUTF16: utf16Offset)
                }
                return nil
            }
            if ch.isWhitespace { return nil }
            idx = prev
        }
        return nil
    }

    /// Removes the trailing `@query` token and appends `replacement` (if non-empty).
    public static func replacingTrailingMention(in draft: String, with replacement: String) -> String {
        guard let match = trailingMention(in: draft) else { return draft }
        guard let cutIdx = draft.utf16.index(draft.startIndex, offsetBy: match.tokenStartUTF16, limitedBy: draft.endIndex) else {
            return draft
        }
        let prefix = String(draft[..<cutIdx])
        if replacement.isEmpty { return prefix }
        return prefix + replacement
    }
}

// MARK: - Conversation Turn Branching (Edit & Re-ask without losing original answers)

public struct WuMindTurnBranchSnapshot: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var question: String
    public var reasoning: String
    public var reasoningSeconds: Double?
    public var answer: String
    public var modelLabel: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        question: String,
        reasoning: String = "",
        reasoningSeconds: Double? = nil,
        answer: String = "",
        modelLabel: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.question = question
        self.reasoning = reasoning
        self.reasoningSeconds = reasoningSeconds
        self.answer = answer
        self.modelLabel = modelLabel
        self.createdAt = createdAt
    }
}

public enum WuMindTurnBranchPolicy: Sendable {
    public static let maxStoredBranches = 8

    /// Appends the current answer snapshot into `branches` (bounded to `maxStoredBranches`)
    /// and returns `(updatedBranches, newActiveIndex)` where `newActiveIndex == updatedBranches.count`
    /// representing the newly generated live branch.
    public static func archiveCurrentBeforeRegenerating(
        current: WuMindTurnBranchSnapshot,
        existingBranches: [WuMindTurnBranchSnapshot]
    ) -> (branches: [WuMindTurnBranchSnapshot], activeIndex: Int) {
        var next = existingBranches
        if !next.contains(where: { $0.id == current.id }) {
            next.append(current)
        }
        if next.count > maxStoredBranches {
            next = Array(next.suffix(maxStoredBranches))
        }
        return (next, next.count)
    }

    /// Clamps branch switch navigation cleanly across `0..<totalCount`.
    public static func nextIndex(current: Int, delta: Int, total: Int) -> Int {
        guard total > 0 else { return 0 }
        return min(max(0, current + delta), total - 1)
    }
}

// MARK: - Conversation & Turn Export (Markdown + Printable HTML for PDF)

public struct WuMindExportTurn: Equatable, Sendable {
    public let question: String
    public let answer: String
    public let modelLabel: String
    public let timestampText: String

    public init(question: String, answer: String, modelLabel: String, timestampText: String) {
        self.question = question
        self.answer = answer
        self.modelLabel = modelLabel
        self.timestampText = timestampText
    }
}

public enum WuMindConversationExporter: Sendable {
    public static func markdown(title: String, turns: [WuMindExportTurn]) -> String {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = [
            "# \(cleanTitle.isEmpty ? "WUMIND 对话记录" : cleanTitle)",
            "",
        ]
        for (idx, turn) in turns.enumerated() {
            lines.append("## 第 \(idx + 1) 轮 · \(turn.timestampText)")
            lines.append("")
            lines.append("**提问**")
            lines.append(turn.question)
            lines.append("")
            lines.append("**WUMIND（\(turn.modelLabel)）**")
            lines.append(turn.answer.isEmpty ? "（无内容）" : turn.answer)
            lines.append("")
            lines.append("---")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public static func printableHTML(title: String, turns: [WuMindExportTurn]) -> String {
        let cleanTitle = escapeHTML(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "WUMIND 对话记录" : title)
        let blocks = turns.enumerated().map { idx, turn -> String in
            let q = escapeHTML(turn.question).replacingOccurrences(of: "\n", with: "<br/>")
            let a = escapeHTML(turn.answer.isEmpty ? "（无内容）" : turn.answer).replacingOccurrences(of: "\n", with: "<br/>")
            let meta = escapeHTML("第 \(idx + 1) 轮 · \(turn.modelLabel) · \(turn.timestampText)")
            return """
            <section class="turn">
              <div class="meta">\(meta)</div>
              <div class="q">\(q)</div>
              <div class="a">\(a)</div>
            </section>
            """
        }.joined(separator: "\n")

        return """
        <!doctype html>
        <html lang="zh-Hans"><head><meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <title>\(cleanTitle)</title>
        <style>
          body{font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;color:#111827;margin:28px;line-height:1.62;font-size:14px;}
          h1{font-size:20px;margin:0 0 18px;padding-bottom:10px;border-bottom:1px solid #e5e7eb;}
          .turn{margin-bottom:20px;page-break-inside:avoid;}
          .meta{font-size:11px;color:#6b7280;margin-bottom:6px;}
          .q{background:#eef2ff;border-left:3px solid #4f46e5;padding:10px 12px;border-radius:8px;font-weight:600;margin-bottom:8px;}
          .a{background:#f9fafb;border:1px solid #e5e7eb;padding:12px 14px;border-radius:8px;}
        </style></head><body>
        <h1>\(cleanTitle)</h1>
        \(blocks)
        </body></html>
        """
    }

    /// Formats a concise blockquote when the user taps "引用追问" on an assistant turn.
    public static func quoteSnippet(from answer: String, limit: Int = 140) -> String {
        let singleLine = answer
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        let clipped = singleLine.count > limit ? String(singleLine.prefix(max(1, limit - 1))) + "…" : singleLine
        guard !clipped.isEmpty else { return "" }
        return "> \(clipped)\n\n请基于以上内容继续展开："
    }

    private static func escapeHTML(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Search Match Highlighting & Recent Query Ring

public struct WuMindHighlightSpan: Equatable, Sendable {
    public let text: String
    public let isMatch: Bool

    public init(text: String, isMatch: Bool) {
        self.text = text
        self.isMatch = isMatch
    }
}

public enum WuMindSearchHighlight: Sendable {
    /// Splits `source` into alternating non-matching / matching spans for case-insensitive keyword highlighting.
    public static func spans(in source: String, query: String) -> [WuMindHighlightSpan] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !source.isEmpty else {
            return source.isEmpty ? [] : [WuMindHighlightSpan(text: source, isMatch: false)]
        }
        let terms = trimmed
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [WuMindHighlightSpan(text: source, isMatch: false)] }

        var ranges: [Range<String.Index>] = []
        for term in terms {
            var searchStart = source.startIndex
            while searchStart < source.endIndex,
                  let found = source.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: searchStart..<source.endIndex) {
                ranges.append(found)
                searchStart = found.upperBound
            }
        }
        guard !ranges.isEmpty else { return [WuMindHighlightSpan(text: source, isMatch: false)] }
        ranges.sort { $0.lowerBound < $1.lowerBound }

        // Merge overlapping ranges.
        var merged: [Range<String.Index>] = []
        for r in ranges {
            if let last = merged.last, r.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                merged.append(r)
            }
        }

        var result: [WuMindHighlightSpan] = []
        var cursor = source.startIndex
        for r in merged {
            if cursor < r.lowerBound {
                result.append(WuMindHighlightSpan(text: String(source[cursor..<r.lowerBound]), isMatch: false))
            }
            result.append(WuMindHighlightSpan(text: String(source[r]), isMatch: true))
            cursor = r.upperBound
        }
        if cursor < source.endIndex {
            result.append(WuMindHighlightSpan(text: String(source[cursor..<source.endIndex]), isMatch: false))
        }
        return result
    }

    /// Maintains a deduplicated MRU recent-search ring bounded to `limit`.
    public static func recordRecentQuery(_ raw: String, into existing: [String], limit: Int = 8) -> [String] {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return existing }
        var next = existing.filter { $0.caseInsensitiveCompare(clean) != .orderedSame }
        next.insert(clean, at: 0)
        return Array(next.prefix(max(1, limit)))
    }
}
