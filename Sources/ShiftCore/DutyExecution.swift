import Foundation

/// Execution is a local human report. It never changes the source plan, operator
/// receipts, checklist or roster. A time window alone cannot prove completion.
public enum DutyExecution {
    public enum Outcome: String, Codable, Sendable { case confirmed, issue }

    public struct Report: Codable, Equatable, Sendable {
        public let outcome: Outcome
        public let note: String
        public let recordedAt: Date

        public init?(outcome: Outcome, note: String, recordedAt: Date) {
            let value = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.count <= 300, outcome != .issue || !value.isEmpty else { return nil }
            self.outcome = outcome
            self.note = value
            self.recordedAt = recordedAt
        }
    }

    public enum Phase: String, Sendable {
        case scheduled = "待执行", active = "计划时段内", elapsed = "待补记", review = "待核对"
        case confirmed = "已确认", issue = "异常"
    }

    public struct Item: Identifiable, Sendable {
        public var id: Int { pass.id }
        public let pass: DutyPlanner.Pass
        public let key: String
        public let report: Report?
        public let duplicate: Bool

        public var needsReview: Bool {
            duplicate || pass.end == nil || DutyPlanner.resource(pass.row.station).isEmpty ||
            (DutyPlanner.resource(pass.row.satellite).isEmpty && DutyPlanner.resource(pass.row.satelliteID).isEmpty) ||
            !(pass.row.recognitionIssues ?? []).isEmpty
        }
        public func canConfirm(at now: Date) -> Bool { !needsReview && now >= pass.start }
        public func phase(at now: Date) -> Phase {
            if report?.outcome == .issue { return .issue }
            if needsReview { return .review }
            if report?.outcome == .confirmed { return .confirmed }
            if now < pass.start { return .scheduled }
            return (pass.end ?? pass.start) <= now ? .elapsed : .active
        }
    }

    /// Row order, photo rectangles and delivery status are not identity. Absolute
    /// instants prevent a bare clock in a different day's import matching yesterday.
    private static func key(for pass: DutyPlanner.Pass) -> String {
        let row = pass.row
        let fields = [String(pass.start.timeIntervalSince1970), String((pass.end ?? .distantPast).timeIntervalSince1970),
                      row.orbit, row.satelliteID, row.satellite, row.station, row.info, row.status,
                      row.emergencyBadge == true ? "1" : "0"]
        return fields.map { "\($0.utf8.count):\($0)" }.joined()
    }

    public static func items(_ passes: DutyPlanner.Passes, reports: [String: Report], now: Date) -> [Item] {
        let keys = passes.events.map(key)
        let counts = Dictionary(grouping: keys, by: { $0 }).mapValues(\.count)
        return zip(passes.events, keys).map { event, key in
            let duplicate = counts[key, default: 0] > 1
            let record = reports[key].flatMap { report -> Report? in
                guard !duplicate, report.recordedAt <= now else { return nil }
                if report.outcome == .confirmed && report.recordedAt < event.start { return nil }
                return report
            }
            return Item(pass: event, key: key, report: record, duplicate: duplicate)
        }
    }

    public static func eligible(importedAt: Date?, now: Date) -> Bool {
        guard let date = importedAt else { return false }
        return date <= now && now.timeIntervalSince(date) < 86_400
    }

    /// Supply fully dated rows to the existing notification / live activity parser.
    /// Without this, a clock-only time could be silently moved forward at midnight.
    public static func reminderRows(_ passes: DutyPlanner.Passes, now: Date, calendar: Calendar) -> [PassPlanRow] {
        guard eligible(importedAt: passes.batchDate, now: now), let origin = passes.batchDate else { return [] }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = calendar
        stamp.timeZone = calendar.timeZone
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return items(passes, reports: [:], now: now).compactMap { item in
            let event = item.pass
            guard !item.needsReview, let end = event.end, end > now,
                  event.start < origin.addingTimeInterval(86_400) else { return nil }
            var row = event.row
            row.satellite = event.satellite
            row.start = stamp.string(from: event.start)
            row.end = stamp.string(from: end)
            return row
        }
    }

    public static func handover(_ items: [Item], from: Date, until: Date, now: Date, calendar: Calendar) -> String? {
        guard from <= now, now < until else { return nil }
        let shift = items.filter { $0.pass.intersects(from, until) }
        guard !shift.isEmpty else { return nil }
        let open = shift.filter { $0.phase(at: now) != .confirmed }
        guard !open.isEmpty else { return "本班已载入的 \(shift.count) 圈数传已由本人确认。" }
        let issues = open.filter { $0.phase(at: now) == .issue }
        let other = open.filter { $0.phase(at: now) != .issue }
        var lines = ["本班数传待跟进 \(open.count) 圈，含异常 \(issues.count) 圈"]
        for item in (issues + other).prefix(8) {
            let date = DayKey(date: item.pass.start, calendar: calendar)
            let time = ClockTime(hour: calendar.component(.hour, from: item.pass.start), minute: calendar.component(.minute, from: item.pass.start))
            let conflict = item.pass.overlaps.isEmpty ? "" : " · " + item.pass.overlaps.sorted().joined(separator: "、") + "重叠"
            lines.append("\(date.month)/\(date.day) \(time.text)  \(item.pass.title) · \(item.phase(at: now).rawValue)" + conflict)
        }
        if open.count > 8 { lines.append("另有 \(open.count - 8) 圈，请查数传执行。") }
        return lines.joined(separator: "\n")
    }
}
