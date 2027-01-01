import Foundation

/// Read-only planning over locally loaded data. No inferred attendance or forecast rows.
public enum DutyPlanner {
    /// Unknown cells may contain export placeholders. Preserve their original
    /// text on the row but never treat them as identifiers for an operation.
    static func resource(_ raw: String) -> String {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty,
              !normalized.allSatisfy({ $0.isWhitespace || "-‐‑‒–—―−﹣－".contains($0) }),
              !["未知", "未知卫星", "未标站", "卫星未标注", "站点未标注", "N/A", "NULL", "UNKNOWN"].contains(normalized)
        else { return "" }
        return normalized
    }

    public struct Pass: Identifiable, Sendable {
        public let id: Int
        public let row: PassPlanRow
        public let start: Date
        public let end: Date?
        public fileprivate(set) var overlaps = Set<String>()

        public var satellite: String {
            if !DutyPlanner.resource(row.satellite).isEmpty { return row.satellite }
            return DutyPlanner.resource(row.satelliteID).isEmpty ? "卫星未标注" : row.satelliteID
        }

        public var title: String { satellite + " · " + (DutyPlanner.resource(row.station).isEmpty ? "站点未标注" : row.station) }

        public func intersects(_ from: Date, _ until: Date) -> Bool {
            from < until && start < until && (end.map { $0 > from } ?? (start >= from))
        }
    }

    public struct Passes: Sendable {
        public let events: [Pass]
        public let missingStart: Int
        public let batchDate: Date?

        public func between(_ from: Date, _ until: Date) -> [Pass] {
            events.filter { $0.intersects(from, until) }
        }
    }

    /// Resolve bare times against a known import date only. Reject Calendar's normalization
    /// of invalid days and clocks. A partial date is anchored to the closest year.
    private static func timestamp(_ input: String, anchor: Date, allowClock: Bool, calendar: Calendar) -> Date? {
        let fields = input.replacingOccurrences(of: "T", with: " ").split(whereSeparator: \.isWhitespace)
        guard fields.count == 2 || (fields.count == 1 && allowClock), let clock = fields.last else { return nil }
        func numbers(_ parts: [Substring]) -> [Int]? {
            let values = parts.compactMap { $0.allSatisfy(\.isNumber) ? Int($0) : nil }
            return values.count == parts.count ? values : nil
        }
        guard let time = numbers(clock.split(separator: ":", omittingEmptySubsequences: false)),
              (2...3).contains(time.count), (0...23).contains(time[0]), (0...59).contains(time[1]) else { return nil }
        let second = time.count == 3 ? time[2] : 0
        guard (0...59).contains(second) else { return nil }
        let day = DayKey(date: anchor, calendar: calendar)
        var years = [day.year], month = day.month, date = day.day
        if fields.count == 2 {
            guard let parts = numbers(fields[0].split(omittingEmptySubsequences: false, whereSeparator: { $0 == "/" || $0 == "-" })),
                  (2...3).contains(parts.count) else { return nil }
            years = parts.count == 3 ? [parts[0]] : [day.year, day.year - 1, day.year + 1]
            month = parts[parts.count - 2]
            date = parts[parts.count - 1]
        }
        return years.compactMap { year -> Date? in
            guard DayKey.isValid(year: year, month: month, day: date) else { return nil }
            let components = DateComponents(year: year, month: month, day: date, hour: time[0], minute: time[1], second: second)
            guard let result = calendar.date(from: components), calendar.date(result, matchesComponents: components) else { return nil }
            return result
        }.min { abs($0.timeIntervalSince(anchor)) < abs($1.timeIntervalSince(anchor)) }
    }

    public static func passes(rows: [PassPlanRow], batchDate: Date?, now: Date, calendar: Calendar = .dayMath) -> Passes {
        let anchor = batchDate.flatMap { $0 <= now ? $0 : nil }
        var events = [Pass](), missing = 0
        for (index, row) in rows.enumerated() where !PassPlan.isExcludedFromSending(row) {
            if ["取消", "已取消", "作废", "已作废", "已撤销", "撤销", "过期", "已过期", "失效", "已失效",
                "cancelled", "canceled", "expired", "revoked"].contains(row.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                continue
            }
            guard let start = timestamp(row.start, anchor: anchor ?? now, allowClock: anchor != nil, calendar: calendar) else {
                missing += 1
                continue
            }
            var end = timestamp(row.end, anchor: start, allowClock: true, calendar: calendar)
            if let value = end, value < start, !row.end.contains("-"), !row.end.contains("/") {
                end = calendar.date(byAdding: .day, value: 1, to: value)
            }
            events.append(Pass(id: index, row: row, start: start, end: end.flatMap { $0 > start ? $0 : nil }))
        }
        events.sort { ($0.start, $0.id) < ($1.start, $1.id) }

        // An unnumbered row can be matched by name only if this batch maps the
        // name to one ID. Identical names with distinct IDs remain distinct.
        var idsByName = [String: Set<String>]()
        for event in events {
            let name = resource(event.row.satellite), id = resource(event.row.satelliteID)
            if !name.isEmpty && !id.isEmpty { idsByName[name, default: []].insert(id) }
        }

        // For each resource keep its latest ending interval. Even nested windows get
        // flagged, while touching endpoints and incomplete intervals are not conflicts.
        var last: [String: (index: Int, end: Date)] = [:]
        for index in events.indices {
            guard let end = events[index].end else { continue }
            let row = events[index].row
            let station = PassPlan.normalizedStationAlias(row.station)
            let id = resource(row.satelliteID), name = resource(row.satellite)
            let mapped = idsByName[name] ?? []
            let resolved = id.isEmpty && mapped.count == 1 ? mapped.first ?? "" : id
            let satellite = !resolved.isEmpty ? "id:" + resolved : (name.isEmpty || mapped.count > 1 ? "" : "name:" + name)
            for (kind, value) in [("同站", station), ("同星", satellite)] where !resource(value).isEmpty {
                let key = kind + value
                if let previous = last[key], previous.end > events[index].start {
                    events[previous.index].overlaps.insert(kind)
                    events[index].overlaps.insert(kind)
                    if previous.end >= end { continue }
                }
                last[key] = (index, end)
            }
        }
        return Passes(events: events, missingStart: missing, batchDate: anchor)
    }

    public struct Shift: Identifiable, Sendable {
        public var id: DayKey { day }
        public let day: DayKey
        public let start: Date
        public let end: Date
        public let published: Bool
        public let operators: [String]
        public let contradictions: [String]
        public let personal: String?
        public let done: Int
        public let todo: [String]
        public var gap: Bool { published && operators.isEmpty }
        public var needsReview: Bool { !published || gap || !contradictions.isEmpty }
        public var coverage: String {
            guard published else { return "未取得已发布班表" }
            return gap ? "未见标准遥测岗，需核对" : operators.joined(separator: "、")
        }
    }

    public static func shift(day: DayKey, rows: [(post: String, names: [String])],
                             published: Bool, personal: String?, done: Int = 0, todo: [String] = [],
                             matcher: ShiftMatcher, handover: ClockTime, calendar: Calendar = .dayMath) -> Shift? {
        guard (0...23).contains(handover.hour), (0...59).contains(handover.minute) else { return nil }
        let start = day.date(calendar: calendar, hour: handover.hour, minute: handover.minute)
        let end = day.adding(days: 1, calendar: calendar).date(calendar: calendar, hour: handover.hour, minute: handover.minute)
        let names = rows.filter { DutyWorkbench.isStandardTelemetryPost($0.post, matcher: matcher) }.flatMap(\.names)
        return Shift(day: day, start: start, end: end, published: published,
                     operators: published ? Set(names.filter { !$0.isEmpty }).sorted() : [],
                     contradictions: published ? DutyAgenda.conflicts(rows: rows, matcher: matcher).sorted() : [],
                     personal: personal, done: done, todo: todo)
    }

    public struct Trial: Sendable {
        public struct Change: Sendable {
            public let day: DayKey
            public let from: String
            public let to: String
            public let post: String
            public let before: Int
            public let after: Int
        }
        public let changes: [Change]
        public let warnings: [String]
    }

    /// Simulate replacing the holder of each post. An absent or ineligible substitute
    /// means an uncovered post in this hypothetical only. Never mutate either schedule.
    public static func trial(day: DayKey, me: String, substitute: String?, eligible: [SwapCandidate],
                             returnDay: DayKey?, mine: [DayKey: String], roster: Roster,
                             published: Set<DayKey>, matcher: ShiftMatcher, today: DayKey) -> Trial {
        var changes = [Trial.Change](), warnings = [String]()
        let candidate = eligible.first { $0.name == substitute && !$0.isUnpublishedDay }
        func replace(_ date: DayKey, _ from: String, _ to: String?, permitted: Bool) {
            guard date >= today, published.contains(date) else {
                warnings.append("\(date) 已过去或未发布，无法推演")
                return
            }
            let raw = from == me ? mine[date] : roster[from]?[date]
            let posts = DayRules.posts(raw, matcher: matcher)
            guard !posts.isEmpty, let original = roster[from]?[date],
                  Set(DayRules.posts(original, matcher: matcher)) == Set(posts) else {
                warnings.append("\(date) 个人岗位与全员班表无法对应，请先核对")
                return
            }
            let current = to == me ? mine[date] : to.flatMap { roster[$0]?[date] }
            let canCover = permitted && to != nil && to != from && DayRules.canCover(current, matcher: matcher)
                && DayRules.canCover(to.flatMap { roster[$0]?[date] }, matcher: matcher)
            if !canCover { warnings.append("\(date) 尚无符合条件的接替人") }
            if canCover && current == nil { warnings.append("\(date) 接替人无明确休息记录，请确认可用") }
            for post in Set(posts).sorted() {
                let before = roster.values.filter { DayRules.posts($0[date], matcher: matcher).contains(post) }.count
                changes.append(.init(day: date, from: from, to: canCover ? (to ?? "") : "待定",
                                     post: post, before: before, after: canCover ? before : before - 1))
            }
        }
        replace(day, me, substitute, permitted: candidate != nil)
        if let date = returnDay, let candidate, candidate.returnDays.contains(date), date != day,
           changes.first?.to == candidate.name {
            replace(date, candidate.name, me, permitted: true)
        } else if returnDay != nil {
            warnings.append("还班日期不可用，请重新选择")
        }
        if let candidate, candidate.consecutiveStreak >= 5 {
            warnings.append("\(candidate.name) 接班后连续工作 \(candidate.consecutiveStreak) 天，建议调整")
        }
        return Trial(changes: changes, warnings: warnings)
    }

    public static func draft(shift: Shift, next: Shift?, passes: Passes, now: Date, calendar: Calendar = .dayMath,
                             execution: String? = nil) -> String {
        let upcoming = passes.between(max(now, shift.start), shift.end)
        let conflicts = upcoming.filter { !$0.overlaps.isEmpty }
        let tasks = shift.todo.isEmpty ? (shift.done == 0 ? "未取得任务清单" : "清单已全部勾选") : shift.todo.joined(separator: "、")
        var lines = ["\(shift.day) 值班交接", "本班遥测  \(shift.coverage)", "下一班  \(next?.coverage ?? "待核对")",
                     "已勾选 \(shift.done) 项  ·  待办  \(tasks)"]
        if !shift.contradictions.isEmpty { lines.append("出勤与休假记录重叠  " + shift.contradictions.joined(separator: "、")) }
        if let execution, now >= shift.start, now < shift.end {
            lines.append(execution)
        } else if now >= shift.end {
            lines.append("班次已结束，请核对当时的数传计划与回执")
        } else {
            lines.append(upcoming.isEmpty ? "本班剩余时段未见已载入的数传计划" : "本班余下数传计划 \(upcoming.count) 圈，重叠待核 \(conflicts.count) 圈")
        }
        for pass in upcoming.prefix(execution == nil ? 4 : 0) {
            let date = DayKey(date: pass.start, calendar: calendar)
            let time = ClockTime(hour: calendar.component(.hour, from: pass.start), minute: calendar.component(.minute, from: pass.start))
            let notes = pass.end == nil ? "时间待核" : pass.overlaps.sorted().joined(separator: "、")
            lines.append("\(date.month)/\(date.day) \(time.text)  \(pass.title)" + (notes.isEmpty ? "" : "（\(notes)）"))
        }
        if execution == nil, upcoming.count > 4 { lines.append("其余 \(upcoming.count - 4) 圈请查看数传计划") }
        if now < shift.end, passes.missingStart > 0 { lines.append("另有 \(passes.missingStart) 条时间不明，请核原表") }
        lines.append("异常与补充  待交班人确认")
        return lines.joined(separator: "\n")
    }
}

extension DutyPlanner {
    /// Shift-relative phrases use the handover boundary. Explicit dates refer to a
    /// roster day for tasks and a calendar day for scheduled pass times.
    public static func localAnswer(_ question: String, now: Date, date: DayKey, passes: Passes,
                                   calendar: Calendar, handover: ClockTime, personal: Bool,
                                   shift: (DayKey) -> Shift?) -> String? {
        func mentions(_ terms: [String]) -> Bool { terms.contains { question.contains($0) } }
        if mentions(["下周", "上周", "星期", "周一", "周二", "周三", "周四", "周五", "周六", "周日", "明晚", "大后天"]) {
            return "请写明日期，例如 3月15日，或使用今天、明天、后天。"
        }
        // A malformed explicit date should never silently answer for today.
        if let regex = try? NSRegularExpression(pattern: #"(?:(\d{4})[年/-])?(\d{1,2})[月/-](\d{1,2})"#),
           let match = regex.firstMatch(in: question, range: NSRange(question.startIndex..., in: question)) {
            func number(_ index: Int) -> Int? {
                Range(match.range(at: index), in: question).flatMap { Int(question[$0]) }
            }
            if date.day != number(3) || date.month != number(2) || (number(1) ?? date.year) != date.year {
                return "未能确认日期，请检查后按年、月、日重试。"
            }
        }
        guard let current = DutyWorkbench.rosterDay(asOf: now, handover: handover, calendar: calendar) else {
            return "交接时间无效，请检查值班设置。"
        }
        let offset = mentions(["下一班", "下个班", "谁接班"]) ? 1 : mentions(["本班", "当班", "现在", "当前"]) ? 0 : nil
        let target = offset.map { current.adding(days: $0, calendar: calendar) } ?? date
        let range = mentions(["七天", "7天", "一周"]) ? 7 : mentions(["三天", "3天", "72小时"]) ? 3 : 1
        let days = (0..<range).map { target.adding(days: $0, calendar: calendar) }
        if mentions(["清单", "待办", "任务", "没做", "未完成"]), !mentions(["数传", "过境"]) {
            guard personal else { return "管理视图不读取个人任务。" }
            return days.map { day in
                guard let data = shift(day), data.done > 0 || !data.todo.isEmpty else { return "\(day) 未取得个人清单" }
                let items = data.todo.isEmpty ? "清单已全部勾选" : data.todo.joined(separator: "、")
                return "\(day) 已勾选 \(data.done) 项，待办 \(data.todo.count) 项\n\(items)"
            }.joined(separator: "\n\n")
        }
        if mentions(["数传", "过境", "同站", "同星", "卫星", "地面站"]) {
            let start = target.date(calendar: calendar)
            let end = target.adding(days: range, calendar: calendar).date(calendar: calendar)
            let rolling = mentions(["未来", "接下来", "下一圈", "下次", "24小时", "72小时"])
            let from = rolling ? now : (offset == nil ? start : target.date(calendar: calendar, hour: handover.hour, minute: handover.minute))
            let until = rolling ? now.addingTimeInterval(Double(range) * 86400)
                : (offset == nil ? end : target.adding(days: range, calendar: calendar).date(calendar: calendar, hour: handover.hour, minute: handover.minute))
            let review = mentions(["冲突", "重叠", "同站", "同星"])
            let matches = passes.between(from, until).filter { pass in
                if question.contains("同站") { return pass.overlaps.contains("同站") }
                if question.contains("同星") { return pass.overlaps.contains("同星") }
                return !review || !pass.overlaps.isEmpty
            }
            let limit = mentions(["下一圈", "下次"]) ? 1 : 8
            let period = rolling ? "未来 \(range * 24) 小时" : "\(target) 起 \(range)" + (offset == nil ? " 天" : " 个班次")
            var lines = [period + (review ? " · 同站或同星重叠" : " · 本机数传计划")]
            if matches.isEmpty { lines.append("当前批次未查到匹配记录，请核对计划。") }
            for pass in matches.prefix(limit) {
                let day = DayKey(date: pass.start, calendar: calendar)
                let time = ClockTime(hour: calendar.component(.hour, from: pass.start), minute: calendar.component(.minute, from: pass.start))
                lines.append("\(day.month)/\(day.day) \(time.text)  \(pass.title)  " + pass.overlaps.sorted().joined(separator: "、"))
            }
            if matches.count > limit && limit > 1 { lines.append("另有 \(matches.count - limit) 圈，请查看时间线。") }
            if passes.missingStart > 0 || passes.events.contains(where: { $0.end == nil }) { lines.append("部分时间不完整，未纳入重叠判断。") }
            return lines.joined(separator: "\n")
        }
        if mentions(["缺口", "漏排", "冲突", "谁接班", "谁值班", "谁值遥测", "谁在值班", "谁当班"]),
           !mentions(["实际", "到岗", "在岗", "打卡", "出勤"]) {
            return days.map { day in
                guard let data = shift(day) else { return "\(day) 缺少排班信息" }
                let clash = data.contradictions.isEmpty ? "" : " · 岗位与休假重叠 " + data.contradictions.joined(separator: "、")
                return "\(day)  遥测排班  \(data.coverage)" + clash
            }.joined(separator: "\n")
        }
        return nil
    }
}
