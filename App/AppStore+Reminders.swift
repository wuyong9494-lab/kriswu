import UIKit
import UserNotifications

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

    /// 立即异步触发一次任务截止提醒重排（零防抖，串行合并并发触发源）。
    func scheduleTaskDeadlineReminderNow() {
        Task { @MainActor [weak self] in
            await self?.scheduleTaskDeadlineReminder()
        }
    }

    /// 每日未完成任务清单自动提醒（默认 17:20）：
    /// 串行合并所有触发源（改时间、勾任务、同步、前台恢复），并持有后台任务保护，确保锁屏/切走前完成登记。
    func scheduleTaskDeadlineReminder() async {
        guard !persistenceBlocked else { return }
        taskDeadlineNeedsRerun = true
        if let existing = taskDeadlineTask {
            await existing.value
            return
        }
        let task = Task { @MainActor [weak self] in
            let assertion = BackgroundAssertion()
            assertion.begin(name: "task-deadline-reminder") { [weak self] in
                self?.taskDeadlineNeedsRerun = false
            }
            defer {
                assertion.end()
                self?.taskDeadlineTask = nil
            }
            while let self, self.taskDeadlineNeedsRerun {
                self.taskDeadlineNeedsRerun = false
                await self.performTaskDeadlineScheduleOnce()
            }
        }
        taskDeadlineTask = task
        await task.value
    }

    /// 核对后的过境计划提醒：过境前 N 分钟推送（最多 8 条/24h）并同步刷新灵动岛倒计时。
    func scheduleUpcomingPassRemindersNow() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updateWidget()
            await self.scheduleUpcomingPassReminders()
            if self.role != .manager {
                DutyActivityManager.update(schedule: self.mySchedule, matcher: self.matcher, enabled: self.settings.liveActivity)
            }
        }
    }

    // Serialize edits, clear, sign-out and full reschedules. The notification
    // service reuses pass IDs, so concurrent writes could revive old ones.
    private static var passScheduleTask: Task<Void, Never>?
    private static var passScheduleRequested = false

    func scheduleUpcomingPassReminders() async {
        Self.passScheduleRequested = true
        if let running = Self.passScheduleTask { await running.value; return }
        let work = Task { @MainActor [weak self] in
            defer { Self.passScheduleTask = nil }
            while let self, Self.passScheduleRequested {
                Self.passScheduleRequested = false
                await self.schedulePassBatchOnce()
            }
        }
        Self.passScheduleTask = work
        await work.value
    }

    private func schedulePassBatchOnce() async {
        guard settings.passUpcomingReminder, !Self.isDemo, role != .manager,
              !AppAccountManager.shared.isExternalRestricted else {
            await NotificationService.scheduleUpcomingPassReminders([], leadMinutes: 0, calendar: .app)
            return
        }
        let now = Date()
        let source = DutyExecutionSource.active(self, now: now)?.stamp
        let passes = PassPlanSchedule.extractUpcomingPasses(
            from: activeOrRecentPassPlanRows(now: now),
            referenceDate: now,
            calendar: .app
        )
        let lead = settings.passUpcomingLeadMinutes
        let sensitive = settings.dutyTimeSensitive
        await NotificationService.scheduleUpcomingPassReminders(
            passes, leadMinutes: lead, timeSensitive: sensitive, calendar: .app
        ) {
            self.settings.passUpcomingReminder && self.settings.passUpcomingLeadMinutes == lead &&
            self.settings.dutyTimeSensitive == sensitive && self.role != .manager &&
            !AppAccountManager.shared.isExternalRestricted &&
            source == DutyExecutionSource.active(self, now: Date())?.stamp
        }
        if source != DutyExecutionSource.active(self, now: Date())?.stamp {
            Self.passScheduleRequested = true
        }
    }

    private func performTaskDeadlineScheduleOnce() async {
        guard settings.taskDeadlineReminder, !Self.isDemo, role != .manager else {
            let result = await NotificationService.scheduleTaskDeadlineReminders([], calendar: .app)
            applyTaskDeadlineStatus(result)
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
        let result = await NotificationService.scheduleTaskDeadlineReminders(
            planned,
            timeSensitive: settings.dutyTimeSensitive,
            includeFollowUp: settings.taskDeadlineFollowUp,
            unfinishedDays: Set(pendingByDay.keys),
            calendar: .app
        )
        applyTaskDeadlineStatus(result)
    }

    /// 回读系统当前待触发的任务截止提醒状态（用于设置页/前台校验）。
    func refreshTaskDeadlineStatus() async {
        let result = await NotificationService.pendingTaskDeadlineStatus(calendar: .app)
        applyTaskDeadlineStatus(result, preserveExistingErrorWhenEmpty: true)
    }

    /// App 进入后台时，立即冲刷尚未完成的防抖提醒重排与在途任务截止提醒，避免被系统提前挂起丢提醒。
    func flushPendingRemindersForBackground() {
        guard !Self.isDemo, !persistenceBlocked else { return }
        let hasDebounce = debounceTask != nil
        let hasRunning = taskDeadlineTask != nil || taskDeadlineNeedsRerun || rescheduleTask != nil
        guard hasDebounce || hasRunning else { return }
        if hasDebounce {
            debounceTask?.cancel()
            debounceTask = nil
        }
        backgroundFlushTask?.cancel()
        backgroundFlushTask = Task { @MainActor [weak self] in
            let assertion = BackgroundAssertion()
            assertion.begin(name: "background-reminder-flush") { [weak self] in
                self?.backgroundFlushTask?.cancel()
            }
            defer {
                self?.backgroundFlushTask = nil
                assertion.end()
            }
            if hasDebounce {
                await self?.scheduleTaskDeadlineReminder()
                await self?.schedulePlanReminder()
                await self?.scheduleUpcomingPassReminders()
                await self?.rescheduleNotifications()
            } else {
                await self?.taskDeadlineTask?.value
                await self?.rescheduleTask?.value
            }
        }
    }

    func performReschedule() async {
        guard !persistenceBlocked else { return }
        if !Self.isDemo {
            applyPendingTaskToggles(notifyWidget: false, rescheduleTaskReminder: false)
        }
        // 最先登记今日未完成任务提醒，避免被慢速语音合成、日历同步或 64 条系统配额挤掉
        await scheduleTaskDeadlineReminder()
        // 小组件、日历要用「下次遥测」：先在后台算好，下面直接取
        await warmRotation()
        var dutyPlan: [PlannedNotification] = []
        dutyNotificationIssue = nil
        if role == .manager {
            // 管理者身份没有个人值班：清掉个人排班通知、实时活动与闹钟，保留周工作台/过期同步等管理级提醒
            await NotificationService.reschedule([], voice: false)
            DutyActivityManager.endAll()
            if DutyAlarms.isSupported { await DutyAlarms.reschedule([]) }
        } else {
            // 手机上的通知带上组别工作内容；微信那份不带（只发自己的分工）
            var local = planner
            local.notes = groupNotes
            dutyPlan = local.plan(schedule: reminderSchedule, now: Date())
            await NotificationService.reschedule(dutyPlan, voice: settings.voiceEnabled)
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
        await schedulePlanReminder()
        await scheduleUpcomingPassReminders()
        // TestFlight 版不需要 SideStore 续签提醒
        await NotificationService.scheduleSigningReminder(expiry: SigningInfo.isTestFlight ? nil : SigningInfo.expirationDate)
        // App 一直没机会运行（后台刷新被系统停掉）时，到点由系统弹出提醒
        await NotificationService.scheduleStaleReminder(after: canSync ? settings.lastSync : nil)
        if let failure = await NotificationService.verifyDutyReminders(dutyPlan) {
            dutyNotificationIssue = failure
        }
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
        // Only share dates. Satellite, station, operator and orbit stay inside the app.
        let now = Date()
        let batch = DutyExecutionSource.active(self, now: now)
        let windows = PassPlanSchedule.extractUpcomingPasses(from: activeOrRecentPassPlanRows(now: now),
            referenceDate: now, calendar: .app).prefix(12).map { WidgetPassWindow(start: $0.start, end: $0.end) }
        WidgetStore.save(WidgetSnapshot(days: days, updated: now,
                                        tasks: exportedTasks,
                                        nextDuty: turn?.day?.description, nextDutyPredicted: turn.map { !$0.scheduled },
                                        nextDutyAhead: turn?.ahead, nextDutyLine: turn?.line,
                                        lastSync: settings.lastSync,
                                        restBalance: myRosterName.flatMap { settings.restBalance[$0] },
                                        teamDuty: teamDutyForWidget(from: today),
                                        passWindows: windows, passReference: batch?.passReference,
                                        passExpiresAt: batch?.expiresAt))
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
    func applyPendingTaskToggles(notifyWidget: Bool = true, rescheduleTaskReminder: Bool = true) {
        let pending = PendingTaskToggles.takeAll()
        guard !pending.isEmpty else { return }
        applyPendingTaskTogglesBatch(pending, notifyWidget: notifyWidget, rescheduleTaskReminder: rescheduleTaskReminder)
    }
}

@MainActor
extension AppStore {
    /// Never mix a seven-day repair with a normal multi-category reschedule.
    /// Both use the same serial queue, settings and capped planner.
    var dutyAuditIdentity: SyncInputIdentity? {
        guard !Self.isDemo, !persistenceBlocked, role != .manager,
              !AppAccountManager.shared.isExternalRestricted else { return nil }
        return SyncInputIdentity(aliases: settings.aliases, sourceURL: settings.sourceURL,
                                 sourceUsername: settings.sourceUsername, syncViaWeb: settings.syncViaWeb)
    }

    func currentDutyPlan() -> [PlannedNotification] {
        var current = planner
        current.notes = groupNotes
        return current.plan(schedule: reminderSchedule, now: Date())
    }

    func repairDutyReminders(_ audit: DutyShiftAudit, identity: SyncInputIdentity, plan: [PlannedNotification]) async {
        guard identity == dutyAuditIdentity else { return }
        let previous = rescheduleTask
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, identity == self.dutyAuditIdentity else { return }
            let auth = await NotificationService.authorizationStatus()
            guard auth != .denied, auth != .notDetermined,
                  self.dutyAuditIdentity == identity, plan == self.currentDutyPlan() else { return }
            await NotificationService.reschedule(plan, voice: self.settings.voiceEnabled, repairing: audit) {
                self.dutyAuditIdentity == identity && plan == self.currentDutyPlan()
            }
            let failure = await NotificationService.verifyDutyReminders(plan)
            guard identity == self.dutyAuditIdentity, plan == self.currentDutyPlan() else { return }
            self.dutyNotificationIssue = failure
        }
        rescheduleTask = task
        await task.value
    }
}
