import SwiftUI

struct TodayView: View {
    var onReturnHome: (() -> Void)? = nil
    var onOpenSite: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: DayKey?
    @State private var searching = false
    /// 红色横幅上点了「重新登录」：登录页挂在这一页上，同步成功、横幅消失时登录页不会跟着被关掉
    @State private var loggingIn = false

    @State private var currentDay: DayKey = .today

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
                let today = currentDay
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: DS.Space.m) {
                            // 仅把每分钟刷新限制在顶部时间头、当班进度条与值班工作台，下方 10+ 卡片零无效重绘
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                let liveDay = DayKey(date: context.date, calendar: .app)
                                VStack(spacing: DS.Space.m) {
                                    DateHeader(date: context.date)
                                        .id("today.top")
                                        .staggered(0)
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
                                        TodayHero(day: liveDay, now: context.date,
                                                  onToday: { Haptics.tap(); editing = liveDay },
                                                  onTomorrow: { Haptics.tap(); editing = liveDay.adding(days: 1) })
                                        DutyWorkbenchCard(now: context.date)
                                    }
                                    .staggered(1)
                                }
                            }
                            NoticeChangeCard().staggered(2)
                            let hidden = Set(store.settings.hiddenTodayCards)
                            ForEach(Array(store.settings.todayCards.filter { !hidden.contains($0.rawValue) }.enumerated()),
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
                        .frame(maxWidth: wide ? 1000 : DS.readableWidth)
                        .frame(maxWidth: .infinity)
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .dutyTabReselected)) { note in
                        if (note.object as? String) == "today" {
                            withAnimation(DS.Motion.spring) { proxy.scrollTo("today.top", anchor: .top) }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                        currentDay = .today
                    }
                    .onAppear {
                        let nowDay = DayKey.today
                        if currentDay != nowDay { currentDay = nowDay }
                    }
                    .appBackground()
                }
            }
            .refreshable {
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
                        WorkspaceHomeButton(accessibilityID: "workspace.backToHome", action: onReturnHome)
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    NavigationLink {
                        PassPlanView()
                    } label: {
                        Label("发计划", systemImage: "paperplane")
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
    private func todayCard(_ card: TodayCard, today: DayKey) -> some View {
        switch card {
        case .week: WeekStrip(from: today) { Haptics.tap(); editing = $0 }
        case .workLog: WorkLogCard(day: today)
        case .dutyInsight: DutyInsightCard(today: today)
        case .tasks: TaskChecklistCard(day: today)
        case .changes: RecentChanges()
        case .meeting: WeeklyPlannerHomeCard()
        case .stats:
            VStack(spacing: DS.Space.s) {
                MonthKPIStrip(today: today)
                QuickActionDock(today: today)
            }
        case .favorites: FavoritesCard(today: today)
        case .upcoming: UpcomingList(from: today.adding(days: 8), count: 14) { editing = $0 }
        case .syncStatus: SyncStatus()
        }
    }
}

/// 顶部日期：问候小字（带姓名，如「下午好，吴庸」）→ 超大日号 → 月份和星期
private struct DateHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var store: AppStore
    let date: Date

    private var greetingLine: String {
        let base = Theme.greeting(date)
        let candidate = store.myRosterName
            ?? store.settings.aliases.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            ?? (store.role == .manager ? "管理员" : nil)
        let clean = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return clean.isEmpty ? base : "\(base)，\(clean)"
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: DS.Space.s))
        layout {
            dateBlock
            if !store.settings.hiddenTodayCards.contains(TodayCard.gamesShortcutKey) {
                NavigationLink { GamesHomeView().hidesFloatingTabBar() } label: {
                    Label("游戏", systemImage: "gamecontroller")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, DS.Space.m)
                        .frame(minHeight: 44)
                        .background(DS.Palette.accentSoft, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityIdentifier("today.games")
            }
        }
    }

    private var dateBlock: some View {
        let day = DayKey(date: date, calendar: .app)
        return VStack(alignment: .leading, spacing: 0) {
            Text(greetingLine)
                .font(DS.Font.overline)
                .kerning(1.2)
                .foregroundStyle(DS.Palette.textSecondary)
            HStack(alignment: .lastTextBaseline, spacing: DS.Space.s) {
                Text("\(day.day)")
                    .font(DS.Font.giant)
                    .foregroundStyle(DS.Palette.textPrimary)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "\(day.month)月")
                        .font(DS.Font.title)
                        .foregroundStyle(DS.Palette.accent.blended(with: DS.Palette.textPrimary, 0.22))
                        .accessibilityAddTraits(.isHeader)
                    Text(day.weekdayText)
                        .font(DS.Font.callout)
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                .padding(.bottom, DS.Space.xs)
            }
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DS.Space.xs)
    }
}

/// 今天的大卡片：班次梯度渐变玻璃卡 + 24h 跨零点遥测感知进度条 + 行级 diff 组别说明（无按钮嵌套）+ 明日预览。
private struct TodayHero: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    let day: DayKey
    let now: Date
    let onToday: () -> Void
    let onTomorrow: () -> Void

    private func shiftProgress(activeDuty: DutyWorkbench.Window?, isWorking: Bool) -> (fraction: Double, label: String)? {
        if let window = activeDuty, window.contains(now) {
            let total = max(1, window.end.timeIntervalSince(window.start))
            let elapsed = now.timeIntervalSince(window.start)
            let rem = Int(max(0, window.end.timeIntervalSince(now))) / 60
            let h = rem / 60, m = rem % 60
            let remText = h > 0 ? "距交班还剩 \(h)小时\(m)分" : "距交班还剩 \(m) 分钟"
            return (min(1, max(0, elapsed / total)), remText)
        }
        guard isWorking else { return nil }
        let startTime = store.settings.dutyStart
        guard let start = Calendar.app.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                                 hour: startTime.hour, minute: startTime.minute)) else {
            return nil
        }
        let end = Calendar.app.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                         hour: 17, minute: 30))
            ?? start.addingTimeInterval(9 * 3600)
        guard now >= start && now < end else { return nil }
        let total = max(1, end.timeIntervalSince(start))
        let elapsed = now.timeIntervalSince(start)
        let rem = Int(max(0, end.timeIntervalSince(now))) / 60
        let h = rem / 60, m = rem % 60
        let remText = h > 0 ? "距下班还剩 \(h)小时\(m)分" : "距下班还剩 \(m) 分钟"
        return (min(1, max(0, elapsed / total)), remText)
    }

    var body: some View {
        let activeDuty = DutyWorkbench.current(now: now, schedule: store.mySchedule, matcher: store.matcher,
                                               handover: store.settings.dutyStart, calendar: .app)
        let isOvernightCarry = activeDuty.map { $0.day != day } ?? false
        let raw = store.shift(on: day)
        let display = ShiftDisplay.resolved(raw: raw, covered: store.isCovered(day), matcher: store.matcher)
        let overnightDisplay = isOvernightCarry
            ? ShiftDisplay.resolved(raw: activeDuty.flatMap { store.shift(on: $0.day) }, covered: true, matcher: store.matcher)
            : nil
        let heroDisplay = overnightDisplay ?? display
        let color = heroDisplay?.color ?? DS.Palette.accent
        let tomorrow = day.adding(days: 1)
        let tomorrowRaw = store.shift(on: tomorrow)
        let nextDisplay = ShiftDisplay.resolved(raw: tomorrowRaw, covered: store.isCovered(tomorrow), matcher: store.matcher)
        let isDutyToday = raw.map { WorkloadCounter.isDuty(store.matcher.displayName($0)) } ?? false
        let isWorking = raw.map { !DayRules.posts($0, matcher: store.matcher).isEmpty } ?? false
        let progress = shiftProgress(activeDuty: activeDuty, isWorking: isWorking)
        let noteRaw = isOvernightCarry ? (activeDuty.flatMap { store.shift(on: $0.day) } ?? raw) : raw
        let notes = store.notes(for: noteRaw)
        let tomorrowNotes = store.notes(for: tomorrowRaw)

        VStack(alignment: .leading, spacing: DS.Space.m) {
            // 上半部分点击打开今天详情（与下面的 GroupNoteView 展开按钮分离，零嵌套 Button）
            Button(action: onToday) {
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    HStack {
                        HStack(spacing: 4) {
                            Image(systemName: heroDisplay?.symbol ?? "calendar")
                                .foregroundStyle(Color(red: 0.66, green: 0.88, blue: 1.0))
                            Text(isOvernightCarry ? "跨日值班中" : "今天")
                                .foregroundStyle(Color(white: 0.95))
                        }
                            .font(DS.Font.caption.weight(.semibold))
                            .padding(.horizontal, DS.Space.xs)
                            .padding(.vertical, DS.Space.xxs)
                            .background(Color.white.opacity(0.11), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                        Spacer()
                        if store.settings.morningEnabled {
                            Label("每天 \(store.settings.morning.text)", systemImage: "bell")
                                .font(DS.Font.caption)
                                .foregroundStyle(Color(red: 0.80, green: 0.87, blue: 0.96))
                        }
                    }
                    VStack(alignment: .leading, spacing: DS.Space.xxs) {
                        Text(heroDisplay?.name ?? "暂无数据")
                            .font(DS.Font.hero)
                            .foregroundStyle(Color(red: 0.95, green: 0.97, blue: 1.0))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                        if isOvernightCarry {
                            let afterText = display.map { " · 交班后：\($0.name)" } ?? ""
                            Text("昨班值守至今日 \(store.settings.dutyStart.text)\(afterText)")
                                .font(DS.Font.callout)
                                .foregroundStyle(Color(red: 0.82, green: 0.89, blue: 0.97))
                        } else if isDutyToday {
                            Text("值班到明天 \(store.settings.dutyStart.text)")
                                .font(DS.Font.callout)
                                .foregroundStyle(Color(red: 0.82, green: 0.89, blue: 0.97))
                        }
                    }
                    if let progress {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(activeDuty != nil ? "值班进度" : "当班进度")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.76, green: 0.84, blue: 0.94))
                                Spacer()
                                Text(progress.label)
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(Color(red: 0.66, green: 0.88, blue: 1.0))
                            }
                            GeometryReader { geo in
                                Capsule()
                                    .fill(Color.white.opacity(0.18))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(
                                                LinearGradient(
                                                    colors: [Color(red: 0.48, green: 0.78, blue: 1.0), Color(red: 0.88, green: 0.95, blue: 1.0)],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .frame(width: geo.size.width * CGFloat(progress.fraction))
                                    }
                            }
                            .frame(height: 5)
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.shift.current")

            // 这个组要干什么（柔和磨砂衬底 + 冰蓝标题 + 暖琥珀注意事项，层次分明且克制）
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.s) {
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
                }
                .padding(DS.Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            }

            Button(action: onTomorrow) {
                VStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack(spacing: DS.Space.xs) {
                        Text("明天")
                            .font(DS.Font.caption.weight(.semibold))
                            .foregroundStyle(Color(red: 0.74, green: 0.82, blue: 0.92))
                        if let nextDisplay {
                            Image(systemName: nextDisplay.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(nextDisplay.color.blended(with: .white, 0.35))
                            Text(nextDisplay.name)
                                .font(DS.Font.callout.weight(.semibold))
                                .foregroundStyle(Color(red: 0.94, green: 0.96, blue: 1.0))
                        } else {
                            Text("—").font(DS.Font.callout)
                        }
                        Spacer()
                        if store.settings.eveningEnabled {
                            Text("今晚 \(store.settings.evening.text) 提醒")
                                .font(DS.Font.caption)
                                .foregroundStyle(Color(red: 0.95, green: 0.84, blue: 0.62))
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(red: 0.74, green: 0.82, blue: 0.92))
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
                .padding(.top, DS.Space.s)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.16)).frame(height: 0.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.shift.tomorrow")
        }
        .foregroundStyle(Color(red: 0.93, green: 0.95, blue: 0.98))
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.xxl, style: .continuous)
            shape.fill(Theme.heroGradient(color, darkMode: colorScheme == .dark))
                .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                                                            startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: heroDisplay?.symbol ?? "calendar")
                        .font(.system(size: 108, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.06))
                        .offset(x: 18, y: 26)
                }
                .clipShape(shape)
        }
        .shadow(color: color.opacity(colorScheme == .dark ? 0.14 : 0.20), radius: 10, x: 0, y: 4)
        .contentShape(Rectangle())
    }
}

/// 接下来 7 天，一格一天，横着滑。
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
                    let tileFill = tint.map { DS.Palette.cardSurface.blended(with: $0, scheme == .dark ? 0.07 : 0.04) }
                        ?? DS.Palette.cardSurface
                    let isTomorrow = i == 1
                    Button { onTap(day) } label: {
                        VStack(spacing: DS.Space.xs) {
                            Text(isTomorrow ? "明天" : day.weekdayText)
                                .font(DS.Font.overline)
                                .foregroundStyle(holiday ? DS.Palette.danger : DS.Palette.textSecondary)
                            Text("\(day.day)")
                                .font(DS.Font.title)
                                .foregroundStyle(DS.Palette.textPrimary)
                            Image(systemName: display?.symbol ?? "minus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(display?.color ?? DS.Palette.iconSecondary)
                                .frame(height: 16)
                            Text(display?.name ?? "—")
                                .font(DS.Font.caption)
                                .foregroundStyle(display == nil ? DS.Palette.textMuted : DS.Palette.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .padding(.vertical, DS.Space.s)
                        .frame(minWidth: dayWidth, maxWidth: dayWidth, minHeight: 112)
                        .background(tileFill, in: RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous))
                        .overlay(alignment: .top) {
                            if let tint {
                                Capsule()
                                    .fill(tint.opacity(0.75))
                                    .frame(width: 22, height: 2.5)
                                    .padding(.top, 7)
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.l, style: .continuous)
                                .strokeBorder(isTomorrow ? (tint ?? DS.Palette.accent).opacity(0.45) : DS.Palette.hairline,
                                              lineWidth: isTomorrow ? 1.2 : 1)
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

/// 4-KPI 通栏驾驶舱条：本月工作量 / 本月遥测 / 待休余额 / 下次遥测（克制单色数字，仅异常/焦点用语义色）
private struct MonthKPIStrip: View {
    @EnvironmentObject private var store: AppStore
    let today: DayKey

    var body: some View {
        let report = store.workload(year: today.year, month: today.month)
        let me = report.people.first { store.isMe($0.name) }
        let rest = store.myRosterName.flatMap { store.settings.restBalance[$0] }
        let turn = store.myDutyTurn(computeIfNeeded: false)
        let nextDutyShort: String = {
            guard let turn else { return "—" }
            if let d = turn.day { return d == today ? "今天" : "\(d.month)/\(d.day)" }
            return turn.ahead == 0 ? "下一班" : "前\(turn.ahead)人"
        }()

        HStack(spacing: DS.Space.xs) {
            NavigationLink { WorkloadView() } label: {
                kpiCell(value: "\(me?.workDays ?? 0)", unit: "天", label: "本月工作量", color: DS.Palette.accent)
            }
            .buttonStyle(PressableStyle())

            NavigationLink { WorkloadView() } label: {
                kpiCell(value: "\(me?.dutyDays ?? 0)", unit: "次", label: "本月遥测", color: DS.Palette.vivid[1])
            }
            .buttonStyle(PressableStyle())

            NavigationLink { RestTrendView() } label: {
                kpiCell(value: rest.map(String.init) ?? "—", unit: rest == nil ? "" : "天",
                        label: "待休余额", color: (rest ?? 0) < 0 ? DS.Palette.danger : DS.Palette.vivid[4])
            }
            .buttonStyle(PressableStyle())

            NavigationLink { DutyForecastView() } label: {
                kpiCell(value: nextDutyShort, unit: "", label: "下次遥测", color: DS.Palette.vivid[5])
            }
            .buttonStyle(PressableStyle())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.kpiStrip")
    }

    private func kpiCell(value: String, unit: String, label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .lastTextBaseline, spacing: 1) {
                Text(value)
                    .font(.system(size: 21, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !unit.isEmpty {
                    Text(unit).font(.caption2).foregroundStyle(DS.Palette.textSecondary)
                }
            }
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(DS.Palette.textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: DS.Space.s)
    }
}

/// 按可用宽度与字号排列常用功能。
private struct QuickActionDock: View {
    let today: DayKey
    @ScaledMetric(relativeTo: .caption2) private var itemWidth: CGFloat = 54

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: itemWidth), spacing: DS.Space.xs)], spacing: DS.Space.s) {
            dockLink("找人换班", "arrow.triangle.2.circlepath", DS.Palette.accent) { NextWorkSwapView(today: today) }
            dockLink("周工作台", "checklist.checked", DS.Palette.vivid[2]) { DepartmentPlannerView() }
                .accessibilityIdentifier("weekly.report.shortcut")
            dockLink("请假拼假", "calendar.badge.minus", DS.Palette.vivid[6]) { LeavePlannerView() }
            dockLink("换班账本", "book.closed", DS.Palette.vivid[4]) { SwapLedgerView() }
            dockLink("全部功能", "square.grid.2x2", DS.Palette.iconSecondary) { AllFeaturesView() }
        }
        .card(padding: DS.Space.s)
    }

    private func dockLink<D: View>(_ title: String, _ icon: String, _ color: Color,
                                   @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) { dockLabel(title, icon, color) }
            .buttonStyle(PressableStyle())
            .simultaneousGesture(TapGesture().onEnded { Haptics.tap() })
    }

    private func dockLabel(_ title: String, _ icon: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            IconBadge(icon: icon, color: color, size: 36)
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(DS.Palette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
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
                .controlSize(.mini)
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
                            Text(name).foregroundStyle(DS.Palette.textPrimary)
                            Spacer()
                            post("今天", store.roster[name]?[today], day: today)
                            post("明天", store.roster[name]?[today.adding(days: 1)], day: today.adding(days: 1))
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(DS.Palette.textMuted)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("还没有排班数据", systemImage: "tray")
                .font(.headline)
            Text("连上值班网站自动同步，或者在「设置 › 管理员工具 › 导入排班表」粘贴；也可以在「日历」里逐天点选。")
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

    var body: some View {
        let turn = store.myDutyTurn(computeIfNeeded: false)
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

/// 管理者（领导）首页：自己没有排班，看全员今天、明天的分工，以及各种全员统计的入口
struct ManagerHomeView: View {
    var onReturnHome: (() -> Void)? = nil
    var onOpenSite: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @State private var searching = false
    @State private var currentDay: DayKey = .today
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 74
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: tileWidth), spacing: DS.Space.xs)] }

    var body: some View {
        let today = currentDay
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Space.m) {
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        DateHeader(date: context.date)
                    }
                    Label("管理者模式：只能查看，不能修改", systemImage: "eye")
                        .font(DS.Font.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
                guard store.canSync else { return }
                let syncTask = Task { @MainActor in
                    await store.sync(userInitiated: true)
                }
                let ok = await syncTask.value
                guard !Task.isCancelled else { return }
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"), style: ok ? .success : .error)
            }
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
