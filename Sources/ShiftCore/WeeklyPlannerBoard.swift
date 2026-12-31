import Foundation

/// A local projection of an authorized department snapshot. No demo data, remote
/// form answers, predicted work or device calendar events enter this projection.
struct WeeklyPlannerBoard: Equatable {
    enum Period: String, CaseIterable { case week = "周", month = "月" }
    enum Layout: String, CaseIterable {
        case progress = "进度", status = "看板", schedule = "日程", owner = "负责人"
    }
    enum Focus: String, CaseIterable {
        case all = "全部任务", due = "到期或延期", priority = "高优先级", pending = "待推进"
    }
    struct Item: Identifiable, Equatable {
        var id: Int { work.id }
        let work: WeeklyWork
        let owner: String
        var pending: Bool { WeeklyPlannerAnalytics.isPending(work) }
        let due: Bool
        let milestone: String?
    }
    struct Lane: Identifiable {
        let id: String
        let title: String
        let items: [Item]
    }

    let period: Period
    let week: String
    let month: String
    let items: [Item]
    let meetings: [WeeklyMeeting]
    let filtered: Bool
    var title: String { period == .week ? week : month }
    var complete: Int { items.filter { $0.work.status == .completed }.count }
    var due: Int { items.filter(\.due).count }
    var pending: [Item] { items.filter(\.pending) }

    private static func day(_ raw: String?) -> String? {
        guard let raw, raw.utf8.count == 10 else { return nil }
        // Validate calendar dates without a locale-dependent DateFormatter.
        return DayKey(string: raw)?.description
    }

    init(snapshot: WeeklyPlannerSnapshot, anchor: Date, period: Period,
         focus: Focus = .all, query: String = "", today: String = WeeklyWeek.todayISO()) {
        let week = WeeklyWeek.weekKey(of: anchor)
        let month = String(WeeklyWeek.todayISO(anchor).prefix(7))
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.period = period
        self.week = week
        self.month = month
        self.filtered = focus != .all || !text.isEmpty
        var mondays = [String: String]()
        func matches(_ key: String, _ date: String?) -> Bool {
            if period == .week { return key == week }
            if let date { return date.hasPrefix(month) }
            if let cached = mondays[key] { return cached.hasPrefix(month) }
            guard let start = WeeklyWeek.range(of: key)?.start,
                  WeeklyWeek.weekKey(ofISO: start) == key else { return false }
            mondays[key] = start
            return start.hasPrefix(month)
        }
        var names = [String: String]()
        for profile in snapshot.profiles where !profile.deleted {
            names[profile.userID] = profile.displayName
        }
        var rows = [Item]()
        for work in snapshot.works {
            if period == .week && work.weekKey != week { continue }
            let planned = Self.day(work.plannedDate)
            let completed = work.status == .completed ? Self.day(work.completedDate) : nil
            let milestone = completed ?? planned
            guard matches(work.weekKey, milestone) else { continue }
            let owner = [work.ownerName, names[work.ownerID]].compactMap { $0 }.first { !$0.isEmpty } ?? "未署名"
            guard text.isEmpty || [owner, work.title, work.description, work.meetingNote]
                .compactMap({ $0 }).contains(where: { $0.localizedCaseInsensitiveContains(text) }) else { continue }
            let due = (planned != nil || work.status == .delayed) &&
                WeeklyPlannerAnalytics.isOverdue(work, todayISO: today)
            switch focus {
            case .all: break
            case .due: guard due else { continue }
            case .pending: guard WeeklyPlannerAnalytics.isPending(work) else { continue }
            case .priority: guard work.priority == .high else { continue }
            }
            rows.append(Item(work: work, owner: owner, due: due, milestone: milestone))
        }
        self.items = rows.sorted { a, b in
            if a.due != b.due { return a.due }
            if a.pending != b.pending { return a.pending }
            if a.milestone != b.milestone { return (a.milestone ?? "~") < (b.milestone ?? "~") }
            return a.id < b.id
        }
        // Never include unrelated meeting notes in a targeted report or reminder.
        self.meetings = filtered ? [] : snapshot.meetings.filter {
            matches($0.weekKey, Self.day($0.meetingDate))
        }.sorted { ($0.weekKey, $0.id) < ($1.weekKey, $1.id) }
    }

    func lanes(_ layout: Layout) -> [Lane] {
        switch layout {
        case .status:
            let order: [WeeklyWorkStatus] = [.delayed, .inProgress, .completed, .stopped]
            return order.compactMap { status in
                let values = items.filter { $0.work.status == status }
                return values.isEmpty ? nil : Lane(id: status.rawValue, title: status.label, items: values)
            }
        case .schedule:
            let byDate = Dictionary(grouping: items) { $0.milestone ?? "~" }
            return byDate.keys.sorted().map { key in
                Lane(id: key, title: key == "~" ? "未定日期" : key, items: byDate[key] ?? [])
            }
        case .owner:
            let byOwner = Dictionary(grouping: items) { $0.work.ownerID }
            return byOwner.keys.sorted().compactMap { key in
                guard let rows = byOwner[key], let first = rows.first else { return nil }
                return Lane(id: key, title: first.owner, items: rows)
            }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .progress:
            let groups = Dictionary(grouping: items) { $0.due ? 0 : ($0.pending ? 1 : 2) }
            return ["到期或延期", "待推进", "完成或停止"].enumerated().compactMap { index, title in
                guard let rows = groups[index] else { return nil }
                return Lane(id: String(index), title: title, items: rows)
            }
        }
    }

    /// Plain text is prepared locally. Sending always requires a separate user action.
    func draft(reminder: Bool) -> String? {
        let selected = reminder ? pending : items
        let notes = reminder ? [] : meetings.compactMap { meeting -> String? in
            guard let note = meeting.notes?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !note.isEmpty else { return nil }
            return "\(Self.day(meeting.meetingDate) ?? meeting.weekKey) · \(note)"
        }
        guard !selected.isEmpty || !notes.isEmpty else { return nil }
        let subtitle = reminder ? "进度提醒" : period.rawValue + "报"
        var lines = ["\(title) · \(subtitle)" + (filtered ? "（筛选结果）" : "")]
        if reminder {
            lines.append("请核对以下 \(selected.count) 项工作，更新进度和需要协调的事项。")
        } else if !selected.isEmpty {
            lines.append("工作 \(items.count) 项 · 已完成 \(complete) · 待推进 \(pending.count) · 其中到期或延期 \(due)")
        }
        for lane in lanes(.status) where !reminder || lane.items.first?.pending == true {
            lines.append("\n\(lane.title) · \(lane.items.count)")
            for item in lane.items {
                let milestone = item.milestone.map { day in
                    ((item.work.status == .completed && day == item.work.completedDate) ? " · 完成 " : " · 计划 ") + day
                } ?? ""
                lines.append("• \(item.owner) · \(item.work.title) · \(item.work.progress)%\(milestone)")
                if !reminder, let text = item.work.description, !text.isEmpty { lines.append("  \(text)") }
                if !reminder, let note = item.work.meetingNote, !note.isEmpty { lines.append("  例会意见：\(note)") }
            }
        }
        if !notes.isEmpty { lines += ["\n例会纪要"] + notes }
        return lines.joined(separator: "\n")
    }
}

/// Ephemeral, scoped to the open meeting tab. Switching weeks or refreshing
/// unrelated meetings must not replace text the user is still editing.
struct WeeklyMeetingBuffer {
    private struct Edit {
        let base: WeeklyMeeting?
        let value: WeeklyMeeting
    }
    private var edits = [String: Edit]()
    private var week: String?
    private var baseline: WeeklyMeeting?

    private static func fields(_ meeting: WeeklyMeeting?) -> [String] {
        [meeting?.meetingDate, meeting?.location, meeting?.hostUserID, meeting?.notes].map {
            $0?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }

    mutating func select(_ key: String, latest: WeeklyMeeting?, editing: WeeklyMeeting) -> WeeklyMeeting? {
        if let previous = week {
            var draft = editing
            draft.weekKey = previous
            draft.id = baseline?.id ?? 0
            edits[previous] = Self.fields(draft) == Self.fields(baseline) ? nil : Edit(base: baseline, value: draft)
        }
        week = key
        if let saved = edits[key], Self.fields(saved.value) != Self.fields(latest) {
            baseline = saved.base
            return saved.value
        }
        acknowledge(latest)
        return latest
    }

    func conflicts(latest: WeeklyMeeting?, editing: WeeklyMeeting) -> Bool {
        week == editing.weekKey && Self.fields(latest) != Self.fields(baseline) &&
            Self.fields(latest) != Self.fields(editing)
    }

    mutating func acknowledge(_ latest: WeeklyMeeting?) {
        baseline = latest
        if let week { edits[week] = nil }
    }
}
