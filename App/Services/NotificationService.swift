import UserNotifications

enum NotificationService {
    private static var center: UNUserNotificationCenter { .current() }
    private static let prefix = "shift-"

    @discardableResult
    static func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    static func pendingCount() async -> Int {
        await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(prefix) }.count
    }

    /// 删除旧的提醒，按最新排班重新登记。到点由系统直接弹出，App 不需要在后台运行。
    /// voice = true 时，通知铃声换成读出「今天，组D」的语音。
    @MainActor
    static func reschedule(_ plan: [PlannedNotification], voice: Bool) async {
        // 先把通知内容（包括录语音，比较慢）全部准备好，再一次性替换旧提醒，
        // 避免中途被系统挂起时旧提醒已删、新提醒还没登记完
        var voiceFiles = Set<String>()
        var requests: [UNNotificationRequest] = []
        let store = AppStore.shared
        for n in plan {
            let content = UNMutableNotificationContent()
            content.title = n.title
            content.body = n.body
            content.sound = .default
            if voice, let file = await VoiceSound.file(for: n.speech) {
                content.sound = UNNotificationSound(named: UNNotificationSoundName(file))
                voiceFiles.insert(file)
            }
            content.threadIdentifier = "shift"
            // 点提醒直接打开说的那一天（晚上的提醒说的是明天）
            // 接班前提醒（「前一天晚上」那种是在前一天响）：id 里就是要值班的那天
            var about = n.id.hasPrefix("shift-evening") ? n.day.adding(days: 1) : n.day
            if n.id.hasPrefix("shift-lead-"), let d = DayKey(string: String(n.id.dropFirst("shift-lead-".count))) { about = d }
            content.userInfo = ["route": "day:\(about)"]
            // 值遥测的提醒：勿扰、睡眠专注时也弹出（「时效性通知」，在系统设置里每个专注模式可以单独关掉）
            if store.settings.dutyTimeSensitive,
               n.id.hasPrefix("shift-lead-") || DayRules.parts(store.shift(on: about), matcher: store.matcher).contains(.duty) {
                content.interruptionLevel = .timeSensitive
            }
            // 早上的提醒：这天有清单就带「清单全部做完 / 延后 10 分钟」按钮（长按通知就能点）
            if n.id.hasPrefix("shift-morning"), !AppStore.shared.taskItems(on: about).isEmpty {
                content.categoryIdentifier = Self.tasksCategory
            } else if n.id.hasPrefix("shift-lead-") {
                content.categoryIdentifier = Self.dutyCriticalCategory
            }
            // 指定公历：手机设成日本、佛历等日历时也能按时提醒
            let when = DateComponents(calendar: Calendar(identifier: .gregorian), year: n.day.year, month: n.day.month,
                                      day: n.day.day, hour: n.time.hour, minute: n.time.minute)
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            requests.append(UNNotificationRequest(identifier: n.id, content: content, trigger: trigger))
        }
        // 已经有更新的一次在排队：这次的内容过时了，不要替换
        if Task.isCancelled { return }
        // 先删掉不再需要的旧 shift- 提醒，再登记新的：防止旧 + 新合计超过 iOS 64 条待触发通知上限而静默丢弃最后几天的提醒
        let keep = Set(requests.map(\.identifier))
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) && !keep.contains($0) }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }
        var registeredAll = true
        for request in requests {
            if Task.isCancelled { return }
            do { try await center.add(request) }
            catch { registeredAll = false }
        }
        guard registeredAll, !Task.isCancelled else { return }
        VoiceSound.removeFiles(except: voiceFiles)
    }

    /// 外部账号边界：彻底清除全部内部值班/周会/数传/同步提醒，绝不向外部访客弹出内部日程
    static func cancelAllDutyNotifications() async {
        let requests = await center.pendingNotificationRequests()
        let ids = requests.map(\.identifier).filter {
            $0.hasPrefix(prefix)
                || $0.hasPrefix("pass-plan")
                || $0.hasPrefix("pass-upcoming-")
                || $0.hasPrefix("task-deadline-")
                || $0.hasPrefix("task-deadline-followup-")
                || $0.hasPrefix("task-snooze-")
                || $0.hasPrefix("duty-snooze-")
                || $0 == "meeting-mine"
                || $0 == "signing-expiry"
                || $0 == "sync-stale-scheduled"
                || $0 == "duty-heads-up"
                || $0.hasPrefix("rest-warning-")
                || $0 == "rest-balance"
                || $0 == "rest-ledger"
                || $0 == "site-notice"
                || $0.hasPrefix("site-norest-")
                || $0.hasPrefix("new-week-")
                || $0.hasPrefix("schedule-changed-")
                || $0.hasPrefix("favorites-")
                || $0.hasPrefix("roster-edits-")
                || $0.hasPrefix("group-note-urgent-")
                || $0 == "sync-stale"
                || $0 == "sync-health"
                || $0 == "sync-anomaly"
                || $0 == "login-expired"
                || $0 == "personal-weekly"
        }
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    /// 签名到期前 1 天提醒去 SideStore 续签（来不及就提前 2 小时）。
    static func scheduleSigningReminder(expiry: Date?) async {
        let id = "signing-expiry"
        guard let expiry else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let fire = [expiry.addingTimeInterval(-86_400), expiry.addingTimeInterval(-7_200)]
            .first { $0 > Date().addingTimeInterval(60) }
        guard let fire else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "⚠️ 值班提醒的签名快到期了"
        content.body = "打开 LocalDevVPN 连接，再打开 SideStore 点「Refresh All」续签。过期后 App 打不开（已登记的提醒照常）。"
        content.sound = .default
        content.userInfo = ["route": "diagnostics"]
        var c = Calendar.app.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        c.calendar = Calendar(identifier: .gregorian)
        try? await center.add(UNNotificationRequest(identifier: id, content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: false)))
    }

    /// 上次同步成功 2 天后还没有新的同步，就由系统弹出提醒（每次同步成功都会往后推）。
    static func scheduleStaleReminder(after lastSync: Date?) async {
        let id = "sync-stale-scheduled"
        // 已经超过两天了：首页红色提示和那一次通知已经提醒过，这里不再每小时重复
        guard let lastSync, lastSync.addingTimeInterval(2 * 86_400) > Date().addingTimeInterval(60) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let fire = lastSync.addingTimeInterval(2 * 86_400)
        let content = UNMutableNotificationContent()
        content.title = "⚠️ 已经两天没同步排班了"
        content.body = "现在的提醒可能不是最新排班。打开值班提醒下拉刷新一下；一直失败的话到「设置 › 诊断」看原因。"
        content.sound = .default
        content.userInfo = ["route": "diagnostics"]
        var c = Calendar.app.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        c.calendar = Calendar(identifier: .gregorian)
        try? await center.add(UNNotificationRequest(identifier: id, content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: false)))
    }

    /// 下一个周一早上 9 点提醒我在 WorkBuddy里还有哪些待推进事项（单次触发，避免旧任务列表每周循环播报）。
    static func scheduleMeetingReminder(_ titles: [String], fireDate: Date? = nil) async {
        let id = "meeting-mine"
        guard !titles.isEmpty else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let targetDate = fireDate ?? nextMondayMorning(after: Date())
        let content = UNMutableNotificationContent()
        content.title = "📋 WorkBuddy 本周还有 \(titles.count) 项待推进"
        content.body = titles.prefix(3).map { "· " + $0 }.joined(separator: "\n")
            + (titles.count > 3 ? "\n· 还有 \(titles.count - 3) 项" : "")
        content.sound = .default
        content.userInfo = ["route": "meetingMine"]
        var comps = Calendar.app.dateComponents([.year, .month, .day, .hour, .minute], from: targetDate)
        comps.calendar = Calendar(identifier: .gregorian)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// 计算下一个（或今天 9 点前的）周一 09:00
    static func nextMondayMorning(after now: Date, calendar: Calendar = .app) -> Date {
        let target = DateComponents(hour: 9, minute: 0, weekday: 2)
        if let next = calendar.nextDate(after: now, matching: target, matchingPolicy: .nextTime) {
            return next
        }
        return now.addingTimeInterval(7 * 86_400)
    }

    /// 每天到点提醒发数传计划：登记未来 7 天滚动提醒（今天已发则跳过今天），避免数天未开 App 漏提醒
    static func schedulePlanReminder(at time: ClockTime?, sentDay: DayKey?) async {
        let existingIDs = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0 == "pass-plan" || $0.hasPrefix("pass-plan-") }
        if !existingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: existingIDs)
        }
        guard let time else { return }
        let now = Date()
        let first = NotificationPlanner.nextPlanReminderComponents(at: time, sentDay: sentDay,
                                                                   now: now, calendar: .app)
        guard let y = first.year, let m = first.month, let d = first.day else { return }
        let startDay = DayKey(year: y, month: m, day: d)
        let content = UNMutableNotificationContent()
        content.title = "📡 该发数传计划了"
        content.body = "拍一张计划，按运营商分好发到各家群里。"
        content.sound = .default
        content.userInfo = ["route": "passPlan"]
        for offset in 0..<7 {
            let day = startDay.adding(days: offset)
            let comps = DateComponents(calendar: Calendar(identifier: .gregorian),
                                       year: day.year, month: day.month, day: day.day,
                                       hour: time.hour, minute: time.minute)
            let reqID = offset == 0 ? "pass-plan" : "pass-plan-\(day.description)"
            try? await center.add(UNNotificationRequest(identifier: reqID, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
    }

    struct TaskDeadlineScheduleResult: Sendable {
        let scheduledCount: Int
        let nextTriggerDate: Date?
        let todayTriggerDate: Date?
        let authorizationStatus: UNAuthorizationStatus
        let lastError: String?
    }

    /// 每天到点（默认 17:20）检查未完成任务并自动提醒点击完成；全部勾选完成则自动撤销当天提醒。
    @discardableResult
    static func scheduleTaskDeadlineReminders(_ plan: [PlannedNotification],
                                              timeSensitive: Bool = false,
                                              includeFollowUp: Bool = false,
                                              calendar: Calendar = .app) async -> TaskDeadlineScheduleResult {
        let auth = await authorizationStatus()
        let existingIDs = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix("task-deadline-") }
        if !existingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: existingIDs)
        }
        guard !plan.isEmpty else {
            return TaskDeadlineScheduleResult(
                scheduledCount: 0,
                nextTriggerDate: nil,
                todayTriggerDate: nil,
                authorizationStatus: auth,
                lastError: nil
            )
        }
        var firstError: String?
        let now = Date()
        for (idx, n) in plan.enumerated() {
            let content = UNMutableNotificationContent()
            content.title = n.title
            content.body = n.body
            content.sound = .default
            content.threadIdentifier = "task-deadline"
            content.categoryIdentifier = Self.tasksCategory
            content.userInfo = ["route": "day:\(n.day)"]
            if timeSensitive {
                content.interruptionLevel = .timeSensitive
            }
            let comps = NotificationPlanner.taskDeadlineComponents(for: n.day, at: n.time, calendar: calendar)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: n.id, content: content, trigger: trigger))
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
            // 最近 2 天加一条 +5 分钟二次防漏提醒（最多占用 2 个配额，勾选完成/延后时立即撤销）
            if includeFollowUp, idx < 2, let mainDate = trigger.nextTriggerDate(), mainDate.addingTimeInterval(300) > now.addingTimeInterval(15) {
                let followDate = mainDate.addingTimeInterval(300)
                var gregorian = Calendar(identifier: .gregorian)
                gregorian.timeZone = calendar.timeZone
                var fComps = gregorian.dateComponents([.year, .month, .day, .hour, .minute, .second], from: followDate)
                fComps.calendar = gregorian
                fComps.timeZone = calendar.timeZone
                let followContent = UNMutableNotificationContent()
                followContent.title = "⏰ 二次提醒：" + n.title
                followContent.body = n.body
                followContent.sound = .default
                followContent.threadIdentifier = "task-deadline"
                followContent.categoryIdentifier = Self.tasksCategory
                followContent.userInfo = ["route": "day:\(n.day)"]
                followContent.interruptionLevel = .timeSensitive
                try? await center.add(UNNotificationRequest(
                    identifier: "task-deadline-followup-\(n.day)",
                    content: followContent,
                    trigger: UNCalendarNotificationTrigger(dateMatching: fComps, repeats: false)
                ))
            }
        }
        let pendingAfter = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix("task-deadline-") && !$0.identifier.hasPrefix("task-deadline-followup-") }
        let todayID = "task-deadline-\(DayKey(date: Date(), calendar: calendar).description)"
        let nextTriggerDate = pendingAfter
            .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
            .min()
        let todayTriggerDate = pendingAfter
            .first(where: { $0.identifier == todayID })
            .flatMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        if firstError == nil && pendingAfter.count < plan.count && auth != .denied {
            firstError = "系统待触发通知数量受限（仅登记 \(pendingAfter.count)/\(plan.count) 条）"
        }
        return TaskDeadlineScheduleResult(
            scheduledCount: pendingAfter.count,
            nextTriggerDate: nextTriggerDate,
            todayTriggerDate: todayTriggerDate,
            authorizationStatus: auth,
            lastError: firstError
        )
    }

    /// 撤销某天的任务二次提醒与延后提醒。
    static func cancelTaskFollowUpAndSnooze(for day: DayKey) {
        center.removePendingNotificationRequests(withIdentifiers: [
            "task-deadline-followup-\(day)",
            "task-snooze-\(day)",
        ])
    }

    /// 登记过境前 N 分钟倒计时强提醒（最多 8 条，前缀 pass-upcoming-）。
    static func scheduleUpcomingPassReminders(_ plan: [PlannedNotification], timeSensitive: Bool = true, calendar: Calendar = .app) async {
        let existingIDs = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix("pass-upcoming-") }
        if !existingIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: existingIDs)
        }
        for n in plan {
            let content = UNMutableNotificationContent()
            content.title = n.title
            content.body = n.body
            content.sound = .default
            content.threadIdentifier = "pass-upcoming"
            content.categoryIdentifier = Self.dutyCriticalCategory
            content.userInfo = ["route": "passPlan"]
            if timeSensitive {
                content.interruptionLevel = .timeSensitive
            }
            let comps = NotificationPlanner.taskDeadlineComponents(for: n.day, at: n.time, calendar: calendar)
            try? await center.add(UNNotificationRequest(
                identifier: n.id,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            ))
        }
    }

    /// 锁屏通知点「延后 10 分钟」时登记一次性延后提醒。
    static func scheduleSnoozeReminder(id: String, title: String, body: String, route: String?,
                                       category: String, minutes: Int = 10, timeSensitive: Bool = true) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        if let route { content.userInfo = ["route": route] }
        if timeSensitive { content.interruptionLevel = .timeSensitive }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(max(1, minutes) * 60), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// 只读回查系统当前待触发的任务截止提醒状态（用于设置页/前台状态校验）。
    static func pendingTaskDeadlineStatus(calendar: Calendar = .app) async -> TaskDeadlineScheduleResult {
        let auth = await authorizationStatus()
        let pending = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix("task-deadline-") && !$0.identifier.hasPrefix("task-deadline-followup-") }
        let todayID = "task-deadline-\(DayKey(date: Date(), calendar: calendar).description)"
        let nextTriggerDate = pending
            .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
            .min()
        let todayTriggerDate = pending
            .first(where: { $0.identifier == todayID })
            .flatMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        return TaskDeadlineScheduleResult(
            scheduledCount: pending.count,
            nextTriggerDate: nextTriggerDate,
            todayTriggerDate: todayTriggerDate,
            authorizationStatus: auth,
            lastError: nil
        )
    }

    /// 下一条要弹的排班提醒。
    static func nextReminder() async -> (date: Date, title: String)? {
        await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(prefix) }
            .compactMap { r in (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate().map { ($0, r.content.title) } }
            .min { $0.0 < $1.0 }
            .map { (date: $0.0, title: $0.1) }
    }

    /// 诊断页明确区分排班、数传计划、周会与每日任务提醒，避免只数 shift- 而漏报。
    static func otherReminderDates() async -> (plan: Date?, meeting: Date?, taskDeadline: Date?) {
        let requests = await center.pendingNotificationRequests()
        let nextPlan = requests.filter { $0.identifier == "pass-plan" || $0.identifier.hasPrefix("pass-plan-") }
            .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
            .min()
        let nextMeeting = requests.first(where: { $0.identifier == "meeting-mine" })
            .flatMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        let nextTaskDeadline = requests.filter { $0.identifier.hasPrefix("task-deadline-") && !$0.identifier.hasPrefix("task-deadline-followup-") }
            .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
            .min()
        return (plan: nextPlan, meeting: nextMeeting, taskDeadline: nextTaskDeadline)
    }

    static let tasksCategory = "shift-tasks"
    static let tasksDoneAction = "tasks-done"
    static let tasksSnoozeAction = "tasks-snooze-10m"

    static let dutyCriticalCategory = "duty-critical"
    static let dutyAckAction = "duty-ack"
    static let dutySnoozeAction = "duty-snooze-10m"

    /// 启动时登记通知上的快捷按钮
    static func registerCategories() {
        let done = UNNotificationAction(identifier: tasksDoneAction, title: "全部已完成", options: [])
        let taskSnooze = UNNotificationAction(identifier: tasksSnoozeAction, title: "延后 10 分钟", options: [])
        let taskCat = UNNotificationCategory(identifier: tasksCategory, actions: [done, taskSnooze],
                                             intentIdentifiers: [], options: [])

        let ack = UNNotificationAction(identifier: dutyAckAction, title: "收到", options: [])
        let dutySnooze = UNNotificationAction(identifier: dutySnoozeAction, title: "10 分钟后再提醒", options: [])
        let dutyCat = UNNotificationCategory(identifier: dutyCriticalCategory, actions: [ack, dutySnooze],
                                             intentIdentifiers: [], options: [])

        center.setNotificationCategories([taskCat, dutyCat])
    }

    /// 立即推送一条通知（排班变动、登录过期）。同一个 id 会替换上一条。
    /// route：点通知后打开哪一页（见 RootView.openRoute），比如「rosterLog」变动历史、「teamChanges」全员换班记录
    @MainActor
    static func notifyNow(id: String, title: String, body: String, route: String? = nil, timeSensitive: Bool = false) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let route { content.userInfo = ["route": route] }
        if timeSensitive { content.interruptionLevel = .timeSensitive }
        // 一次同步可能接连发好几条（变动、公告、预警……）：归到一组，只有第一条响铃。
        // 只静音几秒内接连发的：以前是 30 秒，同步完半分钟内读电脑版周表又发现的变动就不响了，容易漏看
        content.threadIdentifier = "updates"
        let now = Date()
        content.sound = now.timeIntervalSince(lastSound) > 8 ? .default : nil
        lastSound = now
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let final: UNNotificationContent = content
        try? await center.add(UNNotificationRequest(identifier: id, content: final, trigger: trigger))
    }

    /// 上一条即时通知响铃的时间
    @MainActor private static var lastSound = Date.distantPast

    static func sendTest(title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "test-\(UUID().uuidString)", content: content, trigger: trigger))
    }
}
