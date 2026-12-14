import UIKit

/// 提醒、主屏幕图标、小组件：排班一变就按这里重排
@MainActor
extension AppStore {
    // MARK: - 提醒

    var planner: NotificationPlanner {
        var p = NotificationPlanner(
            morning: settings.morningEnabled ? settings.morning : nil,
            evening: settings.eveningEnabled ? settings.evening : nil,
            // 还没取到数据的日子不提醒；排了班但没给我排的日子由 reminderSchedule 补「未排班」
            notifyWhenEmpty: false,
            matcher: matcher,
            calendar: .app)
        p.weekly = settings.weeklyPreview
        p.memos = NotificationPlanner.normalizedMemos(settings.dayMemos)
        p.dutyStart = settings.dutyStart
        p.dutyLeadMinutes = settings.dutyLeadMinutes
        return p
    }

    /// 提醒用的排班：已经取到数据或网站已排班、但没给我排班的日子补上「无分工」，这样每天都会提醒。
    var reminderSchedule: [DayKey: String] {
        guard role != .manager else { return [:] }
        var s = mySchedule
        let today = DayKey.today
        // 网站还没排到的日子不提醒「无分工」；已发布的日子即使不在 covered 里也补上
        if settings.remindUnassigned {
            for day in covered.union(publishedDays) where day >= today && s[day] == nil && isCovered(day) {
                s[day] = "无分工"
            }
        }
        return s
    }

    /// 发数传计划的提醒（没开或管理者模式就取消）
    func schedulePlanReminder() async {
        let time = (settings.passPlanReminder && !Self.isDemo && role != .manager) ? settings.passPlanReminderTime : nil
        await NotificationService.schedulePlanReminder(at: time, sentDay: settings.passPlanSentDay)
    }

    /// 每日未完成任务清单自动提醒（默认 17:20）：只为有待办且尚未全部勾选完成的日期登记，勾完即自动撤销。
    func scheduleTaskDeadlineReminder() async {
        guard settings.taskDeadlineReminder, !Self.isDemo, role != .manager else {
            await NotificationService.scheduleTaskDeadlineReminders([])
            return
        }
        let today = DayKey.today
        var pendingByDay: [DayKey: [String]] = [:]
        for offset in 0..<7 {
            let day = today.adding(days: offset)
            let pending = taskEntries(on: day)
                .filter { !isTaskDone($0, on: day) }
                .map(\.text)
            if !pending.isEmpty {
                pendingByDay[day] = pending
            }
        }
        let planned = NotificationPlanner.planTaskDeadlineReminders(
            at: settings.taskDeadlineReminderTime,
            pendingByDay: pendingByDay,
            now: Date(),
            days: 7,
            calendar: .app
        )
        await NotificationService.scheduleTaskDeadlineReminders(planned, timeSensitive: settings.dutyTimeSensitive)
    }

    func performReschedule() async {
        guard !persistenceBlocked else { return }
        // 小组件、日历要用「下次遥测」：先在后台算好，下面直接取
        await warmRotation()
        if role == .manager {
            // 管理者身份没有个人值班：清掉个人排班通知、实时活动与闹钟，保留周工作台/过期同步等管理级提醒
            await NotificationService.reschedule([], voice: false)
            DutyActivityManager.endAll()
            if DutyAlarms.isSupported { await DutyAlarms.reschedule([]) }
        } else {
            // 手机上的通知带上组别工作内容；微信那份不带（只发自己的分工）
            var local = planner
            local.notes = groupNotes
            await NotificationService.reschedule(local.plan(schedule: reminderSchedule, now: Date()), voice: settings.voiceEnabled)
            let mine = mySchedule
            DutyActivityManager.update(schedule: mine, matcher: matcher, enabled: settings.liveActivity)
            if settings.calendarSync {
                var predicted: [DayKey: String] = [:]
                if let turn = myDutyTurn(), !turn.scheduled, let day = turn.day, mine[day] == nil { predicted[day] = "遥测（预测）" }
                await CalendarSync.syncAsync(mine, matcher: matcher, predicted: predicted)
            }
            // 值遥测那天早上的闹钟（iOS 26 起；关着就全部取消）
            if DutyAlarms.isSupported {
                var alarms: [(date: Date, title: String)] = []
                if settings.dutyAlarm {
                    let today = DayKey.today
                    for offset in 0..<14 {
                        let day = today.adding(days: offset)
                        guard DayRules.parts(mine[day], matcher: matcher).contains(.duty) else { continue }
                        let t = settings.dutyAlarmTime
                        alarms.append((day.date(calendar: .app, hour: t.hour, minute: t.minute),
                                       "今天值遥测，\(settings.dutyStart.text) 接班"))
                    }
                }
                await DutyAlarms.reschedule(alarms)
            }
        }
        updateWidget()
        await scheduleMeetingReminder()
        await schedulePlanReminder()
        await scheduleTaskDeadlineReminder()
        // TestFlight 版不需要 SideStore 续签提醒
        await NotificationService.scheduleSigningReminder(expiry: SigningInfo.isTestFlight ? nil : SigningInfo.expirationDate)
        // App 一直没机会运行（后台刷新被系统停掉）时，到点由系统弹出提醒
        await NotificationService.scheduleStaleReminder(after: canSync ? settings.lastSync : nil)
    }

    /// 历史兼容辅助：仅用于通知或诊断解读，不再用于主屏幕图标切换
    func iconName(for raw: String?) -> String? { ShiftIcon.name(for: raw, matcher: matcher) }

    /// 固定使用默认 WUMIND 品牌主图标（nil = 主图标 AppIcon）
    var wantedAppIcon: String? { nil }

    private static let fixedBrandIconMigratedKey = "wumind.icon.migratedToFixedBrandV1"

    /// 一次性迁移：老用户如果曾停留在旧的按日备选图标，升级后仅调用一次 `setAlternateIconName(nil)` 恢复默认 WUMIND 主图标。
    func migrateToFixedBrandIconIfNeeded(retries: Int = 2) {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: Self.fixedBrandIconMigratedKey) {
            appIconError = nil
            return
        }
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else {
            defaults.set(true, forKey: Self.fixedBrandIconMigratedKey)
            appIconError = nil
            return
        }
        guard app.alternateIconName != nil else {
            defaults.set(true, forKey: Self.fixedBrandIconMigratedKey)
            appIconError = nil
            return
        }
        guard app.applicationState == .active else { return }
        app.setAlternateIconName(nil) { error in
            Task { @MainActor in
                let store = AppStore.shared
                store.appIconError = error?.localizedDescription
                if error == nil {
                    UserDefaults.standard.set(true, forKey: Self.fixedBrandIconMigratedKey)
                    return
                }
                guard retries > 0 else { return }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                store.migrateToFixedBrandIconIfNeeded(retries: retries - 1)
            }
        }
    }

    /// 兼容旧调用点：仅执行一次性恢复默认图标迁移，绝不按日期或班次自动切换图标
    func updateAppIcon(retries: Int = 2) {
        migrateToFixedBrandIconIfNeeded(retries: retries)
    }

    /// 诊断页用：图标名换成看得懂的字
    static func iconTitle(_ name: String?) -> String {
        guard let name else { return "WUMIND（固定品牌图标）" }
        switch name {
        case "IconDuty": return "旧备选·遥"
        case "IconDispatch": return "旧备选·调"
        case "IconTrip": return "旧备选·差"
        case "IconRest": return "旧备选·休"
        default: return name.hasPrefix("Icon") ? "旧备选·" + String(name.dropFirst(4)) : name
        }
    }

    /// 把昨天到未来一个月的分工写给主屏幕小组件。
    func updateWidget() {
        // 演示的虚构数据不写给小组件（手机上原来的小组件内容留着）
        guard !Self.isDemo else { return }
        // 小组件上勾过、App 还没合并的先合并，但 notifyWidget: false 避免下面紧接着再刷一次 WidgetKit 形成递归 2× 刷新
        applyPendingTaskToggles(notifyWidget: false)
        let today = DayKey.today
        let offType = matcher.match("无分工")
        let offHex = offType?.colorHex ?? "#7ED321"
        let offEmoji = offType?.emoji ?? "🛌"
        let days = (-1...31).compactMap { offset -> WidgetDay? in
            let day = today.adding(days: offset)
            guard let raw = shift(on: day) else {
                // 管理者没有个人班次，不把已同步日期误标为绿色「无分工」
                guard role != .manager else { return nil }
                // 取到过、但没给我排班：统一显示绿色「无分工」
                return isCovered(day) ? WidgetDay(date: day.description, title: "无分工", emoji: offEmoji, colorHex: offHex) : nil
            }
            let displayName = matcher.displayName(raw)
            if displayName == "未排班" || displayName == "未排" || displayName == "无分工" {
                return WidgetDay(date: day.description, title: "无分工", emoji: offEmoji, colorHex: offHex)
            }
            let type = matcher.match(raw)
            return WidgetDay(date: day.description, title: displayName,
                             emoji: type?.emoji ?? "📌", colorHex: type?.colorHex ?? "#8E8E93")
        }
        // 下次遥测：和今天页同一个结果（网站排好的，或者按顺序推算的），小组件不再自己另算
        let turn = myDutyTurn()
        // 昨天 + 今天 + 明天的清单都写上：
        // - 昨天：00:00–08:30 跨零点值遥测期间锁屏 Live Activity 仍能一键勾选昨晚值班清单；
        // - 明天：过了零点 App 还没打开时，桌面小组件直接切到新一天的清单。
        let exportedTasks = role == .manager ? [] : (
            widgetTasks(for: today.adding(days: -1))
            + widgetTasks(for: today)
            + widgetTasks(for: today.adding(days: 1))
        )
        WidgetStore.save(WidgetSnapshot(days: days, updated: Date(),
                                        tasks: exportedTasks,
                                        nextDuty: turn?.day?.description, nextDutyPredicted: turn.map { !$0.scheduled },
                                        nextDutyAhead: turn?.ahead, nextDutyLine: turn?.line,
                                        lastSync: settings.lastSync,
                                        restBalance: myRosterName.flatMap { settings.restBalance[$0] },
                                        teamDuty: teamDutyForWidget(from: today)))
    }

    /// 昨天到 8 天后，每天谁值遥测（覆盖第 7 天 timeline 条目显示的「明天」即第 8 天）
    private func teamDutyForWidget(from today: DayKey) -> [String: String] {
        var result: [String: String] = [:]
        for offset in -1...8 {
            let day = today.adding(days: offset)
            let names = dayRoster(day).filter { WorkloadCounter.isDuty($0.post) }.flatMap(\.names)
            if !names.isEmpty { result[day.description] = names.joined(separator: "、") }
        }
        return result
    }

    /// 今天组别的任务清单（和首页「今天要做」一样，含内容稳定键与本班自建事项）
    func widgetTasks(for day: DayKey) -> [WidgetTask] {
        taskEntries(on: day).map { entry in
            WidgetTask(
                day: day.description,
                group: entry.group,
                key: entry.key,
                title: entry.text,
                done: isTaskDone(day, entry.group, entry.key, legacyKey: entry.legacyKey)
            )
        }
    }

    /// 小组件上勾过的任务批量合并进来（单次存盘、单次刷新小组件）
    func applyPendingTaskToggles(notifyWidget: Bool = true) {
        let pending = PendingTaskToggles.takeAll()
        guard !pending.isEmpty else { return }
        applyPendingTaskTogglesBatch(pending, notifyWidget: notifyWidget)
    }
}
