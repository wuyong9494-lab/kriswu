import SwiftUI
import UserNotifications

/// 一页看清 App 的状态：上面是每条对外连接通不通（自检），下面是细节。出问题时截这一页的图就能知道卡在哪一步。
struct DiagnosticsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var sections: [Section] = []
    @State private var copied = false
    /// 点「全部检查一遍」当场测出来的结果（名字 → 结果），盖过按记录推断的
    @State private var tested: [String: Check] = [:]
    @State private var checking: String?
    /// 通知权限、已登记的提醒条数（load 里读）
    @State private var notifications: (allowed: Bool, pending: Int)?

    @State private var showingWebLogin = false

    /// 自检的一条：一条对外连接（或者系统权限）现在通不通
    struct Check: Identifiable {
        enum Status { case ok, warn, fail, off }
        enum FixAction { case relogin, syncNow, refreshDesktop, openNotificationSettings }
        var id: String { name }
        var name: String
        var status: Status
        var detail: String
        var fix: FixAction? = nil
    }

    struct Row: Identifiable {
        let id = UUID()
        var label: String
        var value: String
        var ok: Bool?
    }

    struct Section: Identifiable {
        let id = UUID()
        var title: String
        var rows: [Row]
    }

    var body: some View {
        let checks = selfChecks()
        let failCount = checks.filter { $0.status == .fail }.count
        List {
            SwiftUI.Section {
                DutySecondaryBanner(
                    title: "连接自检与运行诊断",
                    subtitle: "一页核查排班同步、系统通知、微信推送与本机状态，发现异常支持一键修复。",
                    icon: "stethoscope",
                    color: failCount == 0 ? DS.Palette.success : DS.Palette.danger,
                    badge: failCount == 0 ? "状态正常" : "\(failCount) 项异常"
                )
            }
            SwiftUI.Section {
                ForEach(checks) { check in
                    HStack(alignment: .top, spacing: DS.Space.s) {
                        Image(systemName: symbol(check.status)).foregroundStyle(color(check.status)).frame(width: 20)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(check.name).font(.subheadline.weight(.medium))
                            Text(check.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer(minLength: 4)
                        if checking == check.name {
                            ProgressView()
                        } else if let fix = check.fix {
                            Button(fixLabel(fix)) {
                                performFix(fix)
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
                Button {
                    Task { await runChecks() }
                } label: {
                    Label(checking == nil ? "全部检查一遍" : "正在检查：\(checking ?? "")", systemImage: "checklist")
                }
                .disabled(checking != nil)
            } header: {
                Text(summary(checks))
            } footer: {
                Text("「全部检查一遍」会实测值班网站同步、WorkBuddy 同步连接和系统通知权限。遇到异常可直接点右侧按钮修复。")
            }
            crashSection
            ForEach(sections) { section in
                SwiftUI.Section(section.title) {
                    ForEach(section.rows) { row in
                        HStack(alignment: .firstTextBaseline) {
                            if let ok = row.ok {
                                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(ok ? Color.green : Color.orange)
                            }
                            Text(row.label)
                            Spacer()
                            Text(row.value)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.subheadline)
                    }
                }
            }
            SwiftUI.Section {
                Button(copied ? "已复制" : "复制全部诊断信息") {
                    let checkBlock = "【自检结果】\n" + checks.map { "[\($0.status)] \($0.name)：\($0.detail)" }.joined(separator: "\n")
                    let crashes = store.records.crashes.prefix(10).map {
                        "\($0.date.formatted(date: .abbreviated, time: .shortened)) \($0.kind)：\($0.summary)（build \($0.build)）"
                    }
                    let blocks = [checkBlock]
                        + sections.map { s in "【\(s.title)】\n" + s.rows.map { "\($0.label)：\($0.value)" }.joined(separator: "\n") }
                        + (crashes.isEmpty ? [] : ["【闪退和卡顿】\n" + crashes.joined(separator: "\n")])
                    UIPasteboard.general.string = blocks.joined(separator: "\n\n")
                    copied = true
                }
                Button("重新检查") { Task { await load() } }
            } footer: {
                Text("复制的内容不包含密码和 token，可以直接发给帮你排查问题的人。")
            }
        }
        .appList()
        .hidesFloatingTabBar()
        .navigationTitle("自检与诊断")
        .fullScreenCover(isPresented: $showingWebLogin) { WebLoginView() }
        .task { await load() }
    }

    private func fixLabel(_ action: Check.FixAction) -> String {
        switch action {
        case .relogin: return "去登录"
        case .syncNow: return "立即同步"
        case .refreshDesktop: return "刷电脑版"
        case .openNotificationSettings: return "开权限"
        }
    }

    private func performFix(_ action: Check.FixAction) {
        Haptics.tap()
        switch action {
        case .relogin:
            showingWebLogin = true
        case .syncNow:
            Task {
                checking = "值班网站"
                _ = await store.sync(full: true, userInitiated: true, source: "诊断修复")
                checking = nil
                await load()
            }
        case .refreshDesktop:
            Task {
                checking = "全员排班"
                await store.readDesktopNotesNow()
                checking = nil
                await load()
            }
        case .openNotificationSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    // MARK: - 闪退和卡顿

    private var crashSection: some View {
        let crashes = store.records.crashes
        var seen = Set<URL>()
        let files = crashes.map { CrashLog.fileURL(for: $0) }.filter { seen.insert($0).inserted && FileManager.default.fileExists(atPath: $0.path) }
        return SwiftUI.Section {
            if crashes.isEmpty {
                Text("最近没有闪退、卡顿。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(crashes) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Label(entry.kind, systemImage: entry.kind == "闪退" ? "xmark.octagon.fill" : "tortoise.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(entry.kind == "闪退" ? DS.Palette.danger : DS.Palette.warning)
                        Spacer()
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(entry.summary).font(.caption)
                    Text("版本 build \(entry.build)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !files.isEmpty {
                ShareLink(items: files) {
                    Label("分享原始记录（含调用栈）", systemImage: "square.and.arrow.up")
                }
            }
            if !crashes.isEmpty {
                Button("清空记录", role: .destructive) { store.clearCrashEntries() }
            }
        } header: {
            Text("闪退和卡顿")
        } footer: {
            Text("系统（MetricKit）记下来、下次打开 App 时交过来的，一般晚一天到；只存在这台手机上，不会自己发出去。原始记录里没有密码和排班内容。")
        }
    }

    // MARK: - 自检

    private func symbol(_ s: Check.Status) -> String {
        switch s {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        case .off: return "minus.circle"
        }
    }

    private func color(_ s: Check.Status) -> Color {
        switch s {
        case .ok: return DS.Palette.success
        case .warn: return DS.Palette.warning
        case .fail: return DS.Palette.danger
        case .off: return Color.secondary
        }
    }

    private func summary(_ checks: [Check]) -> String {
        let bad = checks.filter { $0.status == .fail }.count, warn = checks.filter { $0.status == .warn }.count
        if bad == 0 && warn == 0 { return "自检：都正常" }
        return "自检：" + [bad > 0 ? "\(bad) 项不通" : nil, warn > 0 ? "\(warn) 项要留意" : nil].compactMap { $0 }.joined(separator: "，")
    }

    /// 按现在记下的状态推断每条连接通不通；当场测过的用测的结果
    private func selfChecks() -> [Check] {
        let s = store.settings
        let ago: (Date?) -> String = { $0.map { "，\($0.formatted(.relative(presentation: .named)))" } ?? "" }
        var list: [Check] = []

        if s.sourceURL.isEmpty {
            list.append(Check(name: "值班网站", status: .fail, detail: "还没填排班网址（设置 › 账号与同步）", fix: .relogin))
        } else {
            let fresh = s.lastSync.map { Date().timeIntervalSince($0) < 86_400 } ?? false
            let status: Check.Status = s.syncState == .ok ? (fresh ? .ok : .warn) : (s.syncState == nil ? .warn : .fail)
            let when = s.lastSync.map { $0.formatted(.relative(presentation: .named)) } ?? "从没成功过"
            let fix: Check.FixAction? = s.syncState == .needsLogin ? .relogin : (status != .ok ? .syncNow : nil)
            list.append(Check(name: "值班网站", status: status,
                              detail: (s.lastSyncMessage ?? "还没同步过") + "（上次成功：\(when)）",
                              fix: fix))
        }
        let woke = s.lastBackgroundWake.map { Date().timeIntervalSince($0) < 6 * 3600 } ?? false
        list.append(Check(name: "后台自动同步", status: woke ? .ok : .warn,
                          detail: woke ? "系统按时在后台唤醒" + ago(s.lastBackgroundWake)
                                       : "6 小时内没在后台同步过：打开「后台 App 刷新」，或者按「设置 › 自动同步向导」加个快捷指令"))
        list.append(Check(name: "全员排班", status: store.roster.isEmpty ? .warn : .ok,
                          detail: store.roster.isEmpty ? "还没读到全员排班（找人换班、工作量要用）" : rosterSummary,
                          fix: store.canSync && store.roster.isEmpty ? .refreshDesktop : nil))

        if !store.workBuddy.isWeeklyPlannerSignedIn {
            list.append(Check(name: "WorkBuddy 同步", status: .off, detail: "未登录（在今天页的「WorkBuddy 记录」登录后即可同步）"))
        } else {
            let err = store.weeklyPlanner.lastError
            let recent = store.weeklyPlanner.lastSync.map { Date().timeIntervalSince($0) < 3 * 86_400 } ?? false
            let st: Check.Status = store.workBuddy.weeklyPlannerNeedsRelogin ? .fail : (err != nil ? .warn : (recent ? .ok : .warn))
            let detail = err ?? (store.weeklyPlanner.lastSync.map {
                "已连接（\(store.weeklyPlanner.snapshot.works.count) 条工作，更新于 \($0.formatted(.relative(presentation: .named)))）"
            } ?? "已登录，等待首次同步")
            list.append(Check(name: "WorkBuddy 同步", status: st, detail: detail))
        }
        if s.weChatEnabled {
            let hasToken = !(Keychain.get(.pushPlusToken) ?? "").isEmpty
            let failed = s.weChatMessage?.contains("失败") == true
            list.append(Check(name: "微信推送", status: !hasToken || failed ? .fail : .ok,
                              detail: !hasToken ? "没填 token" : (s.weChatMessage ?? "开着")))
        }
        if let n = notifications {
            list.append(Check(name: "提醒", status: !n.allowed ? .fail : (n.pending > 0 ? .ok : .warn),
                              detail: !n.allowed ? "通知被关了：设置 › 通知 › 值班提醒"
                                                 : (n.pending > 0 ? "已登记 \(n.pending) 条提醒" : "通知开着，但没有登记的提醒（排班同步过来后会有）"),
                              fix: !n.allowed ? .openNotificationSettings : nil))
        }
        let widget = WidgetStore.load()
        list.append(Check(name: "小组件", status: widget == nil ? .fail : .ok,
                          detail: widget.map { "数据更新于 \($0.updated.formatted(date: .omitted, time: .shortened))" } ?? "读不到小组件数据（App Group 没生效）"))
        // 一周内闪退过：标红；只是卡顿：标黄
        let week = store.records.crashes.filter { Date().timeIntervalSince($0.date) < 7 * 86_400 }
        let crashed = week.filter { $0.kind == "闪退" }.count
        list.append(Check(name: "闪退和卡顿", status: crashed > 0 ? .fail : (week.isEmpty ? .ok : .warn),
                          detail: week.isEmpty ? "最近一周没有" : "最近一周：" + Dictionary(grouping: week, by: \.kind)
                              .map { "\($0.key) \($0.value.count) 次" }.sorted().joined(separator: "，") + "（详情在下面）"))
        return list.map { tested[$0.name] ?? $0 }
    }

    /// 当场测一遍：同步网站、同步工作台、看通知权限
    private func runChecks() async {
        tested = [:]
        checking = "值班网站"
        let ok = await store.sync(full: false, userInitiated: true, source: "自检")
        tested["值班网站"] = Check(name: "值班网站", status: ok ? .ok : .fail,
                                    detail: (ok ? "刚才同步成功：" : "刚才同步失败：") + (store.settings.lastSyncMessage ?? ""))
        if store.workBuddy.isWeeklyPlannerSignedIn {
            checking = "WorkBuddy 同步"
            let wbOK = await store.workBuddy.refreshWeeklyPlanner(silent: true)
            tested["WorkBuddy 同步"] = Check(
                name: "WorkBuddy 同步",
                status: wbOK ? .ok : .fail,
                detail: wbOK ? "刚才同步成功：共 \(store.weeklyPlanner.snapshot.works.count) 条工作" : (store.weeklyPlanner.lastError ?? "同步失败")
            )
        }
        checking = "提醒"
        let auth = await NotificationService.authorizationStatus()
        let allowed = [.authorized, .provisional, .ephemeral].contains(auth)
        tested["提醒"] = Check(name: "提醒", status: allowed ? .ok : .fail,
                              detail: allowed ? "通知权限已允许" : "通知被关了：设置 › 通知 › 值班提醒")
        checking = nil
        await load()
    }

    private var rosterSummary: String {
        let days = Set(store.roster.values.flatMap(\.keys))
        guard let lo = days.min(), let hi = days.max() else { return "没有（同步时没读到「值班查看」）" }
        return "\(store.roster.count) 人，\(days.count) 天（\(lo.dateText) – \(hi.dateText)）"
    }

    private func load() async {
        let s = store.settings
        let app = UIApplication.shared
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
        let auth = await NotificationService.authorizationStatus()
        let pending = await NotificationService.pendingCount()
        notifications = ([.authorized, .provisional, .ephemeral].contains(auth), pending)
        let next = await NotificationService.nextReminder()
        let otherReminders = await NotificationService.otherReminderDates()
        let widget = WidgetStore.load()
        let hasPassword = !(Keychain.get(.sourcePassword) ?? "").isEmpty
        let hasToken = !(Keychain.get(.pushPlusToken) ?? "").isEmpty
        let fmt: (Date) -> String = { $0.formatted(date: .abbreviated, time: .shortened) }
        let today = ShiftDisplay.resolved(raw: store.shift(on: .today), covered: store.isCovered(.today), matcher: store.matcher)?.name ?? "无分工"

        var appRows = [Row(label: "版本", value: version, ok: nil)]
        let days = SigningInfo.daysLeft
        appRows.append(Row(label: "签名到期", value: SigningInfo.expiryText, ok: days.map { $0 >= 2 }))
        let refresh: (String, Bool) = {
            switch app.backgroundRefreshStatus {
            case .available: return ("已开启", true)
            case .denied: return ("已关闭（设置 › 通用 › 后台 App 刷新）", false)
            default: return ("受限制", false)
            }
        }()
        appRows.append(Row(label: "后台 App 刷新", value: refresh.0, ok: refresh.1))
        // 主屏幕图标已固定为 WUMIND 品牌主图标，不再按日自动切换
        appRows.append(Row(label: "主屏幕图标",
                           value: AppStore.iconTitle(app.alternateIconName)
                               + (store.appIconError.map { "；恢复默认失败：\($0)" } ?? ""),
                           ok: app.alternateIconName == nil))

        let syncRows = [
            Row(label: "排班网址", value: s.sourceURL.isEmpty ? "未设置" : "已设置", ok: !s.sourceURL.isEmpty),
            Row(label: "账号 / 密码", value: "\(s.sourceUsername.isEmpty ? "无账号" : "有账号") / \(hasPassword ? "有密码" : "无密码")",
                ok: !s.sourceUsername.isEmpty && hasPassword),
            Row(label: "上次成功同步", value: s.lastSync.map(fmt) ?? "从未", ok: s.lastSync.map { Date().timeIntervalSince($0) < 86_400 }),
            Row(label: "最近结果", value: s.lastSyncMessage ?? "—", ok: s.syncState.map { $0 == .ok }),
            Row(label: "已有排班", value: "\(store.schedule.count) 天，今天：\(today)", ok: !store.schedule.isEmpty),
            Row(label: "数据接口", value: s.apiSignature.map { "已识别：\($0.split(separator: "/").last.map(String.init) ?? $0)" }
                ?? "未识别（读网页内容，只有本周）", ok: s.apiSignature != nil),
            Row(label: "排班最远到", value: store.schedule.keys.max()?.dateText ?? "—", ok: nil),
            Row(label: "上次成功结果", value: s.lastSuccessMessage ?? "—", ok: nil),
            Row(label: "全员排班", value: rosterSummary, ok: !store.roster.isEmpty),
            Row(label: "节假日安排", value: ChinaHolidays.knownYears.contains(DayKey.today.year)
                ? "已有 \(DayKey.today.year) 年" : "缺 \(DayKey.today.year) 年的法定节假日，工作量统计会把假期算成工作日，请更新 App",
                ok: ChinaHolidays.knownYears.contains(DayKey.today.year)),
        ]

        let authText: (String, Bool) = {
            switch auth {
            case .authorized, .provisional, .ephemeral: return ("已允许", true)
            case .denied: return ("已关闭（设置 › 通知 › 值班提醒）", false)
            default: return ("未询问", false)
            }
        }()
        let hasPendingWeekly = !store.workBuddy.myPendingWeeklyWorks().isEmpty
        let todayKey = DayKey.today
        let todayPendingTasks = store.taskEntries(on: todayKey).filter { !store.isTaskDone($0, on: todayKey) }.count
        let todayTaskFire = todayKey.date(calendar: .app,
                                          hour: s.taskDeadlineReminderTime.hour,
                                          minute: s.taskDeadlineReminderTime.minute)
        let expectsTodayTaskReminder = s.taskDeadlineReminder && store.role != .manager && todayPendingTasks > 0 && todayTaskFire > Date()
        let taskDeadlineValue: String = {
            guard s.taskDeadlineReminder else { return "关" }
            if let err = store.taskDeadlineLastError {
                return "登记异常：\(err)"
            }
            if let nextFire = otherReminders.taskDeadline {
                return fmt(nextFire)
            }
            if expectsTodayTaskReminder {
                return "今日有 \(todayPendingTasks) 项未完，但系统未登记（\(s.taskDeadlineReminderTime.text)）"
            }
            return "开（每日 \(s.taskDeadlineReminderTime.text)，有未完待办自动登记）"
        }()
        let taskDeadlineOK: Bool? = {
            guard s.taskDeadlineReminder else { return nil }
            if store.taskDeadlineLastError != nil || (expectsTodayTaskReminder && otherReminders.taskDeadline == nil) {
                return false
            }
            return otherReminders.taskDeadline != nil ? true : nil
        }()
        let reminderRows = [
            Row(label: "通知权限", value: authText.0, ok: authText.1),
            Row(label: "已登记排班提醒", value: "\(pending) 条", ok: pending > 0),
            Row(label: "下一条排班提醒", value: next.map { "\(fmt($0.date)) \($0.title)" } ?? "无", ok: next != nil),
            Row(label: "数传计划提醒", value: s.passPlanReminder
                ? (otherReminders.plan.map(fmt) ?? "已开启，但系统未登记") : "关",
                ok: s.passPlanReminder ? otherReminders.plan != nil : nil),
            Row(label: "未完成任务提醒", value: taskDeadlineValue, ok: taskDeadlineOK),
            Row(label: "WorkBuddy 工作提醒", value: s.meetingMineReminder && hasPendingWeekly
                ? (otherReminders.meeting.map(fmt) ?? "已开启，但系统未登记") : "关或暂无待办",
                ok: s.meetingMineReminder && hasPendingWeekly
                    ? otherReminders.meeting != nil : nil),
            Row(label: "语音播报", value: s.voiceEnabled ? "开" : "关", ok: nil),
            Row(label: "网站一般排班时间", value: PublishPattern.describe(s.publishTimes, calendar: .app) ?? "还在学（发现新排班 \(s.publishTimes.count) 次）",
                ok: nil),
            Row(label: "排班变动记录", value: "\(store.rosterLog.count) 条", ok: nil),
            Row(label: "网站改版自检", value: s.syncHealthWarning ?? "正常（已记 \(s.syncHealth.values.map(\.count).reduce(0, +)) 次）",
                ok: s.syncHealthWarning == nil),
            Row(label: "同步到日历", value: s.calendarSync
                    ? (!CalendarSync.authorized ? "开，但没有日历权限" : (CalendarSync.lastError ?? "开"))
                    : "关",
                ok: s.calendarSync ? (CalendarSync.authorized && CalendarSync.lastError == nil) : nil),
        ]

        let widgetRows = [
            Row(label: "小组件数据", value: widget.map { "\($0.days.count) 天，更新于 \(fmt($0.updated))" } ?? "读不到（App Group 未生效）",
                ok: widget != nil),
            Row(label: "App Group", value: WidgetStore.groupID, ok: nil),
            Row(label: "当前图标", value: app.alternateIconName ?? "Yong（固定品牌图标）", ok: app.alternateIconName == nil),
        ]

        var weChatRows = [Row(label: "微信推送", value: s.weChatEnabled ? "开" : "关", ok: nil)]
        if s.weChatEnabled {
            weChatRows.append(Row(label: "token", value: hasToken ? "已填写" : "未填写", ok: hasToken))
            weChatRows.append(Row(label: "最近结果", value: s.weChatMessage ?? "—",
                                  ok: s.weChatMessage.map { !$0.contains("失败") }))
        }

        // 后台同步到底有没有跑：系统多久唤醒一次、最近每次同步的结果
        let dayAgo = Date().addingTimeInterval(-86_400)
        let backgroundRuns = store.records.syncLog.filter { $0.date > dayAgo && ($0.source.hasPrefix("后台") || $0.source.hasPrefix("快捷指令")) }
        var logRows = [
            Row(label: "上次后台唤醒", value: s.lastBackgroundWake.map(fmt) ?? "从未",
                ok: s.lastBackgroundWake.map { Date().timeIntervalSince($0) < 6 * 3600 }),
            Row(label: "24 小时内后台/快捷指令同步", value: "\(backgroundRuns.count) 次", ok: !backgroundRuns.isEmpty),
        ]
        logRows += store.records.syncLog.prefix(15).map { e in
            Row(label: "\(e.date.formatted(date: .numeric, time: .shortened)) \(e.source)",
                value: "\(e.message.isEmpty ? (e.ok ? "成功" : "失败") : e.message)（\(e.seconds) 秒）", ok: e.ok)
        }

        sections = [
            Section(title: "App", rows: appRows),
            Section(title: "排班同步", rows: syncRows),
            Section(title: "最近同步记录（新的在前）", rows: logRows),
            Section(title: "提醒", rows: reminderRows),
            Section(title: "小组件 / 图标", rows: widgetRows),
            Section(title: "微信", rows: weChatRows),
        ]
        copied = false
    }
}
