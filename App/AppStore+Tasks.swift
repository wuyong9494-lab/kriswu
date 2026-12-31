import Foundation

/// 组别任务清单：内容稳定键勾选、支持本班自建事项、存档（工作留痕里看）、通知上「清单全部做完」
@MainActor
extension AppStore {
    // MARK: - 组别任务清单

    static let personalTaskGroup = DutyDeviceTransfer.group

    struct DutyTaskEntry: Identifiable, Hashable {
        var group: String
        var key: String
        var legacyKey: String?
        var text: String
        var isPersonal: Bool
        var id: String { "\(group)|\(key)" }
    }

    func taskKey(_ day: DayKey, _ group: String) -> String { "\(day.description)|\(group)" }

    func isTaskDone(_ day: DayKey, _ group: String, _ itemKey: String, legacyKey: String? = nil) -> Bool {
        let checked = settings.taskChecks[taskKey(day, group)] ?? []
        if checked.contains(itemKey) { return true }
        if let legacyKey, checked.contains(legacyKey) { return true }
        return false
    }

    func isTaskDone(_ entry: DutyTaskEntry, on day: DayKey) -> Bool {
        isTaskDone(day, entry.group, entry.key, legacyKey: entry.legacyKey)
    }

    func toggleTask(_ entry: DutyTaskEntry, on day: DayKey) {
        toggleTask(day, entry.group, entry.key, legacyKey: entry.legacyKey)
    }

    func toggleTask(_ day: DayKey, _ group: String, _ itemKey: String, legacyKey: String? = nil) {
        var s = settings
        applyTaskToggle(&s, day: day, group: group, itemKey: itemKey, legacyKey: legacyKey, forcedDone: nil)
        archiveTasks(on: day, into: &s)
        settings = s
        tasksChanged()
    }

    /// 批量合并小组件/锁屏勾选（单次保存 + 单次小组件刷新，避免连点触发多次刷新配额消耗）
    func applyPendingTaskTogglesBatch(_ pending: [PendingTaskToggles.Item],
                                      notifyWidget: Bool = true,
                                      rescheduleTaskReminder: Bool = true) {
        guard !pending.isEmpty else { return }
        var s = settings
        var touchedDays = Set<DayKey>()
        var changed = false
        var entriesByDay: [DayKey: [DutyTaskEntry]] = [:]
        for item in pending {
            guard let day = DayKey(string: item.day) else { continue }
            let entries = entriesByDay[day] ?? {
                let loaded = taskEntries(on: day, personalOverride: s.personalTasks[day.description])
                entriesByDay[day] = loaded
                return loaded
            }()
            let legacyKey = entries.first(where: { $0.group == item.group && $0.key == item.key })?.legacyKey
            let checked = s.taskChecks[taskKey(day, item.group)] ?? []
            let currentlyDone = checked.contains(item.key) || (legacyKey.map { checked.contains($0) } ?? false)
            guard currentlyDone != item.done else { continue }
            applyTaskToggle(&s, day: day, group: item.group, itemKey: item.key, legacyKey: legacyKey, forcedDone: item.done)
            touchedDays.insert(day)
            changed = true
        }
        guard changed else { return }
        for day in touchedDays { archiveTasks(on: day, into: &s) }
        settings = s
        if notifyWidget {
            tasksChanged()
        } else if !Self.isDemo {
            DutyActivityManager.update(schedule: mySchedule, matcher: matcher, enabled: settings.liveActivity && role != .manager)
            if rescheduleTaskReminder {
                scheduleTaskDeadlineReminderNow()
            }
        }
    }

    private func applyTaskToggle(_ s: inout AppSettings, day: DayKey, group: String,
                                 itemKey: String, legacyKey: String?, forcedDone: Bool?) {
        let key = taskKey(day, group)
        var done = s.taskChecks[key] ?? []
        let hasCurrent = done.contains(itemKey)
        let hasLegacy = legacyKey.map { done.contains($0) } ?? false
        let isCurrentlyDone = hasCurrent || hasLegacy
        let targetDone = forcedDone ?? !isCurrentlyDone
        // 清理旧索引键，统一迁移到内容稳定键
        if let legacyKey { done.removeAll { $0 == legacyKey } }
        done.removeAll { $0 == itemKey }
        if targetDone { done.append(itemKey) }
        s.taskChecks[key] = done.isEmpty ? nil : done
        let cutoff = DayKey.today.adding(days: -14).description
        s.taskChecks = s.taskChecks.filter { $0.key.prefix(10) >= cutoff }
    }

    /// 当天自己追加的本班待办事项
    func personalTasks(on day: DayKey) -> [String] {
        settings.personalTasks[day.description] ?? []
    }

    func addPersonalTask(_ text: String, on day: DayKey) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var s = settings
        var list = s.personalTasks[day.description] ?? []
        if !list.contains(clean) { list.append(clean) }
        s.personalTasks[day.description] = list
        let cutoff = DayKey.today.adding(days: -30).description
        s.personalTasks = s.personalTasks.filter { $0.key >= cutoff }
        archiveTasks(on: day, into: &s)
        settings = s
        tasksChanged()
    }

    func removePersonalTask(_ text: String, on day: DayKey) {
        var s = settings
        var list = s.personalTasks[day.description] ?? []
        list.removeAll { $0 == text }
        s.personalTasks[day.description] = list.isEmpty ? nil : list
        let itemKey = TaskList.stableKey(group: Self.personalTaskGroup, item: text)
        let checkKey = taskKey(day, Self.personalTaskGroup)
        if var done = s.taskChecks[checkKey] {
            done.removeAll { $0 == itemKey }
            s.taskChecks[checkKey] = done.isEmpty ? nil : done
        }
        archiveTasks(on: day, into: &s)
        settings = s
        tasksChanged()
    }

    /// 这天所有可执行事项（各组内容 1 条以上 + 当天自建事项），统一使用内容稳定键
    func taskEntries(on day: DayKey, personalOverride: [String]? = nil) -> [DutyTaskEntry] {
        var entries: [DutyTaskEntry] = []
        for n in notes(for: shift(on: day)) {
            let keyed = TaskList.keyedItems(group: n.group, from: n.note)
            for (i, item) in keyed.enumerated() {
                entries.append(DutyTaskEntry(
                    group: n.group,
                    key: item.key,
                    legacyKey: "\(i).\(item.text)",
                    text: item.text,
                    isPersonal: false
                ))
            }
        }
        let custom = personalOverride ?? personalTasks(on: day)
        var seen: [String: Int] = [:]
        for text in custom {
            let base = TaskList.stableKey(group: Self.personalTaskGroup, item: text)
            let count = seen[base, default: 0]
            seen[base] = count + 1
            entries.append(DutyTaskEntry(
                group: Self.personalTaskGroup,
                key: TaskList.stableKey(group: Self.personalTaskGroup, item: text, occurrence: count),
                legacyKey: nil,
                text: text,
                isPersonal: true
            ))
        }
        return entries
    }

    /// 这天各组清单的事项（兼容既有调用点）
    func taskItems(on day: DayKey) -> [(group: String, key: String)] {
        taskEntries(on: day).map { ($0.group, $0.key) }
    }

    /// 按现在的清单和勾选，这天做了哪些、还差哪些（这天没有清单时为 nil）
    func liveTaskRecord(on day: DayKey, checks: [String: [String]]? = nil,
                        personalOverride: [String]? = nil) -> TaskDayRecord? {
        let checks = checks ?? settings.taskChecks
        var done: [String] = [], todo: [String] = []
        for entry in taskEntries(on: day, personalOverride: personalOverride) {
            let checked = checks[taskKey(day, entry.group)] ?? []
            let isDone = checked.contains(entry.key) || (entry.legacyKey.map { checked.contains($0) } ?? false)
            if isDone { done.append(entry.text) } else { todo.append(entry.text) }
        }
        guard done.count + todo.count > 0 else { return nil }
        return TaskDayRecord(shift: shift(on: day).map(matcher.displayName), done: done, todo: todo)
    }

    /// 下一条未完成事项（供 Live Activity 锁屏一键勾选）
    func nextUndoneTaskEntry(on day: DayKey) -> DutyTaskEntry? {
        taskEntries(on: day).first { !isTaskDone(day, $0.group, $0.key, legacyKey: $0.legacyKey) }
    }

    /// 这天的清单情况：勾过的用存档（当时的清单），没勾过的按现在的清单
    func taskRecord(on day: DayKey) -> TaskDayRecord? {
        records.taskHistory[day.description] ?? liveTaskRecord(on: day)
    }

    /// 勾了清单就存一份这天的情况（存在 records.json）；一件都没勾就不存。只留一年。
    private func archiveTasks(on day: DayKey, into s: inout AppSettings) {
        let record = liveTaskRecord(on: day, checks: s.taskChecks, personalOverride: s.personalTasks[day.description] ?? [])
        var history = records.taskHistory
        history[day.description] = record.flatMap { $0.done.isEmpty ? nil : $0 }
        if history.count > 370 {
            history = TaskDayRecord.pruned(history, keepingFrom: DayKey.today.adding(days: -366))
        }
        records.taskHistory = history
    }

    /// 勾选变了：刷新小组件、锁屏倒计时，并即时更新/撤销当天 17:20 未完成任务提醒（全部勾完即不再提醒）
    private func tasksChanged() {
        guard !Self.isDemo else { return }
        updateWidget()
        DutyActivityManager.update(schedule: mySchedule, matcher: matcher, enabled: settings.liveActivity && role != .manager)
        scheduleTaskDeadlineReminderNow()
    }

    /// 通知上或卡片上点了「清单全部做完」
    func markAllTasksDone(on day: DayKey) {
        var s = settings
        for (group, items) in Dictionary(grouping: taskEntries(on: day), by: \.group) {
            s.taskChecks[taskKey(day, group)] = items.map(\.key)
        }
        archiveTasks(on: day, into: &s)
        settings = s
        NotificationService.cancelTaskFollowUpAndSnooze(for: day)
        tasksChanged()
        flushSave(wait: true)
    }
}

@MainActor
extension AppStore {
    func transferSnapshot(now: Date) throws -> DutyDeviceTransfer.Snapshot {
        guard let scope = DutyPlannerDrafts.scope(self), !persistenceBlocked, !recordsBlocked,
              !settings.workLogLock || WorkLogStore.shared.unlocked else {
            throw DutyDeviceTransfer.Problem.account
        }
        return try DutyDeviceTransfer.capture(scope: scope, tasks: settings.personalTasks, checks: settings.taskChecks, now: now)
    }

    func receiveTasks(_ snapshot: DutyDeviceTransfer.Snapshot, reviewed: [DutyDeviceTransfer.Change],
                      selected: Set<String>) throws {
        let now = Date()
        let items = try DutyDeviceTransfer.selected(selected, reviewed: reviewed, local: transferSnapshot(now: now),
                                                     remote: snapshot, now: now)
        guard !items.isEmpty else { return }
        var copy = settings
        for item in items {
            if !(copy.personalTasks[item.day.description] ?? []).contains(item.text) {
                copy.personalTasks[item.day.description, default: []].append(item.text)
            }
            let key = taskKey(item.day, Self.personalTaskGroup)
            let id = TaskList.stableKey(group: Self.personalTaskGroup, item: item.text)
            var checks = copy.taskChecks[key] ?? []
            checks.removeAll { $0 == id }
            if item.done { checks.append(id) }
            copy.taskChecks[key] = checks.isEmpty ? nil : checks
        }
        for day in Set(items.map(\.day)) { archiveTasks(on: day, into: &copy) }
        settings = copy
        tasksChanged()
    }
}
