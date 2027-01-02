import CoreSpotlight
import SwiftUI
import UserNotifications

@main
struct ShiftApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundRefreshTask: Task<Void, Never>?

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(store.department)
                .task {
                    guard !AppStore.isDemo else { return }
                    // 以前读错表留下的「同事名字当成我的班」先清掉
                    store.repairNameShifts()
                    _ = await NotificationService.requestAuthorization()
                    await store.rescheduleNotifications()
                    await WuMindIAPManager.shared.recoverUnfinishedTransactions(store: WuMindStore.shared, silent: true)
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                guard !AppStore.isDemo else { break }
                WuMindStore.shared.retryProtectedStoreLoadIfNeeded()
                // 微信连发数传计划切回本 App 的瞬间（无论在微信里停留多久）：避让 4 秒再做后台同步与磁盘整理，绝不抢占主线程导致下一家弹窗卡顿
                if ActivityShare.hasActiveSession {
                    ActivityShare.suppressForegroundRefreshUntil = max(
                        ActivityShare.suppressForegroundRefreshUntil,
                        Date().addingTimeInterval(4.0)
                    )
                }
                let remainingDefer = ActivityShare.suppressForegroundRefreshUntil.timeIntervalSinceNow
                if remainingDefer > 0 {
                    if foregroundRefreshTask == nil {
                        foregroundRefreshTask = Task { @MainActor in
                            defer { foregroundRefreshTask = nil }
                            try? await Task.sleep(nanoseconds: UInt64(ceil(remainingDefer * 1_000_000_000)))
                            guard !Task.isCancelled else { return }
                            await runForegroundHousekeeping()
                        }
                    }
                    break
                }
                // 老用户一次性恢复默认 WUMIND 品牌主图标（已迁移则直接跳过，不再按日切换）
                store.migrateToFixedBrandIconIfNeeded()
                if AppAccountManager.shared.isExternalRestricted {
                    Task {
                        await WuMindIAPManager.shared.recoverUnfinishedTransactions(store: WuMindStore.shared, silent: true)
                        await WuMindStore.shared.runDueScheduledTasksIfNeeded()
                        _ = try? await WuMindStore.shared.pullCloudCronResults()
                    }
                    break
                }
                store.applyPendingTaskToggles()
                WorkLogStore.shared.reloadIfNeeded()
                // 快速切回前台去重：已有刷新流程在进行时不再叠加并发任务
                if foregroundRefreshTask == nil {
                    foregroundRefreshTask = Task { @MainActor in
                        defer { foregroundRefreshTask = nil }
                        await runForegroundHousekeeping()
                    }
                }
            case .background:
                let inShareHandoff = ActivityShare.hasActiveSession || ActivityShare.suppressForegroundRefreshUntil.timeIntervalSinceNow > 0
                store.flushSave(wait: !inShareHandoff)
                WuMindStore.shared.flushSave()
                WuMindAgentCoordinator.shared.saveToDisk()
                if !AppAccountManager.shared.isExternalRestricted {
                    store.flushPendingRemindersForBackground()
                    BackgroundRefresh.schedule(notBefore: store.nextBackgroundSync)
                    // 工作留痕的面容 ID 锁：退到后台就重新锁上
                    WorkLogStore.shared.unlocked = false
                }
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            let restricted = await MainActor.run { AppAccountManager.shared.isExternalRestricted }
            if !restricted {
                await AppStore.shared.backgroundRefresh()
            }
            guard await MainActor.run(body: {
                UIApplication.shared.isProtectedDataAvailable && !WuMindStore.shared.needsProtectedStoreReload
            }) else { return }
            await WuMindStore.shared.runDueScheduledTasksIfNeeded()
            await WuMindAgentCoordinator.shared.runBackgroundMonitorsIfDue()
        }
    }

    @MainActor
    private func runForegroundHousekeeping() async {
        guard !AppStore.isDemo else { return }
        guard !ActivityShare.hasActiveSession, ActivityShare.suppressForegroundRefreshUntil.timeIntervalSinceNow <= 0 else { return }
        guard !AppAccountManager.shared.isExternalRestricted else {
            await WuMindIAPManager.shared.recoverUnfinishedTransactions(store: WuMindStore.shared, silent: true)
            await WuMindStore.shared.runDueScheduledTasksIfNeeded()
            _ = try? await WuMindStore.shared.pullCloudCronResults()
            return
        }
        // 打开就离开也能做完：向系统多要一点后台时间（到时间就停下同步，保存好）
        let assertion = BackgroundAssertion()
        assertion.begin { store.cancelRunningSync() }
        defer { assertion.end() }
        // 立刻核对/补登今日未完成任务提醒，不等后续网络同步
        await store.scheduleTaskDeadlineReminder()
        // 到点的微信先发（几秒钟），再做费时的同步：和后台刷新一样，同步慢也不耽误微信
        await store.sendDueWeChatReminders()
        await store.refreshHolidaysIfNeeded()
        await store.syncIfStale()
        await store.sendDueWeChatReminders()
        await store.rescheduleNotifications()
        store.autoBackupIfNeeded()
        store.flushSave(wait: false)
        await WuMindIAPManager.shared.recoverUnfinishedTransactions(store: WuMindStore.shared, silent: true)
        await WuMindStore.shared.runDueScheduledTasksIfNeeded()
        _ = try? await WuMindStore.shared.pullCloudCronResults()
        await WuMindAgentCoordinator.shared.runBackgroundMonitorsIfDue()
    }
}

// 通知的回调系统在主线程调（@preconcurrency：按主线程的代码对待）
final class AppDelegate: NSObject, UIApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    #if DEBUG || DUTY_CLOUD_TESTING
    @MainActor
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        DutyPushSession.shared.registered(deviceToken)
    }

    @MainActor
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        DutyPushSession.shared.registered(nil)
    }
    #endif
    @MainActor
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        guard !AppStore.isDemo else { return }
        WuMindStore.shared.retryProtectedStoreLoadIfNeeded()
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        NotificationService.retireLegacyMeetingReminder()
        NotificationService.registerCategories()
        CrashLog.shared.start()
        WuMindMetricKitMonitor.shared.start()
        return true
    }

    @MainActor
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        Self.sceneConfiguration(for: session.role)
    }

    @MainActor
    static func sceneConfiguration(for role: UISceneSession.Role) -> UISceneConfiguration {
        // Return only our configuration contribution. Passing back the session's
        // existing SwiftUI AppSceneDelegate makes it a custom delegate to be
        // wrapped again by UIApplicationDelegateAdaptor during app launch.
        UISceneConfiguration(name: nil, sessionRole: role)
    }

    /// 平时竖着用；乱斗对局里横过来（ArenaOrientation）；iPad / 系统弹窗（相机、文档扫描、ReplayKit、GameKit、StoreKit）返回 `.all` 避免 orientation 断言崩溃
    @MainActor
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let window else { return .all }
        if window.windowScene?.session.role == .windowExternalDisplayNonInteractive { return .landscape }
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        if window.windowLevel != .normal { return .all }
        if Self.containsPortraitRestrictedSystemModal(window.rootViewController) { return .all }
        return ArenaOrientation.landscape ? .landscape : .portrait
    }

    @MainActor
    private static func containsPortraitRestrictedSystemModal(_ root: UIViewController?) -> Bool {
        guard let root else { return false }
        var stack: [UIViewController] = [root]
        var visited = Set<ObjectIdentifier>()
        while let vc = stack.popLast() {
            guard visited.insert(ObjectIdentifier(vc)).inserted else { continue }
            if vc is UIImagePickerController { return true }
            let cls = NSStringFromClass(type(of: vc))
            if cls.hasPrefix("RP") || cls.hasPrefix("_RP")
                || cls.hasPrefix("GK") || cls.hasPrefix("_GK")
                || cls.hasPrefix("SK") || cls.hasPrefix("VNDocumentCamera") {
                return true
            }
            if let presented = vc.presentedViewController {
                stack.append(presented)
            }
            for child in vc.children {
                stack.append(child)
            }
        }
        return false
    }

    // App 在前台时也显示横幅
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(NotificationService.isLegacyMeetingReminder(notification.request) ? [] : [.banner, .list, .sound])
    }

    /// 点了通知：要打开的页面先记下（App 刚启动时界面可能还没出来），再通知界面去打开
    static var pendingRoute: String?

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        // 点了「全部已完成」：在后台勾掉并撤销二次提醒/延后提醒，不打开 App
        let req = response.notification.request
        #if DEBUG || DUTY_CLOUD_TESTING
        if req.trigger is UNPushNotificationTrigger, req.content.userInfo["kind"] as? String == DutyPush.kind {
            Task { @MainActor in
                guard DutyMonitorSession.grant(AppStore.shared) != nil else { return }
                AppDelegate.pendingRoute = "today"
                NotificationCenter.default.post(name: .openRoute, object: nil)
            }
            completionHandler()
            return
        }
        #endif
        if NotificationService.isLegacyMeetingReminder(req) {
            completionHandler()
            return
        }
        let content = req.content
        if response.actionIdentifier == NotificationService.tasksDoneAction,
           let route = content.userInfo["route"] as? String,
           route.hasPrefix("day:"), let day = DayKey(string: String(route.dropFirst(4))) {
            Task { @MainActor in
                if !AppAccountManager.shared.isExternalRestricted {
                    AppStore.shared.markAllTasksDone(on: day)
                }
                NotificationService.cancelTaskFollowUpAndSnooze(for: day)
                completionHandler()
            }
            return
        }
        // 点了「延后 10 分钟」（任务清单）
        if response.actionIdentifier == NotificationService.tasksSnoozeAction,
           let route = content.userInfo["route"] as? String,
           route.hasPrefix("day:"), let day = DayKey(string: String(route.dropFirst(4))) {
            Task { @MainActor in
                if !AppAccountManager.shared.isExternalRestricted {
                    await NotificationService.scheduleSnoozeReminder(
                        id: "task-snooze-\(day)",
                        title: content.title,
                        body: content.body,
                        route: route,
                        category: NotificationService.tasksCategory,
                        minutes: 10,
                        timeSensitive: AppStore.shared.settings.dutyTimeSensitive
                    )
                }
                completionHandler()
            }
            return
        }
        // 点了「收到」（关键提醒：接遥测/过境）
        if response.actionIdentifier == NotificationService.dutyAckAction {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [ReminderReceipt.snoozeID(for: req.identifier)])
            completionHandler()
            return
        }
        // 点了「10 分钟后再提醒」（关键提醒：接遥测/过境）
        if response.actionIdentifier == NotificationService.dutySnoozeAction {
            let origRoute = content.userInfo["route"] as? String
            Task { @MainActor in
                if !AppAccountManager.shared.isExternalRestricted {
                    await NotificationService.scheduleSnoozeReminder(
                        id: ReminderReceipt.snoozeID(for: req.identifier),
                        title: content.title,
                        body: content.body,
                        route: origRoute,
                        category: NotificationService.dutyCriticalCategory,
                        minutes: 10,
                        timeSensitive: AppStore.shared.settings.dutyTimeSensitive
                    )
                }
                completionHandler()
            }
            return
        }
        if let route = content.userInfo["route"] as? String {
            DispatchQueue.main.async {
                AppDelegate.pendingRoute = route
                NotificationCenter.default.post(name: .openRoute, object: nil)
            }
        }
        completionHandler()
    }
}

extension Notification.Name {
    /// 点了带「route」的通知
    static let openRoute = Notification.Name("openRoute")
    /// 钥匙串里的账号密码、token 改了
    static let keychainChanged = Notification.Name("keychainChanged")
    /// 二次点击当前激活的值班底部标签（触发回到顶部/回到今天/重置筛选）
    static let dutyTabReselected = Notification.Name("dutyTabReselected")
}

struct RootView: View {
    enum ActiveWorkspace: String, Hashable { case home, duty, wumind, games }
    enum Tab: String, CaseIterable { case today, calendar, roster, stats, settings }
    enum ExternalTab: String, CaseIterable { case wumind, games, profile }
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @State private var activeWorkspace: ActiveWorkspace
    @State private var visitedWorkspaces: Set<ActiveWorkspace> = []
    @State private var tab: Tab
    @State private var externalTab: ExternalTab = .wumind
    @State private var visitedExternal: Set<ExternalTab> = [.wumind]
    /// 从「备忘录」等分享进来的录音存好后打开工作留痕；控制中心、操作按钮、小组件来的拍照 / 录音 / 记一笔
    @State private var rootSheet: RootSheet?
    @State private var camera = false
    /// 点小组件打开某一天
    @State private var openDay: DayKey?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 打开过的页：没打开过的不建（按需懒加载，切换后保持各自导航与滚动状态）
    @State private var visited: Set<Tab> = []
    /// 分享过来的数传计划（打开「发数传计划」时带进去）；从快捷指令打开时直接进扫描
    @State private var passPlanReading: PassPlan.Reading?
    @State private var passPlanAutoScan = false
    @State private var inReviewDemo = UserDefaults.standard.bool(forKey: AppStore.demoKey)
    @Environment(\.scenePhase) private var scenePhase

    enum RootSheet: String, Identifiable {
        case workLog, record, note, rosterLog, teamChanges, whatsNew, notices
        case meeting, weeklyPlanner, passPlan
        case site, forecast, restTrend, diagnostics, handoff, incidents, dutyGlobe, dutyPlan
        var id: String { rawValue }
    }

    /// 更新后第一次打开：进入值班工作区时才弹「这次更新了什么」，绝不遮挡冷启动双卡工作区首页
    private func showWhatsNewIfNeeded() {
        guard activeWorkspace == .duty, !AppStore.isDemo, !account.isExternalRestricted else { return }
        let seen = UserDefaults.standard.string(forKey: WhatsNew.seenKey)
        if !store.settings.onboardingDone {
            UserDefaults.standard.set(WhatsNew.id, forKey: WhatsNew.seenKey)
        } else if seen != WhatsNew.id, rootSheet == nil, openDay == nil, !camera, AppDelegate.pendingRoute == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                if activeWorkspace == .duty, rootSheet == nil, openDay == nil, !camera,
                   AppDelegate.pendingRoute == nil, UserDefaults.standard.string(forKey: WhatsNew.seenKey) != WhatsNew.id {
                    rootSheet = .whatsNew
                }
            }
        }
    }

    /// 切换工作区：仅改当前展示层，绝不销毁另一个工作区的视图树、草稿或进行中生成任务
    private func switchWorkspace(to target: ActiveWorkspace, considerWhatsNew: Bool = true) {
        if target == .duty && account.isExternalRestricted {
            ToastCenter.shared.show("值班工作区仅对内部人员开放。", style: .error)
            return
        }
        if target != .games {
            ArenaOrientation.releaseAll()
        }
        if target == .duty && store.settings.wumindStandaloneMode {
            store.settings.wumindStandaloneMode = false
        }
        visitedWorkspaces.insert(target)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            activeWorkspace = target
        }
        if target == .duty && considerWhatsNew {
            showWhatsNewIfNeeded()
        }
    }

    private func returnToLauncherHome() {
        ArenaOrientation.releaseAll()
        WuMindStore.shared.flushSave()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            activeWorkspace = .home
        }
    }

    private func openWuMindDeepLink(_ link: WuMindDeepLink) {
        rootSheet = nil
        openDay = nil
        camera = false
        if account.isExternalRestricted {
            externalTab = .wumind
            visitedExternal.insert(.wumind)
        }
        switchWorkspace(to: .wumind, considerWhatsNew: false)
        WuMindDeepLinkRouter.shared.dispatch(link)
    }

    /// 点通知进来：自动切入值班工作区并打开对应的详情页
    private func openPendingRoute() {
        guard let route = AppDelegate.pendingRoute else { return }
        if route == "meetingMine" {
            AppDelegate.pendingRoute = nil
            return
        }
        guard account.canOpenDeepLinkRoute(route) else {
            AppDelegate.pendingRoute = nil
            ToastCenter.shared.show("值班页面仅对内部人员开放。", style: .error)
            return
        }
        if route == "today" {
            AppDelegate.pendingRoute = nil
            guard !account.isExternalRestricted else { return }
            switchWorkspace(to: .duty, considerWhatsNew: false)
            rootSheet = nil
            camera = false
            tab = .today
            return
        }
        switchWorkspace(to: .duty, considerWhatsNew: false)
        if route.hasPrefix("day:"), let day = DayKey(string: String(route.dropFirst(4))) {
            AppDelegate.pendingRoute = nil
            rootSheet = nil
            camera = false
            tab = .today
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openDay = day }
            return
        }
        guard let sheet = RootSheet(rawValue: route) else { return }
        AppDelegate.pendingRoute = nil
        rootSheet = nil
        camera = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { rootSheet = sheet }
    }

    init() {
        ChromeAppearance.apply()
        let screenArg = Self.requestedDemoScreen
        let initialTab = Tab(rawValue: screenArg ?? "") ?? .today
        _tab = State(initialValue: initialTab)
        if let screenArg, !screenArg.isEmpty {
            if screenArg == "home" || screenArg == "launcher" {
                _activeWorkspace = State(initialValue: .home)
            } else if screenArg == "wumind" {
                _activeWorkspace = State(initialValue: .wumind)
                _visitedWorkspaces = State(initialValue: [.wumind])
            } else if Tab(rawValue: screenArg) != nil {
                _activeWorkspace = State(initialValue: .duty)
                _visitedWorkspaces = State(initialValue: [.duty])
            } else {
                _activeWorkspace = State(initialValue: .home)
            }
        } else {
            let pref = AppStore.shared.settings.defaultLaunchWorkspace
            let external = AppAccountManager.shared.isExternalRestricted
            if pref == "duty", !external {
                _activeWorkspace = State(initialValue: .duty)
                _visitedWorkspaces = State(initialValue: [.duty])
            } else if pref == "wumind" {
                _activeWorkspace = State(initialValue: .wumind)
                _visitedWorkspaces = State(initialValue: [.wumind])
            } else if pref == "games" {
                _activeWorkspace = State(initialValue: .games)
                _visitedWorkspaces = State(initialValue: [.games])
            } else {
                // 未指定默认工作区时显示「值班」「WuMind」。
                _activeWorkspace = State(initialValue: .home)
            }
        }
    }

    private let tabs: [FloatingTabBar<Tab>.Item] = [
        .init(tab: .today, title: "今天", icon: "sun.max"),
        .init(tab: .calendar, title: "日历", icon: "calendar"),
        .init(tab: .roster, title: "值班表", icon: "person.3"),
        .init(tab: .stats, title: "统计", icon: "chart.bar"),
        .init(tab: .settings, title: "设置", icon: "gearshape"),
    ]

    private let externalTabs: [FloatingTabBar<ExternalTab>.Item] = [
        .init(tab: .wumind, title: "WuMind", icon: "sparkles"),
        .init(tab: .games, title: "游戏", icon: "gamecontroller"),
        .init(tab: .profile, title: "我的", icon: "person.crop.circle"),
    ]

    // The capture catalog contains privileged screens and bypasses the normal
    // navigation stack. Never route from persisted preferences or a live account.
    private static var requestedDemoScreen: String? {
        guard AppStore.launchDemo, ProcessInfo.processInfo.arguments.contains("-screen") else { return nil }
        return UserDefaults.standard.string(forKey: "screen")
    }

    private var customCatalogScreen: String? {
        guard let screen = Self.requestedDemoScreen,
              !screen.isEmpty,
              screen != "home",
              screen != "launcher",
              screen != "wumind",
              Tab(rawValue: screen) == nil else {
            return nil
        }
        return screen
    }

    var body: some View {
        RootWorkspaceHostView(
            layers: RootWorkspaceLayersView(
                customCatalogScreen: customCatalogScreen,
                activeWorkspace: activeWorkspace,
                visitedWorkspaces: visitedWorkspaces,
                isExternalRestricted: account.isExternalRestricted,
                tabs: tabs,
                externalTabs: externalTabs,
                tab: $tab,
                visited: $visited,
                externalTab: $externalTab,
                visitedExternal: $visitedExternal,
                onSelectDuty: { switchWorkspace(to: .duty) },
                onSelectWuMind: { switchWorkspace(to: .wumind) },
                onSelectGames: { switchWorkspace(to: .games) },
                onReturnHome: returnToLauncherHome,
                onOpenSite: { rootSheet = .site }
            ),
            chrome: RootWorkspaceChromeModifier(
                accentTheme: store.settings.accentTheme,
                colorScheme: store.settings.appearance.colorScheme,
                showReviewDemoBanner: inReviewDemo && activeWorkspace != .home,
                onExitDemo: {
                    store.exitDemo()
                    inReviewDemo = false
                }
            ),
            notifications: RootWorkspaceNotificationEventsModifier(
                store: store,
                account: account,
                onDemoFlagChanged: { flag in
                    if flag != inReviewDemo { DispatchQueue.main.async { inReviewDemo = flag } }
                },
                onPendingCapture: { action in startCapture(action) },
                onOpenPendingRoute: openPendingRoute,
                onOpenWuMindWithDutyDraft: {
                    guard !account.isExternalRestricted else { return }
                    rootSheet = nil
                    openDay = nil
                    switchWorkspace(to: .wumind, considerWhatsNew: false)
                },
                onOpenWuMindWithPromptDraft: {
                    rootSheet = nil
                    openDay = nil
                    switchWorkspace(to: .wumind, considerWhatsNew: false)
                }
            )
        )
        .modifier(RootWorkspaceRoutingAndLifecycleModifier(
            store: store,
            account: account,
            scenePhase: scenePhase,
            onOpenURL: handleOpenURL,
            onSpotlightActivity: handleSpotlightActivity,
            onAppear: {
                openPendingRoute()
                showWhatsNewIfNeeded()
            },
            onScenePhaseChanged: { phase in
                #if DEBUG || DUTY_CLOUD_TESTING
                if phase == .active { DutyPushSession.shared.verify(store) }
                #endif
                if phase == .active, !account.isExternalRestricted, let action = PendingCapture.take() { startCapture(action) }
            },
            onStandaloneModeChanged: { enabled in
                if enabled && activeWorkspace == .duty { switchWorkspace(to: .wumind) }
            },
            onExternalRestrictedChanged: { restricted in
                if restricted {
                    visitedWorkspaces.remove(.duty)
                    if activeWorkspace == .duty {
                        visitedWorkspaces.insert(.wumind)
                        activeWorkspace = .wumind
                    }
                }
            }
        ))
        .modifier(RootWorkspacePresentationsModifier(
            store: store,
            activeWorkspace: activeWorkspace,
            openDay: $openDay,
            rootSheet: $rootSheet,
            camera: $camera,
            passPlanReading: $passPlanReading,
            passPlanAutoScan: $passPlanAutoScan,
            onReturnHome: returnToLauncherHome
        ))
    }

    // 「用值班提醒打开」的录音（比如备忘录里的通话录音）：存进工作留痕；
    // shiftreminder://capture/photo|record|note|plan|sync：小组件与控制中心快捷动作；
    // shiftreminder://forecast|rest|diagnostics|site|checklist/<day>|day/<day>：值班深链
    private func handleOpenURL(_ url: URL) {
        if url.isFileURL, url.pathExtension.lowercased() == "arenapack" {
            Task {
                await ArenaResourcePackStore.shared.install(from: url)
                if let error = ArenaResourcePackStore.shared.error {
                    ToastCenter.shared.show(error, style: .error)
                } else {
                    ToastCenter.shared.show("乱斗资源包已导入，可在大厅的英雄或设置页面查看", style: .success)
                }
            }
        } else if let wumindLink = WuMindDeepLink.parse(url) {
            openWuMindDeepLink(wumindLink)
        } else if account.isExternalRestricted {
            ToastCenter.shared.show("值班数据仅限内部人员查看或导入。", style: .error)
            return
        } else if url.isFileURL, ["xlsx", "csv", "tsv"].contains(url.pathExtension.lowercased()),
           let plan = try? PlanReader.read(file: url) {
            // 导出、分享过来的数传计划：自动切入值班工作区并打开「发数传计划」
            switchWorkspace(to: .duty, considerWhatsNew: false)
            passPlanReading = plan
            tab = .today
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { rootSheet = .passPlan }
        } else if url.isFileURL, ["xlsx", "csv", "tsv"].contains(url.pathExtension.lowercased()) {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            ToastCenter.shared.show("未在该表格中识别到数传计划（周会请使用新版部门周工作台）", style: .info)
        } else if url.isFileURL {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            if WorkLogStore.shared.importFile(url) != nil {
                tab = .today
                rootSheet = .workLog
                ToastCenter.shared.show("已存进工作留痕", style: .success)
            } else {
                ToastCenter.shared.show("没能存进工作留痕", style: .error)
            }
        } else if url.scheme == "shiftreminder", url.host == "capture",
                  let action = CaptureAction(rawValue: url.lastPathComponent) {
            startCapture(action)
        } else if url.scheme == "shiftreminder", url.host == "globe" || url.host == "duty-plan" {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            tab = .today
            rootSheet = url.host == "globe" ? .dutyGlobe : .dutyPlan
        } else if url.scheme == "shiftreminder", url.host == "forecast" {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rootSheet = .forecast }
        } else if url.scheme == "shiftreminder", url.host == "rest" || url.host == "restTrend" {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rootSheet = .restTrend }
        } else if url.scheme == "shiftreminder", url.host == "diagnostics" {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rootSheet = .diagnostics }
        } else if url.scheme == "shiftreminder", url.host == "site" {
            switchWorkspace(to: .duty, considerWhatsNew: false)
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rootSheet = .site }
        } else if url.scheme == "shiftreminder", url.host == "checklist" {
            let day = DayKey(string: url.lastPathComponent) ?? .today
            switchWorkspace(to: .duty, considerWhatsNew: false)
            tab = .today
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { openDay = day }
        } else if url.scheme == "shiftreminder", url.host == "day" || url.host == "managed-calendar",
                  let day = DayKey(string: url.lastPathComponent) {
            // 小组件或本版生成的日历日程：自动切入值班工作区并打开那一天
            switchWorkspace(to: .duty, considerWhatsNew: false)
            tab = .today
            rootSheet = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { openDay = day }
        }
    }

    // Spotlight 系统搜索跳转：严格校验账号归属，绝不跨账号打开他人对话或作品
    private func handleSpotlightActivity(_ activity: NSUserActivity) {
        guard let rawID = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
              let parsed = WuMindSpotlightPolicy.parseUniqueIdentifier(rawID) else {
            return
        }
        let activeOwner = WuMindStore.shared.activeStorageOwnerID.isEmpty
            ? WuMindStore.shared.currentStorageOwnerID
            : WuMindStore.shared.activeStorageOwnerID
        guard WuMindSpotlightPolicy.canOpen(parsed, activeOwnerID: activeOwner) else {
            ToastCenter.shared.show("该记录属于其他 Yong 账号，当前无法打开。", style: .error)
            return
        }
        switch parsed.target {
        case .conversation(let id):
            openWuMindDeepLink(.conversation(id))
        case .work(let id):
            openWuMindDeepLink(.work(id))
        }
    }

    private func startCapture(_ action: CaptureAction) {
        guard !account.isExternalRestricted else {
            ToastCenter.shared.show("工作留痕仅对内部人员开放。", style: .error)
            return
        }
        switchWorkspace(to: .duty, considerWhatsNew: false)
        tab = .today
        // 先关掉正在显示的，再打开要的
        rootSheet = nil
        camera = false
        if action == .sync {
            Task { @MainActor in
                let ok = await store.sync(full: true, userInitiated: true, source: "控制中心")
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "同步成功" : "同步失败"),
                                        style: ok ? .success : .error)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            switch action {
            case .photo: camera = true
            case .record: rootSheet = .record
            case .note: rootSheet = .note
            case .plan:
                passPlanReading = nil
                passPlanAutoScan = true
                rootSheet = .passPlan
            case .sync:
                break
            }
        }
    }
}

private struct RootWorkspaceHostView: View {
    let layers: RootWorkspaceLayersView
    let chrome: RootWorkspaceChromeModifier
    let notifications: RootWorkspaceNotificationEventsModifier

    var body: some View {
        layers
            .modifier(chrome)
            .modifier(notifications)
    }
}

private struct RootWorkspaceLayersView: View {
    let customCatalogScreen: String?
    let activeWorkspace: RootView.ActiveWorkspace
    let visitedWorkspaces: Set<RootView.ActiveWorkspace>
    let isExternalRestricted: Bool
    let tabs: [FloatingTabBar<RootView.Tab>.Item]
    let externalTabs: [FloatingTabBar<RootView.ExternalTab>.Item]
    @Binding var tab: RootView.Tab
    @Binding var visited: Set<RootView.Tab>
    @Binding var externalTab: RootView.ExternalTab
    @Binding var visitedExternal: Set<RootView.ExternalTab>
    let onSelectDuty: () -> Void
    let onSelectWuMind: () -> Void
    let onSelectGames: () -> Void
    let onReturnHome: () -> Void
    let onOpenSite: () -> Void

    var body: some View {
        if let screen = customCatalogScreen {
            NavigationStack { ScreenCatalog.view(screen) }
                .onAppear { ScreenCatalog.scrollIfAsked() }
        } else {
            // 四层持久化 ZStack（工作区选择首页 / On Duty / WuMind / Games）：
            // 任一工作区返回首页时绝不卸载视图树，所有草稿、图片/视频后台生成任务与导航进度原样保留。
            ZStack {
                WorkspaceLauncherHomeView(
                    onSelectDuty: onSelectDuty,
                    onSelectWuMind: onSelectWuMind,
                    onSelectGames: onSelectGames
                )
                .opacity(activeWorkspace == .home ? 1 : 0)
                .zIndex(activeWorkspace == .home ? 2 : 0)
                .allowsHitTesting(activeWorkspace == .home)
                .accessibilityHidden(activeWorkspace != .home)

                if !isExternalRestricted && (activeWorkspace == .duty || visitedWorkspaces.contains(.duty)) {
                    RootDutyWorkspaceView(
                        visible: activeWorkspace == .duty,
                        tabs: tabs,
                        tab: $tab,
                        visited: $visited,
                        onReturnHome: onReturnHome,
                        onOpenSite: onOpenSite
                    )
                    .environment(\.usesDutySurface, true)
                    .opacity(activeWorkspace == .duty ? 1 : 0)
                    .zIndex(activeWorkspace == .duty ? 2 : 0)
                    .allowsHitTesting(activeWorkspace == .duty)
                    .accessibilityHidden(activeWorkspace != .duty)
                }

                if activeWorkspace == .wumind || visitedWorkspaces.contains(.wumind) {
                    RootWuMindWorkspaceView(
                        isExternalRestricted: isExternalRestricted,
                        externalTabs: externalTabs,
                        externalTab: $externalTab,
                        visitedExternal: $visitedExternal,
                        onReturnHome: onReturnHome
                    )
                    .environment(\.openGamesWorkspace, onSelectGames)
                    .opacity(activeWorkspace == .wumind ? 1 : 0)
                    .zIndex(activeWorkspace == .wumind ? 2 : 0)
                    .allowsHitTesting(activeWorkspace == .wumind)
                    .accessibilityHidden(activeWorkspace != .wumind)
                }

                if activeWorkspace == .games || visitedWorkspaces.contains(.games) {
                    RootGamesWorkspaceView(onReturnHome: onReturnHome)
                        .opacity(activeWorkspace == .games ? 1 : 0)
                        .zIndex(activeWorkspace == .games ? 2 : 0)
                        .allowsHitTesting(activeWorkspace == .games)
                        .accessibilityHidden(activeWorkspace != .games)
                }
            }
        }
    }
}

/// 内部 On Duty 值班工作区（5 大旗舰底部标签持久化：今天 · 日历 · 值班表 · 统计 · 设置，左上角返回工作区首页，右上角一键进原网站）
private struct RootDutyWorkspaceView: View {
    @State private var selectedDutyDay: DayKey = .today
    @State private var scopeID = UUID()
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var tabBarVisibility = AppTabBarVisibility.shared
    let tabs: [FloatingTabBar<RootView.Tab>.Item]
    @Binding var tab: RootView.Tab
    @Binding var visited: Set<RootView.Tab>
    @State private var tabBarTop: CGFloat = .infinity
    let onReturnHome: () -> Void
    let onOpenSite: () -> Void

    private var tabBadges: [RootView.Tab: Int] {
        var b: [RootView.Tab: Int] = [:]
        let unreadNotices = store.unreadNewNotices.count
        if unreadNotices > 0 { b[.today] = unreadNotices }
        if store.settings.syncState?.isFailure == true || store.dutyNotificationIssue != nil {
            b[.settings] = 1
        }
        if store.pendingScheduleReview != nil { b[.today, default: 0] += 1 }
        return b
    }

    var body: some View {
        ZStack {
            page(.today) {
                TodayView(onReturnHome: onReturnHome, onOpenSite: onOpenSite)
                    .environment(\.dutyDateSelection, $selectedDutyDay)
            }
            page(.calendar) { CalendarView(onReturnHome: onReturnHome, selectedDutyDay: $selectedDutyDay) }
            page(.roster) {
                NavigationStack {
                    DayRosterView(onReturnHome: onReturnHome, onOpenSite: onOpenSite, selectedDutyDay: $selectedDutyDay)
                        .observeTabRootNavigationDepth(tabID: "roster")
                }
            }
            page(.stats) { StatsHubView(onReturnHome: onReturnHome) }
            page(.settings) { SettingsView(onReturnHome: onReturnHome) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !tabBarVisibility.shouldHideTabBar(for: tab.rawValue) {
                FloatingTabBar(
                    items: tabs,
                    selection: $tab,
                    badges: tabBadges,
                    onReselect: { t in
                        NotificationCenter.default.post(name: .dutyTabReselected, object: t.rawValue)
                    }
                )
                .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            DutyMonitorStatus(visible: visible)
        }
        .onPreferenceChange(TabBarTopKey.self) { value in
            if abs(value - tabBarTop) > 0.5 || value.isInfinite != tabBarTop.isInfinite {
                tabBarTop = value
            }
        }
        .environment(\.floatingTabBarTop, tabBarVisibility.shouldHideTabBar(for: tab.rawValue) ? .infinity : tabBarTop)
        .fontDesign(.default)
        .onChange(of: store.role) { _ in resetDutySelection() }
        .onChange(of: store.settings.sourceUsername) { _ in resetDutySelection() }
        .onChange(of: store.settings.sourceURL) { _ in resetDutySelection() }
        .onAppear {
            ScreenCatalog.scrollIfAsked()
        }
    }

    private func resetDutySelection() {
        selectedDutyDay = .today
        scopeID = UUID()
    }

    @ViewBuilder
    private func page<V: View>(_ t: RootView.Tab, @ViewBuilder content: () -> V) -> some View {
        let selected = tab == t
        if selected || visited.contains(t) {
            content()
                // Discard old staff detail stacks when changing an access boundary.
                .id(t == .settings ? nil : scopeID)
                .opacity(selected ? 1 : 0)
                .zIndex(selected ? 1 : 0)
                .allowsHitTesting(selected)
                .accessibilityHidden(!selected)
                .environment(\.floatingTabScope, t.rawValue)
                .onAppear { visited.insert(t) }
        }
    }
}

/// WuMind 工作区（外部账号严格保留三标签权限界限；内部账号直达全屏 WuMind；均带左上角返回首页）
private struct RootWuMindWorkspaceView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var tabBarVisibility = AppTabBarVisibility.shared
    let isExternalRestricted: Bool
    let externalTabs: [FloatingTabBar<RootView.ExternalTab>.Item]
    @Binding var externalTab: RootView.ExternalTab
    @Binding var visitedExternal: Set<RootView.ExternalTab>
    @State private var tabBarTop: CGFloat = .infinity
    let onReturnHome: () -> Void

    var body: some View {
        if isExternalRestricted {
            ZStack {
                externalPage(.wumind) { WuMindWorkspaceView(onClose: nil, onReturnHome: onReturnHome) }
                externalPage(.games) { NavigationStack { GamesHomeView().observeTabRootNavigationDepth(tabID: "ext.games") } }
                externalPage(.profile) { ExternalAccountProfileView() }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !tabBarVisibility.shouldHideTabBar(for: "ext.\(externalTab.rawValue)") {
                    FloatingTabBar(items: externalTabs, selection: $externalTab)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onPreferenceChange(TabBarTopKey.self) { value in
                if abs(value - tabBarTop) > 0.5 || value.isInfinite != tabBarTop.isInfinite {
                    tabBarTop = value
                }
            }
            .environment(\.floatingTabBarTop, tabBarVisibility.shouldHideTabBar(for: "ext.\(externalTab.rawValue)") ? .infinity : tabBarTop)
            .fontDesign(.default)
        } else {
            WuMindWorkspaceView(
                onClose: nil,
                onReturnHome: onReturnHome
            )
            .fontDesign(.default)
        }
    }

    @ViewBuilder
    private func externalPage<V: View>(_ t: RootView.ExternalTab, @ViewBuilder content: () -> V) -> some View {
        let selected = externalTab == t
        if selected || visitedExternal.contains(t) {
            content()
                .environment(\.floatingTabScope, "ext.\(t.rawValue)")
                .opacity(selected ? 1 : 0)
                .zIndex(selected ? 1 : 0)
                .allowsHitTesting(selected)
                .accessibilityHidden(!selected)
                .onAppear { visitedExternal.insert(t) }
        }
    }
}

/// 独立游戏工作区，首页长按 WuMind 或从工作台进入。
private struct RootGamesWorkspaceView: View {
    let onReturnHome: () -> Void

    var body: some View {
        NavigationStack {
            GamesHomeView(onReturnHome: onReturnHome)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(DS.Palette.background, for: .navigationBar)
                .scrollDismissesKeyboard(.interactively)
        }
    }
}

private struct RootWorkspaceChromeModifier: ViewModifier {
    let accentTheme: AccentTheme
    let colorScheme: ColorScheme?
    let showReviewDemoBanner: Bool
    let onExitDemo: () -> Void

    func body(content: Content) -> some View {
        content
            // 换主题色时整个界面重画一遍
            .id(accentTheme)
            .tint(DS.Palette.accent)
            .preferredColorScheme(colorScheme)
            .overlay { ToastOverlay() }
            // 点了「先看演示」：仅在进入工作区后提示（绝不叠加在纯净双卡工作区首页上）
            .safeAreaInset(edge: .top, spacing: 0) {
                if showReviewDemoBanner {
                    Button(action: onExitDemo) {
                        Label("退出演示模式（虚构数据）", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .multilineTextAlignment(.center)
                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                            .foregroundStyle(.primary)
                            .frame(minHeight: 44)
                    }
                    .padding(.top, 2)
                }
            }
    }
}

private struct RootWorkspaceNotificationEventsModifier: ViewModifier {
    let store: AppStore
    @ObservedObject var account: AppAccountManager
    let onDemoFlagChanged: (Bool) -> Void
    let onPendingCapture: (CaptureAction) -> Void
    let onOpenPendingRoute: () -> Void
    let onOpenWuMindWithDutyDraft: () -> Void
    let onOpenWuMindWithPromptDraft: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(store.objectWillChange) { _ in
                onDemoFlagChanged(UserDefaults.standard.bool(forKey: AppStore.demoKey))
            }
            // 控制中心、操作按钮、快捷指令：动作写在 App Group 里，App 打开后接着做
            .onReceive(NotificationCenter.default.publisher(for: .pendingCapture)) { _ in
                if !account.isExternalRestricted, let action = PendingCapture.take() { onPendingCapture(action) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openRoute)) { _ in onOpenPendingRoute() }
            .onReceive(NotificationCenter.default.publisher(for: .wumindOpenWithDutyDraft)) { _ in
                onOpenWuMindWithDutyDraft()
            }
            .onReceive(NotificationCenter.default.publisher(for: .wumindOpenWithPromptDraft)) { _ in
                onOpenWuMindWithPromptDraft()
            }
            // 过了零点（或换了时区）：所有页面按新的一天重画，图标、小组件、提醒跟着换
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                if !account.isExternalRestricted {
                    store.objectWillChange.send()
                    store.requestReschedule()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .pendingTaskToggles)) { _ in
                if !account.isExternalRestricted {
                    store.applyPendingTaskToggles()
                }
            }
    }
}

private struct RootWorkspaceRoutingAndLifecycleModifier: ViewModifier {
    let store: AppStore
    @ObservedObject var account: AppAccountManager
    let scenePhase: ScenePhase
    let onOpenURL: (URL) -> Void
    let onSpotlightActivity: (NSUserActivity) -> Void
    let onAppear: () -> Void
    let onScenePhaseChanged: (ScenePhase) -> Void
    let onStandaloneModeChanged: (Bool) -> Void
    let onExternalRestrictedChanged: (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .onOpenURL(perform: onOpenURL)
            .onContinueUserActivity(CSSearchableItemActionType, perform: onSpotlightActivity)
            .onAppear(perform: onAppear)
            .onChange(of: scenePhase, perform: onScenePhaseChanged)
            .onChange(of: store.settings.wumindStandaloneMode, perform: onStandaloneModeChanged)
            .onChange(of: account.isExternalRestricted) { restricted in
                if restricted {
                    store.logout()
                    store.department.disconnect()
                }
                onExternalRestrictedChanged(restricted)
            }
    }
}

private struct RootWorkspacePresentationsModifier: ViewModifier {
    let store: AppStore
    let activeWorkspace: RootView.ActiveWorkspace
    @Binding var openDay: DayKey?
    @Binding var rootSheet: RootView.RootSheet?
    @Binding var camera: Bool
    @Binding var passPlanReading: PassPlan.Reading?
    @Binding var passPlanAutoScan: Bool
    let onReturnHome: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $openDay) { DayEditor(day: $0) }
            .sheet(item: $rootSheet) { sheet in
                RootSheetContentView(
                    sheet: sheet,
                    passPlanReading: $passPlanReading,
                    passPlanAutoScan: $passPlanAutoScan,
                    onClose: { rootSheet = nil }
                )
                .presentationDragIndicator(.visible)
                .scrollDismissesKeyboard(.interactively)
            }
            // 第一次进入值班工作区：设置向导（冷启动停在双卡工作区首页时不弹窗遮挡）
            .fullScreenCover(isPresented: Binding(
                get: { activeWorkspace == .duty && !AppStore.isDemo && !store.settings.onboardingDone },
                set: { if !$0 { store.settings.onboardingDone = true } }
            )) {
                OnboardingView(onReturnHome: onReturnHome)
            }
            .fullScreenCover(isPresented: $camera) {
                CameraPicker { image in
                    if WorkLogStore.shared.addPhoto(image) != nil {
                        ToastCenter.shared.show("照片已存进工作留痕", style: .success)
                    }
                }
                .ignoresSafeArea()
            }
    }
}

private struct RootSheetContentView: View {
    let sheet: RootView.RootSheet
    @Binding var passPlanReading: PassPlan.Reading?
    @Binding var passPlanAutoScan: Bool
    let onClose: () -> Void

    var body: some View {
        destination
            .environment(\.usesDutySurface, true)
            .environment(\.defaultMinListRowHeight, 54)
            .environment(\.floatingTabBarTop, CGFloat.infinity)
            .tint(DS.Palette.accent)
    }

    @ViewBuilder private var destination: some View {
        switch sheet {
        case .workLog:
            NavigationStack {
                WorkLogView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .record: RecorderSheet(autoStart: true)
        case .note: NoteSheet()
        case .whatsNew: WhatsNewView()
        case .notices:
            NavigationStack {
                SiteNoticesView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .passPlan:
            NavigationStack {
                PassPlanView(reading: passPlanReading, autoScan: passPlanAutoScan)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
            .onDisappear {
                passPlanReading = nil
                passPlanAutoScan = false
            }
        case .meeting, .weeklyPlanner:
            NavigationStack {
                DepartmentPlannerView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .rosterLog, .teamChanges:
            NavigationStack {
                Group {
                    if sheet == .rosterLog { RosterLogView() } else { TeamChangesView() }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .site:
            SiteView(isSelected: true, onClose: onClose)
        case .dutyGlobe:
            NavigationStack {
                DutyGlobeView(onClose:onClose)
            }
        case .dutyPlan:
            NavigationStack {
                DutyPlannerView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .forecast:
            NavigationStack {
                DutyForecastView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .restTrend:
            NavigationStack {
                RestTrendView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .diagnostics:
            NavigationStack {
                DiagnosticsView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .handoff:
            let store = AppStore.shared
            let now = Date()
            let today = DayKey(date: now, calendar: .app)
            let window = DutyWorkbench.current(now: now, schedule: store.mySchedule, matcher: store.matcher,
                                               handover: store.settings.dutyStart, calendar: .app)
                ?? DutyWorkbench.Window(
                    day: today,
                    label: "值班",
                    start: today.date(calendar: .app, hour: store.settings.dutyStart.hour, minute: store.settings.dutyStart.minute),
                    end: today.adding(days: 1).date(calendar: .app, hour: store.settings.dutyStart.hour, minute: store.settings.dutyStart.minute)
                )
            NavigationStack {
                DutyHandoffView(window: window, personScope: store.myRosterName ?? store.settings.aliases.first ?? "")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        case .incidents:
            NavigationStack {
                IncidentKnowledgeView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭", action: onClose) } }
            }
        }
    }
}

/// 截图用：按名字打开某一页（只在启动参数 -screen 时用到）
enum ScreenCatalog {
    /// 截长页面的第二、三屏：启动参数 -scrollPage n，页面出来后把最大的那块滚动区域往下翻 n 屏
    @MainActor
    static func scrollIfAsked() {
        let pages = UserDefaults.standard.integer(forKey: "scrollPage")
        guard pages > 0 else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
            guard let scroll = windows.compactMap({ largestScrollView(in: $0) }).first else { return }
            let inset = scroll.adjustedContentInset
            let page = scroll.bounds.height - inset.top - inset.bottom
            let bottom = max(-inset.top, scroll.contentSize.height - scroll.bounds.height + inset.bottom)
            scroll.setContentOffset(CGPoint(x: 0, y: min(-inset.top + CGFloat(pages) * page * 0.9, bottom)), animated: false)
        }
    }

    /// 能竖着滚的里面最大的一块（横着滑的一排组名、7 天不算）
    @MainActor
    private static func largestScrollView(in root: UIView) -> UIScrollView? {
        var best: UIScrollView?
        func walk(_ view: UIView) {
            if let s = view as? UIScrollView, s.contentSize.height > s.bounds.height + 1, s.bounds.width > 200,
               best.map({ s.bounds.width * s.bounds.height > $0.bounds.width * $0.bounds.height }) ?? true {
                best = s
            }
            view.subviews.forEach(walk)
        }
        walk(root)
        return best
    }

    @MainActor @ViewBuilder
    static func view(_ name: String) -> some View {
        let today = DayKey.today
        switch name {
        case "fairness": FairnessView()
        case "preview": RosterPreviewView()
        case "week": WeekRosterView()
        case "swap": SwapHelperView(day: today.adding(days: 1))
        case "ledger": SwapLedgerView()
        case "year": YearStatsView()
        case "summary": YearSummaryView(year: today.year)
        case "check": DataCheckView()
        case "rest": RestTrendView()
        case "forecast": DutyForecastView()
        case "worklog": WorkLogView()
        case "manager": ManagerHomeView()
        case "onboarding": OnboardingView()
        case "profiles": PeopleProfilesView()
        case "rosterlog": RosterLogView()
        case "role": RoleView()
        case "patterns": SchedulePatternsView()
        case "holidays": HolidaysView()
        case "rules": WorkloadRulesView()
        case "team": TeamChangesView()
        case "leave": LeavePlannerView()
        case "automation": AutomationGuideView()
        case "backup": BackupView()
        case "diagnostics": DiagnosticsView()
        case "search": MemberSearchView()
        case "day": DayEditor(day: today)
        case "roster": DayRosterView(day: today)
        case "site": SiteView(isSelected: true)
        case "statsHub": StatsHubView()
        case "holidayduty": HolidayDutyView()
        case "meeting", "weeklyPlanner": DepartmentPlannerView()
        case "weeklyPlannerHistory":
            DepartmentPlannerDemo(app: AppStore.shared, initialTab: .history)
        case "weeklyPlannerAdmin":
            DepartmentPlannerDemo(app: AppStore.shared, initialTab: .organization)
        case "todayLayout": TodayLayoutView()
        case "years": MultiYearStatsView()
        case "passPlan": PassPlanView(reading: PassPlan.Reading(rows: PassPlanView.demoRows, layout: nil))
        case "passPlanOperators": PassPlanOperatorsView()
        case "rulesExplain": RulesExplainView()
        case "allFeatures": AllFeaturesView()
        case "game", "games": GamesHomeView()
        case "tiles": TileGameHomeView()
        case "gameBoard": TileBoardView(play: TilePlay(level: .normal, seed: 2026, mode: .solo), race: nil)
        case "arena": ArenaHomeView()
        // Preserve the original/legacy asset comparison fixture independently
        // from the three-hero lobby used by the real entry flow.
        case "arenaRangerComparison": ArenaHomeView(threeHeroSample: false)
        #if DEBUG
        case "arenaRoomReady", "arenaRoomWaiting":
            ArenaRoomView(lobby: ArenaLobby(room: GameRoom.arenaPreview(waiting: name == "arenaRoomWaiting"),
                                           mode: .teamFight, brawler: .ranger), previewOnly: true)
        #endif
        case "arenaSampleReview", "arenaSampleMapReview": ArenaSampleReview(onClose: {}, onPlay: {}, initialPage: name == "arenaSampleMapReview" ? 1 : 0)
        case "arenaDiagnostics": ArenaDiagnosticSuiteView()
        case "arenaBenchmark": ArenaPlayView(setup: ArenaController.Setup(mode: .zone, brawler: .ranger, name: "压测", level: 3,
                                                                           loadout: ArenaLoadout.basic(.ranger, level: 3), benchmark: true))
        case "arenaSampleBenchmark", "arenaHarborBenchmark": ArenaPlayView(setup: ArenaController.Setup(mode: .zone, brawler: .ranger, name: "样板对照", level: 3,
            loadout: ArenaLoadout.basic(.ranger, level: 3), benchmark: true, qualitySample: true, benchmarkTwinGates: name == "arenaHarborBenchmark"))
        case "arenaPlay": ArenaPlayView(setup: ArenaController.Setup(mode: .teamFight, brawler: .knight, name: "我", level: 3,
                                                                     loadout: ArenaLoadout.basic(.knight, level: 3)))
        case "arenaShowdown": ArenaPlayView(setup: ArenaController.Setup(mode: .showdown, brawler: .mage, name: "我"))
        case "arenaZone": ArenaPlayView(setup: ArenaController.Setup(mode: .zone, brawler: .necromancer, name: "我", level: 5,
                                                                     loadout: ArenaLoadout.basic(.necromancer, level: 5)))
        case "arenaBall": ArenaPlayView(setup: ArenaController.Setup(mode: .ball, brawler: .ranger, name: "我"))
        case "arenaHeist": ArenaPlayView(setup: ArenaController.Setup(mode: .heist, brawler: .mage, name: "我"))
        case "arenaBoss": ArenaPlayView(setup: ArenaController.Setup(mode: .boss, brawler: .knight, name: "我", level: 9,
                                                                     loadout: ArenaLoadout.basic(.knight, level: 9)))
        case "arenaVersus": ArenaPlayView(setup: ArenaController.Setup(mode: .teamFight, brawler: .knight, name: "我", level: 7,
                                                                       loadout: ArenaLoadout.basic(.knight, level: 7), demo: .versus))
        case "arenaResult": ArenaPlayView(setup: ArenaController.Setup(mode: .teamFight, brawler: .ranger, name: "我", level: 4,
                                                                       loadout: ArenaLoadout.basic(.ranger, level: 4), demo: .result))
        case "arenaStory": ArenaStoryView(brawler: .knight, partners: [.ranger, .mage], name: "我")
        case "arenaTalk": ArenaStoryView(brawler: .knight, partners: [.ranger, .mage], name: "我", showIntro: true)
        case "arenaSeason": NavigationStack { ArenaSeasonSheet() }
        case "wumindAdminBilling": WuMindAdminBillingView()
        default: TodayView()
        }
    }
}

/// 向系统要一点后台时间（打开 App 马上离开时把同步做完）；时间到了先做 onExpire 再交还
@MainActor
final class BackgroundAssertion {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin(name: String = "foreground-sync", onExpire: @escaping @MainActor () -> Void) {
        if id != .invalid { end() }
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                onExpire()
                self?.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
