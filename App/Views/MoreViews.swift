import SwiftUI

// MARK: - 组别任务清单 2.0

/// 当日可执行清单：整合各组工作内容（1 条以上即展示）与本班自建事项，支持进度条、一键全完与随时增删。
struct TaskChecklistCard: View {
    @EnvironmentObject private var store: AppStore
    let day: DayKey
    var alwaysShowAdd: Bool = false
    @State private var addingTask = false
    @State private var newTaskText = ""

    /// 兼容旧键生成（历史数据迁移）
    static func key(_ index: Int, _ item: String) -> String { "\(index).\(item)" }

    var body: some View {
        let entries = store.taskEntries(on: day)
        let hasShift = store.shift(on: day) != nil
        if !entries.isEmpty || alwaysShowAdd || hasShift {
            let total = entries.count
            let done = entries.filter { store.isTaskDone($0, on: day) }.count
            let allDone = total > 0 && done == total
            let grouped = Dictionary(grouping: entries, by: \.group)
            let groupOrder: [String] = {
                var seen = Set<String>()
                return entries.map(\.group).filter { seen.insert($0).inserted }
            }()
            let isDutyDay = store.shift(on: day).map { WorkloadCounter.isDuty(store.matcher.displayName($0)) } ?? false
            let cardHeading = day == .today ? (isDutyDay ? "今日值班待办" : "今天要做") : "\(day.month)/\(day.day) 待办清单"

            VStack(alignment: .leading, spacing: DS.Space.s) {
                CardTitle(title: cardHeading, icon: "checklist", color: allDone ? DS.Palette.success : DS.Palette.accent) {
                    HStack(spacing: 6) {
                        if total > 0 {
                            Chip(text: "\(done)/\(total)", color: allDone ? DS.Palette.success : DS.Palette.accent)
                            if !allDone {
                                Button("全完") {
                                    Haptics.success()
                                    store.markAllTasksDone(on: day)
                                }
                                .font(.caption2.weight(.bold))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .accessibilityLabel("全部标为已完成")
                            }
                        }
                        Button {
                            Haptics.tap()
                            withAnimation(DS.Motion.snappy) { addingTask.toggle() }
                        } label: {
                            Image(systemName: addingTask ? "xmark.circle.fill" : "plus.circle.fill")
                                .font(.body)
                                .foregroundStyle(DS.Palette.accent)
                                .accessibilityLabel(addingTask ? "收起新增待办" : "添加本班待办")
                        }
                        .buttonStyle(.plain)
                    }
                }

                if total > 0 {
                    GeometryReader { geo in
                        Capsule()
                            .fill(DS.Palette.surfaceSunken)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(allDone ? DS.Palette.success : DS.Palette.accent)
                                    .frame(width: geo.size.width * CGFloat(done) / CGFloat(max(1, total)))
                                    .animation(DS.Motion.spring, value: done)
                            }
                    }
                    .frame(height: 5)
                }

                if addingTask {
                    HStack(spacing: 8) {
                        TextField("输入本班临时待办…", text: $newTaskText)
                            .font(.subheadline)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(commitNewTask)
                        Button("添加", action: commitNewTask)
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(newTaskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if entries.isEmpty {
                    Text("今天暂无组别细项，点右上角 ＋ 可随时记一条本班待办（会同步到锁屏小组件）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(groupOrder, id: \.self) { group in
                        if groupOrder.count > 1 {
                            Text(group)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        }
                        ForEach(grouped[group] ?? []) { entry in
                            let checked = store.isTaskDone(entry, on: day)
                            HStack(alignment: .top, spacing: DS.Space.xs) {
                                Button {
                                    Haptics.tap()
                                    store.toggleTask(entry, on: day)
                                } label: {
                                    HStack(alignment: .top, spacing: DS.Space.xs) {
                                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(checked ? DS.Palette.success : DS.Palette.iconSecondary)
                                        Text(entry.text)
                                            .font(.subheadline)
                                            .strikethrough(checked)
                                            .foregroundStyle(checked ? Color.secondary : Color.primary)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 3)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityValue(checked ? "已完成" : "未完成")
                                .accessibilityIdentifier("duty.checklist.task")

                                if entry.isPersonal {
                                    Button {
                                        Haptics.tap()
                                        store.removePersonalTask(entry.text, on: day)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .padding(4)
                                            .accessibilityLabel("删除待办：\(entry.text)")
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if day == .today, !allDone, store.settings.taskDeadlineReminder, store.role != .manager {
                        Label("未全部勾选将在每日 \(store.settings.taskDeadlineReminderTime.text) 自动提醒点击完成任务", systemImage: "bell.badge")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                }
            }
            .card(tint: allDone ? DS.Palette.success : nil)
        }
    }

    private func commitNewTask() {
        let clean = newTaskText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        Haptics.success()
        store.addPersonalTask(clean, on: day)
        newTaskText = ""
        addingTask = false
    }
}

// MARK: - 本周全员排班矩阵（左列姓名吸顶固定 + 岗位筛选 + 点击跳转 + 按需懒渲染分享）

struct WeekRosterView: View {
    @EnvironmentObject private var store: AppStore
    @State private var weekOffset = 0
    @State private var postFilter: DayRosterView.PostFilter = .all
    @State private var selectedMember: String?
    @State private var editingDay: DayKey?
    @State private var viewingRosterDay: DayKey?
    @State private var shareImageURL: URL?
    @State private var showingShareSheet = false

    private var days: [DayKey] { Period.week(of: .today, offset: weekOffset) }

    private var weekCaption: String {
        switch weekOffset {
        case 0: return "本周"
        case 1: return "下周"
        case -1: return "上周"
        default: return weekOffset > 0 ? "\(weekOffset) 周后" : "\(-weekOffset) 周前"
        }
    }

    var body: some View {
        let days = self.days
        let names = filteredNames(days: days)

        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                PeriodPager(
                    caption: weekCaption,
                    title: "\(days[0].month)/\(days[0].day) – \(days[6].month)/\(days[6].day)",
                    back: { withAnimation(DS.Motion.spring) { weekOffset -= 1 } },
                    forward: { withAnimation(DS.Motion.spring) { weekOffset += 1 } }
                )
                .padding(.horizontal, DS.Space.m)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(DayRosterView.PostFilter.allCases) { item in
                            let active = postFilter == item
                            Button {
                                Haptics.select()
                                withAnimation(DS.Motion.snappy) { postFilter = item }
                            } label: {
                                Text(item.rawValue)
                                    .font(.caption.weight(active ? .bold : .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(active ? DS.Palette.accent : DS.Palette.cardSurface, in: Capsule())
                                    .foregroundStyle(active ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                        if weekOffset != 0 {
                            Button("回到本周") {
                                Haptics.tap()
                                withAnimation(DS.Motion.spring) { weekOffset = 0 }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(DS.Palette.accentSoft, in: Capsule())
                            .foregroundStyle(DS.Palette.accent)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, DS.Space.m)
                }

                if names.isEmpty {
                    AppEmptyStateCard(
                        icon: "tablecells",
                        title: "本周暂无匹配排班",
                        message: "切换周次或选择「全部」岗位查看全员矩阵。"
                    )
                    .padding(.horizontal, DS.Space.m)
                } else {
                    StickyWeekMatrix(
                        days: days,
                        names: names,
                        onTapMember: { selectedMember = $0 },
                        onTapCell: { member, day in
                            if let member, store.isMe(member) {
                                editingDay = day
                            } else {
                                viewingRosterDay = day
                            }
                        }
                    )
                    .card(padding: DS.Space.s)
                    .padding(.horizontal, DS.Space.m)
                    .padding(.bottom, DS.Space.l)
                }
            }
            .padding(.top, DS.Space.xs)
        }
        .appBackground()
        .navigationTitle("本周全员")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(get: { selectedMember != nil }, set: { if !$0 { selectedMember = nil } })) {
            if let name = selectedMember { MemberScheduleView(name: name) }
        }
        .navigationDestination(isPresented: Binding(get: { viewingRosterDay != nil }, set: { if !$0 { viewingRosterDay = nil } })) {
            if let day = viewingRosterDay { DayRosterView(day: day) }
        }
        .sheet(item: $editingDay) { DayEditor(day: $0) }
        .sheet(isPresented: $showingShareSheet) {
            if let url = shareImageURL {
                ActivityShareView(items: [url])
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Haptics.tap()
                    exportLazyShareImage(days: days, names: names)
                } label: {
                    Label("分享图片", systemImage: "square.and.arrow.up")
                }
                .disabled(names.isEmpty)
            }
        }
    }

    private func filteredNames(days: [DayKey]) -> [String] {
        let range = days[0]...days[6]
        let activePeople = store.roster.filter { $0.value.keys.contains(where: range.contains) }
        let zh = Locale(identifier: "zh_CN")
        let rotating = Set(activePeople.keys.filter { name in
            activePeople[name]?.values.contains { raw in
                raw.split(separator: "+").contains { p in
                    let post = store.matcher.displayName(String(p))
                    return GroupNotes.isGroup(post) || WorkloadCounter.isDuty(post) || post.contains("调度")
                }
            } ?? false
        })
        let filtered = activePeople.keys.filter { name in
            guard postFilter != .all else { return true }
            return days.contains { d in
                guard let raw = activePeople[name]?[d] else { return false }
                let post = store.matcher.displayName(raw)
                switch postFilter {
                case .all: return true
                case .telemetry: return post.contains("遥测")
                case .dispatch: return post.contains("调度")
                case .groups: return post.contains("组")
                case .off: return post.contains("休") || post.contains("假") || post.contains("差")
                }
            }
        }
        return filtered.sorted { a, b in
            if store.isMe(a) != store.isMe(b) { return store.isMe(a) }
            let ra = rotating.contains(a), rb = rotating.contains(b)
            if ra != rb { return ra }
            return a.compare(b, locale: zh) == .orderedAscending
        }
    }

    /// 懒渲染导出图片：仅在用户点击「分享图片」时才触发 ImageRenderer，平时滑周零 CPU 开销
    @MainActor
    private func exportLazyShareImage(days: [DayKey], names: [String]) {
        let snapshot = WeekTableSnapshot(days: days, names: names)
            .padding(14)
            .background(Color.white)
            .environmentObject(store)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: snapshot)
        renderer.scale = 2
        if let ui = renderer.uiImage, let data = ui.pngData() {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("全员排班-\(days[0].description).png")
            try? data.write(to: url, options: .atomic)
            shareImageURL = url
            showingShareSheet = true
        } else {
            ToastCenter.shared.show("导出图片失败", style: .error)
        }
    }
}

/// 左列固定人名 + 右侧 7 天横向平滑滚动矩阵（点人名看个人排班，点自己那行看个人详情，点同事或表头日期看当天全员分工）
private struct StickyWeekMatrix: View {
    @EnvironmentObject private var store: AppStore
    let days: [DayKey]
    let names: [String]
    let onTapMember: (String) -> Void
    let onTapCell: (String?, DayKey) -> Void

    private let rowHeight: CGFloat = 36
    private let headerHeight: CGFloat = 36
    private let nameColWidth: CGFloat = 70
    private let cellWidth: CGFloat = 62

    var body: some View {
        let today = DayKey.today
        HStack(alignment: .top, spacing: 0) {
            // 左侧固定姓名列
            LazyVStack(alignment: .leading, spacing: DS.Space.xxs) {
                Text("人员")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: nameColWidth, height: headerHeight, alignment: .leading)
                ForEach(names, id: \.self) { name in
                    let isMe = store.isMe(name)
                    Button {
                        Haptics.tap()
                        onTapMember(name)
                    } label: {
                        HStack(spacing: 4) {
                            Text(name)
                                .font(DS.Font.caption.weight(isMe ? .bold : .semibold))
                                .foregroundStyle(isMe ? DS.Palette.accent : Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(width: nameColWidth, height: rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.trailing, 4)
            .overlay(alignment: .trailing) {
                Rectangle().fill(DS.Palette.hairline).frame(width: 0.75)
            }

            // 右侧 7 天可横滑列
            ScrollView(.horizontal, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: DS.Space.xxs) {
                    HStack(spacing: DS.Space.xxs) {
                        ForEach(days, id: \.self) { d in
                            Button {
                                Haptics.tap()
                                onTapCell(nil, d)
                            } label: {
                                VStack(spacing: 0) {
                                    Text(d.weekdayText).font(.caption2)
                                    Text("\(d.month)/\(d.day)").font(.caption.bold())
                                }
                                .frame(width: cellWidth, height: headerHeight)
                                .background(d == today ? DS.Palette.accentSoft : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .foregroundStyle(d == today ? DS.Palette.accent : (ChinaHolidays.isHoliday(d) ? DS.Palette.danger : Color.primary))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    ForEach(names, id: \.self) { name in
                        HStack(spacing: DS.Space.xxs) {
                            ForEach(days, id: \.self) { d in
                                let raw = store.roster[name]?[d]
                                let type = raw.flatMap(store.matcher.match)
                                Button {
                                    Haptics.tap()
                                    onTapCell(name, d)
                                } label: {
                                    Text(raw.map(store.matcher.displayName) ?? "")
                                        .font(DS.Font.caption)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.7)
                                        .frame(width: cellWidth, height: rowHeight)
                                        .background((type.map { Color(hex: $0.colorHex) } ?? DS.Palette.surfaceSunken).opacity(type == nil ? 1 : 0.22),
                                                    in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.leading, 6)
            }
        }
    }
}

/// 静态导出快照表（专供点击分享图片时使用）
private struct WeekTableSnapshot: View {
    @EnvironmentObject private var store: AppStore
    let days: [DayKey]
    let names: [String]

    var body: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Text("").frame(width: 64)
                ForEach(days, id: \.self) { d in
                    VStack(spacing: 0) {
                        Text(d.weekdayText).font(.caption2)
                        Text("\(d.month)/\(d.day)").font(.caption.bold())
                    }
                    .frame(width: 58)
                    .foregroundStyle(ChinaHolidays.isHoliday(d) ? Color.red : Color.primary)
                }
            }
            ForEach(names, id: \.self) { name in
                GridRow {
                    Text(name).font(DS.Font.caption.weight(.semibold)).lineLimit(1).frame(width: 64, alignment: .leading)
                        .foregroundStyle(store.isMe(name) ? Color.accentColor : Color.primary)
                    ForEach(days, id: \.self) { d in
                        let raw = store.roster[name]?[d]
                        let type = raw.flatMap(store.matcher.match)
                        Text(raw.map(store.matcher.displayName) ?? "")
                            .font(DS.Font.caption)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .frame(width: 58, height: 32)
                            .background((type.map { Color(hex: $0.colorHex) } ?? Color.gray.opacity(0.1)).opacity(type == nil ? 1 : 0.22),
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }
}

private struct ActivityShareView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 自动同步设置向导

struct AutomationGuideView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL

    var body: some View {
        let dayAgo = Date().addingTimeInterval(-86_400)
        let runs = store.records.syncLog.filter { $0.date > dayAgo && $0.source.hasPrefix("快捷指令") }
        List {
            Section("最近 24 小时") {
                LabeledContent("快捷指令同步", value: "\(runs.count) 次")
                if let last = runs.first {
                    LabeledContent(last.ok ? "最近一次成功" : "最近一次失败",
                                   value: last.date.formatted(date: .omitted, time: .shortened))
                }
            }
            Section("第一步：每天定时同步排班") {
                step(1, "打开「快捷指令」App，点底部「自动化」")
                step(2, "点右上角「+」，选「特定时间」")
                step(3, "时间设 9:00，重复选「每天」，选「立即运行」（不要勾「运行前询问」）")
                step(4, "点「新建空白自动化」，搜索「值班提醒」，选「同步排班」，点「完成」")
                step(5, "同样再建 12:00、15:00、18:00 三个（也可以更多）")
            }
            Section("第二步：微信准点提醒（用微信推送才需要）") {
                step(1, "同样新建 7:30 的自动化，动作选「发送值班提醒到微信」，哪天选「今天」")
                step(2, "再建 20:30 的，哪天选「明天」")
                step(3, "周日 20:00 的选「下周」，就能收到下周预告")
            }
            Section {
                step(1, "新建 8:40 的自动化，动作先选「是不是遥测后补觉时间」")
                step(2, "再加「如果」：如果「是不是遥测后补觉时间」为「是」")
                step(3, "在「如果」里面加「设定专注模式」：打开「勿扰模式」（或「睡眠」），直到「关闭时」改成到 \(store.settings.restFocusUntil.text)")
                DatePicker("补觉到", selection: Binding(
                    get: { store.settings.restFocusUntil.date },
                    set: { store.settings.restFocusUntil = ClockTime(date: $0) }), displayedComponents: .hourAndMinute)
            } header: {
                Text("第三步（可选）：遥测下班后自动勿扰")
            } footer: {
                Text("昨天值了遥测，今天 8:40 自动打开勿扰补觉；平时这个自动化什么也不做。")
            }
            Section {
                Button {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                } label: {
                    Label("打开快捷指令", systemImage: "arrow.up.forward.app")
                }
            } footer: {
                Text("也可以直接对 Siri 说：「值班提醒明天什么班」「值班提醒今天谁值遥测」「值班提醒我下次遥测」。")
            }
        }
        .appList()
        .navigationTitle("自动同步设置")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n).").font(DS.Font.body).monospacedDigit().foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 节假日值班统计

struct HolidayDutyView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let today = DayKey.today
        let days = store.publishedDays.filter { $0 <= today }
        let stats = HolidayDutyStats.count(roster: store.roster, days: days, matcher: store.matcher)
        let range = days.filter(ChinaHolidays.isHoliday)
        List {
            Section {
                if stats.isEmpty {
                    AppEmptyStateCard(icon: "calendar", title: "暂无节假日排班",
                                      message: range.isEmpty ? "已同步的排班未包含法定节假日。" : "这些节假日内没有已记录的值班或出勤。")
                }
                ForEach(stats, id: \.name) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Avatar(name: s.name, size: 28)
                            Text(s.name).font(DS.Font.headline)
                                .foregroundStyle(store.isMe(s.name) ? Color.accentColor : Color.primary)
                            Spacer()
                            Text("遥测 \(s.dutyDays) 次 · 上班 \(s.workDays) 天")
                        }
                        if !s.dutyDates.isEmpty {
                            Text("遥测：" + s.dutyDates.map(\.dateText).joined(separator: "、"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("duty.holiday.row")
                }
            } footer: {
                if let first = range.min(), let last = range.max() {
                    Text("\(first.dateText) 至 \(last.dateText)，共 \(range.count) 天法定假日。按节假日遥测次数排序。")
                }
            }
        }
        .appList()
        .navigationTitle("节假日值班")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 请假规划 & 智能节假日拼假建议

struct LeavePlannerView: View {
    @EnvironmentObject private var store: AppStore
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(2 * 86_400)

    var body: some View {
        let from = DayKey(date: start, calendar: .app)
        let to = DayKey(date: max(start, end), calendar: .app)
        let plan = LeavePlanner.plan(from: from, to: to, mine: store.mySchedule, published: store.publishedDays,
                                     matcher: store.matcher, calendar: .app)
        let bridges = LeavePlanner.bridgeSuggestions(from: .today, horizonDays: 180, mine: store.mySchedule,
                                                     published: store.publishedDays, matcher: store.matcher,
                                                     maxNeedDays: 4, calendar: .app)
        let rest = store.myRosterName.flatMap { store.settings.restBalance[$0] }

        List {
            if !bridges.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(bridges.prefix(6), id: \.self) { b in
                                Button {
                                    Haptics.select()
                                    withAnimation(DS.Motion.snappy) {
                                        start = b.start.date(calendar: .app, hour: 12)
                                        end = b.end.date(calendar: .app, hour: 12)
                                    }
                                    ToastCenter.shared.show("已套用「\(b.title)」", style: .info)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(b.title)
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(DS.Palette.accent)
                                            Spacer(minLength: 4)
                                            Text(String(format: "%.1f×", b.ratio))
                                                .font(.caption2.weight(.heavy).monospacedDigit())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(DS.Palette.success.opacity(0.18), in: Capsule())
                                                .foregroundStyle(DS.Palette.success)
                                        }
                                        Text("请 \(b.needDays.count) 天 · 连休 \(b.totalDays) 天")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.primary)
                                        Text("\(b.start.month)/\(b.start.day) – \(b.end.month)/\(b.end.day)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                        if !b.dutyDays.isEmpty {
                                            Text("含 \(b.dutyDays.count) 天遥测需换班")
                                                .font(.caption2)
                                                .foregroundStyle(DS.Palette.warning)
                                        }
                                    }
                                    .padding(10)
                                    .frame(width: 170, alignment: .leading)
                                    .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                } header: {
                    Text("智能拼假攻略（未来半年高性价比连休）")
                } footer: {
                    Text("结合法定节假日与你的排班自动计算，点任意卡片即可一键套用到下方日期。")
                }
            }

            Section {
                DatePicker("从", selection: $start, displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
                DatePicker("到", selection: $end, in: start..., displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
            .onChange(of: start) { newStart in
                if end < newStart { end = newStart }
            }

            Section {
                LabeledContent("要请几天", value: "\(plan.needDays.count) 天")
                LabeledContent("本来就不用上班", value: "\(plan.freeDays.count) 天")
                if let rest {
                    LabeledContent("现在待休", value: "\(rest) 天")
                    if plan.needDays.count > rest {
                        Label("待休不够，还差 \(plan.needDays.count - rest) 天", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    } else if plan.needDays.count > 0 {
                        Label("待休充足，请完还剩 \(rest - plan.needDays.count) 天", systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(DS.Palette.success)
                    }
                }
            } footer: {
                Text("排了岗位的日子要请；周末、法定假日、本来就休息的、网站排了班但没给你排的日子不用请。网站还没排到的工作日先按要请算。")
            }

            if !plan.dutyDays.isEmpty {
                Section("这几天有遥测，建议先找人换班") {
                    ForEach(plan.dutyDays, id: \.self) { d in
                        NavigationLink { SwapHelperView(day: d) } label: {
                            LabeledContent("\(d.dateText) \(d.weekdayText)", value: "找人换班")
                        }
                    }
                }
            }

            Section("每日明细") {
                ForEach(dayList(from: from, to: to), id: \.self) { d in
                    let raw = store.shift(on: d)
                    let status = plan.unknownDays.contains(d) ? "网站还没排" : (plan.needDays.contains(d) ? "要请假" : "不用上班")
                    LabeledContent("\(d.dateText) \(d.weekdayText) \(raw.map(store.matcher.displayName) ?? "")", value: status)
                        .foregroundStyle(plan.needDays.contains(d) ? Color.primary : Color.secondary)
                }
            }
        }
        .appList()
        .navigationTitle("请假规划")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: summary(plan: plan, from: from, to: to, rest: rest)) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private func summary(plan: LeavePlan, from: DayKey, to: DayKey, rest: Int?) -> String {
        func list(_ days: [DayKey]) -> String { days.map { "\($0.month)/\($0.day)" }.joined(separator: "、") }
        var lines = ["想请假：\(from.dateText)（\(from.weekdayText)）至 \(to.dateText)（\(to.weekdayText)）"]
        lines.append("实际要请 \(plan.needDays.count) 天" + (plan.needDays.isEmpty ? "" : "（\(list(plan.needDays))）")
                     + (plan.freeDays.isEmpty ? "" : "，其余 \(plan.freeDays.count) 天本来不用上班"))
        if let rest { lines.append("目前待休 \(rest) 天" + (plan.needDays.count > rest ? "，不够 \(plan.needDays.count - rest) 天" : "，够用")) }
        if !plan.dutyDays.isEmpty { lines.append("其中 \(list(plan.dutyDays)) 有遥测，我会先找人换好") }
        if !plan.unknownDays.isEmpty { lines.append("\(list(plan.unknownDays)) 网站还没排班") }
        return lines.joined(separator: "\n")
    }

    private func dayList(from: DayKey, to: DayKey) -> [DayKey] {
        var result: [DayKey] = []
        var d = from
        while d <= to, result.count < 120 { result.append(d); d = d.adding(days: 1) }
        return result
    }
}
