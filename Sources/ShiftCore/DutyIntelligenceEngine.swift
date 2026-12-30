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
        public var workLogHighlights: [String]
        public var openIncidents: [String]
        public var passPlanSummary: String?

        public init(
            shiftLabel: String,
            windowText: String,
            doneTasks: [String] = [],
            todoTasks: [String] = [],
            outstandingMemo: String = "",
            planChangesMemo: String = "",
            anomaliesMemo: String = "",
            workLogSummary: String = "",
            myOpenMeetingItems: [String] = [],
            workLogHighlights: [String] = [],
            openIncidents: [String] = [],
            passPlanSummary: String? = nil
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
            self.workLogHighlights = workLogHighlights
            self.openIncidents = openIncidents
            self.passPlanSummary = passPlanSummary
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
        if let passSummary = input.passPlanSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !passSummary.isEmpty {
            lines.append("数传计划：\(passSummary)")
        }
        let plan = input.planChangesMemo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !plan.isEmpty {
            lines.append("计划变更：\(plan)")
        }
        if !input.openIncidents.isEmpty {
            let shown = input.openIncidents.prefix(3)
            lines.append("未闭环故障（\(input.openIncidents.count)）：\(shown.joined(separator: "；"))")
            if input.openIncidents.count > shown.count {
                lines.append("另有 \(input.openIncidents.count - shown.count) 条未列出，请查看故障知识库。")
            }
        }
        let anom = input.anomaliesMemo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !anom.isEmpty {
            lines.append("异常关注：\(anom)")
        }
        if !input.myOpenMeetingItems.isEmpty {
            lines.append("关联周会事项：\(input.myOpenMeetingItems.prefix(4).joined(separator: "；"))")
        }
        if !input.workLogHighlights.isEmpty {
            lines.append("留痕要点：\(input.workLogHighlights.prefix(4).joined(separator: " / "))")
        } else {
            let log = input.workLogSummary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !log.isEmpty {
                let compactLog = log.split(separator: "\n").prefix(4).map { String($0).trimmingCharacters(in: .whitespaces) }.joined(separator: " / ")
                lines.append("工作留痕：\(compactLog)")
            }
        }
        if input.todoTasks.isEmpty && out.isEmpty && plan.isEmpty && anom.isEmpty && input.openIncidents.isEmpty {
            // 留痕与周会记录并非完整的值班确认，不能据此承诺无异常。
            lines.append("本班状态：请与接班人核对实际情况。")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 2. Fairness-Aware AI Swap Advisor (Top-3 Recommendations + Polite Message)

    public struct SwapAdvice: Identifiable, Equatable, Sendable {
        public var id: String { candidate.name }
        public let candidate: SwapCandidate
        /// 0...100 heuristic score balancing debt, past trust, mutual swapability, streak safety, and rolling 30d load.
        public let matchScore: Int
        public let summaryReason: String
        public let messageText: String
        public let isTopPick: Bool
        public let streakWarning: String?
    }

    /// 根据选中的互换日（nil 表示单向替班记账）实时生成得体的微信换班消息。
    public static func buildSwapMessage(
        day: DayKey,
        myPostDisplay: String,
        candidateName: String,
        returnDay: DayKey?,
        returnPostDisplay: String?
    ) -> String {
        let postText = myPostDisplay.isEmpty ? "班次" : "「\(myPostDisplay)」"
        let returnClause: String
        if let r = returnDay {
            let their = returnPostDisplay ?? ""
            let theirText = their.isEmpty ? "班" : "「\(their)」"
            returnClause = "我可以 \(r.month)月\(r.day)日（\(Self.weekdayLabel(for: r))）帮你顶\(theirText)换回来"
        } else {
            returnClause = "后续你有需要换班随时叫我顶上"
        }
        return "\(candidateName)你好，麻烦问下 \(day.month)月\(day.day)日（\(Self.weekdayLabel(for: day))）方便帮我替一下\(postText)吗？\(returnClause)，感谢！"
    }

    public struct SwapIneligibleReason: Equatable, Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let reason: String

        public init(name: String, reason: String) {
            self.name = name
            self.reason = reason
        }
    }

    public static func recommendSwaps(
        day: DayKey,
        myPostDisplay: String,
        candidates: [SwapCandidate],
        roster: Roster,
        matcher: ShiftMatcher,
        topCount: Int = 3,
        fairnessDiffByName: [String: Double] = [:],
        restBalanceByName: [String: Double] = [:]
    ) -> [SwapAdvice] {
        guard !candidates.isEmpty, topCount > 0 else { return [] }
        let avgWork: Double = Double(candidates.map(\.recentWork).reduce(0, +)) / Double(candidates.count)
        let avgDuty: Double = Double(candidates.map(\.recentDutyCount).reduce(0, +)) / Double(candidates.count)

        let rawScored: [(candidate: SwapCandidate, score: Int, reason: String, msg: String, warning: String?)] = candidates.map { c in
            var score = 56
            if c.owesMe > 0 { score += min(24, c.owesMe * 12) }
            if c.owesMe < 0 { score -= min(18, abs(c.owesMe) * 8) }
            if !c.returnDays.isEmpty { score += 14 }
            if c.pastSwaps > 0 { score += min(10, c.pastSwaps * 4) }
            if c.consecutiveStreak >= 6 { score -= 18 }
            else if c.consecutiveStreak == 5 { score -= 10 }
            // Fairness bonus: prefer colleagues with lighter rolling 30d load & telemetry count.
            if candidates.count >= 3 {
                let deltaLoad = avgWork - Double(c.recentWork)
                score += Int((deltaLoad * 3.0).rounded())
                let deltaDuty = avgDuty - Double(c.recentDutyCount)
                score += Int((deltaDuty * 2.5).rounded())
            }
            var tags: [String] = []
            if let fDiff = fairnessDiffByName[c.name] {
                if fDiff < -0.5 {
                    score += 8
                    tags.append("近期班次偏少，更均衡")
                } else if fDiff > 1.5 {
                    score -= 6
                }
            }
            if let rest = restBalanceByName[c.name], rest >= 2 {
                score += 4
                if tags.count < 2 { tags.append("待休充足") }
            }
            let clamped = max(20, min(99, score))

            if c.owesMe > 0 { tags.append("欠你 \(c.owesMe) 班") }
            if !c.returnDays.isEmpty { tags.append("支持双向互换") }
            if candidates.count >= 3 && Double(c.recentWork) <= avgWork { tags.append("近30天排班较轻(\(c.recentWork)天)") }
            if c.pastSwaps > 0 { tags.append("合作过 \(c.pastSwaps) 次") }
            if tags.isEmpty { tags.append("当日空闲(\(c.thatDay))") }

            let firstReturn = c.returnDays.first
            let theirPost = firstReturn.flatMap { roster[c.name]?[$0].map(matcher.displayName) }
            let msg = buildSwapMessage(
                day: day,
                myPostDisplay: myPostDisplay,
                candidateName: c.name,
                returnDay: firstReturn,
                returnPostDisplay: theirPost
            )
            let warning = c.consecutiveStreak >= 5 ? "替班后将连上 \(c.consecutiveStreak) 天" : nil
            return (c, clamped, tags.prefix(3).joined(separator: " · "), msg, warning)
        }
        let sorted = rawScored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.candidate.recentWork != $1.candidate.recentWork { return $0.candidate.recentWork < $1.candidate.recentWork }
            return $0.candidate.name < $1.candidate.name
        }
        return sorted.prefix(topCount).enumerated().map { idx, item in
            SwapAdvice(
                candidate: item.candidate,
                matchScore: item.score,
                summaryReason: item.reason,
                messageText: item.msg,
                isTopPick: idx < 3 && item.score >= 60,
                streakWarning: item.warning
            )
        }
    }

    /// 解释同团队中为何某些同事未出现在可换班候选列表里（便于值班人员透明核查）。
    public static func explainIneligibleSwapColleagues(
        day: DayKey,
        roster: Roster,
        eligibleNames: Set<String>,
        excludeNames: Set<String>,
        matcher: ShiftMatcher,
        calendar: Calendar = .current
    ) -> [SwapIneligibleReason] {
        var out: [SwapIneligibleReason] = []
        for (name, schedule) in roster.sorted(by: { $0.key < $1.key }) {
            guard !eligibleNames.contains(name), !excludeNames.contains(name) else { continue }
            if let raw = schedule[day], !DayRules.posts(raw, matcher: matcher).isEmpty {
                out.append(SwapIneligibleReason(name: name, reason: "当天已排班（\(matcher.displayName(raw))）"))
                continue
            }
            let nearbyDutyOffset = [-2, -1, 1, 2].first { offset in
                let d = day.adding(days: offset, calendar: calendar)
                guard let raw = schedule[d] else { return false }
                return DayRules.parts(raw, matcher: matcher).contains(.duty)
            }
            if let offset = nearbyDutyOffset {
                let desc = offset < 0 ? "前 \(abs(offset)) 天值遥测需补休" : "后 \(offset) 天将值遥测"
                out.append(SwapIneligibleReason(name: name, reason: desc))
                continue
            }
            if let raw = schedule[day] {
                let label = matcher.displayName(raw)
                if label.contains("假") || label.contains("休") || label.contains("出差") {
                    out.append(SwapIneligibleReason(name: name, reason: "当天状态：\(label)"))
                    continue
                }
            }
            out.append(SwapIneligibleReason(name: name, reason: "未满足岗位或休整条件"))
        }
        return out
    }

    private static func weekdayLabel(for day: DayKey) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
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
