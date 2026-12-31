import Foundation

extension WeeklyBrief {
    /// Only these formatting choices may be reused across weeks. No source ID or text is persisted.
    struct Layout: Codable, Equatable, Sendable {
        var theme: WuMindPPTTheme = .executiveBlue
        var spacious = false
        var chart = false
        var rowsPerSlide: Int { spacious ? 3 : 5 }
    }

    struct Document: Equatable, Sendable {
        struct Revision: Equatable, Sendable {
            let previous: String
            let proposed: String
            let edited: String
        }
        var pages: [String]
        private(set) var baseline: [String]
        private(set) var pending: [Int: Revision] = [:]
        private(set) var changes: Set<Int> = []

        init(_ selection: [WeeklyWork], week: String) {
            baseline = WeeklyBrief.summary(selection, week: week)
            pages = baseline
        }

        /// Never overwrite the previous review with another in-flight refresh.
        /// Updating untouched text is safe. Conflicts require an explicit per-section choice.
        mutating func refresh(_ selection: [WeeklyWork], week: String) {
            guard pending.isEmpty else { return }
            let current = WeeklyBrief.summary(selection, week: week)
            changes.removeAll()
            for index in current.indices where current[index] != baseline[index] {
                changes.insert(index)
                let old = baseline[index]
                let new = current[index]
                if pages[index] == old || pages[index] == new {
                    pages[index] = new
                } else {
                    pending[index] = Revision(previous: old, proposed: new, edited: pages[index])
                }
            }
            baseline = current
        }

        enum Decision { case keep, replaceSummary, reset }
        mutating func resolve(_ page: Int, decision: Decision) {
            guard let conflict = pending[page] else { return }
            switch decision {
            case .keep: break
            case .replaceSummary:
                guard pages[page].hasPrefix(conflict.previous + "\n") else { return }
                pages[page] = conflict.proposed + pages[page].dropFirst(conflict.previous.count)
            case .reset: pages[page] = conflict.proposed
            }
            pending[page] = nil
        }
    }

    /// Split whole graphemes at the existing 32-character safe width.
    /// Requiring an explicit limit on output size avoids a partial export of large pasted documents.
    static func paginatedDeck(week: String, paragraphs: [String], layout: Layout,
                              selection: [WeeklyWork], context: [String] = []) -> WuMindPPTDeck? {
        guard paragraphs.count == headings.count else { return nil }
        var slides: [WuMindPPTDeck.Slide] = []
        for (section, paragraph) in paragraphs.enumerated() {
            guard paragraph.utf8.count <= 24_000 else { return nil }
            var rows = [String]()
            func append(_ text: String) {
                for line in text.components(separatedBy: .newlines) {
                    var tail = line.trimmingCharacters(in: .whitespacesAndNewlines)[...]
                    while !tail.isEmpty {
                        let split = tail.index(tail.startIndex, offsetBy: 32, limitedBy: tail.endIndex) ?? tail.endIndex
                        rows.append(String(tail[..<split]))
                        tail = tail[split...]
                    }
                }
            }
            append(paragraph)
            guard !rows.isEmpty else { return nil }
            if section == 0 { context.forEach(append) }
            let step = layout.rowsPerSlide
            for start in stride(from: 0, to: rows.count, by: step) {
                let suffix = start == 0 ? "" : " · 续 \(1 + start / step)"
                let lines = Array(rows.dropFirst(start).prefix(step))
                slides.append(.init(id: slides.count + 1, title: headings[section] + suffix,
                                    layout: .bullets, bullets: lines))
                guard slides.count <= 40 else { return nil }
            }
            let current = selection.filter { $0.weekKey == week }
            if section == 1, layout.chart, !current.isEmpty {
                let statuses: [WeeklyWorkStatus] = [.completed, .inProgress, .delayed, .stopped]
                let counts: [Double?] = statuses.map { status in Double(current.filter { $0.status == status }.count) }
                let chart = WuMindPPTDeck.ChartData(
                    kind: .bar, title: "本周进展", unit: "项", categories: statuses.map(\.label),
                    series: [.init(name: "工作项", values: counts)])
                slides.append(.init(id: slides.count + 1, title: "本周工作分布", layout: .chart,
                                    bullets: ["已选本周工作 \(current.count) 项", "统计范围仅含选取的本周工作"], chart: chart))
            }
        }
        return WuMindPPTDeck(title: "周报 \(week)", subtitle: week, theme: layout.theme,
                             slides: slides, webSearchUsed: false)
    }
}
