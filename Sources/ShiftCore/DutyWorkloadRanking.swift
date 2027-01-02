import Foundation

/// Sort only the rows already included in the report. Use its existing counts,
/// especially for working days without a post versus unassigned days.
public enum DutyWorkloadMetric: String, CaseIterable, Identifiable, Sendable {
    case work = "工作量"
    case present = "上班天数"
    case duty = "遥测"
    case holidayDuty = "节假日遥测"
    case holidayWork = "节假日上班"
    case regular = "日常"
    case blank = "没排岗位"
    case dutyRest = "值班调休"
    case trip = "出差"
    case off = "休息"
    case holiday = "节假日放假"
    case attendance = "上班未计工作量"
    case unassigned = "未排班"
    case rest = "待休"
    case name = "姓名"

    public var id: String { rawValue }

    public func value(_ p: PersonWorkload, rest: [String: Int]) -> Int? {
        switch self {
        case .work: return p.workDays
        case .present: return p.presentDays
        case .duty: return p.dutyDays
        case .holidayDuty: return p.holidayDutyDays
        case .holidayWork: return p.holidayWorkedDays
        case .regular: return p.regularDays
        case .blank: return p.blankWorkDays
        case .dutyRest: return p.dutyRestDays
        case .trip: return p.tripDays
        case .off: return p.offDays
        case .holiday: return p.holidayDays
        case .attendance: return p.attendanceDays
        case .unassigned: return p.unassignedDays
        case .rest: return rest[p.name]
        case .name: return nil
        }
    }

    public func ranked(_ people: [PersonWorkload], rest: [String: Int], ascending: Bool) -> [PersonWorkload] {
        Self.sort(people, ascending: ascending, reverseNames: self == .name && !ascending) {
            value($0, rest: rest)
        }
    }

    public static func rankedByPost(_ post: String, people: [PersonWorkload], ascending: Bool) -> [PersonWorkload] {
        sort(people, ascending: ascending, reverseNames: false) { $0.posts[post, default: 0] }
    }

    private static func sort(_ people: [PersonWorkload], ascending: Bool, reverseNames: Bool,
                             count: (PersonWorkload) -> Int?) -> [PersonWorkload] {
        let locale = Locale(identifier: "zh_CN")
        return people.sorted { lhs, rhs in
            switch (count(lhs), count(rhs)) {
            case let (left?, right?) where left != right:
                return ascending ? left < right : left > right
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                let order = lhs.name.compare(rhs.name, locale: locale)
                return reverseNames ? order == .orderedDescending : order == .orderedAscending
            }
        }
    }
}

extension DutyWorkloadMetric {
    /// Keep the complete period when deciding which dates contributed to a
    /// count. Filtering before classification changes the dispatch heuristic,
    /// holidays and the rest day following an overnight duty.
    func includes(_ kind: WorkloadCounter.Kind?, holiday: Bool, raw: String?,
                  matcher: ShiftMatcher, post: String? = nil) -> Bool {
        guard let kind else { return false }
        if let post {
            return WorkloadCounter.effective(raw, matcher: matcher)?.split(separator: "+")
                .contains { matcher.displayName(String($0)) == post } == true
        }
        switch self {
        case .work: return kind.isWorkload
        case .present: return kind.isWorkload || kind == .attendance
        case .duty: return kind == .duty
        case .holidayDuty: return kind == .duty && holiday
        case .holidayWork: return holiday && [.duty, .regular, .attendance].contains(kind)
        case .regular: return kind == .regular
        case .blank: return kind == .regular && WorkloadCounter.effective(raw, matcher: matcher) == nil
        case .dutyRest: return kind == .dutyRest
        case .trip: return kind == .trip
        case .off: return kind == .off
        case .holiday: return kind == .holiday
        case .attendance: return kind == .attendance
        case .unassigned: return kind == .unassigned
        case .rest, .name: return true
        }
    }
}
