import Foundation

/// One calendar interval per starting day. An interval ending at midnight is
/// still discoverable from the handover date without booking another shift.
enum DutyShiftContinuity {
    static func touching(_ day: DayKey, schedule: [DayKey: String], matcher: ShiftMatcher,
                         handover: ClockTime, calendar: Calendar) -> [DutyWorkbench.Window] {
        [day.adding(days: -1, calendar: calendar), day].compactMap {
            DutyWorkbench.window(on: $0, schedule: schedule, matcher: matcher,
                                 handover: handover, calendar: calendar)
        }
    }

    /// Losing a contiguous set of known assignments can also happen on short
    /// or historic imports, outside the normal upcoming-shift percentage guard.
    static func needsDeletionReview(_ changes: [ScheduleChange], calendar: Calendar) -> Bool {
        let erased = Set(changes.compactMap { $0.old != nil && $0.new == nil ? $0.day : nil })
        return erased.contains { erased.contains($0.adding(days: 1, calendar: calendar)) }
    }
}

/// Compares the scheduler's actual capped plan with system registrations.
/// Only recognized personal shift requests can enter an automatic repair.
/// Content stays in memory and is never exposed in the report.
struct DutyShiftAudit: Equatable, Sendable {
    struct Registered: Equatable, Sendable {
        var id: String
        var fire: Date?
        var title: String
        var body: String
        var route: String
    }

    enum Status: String, Sendable {
        case registered = "已登记"
        case missing = "漏登"
        case duplicate = "重复"
        case stale = "过期"
        case outdated = "内容有变"
        case rescheduled = "时间有变"
        case redundant = "不在计划内"
    }

    struct Row: Identifiable, Equatable, Sendable {
        var id: String
        let day: DayKey
        let kind: String
        let expected: Date?
        let actual: Date?
        let status: Status
    }

    let rows: [Row]
    let writeIDs: Set<String>
    let removeIDs: Set<String>

    private enum Kind: String, CaseIterable {
        case morning = "早间"
        case evening = "前晚"
        case week = "周预告"
        case lead = "接班前"

        var prefix: String {
            switch self {
            case .morning: return "shift-morning-"
            case .evening: return "shift-evening-"
            case .week: return "shift-week-"
            case .lead: return "shift-lead-"
            }
        }
    }

    private struct Key {
        let kind: Kind
        let date: DayKey
        var canonical: String { kind.prefix + date.description }

        init?(_ id: String) {
            guard let kind = Kind.allCases.first(where: { id.hasPrefix($0.prefix) }),
                  let date = DayKey(string: String(id.dropFirst(kind.prefix.count))) else { return nil }
            self.kind = kind
            self.date = date
        }

        func about(_ calendar: Calendar) -> DayKey {
            kind == .evening ? date.adding(days: 1, calendar: calendar) : date
        }
    }

    static func about(_ n: PlannedNotification, calendar: Calendar) -> DayKey {
        Key(n.id)?.about(calendar) ?? n.day
    }

    init(plan: [PlannedNotification], registered: [Registered], now: Date, calendar: Calendar) {
        let today = DayKey(date: now, calendar: calendar)
        let endDay = today.adding(days: 7, calendar: calendar)
        let end = endDay.date(calendar: calendar)
        let all = Set(plan.map(\.id))
        var writes = Set<String>(), removals = Set<String>(), covered = Set<String>()
        var result: [Row] = []
        let requests = Dictionary(grouping: registered, by: \.id)
        for item in plan {
            let fire = item.day.date(calendar: calendar, hour: item.time.hour, minute: item.time.minute)
            guard fire > now, fire < end, let key = Key(item.id),
                  key.canonical == item.id, covered.insert(item.id).inserted else { continue }
            let about = key.about(calendar)
            let req = requests[item.id]?.first
            let status: Status
            if let req {
                if (requests[item.id]?.count ?? 0) > 1 { status = .duplicate }
                else if let time = req.fire, time <= now { status = .stale }
                else if req.fire.map({ abs($0.timeIntervalSince(fire)) < 1 }) != true { status = .rescheduled }
                else if req.title != item.title || req.body != item.body || req.route != "day:\(about)" { status = .outdated }
                else { status = .registered }
            } else { status = .missing }
            if status != .registered { writes.insert(item.id) }
            result.append(Row(id: item.id, day: about, kind: key.kind.rawValue, expected: fire,
                              actual: req?.fire, status: status))
        }
        for request in registered {
            guard !all.contains(request.id), let key = Key(request.id),
                  request.fire.map({ $0 < end }) ?? (key.date < endDay),
                  removals.insert(request.id).inserted else { continue }
            let status: Status
            if covered.contains(key.canonical) { status = .duplicate }
            else if request.fire.map({ $0 <= now }) ?? (key.date < today) { status = .stale }
            else { status = .redundant }
            result.append(Row(id: request.id, day: key.about(calendar), kind: key.kind.rawValue,
                              expected: nil, actual: request.fire, status: status))
        }
        rows = result.sorted {
            if $0.day != $1.day { return $0.day < $1.day }
            let a = $0.expected ?? $0.actual ?? .distantPast
            let b = $1.expected ?? $1.actual ?? .distantPast
            return a == b ? $0.id < $1.id : a < b
        }
        writeIDs = writes
        removeIDs = removals
    }
}
