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
