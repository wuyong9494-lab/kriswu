import Foundation

/// A local version of one month's accepted facts. Store the classifications
/// and rule flags verbatim. Decoding with a later release must never migrate
/// them to the current WorkloadRules or reinterpret historical workdays.
struct DutyMonthVersion: Codable, Identifiable, Sendable {
    struct Fact: Codable, Equatable, Sendable {
        let raw: String?
        let classification: String?
        let explanation: String?
        let holiday: Bool?
        let recordedRole: String?
        let active: Bool?
        let forced: Bool
        let correction: String?
        let work: Bool

        var description: String {
            let label = classification ?? "未纳入"
            let day = holiday.map { $0 ? "节假日" : "非节假日" } ?? "节假日历未知"
            return [raw ?? "无岗位", label, day, recordedRole, correction.map { "手动 · " + $0 }]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    let id: UUID
    let created: Date
    let month: DayKey
    let expected: [DayKey]
    let published: Set<DayKey>
    let rules: [DayKey: String]
    let people: [String: [DayKey: Fact]]

    var coverage: String { "已发布 \(published.count) / \(expected.count) 天" }
    var ruleIDs: String { Set(rules.values).sorted().joined(separator: "、") }
    var work: Int { people.values.reduce(0) { $0 + $1.values.filter(\.work).count } }

    init?(expected: [DayKey], days: [DayKey], members: [String: DutyReport.Member], roster: Roster,
          forced: Set<String>?, knownHolidays: Bool, created: Date = Date()) {
        guard let first = expected.first, !days.isEmpty, !members.isEmpty,
              expected.allSatisfy({ $0.year == first.year && $0.month == first.month }),
              Set(days).isSubset(of: Set(expected)), Set(days).count == days.count else { return nil }
        self.id = UUID()
        self.created = created
        month = DutyReportPeriod.month.start(first)
        self.expected = expected
        published = Set(days)
        let overrides = WorkloadCounter.overrides
        var keys = [DayKey: String]()
        for day in days {
            let r = WorkloadCounter.rules(on: day)
            let flags = [r.holidayDutyRestCounts, r.blankHolidayAfterDutyIsRest, r.blankWorkdayIsWork, r.dispatchScheduleOnly]
            keys[day] = "v\(r.version)·" + flags.map { $0 ? "1" : "0" }.joined()
        }
        rules = keys
        var result = [String: [DayKey: Fact]]()
        for (name, person) in members {
            var facts = [DayKey: Fact]()
            for day in days {
                let row = person.calendar[day]
                let holiday = knownHolidays ? (row?.holiday ?? ChinaHolidays.isHoliday(day)) : nil
                facts[day] = Fact(raw: roster[name]?[day], classification: row?.kind.rawValue,
                                  explanation: row?.reason, holiday: holiday,
                                  recordedRole: person.profile?.role(on: day)?.rawValue,
                                  active: person.profile?.isActive(on: day),
                                  forced: forced?.contains(name) == true, correction: overrides[name]?[day],
                                  work: row?.kind.isWorkload == true)
            }
            guard facts.values.filter(\.work).count == person.summary.workDays else { return nil }
            result[name] = facts
        }
        people = result
    }

    func matches(_ previous: Self) -> Bool {
        month == previous.month && expected == previous.expected && published == previous.published &&
        rules == previous.rules && people == previous.people
    }

    struct Change: Sendable, Identifiable {
        var id: String { day.description + name }
        let name: String
        let day: DayKey
        let before: String
        let after: String
        let factors: [String]
        let delta: Int
        let explanation: String?
    }

    /// Only name changed inputs supported by evidence. A new member or newly
    /// published date has no previous classification to explain.
    func differences(from old: Self) -> [Change]? {
        guard month == old.month else { return nil }
        var changes = [Change]()
        let names = Set(people.keys).union(old.people.keys).sorted()
        for day in published.union(old.published).sorted() {
            for name in names {
                let prior = old.people[name]?[day], newer = people[name]?[day]
                let revisedRule = rules[day] != old.rules[day]
                guard prior != nil || newer != nil, revisedRule || prior != newer else { continue }
                var factors = [String]()
                if let prior, let newer {
                    if prior.raw != newer.raw { factors.append("班表") }
                    if prior.correction != newer.correction { factors.append("手动纠正") }
                    if prior.holiday != newer.holiday { factors.append("节假日历") }
                    if prior.recordedRole != newer.recordedRole || prior.active != newer.active { factors.append("人员档案") }
                    if revisedRule || prior.forced != newer.forced { factors.append("统计规则") }
                } else if old.published.contains(day) != published.contains(day) {
                    factors.append("覆盖范围")
                }
                if factors.isEmpty || prior == nil || newer == nil { factors.append("无法归因") }
                let a = prior?.description ?? old.absence(on: day)
                let b = newer?.description ?? absence(on: day)
                let delta = (newer?.work == true ? 1 : 0) - (prior?.work == true ? 1 : 0)
                changes.append(Change(name: name, day: day, before: a, after: b, factors: factors,
                                      delta: delta, explanation: newer?.explanation))
            }
        }
        return changes
    }

    private func absence(on day: DayKey) -> String {
        if !expected.contains(day) { return "当时尚未到该日" }
        return published.contains(day) ? "未纳入该成员" : "未发布"
    }
}
