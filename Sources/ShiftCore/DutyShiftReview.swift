import Foundation

/// Local, read-only replay. A snapshot witnesses a saved version at createdAt.
/// Its original import date is only the anchor for clock-only plan rows.
/// Neither plan times nor a missing ledger entry prove an execution outcome.
struct DutyShiftReview: Sendable {
    struct Version: Identifiable, Sendable {
        let id: UUID
        let saved: Date
        let imported: Date
        let items: [DutyExecution.Item]
        let missingStart: Int
        let rowCount: Int

        func visibleItems(at date: Date) -> [DutyExecution.Item] {
            guard saved <= date else { return [] }
            return items.map { item in
                guard let recorded = item.report?.recordedAt, recorded > date else { return item }
                return .init(pass: item.pass, key: item.key, report: nil, duplicate: item.duplicate)
            }
        }
    }

    enum Kind: Int, Sendable { case version, assignment, confirmed, issue, draft }

    struct Event: Identifiable, Sendable {
        let id: Int
        let date: Date
        let kind: Kind
        let title: String
        let detail: String
        let versionID: UUID?
    }

    enum Filter: String, CaseIterable, Sendable {
        case all = "全部", confirmed = "已确认", issues = "异常", other = "待核对或未记"
        func includes(_ item: DutyExecution.Item, at date: Date) -> Bool {
            switch self {
            case .all: return true
            case .confirmed: return item.phase(at: date) == .confirmed
            case .issues: return item.phase(at: date) == .issue
            case .other: return item.phase(at: date) != .issue && item.phase(at: date) != .confirmed
            }
        }
    }

    let window: DutyWorkbench.Window
    /// The interval ends at the next handover. Do not admit an event on its boundary.
    let through: Date
    let versions: [Version]
    let events: [Event]
    let marks: [Date]
    let skippedVersions: Int
    let ledgerAvailable: Bool

    init?(window: DutyWorkbench.Window, now: Date, owner: String,
          history: [PassPlanBatchSnapshot], reports: [String: DutyExecution.Report]?,
          personalChanges: [RosterEdit], draftDate: Date?, calendar: Calendar) {
        guard !owner.isEmpty, window.start < window.end, now >= window.start else { return nil }
        self.window = window
        let last = min(now, Date(timeIntervalSinceReferenceDate: window.end.timeIntervalSinceReferenceDate.nextDown))
        through = last
        ledgerAvailable = reports != nil
        var list: [Version] = []
        var changes: [Event] = []
        var skipped = 0
        var seen = Set<UUID>()
        var recordedKeys = Set<String>()
        var eventVersions: [String: UUID] = [:]
        func add(_ date: Date, _ kind: Kind, _ title: String, _ detail: String, version: UUID? = nil) {
            guard window.contains(date), date <= last else { return }
            changes.append(Event(id: changes.count, date: date, kind: kind, title: title, detail: detail, versionID: version))
        }

        // History is newest first. Use that order as a stable tie-breaker.
        let owned = history.enumerated().filter {
            $0.element.executionOwner == owner && $0.element.createdAt <= last
        }.sorted { a, b in
            a.element.createdAt == b.element.createdAt ? a.offset < b.offset : a.element.createdAt > b.element.createdAt
        }
        for (_, snapshot) in owned {
            guard seen.insert(snapshot.id).inserted else { continue }
            if Task.isCancelled { return nil }
            let saved = snapshot.createdAt
            guard let imported = snapshot.importedAt, imported <= saved else {
                if window.contains(saved) { skipped += 1 }
                continue
            }
            let passes = DutyPlanner.passes(rows: snapshot.rows, batchDate: imported, now: last, calendar: calendar)
            let items = DutyExecution.items(passes, reports: reports ?? [:], now: last)
                .filter { $0.pass.intersects(window.start, window.end) }
            // Keep revisions that removed the final overlapping row. Otherwise the
            // previous version could silently appear as the latest one.
            guard window.contains(saved) || !items.isEmpty || window.start.timeIntervalSince(imported) < 86_400 else { continue }
            list.append(Version(id: snapshot.id, saved: saved, imported: imported, items: items,
                                missingStart: passes.missingStart, rowCount: snapshot.rows.count))
            add(saved, .version, "归档数传计划", "原表 \(snapshot.rows.count) 行 · 与本班相交 \(items.count) 行", version: snapshot.id)
            for item in items {
                if let report = item.report, saved <= report.recordedAt, eventVersions[item.key] == nil {
                    eventVersions[item.key] = snapshot.id
                }
            }
        }
        for version in list {
            for item in version.items {
                guard let report = item.report, recordedKeys.insert(item.key).inserted else { continue }
                let confirmed = report.outcome == .confirmed
                let orbit = item.pass.row.orbit
                add(report.recordedAt, confirmed ? .confirmed : .issue, confirmed ? "本人确认执行" : "本人登记异常",
                    item.pass.title + (orbit.isEmpty ? "" : " · 第\(orbit)圈"), version: eventVersions[item.key])
            }
        }
        for edit in personalChanges {
            add(edit.at, .assignment, "本人排班变动 · \(edit.day)", "\(edit.old ?? "空白") → \(edit.new ?? "空白")")
        }
        if let draftDate { add(draftDate, .draft, "保存交接稿", "本人本机草稿 · 仅保留最近一次保存") }
        versions = list
        skippedVersions = skipped
        events = changes.sorted { a, b in a.date == b.date ? a.id < b.id : a.date < b.date }
        var points = Set(changes.map(\.date))
        points.insert(window.start)
        points.insert(last)
        marks = points.sorted()
    }

    func version(at date: Date) -> Version? {
        guard date >= window.start else { return nil }
        return versions.first { $0.saved <= min(date, through) }
    }
}
