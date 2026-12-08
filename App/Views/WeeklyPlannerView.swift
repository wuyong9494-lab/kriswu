import Charts
import SwiftUI
import UIKit

// MARK: - 今天页「部门周工作台」升级卡片

struct WeeklyPlannerHomeCard: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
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

        NavigationLink {
            WeeklyPlannerView()
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack {
                    Label("部门周工作台", systemImage: "rectangle.3.group.bubble")
                        .font(DS.Font.overline).kerning(0.6).foregroundStyle(.secondary)
                    Spacer()
                    Text(thisWeek)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(DS.Palette.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DS.Palette.accentSoft, in: Capsule())
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }

                if !store.isWeeklyPlannerSignedIn && weekWorks.isEmpty {
                    Text("连接 WorkBuddy 部门周工作台，同步本周计划看板、个人工作与周例会纪要")
                        .font(DS.Font.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text("支持双向实时同步 · 原旧版金山周会记录已归档保留")
                        .font(DS.Font.caption)
                        .foregroundStyle(.secondary)
                } else if weekWorks.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.xxs) {
                        Text("0").font(DS.Font.number).foregroundStyle(DS.Palette.accent)
                        Text("项本周工作").font(DS.Font.headline).foregroundStyle(.primary)
                    }
                    Text("点击进入工作台新增本周计划，或一键顺延上周未完成项")
                        .font(DS.Font.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.xs) {
                        Text("\(kpi.planCompletionRate)%")
                            .font(DS.Font.number)
                            .foregroundStyle(kpi.planCompletionRate >= 80 ? DS.Palette.success : (kpi.planCompletionRate >= 50 ? DS.Palette.warning : DS.Palette.danger))
                        Text("按时完成率")
                            .font(DS.Font.headline)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Text("共 \(kpi.total) 项 · 延期 \(kpi.delayed)")
                            .font(DS.Font.caption)
                            .foregroundStyle(kpi.delayed > 0 ? DS.Palette.danger : .secondary)
                    }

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
                        Text("WorkBuddy 同步于 \(sync.formatted(.dateTime.month().day().hour().minute()))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .card()
        }
        .buttonStyle(PressableStyle())
    }
}

// MARK: - 主视图：部门周工作台（看板 / 我的 / 部门 / 周例会）

struct WeeklyPlannerView: View {
    enum PlannerTab: String, CaseIterable, Identifiable {
        case dashboard = "看板"
        case mine = "我的"
        case department = "部门"
        case meeting = "周例会"

        var id: String { rawValue }
    }

    @EnvironmentObject private var store: AppStore

    @State private var activeTab: PlannerTab = .mine
    @State private var weekKey: String = WeeklyWeek.weekKey(of: Date())
    @State private var showingLogin = false
    @State private var forceClearLogin = false
    @State private var showingWebFallback = false
    @State private var showingConnection = false
    @State private var showingWorkLogImport = false
    @State private var editorContext: WorkEditorContext?
    @State private var workToDelete: WeeklyWork?
    @State private var showingHistory = false
    @State private var showingAdmin = false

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

    var body: some View {
        VStack(spacing: 0) {
            if store.weeklyPlannerNeedsRelogin && (store.isWeeklyPlannerSignedIn || !snap.works.isEmpty || !snap.profiles.isEmpty) {
                reloginBanner
            }

            Group {
                if !store.isWeeklyPlannerSignedIn && snap.works.isEmpty && snap.profiles.isEmpty {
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
        .navigationTitle("部门周工作台")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if store.isWeeklyPlannerSignedIn && (me?.approved == true || AppStore.isDemo) {
                    Button {
                        editorContext = WorkEditorContext(editing: nil, itemType: .plan, ownerID: me?.userID)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增本周工作")
                }

                Menu {
                    Button {
                        Task { _ = await store.refreshWeeklyPlanner(silent: false) }
                    } label: {
                        Label("立即刷新同步", systemImage: "arrow.clockwise")
                    }

                    if store.isWeeklyPlannerSignedIn {
                        Button {
                            showingHistory = true
                        } label: {
                            Label("历史工作与 22 列 CSV 导出", systemImage: "clock.arrow.circlepath")
                        }

                        if WeeklyPermissions.canManageSettings(me: me) {
                            Button {
                                showingAdmin = true
                            } label: {
                                Label(
                                    pendingApprovalCount > 0 ? "组织与权限管理（\(pendingApprovalCount) 待审）" : "组织与权限管理",
                                    systemImage: "person.3.sequence"
                                )
                            }
                        }

                        Button {
                            showingWorkLogImport = true
                        } label: {
                            Label("从工作留痕导入本周工作", systemImage: "square.and.arrow.down")
                        }
                    }

                    Divider()

                    Button {
                        showingWebFallback = true
                    } label: {
                        Label("打开网页版工作台", systemImage: "safari")
                    }

                    Button {
                        showingConnection = true
                    } label: {
                        Label("连接设置与旧版金山归档", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("工作台更多选项")
            }
        }
        .navigationDestination(isPresented: $showingHistory) {
            WeeklyHistoryAndLogsView()
        }
        .navigationDestination(isPresented: $showingAdmin) {
            WeeklyAdminView()
        }
        .sheet(isPresented: $showingLogin) {
            WorkBuddyAuthSheet(
                urlString: store.weeklyPlanner.plannerURL,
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
                urlString: store.weeklyPlanner.plannerURL,
                captureAndDismiss: false
            ) { creds in
                await store.completeWeeklyPlannerSignIn(creds)
            }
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
            Text("删除「\(workToDelete?.title ?? "")」后会同步从 WorkBuddy 云端移除。")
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
                    title: "部门周工作台 · WorkBuddy 双向同步",
                    subtitle: "一次登录即可在值班 App 内原生使用看板、个人周计划、部门总览、周例会纪要与组织审批，数据与网页版实时互通。",
                    icon: "rectangle.3.group.bubble.fill",
                    color: DS.Palette.accent,
                    badge: "新版模式"
                )

                VStack(alignment: .leading, spacing: DS.Space.s) {
                    featureBullet(icon: "chart.bar.xaxis", title: "工作看板", detail: "按时完成率、各组进度与延期预警一目了然")
                    featureBullet(icon: "checklist", title: "我的工作 & 留痕直转", detail: "左滑延期、右滑完成，值班工作留痕一键转为周报")
                    featureBullet(icon: "person.3.fill", title: "部门总览 & 周例会现场", detail: "按组筛选、会议现场记备注、一键顺延未完成项与导出纪要")
                    featureBullet(icon: "lock.shield", title: "零密码留存 · 离线可看", detail: "会话凭证仅保存在本机钥匙串，断网也可随时查阅缓存")
                }
                .card()

                AppPrimaryCTA(title: "登录 WorkBuddy 部门周工作台", icon: "person.badge.key.fill") {
                    showingLogin = true
                }

                HStack(spacing: DS.Space.s) {
                    Button {
                        showingConnection = true
                    } label: {
                        Label("更改工作台地址 / 旧版周会", systemImage: "gearshape")
                            .font(DS.Font.callout)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(DS.Space.m)
        }
        .appBackground()
    }

    private func featureBullet(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            IconBadge(icon: icon, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.Font.callout)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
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
                    Task { _ = await store.refreshWeeklyPlanner(silent: false) }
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

    // MARK: - 已登录主工作台

    private var mainWorkspaceView: some View {
        VStack(spacing: 0) {
            // 顶部周次条 + 4 标签切换
            VStack(spacing: DS.Space.xs) {
                weekNavigatorBar
                Picker("工作台模块", selection: $activeTab) {
                    ForEach(PlannerTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal, DS.Space.m)
            .padding(.vertical, DS.Space.xs)
            .background(DS.Palette.cardSurface)

            Divider()

            // 主内容区
            switch activeTab {
            case .dashboard:
                WeeklyDashboardTab(weekKey: weekKey)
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
            }
        }
        .appBackground()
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

// MARK: - Tab 1: 工作看板（Swift Charts + 按时完成率 + 各组/按人汇总）

private struct WeeklyDashboardTab: View {
    enum RangePreset: Int, CaseIterable, Identifiable {
        case thisWeek = 1
        case fourWeeks = 4
        case eightWeeks = 8
        case twelveWeeks = 12

        var id: Int { rawValue }
        var label: String {
            switch self {
            case .thisWeek: return "本周"
            case .fourWeeks: return "近4周"
            case .eightWeeks: return "近8周"
            case .twelveWeeks: return "近12周"
            }
        }
    }

    @EnvironmentObject private var store: AppStore
    let weekKey: String
    @State private var preset: RangePreset = .thisWeek

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var todayISO: String { WeeklyWeek.todayISO() }

    private var weekFrom: String {
        preset == .thisWeek ? weekKey : WeeklyWeek.shift(weekKey, by: -(preset.rawValue - 1))
    }

    private var scopedWorks: [WeeklyWork] {
        WeeklyPlannerAnalytics.worksInRange(snap.works, from: weekFrom, to: weekKey)
    }

    var body: some View {
        let kpi = WeeklyPlannerAnalytics.kpi(for: scopedWorks, todayISO: todayISO)
        let groupStats = WeeklyPlannerAnalytics.groupStats(
            works: scopedWorks, groups: snap.groups, profiles: snap.profiles, todayISO: todayISO
        )
        let weekList = WeeklyWeek.weeksBetween(from: weekFrom, to: weekKey)
        let weeklyStats = WeeklyPlannerAnalytics.weeklyStats(works: scopedWorks, weekList: weekList, todayISO: todayISO)
        let overduePeople = WeeklyPlannerAnalytics.personRollups(works: scopedWorks) {
            WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO)
        }
        let planningPeople = WeeklyPlannerAnalytics.personRollups(works: scopedWorks) {
            WeeklyPlannerAnalytics.isPending($0) && !WeeklyPlannerAnalytics.isOverdue($0, todayISO: todayISO)
        }

        ScrollView {
            VStack(spacing: DS.Space.m) {
                // 统计跨度切换
                Picker("统计区间", selection: $preset) {
                    ForEach(RangePreset.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }
                .pickerStyle(.segmented)

                // 核心 KPI 网格
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: DS.Space.s) {
                    kpiCard(
                        title: "按时完成率",
                        value: "\(kpi.planCompletionRate)%",
                        subtitle: kpi.dueCount > 0 ? "按时 \(kpi.onTimeCount) / 应完成 \(kpi.dueCount)" : "暂无到期项",
                        color: kpi.planCompletionRate >= 80 ? DS.Palette.success : (kpi.planCompletionRate >= 50 ? DS.Palette.warning : DS.Palette.danger)
                    )
                    kpiCard(
                        title: "工作总数",
                        value: "\(kpi.total)",
                        subtitle: "已完成 \(kpi.done) · 计划中 \(kpi.planningCount)",
                        color: DS.Palette.accent
                    )
                    kpiCard(
                        title: "进行中",
                        value: "\(kpi.inProgress)",
                        subtitle: "总体完成 \(kpi.overallRate)%",
                        color: DS.Palette.info
                    )
                    kpiCard(
                        title: "延期项",
                        value: "\(kpi.delayed)",
                        subtitle: kpi.lateDoneCount > 0 ? "另有超期完成 \(kpi.lateDoneCount)" : "按期推进良好",
                        color: kpi.delayed > 0 ? DS.Palette.danger : DS.Palette.success
                    )
                }

                // 状态分布图（iOS 16.2 原生 Swift Charts）
                if kpi.total > 0 {
                    statusDistributionCard(kpi: kpi)
                } else {
                    AppEmptyStateCard(
                        icon: "chart.bar.xaxis",
                        title: "该区间暂无工作记录",
                        message: "切换周次范围或在「我的」标签新增工作项。"
                    )
                }

                // 多周趋势图
                if weeklyStats.count >= 2 {
                    weeklyTrendCard(stats: weeklyStats)
                }

                // 各组按时完成率
                if !groupStats.isEmpty {
                    groupStatsCard(stats: groupStats)
                }

                // 应完成未完成 / 延期按人汇总
                if !overduePeople.isEmpty {
                    personRollupCard(
                        title: "应完成未完成 / 延期（按人汇总）",
                        icon: "exclamationmark.triangle.fill",
                        tint: DS.Palette.danger,
                        rollups: overduePeople
                    )
                }

                // 计划中按人汇总
                if !planningPeople.isEmpty {
                    personRollupCard(
                        title: "计划推进中（按人汇总）",
                        icon: "calendar.badge.clock",
                        tint: DS.Palette.accent,
                        rollups: planningPeople
                    )
                }
            }
            .padding(DS.Space.m)
        }
        .refreshable {
            _ = await store.refreshWeeklyPlanner(silent: false)
        }
    }

    private func kpiCard(title: String, value: String, subtitle: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(DS.Font.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(DS.Font.number)
                .foregroundStyle(color)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: DS.Space.s)
    }

    private struct StatusSegment: Identifiable {
        let id: String
        let count: Int
        let color: Color
    }

    private func statusDistributionCard(kpi: WeeklyPlannerAnalytics.KPI) -> some View {
        let segments: [StatusSegment] = [
            StatusSegment(id: "已完成", count: kpi.done, color: DS.Palette.success),
            StatusSegment(id: "进行中", count: kpi.inProgress, color: DS.Palette.accent),
            StatusSegment(id: "延期", count: kpi.delayed, color: DS.Palette.danger),
            StatusSegment(id: "停止", count: kpi.stopped, color: Color.secondary),
        ].filter { $0.count > 0 }

        return VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("状态分布")
                .font(DS.Font.headline)

            Chart(segments) { seg in
                BarMark(
                    x: .value("数量", seg.count),
                    y: .value("状态", seg.id)
                )
                .foregroundStyle(seg.color)
                .cornerRadius(6)
                .annotation(position: .trailing) {
                    Text("\(seg.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .chartXAxis(.hidden)
            .frame(height: CGFloat(max(segments.count, 1)) * 34 + 12)
        }
        .card()
    }

    private func weeklyTrendCard(stats: [WeeklyPlannerAnalytics.WeekStat]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("周度完成率趋势")
                    .font(DS.Font.headline)
                Spacer()
                Text("\(weekFrom) – \(weekKey)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Chart(stats) { item in
                BarMark(
                    x: .value("周次", String(item.weekKey.suffix(3))),
                    y: .value("按时完成率", item.completionRate)
                )
                .foregroundStyle(DS.Palette.accent.gradient)
                .cornerRadius(5)
                .annotation(position: .top) {
                    Text("\(item.completionRate)%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .chartYScale(domain: 0...105)
            .frame(height: 170)
        }
        .card()
    }

    private func groupStatsCard(stats: [WeeklyPlannerAnalytics.GroupStat]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("各组按时完成率")
                .font(DS.Font.headline)
            ForEach(stats) { gs in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(gs.name)
                            .font(DS.Font.callout)
                        Spacer()
                        Text("\(gs.completionRate)%")
                            .font(DS.Font.callout.monospacedDigit())
                            .foregroundStyle(gs.completionRate >= 80 ? DS.Palette.success : (gs.completionRate >= 50 ? DS.Palette.warning : DS.Palette.danger))
                        Text("（已完成 \(gs.done)/\(gs.total) · 按时 \(gs.onTime)/\(gs.due)）")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(gs.completionRate), total: 100)
                        .tint(gs.completionRate >= 80 ? DS.Palette.success : (gs.completionRate >= 50 ? DS.Palette.warning : DS.Palette.danger))
                }
                .padding(.vertical, 2)
            }
        }
        .card()
    }

    private func personRollupCard(title: String, icon: String, tint: Color,
                                  rollups: [WeeklyPlannerAnalytics.PersonRollup]) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label(title, systemImage: icon)
                .font(DS.Font.headline)
                .foregroundStyle(tint)
            ForEach(rollups) { r in
                HStack {
                    Text(r.name)
                        .font(DS.Font.callout)
                    Spacer()
                    Text("\(r.matched) 项" + (r.delayed > 0 ? "（含延期 \(r.delayed)）" : ""))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint)
                }
                .padding(.vertical, 2)
            }
        }
        .card()
    }
}

// MARK: - Tab 2: 我的工作（计划 / 任务分离 + 滑动快捷操作 + 顺延 + 留痕导入）

private struct WeeklyMyWorksTab: View {
    @EnvironmentObject private var store: AppStore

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
            _ = await store.refreshWeeklyPlanner(silent: false)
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
    @EnvironmentObject private var store: AppStore

    let weekKey: String
    let onAddForOthers: () -> Void
    let onEdit: (WeeklyWork) -> Void
    let onDelete: (WeeklyWork) -> Void

    @State private var selectedGroupID: String = ""
    @State private var selectedOwnerID: String = ""
    @State private var selectedStatus: WeeklyWorkStatus? = nil
    @State private var query = ""

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }

    private var weekWorks: [WeeklyWork] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return snap.works.filter { w in
            guard w.weekKey == weekKey else { return false }
            let effGroup = w.groupID ?? snap.profile(for: w.ownerID)?.groupID ?? ""
            if !selectedGroupID.isEmpty && effGroup != selectedGroupID { return false }
            if !selectedOwnerID.isEmpty && w.ownerID != selectedOwnerID { return false }
            if let selectedStatus, w.status != selectedStatus { return false }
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

        List {
            Section {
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

                HStack {
                    Picker("人员", selection: $selectedOwnerID) {
                        Text("全部成员").tag("")
                        ForEach(activeMembers) { m in
                            Text(m.displayName).tag(m.userID)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer()
                    if WeeklyPermissions.canAddForOthers(me: me) {
                        Button(action: onAddForOthers) {
                            Label("代为新增", systemImage: "person.badge.plus")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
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
        .searchable(text: $query, prompt: "搜部门成员、标题或进展")
        .appList()
        .refreshable {
            _ = await store.refreshWeeklyPlanner(silent: false)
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
    @EnvironmentObject private var store: AppStore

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

    private var hostCandidates: [WeeklyProfile] {
        snap.profiles.filter { !$0.deleted && $0.approved && $0.role.canHostMeeting }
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

                // 纪要导出动作条
                HStack(spacing: DS.Space.xs) {
                    Button {
                        let text = WeeklyPlannerFormatter.meetingMinutesText(
                            weekKey: weekKey, meeting: currentMeeting,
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
                            weekKey: weekKey, meeting: currentMeeting,
                            works: weekWorks, profiles: snap.profiles, groups: snap.groups
                        )
                        shareText = ShareTextBox(text: text)
                    } label: {
                        Label("分享文本", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        let csv = WeeklyPlannerFormatter.meetingMinutesCSV(
                            weekKey: weekKey, meeting: currentMeeting,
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
            _ = await store.refreshWeeklyPlanner(silent: false)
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

            // 进度条 + 元数据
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
                if let planned = work.plannedDate {
                    Text("计划 \(planned.suffix(5))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(overdue ? DS.Palette.danger : .secondary)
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
                        }
                        .buttonStyle(.bordered)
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
                    }
                    .buttonStyle(.bordered)

                    Button("编辑", action: onTapEdit)
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
