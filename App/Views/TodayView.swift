import SwiftUI

struct TodayView: View {
    var onReturnHome: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: DayKey?
    @State private var searching = false
    /// 红色横幅上点了「重新登录」：登录页挂在这一页上，同步成功、横幅消失时登录页不会跟着被关掉
    @State private var loggingIn = false

    var body: some View {
        if store.role == .manager {
            ManagerHomeView(onReturnHome: onReturnHome)
        } else {
            personal
        }
    }

    private var personal: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let today = DayKey(date: context.date, calendar: .app)
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 900 && !typeSize.isAccessibilitySize
                    ScrollView {
                        LazyVStack(spacing: DS.Space.m) {
                            DateHeader(date: context.date).staggered(0)
                            if !SigningInfo.isTestFlight, let days = SigningInfo.daysLeft, days <= 2 {
                                Label("签名还有 \(days) 天到期：打开 LocalDevVPN，再到 SideStore 点「Refresh All」续签",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(DS.Font.body)
                                    .card(tint: DS.Palette.warning)
                            }
                            if store.syncLooksBroken {
                                StaleSyncBanner { loggingIn = true }
                            }
                            if let warning = store.settings.syncHealthWarning {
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
                            if store.settings.aliases.isEmpty && !store.roster.isEmpty {
                                NavigationLink { WhoAmIView() } label: {
                                    Label("还没设置你是谁：点这里从全员名单里选自己", systemImage: "person.crop.circle.badge.questionmark")
                                        .font(DS.Font.body)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .card(tint: DS.Palette.accent)
                                }
                                .buttonStyle(PressableStyle())
                            }
                            if store.schedule.isEmpty {
                                EmptyScheduleHint()
                            }
                            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.m))
                                              : AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
                            layout {
                                TodayHero(day: today, onToday: { Haptics.tap(); editing = today },
                                          onTomorrow: { Haptics.tap(); editing = today.adding(days: 1) })
                                DutyWorkbenchCard(now: context.date)
                            }
                            .staggered(1)
                            NoticeChangeCard().staggered(2)
                            // 下面的卡片按自己排的顺序（设置 › 显示 › 今天页的卡片），游戏已独立放到底部导航栏
                            let hidden = Set(store.settings.hiddenTodayCards)
                            ForEach(Array(store.settings.todayCards.filter { $0 != .games && !hidden.contains($0.rawValue) }.enumerated()),
                                    id: \.element) { i, card in
                                todayCard(card, today: today).staggered(min(2 + i / 2, 7))
                            }
                            NavigationLink { TodayLayoutView() } label: {
                                Label("调整今天页的卡片", systemImage: "slider.horizontal.3")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, DS.Space.m)
                        .padding(.bottom, DS.Space.l)
                        // iPad 上限宽居中（两边空白处也能滑动）
                        .frame(maxWidth: wide ? 1000 : DS.readableWidth)
                        .frame(maxWidth: .infinity)
                    }
                    .appBackground()
                }
            }
            .refreshable {
                // 使用独立 Task 防止下拉回弹或 TimelineView 刷新触发 SwiftUI 取消导致误报失败
                guard store.canSync else { return }
                let syncTask = Task { @MainActor in
                    await store.sync(userInitiated: true)
                }
                let ok = await syncTask.value
                guard !Task.isCancelled else { return }
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"),
                                        style: ok ? .success : .error)
            }
            .navigationTitle("")
            .observeTabRootNavigationDepth(tabID: "today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    if let onReturnHome {
                        Button {
                            Haptics.tap()
                            onReturnHome()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 13, weight: .bold))
                                Text("返回首页")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                        }
                        .accessibilityLabel("返回首页")
                        .accessibilityIdentifier("workspace.backToHome")
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    NavigationLink {
                        PassPlanView()
                    } label: {
                        Label("发计划", systemImage: "paperplane")
                    }
                    .accessibilityIdentifier("today.toolbar.plan")
                    NavigationLink {
                        DayRosterView()
                    } label: {
                        Label("值班表", systemImage: "tablecells")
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
            // 「下次遥测」的推算在后台算好（数据变了、过了零点都重算）
            .task(id: "\(store.dataRevision)-\(DayKey.today)") {
                await store.warmRotation()
                await store.archivePastYears()
            }
        }
    }

    @ViewBuilder
    private func todayCard(_ card: TodayCard, today: DayKey) -> some View {
        switch card {
        case .week: WeekStrip(from: today) { Haptics.tap(); editing = $0 }
        case .workLog: WorkLogCard(day: today)
        case .dutyInsight: DutyInsightCard(today: today)
        case .tasks: TaskChecklistCard(day: today)
        case .changes: RecentChanges()
        case .meeting: MeetingCard(today: today)
        case .stats:
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
                                                     : AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s))
            layout {
                MonthStatCard(today: today)
                QuickActions(today: today) { searching = true }
            }
        case .games: EmptyView()
        case .favorites: FavoritesCard(today: today)
        case .upcoming: UpcomingList(from: today.adding(days: 8), count: 14) { editing = $0 }
        case .syncStatus: SyncStatus()
        }
    }
}

/// 顶部日期：问候小字 → 超大日号 → 月份和星期
private struct DateHeader: View {
    let date: Date

    var body: some View {
        let day = DayKey(date: date, calendar: .app)
        VStack(alignment: .leading, spacing: 0) {
            Text(Theme.greeting(date))
                .font(DS.Font.overline)
                .kerning(1.2)
                .foregroundStyle(.secondary)
            HStack(alignment: .lastTextBaseline, spacing: DS.Space.s) {
                Text("\(day.day)")
                    .font(DS.Font.giant)
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "\(day.month)月")
                        .font(DS.Font.title)
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                    Text(day.weekdayText)
                        .font(DS.Font.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.bottom, DS.Space.xs)
            }
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DS.Space.xs)
    }
}

/// 今天的大卡片：按班次颜色的渐变玻璃卡，超大圆体字显示分工、组别工作内容，下面带明天。
private struct TodayHero: View {
    @EnvironmentObject private var store: AppStore
    let day: DayKey
    let onToday: () -> Void
    let onTomorrow: () -> Void

    var body: some View {
        let raw = store.shift(on: day)
        let display = ShiftDisplay.resolved(raw: raw, covered: store.isCovered(day), matcher: store.matcher)
        // 无排班数据时使用主题色；已覆盖但未分配岗位时统一用绿色「无分工」
        let color = display?.color ?? DS.Palette.accent
        let tomorrow = day.adding(days: 1)
        let tomorrowRaw = store.shift(on: tomorrow)
        let nextDisplay = ShiftDisplay.resolved(raw: tomorrowRaw, covered: store.isCovered(tomorrow), matcher: store.matcher)
        let isDuty = raw.map { WorkloadCounter.isDuty(store.matcher.displayName($0)) } ?? false
        let notes = store.notes(for: raw)
        let tomorrowNotes = store.notes(for: tomorrowRaw)

        VStack(alignment: .leading, spacing: DS.Space.m) {
            Button(action: onToday) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    HStack {
                        Label("今天", systemImage: display?.symbol ?? "calendar")
                            .font(DS.Font.caption)
                            .padding(.horizontal, DS.Space.xs)
                            .padding(.vertical, DS.Space.xxs)
                            .background(Color.white.opacity(0.16), in: Capsule())
                        Spacer()
                        if store.settings.morningEnabled {
                            Label("每天 \(store.settings.morning.text)", systemImage: "bell")
                                .font(DS.Font.caption)
                                .opacity(0.85)
                        }
                    }
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(display?.name ?? "暂无数据")
                            .font(DS.Font.hero)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        if isDuty {
                            Text("值班到明天 \(store.settings.dutyStart.text)")
                                .font(DS.Font.callout)
                                .opacity(0.9)
                        }
                    }
                    // 这个组要干什么（电脑版网页上的说明，或自己在设置里填写的）
                    if !notes.isEmpty {
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            ForEach(notes, id: \.group) { item in
                                GroupNoteView(group: notes.count > 1 ? item.group : nil, note: item.note,
                                              cautionBackground: Color.white.opacity(0.14))
                            }
                        }
                        .padding(DS.Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.shift.current")

            Button(action: onTomorrow) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack(spacing: DS.Space.xs) {
                        Text("明天").font(DS.Font.caption).opacity(0.8)
                        if let nextDisplay {
                            Image(systemName: nextDisplay.symbol).font(.system(size: 12, weight: .semibold))
                            Text(nextDisplay.name).font(DS.Font.callout)
                        } else {
                            Text("—").font(DS.Font.callout)
                        }
                        Spacer()
                        if store.settings.eveningEnabled {
                            Text("前一天 \(store.settings.evening.text) 提醒").font(DS.Font.caption).opacity(0.7)
                        }
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).opacity(0.6)
                    }
                    if let first = tomorrowNotes.first {
                        // 明天只看一眼要做的事（注意事项点进去看）
                        let work = GroupNotes.displayLines(GroupNotes.split(first.note).work).joined(separator: " ")
                        if !work.isEmpty {
                            Text(tomorrowNotes.count > 1 ? "\(first.group)：\(work)" : work)
                                .font(DS.Font.caption)
                                .opacity(0.75)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
                .padding(.top, DS.Space.s)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.22)).frame(height: 0.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.shift.tomorrow")
        }
        .foregroundStyle(.white)
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
            shape.fill(Theme.gradient(color))
                // 顶边高光 + 底部一点暗，像一块有厚度的玻璃
                .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.45), Color.white.opacity(0.05)],
                                                            startPoint: .top, endPoint: .bottom), lineWidth: 1))
                // 右下角一个很淡的大图标水印，不抢文字
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: display?.symbol ?? "calendar")
                        .font(.system(size: 108, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.07))
                        .offset(x: 18, y: 26)
                }
                .clipShape(shape)
        }
        .shadow(color: color.opacity(0.24), radius: 10, x: 0, y: 4)
        .contentShape(Rectangle())
    }
}

/// 接下来 7 天，一格一天，横着滑。采用轻量化预混实心色卡，彻底消除 7 路实时毛玻璃掉帧。
private struct WeekStrip: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .body) private var dayWidth: CGFloat = 68
    let from: DayKey
    let onTap: (DayKey) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.xs) {
                ForEach(1...7, id: \.self) { i in
                    let day = from.adding(days: i)
                    let display = ShiftDisplay.resolved(raw: store.shift(on: day), covered: store.isCovered(day), matcher: store.matcher)
                    let holiday = ChinaHolidays.isHoliday(day)
                    let tint = display?.color
                    let tileFill = tint.map { DS.Palette.cardSurface.blended(with: $0, scheme == .dark ? 0.22 : 0.12) }
                        ?? DS.Palette.cardSurface
                    Button { onTap(day) } label: {
                        VStack(spacing: DS.Space.xs) {
                            Text(i == 1 ? "明天" : day.weekdayText)
                                .font(DS.Font.overline)
                                .foregroundStyle(holiday ? DS.Palette.danger : .secondary)
                            Text("\(day.day)").font(DS.Font.title)
                            Image(systemName: display?.symbol ?? "minus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(display?.color ?? DS.Palette.iconSecondary)
                                .frame(height: 16)
                            Text(display?.name ?? "—")
                                .font(DS.Font.caption)
                                .foregroundStyle(display == nil ? .secondary : .primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .padding(.vertical, DS.Space.s)
                        .frame(minWidth: dayWidth, maxWidth: dayWidth, minHeight: 112)
                        .background(tileFill, in: RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                                .strokeBorder((tint ?? DS.Palette.hairline).opacity(tint == nil ? 1 : 0.35), lineWidth: 1)
                        )
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.vertical, DS.Space.xxs)
        }
    }
}

/// 本月到今天的数字：工作量、遥测、待休（数字会从 0 跳上来）
private struct MonthStatCard: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    var body: some View {
        let report = store.workload(year: today.year, month: today.month)
        let me = report.people.first { store.isMe($0.name) }
        let rest = store.myRosterName.flatMap { store.settings.restBalance[$0] }
        NavigationLink { WorkloadView() } label: {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Text("本月 · 到今天")
                    .font(DS.Font.overline).kerning(0.6).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .lastTextBaseline, spacing: DS.Space.xxs) {
                        CountUpText(value: me?.workDays ?? 0, font: DS.Font.giant)
                            .foregroundStyle(LinearGradient(colors: [DS.Palette.accent, DS.Palette.vivid[2]], startPoint: .leading, endPoint: .trailing))
                        Text("天").font(DS.Font.caption).foregroundStyle(.secondary)
                    }
                    Text("工作量").font(DS.Font.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: DS.Space.m) {
                    VStack(alignment: .leading, spacing: 0) {
                        CountUpText(value: me?.presentDays ?? 0, font: DS.Font.title)
                            .foregroundStyle(DS.Palette.vivid[6])
                        Text("上班").font(DS.Font.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        CountUpText(value: me?.dutyDays ?? 0, font: DS.Font.title)
                            .foregroundStyle(DS.Palette.vivid[1])
                        Text("遥测").font(DS.Font.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        // 网站上还没读到我的待休：显示「—」，不显示成 0 天
                        if let rest {
                            CountUpText(value: rest, font: DS.Font.title)
                                .foregroundStyle(DS.Palette.vivid[4])
                        } else {
                            Text("—").font(DS.Font.title).foregroundStyle(.tertiary)
                        }
                        Text("待休").font(DS.Font.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
        .buttonStyle(PressableStyle())
    }
}

/// 小游戏入口：直接进勇者乱斗的横屏大厅，或进入星了个星。
private struct GamesCard: View {
    @State private var showingArena = false
    @ObservedObject private var growth = ArenaProgressStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            CardTitle(title: "小游戏", icon: "gamecontroller")
            Button {
                Haptics.tap()
                showingArena = true
            } label: {
                HStack(spacing: DS.Space.s) {
                    Text("🛡️").font(.system(size: 30))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("勇者乱斗")
                            .font(.system(size: 19, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                        Text(growth.progress.totalTrophies > 0
                             ? "🏆 \(growth.progress.totalTrophies) · 冒险 ⭐️ \(growth.progress.totalStoryStars)/\(ArenaStory.levels.count * 3)"
                             : "3D 横屏对战：11 种玩法、冒险、和同事一起打")
                            .font(DS.Font.caption)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("开打")
                        .font(.system(size: 15, weight: .black, design: .rounded))
                        .foregroundStyle(Color(red: 0.45, green: 0.25, blue: 0))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(red: 1, green: 0.78, blue: 0.2), in: Capsule())
                }
                .padding(DS.Space.s)
                .background(
                    LinearGradient(colors: [Color(red: 0.25, green: 0.55, blue: 1), Color(red: 0.4, green: 0.25, blue: 0.85)],
                                   startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            NavigationLink { TileGameHomeView() } label: { small("星了个星", "square.stack.3d.up.fill", 6) }
        }
        .card()
        .fullScreenCover(isPresented: $showingArena) {
            ArenaHomeView()
        }
    }

    private func small(_ title: String, _ icon: String, _ color: Int) -> some View {
        HStack(spacing: DS.Space.xs) {
            IconBadge(icon: icon, color: DS.Palette.vivid[color], size: 30)
            Text(title).font(DS.Font.callout).foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(DS.Space.xs)
        .frame(maxWidth: .infinity)
        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
    }
}

/// 常用功能：单色玻璃图标，2×4 排
private struct QuickActions: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey
    let onSearch: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: DS.Space.xs), count: 2)

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("常用").font(DS.Font.overline).kerning(0.6).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: DS.Space.s) {
                tile("发计划", "paperplane") { PassPlanView() }
                tile("本周全员", "tablecells") { WeekRosterView() }
                tile("均衡分析", "scalemass") { FairnessView() }
                tile("请假规划", "calendar.badge.minus") { LeavePlannerView() }
                tile("找人换班", "person.2") { NextWorkSwapView(today: today) }
                tile("换班账本", "book.closed") { SwapLedgerView() }
                Button(action: { Haptics.tap(); onSearch() }) { label("搜索成员", "magnifyingglass") }
                    .buttonStyle(PressableStyle())
                tile("自动同步", store.automationLooksMissing ? "exclamationmark.arrow.triangle.2.circlepath" : "arrow.triangle.2.circlepath",
                     color: store.automationLooksMissing ? DS.Palette.warning : nil) { AutomationGuideView() }
                tile("工作量", "chart.bar") { WorkloadView() }
                tile("全部功能", "square.grid.2x2") { AllFeaturesView() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func tile<D: View>(_ title: String, _ icon: String, color: Color? = nil,
                               @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) { label(title, icon, color: color) }
            .buttonStyle(PressableStyle())
            .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
    }

    private func label(_ title: String, _ icon: String, color: Color? = nil) -> some View {
        VStack(spacing: DS.Space.xxs + 2) {
            IconBadge(icon: icon, color: color, size: 40)
            Text(title).font(DS.Font.caption).foregroundStyle(color ?? .primary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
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
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let display {
                                ShiftLabel(display: display, font: DS.Font.callout)
                            } else {
                                Text("—").foregroundStyle(.tertiary)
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

/// 超过一天没同步成功：红色提示，避免照着旧排班上班。
private struct StaleSyncBanner: View {
    @EnvironmentObject private var store: AppStore
    let onLogin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(store.settings.lastSync.map { "从 \($0.formatted(date: .abbreviated, time: .shortened)) 起一直没同步成功" }
                  ?? "还没有同步成功过", systemImage: "exclamationmark.octagon.fill")
                .font(.headline)
            Text((store.settings.lastSyncMessage ?? "同步失败") + "\n现在显示的可能不是最新排班。")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            // 直接给办法：登录过期就重新登录，其它先重试，再不行看原因
            HStack(spacing: DS.Space.s) {
                if store.settings.syncState == .needsLogin {
                    Button(action: onLogin) { Label("重新登录", systemImage: "person.badge.key") }
                }
                Button {
                    Task {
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
            .tint(.white)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Theme.gradient(.red), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}

/// 今天、明天谁值遥测（全员排班里有就显示）
private struct TodayDutyLine: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    private func duty(_ day: DayKey) -> String? {
        let names = store.dayRoster(day).filter { WorkloadCounter.isDuty($0.post) }.flatMap(\.names)
        return names.isEmpty ? nil : names.joined(separator: "、")
    }

    var body: some View {
        let t = duty(today), m = duty(today.adding(days: 1))
        if t != nil || m != nil {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(DS.Palette.accent)
                Text("今天遥测 ").foregroundColor(.secondary) + Text(t ?? "—").fontWeight(.semibold)
                Spacer(minLength: DS.Space.s)
                Text("明天 ").foregroundColor(.secondary) + Text(m ?? "—").fontWeight(.semibold)
            }
            .font(.subheadline)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, DS.Space.s)
            .accessibilityElement(children: .combine)
        }
    }
}

/// 网站公告 7 天内有新内容：今天页提一句，点开看全部
private struct NoticeChangeCard: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if let changed = store.settings.siteNoticesChanged, Date().timeIntervalSince(changed) < 7 * 86_400,
           let first = store.settings.siteNoticesNew.first {
            NavigationLink { SiteNoticesView() } label: {
                HStack(alignment: .top, spacing: DS.Space.s) {
                    Image(systemName: "pin.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("网站公告有更新 · \(changed.formatted(.relative(presentation: .named)))")
                            .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        Text(first).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(tint: .orange)
            }
            .buttonStyle(PressableStyle())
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
                        HStack {
                            Avatar(name: name, size: 28)
                            Text(name)
                            Spacer()
                            post("今天", store.roster[name]?[today], day: today)
                            post("明天", store.roster[name]?[today.adding(days: 1)], day: today.adding(days: 1))
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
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
        let display = ShiftDisplay.resolved(raw: raw, covered: store.isCovered(day), matcher: store.matcher)
        return HStack(spacing: DS.Space.xxs) {
            Text(label).foregroundStyle(.secondary)
            if let display {
                Image(systemName: display.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(display.color)
            }
            Text(display?.name ?? "—")
        }
        .font(DS.Font.caption)
    }
}

private struct EmptyScheduleHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有排班数据", systemImage: "tray")
                .font(.headline)
            Text("连上值班网站自动同步，或者在「设置 › 导入排班表」粘贴；也可以在「日历」里逐天点选。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }
}

/// 找人换班：点开时才找下一个有班的日子（没有就明天）
struct NextWorkSwapView: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    var body: some View {
        let day = (0...30).map { today.adding(days: $0) }
            .first { !SwapLedger.posts(store.shift(on: $0), matcher: store.matcher).isEmpty } ?? today.adding(days: 1)
        SwapHelperView(day: day)
    }
}


/// 下次遥测（按顺序推算）和排班预警（值完遥测该休却排了岗位、工作日没写休息）
private struct DutyInsightCard: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    var body: some View {
        // 推算在后台算（TodayView 出现时开始），算好前先不显示「下次遥测」
        let turn = store.myDutyTurn(computeIfNeeded: false)
        let warnings = store.myRestWarnings()
        if turn != nil || !warnings.isEmpty {
            NavigationLink { SchedulePatternsView() } label: {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    if let turn {
                        HStack(spacing: DS.Space.s) {
                            IconBadge(icon: "antenna.radiowaves.left.and.right", size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("下次遥测").font(DS.Font.caption).foregroundStyle(.secondary)
                                Text(turnText(turn)).font(DS.Font.headline).foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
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
            return day == today ? "今天" : "\(day.dateText)（网站已排）"
        }
        let ahead = t.ahead == 0 ? "下一个就是你" : "前面还有 \(t.ahead) 人"
        return (t.day.map { "大约 \($0.dateText) · " } ?? "") + ahead
    }
}


/// 管理者（领导）首页：自己没有排班，看全员今天、明天的分工，以及各种全员统计的入口
struct ManagerHomeView: View {
    var onReturnHome: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var searching = false
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 74
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: tileWidth), spacing: DS.Space.xs)] }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let today = DayKey(date: context.date, calendar: .app)
                ScrollView {
                    VStack(spacing: DS.Space.m) {
                        DateHeader(date: context.date)
                        Label("管理者模式：只能查看，不能修改", systemImage: "eye")
                            .font(DS.Font.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        rosterCard(title: "今天全员分工", day: today)
                        rosterCard(title: "明天", day: today.adding(days: 1))
                        VStack(alignment: .leading, spacing: DS.Space.s) {
                            Text("查看").font(DS.Font.overline).kerning(0.6).foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, spacing: DS.Space.s) {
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
                    // iPad 上限宽居中（两边空白处也能滑动）
                    .frame(maxWidth: DS.readableWidth)
                    .frame(maxWidth: .infinity)
                }
                .appBackground()
            }
            .refreshable {
                let ok = await store.sync(userInitiated: true)
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"), style: ok ? .success : .error)
            }
            .navigationTitle("")
            .observeTabRootNavigationDepth(tabID: "today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if let onReturnHome {
                        Button {
                            Haptics.tap()
                            onReturnHome()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 13, weight: .bold))
                                Text("返回首页")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                        }
                        .accessibilityLabel("返回首页")
                        .accessibilityIdentifier("workspace.backToHome")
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
                ForEach(list, id: \.post) { item in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.s) {
                        Text(store.matcher.displayName(item.post))
                            .font(DS.Font.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 72, alignment: .leading)
                        Text(item.names.joined(separator: "、"))
                            .font(DS.Font.body)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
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
