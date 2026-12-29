import Charts
import SafariServices
import SwiftUI
import UIKit

/// The department report has its own login. Do not use the WorkBuddy
/// session observer, the roster login helper, or an authenticated URLRequest.
struct WeeklyReportBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct WeeklyPlannerHomeCard: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @EnvironmentObject private var department: SatOpsAccount

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            NavigationLink { DepartmentPlannerView() } label: {
                HStack(spacing: DS.Space.s) {
                    IconBadge(icon: "rectangle.3.group.bubble", size: 40)
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text("部门周工作台").font(DS.Font.headline).foregroundStyle(.primary)
                        if let session = department.workspace {
                            DepartmentWeekSummary(workspace: session)
                        } else {
                            Text("我的工作 · 部门看板 · 周例会")
                                .font(DS.Font.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("weekly.report.home")
            Divider()
            NavigationLink { WeeklyPlannerView() } label: {
                HStack {
                    Label("WorkBuddy 记录", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption)
                }
                .font(DS.Font.callout)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("weekly.workbuddy.home")
            if store.prefersWeeklyPlannerCard {
                DisclosureGroup("WorkBuddy 本周摘要") { workBuddySummary }
                    .font(DS.Font.callout)
            }
        }
        .card()
    }

    private var workBuddySummary: some View {
        let thisWeek = WeeklyWeek.weekKey(of: Date())
        let todayISO = WeeklyWeek.todayISO()
        let snap = store.weeklyPlanner.snapshot
        let weekWorks = snap.works.filter { $0.weekKey == thisWeek }
        let kpi = WeeklyPlannerAnalytics.kpi(for: weekWorks, todayISO: todayISO)
        let myPending = store.myPendingWeeklyWorks(weekKey: thisWeek, todayISO: todayISO)
        let deptOverdue = weekWorks.filter { WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO) }
        let topItems: [WeeklyWork] = {
            let myIDs = Set(myPending.map(\.id))
            let combined = myPending + deptOverdue.filter { !myIDs.contains($0.id) }
            return Array(combined.prefix(3))
        }()

        return VStack(alignment: .leading, spacing: DS.Space.xs) {
            if weekWorks.isEmpty {
                Text("本周暂无工作记录").font(DS.Font.callout).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                    Text("\(kpi.planCompletionRate)%")
                        .font(DS.Font.number)
                        .foregroundStyle(kpi.planCompletionRate >= 80 ? DS.Palette.success : (kpi.planCompletionRate >= 50 ? DS.Palette.accent : DS.Palette.danger))
                    Text("计划完成率")
                        .font(DS.Font.headline)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Text("共 \(kpi.total) 项 · 延期 \(kpi.delayed)")
                        .font(DS.Font.caption)
                        .foregroundStyle(kpi.delayed > 0 ? DS.Palette.danger : .secondary)
                }

                // 4 项紧凑 KPI 速览条（与网页版总览 100% 同口径）
                HStack(spacing: DS.Space.xs) {
                    homeMiniMetric(label: "已完成", value: "\(kpi.done)", extra: "\(kpi.overallRate)%", color: DS.Palette.success)
                    homeMiniMetric(label: "计划中", value: "\(kpi.planningCount)", extra: nil, color: DS.Palette.accent)
                    homeMiniMetric(label: "应统计", value: "\(kpi.actualDoneCount)/\(kpi.dueCount)", extra: nil, color: .indigo)
                    homeMiniMetric(label: "未来计划", value: "\(kpi.futurePlanCount)", extra: nil, color: .secondary)
                }
                .padding(.vertical, 4)

                if !myPending.isEmpty {
                    let myDelayed = myPending.filter { WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO) }.count
                    Label(
                        myDelayed > 0 ? "我本周待推进 \(myPending.count) 项（含 \(myDelayed) 项超期/延期）" : "我本周待推进 \(myPending.count) 项",
                        systemImage: "person.crop.circle.fill"
                    )
                    .font(DS.Font.caption.weight(.semibold))
                    .foregroundStyle(myDelayed > 0 ? DS.Palette.danger : DS.Palette.accent)
                }

                ForEach(topItems) { item in
                    let overdue = WeeklyPlannerAnalytics.isOverdue(item, todayISO: todayISO)
                    let owner = item.ownerName ?? snap.profile(for: item.ownerID)?.displayName ?? ""
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                        Circle()
                            .fill(overdue ? DS.Palette.danger : WeeklyPlannerStyle.color(for: item.status))
                            .frame(width: 6, height: 6)
                        Text(item.title)
                            .font(DS.Font.caption)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(owner.isEmpty ? "" : "\(owner) · ")\(item.progress)%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(overdue ? DS.Palette.danger : .secondary)
                    }
                }

                if let sync = store.weeklyPlanner.lastSync {
                    Text("截至 \(todayISO) · 同步于 \(sync.formatted(.dateTime.month().day().hour().minute()))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func homeMiniMetric(label: String, value: String, extra: String?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
                if let extra {
                    Text(extra)
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(DS.Palette.surfaceSunken.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - 主视图：部门周工作台（6 大网页级模块 + iPad 侧边栏分栏）

struct WeeklyPlannerView: View {
    enum PlannerTab: String, CaseIterable, Identifiable {
        case dashboard = "看板"
        case hours = "工时填报"
        case mine = "我的"
        case department = "部门"
        case meeting = "周例会"
        case history = "历史"
        case organization = "组织"

        var id: String { rawValue }

        var fullTitle: String {
            switch self {
            case .dashboard: return "完成情况看板"
            case .hours: return "工时填报"
            case .mine: return "我的工作"
            case .department: return "部门工作总览"
            case .meeting: return "周例会现场"
            case .history: return "历史与记录"
            case .organization: return "组织与权限"
            }
        }

        var icon: String {
            switch self {
            case .dashboard: return "chart.bar.xaxis"
            case .hours: return "clock.badge.checkmark"
            case .mine: return "doc.text"
            case .department: return "person.2"
            case .meeting: return "calendar"
            case .history: return "clock.arrow.circlepath"
            case .organization: return "gearshape"
            }
        }

        var sidebarSection: String {
            switch self {
            case .dashboard, .hours: return "概览"
            case .mine, .department, .meeting: return "工作"
            case .history, .organization: return "管理"
            }
        }
    }

    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var activeTab: PlannerTab = .dashboard
    @State private var weekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var dashboardStartWeekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var dashboardEndWeekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var deptGroupFilter: String = ""
    @State private var deptOwnerFilter: String = ""
    @State private var showingLogin = false
    @State private var forceClearLogin = false
    @State private var showingWebFallback = false
    @State private var showingDepartment = false
    @State private var changingPassword = false
    @State private var showingConnection = false
    @State private var showingWorkLogImport = false
    @State private var editorContext: WorkEditorContext?
    @State private var workToDelete: WeeklyWork?
    @State private var confirmingSignOut = false

    // 首次建档表单状态
    @State private var onboardName = ""
    @State private var onboardGroupID = ""
    @State private var submittingOnboard = false

    init(initialTab: PlannerTab = .dashboard) {
        _activeTab = State(initialValue: initialTab)
    }

    struct WorkEditorContext: Identifiable {
        let id = UUID()
        let editing: WeeklyWork?
        let itemType: WeeklyItemType
        let ownerID: String?
    }

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }
    private var pendingApprovalCount: Int {
        snap.profiles.filter { !$0.deleted && !$0.approved }.count
    }

    private var showsWeekNavigator: Bool {
        activeTab == .mine || activeTab == .department || activeTab == .meeting
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.reloadNeeded {
                AppErrorBannerCard(message: "修改已提交，列表尚未更新。请刷新核对，无需再次提交。", retryTitle: "刷新") {
                    Task { await store.refreshWeeklyPlannerDetached() }
                }
                .padding(.horizontal, DS.Space.m)
            }
            if !store.isSatOps && store.weeklyPlannerNeedsRelogin && (store.isWeeklyPlannerSignedIn || !snap.works.isEmpty || !snap.profiles.isEmpty) {
                reloginBanner
            }

            Group {
                if store.isSatOps && (!store.isWeeklyPlannerSignedIn || me == nil) {
                    ProgressView()
                } else if !store.isWeeklyPlannerSignedIn && snap.works.isEmpty && snap.profiles.isEmpty {
                    unauthenticatedView
                } else if store.isWeeklyPlannerSignedIn && !AppStore.isDemo && store.weeklyPlanner.lastSync == nil && store.isSyncingWeeklyPlanner && snap.works.isEmpty && snap.profiles.isEmpty {
                    VStack(spacing: DS.Space.m) {
                        ProgressView()
                            .controlSize(.large)
                        Text("正在同步部门周工作台…")
                            .font(DS.Font.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appBackground()
                } else if store.isWeeklyPlannerSignedIn && !AppStore.isDemo && me == nil && store.weeklyPlanner.lastSync != nil && !store.weeklyPlannerNeedsRelogin {
                    onboardingProfileView
                } else if let me, !me.approved && !AppStore.isDemo {
                    pendingApprovalView(me)
                } else {
                    mainWorkspaceView
                }
            }
        }
        .hidesFloatingTabBar()
        .navigationTitle(store.isSatOps ? "部门周工作台" : "WorkBuddy 记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if store.isSyncingWeeklyPlanner {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在同步部门周工作台")
                }

                if activeTab != .hours && store.isWeeklyPlannerSignedIn && (me?.approved == true || AppStore.isDemo) {
                    Button {
                        editorContext = WorkEditorContext(editing: nil, itemType: .plan, ownerID: me?.userID)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增本周工作")
                    .accessibilityIdentifier("weekly.addWork")
                }

                Menu {
                    Button {
                        Task { _ = await store.refreshWeeklyPlanner(silent: false, force: true) }
                    } label: {
                        Label("立即刷新同步", systemImage: "arrow.clockwise")
                    }

                    if store.isWeeklyPlannerSignedIn && (me?.approved == true || !store.isSatOps) {
                        Button {
                            activeTab = .history
                        } label: {
                            Label("历史与记录（22 列 CSV）", systemImage: "clock.arrow.circlepath")
                        }

                        Button {
                            activeTab = .organization
                        } label: {
                            Label(
                                pendingApprovalCount > 0 ? "组织与权限（\(pendingApprovalCount) 待审）" : "组织与权限",
                                systemImage: "person.3.sequence"
                            )
                        }

                        Button {
                            showingWorkLogImport = true
                        } label: {
                            Label("从工作留痕导入本周工作", systemImage: "square.and.arrow.down")
                        }
                    }

                    Divider()

                    if store.isSatOps {
                        if !AppStore.isDemo {
                            Button { changingPassword = true } label: { Label("修改密码", systemImage: "lock") }
                            Button("退出部门账号", role: .destructive) { confirmingSignOut = true }
                        }
                    } else {
                        Button { showingDepartment = true } label: {
                            Label("部门周工作台", systemImage: "rectangle.3.group.bubble")
                        }
                        .accessibilityIdentifier("weekly.report.open")
                        Button { showingConnection = true } label: {
                            Label("工作台连接与设置", systemImage: "gearshape")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("工作台更多选项")
            }
        }
        .navigationDestination(isPresented: $showingDepartment) { DepartmentPlannerView() }
        .navigationDestination(isPresented: $changingPassword) { SatOpsLoginForm() }
        .sheet(isPresented: $showingLogin) {
            WorkBuddyAuthSheet(
                urlString: store.weeklyPlanner.nativeConnectionURL,
                captureAndDismiss: true,
                clearStaleSession: forceClearLogin || store.weeklyPlannerNeedsRelogin,
                rejectedAccessToken: store.weeklyPlannerNeedsRelogin ? WorkBuddySessionCredentials.loadFromKeychain()?.accessToken : nil,
                onAppearanceChange: { presented in
                    store.isWeeklyPlannerLoginPresented = presented
                    if !presented { forceClearLogin = false }
                }
            ) { creds in
                await store.completeWeeklyPlannerSignIn(creds)
            }
        }
        .sheet(isPresented: $showingWebFallback) {
            WorkBuddyAuthSheet(
                urlString: store.weeklyPlanner.nativeConnectionURL,
                captureAndDismiss: false,
                onSignedIn: { creds in
                    await store.completeWeeklyPlannerSignIn(creds)
                }
            )
        }
        .sheet(isPresented: $showingConnection) {
            WeeklyPlannerConnectionSheet(
                weekKey: weekKey,
                onRequestLogin: {
                    forceClearLogin = true
                    showingLogin = true
                },
                onRequestWebFallback: { showingWebFallback = true }
            )
        }
        .sheet(isPresented: $showingWorkLogImport) {
            WeeklyWorkLogImportSheet(weekKey: weekKey)
        }
        .sheet(item: $editorContext) { ctx in
            WeeklyWorkEditorSheet(
                editing: ctx.editing,
                defaultWeekKey: weekKey,
                defaultItemType: ctx.itemType,
                defaultOwnerID: ctx.ownerID
            )
        }
        .confirmationDialog("删除这条工作项？",
                            isPresented: Binding(get: { workToDelete != nil }, set: { if !$0 { workToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("确认删除", role: .destructive) {
                if let target = workToDelete {
                    workToDelete = nil
                    Task { await store.deleteWeeklyWork(target) }
                }
            }
            Button("取消", role: .cancel) { workToDelete = nil }
        } message: {
            Text("删除「\(workToDelete?.title ?? "")」后会同步从当前工作台移除。")
        }
        .confirmationDialog("退出部门周工作台登录？", isPresented: $confirmingSignOut, titleVisibility: .visible) {
            Button("确认退出", role: .destructive) {
                Task { await store.signOutWeeklyPlanner() }
            }
            Button("取消", role: .cancel) {}
        }
        .task {
            if store.isWeeklyPlannerSignedIn && !AppStore.isDemo {
                await store.refreshWeeklyPlannerIfDue()
            }
        }
    }

    // MARK: - 未登录引导页

    private var unauthenticatedView: some View {
        ScrollView {
            VStack(spacing: DS.Space.m) {
                DutySecondaryBanner(
                    title: "WorkBuddy 同步",
                    subtitle: "登录后查看以往工作、周例会和历史记录。",
                    icon: "calendar"
                )
                AppPrimaryCTA(title: "登录 WorkBuddy", icon: "person.badge.key") {
                    showingLogin = true
                }
                .accessibilityIdentifier("weekly.workbuddy.login")
                VStack(spacing: DS.Space.s) {
                    Button {
                        showingDepartment = true
                    } label: {
                        Label("部门周工作台", systemImage: "rectangle.3.group.bubble")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("weekly.report.primary")
                    .buttonStyle(.bordered)
                    Button {
                        showingConnection = true
                    } label: {
                        Label("工作台地址与连接设置", systemImage: "gearshape")
                    }
                }
                .font(DS.Font.callout)
            }
            .padding(DS.Space.m)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
        }
        .appBackground()
    }

    // MARK: - 首次建档 / 待审批状态页

    private var onboardingProfileView: some View {
        Form {
            Section {
                DutySecondaryBanner(
                    title: "首次使用 · 完善个人资料",
                    subtitle: "填写姓名并选择所属分组后即可提交给管理员审批加入部门周工作台。",
                    icon: "person.crop.circle.badge.plus",
                    color: DS.Palette.accent,
                    badge: "建档"
                )
            }
            Section("个人资料") {
                TextField("真实姓名（必填）", text: $onboardName)
                Picker("所属分组", selection: $onboardGroupID) {
                    Text("暂不选择").tag("")
                    ForEach(snap.groups) { g in
                        Text(g.name).tag(g.idString)
                    }
                }
            }
            Section {
                Button {
                    Task {
                        submittingOnboard = true
                        _ = await store.bootstrapWeeklyProfile(
                            displayName: onboardName,
                            groupID: onboardGroupID.isEmpty ? nil : onboardGroupID
                        )
                        submittingOnboard = false
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text(submittingOnboard ? "提交中…" : "提交建档申请")
                            .bold()
                        Spacer()
                    }
                }
                .disabled(submittingOnboard || onboardName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .appList()
        .onAppear {
            if onboardName.isEmpty, let alias = store.settings.aliases.first {
                onboardName = alias
            }
        }
    }

    private func pendingApprovalView(_ profile: WeeklyProfile) -> some View {
        ScrollView {
            VStack(spacing: DS.Space.m) {
                AppEmptyStateCard(
                    icon: "clock.badge.checkmark",
                    title: "等待管理员审批加入",
                    message: "您的申请（\(profile.displayName)）已提交，管理员或主任批准后即可进入工作台。"
                )
                AppPrimaryCTA(title: "刷新审批状态", icon: "arrow.clockwise") {
                    Task { _ = await store.refreshWeeklyPlanner(silent: false, force: true) }
                }
            }
            .padding(DS.Space.m)
        }
        .appBackground()
    }

    private var reloginBanner: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(DS.Palette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("登录状态已过期")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("当前显示本地缓存，重新登录后恢复实时同步")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Space.xs)
            Button("重新登录") { showingLogin = true }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("weekly.relogin.button")
        }
        .padding(.horizontal, DS.Space.m)
        .padding(.vertical, DS.Space.s)
        .background(DS.Palette.warning.opacity(0.14))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    // MARK: - 已登录主工作台（iPad 侧边分栏 + iPhone 顶部 6 模块胶囊条）

    private var mainWorkspaceView: some View {
        GeometryReader { geo in
            let useSidebar = horizontalSizeClass == .regular && geo.size.width >= 760
            if useSidebar {
                HStack(spacing: 0) {
                    ipadSidebar
                        .frame(width: 224)
                    Divider()
                    VStack(spacing: 0) {
                        if activeTab != .hours {
                            ipadContentHeader
                            Divider()
                        }
                        if showsWeekNavigator {
                            weekNavigatorBar
                                .padding(.horizontal, DS.Space.m)
                                .padding(.vertical, DS.Space.xs)
                                .background(DS.Palette.cardSurface)
                            Divider()
                        }
                        activeTabContent
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 0) {
                    VStack(spacing: DS.Space.xs) {
                        if showsWeekNavigator {
                            weekNavigatorBar
                        }
                        compactTabStrip
                    }
                    .padding(.horizontal, DS.Space.m)
                    .padding(.vertical, DS.Space.xs)
                    .background(activeTab == .hours ? HoursInk.sky : DS.Palette.cardSurface)

                    if activeTab != .hours { Divider() }

                    activeTabContent
                }
            }
        }
        .appBackground()
    }

    private var ipadSidebar: some View {
        let hours = activeTab == .hours
        let sidebarText = hours ? HoursInk.text : Color.white
        let sidebarAccent = hours ? HoursInk.action : DS.Palette.accent
        let selectedText = hours ? HoursInk.onAction : Color.white
        let sections: [(title: String, tabs: [PlannerTab])] = [
            ("概览", store.isSatOps ? [.dashboard, .hours] : [.dashboard]),
            ("工作", [.mine, .department, .meeting]),
            ("管理", [.history, .organization]),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(sidebarAccent)
                    .frame(width: 34, height: 34)
                    .overlay(
                        Image(systemName: "square.grid.2x2.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(selectedText)
                    )
                Text(store.isSatOps ? "部门周工作台" : "WorkBuddy")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(sidebarText)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections, id: \.title) { sec in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sec.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(sidebarText.opacity(hours ? 0.72 : 0.45))
                                .padding(.horizontal, 14)
                                .padding(.bottom, 2)
                            ForEach(sec.tabs) { tab in
                                let selected = activeTab == tab
                                Button {
                                    Haptics.tap()
                                    activeTab = tab
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: tab.icon)
                                            .font(.subheadline.weight(.semibold))
                                            .frame(width: 20)
                                        Text(tab.fullTitle)
                                            .font(.subheadline.weight(selected ? .semibold : .regular))
                                        Spacer()
                                        if tab == .organization && pendingApprovalCount > 0 && WeeklyPermissions.canManageSettings(me: me) {
                                            Text("\(pendingApprovalCount)")
                                                .font(.caption2.weight(.bold).monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(DS.Palette.warning, in: Capsule())
                                                .foregroundStyle(.black)
                                        }
                                    }
                                    .foregroundStyle(selected ? selectedText : sidebarText.opacity(0.76))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(selected ? sidebarAccent : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 10) {
                Divider().overlay(sidebarText.opacity(0.12))
                if let me {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(sidebarAccent)
                            .frame(width: 32, height: 32)
                            .overlay(
                                Text(String(me.displayName.prefix(1)))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(selectedText)
                            )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(me.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(sidebarText)
                            Text(me.role.label)
                                .font(.caption2)
                                .foregroundStyle(sidebarText.opacity(0.60))
                        }
                        Spacer()
                    }
                }
                if !AppStore.isDemo {
                    Button {
                        confirmingSignOut = true
                    } label: {
                        Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(sidebarText.opacity(0.78))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(sidebarText.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
        .background(hours ? HoursInk.wash : Color(red: 0.08, green: 0.10, blue: 0.16))
    }

    private var ipadContentHeader: some View {
        let currentWeek = WeeklyWeek.weekKey(of: Date())
        let roleText = me.map { "\($0.displayName)（\($0.role.label)）" } ?? ""
        return HStack(spacing: DS.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(activeTab.fullTitle)
                    .font(.title3.weight(.bold))
                Text("当前周次 \(currentWeek)" + (roleText.isEmpty ? "" : " · \(roleText)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { _ = await store.refreshWeeklyPlanner(silent: false, force: true) }
            } label: {
                HStack(spacing: 5) {
                    if store.isSyncingWeeklyPlanner {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text("刷新")
                }
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(store.isSyncingWeeklyPlanner)
        }
        .padding(.horizontal, DS.Space.l)
        .padding(.vertical, DS.Space.s)
        .background(DS.Palette.cardSurface)
    }

    @ViewBuilder private var compactTabStrip: some View {
        if activeTab == .hours && store.isSatOps {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(PlannerTab.allCases) { tab in
                        Button {
                            Haptics.tap()
                            activeTab = tab
                        } label: {
                            HStack(spacing: 5) {
                                Text(tab.rawValue)
                                    .font(.subheadline.weight(tab == .hours ? .bold : .regular))
                                if tab == .organization && pendingApprovalCount > 0 && WeeklyPermissions.canManageSettings(me: me) {
                                    Text(String(pendingApprovalCount)).font(.caption.bold())
                                        .foregroundStyle(HoursInk.warning)
                                }
                            }
                            .foregroundStyle(tab == .hours ? HoursInk.text : HoursInk.muted)
                            .frame(minWidth: 44, minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if tab == .hours {
                                    Capsule().fill(HoursInk.accent).frame(width: 24, height: 3)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tab == .hours ? .isSelected : [])
                    }
                }
            }
        } else {
            standardTabStrip
        }
    }

    private var standardTabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(PlannerTab.allCases.filter { store.isSatOps || $0 != .hours }) { tab in
                    let selected = activeTab == tab
                    Button {
                        Haptics.tap()
                        activeTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.icon)
                                .font(.caption2.weight(.semibold))
                            Text(tab.rawValue)
                                .font(.caption.weight(.semibold))
                            if tab == .organization && pendingApprovalCount > 0 && WeeklyPermissions.canManageSettings(me: me) {
                                Text("\(pendingApprovalCount)")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(selected ? Color.white.opacity(0.28) : DS.Palette.warning, in: Capsule())
                                    .foregroundStyle(selected ? .white : .black)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(selected ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                        .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch activeTab {
        case .hours:
            if store.isSatOps, let me, me.active, me.approved, !me.deleted {
                DutyHoursView(department: me.userID).id(me.userID)
            }
        case .dashboard:
            WeeklyDashboardTab(
                startWeekKey: $dashboardStartWeekKey,
                endWeekKey: $dashboardEndWeekKey,
                onDrillDownGroup: { gid, targetWeek in
                    weekKey = targetWeek
                    deptGroupFilter = gid
                    deptOwnerFilter = ""
                    activeTab = .department
                },
                onDrillDownOwner: { ownerID, targetWeek in
                    weekKey = targetWeek
                    deptGroupFilter = ""
                    deptOwnerFilter = ownerID
                    activeTab = .department
                }
            )
        case .mine:
            WeeklyMyWorksTab(
                weekKey: weekKey,
                onAdd: { itemType in
                    editorContext = WorkEditorContext(editing: nil, itemType: itemType, ownerID: me?.userID)
                },
                onEdit: { work in
                    editorContext = WorkEditorContext(editing: work, itemType: work.itemType, ownerID: work.ownerID)
                },
                onDelete: { work in
                    workToDelete = work
                },
                onImportWorkLog: {
                    showingWorkLogImport = true
                }
            )
        case .department:
            WeeklyDepartmentTab(
                weekKey: weekKey,
                selectedGroupID: $deptGroupFilter,
                selectedOwnerID: $deptOwnerFilter,
                onAddForOthers: {
                    editorContext = WorkEditorContext(editing: nil, itemType: .work, ownerID: me?.userID)
                },
                onEdit: { work in
                    editorContext = WorkEditorContext(editing: work, itemType: work.itemType, ownerID: work.ownerID)
                },
                onDelete: { work in
                    workToDelete = work
                }
            )
        case .meeting:
            WeeklyMeetingTab(
                weekKey: weekKey,
                onEditWork: { work in
                    editorContext = WorkEditorContext(editing: work, itemType: work.itemType, ownerID: work.ownerID)
                }
            )
        case .history:
            WeeklyHistoryAndLogsView(
                embedded: true,
                onEditWork: { work in
                    editorContext = WorkEditorContext(editing: work, itemType: work.itemType, ownerID: work.ownerID)
                }
            )
        case .organization:
            WeeklyAdminView(
                embedded: true,
                onOpenGroupWorks: { group in
                    deptGroupFilter = group.idString
                    deptOwnerFilter = ""
                    activeTab = .department
                },
                onOpenMemberWorks: { member in
                    deptGroupFilter = ""
                    deptOwnerFilter = member.userID
                    activeTab = .department
                },
                onAddWorkForMember: { member in
                    editorContext = WorkEditorContext(editing: nil, itemType: .work, ownerID: member.userID)
                },
                onEditWork: { work in
                    editorContext = WorkEditorContext(editing: work, itemType: work.itemType, ownerID: work.ownerID)
                }
            )
        }
    }

    private var weekNavigatorBar: some View {
        let currentWeek = WeeklyWeek.weekKey(of: Date())
        let rng = WeeklyWeek.range(of: weekKey)?.label
        return HStack(spacing: DS.Space.s) {
            Button {
                weekKey = WeeklyWeek.shift(weekKey, by: -1)
            } label: {
                Image(systemName: "chevron.left.circle.fill")
                    .font(.title3)
                    .foregroundStyle(DS.Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换上一周")

            VStack(spacing: 1) {
                HStack(spacing: 6) {
                    Text(weekKey)
                        .font(DS.Font.headline.monospacedDigit())
                    if weekKey == currentWeek {
                        WeeklyTagPill(text: "本周", color: DS.Palette.accent)
                    }
                }
                if let rng {
                    Text(rng)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)

            if weekKey != currentWeek {
                Button("回本周") {
                    weekKey = currentWeek
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            }

            Button {
                weekKey = WeeklyWeek.shift(weekKey, by: 1)
            } label: {
                Image(systemName: "chevron.right.circle.fill")
                    .font(.title3)
                    .foregroundStyle(DS.Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换下一周")
        }
    }
}

// MARK: - Tab 1: 完成情况看板（100% 对齐 WorkBuddy 网页版：周次日期双向联动 + 5 张 KPI 卡 + 状态饼图 + 按周趋势 + 分组完成表 + 人员计划清单）

private struct WeeklyDashboardTab: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var startWeekKey: String
    @Binding var endWeekKey: String
    let onDrillDownGroup: (String, String) -> Void
    let onDrillDownOwner: (String, String) -> Void

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var todayISO: String { WeeklyWeek.todayISO() }
    private var currentWeekKey: String { WeeklyWeek.weekKey(of: Date()) }

    private var effectiveStartWeek: String { min(startWeekKey, endWeekKey) }
    private var effectiveEndWeek: String { max(startWeekKey, endWeekKey) }

    private var weekChoices: [String] {
        var set = Set(WeeklyWeek.availableWeeks(from: snap.works, around: currentWeekKey))
        set.insert(startWeekKey)
        set.insert(endWeekKey)
        return set.sorted(by: >)
    }

    private var scopedWorks: [WeeklyWork] {
        WeeklyPlannerAnalytics.worksInRange(snap.works, from: effectiveStartWeek, to: effectiveEndWeek)
    }

    private var startDateBinding: Binding<Date> {
        Binding(
            get: { WeeklyWeek.mondayDate(of: startWeekKey) ?? Date() },
            set: { newDate in
                let wk = WeeklyWeek.weekKey(of: newDate)
                guard !wk.isEmpty else { return }
                startWeekKey = wk
                if endWeekKey < wk { endWeekKey = wk }
            }
        )
    }

    private var endDateBinding: Binding<Date> {
        Binding(
            get: { WeeklyWeek.sundayDate(of: endWeekKey) ?? Date() },
            set: { newDate in
                let wk = WeeklyWeek.weekKey(of: newDate)
                guard !wk.isEmpty else { return }
                endWeekKey = wk
                if startWeekKey > wk { startWeekKey = wk }
            }
        )
    }

    var body: some View {
        let kpi = WeeklyPlannerAnalytics.kpi(for: scopedWorks, todayISO: todayISO)
        let groupStats = WeeklyPlannerAnalytics.groupStats(
            works: scopedWorks, groups: snap.groups, profiles: snap.profiles, todayISO: todayISO
        )
        let weekList = WeeklyWeek.weeksBetween(from: effectiveStartWeek, to: effectiveEndWeek)
        let weeklyStats = WeeklyPlannerAnalytics.weeklyStats(works: scopedWorks, weekList: weekList, todayISO: todayISO)
        let overduePeople = WeeklyPlannerAnalytics.personRollups(works: scopedWorks) {
            WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO)
        }
        let planningPeople = WeeklyPlannerAnalytics.personRollups(works: scopedWorks) {
            WeeklyPlannerAnalytics.isPendingFuturePlan($0, todayISO: todayISO)
        }

        GeometryReader { geo in
            let isWide = horizontalSizeClass == .regular && geo.size.width >= 680

            ScrollView {
                VStack(spacing: DS.Space.m) {
                    // 1. 周次与日期双向联动筛选卡（单周 / 跨周）
                    dateWeekRangeCard(isWide: isWide)

                    // 2. 部门工作完成情况看板区间横幅
                    VStack(alignment: .leading, spacing: 4) {
                        Text("部门工作完成情况看板")
                            .font(DS.Font.headline)
                        Text("统计区间：\(WeeklyWeek.rangeSummaryText(from: effectiveStartWeek, to: effectiveEndWeek)) · 共 \(kpi.total) 项工作")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()

                    // 3. 网页版同口径 5 张 KPI 指标卡
                    kpiGrid(kpi: kpi, isWide: isWide)

                    // 4. 状态分布饼图 + 按周趋势柱状图（iPad 并排，iPhone 堆叠）
                    if kpi.total > 0 {
                        if isWide {
                            HStack(alignment: .top, spacing: DS.Space.m) {
                                statusPieCard(kpi: kpi)
                                    .frame(maxWidth: .infinity)
                                weeklyTrendCard(stats: weeklyStats)
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            statusPieCard(kpi: kpi)
                            if !weeklyStats.isEmpty {
                                weeklyTrendCard(stats: weeklyStats)
                            }
                        }
                    } else {
                        AppEmptyStateCard(
                            icon: "chart.bar.xaxis",
                            title: "该区间暂无工作记录",
                            message: "调整上方起始/结束周次或日期，或在「我的工作」中新增本周计划。"
                        )
                    }

                    // 5. 各分组完成情况明细表（含工作总数 / 已完成 / 应统计 / 实际完成 / 完成率 / 进度条）
                    if !groupStats.isEmpty {
                        groupStatsTableCard(stats: groupStats)
                    }

                    // 6. 计划清单（按人员统计：人员 / 承担工作 / 待执行计划 / 计划占比）
                    if !planningPeople.isEmpty {
                        planChecklistCard(rollups: planningPeople)
                    }

                    // 7. 应完成未完成 / 延期清单（按人员统计）
                    if !overduePeople.isEmpty {
                        overduePeopleCard(rollups: overduePeople)
                    }
                }
                .padding(DS.Space.m)
                .frame(maxWidth: isWide ? 1140 : DS.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .refreshable {
                await store.refreshWeeklyPlannerDetached(silent: false)
            }
        }
    }

    // MARK: - 周次与日期双向联动筛选卡

    private func dateWeekRangeCard(isWide: Bool) -> some View {
        let presets: [(label: String, span: Int)] = [("本周", 1), ("近4周", 4), ("近8周", 8), ("近12周", 12)]
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            // 快捷区间按钮条
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(presets, id: \.span) { p in
                        let targetStart = p.span == 1 ? currentWeekKey : WeeklyWeek.shift(currentWeekKey, by: -(p.span - 1))
                        let active = effectiveStartWeek == targetStart && effectiveEndWeek == currentWeekKey
                        Button {
                            Haptics.tap()
                            startWeekKey = targetStart
                            endWeekKey = currentWeekKey
                        } label: {
                            Text(p.label)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                                .foregroundStyle(active ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if isWide {
                HStack(spacing: DS.Space.s) {
                    weekPickerBlock(title: "起始周", selection: $startWeekKey, onChange: { newStart in
                        if endWeekKey < newStart { endWeekKey = newStart }
                    })
                    datePickerBlock(title: "起始日期", selection: startDateBinding)
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 16)
                    weekPickerBlock(title: "结束周", selection: $endWeekKey, onChange: { newEnd in
                        if startWeekKey > newEnd { startWeekKey = newEnd }
                    })
                    datePickerBlock(title: "结束日期", selection: endDateBinding)
                }
            } else {
                VStack(spacing: DS.Space.xs) {
                    HStack(spacing: DS.Space.s) {
                        weekPickerBlock(title: "起始周", selection: $startWeekKey, onChange: { newStart in
                            if endWeekKey < newStart { endWeekKey = newStart }
                        })
                        datePickerBlock(title: "起始日期", selection: startDateBinding)
                    }
                    HStack(spacing: DS.Space.s) {
                        weekPickerBlock(title: "结束周", selection: $endWeekKey, onChange: { newEnd in
                            if startWeekKey > newEnd { startWeekKey = newEnd }
                        })
                        datePickerBlock(title: "结束日期", selection: endDateBinding)
                    }
                }
            }

            Text("周次与日期双向联动，可单周或跨周筛选")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .card()
    }

    private func weekPickerBlock(title: String, selection: Binding<String>, onChange: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Menu {
                ForEach(weekChoices, id: \.self) { wk in
                    let lbl = WeeklyWeek.range(of: wk).map { "\(wk) (\($0.label))" } ?? wk
                    Button(lbl) {
                        selection.wrappedValue = wk
                        onChange(wk)
                    }
                }
            } label: {
                let wk = selection.wrappedValue
                let display = WeeklyWeek.range(of: wk).map { "\(wk) (\($0.label))" } ?? wk
                HStack(spacing: 4) {
                    Text(display)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func datePickerBlock(title: String, selection: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            DatePicker(title, selection: selection, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - 5 张 KPI 指标卡（完全对齐网页版）

    private func kpiGrid(kpi: WeeklyPlannerAnalytics.KPI, isWide: Bool) -> some View {
        let cols = isWide
            ? [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
            : [GridItem(.flexible()), GridItem(.flexible())]

        return VStack(spacing: DS.Space.s) {
            LazyVGrid(columns: cols, spacing: DS.Space.s) {
                kpiCard(
                    title: "工作总数",
                    value: "\(kpi.total)",
                    subtitle: "区间内全部工作项",
                    color: .primary
                )
                kpiCard(
                    title: "已完成",
                    value: "\(kpi.done)",
                    subtitle: "占全部工作 \(kpi.overallRate)%",
                    color: DS.Palette.success
                )
                kpiCard(
                    title: "计划中",
                    value: "\(kpi.planningCount)",
                    subtitle: "计划时间未到，不计入完成率",
                    color: .primary
                )
                kpiCard(
                    title: "延期",
                    value: "\(kpi.delayed)",
                    subtitle: "需重点关注",
                    color: DS.Palette.danger
                )
            }

            // 第 5 张核心指标卡：计划完成率（完整呈现截至日期 + 统计项 + 已实际完成 + 未来计划不计）
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("计划完成率")
                        .font(DS.Font.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("截至 \(todayISO)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                    Text("\(kpi.planCompletionRate)%")
                        .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(kpi.planCompletionRate >= 80 ? DS.Palette.success : (kpi.planCompletionRate >= 50 ? DS.Palette.accent : DS.Palette.danger))
                    Text("统计 \(kpi.dueCount) 项，已实际完成 \(kpi.actualDoneCount) 项，未来计划 \(kpi.futurePlanCount) 项不计")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: DS.Space.m)
        }
    }

    private func kpiCard(title: String, value: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(DS.Font.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .card(padding: DS.Space.s)
    }

    // MARK: - 状态分布饼图（兼容 iOS 16.2+）

    private struct PieSlice: Identifiable {
        let id: String
        let count: Int
        let color: Color
    }

    private func statusPieCard(kpi: WeeklyPlannerAnalytics.KPI) -> some View {
        let slices: [PieSlice] = [
            PieSlice(id: "进行中", count: kpi.inProgress, color: Color(red: 0.16, green: 0.44, blue: 0.96)),
            PieSlice(id: "已完成", count: kpi.done, color: Color(red: 0.12, green: 0.68, blue: 0.34)),
            PieSlice(id: "延期", count: kpi.delayed, color: DS.Palette.danger),
            PieSlice(id: "停止", count: kpi.stopped, color: Color(red: 0.58, green: 0.62, blue: 0.69)),
        ].filter { $0.count > 0 }
        let total = max(1, slices.reduce(0) { $0 + $1.count })

        return VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("状态分布")
                .font(DS.Font.headline)

            HStack(alignment: .center, spacing: DS.Space.m) {
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) * 0.46
                    var startAngle = -Double.pi / 2.0
                    for slice in slices {
                        let sweep = (Double(slice.count) / Double(total)) * 2.0 * Double.pi
                        let endAngle = startAngle + sweep
                        var path = Path()
                        path.move(to: center)
                        path.addArc(center: center, radius: radius,
                                    startAngle: .radians(startAngle),
                                    endAngle: .radians(endAngle),
                                    clockwise: false)
                        path.closeSubpath()
                        ctx.fill(path, with: .color(slice.color))
                        if slices.count > 1 {
                            ctx.stroke(path, with: .color(Color(.systemBackground).opacity(0.9)), lineWidth: 1.5)
                        }
                        startAngle = endAngle
                    }
                }
                .frame(width: 146, height: 146)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(slices) { s in
                        let pct = Int((Double(s.count) / Double(total) * 100.0).rounded())
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(s.color)
                                .frame(width: 10, height: 10)
                            Text(s.id)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 4)
                            Text("\(s.count)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(s.color)
                            Text("(\(pct)%)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(minHeight: 162)
        }
        .card()
    }

    // MARK: - 按周趋势分组柱状图（总数 / 完成 / 延期，单周与跨周均展示）

    private struct TrendBarPoint: Identifiable {
        let id: String
        let weekKey: String
        let series: String
        let count: Int
    }

    private func weeklyTrendCard(stats: [WeeklyPlannerAnalytics.WeekStat]) -> some View {
        let points: [TrendBarPoint] = stats.flatMap { item -> [TrendBarPoint] in
            let label = stats.count <= 2 ? item.weekKey : String(item.weekKey.suffix(3))
            return [
                TrendBarPoint(id: "\(item.weekKey)-total", weekKey: label, series: "总数", count: item.total),
                TrendBarPoint(id: "\(item.weekKey)-done", weekKey: label, series: "完成", count: item.done),
                TrendBarPoint(id: "\(item.weekKey)-delayed", weekKey: label, series: "延期", count: item.delayed),
            ]
        }
        let maxVal = max(4, (stats.map(\.total).max() ?? 4))

        return VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("按周趋势")
                    .font(DS.Font.headline)
                Spacer()
                HStack(spacing: 10) {
                    legendDot("总数", Color(red: 0.64, green: 0.69, blue: 0.76))
                    legendDot("完成", Color(red: 0.12, green: 0.68, blue: 0.34))
                    legendDot("延期", DS.Palette.danger)
                }
            }

            Chart(points) { pt in
                BarMark(
                    x: .value("周次", pt.weekKey),
                    y: .value("数量", pt.count)
                )
                .foregroundStyle(by: .value("系列", pt.series))
                .position(by: .value("系列", pt.series))
                .cornerRadius(4)
            }
            .chartForegroundStyleScale([
                "总数": Color(red: 0.64, green: 0.69, blue: 0.76),
                "完成": Color(red: 0.12, green: 0.68, blue: 0.34),
                "延期": DS.Palette.danger,
            ])
            .chartLegend(.hidden)
            .chartYScale(domain: 0...(maxVal + max(2, maxVal / 8)))
            .frame(height: 162)
        }
        .card()
    }

    private func legendDot(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 各分组完成情况明细表（含工作总数 / 已完成 / 应统计 / 实际完成 / 完成率 / 进度条）

    private func groupStatsTableCard(stats: [WeeklyPlannerAnalytics.GroupStat]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 3) {
                Text("各分组完成情况")
                    .font(DS.Font.headline)
                Text("完成率 = 实际完成（完成时间 ≤ 今天） ÷ 应统计，计划时间晚于今天的不计入")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 表头
            HStack(spacing: 6) {
                Text("分组")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("总数")
                    .frame(width: 30, alignment: .trailing)
                Text("完成")
                    .frame(width: 30, alignment: .trailing)
                Text("应统计")
                    .frame(width: 38, alignment: .trailing)
                Text("实完")
                    .frame(width: 30, alignment: .trailing)
                Text("完成率")
                    .frame(width: 44, alignment: .trailing)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)

            Divider()

            ForEach(stats) { gs in
                let barColor: Color = gs.completionRate >= 80
                    ? Color(red: 0.12, green: 0.68, blue: 0.34)
                    : (gs.completionRate >= 50 ? Color(red: 0.16, green: 0.44, blue: 0.96) : DS.Palette.danger)

                Button {
                    Haptics.tap()
                    let gid = String(gs.id)
                    let targetWeek = scopedWorks
                        .filter { ($0.groupID ?? snap.profile(for: $0.ownerID)?.groupID) == gid }
                        .map(\.weekKey)
                        .max() ?? effectiveEndWeek
                    onDrillDownGroup(gid, targetWeek)
                } label: {
                    VStack(spacing: 5) {
                        HStack(spacing: 6) {
                            Text(gs.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(gs.total)")
                                .frame(width: 30, alignment: .trailing)
                            Text("\(gs.done)")
                                .frame(width: 30, alignment: .trailing)
                            Text("\(gs.due)")
                                .frame(width: 38, alignment: .trailing)
                            Text("\(gs.actualDone)")
                                .frame(width: 30, alignment: .trailing)
                            Text("\(gs.completionRate)%")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(barColor)
                                .frame(width: 44, alignment: .trailing)
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                        ProgressView(value: Double(gs.completionRate), total: 100)
                            .tint(barColor)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if gs.id != stats.last?.id {
                    Divider()
                }
            }
        }
        .card()
    }

    // MARK: - 计划清单（按人员统计：人员 / 承担工作 / 待执行计划 / 计划占比）

    private func planChecklistCard(rollups: [WeeklyPlannerAnalytics.PersonRollup]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text("计划清单")
                    .font(DS.Font.headline)
                Text("计划完成时间未到、当前尚未完成的工作（进度 100% 或标为已完成即自动移出）")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Text("人员")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("承担工作")
                    .frame(width: 54, alignment: .center)
                Text("待执行计划")
                    .frame(width: 64, alignment: .center)
                Text("计划占比")
                    .frame(width: 86, alignment: .leading)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)

            Divider()

            ForEach(rollups) { r in
                Button {
                    Haptics.tap()
                    let targetWeek = scopedWorks
                        .filter { $0.ownerID == r.ownerID && WeeklyPlannerAnalytics.isPendingFuturePlan($0, todayISO: todayISO) }
                        .map(\.weekKey)
                        .max()
                        ?? scopedWorks.filter { $0.ownerID == r.ownerID }.map(\.weekKey).max()
                        ?? effectiveEndWeek
                    onDrillDownOwner(r.ownerID, targetWeek)
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name)
                                .font(DS.Font.callout)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("均进度 \(r.avgProgress)%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(r.total)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 54, alignment: .center)
                        Text("\(r.matched)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(DS.Palette.accent)
                            .frame(minWidth: 24, minHeight: 22)
                            .padding(.horizontal, 6)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .frame(width: 64, alignment: .center)
                        HStack(spacing: 5) {
                            ProgressView(value: r.ratio, total: 1.0)
                                .tint(Color(red: 0.16, green: 0.44, blue: 0.96))
                            Text("\(r.ratioPercent)%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)
                        }
                        .frame(width: 86, alignment: .leading)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if r.id != rollups.last?.id {
                    Divider()
                }
            }
        }
        .card()
    }

    // MARK: - 应完成未完成 / 延期（按人汇总）

    private func overduePeopleCard(rollups: [WeeklyPlannerAnalytics.PersonRollup]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label("应完成未完成 / 延期（按人统计）", systemImage: "exclamationmark.triangle.fill")
                .font(DS.Font.headline)
                .foregroundStyle(DS.Palette.danger)
            ForEach(rollups) { r in
                Button {
                    Haptics.tap()
                    let targetWeek = scopedWorks
                        .filter { $0.ownerID == r.ownerID && WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO) }
                        .map(\.weekKey)
                        .max()
                        ?? scopedWorks.filter { $0.ownerID == r.ownerID }.map(\.weekKey).max()
                        ?? effectiveEndWeek
                    onDrillDownOwner(r.ownerID, targetWeek)
                } label: {
                    HStack {
                        Text(r.name)
                            .font(DS.Font.callout)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("共 \(r.total) 项 · 未闭环 \(r.matched) 项" + (r.delayed > 0 ? "（含延期 \(r.delayed)）" : "") + " · 均进度 \(r.avgProgress)%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(DS.Palette.danger)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }
}

// MARK: - Tab 2: 我的工作（计划 / 任务分离 + 滑动快捷操作 + 顺延 + 留痕导入）

private struct WeeklyMyWorksTab: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace

    let weekKey: String
    let onAdd: (WeeklyItemType) -> Void
    let onEdit: (WeeklyWork) -> Void
    let onDelete: (WeeklyWork) -> Void
    let onImportWorkLog: () -> Void

    @State private var carryingOver = false

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }

    private var myWeekWorks: [WeeklyWork] {
        guard let me else { return [] }
        return snap.works.filter { $0.weekKey == weekKey && $0.ownerID == me.userID }
    }

    private var plans: [WeeklyWork] { myWeekWorks.filter { $0.itemType == .plan } }
    private var tasks: [WeeklyWork] { myWeekWorks.filter { $0.itemType == .work } }

    var body: some View {
        let prevWeek = WeeklyWeek.shift(weekKey, by: -1)
        List {
            // 快捷操作栏
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.xs) {
                        Button { onAdd(.plan) } label: {
                            Label("新增计划", systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)

                        Button { onAdd(.work) } label: {
                            Label("新增任务", systemImage: "checklist")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            Task {
                                carryingOver = true
                                _ = await store.carryOverWeeklyWorks(fromWeek: prevWeek, toWeek: weekKey)
                                carryingOver = false
                            }
                        } label: {
                            Label(carryingOver ? "顺延中…" : "顺延上周未完", systemImage: "arrow.uturn.forward")
                        }
                        .buttonStyle(.bordered)
                        .disabled(carryingOver)

                        Button(action: onImportWorkLog) {
                            Label("从留痕转入", systemImage: "camera.viewfinder")
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }

            if myWeekWorks.isEmpty {
                Section {
                    AppEmptyStateCard(
                        icon: "checklist",
                        title: "本周暂无个人工作项",
                        message: "点上方「新增计划 / 新增任务」，或一键顺延上周未完成项、从值班留痕转入。"
                    )
                }
            } else {
                if !plans.isEmpty {
                    Section("工作计划（\(plans.count)）") {
                        ForEach(plans) { w in
                            workListRow(w, showOwner: false)
                        }
                    }
                }
                if !tasks.isEmpty {
                    Section("工作任务（\(tasks.count)）") {
                        ForEach(tasks) { w in
                            workListRow(w, showOwner: false)
                        }
                    }
                }
            }
        }
        .appList()
        .refreshable {
            await store.refreshWeeklyPlannerDetached(silent: false)
        }
    }

    @ViewBuilder
    private func workListRow(_ w: WeeklyWork, showOwner: Bool) -> some View {
        WeeklyWorkRowView(
            work: w,
            snapshot: snap,
            showOwner: showOwner,
            canEdit: true,
            onQuickStatus: { newStatus in
                Task { _ = await store.quickUpdateWeeklyWork(w, status: newStatus) }
            },
            onQuickProgress: { newProgress in
                Task { _ = await store.quickUpdateWeeklyWork(w, progress: newProgress) }
            },
            onTapEdit: { onEdit(w) }
        )
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if w.status != .completed {
                Button {
                    Task {
                        Haptics.success()
                        _ = await store.quickUpdateWeeklyWork(w, status: .completed)
                    }
                } label: {
                    Label("完成", systemImage: "checkmark.circle.fill")
                }
                .tint(DS.Palette.success)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                onDelete(w)
            } label: {
                Label("删除", systemImage: "trash")
            }
            if w.status != .delayed {
                Button {
                    Task { _ = await store.quickUpdateWeeklyWork(w, status: .delayed) }
                } label: {
                    Label("延期", systemImage: "exclamationmark.triangle")
                }
                .tint(DS.Palette.warning)
            }
        }
    }
}

// MARK: - Tab 3: 部门工作（分组/人员/状态多维筛选 + RBAC 权限编辑与代为新增）

private struct WeeklyDepartmentTab: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace

    let weekKey: String
    @Binding var selectedGroupID: String
    @Binding var selectedOwnerID: String
    let onAddForOthers: () -> Void
    let onEdit: (WeeklyWork) -> Void
    let onDelete: (WeeklyWork) -> Void

    @State private var selectedStatus: WeeklyWorkStatus? = nil
    @State private var selectedItemType: WeeklyItemType? = nil
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }

    private var hasActiveFilter: Bool {
        !selectedGroupID.isEmpty
            || !selectedOwnerID.isEmpty
            || selectedStatus != nil
            || selectedItemType != nil
            || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var weekWorks: [WeeklyWork] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return snap.works.filter { w in
            guard w.weekKey == weekKey else { return false }
            let effGroup = w.groupID ?? snap.profile(for: w.ownerID)?.groupID ?? ""
            if !selectedGroupID.isEmpty && effGroup != selectedGroupID { return false }
            if !selectedOwnerID.isEmpty && w.ownerID != selectedOwnerID { return false }
            if let selectedStatus, w.status != selectedStatus { return false }
            if let selectedItemType, w.itemType != selectedItemType { return false }
            if !q.isEmpty {
                let hay = [w.title, w.description ?? "", w.ownerName ?? snap.profile(for: w.ownerID)?.displayName ?? ""]
                if !hay.contains(where: { $0.localizedCaseInsensitiveContains(q) }) { return false }
            }
            return true
        }
    }

    private var groupedSections: [(name: String, items: [WeeklyWork])] {
        let dict = Dictionary(grouping: weekWorks) { w -> String in
            let gid = w.groupID ?? snap.profile(for: w.ownerID)?.groupID
            return snap.groupName(for: gid) ?? "未分组"
        }
        return dict.keys.sorted().map { ($0, dict[$0] ?? []) }
    }

    var body: some View {
        let activeMembers = snap.profiles.filter { !$0.deleted && $0.approved }.sorted { $0.displayName < $1.displayName }
        let todayISO = WeeklyWeek.todayISO()
        let filteredKPI = WeeklyPlannerAnalytics.kpi(for: weekWorks, todayISO: todayISO)

        List {
            Section {
                // 内联搜索栏（替代嵌入 Tab 内的 .searchable，避免与顶部周次条和导航栏冲突）
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("搜部门成员、标题或进展…", text: $query)
                            .font(.subheadline)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($searchFocused)
                            .onSubmit { searchFocused = false }
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("清空搜索")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))

                    if searchFocused {
                        Button("收起") {
                            searchFocused = false
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                        .buttonStyle(.plain)
                    }
                }

                // 分组筛选条
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.xs) {
                        chip("全部组别", active: selectedGroupID.isEmpty) { selectedGroupID = "" }
                        ForEach(snap.groups) { g in
                            chip(g.name, active: selectedGroupID == g.idString) { selectedGroupID = g.idString }
                        }
                    }
                    .padding(.vertical, 2)
                }

                // 状态筛选条
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.xs) {
                        chip("全部状态", active: selectedStatus == nil) { selectedStatus = nil }
                        ForEach(WeeklyWorkStatus.allCases, id: \.self) { st in
                            chip(st.label, active: selectedStatus == st) { selectedStatus = st }
                        }
                    }
                    .padding(.vertical, 2)
                }

                // 类型筛选条（全部 / 计划 / 任务）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.xs) {
                        chip("全部类型", active: selectedItemType == nil) { selectedItemType = nil }
                        ForEach(WeeklyItemType.allCases, id: \.self) { tp in
                            chip(tp.shortLabel, active: selectedItemType == tp) { selectedItemType = tp }
                        }
                    }
                    .padding(.vertical, 2)
                }

                HStack {
                    Picker("人员", selection: $selectedOwnerID) {
                        Text("全部成员").tag("")
                        ForEach(activeMembers) { m in
                            Text(m.displayName).tag(m.userID)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    if hasActiveFilter {
                        Button("重置筛选") {
                            selectedGroupID = ""
                            selectedOwnerID = ""
                            selectedStatus = nil
                            selectedItemType = nil
                            query = ""
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                    }
                    if WeeklyPermissions.canAddForOthers(me: me) {
                        Button(action: onAddForOthers) {
                            Label("代为新增", systemImage: "person.badge.plus")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                // 实时筛选汇总条（与网页版同口径）
                HStack(spacing: DS.Space.s) {
                    Text("共 \(filteredKPI.total) 项")
                        .font(.caption.weight(.semibold).monospacedDigit())
                    Text("已完成 \(filteredKPI.done)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DS.Palette.success)
                    Text("计划中 \(filteredKPI.planningCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DS.Palette.accent)
                    Spacer(minLength: 4)
                    Text("计划完成率 \(filteredKPI.planCompletionRate)%")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(filteredKPI.planCompletionRate >= 80 ? DS.Palette.success : DS.Palette.accent)
                }
            }

            if groupedSections.isEmpty {
                Section {
                    AppEmptyStateCard(
                        icon: "person.3",
                        title: "本周暂无匹配的部门工作",
                        message: "可切换筛选条件、查看其他周次，或新增工作项。"
                    )
                }
            } else {
                ForEach(groupedSections, id: \.name) { sec in
                    Section("\(sec.name)（\(sec.items.count) 项）") {
                        ForEach(sec.items) { w in
                            let editable = WeeklyPermissions.canEditWork(me: me, work: w)
                            WeeklyWorkRowView(
                                work: w,
                                snapshot: snap,
                                showOwner: true,
                                canEdit: editable,
                                onQuickStatus: { newStatus in
                                    Task { _ = await store.quickUpdateWeeklyWork(w, status: newStatus) }
                                },
                                onQuickProgress: { newProgress in
                                    Task { _ = await store.quickUpdateWeeklyWork(w, progress: newProgress) }
                                },
                                onTapEdit: { if editable { onEdit(w) } }
                            )
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                if editable && w.status != .completed {
                                    Button {
                                        Task { _ = await store.quickUpdateWeeklyWork(w, status: .completed) }
                                    } label: {
                                        Label("完成", systemImage: "checkmark.circle.fill")
                                    }
                                    .tint(DS.Palette.success)
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if editable {
                                    Button(role: .destructive) {
                                        onDelete(w)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .appList()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    searchFocused = false
                }
                .fontWeight(.semibold)
            }
        }
        .refreshable {
            searchFocused = false
            await store.refreshWeeklyPlannerDetached(silent: false)
        }
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 4: 周例会现场（会议信息 + 逐项例会备注 + 顺延下周 + 导出纪要）

private struct WeeklyMeetingTab: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace

    let weekKey: String
    let onEditWork: (WeeklyWork) -> Void

    @State private var hasMeetingDate = false
    @State private var meetingDate = Date()
    @State private var location = ""
    @State private var hostUserID = ""
    @State private var notes = ""
    @State private var savingMeeting = false
    @State private var carryingNext = false

    @State private var selectedGroupID = ""
    @State private var expandedNoteWorkID: Int?
    @State private var noteDraft = ""
    @State private var savingNote = false
    @State private var shareFile: WeeklyShareFile?
    @State private var shareText: ShareTextBox?

    struct ShareTextBox: Identifiable {
        let id = UUID()
        let text: String
    }

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }

    private var currentMeeting: WeeklyMeeting? {
        snap.meetings.first { $0.weekKey == weekKey }
    }

    /// 导出纪要时合并当前尚未点「保存」的草稿字段，避免复制/导出漏掉刚填的地点、主持人或决议要点
    private var liveDraftMeeting: WeeklyMeeting {
        let cleanLoc = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return WeeklyMeeting(
            id: currentMeeting?.id ?? 0,
            weekKey: weekKey,
            meetingDate: hasMeetingDate ? WeeklyPlannerStyle.dateToISO(meetingDate) : nil,
            location: cleanLoc.isEmpty ? nil : cleanLoc,
            hostUserID: hostUserID.isEmpty ? nil : hostUserID,
            notes: cleanNotes.isEmpty ? nil : cleanNotes
        )
    }

    private var hostCandidates: [WeeklyProfile] {
        snap.profiles.filter { !$0.deleted && $0.approved && ($0.role.canHostMeeting || WeeklyPermissions.isPrivilegedOwner($0)) }
            .sorted { $0.role.sortRank < $1.role.sortRank }
    }

    private var weekWorks: [WeeklyWork] {
        snap.works.filter { w in
            guard w.weekKey == weekKey else { return false }
            if !selectedGroupID.isEmpty {
                let effGroup = w.groupID ?? snap.profile(for: w.ownerID)?.groupID ?? ""
                if effGroup != selectedGroupID { return false }
            }
            return true
        }
    }

    var body: some View {
        let nextWeek = WeeklyWeek.shift(weekKey, by: 1)

        List {
            // 会议信息卡片
            Section {
                DisclosureGroup("例会基本信息与决议纪要") {
                    Toggle("记录会议日期", isOn: $hasMeetingDate)
                    if hasMeetingDate {
                        DatePicker("会议日期", selection: $meetingDate, displayedComponents: .date)
                    }
                    TextField("会议地点（如：三楼指挥大厅 / 腾讯会议）", text: $location)
                    Picker("主持人", selection: $hostUserID) {
                        Text("未指定").tag("")
                        ForEach(hostCandidates) { h in
                            Text("\(h.displayName)（\(h.role.label)）").tag(h.userID)
                        }
                    }
                    TextField("会议决议与纪要要点…", text: $notes, axis: .vertical)
                        .lineLimit(3...8)

                    HStack(spacing: DS.Space.s) {
                        Button {
                            Task {
                                savingMeeting = true
                                _ = await store.saveWeeklyMeeting(
                                    weekKey: weekKey,
                                    meetingDate: hasMeetingDate ? WeeklyPlannerStyle.dateToISO(meetingDate) : nil,
                                    location: location.trimmingCharacters(in: .whitespacesAndNewlines),
                                    hostUserID: hostUserID.isEmpty ? nil : hostUserID,
                                    notes: notes.trimmingCharacters(in: .whitespacesAndNewlines)
                                )
                                savingMeeting = false
                            }
                        } label: {
                            Label(savingMeeting ? "保存中…" : "保存会议信息", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(savingMeeting)

                        Button {
                            Task {
                                carryingNext = true
                                _ = await store.carryOverWeeklyWorks(fromWeek: weekKey, toWeek: nextWeek)
                                carryingNext = false
                            }
                        } label: {
                            Label(carryingNext ? "顺延中…" : "顺延未完至下周", systemImage: "arrow.right.circle")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(carryingNext)
                    }
                    .padding(.vertical, 2)
                }

                // 纪要导出动作条（直接带上现场草稿，未点保存也不漏）
                HStack(spacing: DS.Space.xs) {
                    Button {
                        let text = WeeklyPlannerFormatter.meetingMinutesText(
                            weekKey: weekKey, meeting: liveDraftMeeting,
                            works: weekWorks, profiles: snap.profiles, groups: snap.groups
                        )
                        UIPasteboard.general.string = text
                        Haptics.success()
                        ToastCenter.shared.show("已复制本周例会纪要，可直接粘贴到微信群", style: .success)
                    } label: {
                        Label("复制纪要", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        let text = WeeklyPlannerFormatter.meetingMinutesText(
                            weekKey: weekKey, meeting: liveDraftMeeting,
                            works: weekWorks, profiles: snap.profiles, groups: snap.groups
                        )
                        shareText = ShareTextBox(text: text)
                    } label: {
                        Label("分享文本", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        let csv = WeeklyPlannerFormatter.meetingMinutesCSV(
                            weekKey: weekKey, meeting: liveDraftMeeting,
                            works: weekWorks, profiles: snap.profiles, groups: snap.groups
                        )
                        if let url = WeeklyCSVExporter.write(filename: "周例会纪要_\(weekKey).csv", content: csv) {
                            shareFile = WeeklyShareFile(url: url)
                        }
                    } label: {
                        Label("导出 CSV", systemImage: "tablecells")
                    }
                    .buttonStyle(.bordered)
                }
                .font(.caption.weight(.semibold))
            } header: {
                Text("周例会现场（\(weekKey)）")
            }

            // 分组筛选
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.xs) {
                        filterChip("全部组别", active: selectedGroupID.isEmpty) { selectedGroupID = "" }
                        ForEach(snap.groups) { g in
                            filterChip(g.name, active: selectedGroupID == g.idString) { selectedGroupID = g.idString }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // 本周逐项清单 + 现场备注编辑
            Section("逐项核对与现场备注（\(weekWorks.count) 项）") {
                if weekWorks.isEmpty {
                    AppEmptyStateCard(icon: "doc.text", title: "本周暂无汇报工作项", message: "可切换其他周次或分组。")
                } else {
                    ForEach(weekWorks) { w in
                        meetingWorkRow(w)
                    }
                }
            }
        }
        .appList()
        .onAppear { syncMeetingDrafts() }
        .onChange(of: weekKey) { _ in syncMeetingDrafts() }
        .onChange(of: store.weeklyPlanner.snapshot.meetings) { _ in syncMeetingDrafts() }
        .sheet(item: $shareFile) { file in
            ActivityView(items: [file.url])
        }
        .sheet(item: $shareText) { box in
            ActivityView(items: [box.text])
        }
        .refreshable {
            await store.refreshWeeklyPlannerDetached(silent: false)
        }
    }

    @ViewBuilder
    private func meetingWorkRow(_ w: WeeklyWork) -> some View {
        let owner = w.ownerName ?? snap.profile(for: w.ownerID)?.displayName ?? "未知"
        let grp = snap.groupName(for: w.groupID ?? snap.profile(for: w.ownerID)?.groupID) ?? "未分组"
        let isEditingNote = expandedNoteWorkID == w.id
        let canEdit = WeeklyPermissions.canEditWork(me: me, work: w)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: DS.Space.xs) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        WeeklyTagPill(text: grp, color: .indigo)
                        Text(owner)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text("\(w.progress)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(w.title)
                        .font(DS.Font.callout)
                }
                Spacer(minLength: 4)
                WeeklyStatusBadge(status: w.status)
            }

            if let desc = w.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let existing = w.meetingNote, !existing.isEmpty, !isEditingNote {
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "text.bubble.fill")
                        .font(.caption2)
                        .foregroundStyle(DS.Palette.accent)
                    Text("例会备注：\(existing)")
                        .font(.caption)
                        .foregroundStyle(DS.Palette.accent)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Palette.accentSoft, in: RoundedRectangle(cornerRadius: 8))
            }

            if isEditingNote {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("输入本次例会讨论结论或跟进要求…", text: $noteDraft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...5)
                    HStack {
                        Button("取消") {
                            expandedNoteWorkID = nil
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)

                        Button(savingNote ? "保存中…" : "保存备注") {
                            Task {
                                savingNote = true
                                let ok = await store.saveWeeklyWorkMeetingNote(w, note: noteDraft)
                                savingNote = false
                                if ok { expandedNoteWorkID = nil }
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .disabled(savingNote)
                    }
                }
            } else {
                HStack(spacing: DS.Space.s) {
                    Button {
                        noteDraft = w.meetingNote ?? ""
                        expandedNoteWorkID = w.id
                    } label: {
                        Label(w.meetingNote?.isEmpty == false ? "修改备注" : "记例会备注", systemImage: "square.and.pencil")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderless)

                    if canEdit {
                        Button {
                            onEditWork(w)
                        } label: {
                            Label("编辑详情", systemImage: "slider.horizontal.3")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func syncMeetingDrafts() {
        if let m = currentMeeting {
            hasMeetingDate = (m.meetingDate?.isEmpty == false)
            meetingDate = WeeklyPlannerStyle.isoToDate(m.meetingDate)
            location = m.location ?? ""
            hostUserID = m.hostUserID ?? ""
            notes = m.notes ?? ""
        } else {
            hasMeetingDate = false
            meetingDate = Date()
            location = ""
            hostUserID = ""
            notes = ""
        }
    }
}

// MARK: - 通用工作项行视图（支持快速改状态 / 步进进度 / 点按编辑）

private struct WeeklyWorkRowView: View {
    let work: WeeklyWork
    let snapshot: WeeklyPlannerSnapshot
    let showOwner: Bool
    let canEdit: Bool
    let onQuickStatus: (WeeklyWorkStatus) -> Void
    let onQuickProgress: (Int) -> Void
    let onTapEdit: () -> Void

    var body: some View {
        let todayISO = WeeklyWeek.todayISO()
        let overdue = WeeklyPlannerAnalytics.isOverdue(work, todayISO: todayISO)
        let owner = work.ownerName ?? snapshot.profile(for: work.ownerID)?.displayName ?? "未知"
        let timing = WeeklyPlannerAnalytics.timingLabel(for: work, todayISO: todayISO)
        let dateText = WeeklyPlannerAnalytics.dateDisplayText(for: work)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                WeeklyTagPill(text: work.itemType.shortLabel, color: WeeklyPlannerStyle.color(for: work.itemType))
                if work.priority == .high {
                    WeeklyTagPill(text: "高优", color: DS.Palette.danger)
                }
                if work.carriedFrom != nil {
                    WeeklyTagPill(text: "顺延", color: DS.Palette.warning)
                }
                Spacer(minLength: 0)
                WeeklyStatusBadge(status: work.status)
            }

            Text(work.title)
                .font(DS.Font.callout)
                .foregroundStyle(.primary)

            if let desc = work.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            if let note = work.meetingNote, !note.isEmpty {
                Label("例会：\(note)", systemImage: "text.bubble")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.accent)
                    .lineLimit(2)
            }

            // 进度条 + 元数据（与网页版「计划 / 完成」日期口径一致）
            HStack(spacing: DS.Space.xs) {
                ProgressView(value: Double(work.progress), total: 100)
                    .tint(WeeklyPlannerStyle.color(for: work.status))
                    .frame(maxWidth: 110)
                Text("\(work.progress)%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(WeeklyPlannerStyle.color(for: work.status))
                if showOwner {
                    Text("· \(owner)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if dateText != "—" {
                    Text(dateText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(overdue ? DS.Palette.danger : .secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: DS.Space.xs) {
                Text(timing)
                    .font(.caption2)
                    .foregroundStyle(overdue ? DS.Palette.danger : .secondary)
                Spacer()
                if canEdit {
                    if work.progress < 100 {
                        Button {
                            onQuickProgress(min(100, work.progress + 20))
                        } label: {
                            Text("+20%")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(DS.Palette.accentSoft, in: Capsule())
                                .foregroundStyle(DS.Palette.accent)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("进度加 20%")
                    }
                    Menu {
                        ForEach(WeeklyWorkStatus.allCases, id: \.self) { st in
                            Button {
                                onQuickStatus(st)
                            } label: {
                                Label(st.label, systemImage: WeeklyPlannerStyle.symbol(for: st))
                            }
                        }
                    } label: {
                        Text("状态")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .foregroundStyle(DS.Palette.accent)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("修改工作状态")

                    Button {
                        onTapEdit()
                    } label: {
                        Text("编辑")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .foregroundStyle(DS.Palette.accent)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("编辑工作项")
                }
            }
        }
        .padding(.vertical, 4)
    }
}
