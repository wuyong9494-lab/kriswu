import Foundation

/// The report consumes an already authorized snapshot. Do not copy account IDs, attachments,
/// employee names, links, meeting comments or the raw work record into the exported deck.
public enum WeeklyBrief {
    public static func candidates(_ works: [WeeklyWork], week: String, me: WeeklyProfile?) -> [WeeklyWork] {
        guard let me, me.active, me.approved, !me.deleted else { return [] }
        let next = WeeklyWeek.shift(week, by: 1)
        var unique = [Int: WeeklyWork]()
        // A newer revision may have moved out of this week or changed owners.
        // Discard stale and ambiguous revisions before deciding who can export.
        var conflicts = Set<Int>()
        for item in works {
            if let previous = unique[item.id] {
                if previous.updatedAt > item.updatedAt { continue }
                if previous.updatedAt == item.updatedAt {
                    if previous != item { conflicts.insert(item.id) }
                    continue
                }
            }
            conflicts.remove(item.id)
            unique[item.id] = item
        }
        return unique.values.filter { item in
            !conflicts.contains(item.id) && (item.weekKey == week || item.weekKey == next)
                && WeeklyPermissions.canEditWork(me: me, work: item)
        }.sorted { a, b in
            if a.weekKey != b.weekKey { return a.weekKey < b.weekKey }
            if a.status != b.status && (a.status == .delayed || b.status == .delayed) { return a.status == .delayed }
            return a.id < b.id
        }
    }

    public static func summary(_ works: [WeeklyWork], week: String) -> [String] {
        let current = works.filter { $0.weekKey == week }
        let next = works.filter { $0.weekKey == WeeklyWeek.shift(week, by: 1) }
        let counts = Dictionary(grouping: current, by: \.status)
        let completed = counts[.completed]?.count ?? 0
        let delayed = counts[.delayed]?.count ?? 0
        let stopped = counts[.stopped]?.count ?? 0
        return [
            "本周纳入 \(current.count) 项工作，已完成 \(completed) 项",
            "已完成 \(completed) 项\n推进中 \(counts[.inProgress]?.count ?? 0) 项",
            "延期 \(delayed) 项\n已停止 \(stopped) 项",
            "下周已选 \(next.count) 项工作"
        ]
    }

    public static let headings = ["本周概览", "工作进展", "问题与协调", "下周计划"]
    public static func deck(week: String, paragraphs: [String]) -> WuMindPPTDeck? {
        guard paragraphs.count == headings.count else { return nil }
        var slides = [WuMindPPTDeck.Slide]()
        for (i, text) in paragraphs.enumerated() {
            let lines = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty, lines.count <= 5, lines.allSatisfy({ $0.count <= 32 }) else { return nil }
            slides.append(.init(id: i + 1, title: headings[i], layout: .bullets, bullets: lines))
        }
        return WuMindPPTDeck(title: "周报 \(week)", subtitle: week, theme: .executiveBlue,
                             slides: slides, webSearchUsed: false)
    }
}
