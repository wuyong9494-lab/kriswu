import Foundation

/// Today is a view of the published schedule and the currently loaded batch.
/// No predictions, reminder receipts or completion states are inferred here.
public enum DutyAgenda {
    public static func nextWork(after day: DayKey, schedule: [DayKey: String], knownDays: Set<DayKey>,
                                matcher: ShiftMatcher) -> DayKey? {
        for next in schedule.keys.filter({ $0 > day && knownDays.contains($0) }).sorted() {
            if let raw = schedule[next], DutyBurdenAnalysis.isDocumentedWork(raw, matcher: matcher) {
                return next
            }
        }
        return nil
    }

    public static func nextPasses(_ rows: [PassPlanRow], batchDate: Date?, now: Date, until end: Date,
                                  calendar: Calendar) -> [UpcomingPass] {
        guard end > now else { return [] }
        // Bare clock times are only meaningful on a known batch day. Never
        // move yesterday's partial timestamps onto today's timeline at midnight.
        let datedToday = batchDate.map { $0 <= now && calendar.isDate($0, inSameDayAs: now) } == true
        let candidates = rows.filter { row in
            let stamp = row.start.trimmingCharacters(in: .whitespacesAndNewlines)
            return !stamp.isEmpty && (datedToday || stamp.contains("/") || stamp.contains("-"))
        }
        return Array(PassPlanSchedule.extractUpcomingPasses(from: candidates, referenceDate: now, calendar: calendar)
            .lazy.filter { $0.start < end && ($0.end ?? $0.start) >= $0.start }.prefix(2))
    }

    public static func latestSnapshot(_ history: [PassPlanBatchSnapshot], window: DutyWorkbench.Window,
                                      now: Date) -> PassPlanBatchSnapshot? {
        history.lazy.filter { $0.createdAt <= now && window.contains($0.createdAt) }
            .max { $0.createdAt < $1.createdAt }
    }
}

public enum WeeklyWorkFocus: String, CaseIterable, Identifiable, Sendable {
    case pending = "未完成"
    case overdue = "已逾期"
    case review = "待核对"

    public var id: String { rawValue }

    public func matches(_ work: WeeklyWork, todayISO: String) -> Bool {
        switch self {
        case .pending: return WeeklyPlannerAnalytics.isPending(work)
        case .overdue: return WeeklyPlannerAnalytics.isOverdue(work, todayISO: todayISO)
        case .review:
            guard work.status != .stopped else { return false }
            if work.status == .completed {
                guard let completed = work.completedDate, !completed.isEmpty else { return true }
                return completed > todayISO || work.progress != 100
            }
            return work.progress == 100 || (work.plannedDate ?? "").isEmpty || !(work.completedDate ?? "").isEmpty
        }
    }
}

extension PassPlan {
    /// Only detect aliases with identical precedence. A longer, more specific
    /// prefix or an exact station overriding a prefix is intentionally legal.
    public static func conflictingStationAlias(for draft: OperatorRule, replacing index: Int?,
                                                in rules: [OperatorRule]) -> (alias: String, owner: String, exact: Bool)? {
        func prefix(_ value: String) -> String { value.filter { !$0.isWhitespace } }
        for (position, other) in rules.enumerated() where position != index && draft.name != other.name {
            let exact = Set((other.exactStations ?? []).map(normalizedStationAlias))
            for name in draft.exactStations ?? [] where exact.contains(normalizedStationAlias(name)) {
                return (name, other.name, true)
            }
            let existing = Set(other.prefixes.map(prefix))
            for name in draft.prefixes where existing.contains(prefix(name)) {
                return (name, other.name, false)
            }
        }
        return nil
    }
}

extension DutyAgenda {
    enum Focus: Equatable {
        case pass(UpcomingPass)
        case handover(DutyWorkbench.Window)
        case upcoming(DutyWorkbench.Window)
        case work(DayKey)
        case verify
        case schedule
    }

    /// An ongoing pass takes precedence over preparing a handoff. When near
    /// the end of the shift, don't let tomorrow's batch displace the handoff.
    static func focus(now: Date, active: DutyWorkbench.Window?, passes: [UpcomingPass],
                      next: DutyWorkbench.Window?, work: DayKey?, stale: Bool) -> Focus {
        if let current = active, current.contains(now) {
            let events = passes.filter {
                $0.start < current.end && ($0.end ?? $0.start) >= now && ($0.end ?? $0.start) >= $0.start
            }.sorted { $0.start < $1.start }
            if let first = events.first, first.start.timeIntervalSince(now) <= 900 {
                return .pass(first)
            }
            if current.end.timeIntervalSince(now) <= 3600 { return .handover(current) }
            if let first = events.first { return .pass(first) }
            return stale ? .verify : .schedule
        }
        if stale { return .verify }
        if let next, next.start > now, work.map({ next.day <= $0 }) ?? true { return .upcoming(next) }
        if let work { return .work(work) }
        return .schedule
    }

    static func countdown(to date: Date, now: Date) -> String {
        guard date > now else { return "已到时间" }
        let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
        let hours = minutes / 60
        if hours >= 24 { return "\(hours / 24) 天 \(hours % 24) 小时" }
        if hours > 0 { return "\(hours) 小时 \(minutes % 60) 分" }
        return "\(minutes) 分钟"
    }

    /// Only flag contradictory assignments. Multiple legitimate work posts
    /// remain visible without being labeled as errors.
    static func conflicts(rows: [(post: String, names: [String])], matcher: ShiftMatcher) -> Set<String> {
        var working = Set<String>()
        var resting = Set<String>()
        for row in rows {
            let parts = DayRules.parts(row.post, matcher: matcher)
            if !parts.isEmpty, parts.allSatisfy({ $0 == .rest || $0 == .leave || $0 == .compLeave }) {
                resting.formUnion(row.names)
            } else if DutyBurdenAnalysis.isDocumentedWork(row.post, matcher: matcher) {
                working.formUnion(row.names)
            }
        }
        return working.intersection(resting)
    }
}

extension DutyPeriodTotals {
    static func total(_ values: [Self]) -> Self? {
        let reported = values.filter { $0.covered > 0 }
        guard !reported.isEmpty else { return nil }
        return reported.reduce(into: Self(id: 0, work: 0, telemetry: 0, covered: 0)) {
            $0.work += $1.work
            $0.telemetry += $1.telemetry
            $0.covered += $1.covered
        }
    }
}
