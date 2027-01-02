import SwiftUI

// Keep destinations attached to the stack even when an offscreen card is recycled.
private enum TodayMetricRoute: Hashable {
    case month, rest, radar
}

struct TodayView: View {
    var onReturnHome: (() -> Void)? = nil
    var onOpenSite: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.floatingTabBarTop) private var tabBarTop
    @State private var editing: DayKey?
    @State private var searching = false
    /// 登录页独立于同步提示，避免同步成功时提示消失导致登录中断。
    @State private var loggingIn = false

    @State private var currentDay: DayKey = .today
    @State private var showAllCards = false

    var body: some View {
        if store.role == .manager {
            ManagerHomeView(onReturnHome: onReturnHome, onOpenSite: onOpenSite)
        } else {
            personal
        }
    }

    private var personal: some View {
        NavigationStack {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 900 && !typeSize.isAccessibilitySize
                let width = min(geometry.size.width, wide ? 1000 : DS.readableWidth) - 2 * DS.Space.page
                let today = currentDay
                let pinWeek = !wide && store.settings.todayCards.first(where: {
                    !store.settings.hiddenTodayCards.contains($0.rawValue)
                }) == .week
                // NavigationStack can restore the viewport before the root tab inset.
                // Measure only the overlap with the fixed viewport, never the scroll content.
                let overlap = tabBarTop.isFinite ? max(0, geometry.frame(in: .global).maxY - tabBarTop) : 0
                ScrollViewReader { proxy in
                    ScrollView {
                        // This is a bounded set of home sections. Measure it once instead
                        // of estimating variable heights as cards cross the tab-bar inset.
                        VStack(spacing: 18) {
                            TimelineView(.everyMinute) { DateHeader(date: $0.date) }
                                .id("today.top")
                            TimelineView(.everyMinute) { context in
                                TodaySummary(now: max(context.date, Date()), wide: wide, pinnedWidth: pinWeek ? width : nil, onLogin: { loggingIn = true }) { day in
                                    Haptics.tap()
                                    editing = day
                                }
                            }
                            personalCards(today: today, width: width, pinned: pinWeek)
                            // Leave a minimum touch margin while the returning bar animates.
                            Color.clear.frame(height: DS.Space.l + max(DS.Space.l, overlap))
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                        .padding(.horizontal, DS.Space.page)
                        .frame(maxWidth: wide ? 1000 : DS.readableWidth)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onReceive(NotificationCenter.default.publisher(for: .dutyTabReselected)) { note in
                        if (note.object as? String) == "today" {
                            withAnimation(reduceMotion ? nil : DS.Motion.spring) { proxy.scrollTo("today.top", anchor: .top) }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                        currentDay = .today
                    }
                    .onAppear {
                        let nowDay = DayKey.today
                        if currentDay != nowDay { currentDay = nowDay }
                    }
                    .background(AppBackground())
                }
            }
            .navigationDestination(for: TodayMetricRoute.self) { route in
                switch route {
                case .month: WorkloadView()
                case .rest: RestTrendView()
                case .radar: DutyForecastView()
                }
            }
            .refreshable {
                guard !store.isSyncing else { return }
                guard store.canSync else {
                    ToastCenter.shared.show("当前无法同步，请在设置中核对排班来源和登录状态。", style: .info)
                    return
                }
                let syncTask = Task { @MainActor in
                    await store.sync(userInitiated: true)
                }
                let ok = await syncTask.value
                guard !Task.isCancelled else { return }
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"),
                                        style: ok ? .success : .error)
            }
            .navigationDestination(for: DutyMissionRoute.self) { $0.destination }
            .navigationTitle("")
            .observeTabRootNavigationDepth(tabID: "today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    if let onReturnHome {
                        WorkspaceHomeButton(accessibilityID: "workspace.backToHome", action: onReturnHome)
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    NavigationLink {
                        PassPlanView()
                    } label: {
                        Label("数传工具", systemImage: "paperplane")
                    }
                    .accessibilityIdentifier("today.toolbar.plan")
                    if let onOpenSite {
                        Button {
                            Haptics.tap()
                            onOpenSite()
                        } label: {
                            Label("原网站", systemImage: "globe")
                        }
                        .accessibilityIdentifier("today.toolbar.site")
                    }
                    Button { searching = true } label: {
                        Label("搜索成员", systemImage: "magnifyingglass")
                    }
                    .accessibilityIdentifier("today.toolbar.memberSearch")
                }
            }
            .sheet(item: $editing) { DayEditor(day: $0) }
            .sheet(isPresented: $searching) { MemberSearchSheet() }
            .fullScreenCover(isPresented: $loggingIn) { WebLoginView() }
            .task(id: "\(store.dataRevision)-\(currentDay)") {
                await store.warmRotation()
                await store.archivePastYears()
            }
        }
    }

    @ViewBuilder
    private func personalCards(today: DayKey, width: CGFloat, pinned: Bool) -> some View {
        let style = DutyTodayLayout(stored: store.settings.todayCardOrder,
                                    hidden: store.settings.hiddenTodayCards, expanded: showAllCards,
                                    restWarning: !store.myRestWarnings().isEmpty,
                                    hasTurn: store.myDutyTurn(computeIfNeeded: false) != nil)
        // Keep the first day strip with the shift it describes. Never create
        // two instances when the user expands or customizes their home.
        let weekFirst = style.leading.first == .week
        if weekFirst && !pinned {
            todayCard(.week, style: style, today: today, width: width)
        }
        DutyMissionLinks()
        TodayMonitorPreview()
        if style.leading.isEmpty {
            AppEmptyStateCard(icon: "rectangle.stack", title: "已隐藏全部可选卡片",
                              message: "点「调整卡片」重新选择首页内容。")
        }
        ForEach(style.leading.dropFirst(weekFirst ? 1 : 0)) { card in
            todayCard(card, style: style, today: today, width: width)
        }
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: DS.Space.xs))
                                         : AnyLayout(HStackLayout(spacing: DS.Space.s))
        layout {
            if style.canExpand {
                Button { showAllCards.toggle() } label: {
                    Label(showAllCards ? "收起卡片" : "更多卡片", systemImage: showAllCards ? "chevron.up" : "chevron.down")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("today.cards.more")
                .accessibilityValue(showAllCards ? "已展开" : "已收起")
                .accessibilityHint("查看工作留痕、近期排班及其他已开启的卡片")
            }
            NavigationLink { TodayLayoutView() } label: {
                Label("调整卡片", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }.accessibilityIdentifier("today.cards.customize")
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(DS.Palette.textSecondary)
        .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.bottom, DS.Space.s)
        ForEach(style.remaining) { card in
            todayCard(card, style: style, today: today, width: width)
        }
    }

    @ViewBuilder
    private func todayCard(_ card: TodayCard, style: DutyTodayLayout, today: DayKey, width: CGFloat) -> some View {
        switch card {
        case .week: DutyRosterHorizon(start: today, availableWidth: width) { day in Haptics.tap(); editing = day }
        case .workLog: WorkLogCard(day: today)
        case .dutyInsight: DutyInsightCard(today: today, warningsOnly: style.warningsOnly)
        case .tasks: TaskChecklistCard(day: today)
        case .changes: RecentChanges()
        case .meeting: WeeklyPlannerHomeCard()
        case .stats:
            VStack(spacing: DS.Space.s) {
                MonthKPIStrip(today: today, width: width, includeNext: style.showNextMetric)
                QuickActionDock(today: today, width: width, includeDepartment: style.showDepartmentShortcut)
            }
        case .favorites: FavoritesCard(today: today)
        case .upcoming: UpcomingList(from: today.adding(days: 8), count: 14) { editing = $0 }
        case .syncStatus: SyncStatus()
        }
    }
}

/// 首页各处使用相同的时间与交接窗口，避免跨日或交班瞬间显示不同班次。
private struct TodaySummary: View {
    @EnvironmentObject private var store: AppStore
    let now: Date
    let wide: Bool
    let pinnedWidth: CGFloat?
    let onLogin: () -> Void
    let edit: (DayKey) -> Void

    // 当前班与上一班只查今天和昨天。仅在确实要显示「下次接班」时筛选未来已发布的排班。
    private func nextWindow(today: DayKey) -> DutyWorkbench.Window? {
        let known = store.mySchedule.filter { day, _ in
            day >= today && (day == today || store.schedule[day] != nil || store.publishedDays.contains(day))
        }
        return DutyWorkbench.next(atOrAfter: now, schedule: known, matcher: store.matcher,
                                  handover: store.settings.dutyStart, calendar: .app)
    }

    private func nextAssignment(after today: DayKey, active: DutyWorkbench.Window?) -> DayKey? {
        guard active == nil,
              DayRules.isOffDay(store.shift(on: today), matcher: store.matcher)
                || (store.shift(on: today) == nil && store.isCovered(today) && store.settings.syncState?.isFailure != true)
        else { return nil }
        return DutyAgenda.nextWork(after: today, schedule: store.mySchedule,
                                   knownDays: store.publishedDays.union(store.schedule.keys),
                                   matcher: store.matcher)
    }

    var body: some View {
        let day = DayKey(date: now, calendar: .app)
        let active = DutyWorkbench.current(now: now, schedule: store.mySchedule, matcher: store.matcher,
                                           handover: store.settings.dutyStart, calendar: .app)
        let assignment = nextAssignment(after: day, active: active)
        let upcoming = active == nil ? nextWindow(today: day) : nil
        let stale = store.syncLooksBroken || store.pendingScheduleReview != nil
            || (store.canSync && store.settings.syncState?.isFailure == true)
        let focus = DutyAgenda.focus(now: now, active: active, passes: [], next: upcoming,
                                     work: assignment, stale: stale)
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.m))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
        VStack(spacing: DS.Space.s) {
            TodayAttention(now: now, active: active, onLogin: onLogin)
            layout {
                TodayHero(day: day, now: now, activeDuty: active, focus: focus, onToday: { edit(day) },
                          onTomorrow: { edit(day.adding(days: 1)) })
                if let pinnedWidth {
                    DutyRosterHorizon(start: day, availableWidth: pinnedWidth, edit: edit)
                }
                DutyWorkbenchCard(now: now, active: active,
                                  assignment: assignment, upcomingDuty: upcoming, focus: focus)
            }
        }

    }
}

/// Only the disconnected, synthetic preview is collapsible. An active session and
/// failures always show the original monitor without changing its access policy.
@MainActor
private struct TodayMonitorPreview: View {
    @ObservedObject private var session = DutyMonitorSession.shared
    @Environment(\.dynamicTypeSize) private var size
    @State private var expanded = false

    var body: some View {
        if session.running || session.failed {
            DutyOperationsCard()
        } else if expanded {
            VStack(spacing: 0) {
                DutyOperationsCard()
                Button { expanded = false } label: {
                    Label("收起模拟监控", systemImage: "chevron.up").font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(DS.Palette.textSecondary)
                .accessibilityIdentifier("today.monitor.collapse")
            }
        } else {
            Button { expanded = true } label: {
                let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                              : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Label("运行监控", systemImage: "waveform.path.ecg")
                        .font(.subheadline.weight(.semibold))
                    if size < .xxLarge { Spacer(minLength: 0) }
                    HStack(spacing: 8) {
                        Text("未接入").foregroundStyle(DS.Palette.textSecondary)
                        Text("查看模拟").foregroundStyle(DS.Palette.accent)
                        Image(systemName: "chevron.down").font(.caption.bold()).accessibilityHidden(true)
                    }.font(.subheadline)
                }
                .padding(.horizontal, DS.Space.m).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityIdentifier("today.monitor.preview")
            .accessibilityHint("查看五类离线示例和接入设置")
        }
    }
}

private struct TodayAttention: View {
    @EnvironmentObject private var store: AppStore
    @State private var expanded = false
    let now: Date
    let active: DutyWorkbench.Window?
    let onLogin: () -> Void

    private var conflictDay: DayKey? {
        guard let active, active.contains(now), active.end.timeIntervalSince(now) <= 3600 else { return nil }
        let next = DayKey(date: active.end, calendar: .app)
        guard store.publishedDays.contains(next) else { return nil }
        let evidence = DutyRosterStrip.evidence(rows: store.dayRoster(next), matcher: store.matcher,
                                                published: true, stale: false)
        return evidence.conflicts.isDisjoint(with: evidence.telemetry) ? nil : next
    }

    private func issues(handoff: Bool, stale: Bool) -> Set<DutyAttention> {
        var result: Set<DutyAttention> = []
        if handoff { result.insert(.handoff) }
        if store.pendingScheduleReview != nil { result.insert(.review) }
        if stale { result.insert(.sync) }
        if store.dutyNotificationIssue != nil || store.taskDeadlineLastError != nil { result.insert(.reminders) }
        if !SigningInfo.isTestFlight, let days = SigningInfo.daysLeft, days <= 2 { result.insert(.signature) }
        if store.settings.syncHealthWarning != nil { result.insert(.source) }
        if store.settings.aliases.isEmpty && !store.roster.isEmpty { result.insert(.identify) }
        if store.mySchedule.isEmpty && store.schedule.isEmpty { result.insert(.empty) }
        if !store.unreadNewNotices.isEmpty { result.insert(.notice) }
        return result
    }

    var body: some View {
        let day = conflictDay
        let stale = store.syncLooksBroken || store.settings.syncState?.isFailure == true
        let all = issues(handoff: day != nil, stale: stale)
        let shown = Set(DutyAttention.visible(all, expanded: expanded))
        if shown.contains(.handoff), let day {
            NavigationLink { DayRosterView(day: day) } label: {
                Label("临近交班 · 接班岗位冲突，点此核对", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .foregroundStyle(DutyInk.critical).card(tint: DutyInk.critical)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.handoff.conflict")
        }
        if shown.contains(.review) { ScheduleReviewLink() }
        TodayAlerts(visible: shown, stale: stale, onLogin: onLogin)
        if shown.contains(.notice) { NoticeChangeCard() }
        if all.count > 1 {
            Button { expanded.toggle() } label: {
                HStack {
                    Text(expanded ? "收起提醒" : "查看全部 \(all.count) 项提醒")
                    Spacer()
                    if !expanded && all.contains(.reminders) { Image(systemName: "bell.badge") }
                    if !expanded && all.contains(.sync) { Image(systemName: "icloud.slash") }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DutyInk.link)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("today.alerts.disclosure")
        }
    }
}

/// 只在存在异常或尚未设置时占用首页空间。
private struct TodayAlerts: View {
    let visible: Set<DutyAttention>
    let stale: Bool
    @EnvironmentObject private var store: AppStore
    let onLogin: () -> Void

    var body: some View {
        if visible.contains(.signature), !SigningInfo.isTestFlight, let days = SigningInfo.daysLeft, days <= 2 {
            Label("签名还有 \(days) 天到期：打开 LocalDevVPN，再到 SideStore 点「Refresh All」续签",
                  systemImage: "exclamationmark.triangle.fill")
                .font(DS.Font.body)
                .card(tint: DS.Palette.warning)
        }
        if visible.contains(.sync), stale {
            StaleSyncBanner(onLogin: onLogin)
        }
        if visible.contains(.reminders), let issue = store.dutyNotificationIssue ?? store.taskDeadlineLastError {
            NavigationLink { DiagnosticsView() } label: {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Label("提醒需要检查", systemImage: "bell.badge")
                        .font(DS.Font.headline)
                    Text(issue).font(DS.Font.body)
                    Label("查看提醒诊断", systemImage: "arrow.right")
                        .font(DS.Font.callout.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(tint: DS.Palette.warning)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.notificationIssue")
        }
        if visible.contains(.source), let warning = store.settings.syncHealthWarning {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Label("网站可能改版了", systemImage: "exclamationmark.triangle.fill")
                    .font(DS.Font.headline)
                    .foregroundStyle(DS.Palette.warning)
                Text(warning).font(DS.Font.caption)
                HStack {
                    NavigationLink("看诊断") { DiagnosticsView() }
                    Spacer()
                    Button("知道了") { store.settings.syncHealthWarning = nil }
                }
                .font(DS.Font.caption.weight(.semibold))
            }
            .card(tint: DS.Palette.warning)
        }
        if visible.contains(.identify), store.settings.aliases.isEmpty && !store.roster.isEmpty {
            NavigationLink { WhoAmIView() } label: {
                Label("从全员名单选择自己", systemImage: "person.crop.circle.badge.questionmark")
                    .font(DS.Font.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(tint: DS.Palette.accent)
            }
            .buttonStyle(PressableStyle())
        }
        if visible.contains(.empty), store.mySchedule.isEmpty && store.schedule.isEmpty {
            EmptyScheduleHint()
        }
    }
}

private struct DateHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: AppStore
    let date: Date

    private var greetingLine: String {
        let base = Theme.greeting(date)
        let candidate = store.myRosterName
            ?? store.settings.aliases.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            ?? (store.role == .manager ? "管理者" : nil)
        let clean = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.isEmpty ? base : "\(base)，\(clean)"
    }

    var body: some View {
        let layout = typeSize >= .xLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: DS.Space.xs))
        layout {
            dateBlock
            HStack(spacing: DS.Space.s) {
                DutyCityWeather(now: date)
                if !store.settings.hiddenTodayCards.contains(TodayCard.gamesShortcutKey) {
                    NavigationLink { GamesHomeView().hidesFloatingTabBar() } label: {
                        Image(systemName: "gamecontroller")
                            .font(.headline.weight(.medium))
                            .frame(minWidth: 44, minHeight: 44)
                            .background(DS.Palette.accentSoft, in: Circle())
                    }
                    .accessibilityLabel("游戏")
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("today.games")
                }
            }
        }
    }

    @ViewBuilder private var syncLine: some View {
        if store.isSyncing {
            Label("正在同步排班", systemImage: "arrow.triangle.2.circlepath")
        } else if store.rosterHealth != .current {
            Label(store.rosterHealth.title, systemImage: "calendar.badge.clock")
                .foregroundStyle(DutyInk.review)
        } else if let sync = store.settings.lastSync {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DutyInk.verified)
                Text("排班已同步")
                Text(sync.formatted(date: Calendar.app.isDate(sync, inSameDayAs: date) ? .omitted : .abbreviated, time: .shortened))
            }
        }
    }

    private var dateBlock: some View {
        let day = DayKey(date: date, calendar: .app)
        return VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(greetingLine)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(DS.Palette.textSecondary)
            Text(verbatim: "\(day.month)月\(day.day)日  \(day.weekdayText)")
                .font(DS.Font.number)
                .foregroundStyle(DS.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            syncLine
                .font(DS.Font.caption).foregroundStyle(DS.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DS.Space.xs)
    }
}

/// Home actions come from the roster and personal checklist only.
private struct TodayPriority: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let focus: DutyAgenda.Focus
    let now: Date
    let day: DayKey

    var body: some View {
        Group {
            switch focus {
            case .pass:
                // Imported pass plans never supply home status.
                EmptyView()
            case .handover(let window):
                NavigationLink {
                    DutyHandoffView(window: window, personScope: store.myRosterName ?? store.settings.aliases.first ?? "")
                } label: {
                    let count = store.liveTaskRecord(on: window.day)?.todo.count ?? 0
                    tile("临近交班", count > 0 ? "仍有 \(count) 项待办" : "核对本班情况", "准备交班")
                }
            case .upcoming(let window):
                NavigationLink { DayRosterView(day: window.day) } label: {
                    tile(clock(window.start) + " 接班", "还有 " + DutyAgenda.countdown(to: window.start, now: now), "核对班次")
                }
            case .work(let next):
                NavigationLink { DayRosterView(day: next) } label: {
                    tile("\(next.month)月\(next.day)日 下次上班", next.weekdayText, "查看排班")
                }
            case .verify:
                NavigationLink { DiagnosticsView() } label: {
                    tile("排班待确认", "请检查同步状态", "查看诊断")
                }
            case .schedule:
                if let first = store.liveTaskRecord(on: day)?.todo.first {
                    NavigationLink { DutyChecklistView(day: day) } label: {
                        tile("今日待办", first, "查看任务")
                    }
                } else {
                    NavigationLink { DayRosterView(day: day) } label: {
                        Label("今日值班表", systemImage: "list.bullet.rectangle")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(priorityID)
    }

    private var priorityID: String {
        if case .handover = focus { return "today.workbench.handoff" }
        return "today.priority"
    }

    private func clock(_ date: Date) -> String {
        let target = DayKey(date: date, calendar: .app)
        let prefix = target == day ? "" : "\(target.month)/\(target.day) "
        let fields = Calendar.app.dateComponents([.hour, .minute], from: date)
        return prefix + String(format: "%02d:%02d", fields.hour ?? 0, fields.minute ?? 0)
    }

    private func tile(_ title: String, _ detail: String, _ action: String) -> some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.87))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(action).font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(light: 0x132749, dark: 0x132749))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(.white, in: Capsule())
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// 每分钟更新一次的实时时段。没有可确认的进度时只显示岗位图标。
private struct ShiftOrbit: View {
    let symbol: String
    let tint: Color
    let fraction: Double?

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.08)).padding(DS.Space.xs)
            Circle().stroke(.white.opacity(0.32), style: StrokeStyle(lineWidth: 2.5, dash: [1, 6.85]))
                .padding(6)
            Image(systemName: symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(.white)
            if let fraction {
                let ink = tint.blended(with: .white, 0.56)
                Circle().stroke(.white.opacity(0.16), lineWidth: 4)
                Circle().trim(from: 0, to: CGFloat(fraction))
                    .stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle().fill(.white)
                    .frame(width: 7, height: 7)
                    .offset(y: -36)
                    .rotationEffect(.degrees(fraction * 360))
            }
        }
        .frame(width: 72, height: 72)
        .accessibilityHidden(true)
    }
}

/// 保留今天与明天两个独立的编辑入口，组别说明可单独展开。
private struct TodayHero: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let day: DayKey
    let now: Date
    let activeDuty: DutyWorkbench.Window?
    let focus: DutyAgenda.Focus
    let onToday: () -> Void
    let onTomorrow: () -> Void
    @State private var showingNotes = false


    private func shiftProgress(raw: String?) -> (fraction: Double, label: String)? {
        if let window = activeDuty, window.contains(now) {
            return remaining(start: window.start, end: window.end, label: "交班")
        }
        // 普通白班仍沿用 17:30 的估计值，不把待定、取消或明确夜班算成白班。
        let posts = DayRules.names(raw, matcher: store.matcher)
        guard !posts.isEmpty, posts.allSatisfy({ name in
            ["白班", "日班", "早班"].contains(name)
                || (name.hasPrefix("组") && name.count == 2 && name.last?.isASCII == true)
        }) else { return nil }
        let startTime = store.settings.dutyStart
        guard let start = Calendar.app.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                                 hour: startTime.hour, minute: startTime.minute)) else {
            return nil
        }
        let end = Calendar.app.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                         hour: 17, minute: 30))
            ?? start.addingTimeInterval(9 * 3600)
        guard now >= start && now < end else { return nil }
        return remaining(start: start, end: end, label: "预计下班")
    }

    private func remaining(start: Date, end: Date, label: String) -> (fraction: Double, label: String) {
        let total = max(1, end.timeIntervalSince(start))
        let minutes = max(1, Int(ceil(end.timeIntervalSince(now) / 60)))
        let h = minutes / 60, m = minutes % 60
        let duration = h == 0 ? "\(m) 分钟" : (m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分")
        return (min(1, max(0, now.timeIntervalSince(start) / total)), "距\(label) \(duration)")
    }

    var body: some View {
        let isOvernightCarry = activeDuty.map { $0.day != day } ?? false
        let raw = store.shift(on: day)
        let pending = store.pendingScheduleReview != nil || store.syncLooksBroken || store.settings.syncState?.isFailure == true
        let uncertain = raw == nil && pending
        let display = ShiftDisplay.resolved(raw: raw, covered: !uncertain && store.isCovered(day), matcher: store.matcher)
        let overnightDisplay = isOvernightCarry
            ? ShiftDisplay.resolved(raw: activeDuty.flatMap { store.shift(on: $0.day) }, covered: true, matcher: store.matcher)
            : nil
        let heroDisplay = overnightDisplay ?? display
        let color = heroDisplay?.color ?? DS.Palette.accent
        let tomorrow = day.adding(days: 1)
        let tomorrowRaw = store.shift(on: tomorrow)
        let nextDisplay = ShiftDisplay.resolved(raw: tomorrowRaw,
            covered: store.isCovered(tomorrow) && (tomorrowRaw != nil || !pending),
            matcher: store.matcher)
        let isDutyToday = raw.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } ?? false
        let progress = shiftProgress(raw: raw)
        let noteRaw = isOvernightCarry ? (activeDuty.flatMap { store.shift(on: $0.day) } ?? raw) : raw
        let notes = store.notes(for: noteRaw)
        let tomorrowNotes = store.notes(for: tomorrowRaw)

        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Button(action: onToday) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    let head = typeSize >= .xxLarge
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
                        : AnyLayout(HStackLayout(spacing: DS.Space.s))
                    head {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            HStack(spacing: 8) {
                                if activeDuty != nil {
                                    Circle().fill(Color(red: 0.48, green: 0.94, blue: 0.83))
                                        .frame(width: 7, height: 7)
                                        .background(Circle().fill(.white.opacity(0.12)).padding(-4))
                                }
                                Text(isOvernightCarry ? "跨日值班中" : (activeDuty == nil ? "今天" : "正在值班"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                            Text(heroDisplay?.name ?? (uncertain ? "排班待核实" : (store.settings.lastSync == nil ? "待同步" : "未发布")))
                                .font(DS.Font.display)
                                .foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            if isOvernightCarry {
                                let after = display.map { " · 交班后 \($0.name)" } ?? ""
                                Text("昨班至今天 \(store.settings.dutyStart.text)\(after)")
                                    .font(DS.Font.callout)
                            } else if isDutyToday {
                                Text("今天 \(store.settings.dutyStart.text) 至明天 \(store.settings.dutyStart.text)")
                                    .font(DS.Font.callout.monospacedDigit())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if typeSize < .xxLarge {
                            ShiftOrbit(symbol: heroDisplay?.symbol ?? "calendar", tint: color,
                                       fraction: progress?.fraction)
                                .scaleEffect(0.84)
                        }
                    }
                    if let progress {
                        Text(progress.label)
                            .font(.body.weight(.medium).monospacedDigit())
                            .foregroundStyle(.white)
                        if typeSize >= .xxLarge {
                            ProgressView(value: progress.fraction).tint(.white)
                        }
                    }
                    if store.settings.morningEnabled && progress == nil {
                        Label("每天 \(store.settings.morning.text) 提醒", systemImage: "bell")
                            .font(DS.Font.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.shift.current")

            // The upcoming week already has a direct shortcut to today's roster.
            if case .schedule = focus, store.liveTaskRecord(on: day)?.todo.first == nil,
               store.settings.todayCards.first(where: { !store.settings.hiddenTodayCards.contains($0.rawValue) }) == .week {
                EmptyView()
            } else {
                TodayPriority(focus: focus, now: now, day: day)
            }

            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Button {
                        showingNotes.toggle()
                    } label: {
                        HStack(spacing: DS.Space.xs) {
                            Label("本班要求", systemImage: "text.alignleft")
                            Spacer()
                            if !showingNotes {
                                Text(notes.map(\.group).joined(separator: " · ")).lineLimit(1)
                            }
                            Image(systemName: showingNotes ? "chevron.up" : "chevron.down")
                        }
                        .font(DS.Font.callout.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.shift.notes")
                    .accessibilityValue(showingNotes ? "已展开" : "已收起")
                    if showingNotes {
                      ForEach(notes, id: \.group) { item in
                        let diffCtx = store.desktopNoteDiffContext(for: item.group)
                        GroupNoteView(
                            group: notes.count > 1 ? item.group : nil,
                            note: item.note,
                            cautionBackground: Color(red: 0.96, green: 0.72, blue: 0.28).opacity(0.13),
                            previousNote: diffCtx.previous,
                            changedAt: diffCtx.changedAt,
                            onDarkCard: true
                        )
                      }
                    } else if let first = notes.first {
                        let content = GroupNotes.split(first.note)
                        let warning = notes.compactMap { GroupNotes.split($0.note).caution }.flatMap(GroupNotes.displayLines).joined(separator: " ")
                        let work = GroupNotes.displayLines(content.work).joined(separator: " ")
                        if !warning.isEmpty {
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Color(light: 0xFFDA9E, dark: 0xFFDA9E))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.bottom, DS.Space.xs)
                        } else if !work.isEmpty {
                            Text(work).lineLimit(1).padding(.bottom, DS.Space.xs)
                        }
                    }
                }
                .font(DS.Font.callout)
                .padding(.horizontal, DS.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            }

            Button(action: onTomorrow) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack(spacing: DS.Space.xs) {
                        VStack(alignment: .leading, spacing: DS.Space.xxs) {
                            Label("明天", systemImage: nextDisplay?.symbol ?? "calendar")
                                .font(DS.Font.caption)
                                .foregroundStyle(.white.opacity(0.8))
                            Text(nextDisplay?.name ?? (pending ? "待核实" : "未发布"))
                                .font(DS.Font.headline)
                                .foregroundStyle(.white)
                        }
                        Spacer(minLength: 0)
                        if store.settings.eveningEnabled && !typeSize.isAccessibilitySize {
                            Text("今晚 \(store.settings.evening.text) 提醒")
                                .font(DS.Font.caption.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        Image(systemName: "chevron.right")
                            .font(DS.Font.caption)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    if store.settings.eveningEnabled && typeSize.isAccessibilitySize {
                        Text("今晚 \(store.settings.evening.text) 提醒")
                            .font(DS.Font.caption.monospacedDigit())
                    }
                    if let first = tomorrowNotes.first {
                        let work = GroupNotes.displayLines(GroupNotes.split(first.note).work).joined(separator: " ")
                        if !work.isEmpty {
                            Text(tomorrowNotes.count > 1 ? "\(first.group)：\(work)" : work)
                                .font(DS.Font.caption)
                                .foregroundStyle(Color(red: 0.78, green: 0.85, blue: 0.94))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(.top, DS.Space.s)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.16)).frame(height: 0.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.shift.tomorrow")
        }
        .foregroundStyle(Color(red: 0.93, green: 0.95, blue: 0.98))
        .padding(.horizontal, DS.Space.page).padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
            let dusk = Color(light: 0x214581, dark: 0x1E3C6C)
            let midnight = Color(light: 0x101F40, dark: 0x0D152B)
            shape.fill(LinearGradient(colors: [dusk, midnight],
                                      startPoint: .topTrailing, endPoint: .bottomLeading))
                .overlay {
                    shape.fill(RadialGradient(colors: [color.blended(with: .blue, 0.5).opacity(0.36), .clear],
                                              center: .topTrailing, startRadius: 4, endRadius: 250))
                }
                .overlay(alignment: .topTrailing) {
                    DutyLimb().opacity(typeSize.isAccessibilitySize ? 0.25 : 0.88)
                        .allowsHitTesting(false)
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(0.15), lineWidth: 0.75))
        }
        .contentShape(Rectangle())
    }
}

/// 通栏概览按可用宽度从四列切换到两列或单列。
private struct MonthKPIStrip: View {
    @EnvironmentObject private var store: AppStore
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 74
    let today: DayKey
    let width: CGFloat
    let includeNext: Bool
    @State private var report: AppStore.Workload?

    var body: some View {
        let me = report?.people.first { store.isMe($0.name) }
        let rest = store.myRosterName.flatMap { store.settings.restBalance[$0] }
        let turn = store.myDutyTurn(computeIfNeeded: false)
        let nextDutyShort: String = {
            guard let turn else { return "—" }
            if let d = turn.day {
                let date = d == today ? "今天" : "\(d.month)/\(d.day)"
                return turn.scheduled ? date : "约\(date)"
            }
            return turn.ahead == 0 ? "下一班" : "前\(turn.ahead)人"
        }()

        let available = width - 2 * DS.Space.xs
        let count = available >= (includeNext ? 4 : 3) * itemWidth ? 4 : (available >= 2 * itemWidth ? 2 : 1)
        // Four fixed cells. Keep navigation sources mounted even if the bottom
        // row is close to the tab bar when the transition starts.
        let layout = count == 1 ? AnyLayout(VStackLayout(spacing: DS.Space.m))
                                : AnyLayout(HStackLayout(spacing: 0))
        let rows = count == 4 ? AnyLayout(HStackLayout(spacing: 0))
                              : AnyLayout(VStackLayout(spacing: DS.Space.m))
        rows {
            layout {
                NavigationLink(value: TodayMetricRoute.month) {
                    kpiCell(value: me.map { String($0.workDays) } ?? "—", unit: "天", label: "本月工作量")
                }
                .accessibilityIdentifier("today.metrics.work")
                NavigationLink(value: TodayMetricRoute.month) {
                    kpiCell(value: me.map { String($0.dutyDays) } ?? "—", unit: "次", label: "本月遥测")
                }
                .accessibilityIdentifier("today.metrics.duty")
            }
            layout {
                NavigationLink(value: TodayMetricRoute.rest) {
                    kpiCell(value: rest.map(String.init) ?? "—", unit: "天", label: "待休余额",
                            color: (rest ?? 0) < 0 ? DS.Palette.danger : DS.Palette.textPrimary)
                }
                .accessibilityIdentifier("today.metrics.rest")
                if includeNext {
                    NavigationLink(value: TodayMetricRoute.radar) {
                        kpiCell(value: nextDutyShort, unit: "", label: "下次遥测",
                                color: DS.Palette.accent.blended(with: DS.Palette.textPrimary, 0.25))
                    }
                    .accessibilityIdentifier("today.metrics.next")
                }
            }
        }
        .buttonStyle(PressableStyle())
        .card(padding: DS.Space.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.kpiStrip")
        .task(id: "\(today)-\(store.dataRevision)") {
            report = nil
            let fresh = await store.workloadInBackground(year: today.year, month: today.month)
            if !Task.isCancelled { report = fresh }
        }
    }

    private func kpiCell(value: String, unit: String, label: String, color: Color = DS.Palette.textPrimary) -> some View {
        VStack(spacing: DS.Space.xxs) {
            Text(label)
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.textSecondary)
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text(value)
                    .font(DS.Font.title.monospacedDigit())
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.84)
                if !unit.isEmpty && value != "—" {
                    Text(unit).font(DS.Font.caption).foregroundStyle(DS.Palette.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .multilineTextAlignment(.center)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 按可用宽度与字号排列常用功能。
private struct QuickActionDock: View {
    let today: DayKey
    let width: CGFloat
    let includeDepartment: Bool
    @AppStorage("duty.quick.order.v1") private var order = ""
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 56
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let available = width - 2 * DS.Space.s
        let actions = DutyShortcut.read(order).filter { includeDepartment || $0 != .department }
        let count = typeSize.isAccessibilitySize ? 1 : (available >= CGFloat(actions.count) * itemWidth ? actions.count : 2)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: count)
        LazyVGrid(columns: columns, spacing: DS.Space.m) {
            ForEach(actions) { item in
                NavigationLink { destination(item) } label: {
                    dockLabel(item.label, item.symbol, tint(item))
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier(item == .department ? "weekly.report.shortcut" : "today.shortcut.\(item.rawValue)")
                .contextMenu {
                    Button {
                        var arranged = DutyShortcut.read(order)
                        arranged.removeAll { $0 == item }
                        arranged.insert(item, at: 0)
                        order = arranged.map(\.rawValue).joined(separator: ",")
                        Haptics.select()
                    } label: {
                        Label("移到最前", systemImage: "pin")
                    }
                    Button("恢复默认顺序") { order = "" }
                }
            }
        }
        .card(padding: DS.Space.s)
    }

    @ViewBuilder private func destination(_ action: DutyShortcut) -> some View {
        switch action {
        case .swap: NextWorkSwapView(today: today)
        case .department: DepartmentPlannerView()
        case .leave: LeavePlannerView()
        case .ledger: SwapLedgerView()
        case .all: AllFeaturesView()
        }
    }

    private func tint(_ action: DutyShortcut) -> Color {
        switch action {
        case .swap: return DS.Palette.accent
        case .department: return DS.Palette.vivid[2]
        case .leave: return DS.Palette.vivid[6]
        case .ledger: return DS.Palette.vivid[4]
        case .all: return DS.Palette.iconSecondary
        }
    }

    private func dockLabel(_ title: String, _ icon: String, _ color: Color) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: DS.Space.s))
            : AnyLayout(VStackLayout(spacing: DS.Space.xs))
        return layout {
            Image(systemName: icon)
                .font(.title3.weight(.medium))
                .foregroundStyle(color.blended(with: DS.Palette.textPrimary, 0.22))
                .frame(width: 38, height: 38)
                .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            Text(title)
                .font(DS.Font.caption)
                .foregroundStyle(DS.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: typeSize.isAccessibilitySize ? .leading : .center)
        .contentShape(Rectangle())
    }
}

private struct UpcomingList: View {
    @EnvironmentObject private var store: AppStore
    @State private var expanded = false
    let from: DayKey
    let count: Int
    let onTap: (DayKey) -> Void

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    let day = from.adding(days: i)
                    let display = ShiftDisplay.resolved(raw: store.shift(on: day), covered: store.isCovered(day), matcher: store.matcher)
                    Button { onTap(day) } label: {
                        HStack {
                            Text(day.dateText)
                                .foregroundStyle(DS.Palette.textSecondary)
                            Spacer()
                            if let display {
                                ShiftLabel(display: display, font: DS.Font.callout)
                            } else {
                                Text("—").foregroundStyle(DS.Palette.textMuted)
                            }
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < count - 1 { Divider() }
                }
            }
            .padding(.top, 8)
        } label: {
            CardTitle(title: "之后两周排班", icon: "calendar")
        }
        .card()
    }
}

/// 发生长时间未同步或连续失败时，明确标注排班时效。
private struct StaleSyncBanner: View {
    @EnvironmentObject private var store: AppStore
    let onLogin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            Label(store.syncLooksBroken ? "排班可能已过期" : "这次同步未成功", systemImage: "exclamationmark.triangle.fill")
                .font(DS.Font.headline)
                .foregroundStyle(DS.Palette.danger)
            if let last = store.settings.lastSync {
                Text("保留上次排班 · \(last.formatted(date: .abbreviated, time: .shortened))")
                    .font(DS.Font.body)
            } else {
                Text("尚未成功同步排班").font(DS.Font.body)
            }
            if store.settings.syncState?.isFailure == true, let message = store.settings.lastSyncMessage {
                Text(message).font(DS.Font.body).fixedSize(horizontal: false, vertical: true)
            }
            AppActionRow {
                if store.settings.syncState == .needsLogin {
                    Button(action: onLogin) { Label("重新登录", systemImage: "person.badge.key") }
                }
                Button {
                    Task {
                        guard !store.isSyncing else { return }
                        let ok = await store.sync(userInitiated: true, source: "失败横幅")
                        ToastCenter.shared.show(ok ? "同步成功" : (store.settings.lastSyncMessage ?? "还是没成功"),
                                                style: ok ? .success : .error)
                    }
                } label: {
                    Label(store.isSyncing ? "正在同步…" : "重试", systemImage: "arrow.clockwise")
                }
                .disabled(store.isSyncing)
                NavigationLink { DiagnosticsView() } label: { Label("看原因", systemImage: "stethoscope") }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(DS.Palette.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(tint: DS.Palette.danger)
    }
}

/// 网站公告有未读新内容：今天页展示条数，支持点开详情或一键标为已读
private struct NoticeChangeCard: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let unread = store.unreadNewNotices
        if let first = unread.first {
            HStack(alignment: .top, spacing: DS.Space.s) {
                NavigationLink { SiteNoticesView() } label: {
                    HStack(alignment: .top, spacing: DS.Space.s) {
                        Image(systemName: "pin.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("网站公告有更新")
                                    .font(.caption.weight(.bold)).foregroundStyle(.orange)
                                Text("\(unread.count) 条未读")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                            Text(first)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)

                Button("已读") {
                    Haptics.tap()
                    store.markNoticesRead()
                }
                .font(.caption2.weight(.bold))
                .buttonStyle(.bordered)
                .frame(minWidth: 44, minHeight: 44)
                .tint(.orange)
                .accessibilityLabel("将新公告标为已读")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(tint: .orange)
        }
    }
}

/// 最近 3 天内同步发现的排班变动。
private struct RecentChanges: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let recent = store.records.changeLog.filter { Date().timeIntervalSince($0.date) < 3 * 86_400 }
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle(title: "最近排班变动", icon: "arrow.left.arrow.right", color: .orange) {
                    ConfirmButton(title: "清除", message: "最近的排班变动记录会从首页清掉（全员变动历史不受影响）。") {
                        store.records.changeLog = []
                    }
                        .font(.footnote)
                }
                ForEach(recent, id: \.self) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.date.formatted(date: .abbreviated, time: .shortened) + " 发现")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(entry.text)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .card(tint: .orange)
        }
    }
}

/// 收藏的同事今天、明天在哪个组。
private struct FavoritesCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    var body: some View {
        if !store.settings.favorites.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(title: "关注的同事", icon: "star.fill", color: .orange)
                    .padding(.bottom, 8)
                ForEach(Array(store.settings.favorites.enumerated()), id: \.element) { i, name in
                    NavigationLink {
                        MemberScheduleView(name: name)
                    } label: {
                        let row = typeSize >= .xxLarge
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
                            : AnyLayout(HStackLayout(spacing: DS.Space.xs))
                        HStack {
                            row {
                                HStack(spacing: DS.Space.xs) {
                                    Avatar(name: name, size: 28)
                                    Text(name).foregroundStyle(DS.Palette.textPrimary)
                                    Spacer(minLength: 0)
                                }
                                post("今天", store.roster[name]?[today], day: today)
                                post("明天", store.roster[name]?[today.adding(days: 1)], day: today.adding(days: 1))
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.textMuted)
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < store.settings.favorites.count - 1 { Divider() }
                }
            }
            .card()
        }
    }

    private func post(_ label: String, _ raw: String?, day: DayKey) -> some View {
        let uncertain = raw == nil && store.canSync && store.settings.syncState?.isFailure == true
        let display = ShiftDisplay.resolved(raw: raw, covered: !uncertain && store.isCovered(day), matcher: store.matcher)
        return HStack(spacing: DS.Space.xxs) {
            Text(label).foregroundStyle(DS.Palette.textSecondary)
            if let display {
                Image(systemName: display.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(display.color)
            }
            Text(display?.name ?? "—").foregroundStyle(DS.Palette.textPrimary)
        }
        .font(DS.Font.caption)
    }
}

private struct EmptyScheduleHint: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有排班数据", systemImage: "tray")
                .font(.headline)
            Text(store.role == .admin
                 ? "可同步值班网站、在日历中录入，或前往「设置 → 管理员工具」导入排班表。"
                 : "可同步值班网站，或在日历中逐日录入。")
                .font(.subheadline)
                .foregroundStyle(DS.Palette.textSecondary)
            SyncNowButton(source: "今天页")
                .font(.subheadline.weight(.semibold))
        }
        .card(tint: Theme.accent)
    }
}

struct SyncStatus: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(spacing: 4) {
            if store.isSyncing {
                HStack(spacing: DS.Space.xs) { DSSpinner(size: 14); Text("正在同步…") }
            } else if store.canSync {
                if let message = store.settings.lastSyncMessage {
                    Text(message)
                }
                if let last = store.settings.lastSync {
                    Text("上次成功同步：\(last.formatted(date: .abbreviated, time: .shortened))")
                }
                Text("下拉可刷新")
            }
        }
        .font(.caption)
        .foregroundStyle(DS.Palette.textSecondary)
        .frame(maxWidth: .infinity)
    }
}

/// 找人换班入口：永远默认定位到「下一个未来有班的日子」（今天开班前才考虑今天，否则从明天起找），绝不把人锁死在今天！
struct NextWorkSwapView: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    var body: some View {
        let now = Date()
        let startToday = Calendar.app.date(from: DateComponents(
            year: today.year, month: today.month, day: today.day,
            hour: store.settings.dutyStart.hour, minute: store.settings.dutyStart.minute
        ))
        let startOffset = (startToday.map { now < $0 } ?? false) ? 0 : 1
        let day = (startOffset...30).map { today.adding(days: $0) }
            .first { !DayRules.posts(store.shift(on: $0), matcher: store.matcher).isEmpty }
            ?? today.adding(days: 1)
        SwapHelperView(day: day)
    }
}

/// 下次遥测雷达入口卡片与排班预警
private struct DutyInsightCard: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey
    let warningsOnly: Bool

    var body: some View {
        let turn = warningsOnly ? nil : store.myDutyTurn(computeIfNeeded: false)
        let warnings = store.myRestWarnings()
        if turn != nil || !warnings.isEmpty {
            NavigationLink { DutyForecastView() } label: {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if let turn {
                        HStack(spacing: DS.Space.s) {
                            IconBadge(icon: "antenna.radiowaves.left.and.right", size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("下次遥测").font(DS.Font.caption).foregroundStyle(.secondary)
                                    if let line = turn.line {
                                        Chip(text: "\(line)线", color: DS.Palette.vivid[1])
                                    }
                                }
                                Text(turnText(turn)).font(DS.Font.headline).foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    if let turn, turn.scheduled, let day = turn.day,
                       let window = DutyWorkbench.window(on: day, schedule: store.mySchedule, matcher: store.matcher,
                                                        handover: store.settings.dutyStart, calendar: .app) {
                        TimelineView(.everyMinute) { tick in
                            TelemetryRunway(now: tick.date, window: window)
                        }
                    }
                    ForEach(warnings.prefix(3), id: \.key) { w in
                        Label {
                            Text(w.text).font(DS.Font.caption).foregroundStyle(.primary).multilineTextAlignment(.leading)
                        } icon: {
                            Image(systemName: w.kind == .assigned ? "exclamationmark.triangle.fill" : "questionmark.circle")
                                .foregroundStyle(w.kind == .assigned ? DS.Palette.warning : Color.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(tint: warnings.contains { $0.kind == .assigned } ? DS.Palette.warning : DS.Palette.vivid[1])
            }
            .buttonStyle(PressableStyle())
        }
    }

    private func turnText(_ t: AppStore.DutyTurn) -> String {
        if t.scheduled, let day = t.day {
            return day == today ? "今天（网站已排）" : "\(day.dateText)（网站已排）"
        }
        let ahead = t.ahead == 0 ? "下一个就是你" : "前面还有 \(t.ahead) 人"
        return (t.day.map { "大约 \($0.dateText) · " } ?? "") + ahead
    }
}

/// A moving marker tracks the week before handover, then the active shift.
private struct TelemetryRunway: View {
    let now: Date
    let window: DutyWorkbench.Window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder var body: some View {
        if now < window.end {
            let active = window.contains(now)
            let target = active ? window.end : window.start
            let seconds = target.timeIntervalSince(now)
            let horizon = active ? window.end.timeIntervalSince(window.start) : 7 * 86400.0
            let progress = min(1, max(0, 1 - seconds / max(horizon, 1)))
            VStack(alignment: .leading, spacing: 5) {
                Label((active ? "距交班 " : "距接班 ") + remaining(seconds), systemImage: "clock")
                    .foregroundStyle(DS.Palette.textPrimary)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                if seconds <= horizon {
                    GeometryReader { proxy in
                        let width = max(0, proxy.size.width - 20)
                        ZStack(alignment: .leading) {
                            Capsule().fill(DS.Palette.accentSoft).frame(height: 3)
                            Capsule().fill(DS.Palette.accent).frame(width: 10 + CGFloat(progress) * width, height: 3)
                            Image(systemName: "paperplane.fill").font(.caption.weight(.bold))
                                .foregroundStyle(DS.Palette.accent)
                                .frame(width: 20, height: 20)
                                .background(DS.Palette.cardSurface, in: Circle())
                                .offset(x: CGFloat(progress) * width)
                        }
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: progress)
                    }
                    .frame(height: 20)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func remaining(_ seconds: TimeInterval) -> String {
        let min = Int(ceil(seconds / 60))
        if min >= 1440 { return "\(min / 1440) 天 \(min / 60 % 24) 小时" }
        if min >= 60 { return "\(min / 60) 小时 \(min % 60) 分" }
        return "\(min) 分钟"
    }
}

/// 管理者（领导）首页：自己没有排班，看全员今天、明天的分工，以及各种全员统计的入口
struct ManagerHomeView: View {
    var onReturnHome: (() -> Void)? = nil
    var onOpenSite: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var searching = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var currentDay: DayKey = .today
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 74
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: tileWidth), spacing: DS.Space.xs)] }

    var body: some View {
        let today = currentDay
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Space.m) {
                    TimelineView(.everyMinute) { context in
                        DateHeader(date: context.date)
                    }
                    DutyMissionLinks()
                    TodayMonitorPreview()
                    ScheduleReviewLink()
                    TimelineView(.everyMinute) { DutySourceStrip(now: max($0.date, Date())) }
                    Label("管理者 · 只读", systemImage: "eye")
                        .font(DS.Font.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DutyRosterHorizon(start: today, manager: true)
                    rosterCard(title: "今天全员分工", day: today)
                    rosterCard(title: "明天", day: today.adding(days: 1))
                    VStack(alignment: .leading, spacing: DS.Space.s) {
                        Text("查看").font(DS.Font.overline).kerning(0.6).foregroundStyle(.secondary)
                        LazyVGrid(columns: columns, spacing: DS.Space.s) {
                            tile("周工作台", "checklist.checked") { DepartmentPlannerView() }
                                .accessibilityIdentifier("weekly.report.manager")
                            tile("本周全员", "tablecells") { WeekRosterView() }
                            tile("按日查看", "calendar") { DayRosterView(day: today) }
                            tile("工作量", "chart.bar") { WorkloadView() }
                            tile("均衡分析", "scalemass") { FairnessView() }
                            tile("排班规律", "wand.and.stars") { SchedulePatternsView() }
                            tile("全年统计", "calendar.badge.clock") { YearStatsView() }
                            tile("换班记录", "arrow.left.arrow.right") { TeamChangesView() }
                            Button { searching = true } label: { label("搜索成员", "magnifyingglass") }
                                .buttonStyle(PressableStyle())
                        }
                    }
                    .card()
                    SyncStatus()
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.bottom, DS.Space.l)
                .frame(maxWidth: DS.readableWidth)
                .frame(maxWidth: .infinity)
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                currentDay = .today
            }
            .onAppear {
                let nowDay = DayKey.today
                if currentDay != nowDay { currentDay = nowDay }
            }
            .appBackground()
            .refreshable {
                guard store.canSync, !store.isSyncing else { return }
                let syncTask = Task { @MainActor in
                    await store.sync(userInitiated: true)
                }
                let ok = await syncTask.value
                guard !Task.isCancelled else { return }
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"), style: ok ? .success : .error)
            }
            .navigationDestination(for: DutyMissionRoute.self) { $0.destination }
            .navigationTitle("")
            .observeTabRootNavigationDepth(tabID: "today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let onReturnHome {
                        WorkspaceHomeButton(accessibilityID: "workspace.backToHome", action: onReturnHome)
                    }
                }
                if let onOpenSite {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            Haptics.tap()
                            onOpenSite()
                        } label: {
                            Label("原网站", systemImage: "globe")
                        }
                    }
                }
            }
            .sheet(isPresented: $searching) { MemberSearchSheet() }
        }
    }

    private func rosterCard(title: String, day: DayKey) -> some View {
        let list = store.dayRoster(day)
        return NavigationLink { DayRosterView(day: day) } label: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack {
                    Text(title).font(DS.Font.headline).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                if list.isEmpty {
                    Text("网站上还没有这天的全员排班").font(DS.Font.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(list.prefix(2)), id: \.post) { item in
                    let row = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xxs))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DS.Space.s))
                    row {
                        Text(store.matcher.displayName(item.post))
                            .font(DS.Font.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: typeSize.isAccessibilitySize ? nil : 72, alignment: .leading)
                        Text(item.names.joined(separator: "、"))
                            .font(DS.Font.body)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    }
                }
                if list.count > 2 {
                    Text("查看全部 \(list.count) 个岗位").font(.subheadline.weight(.medium))
                        .foregroundStyle(DS.Palette.accent)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(PressableStyle())
    }

    private func tile<D: View>(_ title: String, _ icon: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) { label(title, icon) }
            .buttonStyle(PressableStyle())
    }

    private func label(_ title: String, _ icon: String) -> some View {
        VStack(spacing: DS.Space.xxs + 2) {
            IconBadge(icon: icon, size: 40)
            Text(title).font(DS.Font.caption).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}


/// No automatic confirmation on pull-to-refresh, including a manual retry.
private struct ScheduleReviewLink: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if let review = store.pendingScheduleReview {
            NavigationLink {
                ScheduleReviewView(review: review)
            } label: {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    Label("排班有较大变化，已保留原班表", systemImage: "calendar.badge.exclamationmark")
                        .font(.headline)
                    Label("核对 \(review.changes.count) 天变更", systemImage: "arrow.right")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(DS.Palette.accent)
                }.card(tint: DS.Palette.warning)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.reviewChanges")
        }
    }
}

private struct ScheduleReviewView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let review: AppStore.ScheduleReview
    @State private var checking = false
    @State private var error: String?

    private func shiftImpact(day: DayKey, old: String?, new: String?) -> String? {
        let previous = old.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } ?? false
        let updated = new.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } ?? false
        guard previous != updated else { return nil }
        let next = day.adding(days: 1)
        let when = "\(next.month)月\(next.day)日 \(store.settings.dutyStart.text)"
        return updated ? "新增跨日值班，预计 \(when) 交班。请核对提醒。" : "原定 \(when) 交班有变。请核对次日安排。"
    }

    var body: some View {
        List {
            if store.pendingScheduleReview?.id == review.id {
                ScheduleImpactSection(review: review)
                Section("当前班表 → 网站最新排班") {
                    ForEach(review.changes, id: \.day) { change in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(change.day.description).font(.headline.monospacedDigit())
                            Label(change.old ?? "无记录", systemImage: "minus.circle")
                                .foregroundStyle(DS.Palette.textSecondary)
                            Label(change.new ?? "无记录", systemImage: "plus.circle.fill")
                                .foregroundStyle(DS.Palette.accent)
                            if let impact = shiftImpact(day: change.day, old: change.old, new: change.new) {
                                Text(impact).font(.subheadline).foregroundStyle(DS.Palette.warning)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Button {
                    guard !checking else { return }
                    checking = true
                    Task {
                        let accepted = await store.acceptScheduleReview(review.id)
                        checking = false
                        if accepted { dismiss() }
                        else { error = store.settings.lastSyncMessage ?? "变更已过期，请返回重新同步。" }
                    }
                } label: {
                    Label(checking ? "正在重新核对" : "确认全部变更并同步", systemImage: "checkmark.circle")
                }
                .disabled(checking || store.isSyncing)
            } else {
                Text("本次核对已失效，请返回查看最新排班。")
            }
            if let error { Text(error).foregroundStyle(DS.Palette.danger) }
        }
        .appList()
        .hidesFloatingTabBar()
        .navigationTitle("核对变更")
        .navigationBarTitleDisplayMode(.inline)
    }
}
