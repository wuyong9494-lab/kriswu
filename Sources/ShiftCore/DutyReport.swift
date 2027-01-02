import Foundation

/// A reporting window is calendar based. An unpublished day is missing evidence,
/// not an absence. Only the existing workload counter classifies roster days.
enum DutyReportPeriod: String, CaseIterable, Sendable {
    case week = "周报", month = "月报", year = "年度述职"

    func start(_ day: DayKey) -> DayKey {
        switch self {
        case .week:
            let weekday = Calendar.dayMath.component(.weekday, from: day.date(calendar: .dayMath, hour: 12))
            return day.adding(days: -((weekday + 5) % 7), calendar: .dayMath)
        case .month: return DayKey(year: day.year, month: day.month, day: 1)
        case .year: return DayKey(year: day.year, month: 1, day: 1)
        }
    }

    func offset(_ day: DayKey, _ n: Int) -> DayKey {
        let first = start(day)
        if self == .week { return first.adding(days: n * 7, calendar: .dayMath) }
        let date = first.date(calendar: .dayMath, hour: 12)
        guard let next = Calendar.dayMath.date(byAdding: self == .year ? .year : .month, value: n, to: date)
        else { return first }
        return DayKey(date: next, calendar: .dayMath)
    }

    func days(_ anchor: DayKey, through today: DayKey) -> [DayKey] {
        var next = start(anchor)
        let end = offset(next, 1)
        var result = [DayKey]()
        while next < end && next <= today {
            result.append(next)
            next = next.adding(days: 1, calendar: .dayMath)
        }
        return result
    }

    func title(_ day: DayKey) -> String {
        let a = start(day)
        switch self {
        case .week:
            let b = a.adding(days: 6, calendar: .dayMath)
            return "\(a) 至 \(b)"
        case .month: return "\(a.year) 年 \(a.month) 月"
        case .year: return "\(a.year) 年"
        }
    }
}

struct DutyReport: Sendable {
    struct Evidence: Sendable {
        let kind: WorkloadCounter.Kind
        let raw: String?
        let reason: String
        let role: PersonRole
        let forced: Bool
        let holiday: Bool
        var working: Bool { kind.isWorkload || kind == .attendance }
    }

    struct Month: Identifiable, Sendable {
        var id: DayKey { start }
        let start: DayKey
        let days: [DayKey]
        let expected: Int
        let work: Int
        let present: Int
        let duty: Int
        let holidayDuty: Int
        var title: String { "\(start.year) 年 \(start.month) 月" }
    }

    struct Member: Sendable {
        let summary: PersonWorkload
        let calendar: [DayKey: Evidence]
        let dates: [DayKey]
        let posts: [String]
        let profile: PersonProfile?
        var activeRange: String {
            let joined = profile?.joined.map { "到岗 " + $0.description }
            let left = profile?.left.map { "离岗 " + $0.description }
            let confirmed = [joined, left].compactMap { $0 }.joined(separator: " · ")
            return confirmed.isEmpty ? "在岗范围由班表推算" : confirmed
        }
        var individuallyAssigned: Int { calendar.values.filter { $0.raw != nil }.count }
        var roleNames: String {
            PersonRole.allCases.filter { role in calendar.values.contains { $0.role == role } }
                .map(\.rawValue).joined(separator: " / ")
        }
        var covered: String {
            guard let first = dates.first, let last = dates.last else { return "无可核对日期" }
            return "\(first) 至 \(last) · \(dates.count) 天"
        }
        var longest: Int {
            var last: DayKey?, run = 0, best = 0
            for day in dates where calendar[day]?.working == true {
                run = last?.adding(days: 1, calendar: .dayMath) == day ? run + 1 : 1
                best = max(best, run)
                last = day
            }
            return best
        }
        func matches(_ peer: Member, post: String?) -> Bool {
            guard dates == peer.dates, !dates.isEmpty else { return false }
            if let post, (!posts.contains(post) || !peer.posts.contains(post)) { return false }
            return dates.allSatisfy { day in
                calendar[day]?.role == peer.calendar[day]?.role &&
                    calendar[day]?.forced == peer.calendar[day]?.forced
            }
        }
    }

    struct Previous: Sendable {
        let expected: [DayKey]
        let people: [String: PersonWorkload]
        var title: String {
            guard let a = expected.first, let b = expected.last else { return "上期" }
            return "\(a) 至 \(b)"
        }
        func covered(_ p: PersonWorkload) -> Int {
            p.presentDays + p.offDays + p.holidayDays + p.unassignedDays
        }
    }
    let previous: Previous
    let period: DutyReportPeriod
    let expected: [DayKey]
    let days: [DayKey]
    let members: [String: Member]
    let people: [PersonWorkload]
    let unknownHolidays: Bool
    let monthly: DutyMonthVersion?
    var coverage: String { "已发布 \(days.count) / \(expected.count) 天" }
    var dateSpan: String {
        guard let first = expected.first, let last = expected.last else { return "未到统计日期" }
        return "\(first) 至 \(last)"
    }

    static func build(period: DutyReportPeriod, anchor: DayKey, today: DayKey, published: Set<DayKey>,
                      roster: Roster, matcher: ShiftMatcher, forced: Set<String>?, calendar: Calendar) throws -> Self {
        let expected = period.days(anchor, through: today)
        let days = expected.filter(published.contains)
        try Task.checkCancellation()
        let knownYears = ChinaHolidays.knownYears
        let unknownHolidays = days.contains { !knownYears.contains($0.year) }
        let holidays = Set(days.filter(ChinaHolidays.isHoliday))
        let profiles = WorkloadCounter.profiles
        var members: [String: Member] = [:]
        let monthDays = Dictionary(grouping: days, by: { DutyReportPeriod.month.start($0) })
        let people = try WorkloadCounter.countWithEvidence(roster: roster, days: days, matcher: matcher,
                                                           members: forced, calendar: calendar) { person, explained in
            try Task.checkCancellation()
            let name = person.name
            let history = roster[name] ?? [:]
            let pinned = forced?.contains(name) == true
            var evidence: [DayKey: Evidence] = [:]
            for chunk in monthDays.values {
                let cutoff = chunk.max()
                let group = WorkloadCounter.isGroupMember(history: history, matcher: matcher, asOf: cutoff, name: name)
                let dispatch = WorkloadCounter.isDispatchPerson(name: name, history: history, matcher: matcher, asOf: cutoff)
                let inferred: PersonRole = dispatch ? .dispatch : (group ? .group : .daily)
                for day in chunk {
                    guard let entry = explained[day] else { continue }
                    let role = profiles[name]?.role(on: day) ?? inferred
                    evidence[day] = Evidence(kind: entry.kind, raw: history[day], reason: entry.reason, role: role,
                                             forced: pinned, holiday: holidays.contains(day))
                }
            }
            let posts = person.posts.keys.filter { !WorkloadCounter.isOff($0, matcher: matcher) && !WorkloadCounter.isTrip($0) }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            members[name] = Member(summary: person, calendar: evidence, dates: evidence.keys.sorted(),
                                   posts: posts, profile: profiles[name])
        }
        try Task.checkCancellation()
        let previousStart = period.offset(anchor, -1)
        let previousEnd = period.start(anchor).adding(days: -1, calendar: calendar)
        var comparisonDays = period.days(previousStart, through: min(previousEnd, today))
        if today < period.offset(anchor, 1).adding(days: -1, calendar: calendar) {
            comparisonDays = Array(comparisonDays.prefix(expected.count))
        }
        let prior = WorkloadCounter.count(roster: roster, days: comparisonDays.filter(published.contains),
                                          matcher: matcher, members: forced, calendar: calendar)
        let previous = Previous(expected: comparisonDays, people: Dictionary(uniqueKeysWithValues: prior.map { ($0.name, $0) }))
        let monthly = period == .month ? DutyMonthVersion(expected: expected, days: days, members: members,
            roster: roster, forced: forced, knownHolidays: !unknownHolidays) : nil
        return DutyReport(previous: previous, period: period, expected: expected, days: days, members: members,
                          people: people, unknownHolidays: unknownHolidays, monthly: monthly)
    }

    func months(for member: Member) -> [Month] {
        Dictionary(grouping: expected, by: { DutyReportPeriod.month.start($0) }).sorted { $0.key < $1.key }.map { start, range in
            let known = range.filter { member.calendar[$0] != nil }
            let duty = known.filter { member.calendar[$0]?.kind == .duty }
            return Month(start: start, days: known, expected: range.count,
                         work: known.filter { member.calendar[$0]?.kind.isWorkload == true }.count,
                         present: known.filter { member.calendar[$0]?.working == true }.count,
                         duty: duty.count, holidayDuty: duty.filter { member.calendar[$0]?.holiday == true }.count)
        }
    }

    struct Comparison: Sendable {
        let names: [String]
        let average: Double
        let difference: Double
        let factors: [String]
    }

    /// Peer means exclude the subject. Do not include members with different
    /// eligible dates even if the count of those dates is the same.
    func comparison(for member: Member, post: String?, metric: DutyWorkloadMetric) -> Comparison? {
        if unknownHolidays && [.holiday, .holidayDuty, .holidayWork].contains(metric) { return nil }
        let peers = members.values.filter { $0.summary.name != member.summary.name && member.matches($0, post: post) }
        guard !peers.isEmpty, let own = metric.value(member.summary, rest: [:]) else { return nil }
        func mean(_ key: DutyWorkloadMetric) -> Double {
            Double(peers.compactMap { key.value($0.summary, rest: [:]) }.reduce(0, +)) / Double(peers.count)
        }
        let average = mean(metric)
        var components: [DutyWorkloadMetric] = []
        switch metric {
        case .work: components = [.regular, .duty, .dutyRest, .trip]
        case .present: components = [.regular, .duty, .dutyRest, .trip, .attendance]
        default: break
        }
        let factors = components.compactMap { key -> String? in
            guard let value = key.value(member.summary, rest: [:]) else { return nil }
            let delta = Double(value) - mean(key)
            guard abs(delta) >= 0.05 else { return nil }
            return "\(key.rawValue) \(String(format: "%+.1f", delta))"
        }
        return Comparison(names: peers.map(\.summary.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending },
                          average: average, difference: Double(own) - average, factors: factors)
    }

    /// Only personal counts are used. No log body, colleague names, attachments or transcript.
    func draft(for member: Member, records: [String: TaskDayRecord] = [:], logDates: [DayKey] = []) -> DutyReportDraft {
        let p = member.summary
        let valid = Set(member.dates)
        let rows = months(for: member)
        let tasks = member.dates.compactMap { records[$0.description] }.filter { $0.total > 0 }
        let logs = logDates.filter(valid.contains)
        var lines = [
            "\(dateSpan) · \(coverage)",
            "\(member.activeRange)。本人原班表有记录 \(member.individuallyAssigned) 天。以下统计按班表规则折算，实际出勤情况待本人核对。",
            "\(p.name) 纳入统计 \(member.dates.count) 天。按班表及修正记录，工作量 \(p.workDays) 天，上班 \(p.presentDays) 天，最长连续上班 \(member.longest) 天。",
            "日常 \(p.regularDays) 天，其中未排岗位 \(p.blankWorkDays) 天。出差 \(p.tripDays) 天，计入工作量的值班调休 \(p.dutyRestDays) 天。"
        ]
        if unknownHolidays {
            lines.append("遥测 \(p.dutyDays) 次。部分年份缺少节假日日历，请另行核对假期明细。")
        } else {
            lines.append("遥测 \(p.dutyDays) 次，其中节假日 \(p.holidayDutyDays) 次。节假日上班合计 \(p.holidayWorkedDays) 天。")
        }
        if let previousPerson = previous.people[p.name] {
            lines.append("上期（\(previous.title)）纳入统计 \(previous.covered(previousPerson)) 天，工作量 \(previousPerson.workDays) 天，遥测 \(previousPerson.dutyDays) 次。")
        }
        let detail = member.posts.prefix(6).compactMap { post in
            p.posts[post].map { "\(post) \($0) 天" }
        }
        if !detail.isEmpty { lines.append("原班表岗位摘录（同日可多岗）" + detail.joined(separator: "、") + "。") }
        if !tasks.isEmpty {
            lines.append("本机有 \(tasks.count) 天的清单归档，归档时已勾选 \(tasks.reduce(0) { $0 + $1.done.count }) / \(tasks.reduce(0) { $0 + $1.total }) 项。")
        }
        if !logs.isEmpty { lines.append("本机工作留痕共 \(logs.count) 条，覆盖 \(Set(logs).count) 天。") }
        if member.dates.count < expected.count {
            lines.append("统计仅覆盖已发布且计入本人的日期。其余日期缺少数据或不在统计范围内。")
        }
        if period == .year {
            for row in rows where !row.days.isEmpty {
                lines.append("\(row.title) · 纳入 \(row.days.count) / \(row.expected) 天，工作量 \(row.work) 天，上班 \(row.present) 天，遥测 \(row.duty) 次。")
            }
        }
        return DutyReportDraft(title: period.rawValue + " · " + p.name, period: dateSpan,
                               text: lines.joined(separator: "\n\n"), months: rows, holidayKnown: !unknownHolidays)
    }
}
