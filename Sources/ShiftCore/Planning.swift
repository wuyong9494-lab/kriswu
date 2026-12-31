import Foundation

/// 节假日值班统计：每个人在法定节假日里值了几次遥测、上了几天班（跨年累计）。
public struct HolidayDuty: Equatable, Sendable {
    public var name: String
    /// 节假日遥测次数
    public var dutyDays: Int
    /// 节假日上班天数（遥测、日常及计入上班但不算工作量的日期）
    public var workDays: Int
    /// 节假日遥测的日子
    public var dutyDates: [DayKey]
}

public enum HolidayDutyStats {
    /// days：统计哪些日子（一般是网站已排班、到今天为止的日子）
    public static func count(roster: Roster, days: Set<DayKey>, matcher: ShiftMatcher) -> [HolidayDuty] {
        let holidays = days.filter(ChinaHolidays.isHoliday).sorted()
        guard !holidays.isEmpty, let first = days.min(), let last = days.max() else { return [] }
        let active = first.adding(days: -WorkloadCounter.activeAfter, calendar: .dayMath)...last.adding(days: 14, calendar: .dayMath)

        // 只分类有假日的月份，带上每个假日前两天，覆盖跨月、跨年的交接休息。
        let months = Dictionary(grouping: holidays) { $0.year * 100 + $0.month }.values.map { month in
            let context = Set(month.flatMap { day in
                (0...WorkloadCounter.restPerDuty).map { day.adding(days: -$0, calendar: .dayMath) }
            })
            return (days: month, context: context)
        }
        let locale = Locale(identifier: "zh_CN")
        var result: [HolidayDuty] = []
        for (name, history) in roster where history.keys.contains(where: active.contains) {
            // 工作量按有效排班的首末日推断在岗范围。保留这两个锚点，避免每月重扫全部历史。
            let valid = history.keys.filter { WorkloadCounter.effective(history[$0], matcher: matcher) != nil }
            var bounds: [DayKey: String] = [:]
            if let start = valid.min() { bounds[start] = history[start] }
            if let end = valid.max() { bounds[end] = history[end] }
            var duty: [DayKey] = []
            var work = 0
            for month in months {
                var nearby = bounds
                for date in month.context { nearby[date] = history[date] }
                // 轮组与调度的空岗规则只影响普通工作日，假日无需再推断近三个月的轮岗身份。
                let kinds = WorkloadCounter.kinds(of: nearby, days: month.days, matcher: matcher,
                                                  rotating: false, groupMember: false, name: name, calendar: .dayMath)
                for date in month.days {
                    switch kinds[date] {
                    case .duty: duty.append(date); work += 1
                    case .regular, .attendance: work += 1
                    default: break
                    }
                }
            }
            if work > 0 {
                result.append(HolidayDuty(name: name, dutyDays: duty.count, workDays: work, dutyDates: duty.sorted()))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.dutyDays != rhs.dutyDays { return lhs.dutyDays > rhs.dutyDays }
            if lhs.workDays != rhs.workDays { return lhs.workDays > rhs.workDays }
            return lhs.name.compare(rhs.name, locale: locale) == .orderedAscending
        }
    }
}

/// 请假规划：想休的一段日子，要用几天、撞不撞遥测。
public struct LeavePlan: Equatable, Sendable {
    /// 要请假（用待休）的日子：排了岗位的，或者网站还没排、但是工作日的
    public var needDays: [DayKey]
    /// 本来就不用上班的：周末、法定假日、已经是休息的
    public var freeDays: [DayKey]
    /// 排了遥测的日子（要先换出去）
    public var dutyDays: [DayKey]
    /// 网站还没排班的工作日（先按要请假算）
    public var unknownDays: [DayKey]
}

public enum LeavePlanner {
    /// 智能拼假推荐（如「请 2 天休 7 天」）
    public struct BridgeSuggestion: Equatable, Hashable, Sendable {
        public var start: DayKey
        public var end: DayKey
        public var needDays: [DayKey]
        public var freeDays: [DayKey]
        public var dutyDays: [DayKey]
        public var totalDays: Int
        public var title: String
        /// 杠杆倍率 = totalDays / max(1, needDays.count)
        public var ratio: Double { Double(totalDays) / Double(max(1, needDays.count)) }

        public init(start: DayKey, end: DayKey, needDays: [DayKey], freeDays: [DayKey],
                    dutyDays: [DayKey], totalDays: Int, title: String) {
            self.start = start
            self.end = end
            self.needDays = needDays
            self.freeDays = freeDays
            self.dutyDays = dutyDays
            self.totalDays = totalDays
            self.title = title
        }
    }

    /// mine：我的排班；published：网站已经正式排了班的日子。
    public static func plan(from start: DayKey, to end: DayKey, mine: [DayKey: String], published: Set<DayKey>,
                            matcher: ShiftMatcher, calendar: Calendar = .current) -> LeavePlan {
        var plan = LeavePlan(needDays: [], freeDays: [], dutyDays: [], unknownDays: [])
        guard start <= end else { return plan }
        var day = start
        var guardCount = 0
        while day <= end, guardCount < 120 {
            guardCount += 1
            let posts = mine[day].map { $0.split(separator: "+").map { matcher.displayName(String($0)) } } ?? []
            let working = posts.contains { !WorkloadCounter.isOff($0, matcher: matcher) }
            if posts.contains(where: WorkloadCounter.isDuty) { plan.dutyDays.append(day) }
            if working {
                plan.needDays.append(day)
            } else if !posts.isEmpty || ChinaHolidays.isHoliday(day) || !ChinaHolidays.isWorkday(day, calendar: calendar) {
                plan.freeDays.append(day)
            } else if published.contains(day) {
                // 网站排了这天、没给我排：本来就不用去
                plan.freeDays.append(day)
            } else {
                plan.unknownDays.append(day)
                plan.needDays.append(day)
            }
            day = day.adding(days: 1, calendar: calendar)
        }
        return plan
    }

    /// 扫描未来 horizonDays 天内的法定节假日块，计算高性价比「请 N 天休 M 天」拼假方案
    public static func bridgeSuggestions(from today: DayKey, horizonDays: Int = 180,
                                         mine: [DayKey: String], published: Set<DayKey>,
                                         matcher: ShiftMatcher, maxNeedDays: Int = 4,
                                         calendar: Calendar = .current) -> [BridgeSuggestion] {
        guard horizonDays > 0, maxNeedDays >= 1 else { return [] }
        let limit = today.adding(days: horizonDays, calendar: calendar)
        // 找出未来所有连续法定节假日块
        var runs: [[DayKey]] = []
        var cursor = today
        while cursor <= limit {
            if ChinaHolidays.isHoliday(cursor) {
                var run = [cursor]
                var next = cursor.adding(days: 1, calendar: calendar)
                while next <= limit && ChinaHolidays.isHoliday(next) {
                    run.append(next)
                    next = next.adding(days: 1, calendar: calendar)
                }
                runs.append(run)
                cursor = next
            } else {
                cursor = cursor.adding(days: 1, calendar: calendar)
            }
        }

        func festivalTitle(for day: DayKey) -> String {
            switch (day.month, day.day) {
            case (1, 1...5): return "元旦拼假"
            case (1, 20...31), (2, 1...25): return "春节拼假"
            case (4, 1...8): return "清明拼假"
            case (4, 28...30), (5, 1...7): return "五一拼假"
            case (5, 25...31), (6, 1...25): return "端午拼假"
            case (9, 10...28): return "中秋拼假"
            case (9, 29...30), (10, 1...10): return "国庆拼假"
            default: return "\(day.month)月假期拼假"
            }
        }

        var results: [BridgeSuggestion] = []
        for run in runs {
            guard let first = run.first, let last = run.last else { continue }
            var best: BridgeSuggestion?
            // 在假期前/后分别尝试延伸 0...6 天，把相邻周末也自动接进来
            for before in 0...6 {
                for after in 0...6 where before > 0 || after > 0 {
                    var start = first.adding(days: -before, calendar: calendar)
                    var end = last.adding(days: after, calendar: calendar)
                    if start < today { start = today }
                    // 向外吞并相邻免费日（周末/已有休息）最大化总连休天数
                    while start > today {
                        let prev = start.adding(days: -1, calendar: calendar)
                        let p = plan(from: prev, to: prev, mine: mine, published: published, matcher: matcher, calendar: calendar)
                        if p.needDays.isEmpty { start = prev } else { break }
                    }
                    while true {
                        let next = end.adding(days: 1, calendar: calendar)
                        if next > limit.adding(days: 14, calendar: calendar) { break }
                        let p = plan(from: next, to: next, mine: mine, published: published, matcher: matcher, calendar: calendar)
                        if p.needDays.isEmpty { end = next } else { break }
                    }
                    let p = plan(from: start, to: end, mine: mine, published: published, matcher: matcher, calendar: calendar)
                    let total = p.needDays.count + p.freeDays.count
                    guard !p.needDays.isEmpty, p.needDays.count <= maxNeedDays,
                          total >= p.needDays.count + 3, total > run.count + p.needDays.count else { continue }
                    let candidate = BridgeSuggestion(
                        start: start, end: end,
                        needDays: p.needDays, freeDays: p.freeDays, dutyDays: p.dutyDays,
                        totalDays: total, title: festivalTitle(for: first))
                    if let cur = best {
                        // 优先不撞遥测，再比杠杆倍率，再比总连休天数，最后取请假天数更少的
                        let curSafe = cur.dutyDays.isEmpty ? 1 : 0
                        let candSafe = candidate.dutyDays.isEmpty ? 1 : 0
                        if candSafe != curSafe {
                            if candSafe > curSafe { best = candidate }
                        } else if abs(candidate.ratio - cur.ratio) > 0.05 {
                            if candidate.ratio > cur.ratio { best = candidate }
                        } else if candidate.totalDays != cur.totalDays {
                            if candidate.totalDays > cur.totalDays { best = candidate }
                        } else if candidate.needDays.count < cur.needDays.count {
                            best = candidate
                        }
                    } else {
                        best = candidate
                    }
                }
            }
            if let best { results.append(best) }
        }
        return results.sorted { a, b in
            if abs(a.ratio - b.ratio) > 0.1 { return a.ratio > b.ratio }
            return a.start < b.start
        }
    }
}

/// 把组别工作内容拆成一条条，做成当天的任务清单。
public enum TaskList {
    private static let numbering = try! NSRegularExpression(pattern: #"^\s*(?:[•●]\s*)?(?:\d+|[一二三四五六七八九十]+)\s*[、.．)）:：]\s*"#)

    public static func items(from note: String) -> [String] {
        // 注意事项不是要做的事，不进清单。
        // 与「组内工作内容」保持同样条数：
        // - 有分组小标题（如「下午可做：」「新星规划：」「上午可做：」）时，每个小标题与其下所有「•」子项合并为 1 条任务，
        //   组内工作内容有 2 段时今日清单即严格为 2 条，不再把子项或句内「。」「；」拆成 3 条以上；
        // - 无小标题时，保持 displayLines 的一行一条（带编号的「1、…；2、…」已在 displayLines 中拆行）。
        let lines = GroupNotes.displayLines(GroupNotes.split(note).work)
        var out: [String] = []
        var activeSection: String?
        var sectionBodies: [String] = []

        func cleanPiece(_ raw: String) -> String {
            let ns = raw as NSString
            let stripped = numbering.stringByReplacingMatches(
                in: raw,
                range: NSRange(location: 0, length: ns.length),
                withTemplate: ""
            )
            return stripped
                .replacingOccurrences(of: #"^[•●/／]+\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "，,；;。")))
        }

        func flushSection() {
            guard let sec = activeSection else { return }
            if !sectionBodies.isEmpty {
                out.append("\(sec)：\(sectionBodies.joined(separator: "、"))")
            }
            activeSection = nil
            sectionBodies = []
        }

        for line in lines {
            if GroupNotes.isSectionHeader(line) {
                flushSection()
                let header = String(line.trimmingCharacters(in: .whitespaces).dropLast())
                    .trimmingCharacters(in: .whitespaces)
                activeSection = header.isEmpty ? nil : header
                continue
            }
            let cleaned = cleanPiece(line)
            guard !cleaned.isEmpty else { continue }
            if activeSection != nil {
                sectionBodies.append(cleaned)
            } else {
                out.append(cleaned)
            }
        }
        flushSection()
        return out
    }

    /// 内容稳定键：避免网站在顶部插入一条或调整顺序导致已勾选事项错位。
    /// occurrence 用于同一组内出现完全相同文案时的消歧（0 = 第一次出现）
    public static func stableKey(group: String, item: String, occurrence: Int = 0) -> String {
        let normalized = item
            .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "，,。；;：:•●"))
            .lowercased()
        let base = "\(group)|\(normalized)"
        return occurrence > 0 ? "\(base)#\(occurrence)" : base
    }

    /// 返回带稳定键的任务条目（供 App、小组件、Live Activity 共用）
    public static func keyedItems(group: String, from note: String) -> [(key: String, text: String)] {
        var seen: [String: Int] = [:]
        return items(from: note).map { text in
            let base = stableKey(group: group, item: text)
            let count = seen[base, default: 0]
            seen[base] = count + 1
            return (key: stableKey(group: group, item: text, occurrence: count), text: text)
        }
    }
}

/// 一天的清单做了哪些。按当时的清单存档：以后组别工作内容改了，旧记录不变。
public struct TaskDayRecord: Codable, Equatable, Hashable, Sendable {
    /// 那天的班（显示用）
    public var shift: String?
    public var done: [String]
    public var todo: [String]

    public init(shift: String? = nil, done: [String], todo: [String]) {
        self.shift = shift
        self.done = done
        self.todo = todo
    }

    public var total: Int { done.count + todo.count }
    public var isComplete: Bool { todo.isEmpty && !done.isEmpty }

    /// 「清单 5/6」「清单 6/6 全部做完」
    public var progress: String {
        "清单 \(done.count)/\(total)" + (isComplete ? " 全部做完" : "")
    }

    /// 交接、汇总用的两行：已完成……；未完成……
    public var lines: [String] {
        var lines: [String] = []
        if !done.isEmpty { lines.append("已完成：" + done.joined(separator: "；")) }
        if !todo.isEmpty { lines.append("未完成：" + todo.joined(separator: "；")) }
        return lines
    }

    /// 只留 cutoff 那天及以后的（key 是 yyyy-MM-dd）
    public static func pruned(_ history: [String: TaskDayRecord], keepingFrom cutoff: DayKey) -> [String: TaskDayRecord] {
        let first = cutoff.description
        return history.filter { $0.key >= first }
    }
}

/// 数据核对：找出可能读漏、读错的地方
public struct DataIssue: Hashable, Sendable {
    public enum Kind: String, Sendable { case noRestAfterDuty = "遥测后没写休息", unknownPost = "认不出的岗位", thinDay = "这天人数偏少" }
    public var kind: Kind
    public var day: DayKey?
    public var name: String?
    public var text: String
}

public enum DataCheck {
    /// roster：全员排班；published：网站已排班的日子；members：只按排班算的人；看最近 days 天
    public static func issues(roster: Roster, published: Set<DayKey>, matcher: ShiftMatcher, members: Set<String>?,
                              today: DayKey, lookback: Int = 60, calendar: Calendar = .current) -> [DataIssue] {
        var result: [DataIssue] = []
        let start = today.adding(days: -lookback, calendar: calendar)
        let recent = published.filter { $0 >= start && $0 <= today }

        // 1. 遥测后接下来的工作日网站上什么都没写：按规则算上班，可能是没读到「休息」
        for (name, history) in roster where WorkloadCounter.rules.blankWorkdayIsWork
            && !WorkloadCounter.isRotating(name: name, history: history, members: members, matcher: matcher) {
            for (day, raw) in history where day >= start && day <= today
                && raw.split(separator: "+").contains(where: { WorkloadCounter.isDuty(matcher.displayName(String($0))) }) {
                // 只看按规则该休的那几天（假期里值的只休第二天，之后的工作日本来就该上班）
                for d in SchedulePatterns.expectedRest(after: day, calendar: calendar) {
                    guard d <= today, recent.contains(d) else { break }
                    if history[d] != nil { continue }
                    if ChinaHolidays.isWorkday(d, calendar: calendar) {
                        result.append(DataIssue(kind: .noRestAfterDuty, day: d, name: name,
                                                text: "\(name) \(day.month)月\(day.day)日遥测，\(d.month)月\(d.day)日网站上什么都没写，现在按上班算"))
                        break
                    }
                }
            }
        }

        // 2. 认不出的岗位：既不是组别、遥测、调度，也不是休息、出差，也不在班次设置里
        var unknown: [String: Int] = [:]
        for history in roster.values {
            for (day, raw) in history where day >= start && day <= today {
                for part in raw.split(separator: "+") {
                    let post = matcher.displayName(String(part))
                    if matcher.match(post) == nil && !GroupNotes.isGroup(post) && !WorkloadCounter.isDuty(post)
                        && !WorkloadCounter.isOff(post, matcher: matcher) && !WorkloadCounter.isTrip(post) {
                        unknown[post, default: 0] += 1
                    }
                }
            }
        }
        for (post, n) in unknown.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }) {
            result.append(DataIssue(kind: .unknownPost, day: nil, name: nil, text: "岗位「\(post)」出现 \(n) 次，App 不认识，按日常班算"))
        }

        // 3. 某天读到的人明显比平时少：可能这天没读全
        // 工作日和周末、假日分开比（周末本来就只有遥测、休息的人）
        for workday in [true, false] {
            let counts = recent.filter { ChinaHolidays.isWorkday($0, calendar: calendar) == workday }
                .map { d in (d, roster.values.filter { $0[d] != nil }.count) }
            let sorted = counts.map(\.1).sorted()
            guard sorted.count >= 5 else { continue }
            let median = sorted[sorted.count / 2]
            for (d, n) in counts.sorted(by: { $0.0 > $1.0 }) where n * 2 < median {
                result.append(DataIssue(kind: .thinDay, day: d, name: nil, text: "\(d.month)月\(d.day)日只读到 \(n) 人（平时约 \(median) 人），可能没读全"))
            }
        }
        return result.sorted { ($0.day ?? today, $1.text) > ($1.day ?? today, $0.text) }
    }
}

/// 节假日值班预测：网站公告的规则——「预先两周排出前一次（节假日）未值班的和值班次数少的人员名单（预留人员）；
/// 然后询问是否有自愿报名的同事顶替（无人报名就按名单执行）」。
/// 这里按这条规则排出下一个节假日的预留名单（不知道谁会自愿报名，所以只是参考）。
public enum HolidayDutyPlanner {
    public struct Candidate: Equatable, Sendable {
        public var name: String
        /// 上一个节假日值没值遥测
        public var servedLastHoliday: Bool
        /// 近一年节假日值遥测的次数
        public var holidayDuties: Int
        /// 近一年值遥测的总次数
        public var duties: Int
    }

    public struct Plan: Equatable, Sendable {
        /// 下一个节假日（连续放假的日子）
        public var days: [DayKey]
        /// 上一个节假日
        public var lastHoliday: [DayKey]
        /// 预留名单：按规则排在前面的，人数 = 假期天数
        public var reserve: [Candidate]
        /// 其余人，按同样的顺序
        public var others: [Candidate]
        /// 名单大约哪天排出（假期前两周）
        public var listDate: DayKey
    }

    /// 从 from 往后（back = true 时往前）找第一段连续的法定节假日
    static func holidayRun(from: DayKey, back: Bool, calendar: Calendar) -> [DayKey] {
        var day = from
        let step = back ? -1 : 1
        for _ in 0..<400 {
            if ChinaHolidays.isHoliday(day) {
                var run = [day]
                var d = day.adding(days: step, calendar: calendar)
                while ChinaHolidays.isHoliday(d) { run.append(d); d = d.adding(days: step, calendar: calendar) }
                return run.sorted()
            }
            day = day.adding(days: step, calendar: calendar)
        }
        return []
    }

    /// pool：参加遥测轮转的人（不传就用近一年值过遥测的人）
    public static func plan(roster: Roster, today: DayKey, matcher: ShiftMatcher, pool: Set<String>? = nil,
                            people: [String: SiteAPI.Person] = [:], calendar: Calendar = .current) -> Plan? {
        // 正在放假：看这个假期（从假期第一天算起）；否则看下一个
        var start = today
        while ChinaHolidays.isHoliday(start), ChinaHolidays.isHoliday(start.adding(days: -1, calendar: calendar)) {
            start = start.adding(days: -1, calendar: calendar)
        }
        let next = holidayRun(from: start, back: false, calendar: calendar)
        guard let first = next.first else { return nil }
        let last = holidayRun(from: first.adding(days: -1, calendar: calendar), back: true, calendar: calendar)
        let since = today.adding(days: -365, calendar: calendar)
        func isDuty(_ raw: String?) -> Bool {
            (WorkloadCounter.effective(raw, matcher: matcher) ?? "").split(separator: "+")
                .contains { WorkloadCounter.isDuty(matcher.displayName(String($0))) }
        }
        let names = pool ?? Set(roster.filter { _, h in h.contains { $0.key >= since && isDuty($0.value) } }.keys)
        // 分研发岗、生产岗时，节假日只由一条线值（近一年节假日谁值得多就是哪条线；没记录时用生产岗）
        func line(_ name: String) -> String {
            let c = people[name]?.category ?? ""
            return c.contains("研") ? "研发" : (c.contains("生") ? "生产" : "")
        }
        let lines = Set(names.map(line)).subtracting([""])
        var holidayLine: String?
        if lines.count >= 2 {
            var counts: [String: Int] = [:]
            for name in names where !line(name).isEmpty {
                counts[line(name), default: 0] += (roster[name] ?? [:])
                    .filter { $0.key >= since && ChinaHolidays.isHoliday($0.key) && isDuty($0.value) }.count
            }
            holidayLine = counts.filter { $0.value > 0 }
                .max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
                ?? (lines.contains("生产") ? "生产" : nil)
        }
        let candidates = names.filter { people[$0]?.onDuty != false && (holidayLine == nil || line($0) != (holidayLine == "生产" ? "研发" : "生产")) }
            .map { name -> Candidate in
            let history = roster[name] ?? [:]
            let duties = history.filter { $0.key >= since && $0.key < first && isDuty($0.value) }.keys
            return Candidate(name: name,
                             servedLastHoliday: last.contains { isDuty(history[$0]) },
                             holidayDuties: duties.filter(ChinaHolidays.isHoliday).count,
                             duties: duties.count)
        }
        // 上次没值的在前；节假日值得少的在前；总共值得少的在前
        let sorted = candidates.sorted {
            ($0.servedLastHoliday ? 1 : 0, $0.holidayDuties, $0.duties, $0.name)
                < ($1.servedLastHoliday ? 1 : 0, $1.holidayDuties, $1.duties, $1.name)
        }
        let n = min(next.count, sorted.count)
        return Plan(days: next, lastHoliday: last, reserve: Array(sorted.prefix(n)), others: Array(sorted.dropFirst(n)),
                    listDate: first.adding(days: -14, calendar: calendar))
    }
}
