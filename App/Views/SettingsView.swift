import AVFoundation
import SwiftUI
import UserNotifications
import WidgetKit

struct SettingsView: View {
    @AppStorage(WidgetStore.lockDetailsKey, store: UserDefaults(suiteName: WidgetStore.groupID))
    private var showLockDetails = false
    var onReturnHome: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @StateObject private var wumindBilling = WuMindBillingSliceObserver()
    @StateObject private var wumindRouting = WuMindRoutingSliceObserver()
    private var wumind: WuMindStore { WuMindStore.shared }
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("launcher.showLiveStatus") private var showLauncherLiveStatus = true
    @State private var aliasText = ""
    /// 用户在这页真的改过名字 / 密码才存（页面里的值可能是旧的，别写回去）
    @State private var aliasEdited = false
    @State private var passwordOrigin: String?
    @State private var passwordEdited = false
    @State private var showWhatsNew = false
    @State private var password = ""
    @State private var pushToken = ""
    @State private var sendingWeChatTest = false
    @State private var showingWebLogin = false
    @State private var showingExternalAuth = false
    private enum WuMindDestination: Hashable, Identifiable {
        case settings, wallet, projects, schedules, sync, customizations, github, models
        case key(WuMindProvider, AICompatibleChatService?)
        case tool(WuMindWorkspaceView.ToolboxDestination)
        var id: Self { self }
    }
    @State private var wuMindDestination: WuMindDestination?
    @State private var nextWuMindDestination: WuMindDestination?
    @State private var confirmClear = false
    @State private var authStatus: UNAuthorizationStatus = .notDetermined
    @State private var pendingCount = 0
    @State private var calendarMessage: String?
    @State private var syncingName = false

    var body: some View {
        NavigationStack {
            Form {
                // 1. 排班身份与同步（核心高频入口直达一层）
                Section {
                    NavigationLink { DutyAccessSummary() } label: {
                        DutySettingsStatus()
                    }
                    .accessibilityIdentifier("settings.duty.status")
                }
                Section("账号与权限") {
                    NavigationLink { RoleView() } label: {
                        row("身份", icon: store.role.symbol, detail: store.role.title)
                    }
                    .accessibilityIdentifier("settings.role")
                }
                Section("数据与同步") {
                    NavigationLink {
                        Form {
                            Section {
                                DutySecondaryBanner(title: "账号与排班同步",
                                                    subtitle: "核对排班系统、登录状态与姓名。",
                                                    icon: "arrow.triangle.2.circlepath",
                                                    color: DS.Palette.accent,
                                                    badge: syncSummary)
                            }
                            sourceSection
                            nameSection
                        }
                        .appList()
                        .scrollDismissesKeyboard(.interactively)
                        .navigationTitle("账号与同步")
                        .navigationBarTitleDisplayMode(.inline)
                        .fullScreenCover(isPresented: $showingWebLogin) { WebLoginView() }
                    } label: {
                        row("账号与同步", icon: "arrow.triangle.2.circlepath", detail: syncSummary)
                    }
                    .accessibilityIdentifier("settings.rosterAccount")

                    NavigationLink {
                        AutomationGuideView()
                    } label: {
                        row("自动同步向导", icon: "wand.and.stars",
                            detail: store.automationLooksMissing ? "未设置" : "已在运行")
                    }

                    Button {
                        UserDefaults.standard.set(true, forKey: "onboardingReopenedFromSettings")
                        store.settings.onboardingDone = false
                    } label: {
                        row("设置向导", icon: "wand.and.rays", detail: "分步引导")
                    }
                    .foregroundStyle(.primary)
                }

                // 2. 提醒、推送与外观
                Section("通知与提醒") {
                    NavigationLink {
                        Form {
                            Section {
                                DutySecondaryBanner(title: "提醒与系统日历",
                                                    subtitle: "管理早晚班次推送、语音播报、排班变动通知及日历写入。",
                                                    icon: "bell.badge.fill",
                                                    color: .orange,
                                                    badge: reminderSummary)
                            }
                            Section {
                                NavigationLink { DutyMonitorView() } label: {
                                    Label("遥测异常提醒", systemImage: "waveform.path.ecg")
                                }
                                .accessibilityIdentifier("settings.monitor")
                                #if DEBUG || DUTY_CLOUD_TESTING
                                NavigationLink { DutyPushView() } label: {
                                    Label("后台异常推送", systemImage: "bell.badge")
                                }.accessibilityIdentifier("settings.duty.push")
                                #endif
                            }
                            reminderSection
                            changesSection
                            calendarSection
                        }
                        .appList()
                        .navigationTitle("提醒")
                        .navigationBarTitleDisplayMode(.inline)
                        .task(id: reminderStatusKey) { await refreshStatus() }
                    } label: {
                        row("提醒与日历", icon: "bell", detail: reminderSummary)
                    }
                    .accessibilityIdentifier("settings.reminders")
                    if store.role != .manager {
                        NavigationLink { DutyReminderAuditView() } label: {
                            row("未来七天提醒核对", icon: "bell.badge", detail: "查漏项、重复和过期提醒")
                        }
                        .accessibilityIdentifier("settings.duty.audit")
                    }

                    NavigationLink {
                        Form {
                            Section {
                                DutySecondaryBanner(title: "微信定时推送（PushPlus）",
                                                    subtitle: "将每日班次、排班变动与周报同步推送到微信。",
                                                    icon: "message.fill",
                                                    color: DS.Palette.success,
                                                    badge: store.settings.weChatEnabled ? "已开启" : "未开启")
                            }
                            weChatSection
                        }
                        .appList()
                        .navigationTitle("微信推送")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        row("微信推送", icon: "message", detail: store.settings.weChatEnabled ? "已开启" : "未开启")
                    }

                }
                Section("外观与布局") {
                    NavigationLink { TodayLayoutView() } label: {
                        row("首页卡片", icon: "square.grid.2x2", detail: "七天优先、工作台优先或自定义")
                    }.accessibilityIdentifier("settings.duty.layout")
                    NavigationLink {
                        Form {
                            Section {
                                DutySecondaryBanner(title: "外观与启动偏好",
                                                    subtitle: "调整深浅外观、主题色、启动工作区与首页卡片顺序。",
                                                    icon: "paintpalette.fill",
                                                    color: .purple,
                                                    badge: store.settings.appearance.title)
                            }
                            displaySection
                        }
                        .appList()
                        .navigationTitle("外观与显示")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        row("外观与显示", icon: "paintpalette",
                            detail: store.settings.appearance == .system && store.settings.accentTheme == .system
                                ? "跟随系统" : "\(store.settings.appearance.title) · \(store.settings.accentTheme.title)")
                    }
                    .accessibilityIdentifier("settings.appearance")
                }

                // 3. 值班数据与工具
                Section("诊断与恢复") {
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        row("自检与诊断", icon: "stethoscope", detail: store.settings.syncState?.isFailure == true ? "同步异常" : "连接排查")
                    }
                    .accessibilityIdentifier("settings.diagnostics")

                    NavigationLink {
                        GroupNotesView()
                    } label: {
                        row("各组工作内容", icon: "list.bullet.rectangle", detail: groupNotesSummary)
                    }
                    NavigationLink {
                        SiteNoticesView()
                    } label: {
                        let unread = store.unreadNewNotices.count
                        row("网站公告", icon: "pin",
                            detail: unread > 0 ? "\(unread) 条未读" : (store.settings.siteNotices.isEmpty ? "未读到" : "\(store.settings.siteNotices.count) 条"))
                    }
                    NavigationLink {
                        SwapLedgerView()
                    } label: {
                        row("换班账本", icon: "book.closed", detail: ledgerSummary)
                    }
                    if store.role != .manager && !AppAccountManager.shared.isExternalRestricted {
                        NavigationLink { DutyDeviceView() } label: {
                            row("跨设备清单", icon: "ipad.and.iphone", detail: "加密传送")
                        }
                        .accessibilityIdentifier("settings.duty.device")
                    }
                    NavigationLink {
                        BackupView()
                    } label: {
                        row("备份与恢复", icon: "externaldrive", detail: backupSummary)
                    }
                    if store.canEdit {
                        NavigationLink {
                            adminToolsPage
                        } label: {
                            row("管理员工具", icon: "wrench.and.screwdriver", detail: "节假日 / 导入 / 排查")
                        }
                        .accessibilityIdentifier("settings.dutySpecific")
                    }
                }

                // 4. WuMind 与账号通道
                Section("Yong 与账号") {
                    NavigationLink {
                        YongIdentityView()
                    } label: {
                        row("账号与数据", icon: "person.badge.shield.checkmark", detail: "设备、归属与恢复")
                    }
                    .accessibilityIdentifier("settings.identity.data")
                    Button {
                        wuMindDestination = .settings
                    } label: {
                        row("WuMind 设置、模型与钱包", icon: "sparkles",
                            detail: wumindRouting.selectedModelID)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("settings.wumindPreferences")

                    Button {
                        showingExternalAuth = true
                    } label: {
                        row("外部人员登录", icon: "person.badge.shield.checkmark",
                            detail: AppAccountManager.shared.accessRole.displayTitle)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("settings.externalAuth")

                    // 商业计费管理严格仅对管理员可见
                    if store.canEdit {
                        NavigationLink {
                            WuMindAdminBillingView()
                        } label: {
                            row("商业计费管理", icon: "creditcard.and.123",
                                detail: wumindRouting.hasGatewayURL ? "用户 · 1.50×定价 · 网关" : "管理员专属")
                        }
                        .accessibilityIdentifier("settings.wumindAdmin")
                    }
                }

                // 5. 帮助与诊断
                Section("帮助与工具") {
                    Button { showWhatsNew = true } label: {
                        row("这次更新了什么", icon: "sparkles", detail: WhatsNew.id)
                    }
                    .foregroundStyle(.primary)
                    .sheet(isPresented: $showWhatsNew) { WhatsNewView() }

                    NavigationLink {
                        AllFeaturesView()
                    } label: {
                        row("全部功能", icon: "square.grid.2x2", detail: "快速查找")
                    }
                    .accessibilityIdentifier("settings.duty.directory")
                    NavigationLink {
                        RulesExplainView()
                    } label: {
                        row("规则说明", icon: "text.book.closed", detail: "工作量与换班")
                    }

                }
            }
            .appList()
            .navigationTitle("设置")
            .observeTabRootNavigationDepth(tabID: "settings")
            .toolbar {
                if let onReturnHome {
                    ToolbarItem(placement: .navigationBarLeading) {
                        WorkspaceHomeButton(action: onReturnHome)
                    }
                }
            }
            .onAppear {
                aliasText = store.settings.aliases.joined(separator: ", ")
                password = Keychain.dutyPassword(for: store.settings.sourceURL) ?? ""
                pushToken = Keychain.get(.pushPlusToken) ?? ""
            }
            .task(id: scenePhase) { await refreshStatus() }
            .sheet(isPresented: $showingExternalAuth) {
                ExternalAuthView()
            }
            .sheet(item: $wuMindDestination, onDismiss: {
                if let next = nextWuMindDestination {
                    nextWuMindDestination = nil
                    wuMindDestination = next
                }
            }) { destination in
                wuMindSheet(destination)
            }
        }
    }

    private var reminderStatusKey: String {
        let s = store.settings
        return "\(scenePhase)-\(s.morningEnabled)-\(s.morning.hour):\(s.morning.minute)-\(s.eveningEnabled)-\(s.evening.hour):\(s.evening.minute)-\(s.taskDeadlineReminder)-\(s.taskDeadlineReminderTime.hour):\(s.taskDeadlineReminderTime.minute)-\(s.remindUnassigned)-\(s.weeklyPreview)-\(s.dutyLeadMinutes)-\(store.dataRevision)"
    }

    private func openWuMindSheet(_ destination: WuMindDestination) {
        nextWuMindDestination = destination
        wuMindDestination = nil
    }

    @ViewBuilder
    private func wuMindSheet(_ destination: WuMindDestination) -> some View {
        switch destination {
        case .settings:
            WuMindSettingsSheet(
                store: wumind, onOpenWallet: { openWuMindSheet(.wallet) },
                onOpenCustomizations: { openWuMindSheet(.customizations) },
                onOpenProjects: { openWuMindSheet(.projects) }, onOpenSchedules: { openWuMindSheet(.schedules) },
                onOpenModelHub: { openWuMindSheet(.models) }, onOpenSync: { openWuMindSheet(.sync) }
            )
        case .wallet: WuMindWalletSheet(store: wumind)
        case .projects: WuMindProjectsSheet(store: wumind)
        case .schedules: WuMindSchedulesSheet(store: wumind)
        case .sync: WuMindSyncSheet(store: wumind)
        case .customizations: WuMindCustomizationsSheet(store: wumind) { openWuMindSheet(.github) }
        case .github: WuMindGitHubSheet(store: wumind)
        case .models:
            WuMindModelHubSheet(store: wumind, onEditKey: { openWuMindSheet(.key($0, $1)) },
                                onOpenTool: { openWuMindSheet(.tool($0)) }, onOpenWallet: { openWuMindSheet(.wallet) })
        case .key(let provider, let service):
            if provider == .deepSeek {
                DeepSeekPlanKeyView { if wumind.channel == .ownAPI { wumind.selectProvider(.deepSeek) } }
            } else if let api = provider.multiProvider {
                ProviderKeyView(provider: api, initialService: service) { configured in
                    if configured && wumind.channel == .ownAPI { wumind.selectProvider(provider) }
                    if !configured { wumind.cachedModels[provider] = [] }
                    wumind.objectWillChange.send()
                }
            }
        case .tool(let tool):
            NavigationStack { tool.page }
        }
    }

    /// 管理员工具专页：仅保留管理员维护工具（非管理员入口均在设置首页直达，不再重复堆叠）
    private var adminToolsPage: some View {
        Form {
            Section("值班管理员工具") {
                NavigationLink {
                    HolidaysView()
                } label: {
                    row("法定节假日", icon: "calendar.badge.exclamationmark",
                        detail: ChinaHolidays.knownYears.sorted().map(String.init).joined(separator: "、"))
                }
                NavigationLink {
                    ImportView()
                } label: {
                    row("导入排班表", icon: "square.and.arrow.down", detail: "粘贴 / 文件")
                }
                NavigationLink {
                    APIFieldsView()
                } label: {
                    row("接口字段查看", icon: "tablecells", detail: store.apiFields.isEmpty ? "同步后可看" : "\(store.apiFields.count) 张表")
                }
                NavigationLink {
                    SiteCodeFinderView()
                } label: {
                    row("查找网页排班代码", icon: "doc.text.magnifyingglass", detail: "仅本机排查")
                }
                Button("清空所有排班", role: .destructive) { confirmClear = true }
            }
        }
        .appList()
        .navigationTitle("管理员工具")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("确定清空所有排班吗？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { store.clearSchedule() }
        }
    }

    /// 名字：用户改过才存
    private func commitAliases() {
        guard aliasEdited else { return }
        let names = Self.names(in: aliasText)
        if names != store.settings.aliases { store.settings.aliases = names }
        aliasEdited = false
    }

    /// 密码：用户改过才写钥匙串；改了密码，允许重新自动登录
    private func commitPassword() {
        guard passwordEdited, passwordOrigin == DutySite.origin(store.settings.sourceURL), password != (Keychain.dutyPassword(for: store.settings.sourceURL) ?? "") else { return }
        Keychain.setDutyPassword(password, for: store.settings.sourceURL)
        store.settings.loginExpiredNotified = false
        passwordEdited = false
    }

    /// 统一的单色玻璃图标 + 标题 + 右边的状态
    private func row(_ title: String, icon: String, detail: String) -> some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: icon)
                .font(.body.weight(.medium)).foregroundStyle(DutyInk.link)
                .frame(width: 36, height: 36)
                .background(DutyInk.link.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(DS.Font.body)
                if !detail.isEmpty {
                    Text(detail).font(DS.Font.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .padding(.vertical, DS.Space.xxs)
    }


    private var backupSummary: String {
        if store.settings.backupFolderBookmark == nil { return "未设置自动备份 · 换机前可先试读" }
        guard let last = store.settings.lastAutoBackup else { return "已选文件夹 · 暂无自动备份记录" }
        return "上次自动备份 " + last.formatted(date: .numeric, time: .shortened)
    }

    private var syncSummary: String {
        if store.settings.sourceURL.isEmpty { return "未设置" }
        if store.pendingScheduleReview != nil { return "有新排班待核对" }
        if store.isSyncing { return "正在同步" }
        let failed = store.settings.syncState?.isFailure == true
        guard let last = store.settings.lastSync else { return failed ? "同步失败" : "未同步" }
        let date = last.formatted(date: Calendar.app.isDate(last, inSameDayAs: Date()) ? .omitted : .numeric,
                                  time: .shortened)
        return (failed ? "失败 · 上次成功 " : "已同步 ") + date
    }

    private var ledgerSummary: String {
        let open = SwapLedger.balances(store.settings.swapRecords).filter { $0.value != 0 }
        return open.isEmpty ? "两清" : "\(open.count) 人没还清"
    }

    private var groupNotesSummary: String {
        if let date = store.settings.lastDesktopNotesFetch, !store.settings.desktopGroupNotes.isEmpty {
            return "电脑版 · " + date.formatted(date: .numeric, time: .shortened)
        }
        return store.settings.manualGroupNotes.isEmpty ? "未读到" : "自己填写"
    }

    private var reminderSummary: String {
        let s = store.settings
        let times = [
            s.morningEnabled ? s.morning.text : nil,
            s.taskDeadlineReminder ? s.taskDeadlineReminderTime.text : nil,
            s.eveningEnabled ? s.evening.text : nil
        ].compactMap { $0 }
        return times.isEmpty ? "已关闭" : times.joined(separator: " / ")
    }

    private var displaySection: some View {
        Section {
            NavigationLink {
                TodayLayoutView()
            } label: {
                Label("今天页的卡片", systemImage: "rectangle.stack")
            }
            if store.canEdit {
                NavigationLink {
                    ShiftTypesView()
                } label: {
                    Label("班次类型与颜色", systemImage: "paintpalette")
                }
            }
            Toggle("长按首页入口显示状态", isOn: $showLauncherLiveStatus)
                .accessibilityIdentifier("settings.launcherLiveStatus")
            Picker("启动默认工作区", selection: $store.settings.defaultLaunchWorkspace) {
                Text("工作区首页").tag("home")
                Text("值班").tag("duty")
                Text("WuMind").tag("wumind")
                Text("游戏").tag("games")
            }
            .accessibilityIdentifier("settings.defaultLaunchWorkspace")
            Picker("外观", selection: $store.settings.appearance) {
                ForEach(Appearance.allCases) { Text($0.title).tag($0) }
            }
            VStack(alignment: .leading, spacing: DS.Space.s) {
                HStack {
                    Text("主题色")
                    Spacer()
                    Text(store.settings.accentTheme.title).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.s) {
                        ForEach(AccentTheme.allCases) { theme in
                            Button {
                                Haptics.select()
                                withAnimation(DS.Motion.spring) { store.settings.accentTheme = theme }
                            } label: {
                                ZStack {
                                    Circle().fill(theme.color).frame(width: 34, height: 34)
                                    if theme == .system {
                                        Image(systemName: "iphone").font(.caption.bold()).foregroundStyle(.white)
                                    }
                                    if store.settings.accentTheme == theme {
                                        Circle().strokeBorder(theme.color, lineWidth: 2).frame(width: 44, height: 44)
                                    }
                                }
                                .frame(width: 46, height: 46)
                            }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel(theme.title)
                        }
                    }
                }
            }
            .padding(.vertical, DS.Space.xxs)
        } footer: {
            Text("长按首页的 WuMind 可直接打开游戏。")
        }
    }

    private var calendarSection: some View {
        Section {
            Toggle("同步到 iPhone 日历", isOn: Binding(
                get: { store.settings.calendarSync },
                set: { on in
                    // 演示的虚构排班不写进手机日历
                    guard !AppStore.isDemo else { store.settings.calendarSync = on; return }
                    Task {
                        if on {
                            guard await CalendarSync.requestAccess() else {
                                calendarMessage = "没有日历权限：请到「设置 › 隐私与安全性 › 日历 › 值班提醒」选「完全访问」"
                                return
                            }
                            calendarMessage = nil
                            store.settings.calendarSync = true
                            CalendarSync.sync(store.mySchedule, matcher: store.matcher)
                            calendarMessage = CalendarSync.lastError
                        } else {
                            store.settings.calendarSync = false
                            CalendarSync.removeRecentManagedEvents()
                            calendarMessage = CalendarSync.lastError
                        }
                    }
                }))
            if let error = CalendarSync.lastError, error != calendarMessage {
                AppErrorBannerCard(message: error)
            }
            if let calendarMessage {
                AppErrorBannerCard(message: calendarMessage)
            }
        } footer: {
            Text(store.settings.calendarSync
                 ? "关闭同步会清理过去两周至未来两个月内由本版生成的排班。已有日历、旧版排班和其他日程会保留。"
                 : "排班会写入系统的「值班提醒」日历，在 Apple Watch 上也可查看。升级后可能同时显示旧版排班。")
        }
    }

    private static func names(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",，、/;；\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var nameSection: some View {
        Section {
            TextField("例如：张三, zhangsan", text: $aliasText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                // 每次进来显示最新的名字（可能在今天页、同步时换过）
                .onAppear {
                    aliasText = store.settings.aliases.joined(separator: ", ")
                    aliasEdited = false
                }
                .onChange(of: aliasText) { text in
                    if Self.names(in: text) != store.settings.aliases { aliasEdited = true }
                }
                // 停手一秒再存（不是每打一个字就存一次、重排一次提醒）
                .task(id: aliasText) {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    commitAliases()
                }
                .onDisappear { commitAliases() }
                // 在别处（首次设置、今天页「我是谁」）换了人：这里跟着显示新名字，不把旧名字写回去
                .onChange(of: store.settings.aliases) { names in
                    if Self.names(in: aliasText) != names { aliasText = names.joined(separator: ", ") }
                }
            NavigationLink {
                WhoAmIView { aliasText = $0 }
            } label: {
                Label("从全员名单里选我是谁", systemImage: "person.crop.circle.badge.checkmark")
            }
            Button {
                syncingName = true
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                commitAliases()
                commitPassword()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    commitAliases()
                    let ok = await store.sync(userInitiated: true, source: "改名字后同步")
                    syncingName = false
                    ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"), style: ok ? .success : .error)
                }
            } label: {
                HStack {
                    Label("用这个名字同步", systemImage: "arrow.triangle.2.circlepath")
                    if syncingName || store.isSyncing { Spacer(); DSSpinner() }
                }
            }
            .disabled(!store.canSync || syncingName || store.isSyncing || Self.names(in: aliasText).isEmpty)
            if let me = store.myRosterName {
                Label("全员排班里认出你是：\(me)", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.footnote)
            } else if !store.settings.aliases.isEmpty && !store.roster.isEmpty {
                Label("全员排班里还没找到这个名字：检查写法，或者从名单里选", systemImage: "questionmark.circle")
                    .foregroundStyle(DS.Palette.warning).font(.footnote)
            }
        } header: {
            Text("我的名字")
        } footer: {
            Text("谁用这个 App，就把名字设成谁：多人排班表里用这些名字找到你，多个写法用逗号分开（中文名、拼音、工号都可以）。改完点「用这个名字同步」，提醒、统计、预测都会换成这个人的。")
        }
    }

    /// 排班变了、公告变了、快轮到我：所有「有变化就告诉我」的开关放在一起
    private var changesSection: some View {
        Section {
            Toggle("我的排班有变动时通知我", isOn: $store.settings.notifyChanges)
            Toggle("收藏的同事排班变了也通知我", isOn: $store.settings.notifyFavorites)
            Toggle("全员排班有变动也提醒我", isOn: $store.settings.notifyAllChanges)
            Toggle("网站没排、推算快轮到我值遥测时提前说", isOn: $store.settings.dutyHeadsUp)
        } header: {
            Text("有变化时通知")
        } footer: {
            Text("网站公告出现新内容、网站标了你该休没休，都会直接通知你。")
        }
    }

    @ViewBuilder
    private var reminderSection: some View {
        Section("每日提醒") {
            if authStatus == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    Label("通知已关闭，打开系统设置", systemImage: "bell.slash")
                }
            }
            Toggle("早上提醒今天的班", isOn: $store.settings.morningEnabled)
            if store.settings.morningEnabled {
                DatePicker("早上提醒时间", selection: time(\.morning), displayedComponents: .hourAndMinute)
            }
            Toggle("晚上提醒明天的班", isOn: $store.settings.eveningEnabled)
            if store.settings.eveningEnabled {
                DatePicker("晚上提醒时间", selection: time(\.evening), displayedComponents: .hourAndMinute)
            }
            Toggle("每日未完成任务自动提醒", isOn: taskDeadlineReminderBinding)
            if store.settings.taskDeadlineReminder {
                DatePicker("未完成任务提醒时间", selection: time(\.taskDeadlineReminderTime), displayedComponents: .hourAndMinute)
                Toggle("未点完成 5 分钟后二次提醒", isOn: $store.settings.taskDeadlineFollowUp)
                Text(taskDeadlineStatusSummary)
                    .font(.caption)
                    .foregroundStyle(taskDeadlineStatusHasWarning ? DS.Palette.warning : .secondary)
            }
            Toggle("网站排了班但没给我排的日子也提醒", isOn: $store.settings.remindUnassigned)
        }
        Section {
            DatePicker("遥测接班时间", selection: time(\.dutyStart), displayedComponents: .hourAndMinute)
            Picker("接遥测前提醒", selection: $store.settings.dutyLeadMinutes) {
                Text("不提醒").tag(0)
                Text("提前 30 分钟").tag(30)
                Text("提前 1 小时").tag(60)
                Text("提前 2 小时").tag(120)
                Text("前一天晚上").tag(12 * 60)
            }
            Toggle("值遥测的提醒穿透勿扰", isOn: $store.settings.dutyTimeSensitive)
            if DutyAlarms.isSupported {
                Toggle("值遥测那天早上响闹钟", isOn: dutyAlarmBinding)
                if store.settings.dutyAlarm {
                    DatePicker("闹钟时间", selection: time(\.dutyAlarmTime), displayedComponents: .hourAndMinute)
                }
            }
            Toggle("值遥测时锁屏显示倒计时", isOn: $store.settings.liveActivity)
            Toggle(isOn: $showLockDetails) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("锁屏显示详细内容")
                    Text("显示班组、同事姓名、任务和作品名。小组件和实时活动下次刷新时生效。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .onChange(of: showLockDetails) { _ in WidgetCenter.shared.reloadAllTimelines() }
        } header: {
            Text("接班提醒")
        } footer: {
            Text(DutyAlarms.isSupported
                 ? "时效性通知可在专注模式中单独关闭。闹钟可提前登记两周，静音时也会响，需手动关闭。"
                 : "时效性通知可在专注模式中单独关闭。")
        }
        Section("每周提醒") {
            Toggle("周日晚上预告下周安排", isOn: $store.settings.weeklyPreview)
            Toggle("每周一发一条我的一周小结", isOn: $store.settings.personalWeekly)
        }
        Section {
            Toggle("到点语音播报", isOn: $store.settings.voiceEnabled)
                .accessibilityIdentifier("settings.reminders.voiceEnabled")
            if store.settings.voiceEnabled {
                NavigationLink {
                    VoicePickerView()
                } label: {
                    LabeledContent("播报声音", value: VoiceSound.currentVoice.map { "\($0.name)（\(VoiceSound.qualityText($0))）" } ?? "系统默认")
                }
                .accessibilityIdentifier("settings.reminders.voicePicker")
                Button("试听") {
                    VoiceSound.speakNow(VoicePickerView.sample(store))
                }
            }
        } header: {
            Text("播报")
        } footer: {
            if store.settings.voiceEnabled {
                Text("语音使用通知铃声。静音或专注模式可能让播报无声。")
            }
        }
        Section {
            LabeledContent("已登记提醒", value: "\(pendingCount) 条")
            Button("发送一条测试通知") {
                Task {
                    await NotificationService.requestAuthorization()
                    let today = DayKey.today
                    let name = ShiftDisplay.resolved(raw: store.shift(on: today), covered: store.isCovered(today), matcher: store.matcher)
                    await NotificationService.sendTest(title: "\(name.map { $0.emoji + " " } ?? "")今天：\(name?.name ?? "无分工")",
                                                       body: "这是一条测试通知，3 秒后出现")
                    await refreshStatus()
                }
            }
        } footer: {
            Text("最多提前登记约 30 天，打开 App 或同步后自动续上。")
        }
    }

    /// 打开闹钟时先要权限；不给就不打开
    private var dutyAlarmBinding: Binding<Bool> {
        Binding(get: { store.settings.dutyAlarm }, set: { on in
            guard on else { store.settings.dutyAlarm = false; return }
            Task {
                if await DutyAlarms.requestPermission() {
                    store.settings.dutyAlarm = true
                } else {
                    ToastCenter.shared.show("没有闹钟权限：在 设置 › 值班提醒 里打开「闹钟」", style: .error)
                }
            }
        })
    }

    private var taskDeadlineReminderBinding: Binding<Bool> {
        Binding(get: { store.settings.taskDeadlineReminder }, set: { on in
            store.settings.taskDeadlineReminder = on
            guard on else { return }
            Task {
                let current = await NotificationService.authorizationStatus()
                if current == .notDetermined {
                    _ = await NotificationService.requestAuthorization()
                }
                await store.scheduleTaskDeadlineReminder()
                await refreshStatus()
            }
        })
    }

    private var taskDeadlineStatusHasWarning: Bool {
        authStatus == .denied || store.isTaskDeadlineNotificationDenied || store.taskDeadlineLastError != nil
    }

    private var taskDeadlineStatusSummary: String {
        if authStatus == .denied || store.isTaskDeadlineNotificationDenied {
            return "系统通知权限已关闭，请先在系统设置中开启通知"
        }
        if let err = store.taskDeadlineLastError {
            return "登记异常：\(err)"
        }
        if store.role == .manager {
            return "当前为管理者身份，不触发个人待办提醒"
        }
        let today = DayKey.today
        let todayPendingCount = store.taskEntries(on: today).filter { !store.isTaskDone($0, on: today) }.count
        if let todayFire = store.taskDeadlineTodayTriggerDate {
            return "已登记今日提醒：\(Self.formatReminderDate(todayFire))（当前 \(todayPendingCount) 项未完）"
        }
        if let nextFire = store.taskDeadlineNextTriggerDate {
            if todayPendingCount == 0 {
                return "今日暂无未完待办；下次已登记：\(Self.formatReminderDate(nextFire))"
            }
            return "今日设定时间已过；下次已登记：\(Self.formatReminderDate(nextFire))"
        }
        if todayPendingCount == 0 {
            return "今日及未来 7 天暂无未完待办，有未完事项时自动登记"
        }
        return "今日设定时间已过，明天有未完待办时将自动登记"
    }

    private static func formatReminderDate(_ date: Date) -> String {
        let cal = Calendar.app
        let timeParts = cal.dateComponents([.hour, .minute], from: date)
        let hm = String(format: "%02d:%02d", timeParts.hour ?? 0, timeParts.minute ?? 0)
        if cal.isDateInToday(date) {
            return "今天 \(hm)"
        }
        if cal.isDateInTomorrow(date) {
            return "明天 \(hm)"
        }
        let md = cal.dateComponents([.month, .day], from: date)
        return "\(md.month ?? 0)月\(md.day ?? 0)日 \(hm)"
    }

    private var weChatSection: some View {
        Section {
            Toggle("推送到微信", isOn: $store.settings.weChatEnabled)
            if store.settings.weChatEnabled {
                SecureField("PushPlus token", text: $pushToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: pushToken) { Keychain.set($0.trimmingCharacters(in: .whitespacesAndNewlines), for: .pushPlusToken) }
                Toggle("每天的提醒也发到微信", isOn: $store.settings.weChatDaily)
                Toggle("排班变动也发到微信", isOn: $store.settings.weChatChanges)
                Toggle("同事的排班变动、网站公告也发到微信", isOn: $store.settings.weChatTeam)
                // 月报、管理摘要里都是同事的名字：跟着上面这个开关
                if store.settings.weChatTeam {
                    Toggle("每月 1 号发上个月的工作量月报", isOn: $store.settings.monthlyReport)
                    if store.role != .user {
                        Toggle("每周一发上周的管理摘要", isOn: $store.settings.weeklyDigest)
                    }
                }
                Button {
                    sendingWeChatTest = true
                    Task {
                        let today = DayKey.today
                        let name = ShiftDisplay.resolved(raw: store.shift(on: today), covered: store.isCovered(today), matcher: store.matcher)
                        await store.pushToWeChat(title: "\(name.map { $0.emoji + " " } ?? "")今天：\(name?.name ?? "无分工")",
                                                 content: "这是一条来自「值班提醒」的测试消息", force: true)
                        sendingWeChatTest = false
                        let msg = store.settings.weChatMessage ?? "已尝试发送微信测试消息"
                        let ok = msg.contains("成功") || msg.contains("已发送")
                        ToastCenter.shared.show(msg, style: ok ? .success : .error)
                    }
                } label: {
                    HStack {
                        Text("发送一条测试消息到微信")
                        if sendingWeChatTest { Spacer(); DSSpinner() }
                    }
                }
                .disabled(pushToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sendingWeChatTest)
                if let message = store.settings.weChatMessage {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("微信推送")
        } footer: {
            Text("""
            在电脑或手机浏览器打开 pushplus.plus，用微信扫码登录并关注公众号，复制「一对一推送」里的 token 填到这里。
            排班变动、登录过期会立即发到微信。
            每天准点发微信：打开「快捷指令」App › 自动化 › 新建 › 特定时间（如 7:30，每天，选「立即运行」）› 添加操作，搜索「值班提醒」，选「发送值班提醒到微信」，哪天选「今天」；20:30 再建一个，选「明天」。
            下周预告：周日 20:30 再建一个自动化，同一个操作，哪天选「下周」。
            没设自动化时，App 会在有机会运行时补发，可能比准点晚。
            只发送你自己的分工，不发送网页上的其它内容。
            """)
        }
    }

    private var sourceSection: some View {
        Section {
            Button {
                showingWebLogin = true
            } label: {
                Label("在值班网站登录", systemImage: "globe")
            }
            if DutySite.origin(store.settings.sourceURL) == DutySite.origin(DutySite.defaultAddress) {
                if store.settings.sourceUsername.isEmpty && store.settings.lastSync == nil {
                    Label("首次使用新版值班站请登录，旧站密码不会自动带入。", systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Button("使用新版值班系统") {
                    store.settings.sourceURL = DutySite.defaultAddress
                    store.settings.syncViaWeb = true
                }
            }
            DraftTextField("排班同步地址", value: store.settings.sourceURL) {
                store.settings.sourceURL = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            DraftTextField("值班网站账号", value: store.settings.sourceUsername) {
                store.settings.sourceUsername = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("值班网站密码（保存在钥匙串）", text: $password)
                .onAppear {
                    passwordOrigin = DutySite.origin(store.settings.sourceURL)
                    password = Keychain.dutyPassword(for: store.settings.sourceURL) ?? ""
                    passwordEdited = false
                }
                .onChange(of: store.settings.sourceURL) { source in
                    passwordOrigin = DutySite.origin(source)
                    passwordEdited = false
                    password = Keychain.dutyPassword(for: source) ?? ""
                }
                .onChange(of: password) { value in
                    if value != (Keychain.dutyPassword(for: store.settings.sourceURL) ?? "") { passwordEdited = true }
                }
                // 停手后再写钥匙串；打完马上离开页面也要存上
                .task(id: password) {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard !Task.isCancelled else { return }
                    commitPassword()
                }
                .onDisappear { commitPassword() }
            Toggle("用内置浏览器同步（沿用登录状态）", isOn: $store.settings.syncViaWeb)
            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                commitAliases()
                commitPassword()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    commitAliases()
                    commitPassword()
                    let ok = await store.sync(userInitiated: true)
                    ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"), style: ok ? .success : .error)
                }
            } label: {
                Label(store.isSyncing ? "同步中…" : "立即同步", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!store.canSync || store.isSyncing)
            if let message = store.settings.lastSyncMessage {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("自动同步")
        } footer: {
            Text("在值班网站打开排班页面，点「设为同步地址」。CSV / ICS 订阅可关闭内置浏览器同步。后台同步时间由 iOS 决定，记录可在「自检与诊断」查看。")
        }
    }

    private func time(_ keyPath: WritableKeyPath<AppSettings, ClockTime>) -> Binding<Date> {
        Binding {
            let t = store.settings[keyPath: keyPath]
            return Calendar.app.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: t.hour, minute: t.minute)) ?? Date()
        } set: { date in
            let c = Calendar.app.dateComponents([.hour, .minute], from: date)
            store.settings[keyPath: keyPath] = ClockTime(hour: c.hour ?? 0, minute: c.minute ?? 0)
        }
    }

    private func refreshStatus() async {
        authStatus = await NotificationService.authorizationStatus()
        // 等重新登记完成再统计
        if let pendingTask = store.taskDeadlineTask {
            await pendingTask.value
        } else {
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        await store.refreshTaskDeadlineStatus()
        pendingCount = await NotificationService.pendingCount()
    }
}

struct ShiftTypesView: View {
    @EnvironmentObject private var store: AppStore

    @State private var sample = ""

    var body: some View {
        List {
            Section {
                TextField("试填原始排班，例如 D 或组A", text: $sample)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                if !sample.isEmpty {
                    if let type = ShiftMatcher(types: store.settings.shiftTypes).match(sample) {
                        Label(type.name, systemImage: type.symbol)
                            .foregroundStyle(Color(hex: type.colorHex))
                    } else {
                        Label("没有匹配的班次类型", systemImage: "questionmark.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("试查班次")
            }
            Group {
                Section {
                    ForEach($store.settings.shiftTypes) { $type in
                        NavigationLink {
                            ShiftTypeEditor(type: $type)
                        } label: {
                            HStack {
                                Image(systemName: type.symbol).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color(hex: type.colorHex)).frame(width: 20)
                                AppActionRow {
                                    Text(type.name)
                                    VStack(alignment: .leading, spacing: 2) {
                                        if !type.codes.isEmpty {
                                            Text("代码 · " + type.codes.joined(separator: "、"))
                                        }
                                        if !type.keywords.isEmpty {
                                            Text("关键字 · " + type.keywords.joined(separator: "、"))
                                        }
                                        if type.keywords.isEmpty && type.codes.isEmpty { Text("仅按名称匹配") }
                                    }
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier("settings.shiftType.\(type.id)")
                    }
                    .onDelete { store.settings.shiftTypes.remove(atOffsets: $0) }
                    .onMove { store.settings.shiftTypes.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("排班表里的文字只要包含「关键字」（或完全等于「代码」）就会显示成对应的班次和颜色。")
                }
                Section {
                    Button("添加班次类型") {
                        store.settings.shiftTypes.append(ShiftType(name: "新班次", emoji: "📌", colorHex: "#8E8E93"))
                    }
                    ConfirmButton(title: "恢复默认", message: "自己加的、改过的班次类型都会改回默认。", role: nil) {
                        store.settings.shiftTypes = ShiftType.defaults
                    }
                }
            }
            // 只读时按钮、输入框不能用，但页面照样能滚动（整个列表 disabled 会连滚动都禁掉）
            .disabled(!store.canEdit)
        }
        .scrollDismissesKeyboard(.interactively)
        .appList()
        .adminOnly()
        .navigationTitle("班次类型")
        // 工具栏按钮也只有管理员能用
        .toolbar { EditButton().disabled(!store.canEdit) }
    }
}

private struct ShiftTypeEditor: View {
    @Binding var type: ShiftType

    @State private var sample = ""

    var body: some View {
        Form {
            Section("预览本条规则") {
                Label(type.name.isEmpty ? "未命名班次" : type.name, systemImage: type.symbol)
                    .font(.headline).foregroundStyle(Color(hex: type.colorHex))
                TextField("输入排班原文试匹配", text: $sample)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !sample.isEmpty {
                    let matches = ShiftMatcher(types: [type]).match(sample) != nil
                    Label(matches ? "符合这条规则" : "未匹配这条规则",
                          systemImage: matches ? "checkmark.circle" : "minus.circle")
                        .foregroundStyle(matches ? DS.Palette.success : Color.secondary)
                }
            }
            Section("名称") {
                DraftTextField("名称", value: type.name) { type.name = $0 }
                DraftTextField("图标（emoji）", value: type.emoji) { type.emoji = $0 }
                ColorPicker("颜色", selection: Binding(get: { Color(hex: type.colorHex) },
                                                     set: { type.colorHex = $0.hexString }),
                            supportsOpacity: false)
            }
            Section {
                DraftTextField("例如：白, 早, day", value: type.keywords.joined(separator: ", ")) { type.keywords = Self.split($0) }
            } header: {
                Text("关键字")
            } footer: {
                Text("排班文字包含任意一个就算这个班次。")
            }
            Section {
                DraftTextField("例如：D, A", value: type.codes.joined(separator: ", ")) { type.codes = Self.split($0) }
                    .textInputAutocapitalization(.characters)
            } header: {
                Text("代码")
            } footer: {
                Text("排班文字完全等于其中一个才算，适合 D / N 这样的单字母。")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .appList()
        .navigationTitle(type.name.isEmpty ? "编辑班次" : type.name)
    }

    static func split(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet(charactersIn: ",，、;；"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// 各组工作内容：同步时从网页读到的会自动填上；也可以自己改，改过的优先显示。
struct GroupNotesView: View {
    @EnvironmentObject private var store: AppStore
    @State private var pasting = false
    @State private var pasteText = ""
    @State private var reading = false
    @State private var browsing = false

    private var groups: [String] {
        let fromSchedule = store.schedule.values.flatMap { store.matcher.displayName($0).split(separator: "+").map(String.init) }
            .filter { $0.hasPrefix("组") }
        let all = Set(fromSchedule + ["组A", "组B", "组C", "组D", "组E"])
            .union(store.settings.desktopGroupNotes.keys)
            .union(store.settings.autoGroupNotes.keys)
            .union(store.settings.manualGroupNotes.keys)
        return all.sorted()
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("上次读到", value: store.settings.lastDesktopNotesFetch
                    .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "还没有")
                if let message = store.settings.desktopNotesMessage {
                    LabeledContent("最近结果", value: message)
                }
                if let message = store.settings.desktopRosterMessage {
                    LabeledContent("全员排班", value: message)
                }
                Button {
                    reading = true
                    Task {
                        await store.readDesktopNotesNow()
                        reading = false
                    }
                } label: {
                    HStack {
                        Text("现在从电脑版网页读取")
                        if reading || store.isReadingDesktop { Spacer(); DSSpinner() }
                    }
                }
                .disabled(reading || store.isReadingDesktop || !store.canSync)
                Button("自己打开电脑版网页读取") { browsing = true }
                    .disabled(!store.canSync)
                let historyCount = store.settings.groupNoteHistory.values.reduce(0) { $0 + $1.count }
                NavigationLink {
                    GroupNotesHistoryView()
                } label: {
                    LabeledContent("变更历史与关键词检索", value: historyCount > 0 ? "\(historyCount) 条快照" : "暂无记录")
                }
                if let text = store.desktopPageText {
                    NavigationLink("查看 App 读到的页面内容") {
                        ScrollView {
                            Text(text)
                                .font(.footnote.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                        }
                        .appBackground()
                        .navigationTitle("读到的页面")
                    }
                }
                DraftTextField(SyncService.desktopDutyURL(from: store.settings.sourceURL)?.absoluteString ?? "电脑版「值班查看」网址",
                               value: store.settings.desktopNotesURL) {
                    store.settings.desktopNotesURL = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.footnote)
                    .disabled(!store.canEdit)
            } header: {
                Text("电脑版网页（优先）")
            } footer: {
                Text("下拉刷新「今天」页或点上方按钮都会立即从电脑版「值班查看」更新各组工作内容；打开 App 间隔超过 15 分钟也会自动快刷。每组自动保留最近 30 次实质变更快照。网页上没有的组，才用下面管理员填写的备用内容。")
            }
            ForEach(groups, id: \.self) { group in
                let desktop = store.settings.desktopGroupNotes[group]
                let diffCtx = store.desktopNoteDiffContext(for: group)
                Section {
                    if let desktop {
                        GroupNoteView(text: desktop, previousText: diffCtx.previous, changedAt: diffCtx.changedAt)
                            .textSelection(.enabled)
                    }
                    DraftTextField(desktop == nil ? (store.settings.autoGroupNotes[group] ?? "例如：负责设备巡检和日志记录")
                                                  : "备用：电脑版读不到时显示",
                                   value: store.settings.manualGroupNotes[group] ?? "", axis: .vertical) {
                        let t = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.settings.manualGroupNotes[group] = t.isEmpty ? nil : t
                    }
                        .lineLimit(2...6)
                        .foregroundStyle(desktop == nil ? Color.primary : Color.secondary)
                        .disabled(!store.canEdit)
                } header: {
                    Text(group)
                } footer: {
                    if desktop != nil {
                        Text("来自电脑版网页")
                    } else if store.settings.manualGroupNotes[group] != nil {
                        Text("自己填写（电脑版网页上没读到这个组）")
                    } else if store.settings.autoGroupNotes[group] != nil {
                        Text("从其它页面读到")
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .appList()
        .navigationTitle("各组工作内容")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("一次粘贴") {
                    pasteText = UIPasteboard.general.string ?? ""
                    pasting = true
                }
                // 工具栏按钮也只有管理员能用
                .disabled(!store.canEdit)
            }
        }
        .fullScreenCover(isPresented: $browsing) { DesktopNotesBrowser() }
        .sheet(isPresented: $pasting) {
            NavigationStack {
                let parsed = GroupNotes.fromPaste(pasteText)
                Form {
                    Section {
                        if parsed.isEmpty {
                            Text("尚未识别组别，请核对每组开头的名称。").foregroundStyle(.secondary)
                        } else {
                            LabeledContent("将更新 \(parsed.count) 个组", value: parsed.keys.sorted().joined(separator: "、"))
                            let replaced = parsed.keys.filter { store.settings.manualGroupNotes[$0] != nil }
                            if !replaced.isEmpty {
                                Text("将覆盖手写说明：" + replaced.sorted().joined(separator: "、"))
                                    .font(.footnote).foregroundStyle(DS.Palette.warning)
                            }
                        }
                        TextEditor(text: $pasteText)
                            .frame(minHeight: 180)
                            .accessibilityLabel("各组工作内容")
                    } footer: {
                        Text("每个组用「组A：」开头，下面几行都算这个组的内容，直到下一个「组B：」。会替换这些组现在的说明。")
                    }
                }
                .appList()
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle("粘贴各组工作内容")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { pasting = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            store.settings.manualGroupNotes.merge(parsed) { _, n in n }
                            pasting = false
                        }
                        .disabled(parsed.isEmpty || !store.canEdit)
                    }
                }
            }
        }
        .onDisappear { Task { await store.rescheduleNotifications() } }
    }
}

/// 各组工作内容近 30 次变更历史与关键词回溯（支持按组筛选、搜关键词查看「哪天加的」及高危变动标红）。
struct GroupNotesHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @State private var selectedGroup: String? = nil
    @State private var onlyHighPriority = false
    @State private var query = ""

    private var availableGroups: [String] {
        store.settings.groupNoteHistory.keys.sorted()
    }

    private var snapshots: [GroupNoteSnapshot] {
        GroupNotes.searchHistory(store.settings.groupNoteHistory, query: query).filter { snap in
            if let selectedGroup, snap.group != selectedGroup { return false }
            if onlyHighPriority && snap.severity != .highPriority { return false }
            return true
        }
    }

    var body: some View {
        let items = snapshots
        List {
            if !store.settings.groupNoteHistory.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(title: "全部", active: selectedGroup == nil) {
                                selectedGroup = nil
                            }
                            ForEach(availableGroups, id: \.self) { group in
                                filterChip(title: group, active: selectedGroup == group) {
                                    selectedGroup = (selectedGroup == group) ? nil : group
                                }
                            }
                            filterChip(title: "仅重要变动", active: onlyHighPriority, tint: .red) {
                                onlyHighPriority.toggle()
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    if !query.isEmpty || onlyHighPriority || selectedGroup != nil {
                        Button("清除筛选 · 当前 \(items.count) 条") {
                            query = ""
                            selectedGroup = nil
                            onlyHighPriority = false
                        }
                    }
                }
            }

            if store.settings.groupNoteHistory.isEmpty {
                AppEmptyStateCard(
                    icon: "clock.arrow.circlepath",
                    title: "还没有变更历史",
                    message: "每次从电脑版网页检测到组别工作内容有实质更新时，会自动记录最近 30 次快照，方便按关键词溯源。"
                )
                .listRowBackground(Color.clear)
            } else if items.isEmpty {
                AppEmptyStateCard(
                    icon: "magnifyingglass",
                    title: "没有匹配的变更记录",
                    message: "尝试更换关键词（如卫星代号、双岗、发射、注意事项）或切换组别筛选。"
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(items) { snap in
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Chip(text: snap.group, color: DS.Palette.accent)
                                if snap.severity == .highPriority {
                                    Text("重要变动")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.red)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.red.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                                Text(snap.recordedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !snap.matchedKeywords.isEmpty {
                                Text("命中关键词：\(snap.matchedKeywords.prefix(5).joined(separator: "、"))")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.red.opacity(0.85))
                            }
                            GroupNoteView(text: snap.note, previousText: snap.previousNote, changedAt: nil, showBadge: false)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜关键词（如 卫星/新星规划/发射/双岗）")
        .scrollDismissesKeyboard(.interactively)
        .appList()
        .navigationTitle("变更历史")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func filterChip(title: String, active: Bool, tint: Color = DS.Palette.accent, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(DS.Motion.snappy) { action() }
        } label: {
            Text(title)
                .font(.caption.weight(active ? .bold : .medium))
                .padding(.horizontal, 11)
                .frame(minHeight: 44)
                .background(active ? tint : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}


/// 选播报用的声音和语速。手机上下载的「增强」「高级」中文声音比自带的标准声音自然得多。
struct VoicePickerView: View {
    @EnvironmentObject private var store: AppStore
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var query = ""

    private var visibleVoices: [AVSpeechSynthesisVoice] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return voices }
        return voices.filter {
            $0.name.localizedCaseInsensitiveContains(needle)
                || VoiceSound.languageText($0).localizedCaseInsensitiveContains(needle)
                || VoiceSound.qualityText($0).localizedCaseInsensitiveContains(needle)
        }
    }

    static func sample(_ store: AppStore) -> String {
        let name = ShiftDisplay.resolved(raw: store.shift(on: .today), covered: store.isCovered(.today), matcher: store.matcher)?.name ?? "无分工"
        return "今天，\(name.replacingOccurrences(of: "+", with: "和"))"
    }

    var body: some View {
        let selected = store.settings.voiceIdentifier
        List {
            Section {
                row(title: "自动（用手机上最好的）",
                    detail: VoiceSound.automaticVoice.map { "现在是 \($0.name) · \(VoiceSound.qualityText($0))" } ?? "",
                    checked: selected.isEmpty) {
                    store.settings.voiceIdentifier = ""
                    VoiceSound.speakNow(Self.sample(store), voice: VoiceSound.automaticVoice)
                }
                let results = visibleVoices
                if results.isEmpty {
                    Text(voices.isEmpty ? "没有检测到已安装的中文声音。可在系统设置中下载。" : "没有匹配的声音，请试试其他名称或音质。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(results, id: \.identifier) { voice in
                    row(title: voice.name,
                        detail: "\(VoiceSound.languageText(voice)) · \(VoiceSound.qualityText(voice))",
                        checked: selected == voice.identifier) {
                        store.settings.voiceIdentifier = voice.identifier
                        VoiceSound.speakNow(Self.sample(store), voice: voice)
                    }
                }
            } header: {
                Text("声音（点一下试听并选中）")
            }
            Section {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    HStack {
                        Text("语速")
                        Spacer()
                        Text(rateText).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: $store.settings.voiceRate, in: 0.35...0.6, step: 0.01) {
                        Text("语速")
                    } minimumValueLabel: {
                        Image(systemName: "tortoise")
                    } maximumValueLabel: {
                        Image(systemName: "hare")
                    } onEditingChanged: { editing in
                        if !editing { VoiceSound.speakNow(Self.sample(store)) }
                    }
                    .accessibilityValue(rateText)
                    .accessibilityHint("调整结束后会试听当前语速。")
                }
            }
            Section {
                Text("自带的「标准」声音比较生硬。到 iPhone「设置 › 辅助功能 › 朗读内容 › 声音 › 中文」，下载名字后面标着「增强」或「高级」的声音（几十到几百 MB，建议连 Wi-Fi），下载完回到这里就能选。")
                    .font(.footnote)
                Button("打开 iPhone 设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } header: {
                Text("想要更好听的声音")
            } footer: {
                Text("换了声音或语速后，下一次提醒就会用新的声音。")
            }
        }
        .appList()
        .searchable(text: $query, prompt: "查找名称、语言或音质")
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("播报声音")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { voices = VoiceSound.chineseVoices }
        // 从系统设置下载完声音回来时刷新列表
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            voices = VoiceSound.chineseVoices
        }
    }

    private var rateText: String {
        let r = store.settings.voiceRate
        return r < 0.43 ? "慢" : (r > 0.52 ? "快" : "适中")
    }

    private func row(title: String, detail: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    if !detail.isEmpty {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if checked {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}


/// 从全员排班的名单里点一下，把这个 App 设成这个人用
struct WhoAmIView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var identitySize
    @State private var query = ""
    var onPick: (String) -> Void = { _ in }

    var body: some View {
        let zh = Locale(identifier: "zh_CN")
        let today = DayKey.today
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let names = store.roster.keys
            .filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) }
            .sorted { $0.compare($1, locale: zh) == .orderedAscending }
        List {
            if store.roster.isEmpty {
                Section {
                    Text("还没有全员名单。先在「账号与同步」里填好网址和账号，同步一次就能在这里选。")
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await store.sync(userInitiated: true, source: "选我是谁") }
                    } label: {
                        HStack {
                            Label("现在同步", systemImage: "arrow.triangle.2.circlepath")
                            if store.isSyncing { Spacer(); DSSpinner() }
                        }
                    }
                    .disabled(!store.canSync || store.isSyncing)
                }
            } else {
                Section {
                    if names.isEmpty {
                        Label("没有匹配的姓名", systemImage: "person.crop.circle.badge.questionmark")
                        Button("显示全部人员") { query = "" }
                    }
                    ForEach(names, id: \.self) { name in
                        Button {
                            Haptics.tap()
                            store.setMe(name)
                            onPick(name)
                            ToastCenter.shared.show("已设为 \(name)，正在同步", style: .success)
                            dismiss()
                        } label: {
                            HStack(spacing: DS.Space.s) {
                                Avatar(name: name, size: 30)
                                let layout = identitySize > .large
                                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
                                    : AnyLayout(HStackLayout(spacing: DS.Space.s))
                                layout {
                                    Text(name).foregroundStyle(Color.primary)
                                    if identitySize <= .large { Spacer() }
                                    if let post = store.roster[name]?[today] {
                                        Text("今天 " + store.matcher.displayName(post)).font(.caption).foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if store.myRosterName == name {
                                    Image(systemName: "checkmark").foregroundStyle(DS.Palette.accent).fontWeight(.semibold)
                                }
                            }
                            .frame(minHeight: 44)
                            .privacySensitive()
                        }
                        .accessibilityAddTraits(store.myRosterName == name ? .isSelected : [])
                    }
                } footer: {
                    Text("选好后提醒、工作量、遥测预测、排班预警都会换成这个人的，并马上重新同步一次。")
                }
            }
        }
        .searchable(text: $query, prompt: "搜名字")
        .autocorrectionDisabled()
        .scrollDismissesKeyboard(.interactively)
        .appList()
        .navigationTitle("我是谁")
        .navigationBarTitleDisplayMode(.inline)
    }
}


/// 身份：普通使用者 / 管理者（输入密码只能查看所有人）/ 管理员（输入密码能修改）
struct RoleView: View {
    @EnvironmentObject private var store: AppStore
    @State private var password = ""
    @State private var authenticatingRole: UserRole?
    private var checking: Bool { authenticatingRole != nil }
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                Label(store.role.title, systemImage: store.role.symbol).font(DS.Font.headline)
                Text(describe(store.role)).font(.footnote).foregroundStyle(.secondary)
            } header: {
                Text("当前身份")
            }
            if store.role == .user {
                Section {
                    SecureField("密码", text: $password)
                        .keyboardType(.numberPad)
                        .textContentType(.password)
                        .focused($focused)
                        .privacySensitive()
                        .disabled(checking)
                        .onChange(of: password) { _ in error = nil }
                    loginButton(.manager, "登录为管理者")
                    loginButton(.admin, "登录为管理员")
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(DS.Palette.warning)
                    }
                } header: {
                    Text("管理者 / 管理员登录")
                } footer: {
                    Text("管理者可查看全员排班。管理员可修改排班。")
                }
            } else {
                Section {
                    Button("退出登录，回到普通使用者", role: .destructive) {
                        store.logout()
                        ToastCenter.shared.show("已退出登录", style: .success)
                    }
                }
            }
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { focused = false }
            }
        }
        .onDisappear { password = ""; error = nil }
        .navigationTitle("身份")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func loginButton(_ role: UserRole, _ title: String) -> some View {
        Button {
            guard !checking, !password.isEmpty else { return }
            focused = false
            authenticatingRole = role
            let entered = password
            Task { @MainActor in
                let ok = await store.login(password: entered, as: role)
                authenticatingRole = nil
                if ok {
                    error = nil
                    password = ""
                    ToastCenter.shared.show("已登录：\(role.title)", style: .success)
                } else {
                    error = "密码不对"
                    Haptics.warning()
                }
            }
        } label: {
            HStack {
                Label(title, systemImage: role.symbol)
                if authenticatingRole == role { Spacer(); DSSpinner() }
            }
        }
        .disabled(password.isEmpty || checking)
    }

    private func describe(_ role: UserRole) -> String {
        switch role {
        case .user:
            return "可以看自己的排班、统计，改自己的名字、网站账号、提醒和显示设置；排班数据（手动改班、工作量纠正、规则、节假日、各组工作内容、班次类型、导入、恢复备份）只能看不能改。"
        case .manager:
            return "领导查看用：自己没有排班，首页显示全员今天的分工，可以看所有人的排班、工作量、均衡分析、排班规律，不能修改任何信息。"
        case .admin:
            return "可以修改所有信息。"
        }
    }
}
