import CryptoKit
import Foundation

/// Takes only the local roster, checklist and the current (or latest recent) batch.
/// No model, remote request, chat record, incident or locked work-log access.
@MainActor
enum DutyPlannerSource {
    struct Batch: Sendable {
        let rows: [PassPlanRow]
        let date: Date?
        let history: Bool

        func parsed(at now: Date, calendar: Calendar) -> DutyPlanner.Passes {
            DutyPlanner.passes(rows: rows, batchDate: date, now: now, calendar: calendar)
        }
    }

    static func batch(store: AppStore, now: Date) -> Batch {
        let empty = Batch(rows: [], date: nil, history: false)
        guard !AppAccountManager.shared.isExternalRestricted else { return empty }
        let current = store.passPlan
        if !current.rows.isEmpty {
            let date = current.changesRecordedAt ?? store.passPlanHistory.first { $0.rows == current.rows }?.createdAt
            return Batch(rows: current.rows, date: date, history: false)
        }
        // Do not resurrect a previous day's plan as a current schedule.
        guard let recent = store.passPlanHistory.filter({ $0.createdAt <= now }).max(by: { $0.createdAt < $1.createdAt }),
              now.timeIntervalSince(recent.createdAt) < 86_400 else { return empty }
        return Batch(rows: recent.rows, date: recent.createdAt, history: true)
    }

    static func shift(store: AppStore, day: DayKey) -> DutyPlanner.Shift? {
        guard !AppAccountManager.shared.isExternalRestricted else { return nil }
        let current = DutyWorkbench.rosterDay(asOf: Date(), handover: store.settings.dutyStart, calendar: .app)
        let tasks: TaskDayRecord?
        if store.role == .manager { tasks = nil }
        else if let current, day < current { tasks = store.records.taskHistory[day.description] }
        else { tasks = store.liveTaskRecord(on: day) }
        return DutyPlanner.shift(day: day, rows: store.dayRoster(day), published: store.publishedDays.contains(day),
                                 personal: store.mySchedule[day].map(store.matcher.displayName),
                                 done: tasks?.done.count ?? 0, todo: tasks?.todo ?? [],
                                 matcher: store.matcher, handover: store.settings.dutyStart, calendar: .app)
    }

    static func shifts(store: AppStore, now: Date) -> [DutyPlanner.Shift] {
        guard let start = DutyWorkbench.rosterDay(asOf: now, handover: store.settings.dutyStart, calendar: .app) else { return [] }
        return (0...7).compactMap { shift(store: store, day: start.adding(days: $0, calendar: .app)) }
    }

    static func candidates(store: AppStore, day: DayKey, today: DayKey) -> [SwapCandidate] {
        guard !AppAccountManager.shared.isExternalRestricted, store.role != .manager,
              let raw = store.mySchedule[day], store.publishedDays.contains(day) else { return [] }
        return SwapFinder.candidates(day: day, myPost: raw, mine: store.mySchedule, roster: store.roster,
                                     records: store.settings.swapRecords, matcher: store.matcher, isMe: store.isMe,
                                     calendar: .app, today: today, publishedDays: store.publishedDays,
                                     profiles: Array(store.settings.profiles.values), sitePeople: store.settings.sitePeople)
    }

    static func answer(_ text: String, store: AppStore, now: Date, passes: DutyPlanner.Passes) -> String {
        guard !AppAccountManager.shared.isExternalRestricted else { return "当前账号无值班数据访问权限。" }
        let (day, _) = WuMindDutyQueryEngine.resolveBusinessDate(in: text, now: now, calendar: .app)
        if let result = DutyPlanner.localAnswer(text, now: now, date: day, passes: passes,
                                               calendar: .app, handover: store.settings.dutyStart,
                                               personal: store.role != .manager, shift: { shift(store: store, day: $0) }) {
            return result
        }
        // Use the existing pure parser for dated roster / leave / swaps; deliberately
        // bypass the chat coordinator, its history and all provider fallbacks.
        let hasLeave = !store.settings.leaveSources.isEmpty
        let authority: WuMindDutyQueryEngine.DataSourceStatus = hasLeave
            ? .available(sourceName: "排班表休假与出差列", syncedAt: store.settings.lastSync)
            : .unavailable(reason: "未接入休假与出差审批记录")
        let snapshot = WuMindDutyQueryEngine.DutyDataSnapshot(
            permission: .authorized(roleTitle: store.role.title), businessTimezoneID: Calendar.app.timeZone.identifier,
            handoverTime: store.settings.dutyStart, matcher: store.matcher,
            rosterSource: store.roster.isEmpty ? .unavailable(reason: "没有已同步的班表")
                : .available(sourceName: "本机班表", syncedAt: store.settings.lastSync),
            leaveAuthoritySource: authority, tripAuthoritySource: authority, roster: store.roster,
            mySchedule: store.mySchedule, publishedDays: store.publishedDays, teamChanges: store.settings.teamChanges,
            swapRecords: store.role == .manager ? [] : store.settings.swapRecords,
            myName: store.myRosterName, rosterIncludesLeaveColumns: hasLeave)
        let result = WuMindDutyQueryEngine.execute(prompt: text, snapshot: snapshot, now: now, activeModelLabel: "本机查询")
        let sections = result?.sections.filter { section in
            switch section.topic {
            case .onDuty, .restingGroups, .leave, .trip, .actualAttendance, .personSchedule: return true
            case .mySchedule, .swaps: return store.role != .manager
            default: return false
            }
        } ?? []
        if sections.isEmpty { return "暂时无法从本机数据回答。可以问某天的值班人员、待办、数传或岗位缺口。" }
        return sections.map { section in
            (["\(section.dateLabel)  \(section.title)", section.headline] + section.details + ["来源  \(section.sourceLabel)"])
                .joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

/// A protected, per-person editing copy. Never changes the official handoff or checklist.
@MainActor
enum DutyPlannerDrafts {
    struct Entry: Codable, Equatable {
        let text: String
        let updatedAt: Date
    }

    static func scope(_ store: AppStore) -> String? {
        guard !AppStore.isDemo, store.role != .manager, !AppAccountManager.shared.isExternalRestricted,
              let name = store.myRosterName, !name.isEmpty else { return nil }
        let values = [store.settings.sourceURL, store.settings.sourceUsername, name]
        let bytes = Data(values.map { "\($0.utf8.count):\($0)" }.joined().utf8)
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    private static func url(day: DayKey, scope: String) throws -> URL {
        let fm = FileManager.default
        var folder = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("DutyPlannerDrafts", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)
        return folder.appendingPathComponent("\(scope)-\(day).json")
    }

    static func read(day: DayKey, scope: String) throws -> Entry? {
        let file = try url(day: day, scope: scope)
        do { return try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    static func save(_ text: String, day: DayKey, scope: String, previous: Entry?) throws -> Entry {
        guard try read(day: day, scope: scope) == previous else { throw CocoaError(.fileWriteUnknown) }
        let entry = Entry(text: text, updatedAt: Date())
        try JSONEncoder().encode(entry).write(to: url(day: day, scope: scope), options: [.atomic, .completeFileProtection])
        return entry
    }
}
