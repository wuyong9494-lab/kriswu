import SwiftUI

// MARK: - 组别任务清单 2.0

/// 当日可执行清单：整合各组工作内容（1 条以上即展示）与本班自建事项，支持进度条、一键全完与随时增删。
struct TaskChecklistCard: View {
    @EnvironmentObject private var store: AppStore
    let day: DayKey
    var alwaysShowAdd: Bool = false
    @State private var addingTask = false
    @FocusState private var newTaskFocused: Bool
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
                                .frame(width: 44, height: 44)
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
                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        TextField("本班临时待办", text: $newTaskText)
                            .focused($newTaskFocused)
                            .onAppear { newTaskFocused = true }
                            .submitLabel(.done)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("duty.checklist.newTask")
                            .font(.subheadline)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(commitNewTask)
                        Button("添加", action: commitNewTask)
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .accessibilityIdentifier("duty.checklist.add")
                            .disabled(newTaskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if entries.isEmpty {
                    Text("未读取到组别清单，可添加本班待办。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(groupOrder, id: \.self) { group in
                        if !group.isEmpty {
                            Text(group == AppStore.personalTaskGroup ? "本班自建" : "\(group) · 组别说明")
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
                        let timeText = store.settings.taskDeadlineReminderTime.text
                        let todayFire = day.date(calendar: .app,
                                                 hour: store.settings.taskDeadlineReminderTime.hour,
                                                 minute: store.settings.taskDeadlineReminderTime.minute)
                        if store.isTaskDeadlineNotificationDenied {
                            Label("通知权限已关闭，今日 \(timeText) 提醒不会弹出", systemImage: "bell.slash")
                                .font(.caption2)
                                .foregroundStyle(DS.Palette.warning)
                                .padding(.top, 2)
                        } else if let err = store.taskDeadlineLastError {
                            Label("今日提醒登记异常：\(err)", systemImage: "exclamationmark.triangle")
                                .font(.caption2)
                                .foregroundStyle(DS.Palette.warning)
                                .padding(.top, 2)
                        } else if todayFire <= Date() {
                            Label("已过今日 \(timeText) 提醒时间，请记得勾选完成", systemImage: "bell")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        } else if store.taskDeadlineTodayTriggerDate != nil {
                            Label("已登记今日 \(timeText) 自动提醒点击完成任务", systemImage: "bell.badge")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        } else {
                            Label("未全部勾选将在今日 \(timeText) 自动提醒点击完成任务", systemImage: "bell.badge")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 2)
                        }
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

// MARK: - 本周全员排班矩阵（左列美化姓名卡 + 一屏全周/宽格切换 + 岗位筛选 + 点击跳转 + 按需懒渲染分享）

struct WeekRosterView: View {
    @EnvironmentObject private var store: AppStore
    @State private var anchorDay: DayKey
    @State private var postFilter: DayRosterView.PostFilter = .all
    @AppStorage("weekRoster.fitAllDays") private var fitAllDays = true
    @State private var selectedMember: String?
    @State private var editingDay: DayKey?
    @State private var viewingRosterDay: DayKey?
    @State private var shareImageURL: URL?
    @State private var showingShareSheet = false

    private let matrixOuterPadding: CGFloat = 10
    private let matrixCardPadding: CGFloat = 8

    init(containing day: DayKey = .today) {
        _anchorDay = State(initialValue: day)
    }

    private var days: [DayKey] { Period.week(of: anchorDay, offset: 0) }
    private var weekOffset: Int {
        let monday = Period.week(of: .today, offset: 0)[0].date(calendar: .app, hour: 12)
        let anchor = days[0].date(calendar: .app, hour: 12)
        return (Calendar.app.dateComponents([.day], from: monday, to: anchor).day ?? 0) / 7
    }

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

        GeometryReader { proxy in
            let matrixInnerWidth = max(280, proxy.size.width - (matrixOuterPadding + matrixCardPadding) * 2)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    PeriodPager(
                        caption: weekCaption,
                        title: "\(days[0].month)/\(days[0].day) – \(days[6].month)/\(days[6].day)",
                        back: { withAnimation(DS.Motion.spring) { anchorDay = anchorDay.adding(days: -7) } },
                        forward: { withAnimation(DS.Motion.spring) { anchorDay = anchorDay.adding(days: 7) } }
                    )
                    .padding(.horizontal, DS.Space.m)

                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(DayRosterView.PostFilter.allCases) { item in
                                    let active = postFilter == item
                                    Button {
                                        Haptics.select()
                                        withAnimation(DS.Motion.snappy) { postFilter = item }
                                    } label: {
                                        Text(item.rawValue)
                                            .font(.caption.weight(active ? .bold : .medium))
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 6)
                                            .background(active ? DS.Palette.accentFill : DS.Palette.cardSurface, in: Capsule())
                                            .overlay(
                                                Capsule().strokeBorder(
                                                    active ? Color.clear : DS.Palette.hairline,
                                                    lineWidth: 0.75
                                                )
                                            )
                                            .foregroundStyle(active ? Color.white : Color.primary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(active ? .isSelected : [])
                                }
                                if weekOffset != 0 {
                                    Button("回到本周") {
                                        Haptics.tap()
                                        withAnimation(DS.Motion.spring) { anchorDay = .today }
                                    }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(DS.Palette.accentSoft, in: Capsule())
                                    .foregroundStyle(DS.Palette.accent)
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.leading, DS.Space.m)
                            .padding(.trailing, 4)
                        }

                        layoutModeToggle
                            .padding(.trailing, DS.Space.m)
                    }

                    if postFilter != .all {
                        HStack {
                            Text("\(postFilter.rawValue) · \(names.count) 人")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("显示全部岗位") { postFilter = .all }
                                .frame(minHeight: 44)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, DS.Space.m)
                    }
                    if names.isEmpty {
                        AppEmptyStateCard(
                            icon: "tablecells",
                            title: postFilter == .all ? "所选周暂无排班" : "所选周没有匹配的岗位",
                            message: postFilter == .all ? "请切换周次或同步全员排班。" : "可选择其他岗位或切换周次。"
                        )
                        .padding(.horizontal, DS.Space.m)
                    } else {
                        StickyWeekMatrix(
                            days: days,
                            names: names,
                            availableWidth: matrixInnerWidth,
                            fitAllDays: fitAllDays,
                            onTapMember: { selectedMember = $0 },
                            onTapCell: { member, day in
                                if let member, store.isMe(member) {
                                    editingDay = day
                                } else {
                                    viewingRosterDay = day
                                }
                            }
                        )
                        .card(padding: matrixCardPadding)
                        .padding(.horizontal, matrixOuterPadding)
                        .padding(.bottom, DS.Space.l)
                    }
                }
                .padding(.top, DS.Space.xs)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .appBackground()
        .navigationTitle("本周全员")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(get: { selectedMember != nil }, set: { if !$0 { selectedMember = nil } })) {
            if let name = selectedMember { MemberScheduleView(name: name, anchor: anchorDay) }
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

    private var layoutModeToggle: some View {
        HStack(spacing: 2) {
            layoutModeButton(title: "全周", isSelected: fitAllDays) {
                guard !fitAllDays else { return }
                Haptics.select()
                withAnimation(DS.Motion.snappy) { fitAllDays = true }
            }
            layoutModeButton(title: "宽格", isSelected: !fitAllDays) {
                guard fitAllDays else { return }
                Haptics.select()
                withAnimation(DS.Motion.snappy) { fitAllDays = false }
            }
        }
        .padding(2)
        .background(DS.Palette.cardSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(DS.Palette.hairline, lineWidth: 0.75))
    }

    private func layoutModeButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .bold : .medium, design: .rounded))
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(isSelected ? DS.Palette.accentFill : Color.clear, in: Capsule())
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title == "全周" ? "一屏显示全周" : "宽格横向滑动")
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
        // Compare assignments within each day. A day off between two shifts is normal.
        var selectedNames = Set<String>()
        if postFilter != .all {
            for day in days {
                let rows = store.dayRoster(day)
                if postFilter == .conflicts {
                    selectedNames.formUnion(DutyAgenda.conflicts(rows: rows, matcher: store.matcher))
                    continue
                }
                for row in rows {
                    let matches = postFilter == .mine
                        ? row.names.contains(where: { store.isMe($0) })
                        : postFilter.includes(post: row.post, matcher: store.matcher)
                    if matches { selectedNames.formUnion(row.names) }
                }
            }
        }
        let filtered = activePeople.keys.filter { postFilter == .all || selectedNames.contains($0) }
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

/// 左列固定美化姓名卡 + 右侧 7 天自适应全屏 / 宽格横向滚动矩阵
/// （点人名看个人排班，点自己那行看个人详情，点同事或表头日期看当天全员分工）
private struct StickyWeekMatrix: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    let days: [DayKey]
    let names: [String]
    let availableWidth: CGFloat
    let fitAllDays: Bool
    let onTapMember: (String) -> Void
    let onTapCell: (String?, DayKey) -> Void

    private let rowHeight: CGFloat = 38
    private let headerHeight: CGFloat = 38
    private let rowSpacing: CGFloat = 4
    private let dividerSidePadding: CGFloat = 4
    private let minCompactCellWidth: CGFloat = 33
    private let wideCellWidth: CGFloat = 64

    private struct LayoutMetrics {
        let nameColWidth: CGFloat
        let avatarSize: CGFloat
        let colSpacing: CGFloat
        let cellWidth: CGFloat
        let needsHorizontalScroll: Bool
        let isCompact: Bool
    }

    private var metrics: LayoutMetrics {
        let nameColWidth: CGFloat
        let avatarSize: CGFloat
        if availableWidth >= 520 {
            nameColWidth = 104
            avatarSize = 22
        } else if availableWidth >= 384 {
            nameColWidth = 82
            avatarSize = 20
        } else if availableWidth >= 350 {
            nameColWidth = 76
            avatarSize = 19
        } else {
            nameColWidth = 74
            avatarSize = 18
        }

        let dayCount = max(days.count, 1)
        let daysAreaWidth = max(120, availableWidth - nameColWidth - dividerSidePadding * 2)

        if fitAllDays {
            let colSpacing: CGFloat = availableWidth >= 520 ? 4 : (availableWidth >= 384 ? 3 : 2.5)
            let totalGaps = colSpacing * CGFloat(max(dayCount - 1, 0))
            let rawFitWidth = (daysAreaWidth - totalGaps) / CGFloat(dayCount)
            let flooredFitWidth = floor(rawFitWidth * 2) / 2
            let needsScroll = flooredFitWidth < minCompactCellWidth
            let cellWidth = needsScroll ? minCompactCellWidth : flooredFitWidth
            return LayoutMetrics(
                nameColWidth: nameColWidth,
                avatarSize: avatarSize,
                colSpacing: colSpacing,
                cellWidth: cellWidth,
                needsHorizontalScroll: needsScroll,
                isCompact: cellWidth < 50
            )
        } else {
            let colSpacing: CGFloat = 4
            let totalGaps = colSpacing * CGFloat(max(dayCount - 1, 0))
            let wideTotal = wideCellWidth * CGFloat(dayCount) + totalGaps
            let cellWidth: CGFloat
            let needsScroll: Bool
            if wideTotal <= daysAreaWidth {
                cellWidth = floor(((daysAreaWidth - totalGaps) / CGFloat(dayCount)) * 2) / 2
                needsScroll = false
            } else {
                cellWidth = wideCellWidth
                needsScroll = true
            }
            return LayoutMetrics(
                nameColWidth: nameColWidth,
                avatarSize: avatarSize,
                colSpacing: colSpacing,
                cellWidth: cellWidth,
                needsHorizontalScroll: needsScroll,
                isCompact: false
            )
        }
    }

    var body: some View {
        let today = DayKey.today
        let m = metrics
        let indexedNames = Array(names.enumerated())

        HStack(alignment: .top, spacing: 0) {
            // 左侧固定美化姓名列（显式锁死宽度，防止 LazyVStack 在 HStack 中贪婪占满半屏）
            LazyVStack(alignment: .leading, spacing: rowSpacing) {
                HStack(spacing: 4) {
                    Text("成员")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text("\(names.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(DS.Palette.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(DS.Palette.accentSoft, in: Capsule())
                }
                .padding(.leading, 4)
                .frame(width: m.nameColWidth, height: headerHeight, alignment: .leading)

                ForEach(indexedNames, id: \.element) { idx, name in
                    memberRowButton(name: name, rowIndex: idx, metrics: m)
                }
            }
            .frame(width: m.nameColWidth, alignment: .leading)
            .padding(.trailing, dividerSidePadding)
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(DS.Palette.hairline)
                    .frame(width: 0.75)
            }

            // 右侧 7 天排班区（默认一屏展示完整 7 天，宽格模式或超窄屏下可平滑横滑）
            if m.needsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: true) {
                    daysMatrixGrid(today: today, indexedNames: indexedNames, metrics: m)
                        .padding(.leading, dividerSidePadding)
                        .padding(.bottom, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                daysMatrixGrid(today: today, indexedNames: indexedNames, metrics: m)
                    .padding(.leading, dividerSidePadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func memberRowButton(name: String, rowIndex: Int, metrics m: LayoutMetrics) -> some View {
        let isMe = store.isMe(name)
        let surname = String(name.prefix(1))
        let badgeTint = isMe ? DS.Palette.accentFill : DS.Palette.vivid(for: name)
        let rowTileFill: Color = {
            if isMe {
                return DS.Palette.accent.opacity(scheme == .dark ? 0.16 : 0.11)
            }
            return DS.Palette.surfaceSunken.opacity(rowIndex.isMultiple(of: 2) ? 0.95 : 0.45)
        }()
        let rowTileBorder: Color = isMe
            ? DS.Palette.accent.opacity(scheme == .dark ? 0.42 : 0.28)
            : DS.Palette.hairline.opacity(scheme == .dark ? 0.72 : 0.6)

        return Button {
            Haptics.tap()
            onTapMember(name)
        } label: {
            HStack(spacing: m.avatarSize >= 20 ? 5 : 4) {
                ZStack {
                    if isMe {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [badgeTint, badgeTint.opacity(0.84)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6))
                    } else {
                        Circle()
                            .fill(badgeTint.opacity(scheme == .dark ? 0.22 : 0.14))
                            .overlay(
                                Circle().strokeBorder(
                                    badgeTint.opacity(scheme == .dark ? 0.44 : 0.28),
                                    lineWidth: 0.65
                                )
                            )
                    }
                    Text(surname)
                        .font(.system(size: m.avatarSize >= 20 ? 10.5 : 10, weight: .bold, design: .rounded))
                        .foregroundStyle(isMe ? Color.white : badgeTint)
                }
                .frame(width: m.avatarSize, height: m.avatarSize)

                Text(name)
                    .font(.system(size: m.nameColWidth >= 82 ? 12.5 : 12, weight: isMe ? .bold : .semibold, design: .rounded))
                    .foregroundStyle(isMe ? DS.Palette.accent : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                    .allowsTightening(true)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
            .frame(width: m.nameColWidth, height: rowHeight, alignment: .leading)
            .background(rowTileFill, in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                    .strokeBorder(rowTileBorder, lineWidth: isMe ? 0.85 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name)，查看个人排班")
    }

    private func daysMatrixGrid(today: DayKey, indexedNames: [(offset: Int, element: String)], metrics m: LayoutMetrics) -> some View {
        LazyVStack(alignment: .leading, spacing: rowSpacing) {
            HStack(spacing: m.colSpacing) {
                ForEach(days, id: \.self) { d in
                    let isToday = d == today
                    let isHoliday = ChinaHolidays.isHoliday(d)
                    Button {
                        Haptics.tap()
                        onTapCell(nil, d)
                    } label: {
                        VStack(spacing: 1) {
                            Text(d.weekdayText)
                                .font(.system(size: m.isCompact ? 9.5 : 10.5, weight: .medium, design: .rounded))
                                .opacity(isToday ? 0.92 : 0.78)
                            Text("\(d.month)/\(d.day)")
                                .font(.system(size: m.isCompact ? 10.5 : 11.5, weight: .bold, design: .rounded).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                        .padding(.horizontal, 1.5)
                        .frame(width: m.cellWidth, height: headerHeight)
                        .background(
                            isToday ? DS.Palette.accentFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                        )
                        .foregroundStyle(
                            isToday
                                ? Color.white
                                : (isHoliday ? DS.Palette.danger : Color.primary)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            ForEach(indexedNames, id: \.element) { idx, name in
                let isMe = store.isMe(name)
                HStack(spacing: m.colSpacing) {
                    ForEach(days, id: \.self) { d in
                        let isToday = d == today
                        let raw = store.roster[name]?[d]
                        let type = raw.flatMap(store.matcher.match)
                        let shiftColor = type.map { Color(hex: $0.colorHex) }
                        let cellBackground: Color = {
                            if let shiftColor {
                                return shiftColor.opacity(scheme == .dark ? 0.24 : 0.19)
                            }
                            if isToday {
                                return DS.Palette.accent.opacity(scheme == .dark ? 0.08 : 0.06)
                            }
                            if isMe {
                                return DS.Palette.accent.opacity(scheme == .dark ? 0.05 : 0.04)
                            }
                            return DS.Palette.surfaceSunken.opacity(idx.isMultiple(of: 2) ? 0.95 : 0.58)
                        }()
                        let cellBorder: Color = {
                            if let shiftColor {
                                return shiftColor.opacity(scheme == .dark ? 0.36 : 0.24)
                            }
                            if isToday {
                                return DS.Palette.accent.opacity(scheme == .dark ? 0.22 : 0.16)
                            }
                            return Color.clear
                        }()

                        Button {
                            Haptics.tap()
                            onTapCell(name, d)
                        } label: {
                            Text(raw.map(store.matcher.displayName) ?? "")
                                .font(.system(
                                    size: m.isCompact ? (m.cellWidth >= 40 ? 11 : 10.5) : 12,
                                    weight: .medium,
                                    design: .rounded
                                ))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(m.isCompact ? 0.65 : 0.75)
                                .allowsTightening(true)
                                .padding(.horizontal, m.isCompact ? 2 : 3)
                                .frame(width: m.cellWidth, height: rowHeight)
                                .background(cellBackground, in: RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
                                        .strokeBorder(cellBorder, lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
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
        let today = DayKey.today
        let indexedNames = Array(names.enumerated())

        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                headerCorner
                ForEach(days, id: \.self) { d in
                    dayHeaderCell(d, isToday: d == today)
                }
            }

            ForEach(indexedNames, id: \.element) { idx, name in
                GridRow {
                    memberNameCell(name: name, rowIndex: idx)
                    ForEach(days, id: \.self) { d in
                        shiftCell(name: name, day: d, rowIndex: idx)
                    }
                }
            }
        }
    }

    private var headerCorner: some View {
        HStack(spacing: 4) {
            Text("成员")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Text("\(names.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(DS.Palette.accent)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(DS.Palette.accentSoft, in: Capsule())
        }
        .frame(width: 86, alignment: .leading)
    }

    private func dayHeaderCell(_ d: DayKey, isToday: Bool) -> some View {
        let fgColor: Color = isToday ? .white : (ChinaHolidays.isHoliday(d) ? .red : .primary)
        let bgColor: Color = isToday ? DS.Palette.accentFill : .clear
        return VStack(spacing: 1) {
            Text(d.weekdayText)
                .font(.system(size: 10, weight: .medium, design: .rounded))
            Text("\(d.month)/\(d.day)")
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
        }
        .frame(width: 58, height: 34)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .foregroundStyle(fgColor)
    }

    private func memberNameCell(name: String, rowIndex: Int) -> some View {
        let isMe = store.isMe(name)
        let surname = String(name.prefix(1))
        let badgeTint = isMe ? DS.Palette.accentFill : DS.Palette.vivid(for: name)
        let tileBg: Color = isMe
            ? DS.Palette.accent.opacity(0.11)
            : Color.black.opacity(rowIndex.isMultiple(of: 2) ? 0.045 : 0.02)

        return HStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(isMe ? badgeTint : badgeTint.opacity(0.16))
                Text(surname)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(isMe ? Color.white : badgeTint)
            }
            .frame(width: 19, height: 19)

            Text(name)
                .font(.system(size: 12, weight: isMe ? .bold : .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isMe ? DS.Palette.accent : Color.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(width: 86, height: 34, alignment: .leading)
        .background(tileBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func shiftCell(name: String, day: DayKey, rowIndex: Int) -> some View {
        let raw = store.roster[name]?[day]
        let type = raw.flatMap(store.matcher.match)
        let shiftColor = type.map { Color(hex: $0.colorHex) }
        let bgColor: Color = shiftColor?.opacity(0.20)
            ?? Color.black.opacity(rowIndex.isMultiple(of: 2) ? 0.045 : 0.025)
        let borderColor: Color = shiftColor?.opacity(0.28) ?? .clear

        return Text(raw.map(store.matcher.displayName) ?? "")
            .font(DS.Font.caption)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 2)
            .frame(width: 58, height: 34)
            .background(bgColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(borderColor, lineWidth: 0.5)
            )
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
                if let last = runs.max(by: { $0.date < $1.date }) {
                    let successful = runs.filter { $0.ok }.count
                    ProgressView(value: Double(successful), total: Double(runs.count)) {
                        Text("成功 \(successful) 次 · 失败 \(runs.count - successful) 次")
                    }
                    .tint(successful < runs.count ? DS.Palette.warning : DS.Palette.success)
                    LabeledContent(last.ok ? "最近一次成功" : "最近一次失败",
                                   value: last.date.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("没有运行记录。设置完成后可在快捷指令中手动运行一次，再回到这里核对。")
                        .font(.footnote).foregroundStyle(.secondary)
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
                    if let url = URL(string: "shortcuts://") {
                        openURL(url) { opened in
                            if !opened { ToastCenter.shared.show("请确认已安装「快捷指令」，再从主屏幕打开。", style: .warning) }
                        }
                    }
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
    @State private var year: Int?
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let today = DayKey.today
        let available = store.publishedDays.filter { $0 <= today }
        let years = Set(available.map(\.year)).sorted(by: >)
        let days = available.filter { year == nil || $0.year == year }
        let stats = HolidayDutyStats.count(roster: store.roster, days: days, matcher: store.matcher)
        let range = days.filter(ChinaHolidays.isHoliday)
        List {
            if years.count > 1 || year != nil {
                Picker("统计年份", selection: $year) {
                    Text("全部年份").tag(Int?.none)
                    ForEach(years, id: \.self) { value in
                        Text(String(value) + " 年").tag(Optional(value))
                    }
                }
                .pickerStyle(.menu)
            }
            if days.contains(where: { !ChinaHolidays.knownYears.contains($0.year) }) {
                Label("部分年份缺少法定假日数据，统计可能不完整。", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(DS.Palette.warning)
            }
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
        // LeavePlanner 最多计算 120 天。超出范围时明确标示，避免分享不完整的天数。
        let tooLong = to > from.adding(days: 119, calendar: .app)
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
                if tooLong {
                    Label("日期范围超过 120 天，以下仅统计前 120 天。请缩短日期范围后分享。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.warning)
                }
                if !plan.unknownDays.isEmpty {
                    LabeledContent("未发布，暂按要请假算", value: "\(plan.unknownDays.count) 天")
                }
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

            let existing = store.settings.swapRecords.filter {
                !$0.settled && $0.day >= from && $0.day <= to
            }.sorted { $0.day < $1.day }
            if !existing.isEmpty {
                Section("与换班账本重叠") {
                    ForEach(existing) { record in
                        NavigationLink { SwapLedgerView() } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.day.dateText).font(.subheadline.weight(.semibold))
                                Text(record.summary).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if !plan.dutyDays.isEmpty {
                Section("这几天有遥测，建议先找人换班") {
                    ForEach(plan.dutyDays, id: \.self) { d in
                        NavigationLink { SwapHelperView(day: d) } label: {
                            LabeledContent(d.dateText, value: "找人换班")
                        }
                    }
                }
            }

            Section("每日明细") {
                ForEach(dayList(from: from, to: to), id: \.self) { d in
                    let raw = store.shift(on: d)
                    let status = plan.unknownDays.contains(d) ? "网站还没排" : (plan.needDays.contains(d) ? "要请假" : "不用上班")
                    LabeledContent("\(d.dateText) \(raw.map(store.matcher.displayName) ?? "")", value: status)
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
                .disabled(tooLong)
            }
        }
    }

    private func summary(plan: LeavePlan, from: DayKey, to: DayKey, rest: Int?) -> String {
        func list(_ days: [DayKey]) -> String { days.map { "\($0.month)/\($0.day)" }.joined(separator: "、") }
        var lines = ["想请假：\(from.dateText) 至 \(to.dateText)"]
        lines.append("实际要请 \(plan.needDays.count) 天" + (plan.needDays.isEmpty ? "" : "（\(list(plan.needDays))）")
                     + (plan.freeDays.isEmpty ? "" : "，其余 \(plan.freeDays.count) 天本来不用上班"))
        if let rest { lines.append("目前待休 \(rest) 天" + (plan.needDays.count > rest ? "，不够 \(plan.needDays.count - rest) 天" : "，够用")) }
        if !plan.dutyDays.isEmpty { lines.append("其中 \(list(plan.dutyDays)) 有遥测，我会先找人换好") }
        if !plan.unknownDays.isEmpty { lines.append("\(list(plan.unknownDays)) 网站还没排班") }
        let overlaps = Set(store.settings.swapRecords.filter { !$0.settled && $0.day >= from && $0.day <= to }.map(\.day))
        if !overlaps.isEmpty { lines.append("\(list(overlaps.sorted())) 有换班记录待核对") }
        return lines.joined(separator: "\n")
    }

    private func dayList(from: DayKey, to: DayKey) -> [DayKey] {
        var result: [DayKey] = []
        var d = from
        while d <= to, result.count < 120 { result.append(d); d = d.adding(days: 1, calendar: .app) }
        return result
    }
}
