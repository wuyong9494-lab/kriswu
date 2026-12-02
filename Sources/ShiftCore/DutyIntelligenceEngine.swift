import Foundation

/// Pure-Swift Duty × WUMIND intelligence helpers:
/// 1. Structured one-tap WeChat handover brief (synthesizes shift, checklist, WorkLog, meeting items).
/// 2. Fairness-ranked AI swap advisor built on top of `SwapFinder.candidates`.
/// 3. Human-readable schedule / meeting change digest with one-tap reminder templates.
public enum DutyIntelligenceEngine: Sendable {

    // MARK: - 1. Structured Handover Brief (Copy-ready for WeChat & Polish-ready for WuMind)

    public struct HandoverInput: Equatable, Sendable {
        public var shiftLabel: String
        public var windowText: String
        public var doneTasks: [String]
        public var todoTasks: [String]
        public var outstandingMemo: String
        public var planChangesMemo: String
        public var anomaliesMemo: String
        public var workLogSummary: String
        public var myOpenMeetingItems: [String]

        public init(
            shiftLabel: String,
            windowText: String,
            doneTasks: [String] = [],
            todoTasks: [String] = [],
            outstandingMemo: String = "",
            planChangesMemo: String = "",
            anomaliesMemo: String = "",
            workLogSummary: String = "",
            myOpenMeetingItems: [String] = []
        ) {
            self.shiftLabel = shiftLabel
            self.windowText = windowText
            self.doneTasks = doneTasks
            self.todoTasks = todoTasks
            self.outstandingMemo = outstandingMemo
            self.planChangesMemo = planChangesMemo
            self.anomaliesMemo = anomaliesMemo
            self.workLogSummary = workLogSummary
            self.myOpenMeetingItems = myOpenMeetingItems
        }
    }

    /// Generates an instant, strictly fact-grounded WeChat-ready handover brief (zero hallucination, works offline).
    public static func buildWeChatHandoverBrief(_ input: HandoverInput) -> String {
        var lines: [String] = [
            "【值班交班简报｜\(input.shiftLabel)】",
            "时间：\(input.windowText)",
        ]
        let total = input.doneTasks.count + input.todoTasks.count
        if total > 0 {
            lines.append("清单进度：已完成 \(input.doneTasks.count)/\(total)")
            if !input.todoTasks.isEmpty {
                lines.append("待接续项：\(input.todoTasks.joined(separator: "；"))")
            }
        }
        let out = input.outstandingMemo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty {
            lines.append("补记未完成：\(out)")
        }
        let plan = input.planChangesMemo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !plan.isEmpty {
            lines.append("计划变更：\(plan)")
        }
        let anom = input.anomaliesMemo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !anom.isEmpty {
            lines.append("异常关注：\(anom)")
        }
        if !input.myOpenMeetingItems.isEmpty {
            lines.append("关联周会事项：\(input.myOpenMeetingItems.prefix(4).joined(separator: "；"))")
        }
        let log = input.workLogSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !log.isEmpty {
            let compactLog = log.split(separator: "\n").prefix(4).map { String($0).trimmingCharacters(in: .whitespaces) }.joined(separator: " / ")
            lines.append("工作留痕：\(compactLog)")
        }
        if input.todoTasks.isEmpty && out.isEmpty && plan.isEmpty && anom.isEmpty {
            lines.append("本班状态：常规运行正常，无未闭环异常。")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 2. Fairness-Aware AI Swap Advisor (Top-3 Recommendations + Polite Message)

    public struct SwapAdvice: Identifiable, Equatable, Sendable {
        public var id: String { candidate.name }
        public let candidate: SwapCandidate
        /// 0...100 heuristic score balancing debt, past trust, mutual swapability, and low recent load.
        public let matchScore: Int
        public let summaryReason: String
        public let messageText: String
    }

    public static func recommendSwaps(
        day: DayKey,
        myPostDisplay: String,
        candidates: [SwapCandidate],
        roster: Roster,
        matcher: ShiftMatcher,
        topCount: Int = 3
    ) -> [SwapAdvice] {
        guard !candidates.isEmpty, topCount > 0 else { return [] }
        let avgWork: Double = Double(candidates.map(\.recentWork).reduce(0, +)) / Double(candidates.count)

        let scored: [SwapAdvice] = candidates.map { c in
            var score = 55
            if c.owesMe > 0 { score += min(24, c.owesMe * 12) }
            if c.owesMe < 0 { score -= min(18, abs(c.owesMe) * 8) }
            if !c.returnDays.isEmpty { score += 14 }
            if c.pastSwaps > 0 { score += min(10, c.pastSwaps * 4) }
            // Fairness bonus: prefer colleagues with fewer shifts so far this month.
            let deltaLoad = avgWork - Double(c.recentWork)
            score += Int((deltaLoad * 3.5).rounded())
            let clamped = max(20, min(99, score))

            var tags: [String] = []
            if c.owesMe > 0 { tags.append("欠你 \(c.owesMe) 班") }
            if !c.returnDays.isEmpty { tags.append("近期可互换") }
            if Double(c.recentWork) <= avgWork { tags.append("本月排班较轻(\(c.recentWork)天)") }
            if c.pastSwaps > 0 { tags.append("合作过 \(c.pastSwaps) 次") }
            if tags.isEmpty { tags.append("当日空闲(\(c.thatDay))") }

            let postText = myPostDisplay.isEmpty ? "班次" : "「\(myPostDisplay)」"
            let returnClause: String
            if let r = c.returnDays.first {
                let theirPost = roster[c.name]?[r].map(matcher.displayName) ?? ""
                let theirText = theirPost.isEmpty ? "班" : "「\(theirPost)」"
                returnClause = "我可以 \(r.month)月\(r.day)日（\(Self.weekdayLabel(for: r))）帮你顶\(theirText)换回来"
            } else {
                returnClause = "后续你有需要换班随时叫我顶上"
            }
            let msg = "\(c.name)你好，麻烦问下 \(day.month)月\(day.day)日（\(Self.weekdayLabel(for: day))）方便帮我替一下\(postText)吗？\(returnClause)，感谢！"
            return SwapAdvice(
                candidate: c,
                matchScore: clamped,
                summaryReason: tags.prefix(3).joined(separator: " · "),
                messageText: msg
            )
        }
        return Array(scored.sorted {
            if $0.matchScore != $1.matchScore { return $0.matchScore > $1.matchScore }
            return $0.candidate.recentWork < $1.candidate.recentWork
        }.prefix(topCount))
    }

    private static func weekdayLabel(for day: DayKey) -> String {
        let cal = Calendar(identifier: .gregorian)
        let wd = cal.component(.weekday, from: day.date(calendar: cal, hour: 12))
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        return (1...7).contains(wd) ? names[wd - 1] : ""
    }

    // MARK: - 3. Schedule / Meeting Change Digest + WuMind Reminder Template

    public struct ReminderSuggestion: Equatable, Sendable {
        public let title: String
        public let prompt: String
        public let summary: String
    }

    public static func meetingIssueReminderSuggestion(
        groupName: String,
        issueTitle: String,
        deadlineText: String?
    ) -> ReminderSuggestion {
        let cleanTitle = issueTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = "周会跟进：\(String(cleanTitle.prefix(28)))"
        let dueClause = (deadlineText?.isEmpty == false) ? "（截止：\(deadlineText!)）" : ""
        let summary = "[\(groupName)] \(cleanTitle)\(dueClause)"
        let prompt = "请帮我梳理以下周会待办的推进清单和风险点，给出 3 条可执行下一步：\n- 归属组别：\(groupName)\n- 事项：\(cleanTitle)\(dueClause)"
        return ReminderSuggestion(title: title, prompt: prompt, summary: summary)
    }

    public static func scheduleChangeInsight(
        dayText: String,
        oldShift: String,
        newShift: String
    ) -> ReminderSuggestion {
        let from = oldShift.isEmpty ? "原无排班" : oldShift
        let to = newShift.isEmpty ? "已取消排班" : newShift
        let summary = "\(dayText) 排班由「\(from)」调整为「\(to)」"
        let title = "排班变动：\(dayText) \(to)"
        let prompt = "我的排班发生临时变动：\(summary)。请帮我检查接班准备要点，并列出需要提前确认的 3 件事项。"
        return ReminderSuggestion(title: title, prompt: prompt, summary: summary)
    }
}
