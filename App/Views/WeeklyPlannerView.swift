import Charts
import SwiftUI
import UIKit

struct WeeklyPlannerHomeCard: View {
    @EnvironmentObject private var department: SatOpsAccount
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let stacked = textSize >= .xLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: DS.Space.s))
        NavigationLink { DepartmentPlannerView() } label: {
            HStack(spacing: DS.Space.s) {
                if !stacked {
                    IconBadge(icon: "rectangle.3.group.bubble", size: 40)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    layout {
                        Text("部门周工作台").font(DS.Font.headline).foregroundStyle(.primary)
                        if let week = WeeklyWeek.range(of: WeeklyWeek.weekKey(of: Date())) {
                            Text(week.label)
                                .font(DS.Font.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if let session = department.approvedWorkspace {
                        DepartmentWeekSummary(workspace: session).privacySensitive()
                    } else if department.busy {
                        Label("正在登录部门账号", systemImage: "clock")
                            .font(DS.Font.caption).foregroundStyle(.secondary)
                    } else {
                        Text("我的工作 · 部门看板 · 周例会")
                            .font(DS.Font.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("weekly.report.home")
        .card()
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
    @EnvironmentObject private var app: AppStore
    @ObservedObject private var identity = AppAccountManager.shared
    private var canUseHours: Bool {
        !identity.isExternalRestricted && app.role == .admin && store.hoursDepartmentID != nil
    }
    @State private var showDepartmentTools = false
    @State private var showTaskBoard = false
    private var canUseTools: Bool {
        canUseHours && app.dutyAdminLoginID != nil && !AppStore.isDemo
            && me?.approved == true && store.isWeeklyPlannerSignedIn
    }
    private var availableTabs: [PlannerTab] {
        PlannerTab.allCases.filter { $0 != .hours || canUseHours }
    }
    private func enforceHoursAccess() {
        if activeTab == .hours && !canUseHours { activeTab = .dashboard }
    }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var activeTab: PlannerTab = .dashboard
    @State private var weekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var dashboardStartWeekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var dashboardEndWeekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var dashboardFocus: WeeklyWorkFocus?
    @State private var deptGroupFilter: String = ""
    @State private var deptOwnerFilter: String = ""
    @State private var changingPassword = false
    @State private var showingWorkLogImport = false
    @State private var makingBrief = false
    @State private var editorContext: WorkEditorContext?
    @State private var workToDelete: WeeklyWork?
    @State private var confirmingSignOut = false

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

    /// A draft opened from the dashboard follows the selected period's last week.
    private var targetWeek: String {
        activeTab == .dashboard ? max(dashboardStartWeekKey, dashboardEndWeekKey) : weekKey
    }

    private func closePrivateViews() {
        showDepartmentTools = false
        showTaskBoard = false
        editorContext = nil
        workToDelete = nil
        showingWorkLogImport = false
        makingBrief = false
        dashboardFocus = nil
        deptGroupFilter = ""
        deptOwnerFilter = ""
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
            Group {
                if !store.isSatOps || !store.isWeeklyPlannerSignedIn || me == nil {
                    ProgressView()
                } else if let me, !me.approved && !AppStore.isDemo {
                    pendingApprovalView(me)
                } else {
                    mainWorkspaceView
                }
            }
        }
        .hidesFloatingTabBar()
        .sheet(isPresented: $showDepartmentTools) {
            if canUseTools {
                DepartmentToolsView(workspace: store)
                    .environment(\.usesDutySurface, true)
            }
        }
        .sheet(isPresented: $showTaskBoard) {
            if canUseTools {
                WeeklyPlannerBoardView(week: targetWeek)
                    .environment(\.usesDutySurface, true)
            }
        }
        .onChange(of: canUseTools) { if !$0 { showDepartmentTools = false; showTaskBoard = false } }
        .onChange(of: app.dutyAdminLoginID) { _ in showDepartmentTools = false; showTaskBoard = false }
        .onChange(of: store.hoursDepartmentID) { _ in showDepartmentTools = false; showTaskBoard = false }
        .onAppear { enforceHoursAccess() }
        .onChange(of: canUseHours) { _ in enforceHoursAccess() }
        .onChange(of: store.weeklyPlannerSessionEpoch) { _ in closePrivateViews() }
        .onChange(of: me?.approved) { approved in
            if approved != true && !AppStore.isDemo { closePrivateViews() }
        }
        .navigationTitle("部门周工作台")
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

                    if store.isWeeklyPlannerSignedIn && me?.approved == true {
                        if canUseTools {
                            Button { showTaskBoard = true } label: {
                                Label("部门任务与月报", systemImage: "rectangle.3.group")
                            }.accessibilityIdentifier("weekly.board.menu")
                            Button { showDepartmentTools = true } label: {
                                Label("部门小应用", systemImage: "square.grid.2x2")
                            }.accessibilityIdentifier("weekly.tools.menu")
                        }
                        if activeTab != .hours {
                            Button { makingBrief = true } label: {
                                Label("制作周报与 PPT", systemImage: "rectangle.on.rectangle")
                            }.accessibilityIdentifier("weekly.brief")
                        }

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

                    if !AppStore.isDemo {
                        Divider()
                        Button { changingPassword = true } label: { Label("修改密码", systemImage: "lock") }
                        Button("退出部门账号", role: .destructive) { confirmingSignOut = true }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("工作台更多选项")
            }
        }
        .navigationDestination(isPresented: $changingPassword) { SatOpsLoginForm() }
        .sheet(isPresented: $makingBrief) {
            WeeklyBriefView(week: targetWeek, owner: me?.userID ?? "", epoch: store.weeklyPlannerSessionEpoch)
                .id("\(store.weeklyPlannerSessionEpoch)-\(me?.userID ?? "")")
        }
        .sheet(isPresented: $showingWorkLogImport) {
            WeeklyWorkLogImportSheet(weekKey: weekKey)
        }
        .sheet(item: $editorContext) { ctx in
            WeeklyWorkEditorSheet(
                editing: ctx.editing,
                defaultWeekKey: targetWeek,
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
        let sidebarText = hours ? HoursInk.text : DS.Palette.textPrimary
        let sidebarAccent = hours ? HoursInk.action : DS.Palette.accentSoft
        let selectedText = hours ? HoursInk.onAction : DS.Palette.accent
        let sections: [(title: String, tabs: [PlannerTab])] = [
            ("概览", canUseHours ? [.dashboard, .hours] : [.dashboard]),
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
                Text("部门周工作台")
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
                                .foregroundStyle(sidebarText.opacity(0.72))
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
        .background(hours ? HoursInk.wash : DS.Palette.cardSurface)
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

    private var compactTabStrip: some View {
        let hours = activeTab == .hours && canUseHours
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.s) {
                    ForEach(availableTabs) { tab in
                        let showCount = tab == .organization && WeeklyPermissions.canManageSettings(me: me)
                        Button {
                            Haptics.tap()
                            activeTab = tab
                        } label: {
                            DutySectionLabel(title: tab.rawValue, selected: activeTab == tab,
                                             badge: showCount ? pendingApprovalCount : 0,
                                             tint: hours ? HoursInk.accent : DS.Palette.accent,
                                             textColor: hours ? HoursInk.text : DS.Palette.textPrimary,
                                             secondary: hours ? HoursInk.muted : DS.Palette.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .id(tab.id)
                    }
                }
            }
            .onAppear { proxy.scrollTo(activeTab.id, anchor: .center) }
            .onChange(of: activeTab) { tab in proxy.scrollTo(tab.id, anchor: .center) }
        }
    }

    @ViewBuilder
    private var activeTabContent: some View {
        switch activeTab {
        case .hours:
            if canUseHours, let department = store.hoursDepartmentID {
                if let login = app.dutyAdminLoginID {
                    DutyHoursView(department: department, workspace: store)
                        .id(department + "/" + login.uuidString)
                } else {
                    HoursAdminUnlock()
                }
            }
        case .dashboard:
            WeeklyDashboardTab(
                startWeekKey: $dashboardStartWeekKey,
                endWeekKey: $dashboardEndWeekKey,
                focus: $dashboardFocus,
                canUseTools: canUseTools,
                openTools: { if canUseTools { showDepartmentTools = true } },
                openBoard: { if canUseTools { showTaskBoard = true } },
                makeBrief: {
                    guard store.isWeeklyPlannerSignedIn, me?.approved == true else { return }
                    makingBrief = true
                },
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
    @Binding var focus: WeeklyWorkFocus?
    @State private var showingRange = false
    @Environment(\.dynamicTypeSize) private var typeSize
    let canUseTools: Bool
    let openTools: () -> Void
    let openBoard: () -> Void
    let makeBrief: () -> Void
    let onDrillDownGroup: (String, String) -> Void
    let onDrillDownOwner: (String, String) -> Void

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var todayISO: String { WeeklyWeek.todayISO() }
    private var currentWeekKey: String { WeeklyWeek.weekKey(of: Date()) }

    private var effectiveStartWeek: String { min(startWeekKey, endWeekKey) }
    private var effectiveEndWeek: String { max(startWeekKey, endWeekKey) }

    private var reportAction: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) :
            AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(effectiveEndWeek + " 周报").font(.subheadline.weight(.semibold))
                Text(store.reloadNeeded ? "数据待刷新，请核对后生成" : "本机整理 · 可编辑 PPT 与 PDF")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if store.reloadNeeded {
                Button("刷新工作") {
                    Task { _ = await store.refreshWeeklyPlanner(silent: false) }
                }
                .disabled(store.isSyncingWeeklyPlanner)
                .frame(minHeight: 44)
            } else {
                Button(action: makeBrief) {
                    Label("制作周报", systemImage: "rectangle.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(DS.Palette.accentSoft, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DS.Palette.accent)
                .accessibilityIdentifier("weekly.dashboard.brief")
            }
        }
    }

    private var weekChoices: [String] {
        var set = Set(WeeklyWeek.availableWeeks(from: snap.works, around: currentWeekKey))
        set.insert(startWeekKey)
        set.insert(endWeekKey)
        return set.sorted(by: >)
    }

    private var scopedWorks: [WeeklyWork] {
        WeeklyPlannerAnalytics.worksInRange(snap.works, from: effectiveStartWeek, to: effectiveEndWeek)
    }

    private func dashboardAction(_ title: String, note: String, icon: String,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: icon).font(.title3)
                    .foregroundStyle(DS.Palette.accent)
                    .frame(width: 42, height: 42).background(DS.Palette.accentSoft, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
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
        let scopedWorks = self.scopedWorks
        let todayISO = self.todayISO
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
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Button {
                            showingRange.toggle()
                        } label: {
                            HStack(spacing: DS.Space.xs) {
                                Image(systemName: "calendar")
                                Text(WeeklyWeek.rangeSummaryText(from: effectiveStartWeek, to: effectiveEndWeek))
                                    .font(.callout.weight(.semibold).monospacedDigit())
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                                Image(systemName: showingRange ? "chevron.up" : "chevron.down")
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint("按周次或日期筛选")
                        .accessibilityIdentifier("weekly.dashboard.range")
                        if showingRange { dateWeekRangeCard(isWide: isWide && typeSize < .xxLarge) }
                        WeeklyFocusPanel(selected: $focus, works: scopedWorks, today: todayISO, snapshot: snap,
                                         onOpenOwner: onDrillDownOwner)
                            .id(store.weeklyPlannerSessionEpoch)
                        if store.isWeeklyPlannerSignedIn && store.weeklyPlannerMe?.approved == true {
                            Divider()
                            reportAction
                            if canUseTools {
                                Divider()
                                let actions = isWide && typeSize < .xxLarge
                                    ? AnyLayout(HStackLayout(spacing: DS.Space.s))
                                    : AnyLayout(VStackLayout(spacing: DS.Space.s))
                                actions {
                                    dashboardAction("部门任务", note: "进度、日程与月报", icon: "rectangle.3.group", action: openBoard)
                                        .accessibilityIdentifier("weekly.board")
                                    dashboardAction("部门小应用", note: "收集、审批与导出", icon: "square.grid.2x2", action: openTools)
                                        .accessibilityIdentifier("weekly.tools")
                                }
                            }
                        }
                    }
                    .card()

                    // 与部门工作台共用完成率分母和状态口径。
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
            .scrollDismissesKeyboard(.interactively)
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

            if typeSize >= .xxLarge {
                weekPickerBlock(title: "起始周", selection: $startWeekKey) { start in
                    if endWeekKey < start { endWeekKey = start }
                }
                datePickerBlock(title: "起始日期", selection: startDateBinding)
                weekPickerBlock(title: "结束周", selection: $endWeekKey) { end in
                    if startWeekKey > end { startWeekKey = end }
                }
                datePickerBlock(title: "结束日期", selection: endDateBinding)
            } else if isWide {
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

            Divider()
        }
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

    // MARK: - 计划完成率与统计口径

    private func kpiGrid(kpi: WeeklyPlannerAnalytics.KPI, isWide: Bool) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading),
                            count: typeSize.isAccessibilitySize ? 1 : (isWide && typeSize < .xxLarge ? 4 : 2))
        return VStack(alignment: .leading, spacing: DS.Space.s) {
            LabeledContent {
                Text(kpi.dueCount > 0 ? "\(kpi.planCompletionRate)%" : "暂无到期项")
                    .font(DS.Font.title.monospacedDigit())
                    .foregroundStyle(kpi.dueCount > 0 ? DS.Palette.accent : DS.Palette.textSecondary)
            } label: {
                Text("计划完成率").font(DS.Font.headline)
                Text("截至 \(todayISO)").font(.footnote.monospacedDigit())
            }
            if kpi.dueCount > 0 {
                ProgressView(value: Double(kpi.actualDoneCount), total: Double(kpi.dueCount))
                    .tint(DS.Palette.accent)
                    .accessibilityLabel("计划完成进度")
            }
            Text("应统计 \(kpi.dueCount) 项，实际完成 \(kpi.actualDoneCount) 项。未到期 \(kpi.futurePlanCount) 项不计入。")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            LazyVGrid(columns: columns, alignment: .leading, spacing: DS.Space.s) {
                kpiCell("工作总数", value: kpi.total)
                kpiCell("已完成 \(kpi.overallRate)%", value: kpi.done, color: DS.Palette.success)
                kpiCell("计划中", value: kpi.planningCount)
                kpiCell("延期", value: kpi.delayed, color: DS.Palette.danger)
            }
        }
        .card()
    }

    private func kpiCell(_ title: String, value: Int, color: Color = DS.Palette.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(title).font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
            Text(String(value)).font(DS.Font.title.monospacedDigit()).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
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
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        LabeledContent {
                            Text(gs.due > 0 ? "\(gs.completionRate)%" : "暂无到期项")
                                .font(.callout.bold().monospacedDigit())
                                .foregroundStyle(gs.due > 0 ? barColor : DS.Palette.textSecondary)
                        } label: { Text(gs.name).font(DS.Font.headline) }
                        Text("共 \(gs.total) 项 · 完成 \(gs.done) 项 · 应统计 \(gs.due) 项 · 实际完成 \(gs.actualDone) 项")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(DS.Palette.textSecondary)
                            .multilineTextAlignment(.leading)
                        if gs.due > 0 {
                            ProgressView(value: Double(gs.completionRate), total: 100)
                                .tint(barColor)
                        }
                    }
                    .padding(.vertical, DS.Space.xxs)
                    .frame(minHeight: 44)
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
                Text("仍需推进且未逾期的工作，按负责人汇总。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }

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
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        LabeledContent {
                            Text("计划占比 \(r.ratioPercent)%")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(DS.Palette.accent)
                        } label: { Text(r.name).font(DS.Font.headline) }
                        Text("共 \(r.total) 项 · 待执行 \(r.matched) 项 · 平均进度 \(r.avgProgress)%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(DS.Palette.textSecondary)
                            .multilineTextAlignment(.leading)
                        ProgressView(value: r.ratio).tint(DS.Palette.accent)
                    }
                    .padding(.vertical, DS.Space.xxs)
                    .frame(minHeight: 44)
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
            Label("逾期与延期", systemImage: "exclamationmark.triangle.fill")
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
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(r.name)
                            .font(DS.Font.callout)
                            .foregroundStyle(.primary)
                        Text("共 \(r.total) 项 · 未闭环 \(r.matched) 项" + (r.delayed > 0 ? "（含延期 \(r.delayed)）" : "") + " · 均进度 \(r.avgProgress)%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(DS.Palette.danger)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
    @Environment(\.dynamicTypeSize) private var textSize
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
            Section {
                let columns = [GridItem(.adaptive(minimum: textSize >= .xLarge ? 215 : 136), spacing: DS.Space.s)]
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if !myWeekWorks.isEmpty {
                        let pending = myWeekWorks.filter(WeeklyPlannerAnalytics.isPending).count
                        Text("本周待推进 \(pending) 项").font(.headline.monospacedDigit())
                    }
                    LazyVGrid(columns: columns, spacing: DS.Space.s) {
                        Button { onAdd(.plan) } label: {
                            Label("新增计划", systemImage: "plus.circle.fill").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent)

                        Button { onAdd(.work) } label: {
                            Label("新增任务", systemImage: "checklist").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            Task {
                                carryingOver = true
                                _ = await store.carryOverWeeklyWorks(fromWeek: prevWeek, toWeek: weekKey)
                                carryingOver = false
                            }
                        } label: {
                            Label(carryingOver ? "顺延中…" : "顺延上周未完", systemImage: "arrow.uturn.forward").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)
                        .disabled(carryingOver)

                        Button(action: onImportWorkLog) {
                            Label("从留痕转入", systemImage: "camera.viewfinder").frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.subheadline.weight(.semibold))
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
    @Environment(\.dynamicTypeSize) private var typeSize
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

                let controls = typeSize >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
                    : AnyLayout(HStackLayout(spacing: DS.Space.s))
                controls {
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

                VStack(alignment: .leading, spacing: 6) {
                    Text("共 \(filteredKPI.total) 项 · 已完成 \(filteredKPI.done) · 计划中 \(filteredKPI.planningCount)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    if filteredKPI.dueCount > 0 {
                        ProgressView(value: Double(filteredKPI.actualDoneCount), total: Double(filteredKPI.dueCount))
                            .tint(DS.Palette.accent)
                        Text("计划完成率 \(filteredKPI.planCompletionRate)% · 应统计 \(filteredKPI.dueCount) 项")
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text("暂无到期项").font(.footnote).foregroundStyle(.secondary)
                    }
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
                .background(active ? DS.Palette.accentSoft : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? DS.Palette.accent : DS.Palette.textPrimary)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 4: 周例会现场（会议信息 + 逐项例会备注 + 顺延下周 + 导出纪要）

private struct WeeklyMeetingTab: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: WeeklyPlannerWorkspace

    let weekKey: String
    let onEditWork: (WeeklyWork) -> Void

    @State private var hasMeetingDate = false
    @State private var meetingDate = Date()
    @State private var location = ""
    @State private var hostUserID = ""
    @State private var notes = ""
    @State private var savingMeeting = false
    @State private var meetingBuffer = WeeklyMeetingBuffer()
    @State private var reviewDraft: WeeklyDecisionsView.Draft?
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
        let actions = typeSize >= .large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))

        List {
            // 会议信息卡片
            Section {
                if meetingConflict { meetingComparison }
                DisclosureGroup("例会基本信息与决议纪要") {
                    Toggle("记录会议日期", isOn: $hasMeetingDate)
                    if hasMeetingDate {
                        DatePicker("会议日期", selection: $meetingDate, displayedComponents: .date)
                    }
                    TextField("会议地点", text: $location)
                    Picker("主持人", selection: $hostUserID) {
                        Text("未指定").tag("")
                        ForEach(hostCandidates) { h in
                            Text("\(h.displayName)（\(h.role.label)）").tag(h.userID)
                        }
                    }
                    TextField("会议决议与纪要要点…", text: $notes, axis: .vertical)
                        .lineLimit(3...8)

                    actions {
                        Button {
                            guard !savingMeeting, !meetingConflict else { return }
                            let submission = liveDraftMeeting
                            savingMeeting = true
                            Task {
                                _ = await store.saveWeeklyMeeting(
                                    weekKey: submission.weekKey, meetingDate: submission.meetingDate,
                                    location: submission.location ?? "", hostUserID: submission.hostUserID,
                                    notes: submission.notes ?? ""
                                )
                                savingMeeting = false
                            }
                        } label: {
                            Label(savingMeeting ? "保存中…" : "保存会议信息", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(savingMeeting || meetingConflict || store.isSyncingWeeklyPlanner)

                        Button {
                            Task {
                                carryingNext = true
                                _ = await store.carryOverWeeklyWorks(fromWeek: weekKey, toWeek: nextWeek)
                                carryingNext = false
                            }
                        } label: {
                            Label(carryingNext ? "顺延中…" : "顺延未完至下周", systemImage: "arrow.right.circle")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .disabled(carryingNext)
                    }
                    .padding(.vertical, 2)
                }

                // Share the visible draft, including any unsaved text.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize >= .xLarge ? 152 : 104))],
                          alignment: .leading, spacing: 8) {
                    Button {
                        let text = WeeklyPlannerFormatter.meetingMinutesText(
                            weekKey: weekKey, meeting: liveDraftMeeting,
                            works: weekWorks, profiles: snap.profiles, groups: snap.groups
                        )
                        UIPasteboard.general.string = text
                        Haptics.success()
                        ToastCenter.shared.show("已复制本周例会纪要，可直接粘贴到微信群", style: .success)
                    } label: {
                        Label("复制纪要", systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        let text = WeeklyPlannerFormatter.meetingMinutesText(
                            weekKey: weekKey, meeting: liveDraftMeeting,
                            works: weekWorks, profiles: snap.profiles, groups: snap.groups
                        )
                        shareText = ShareTextBox(text: text)
                    } label: {
                        Label("分享文本", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 36)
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
                        Label("导出 CSV", systemImage: "tablecells").frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                }
                .font(.subheadline.weight(.semibold))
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

            let editable = weekWorks.filter {
                WeeklyPermissions.canEditWork(me: me, work: $0) && $0.status != .completed && $0.status != .stopped
            }
            if let me, !editable.isEmpty {
                Section {
                    Button {
                        reviewDraft = .init(owner: me.userID, epoch: store.weeklyPlannerSessionEpoch, works: editable)
                    } label: {
                        Label("记录例会结论", systemImage: "checklist")
                    }.disabled(store.isSyncingWeeklyPlanner || savingNote || savingMeeting || expandedNoteWorkID != nil)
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
        .scrollDismissesKeyboard(.interactively)
        .environment(\.calendar, Calendar.dayMath)
        .environment(\.timeZone, Calendar.dayMath.timeZone)
        .onAppear { syncMeetingDrafts() }
        .sheet(item: $reviewDraft) { WeeklyDecisionsView(draft: $0) }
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
                            .font(.subheadline.weight(.semibold))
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
                        .font(.subheadline.weight(.semibold))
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
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? DS.Palette.accentSoft : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? DS.Palette.accent : DS.Palette.textPrimary)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var meetingConflict: Bool {
        meetingBuffer.conflicts(latest: currentMeeting, editing: liveDraftMeeting)
    }

    private var meetingComparison: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Label("部门纪要已变化，草稿已保留", systemImage: "arrow.triangle.2.circlepath")
                .font(.headline).foregroundStyle(DS.Palette.warning)
            if let latest = currentMeeting {
                LabeledContent("最新日期", value: latest.meetingDate ?? "未填")
                LabeledContent("最新地点", value: latest.location ?? "未填")
                LabeledContent("最新主持人", value: snap.profile(for: latest.hostUserID)?.displayName ?? "未指定")
                Text(latest.notes?.isEmpty == false ? latest.notes ?? "" : "暂无纪要").textSelection(.enabled)
            } else {
                Text("本周已无部门纪要。")
            }
            Button("已核对，继续编辑草稿") {
                meetingBuffer.acknowledge(currentMeeting)
            }.buttonStyle(.bordered)
            Button("放弃本页草稿，采用部门记录", role: .destructive) {
                meetingBuffer.acknowledge(currentMeeting)
                displayMeeting(currentMeeting)
            }.buttonStyle(.bordered)
        }
        .padding(.vertical, 6)
    }

    private func syncMeetingDrafts() {
        let draft = liveDraftMeeting
        let next = meetingBuffer.select(weekKey, latest: currentMeeting, editing: draft)
        displayMeeting(next)
    }

    private func displayMeeting(_ meeting: WeeklyMeeting?) {
        if let m = meeting {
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
    @Environment(\.dynamicTypeSize) private var typeSize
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

        let row = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
        VStack(alignment: .leading, spacing: DS.Space.s) {
            row {
                Text(work.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                WeeklyStatusBadge(status: work.status)
            }
            Text(([work.itemType.shortLabel, showOwner ? owner : nil,
                   work.priority == .high ? "高优先级" : nil, work.carriedFrom != nil ? "顺延" : nil] as [String?])
                .compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
            if let desc = work.description, !desc.isEmpty {
                Text(desc).font(.subheadline).lineLimit(3)
            }
            if let note = work.meetingNote, !note.isEmpty {
                Label("例会：\(note)", systemImage: "text.bubble")
                    .font(.subheadline).foregroundStyle(DS.Palette.accent).lineLimit(2)
            }
            HStack {
                ProgressView(value: Double(min(100, max(0, work.progress))), total: 100)
                    .tint(WeeklyPlannerStyle.color(for: work.status))
                Text("\(work.progress)%").font(.caption.bold().monospacedDigit())
            }
            Text(dateText == "—" ? timing : "\(timing) · \(dateText)")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(overdue ? DS.Palette.danger : DS.Palette.textSecondary)
            if canEdit {
                row {
                    if work.progress < 100 {
                        Button {
                            onQuickProgress(min(100, work.progress + 20))
                        } label: {
                            Text("+20%")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 10)
                                .frame(minHeight: 44)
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
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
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
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .foregroundStyle(DS.Palette.accent)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("编辑工作项")
                }
            }
        }
        .padding(.vertical, 8)
    }
}

/// The counters and their details always filter the same authorized snapshot.
/// No additional service request is needed to search an existing range.
private struct WeeklyFocusPanel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var selected: WeeklyWorkFocus?
    @State private var query = ""
    let works: [WeeklyWork]
    let today: String
    let snapshot: WeeklyPlannerSnapshot
    let onOpenOwner: (String, String) -> Void

    private func tint(_ item: WeeklyWorkFocus) -> Color {
        switch item {
        case .pending: return DS.Palette.accent
        case .overdue: return DS.Palette.danger
        case .review: return DS.Palette.warning
        }
    }

    var body: some View {
        let columns = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
        VStack(alignment: .leading, spacing: DS.Space.s) {
            columns {
                ForEach(WeeklyWorkFocus.allCases) { item in
                    let count = works.lazy.filter { item.matches($0, todayISO: today) }.count
                    countButton(item, count: count)
                }
            }
            if let selected {
                resultList(selected)
            }
        }
        .onChange(of: selected) { _ in query = "" }
    }

    private func countButton(_ item: WeeklyWorkFocus, count: Int) -> some View {
        let active = selected == item
        let shape = RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
        let layout = typeSize >= .xxLarge
            ? AnyLayout(HStackLayout(spacing: DS.Space.s))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
        return Button {
            selected = active ? nil : item
            Haptics.tap()
        } label: {
            layout {
                Text(String(count)).font(.title2.bold().monospacedDigit())
                    .foregroundStyle(tint(item))
                HStack(spacing: 3) {
                    Text(item.rawValue).font(.subheadline.weight(.medium))
                    Image(systemName: active ? "chevron.up" : "chevron.down")
                        .font(.caption2).accessibilityHidden(true)
                }
                .foregroundStyle(DS.Palette.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, DS.Space.xs)
            .padding(.horizontal, DS.Space.s)
            .background(active ? tint(item).opacity(0.10) : DS.Palette.cardElevated, in: shape)
            .overlay(shape.strokeBorder(active ? tint(item) : .clear, lineWidth: 1))
            .contentShape(shape)
        }
        .accessibilityLabel("\(item.rawValue) \(count) 项")
        .accessibilityValue(active ? "已展开" : "查看清单")
        .accessibilityIdentifier("weekly.focus.\(item.rawValue)")
        .buttonStyle(.plain)
    }

    private func owner(_ work: WeeklyWork) -> String {
        work.ownerName ?? snapshot.profile(for: work.ownerID)?.displayName ?? "未标注负责人"
    }

    @ViewBuilder private func resultList(_ focus: WeeklyWorkFocus) -> some View {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = works.filter { work in
            guard focus.matches(work, todayISO: today) else { return false }
            return text.isEmpty || work.title.localizedCaseInsensitiveContains(text)
                || owner(work).localizedCaseInsensitiveContains(text)
                || work.weekKey.localizedCaseInsensitiveContains(text)
        }
        if focus == .review {
            Text("核对缺少日期、进度与完成状态不一致或完工日期在未来的记录。")
                .font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
        }
        HStack(spacing: DS.Space.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("工作、负责人或周次", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, DS.Space.s)
        .frame(minHeight: 44)
        .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: DS.Radius.m))
        if results.isEmpty {
            Text(text.isEmpty ? "所选区间没有这类工作" : "没有匹配的工作")
                .foregroundStyle(DS.Palette.textSecondary).font(.callout)
                .padding(.vertical, DS.Space.s)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(results) { work in
                    Button { onOpenOwner(work.ownerID, work.weekKey) } label: {
                        HStack(spacing: DS.Space.s) {
                            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                                Text(work.title).font(.body.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(owner(work)) · \(work.weekKey) · \(work.status.label) \(work.progress)%")
                                    .foregroundStyle(DS.Palette.textSecondary).font(.subheadline)
                                Text(work.plannedDate.map { "计划完成 " + $0 } ?? "尚未填写计划日期")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(DS.Palette.textSecondary)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, DS.Space.s)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("查看这位负责人的当周工作")
                    Divider()
                }
            }
        }
    }
}
