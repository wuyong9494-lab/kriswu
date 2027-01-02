import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct CalendarView: View {
    var onReturnHome: (() -> Void)? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject private var workLog = WorkLogStore.shared
    @Binding var selectedDutyDay: DayKey
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(onReturnHome: (() -> Void)? = nil, selectedDutyDay: Binding<DayKey>) {
        self.onReturnHome = onReturnHome
        _selectedDutyDay = selectedDutyDay
    }

    private var year: Int { selectedDay.year }
    private var month: Int { selectedDay.month }
    private var selectedDay: DayKey {
        get { selectedDutyDay }
        nonmutating set { selectedDutyDay = newValue }
    }
    @State private var mode: DutyCalendarMode = .month
    @State private var editing: DayKey?
    @State private var flipForward = true
    @State private var showingICS = false
    @State private var jumping = false
    @State private var jumpDate = Date()
    @State private var overlayMode: OverlayMode = .mine
    @State private var compareColleague: String = ""
    @State private var highlightShiftName: String? = nil
    @State private var previewTelemetryMap: [DayKey: String] = [:]

    enum OverlayMode: String, CaseIterable, Identifiable {
        case mine = "我的班"
        case telemetry = "叠加遥测"
        case preview = "叠加预演"
        case compare = "双人对比"
        var id: String { rawValue }
    }

    private let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 2), count: 7)
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    private var colleagueNames: [String] {
        let zh = Locale(identifier: "zh_CN")
        return store.roster.keys
            .filter { !store.isMe($0) }
            .sorted { a, b in
                let fa = store.isFavorite(a), fb = store.isFavorite(b)
                if fa != fb { return fa }
                return a.compare(b, locale: zh) == .orderedAscending
            }
    }

    private var activeCompareName: String? {
        if !compareColleague.isEmpty && store.roster[compareColleague] != nil {
            return compareColleague
        }
        return colleagueNames.first
    }

    var body: some View {
        let monthDays = mode.days(containing: selectedDay, calendar: .app)
        NavigationStack {
            GeometryReader { bounds in
                let wide = bounds.size.width >= 790 && typeSize < .xxLarge
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 20) {
                            calendarCard(monthDays, compactList: bounds.size.width < 372)
                            if !wide { selectedDetails(monthDays) }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, DS.Space.m)
                        .frame(maxWidth: DS.readableWidth)
                        .frame(maxWidth: .infinity)
                    }
                    if wide {
                        Divider()
                        ScrollView {
                            VStack(spacing: 20) { selectedDetails(monthDays) }
                                .padding(18)
                        }.frame(width: min(bounds.size.width * 0.48, 520))
                    }
                }
            }
            .appBackground()
            .refreshable {
                guard store.canSync else { return }
                let task = Task { @MainActor in await store.sync(userInitiated: true, source: "日历下拉刷新") }
                let ok = await task.value
                guard !Task.isCancelled else { return }
                ToastCenter.shared.show(store.settings.lastSyncMessage ?? (ok ? "已同步" : "同步失败"), style: ok ? .success : .error)
            }
            .sheet(isPresented: $showingICS) {
                CalendarShareRange(year: year, month: month)
            }
            .navigationTitle("排班日历")
            .observeTabRootNavigationDepth(tabID: "calendar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onReturnHome {
                    ToolbarItem(placement: .navigationBarLeading) {
                        WorkspaceHomeButton(action: onReturnHome)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ShareLink(item: store.monthReport(year: year, month: month)) {
                            Label("分享 / 复制本月统计", systemImage: "square.and.arrow.up")
                        }
                        Button { showingICS = true } label: {
                            Label("导出日历文件（给家人）", systemImage: "calendar.badge.plus")
                        }
                        Button {
                            Task {
                                let ok = await store.pushToWeChat(title: "\(year)年\(month)月排班统计",
                                                                  content: store.monthReport(year: year, month: month), force: true)
                                ToastCenter.shared.show(ok ? "已发送到微信" : (store.settings.weChatMessage ?? "微信推送失败"),
                                                        style: ok ? .success : .error)
                            }
                        } label: {
                            Label("把本月统计发到微信", systemImage: "message")
                        }
                    } label: {
                        Label("导出", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .sheet(item: $editing) { DayEditor(day: $0) }
            .onAppear {
                if store.role == .manager && overlayMode == .mine {
                    overlayMode = .telemetry
                }
            }
            .onChange(of: store.role) { newRole in
                if newRole == .manager && overlayMode == .mine {
                    overlayMode = .telemetry
                }
            }
            .task(id: "\(overlayMode.rawValue)-\(store.dataRevision)-\(DayKey.today)") {
                guard overlayMode == .preview else { return }
                await store.warmRotation()
                let preview = store.rosterPreview(days: 35)
                var map: [DayKey: String] = [:]
                for item in preview {
                    if let name = item.telemetry { map[item.day] = name }
                }
                previewTelemetryMap = map
            }
            .onReceive(NotificationCenter.default.publisher(for: .dutyTabReselected)) { note in
                if (note.object as? String) == "calendar" {
                    let today = DayKey.today
                    withAnimation(DS.Motion.spring) {
                        selectedDay = today
                        highlightShiftName = nil
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func calendarCard(_ monthDays: [DayKey], compactList: Bool) -> some View {
        let swapDaySet = Set(store.settings.swapRecords.map(\.day))
        let mine = store.myRosterName.flatMap { store.roster[$0] } ?? [:]
        let overlap = monthDays.filter { day in
            guard let posts = mine[day], posts.contains("+") else { return false }
            let rows = posts.split(separator: "+").map { (post: String($0), names: ["me"]) }
            return !DutyAgenda.conflicts(rows: rows, matcher: store.matcher).isEmpty
        }
        let warningDaySet = Set(store.myRestWarnings().map(\.day)).union(overlap)
        let workLogDaySet: Set<DayKey> = (store.settings.workLogLock && !workLog.unlocked)
            ? []
            : Set(workLog.entries.map { DayKey(date: $0.date, calendar: .app) })

        header
        calendarModeSelector
        if !overlap.isEmpty {
            CalendarConflictStrip(days: overlap, select: select)
        }
        overlayBar
        if let activeHighlight = highlightShiftName {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.accent)
                Text("正在筛选：\(activeHighlight)")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button {
                    Haptics.tap()
                    withAnimation(DS.Motion.snappy) { highlightShiftName = nil }
                } label: {
                    Label("清除筛选", systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(DS.Palette.accentSoft, in: Capsule())
        }
        VStack(spacing: DS.Space.xs) {
            if compactList || typeSize >= .xxLarge || mode == .timeline {
                ForEach(monthDays) { day in
                    timelineRow(day, swapDaySet: swapDaySet, warningDaySet: warningDaySet, workLogDaySet: workLogDaySet)
                    if day != monthDays.last { Divider() }
                }
            } else {
                LazyVGrid(columns: columns, spacing: DS.Space.xxs) {
                    ForEach(weekdays, id: \.self) { w in
                        Text(w).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(0..<(mode == .week ? 0 : leadingBlanks), id: \.self) { i in
                        Color.clear.frame(height: 64).id("blank-\(i)")
                    }
                    ForEach(monthDays) { day in
                        let subLabel = overlayLabel(for: day)
                        Button {
                            Haptics.select()
                            if selectedDay == day {
                                editing = day
                            } else {
                                withAnimation(DS.Motion.snappy) { select(day) }
                            }
                        } label: {
                            DayCell(
                                day: day,
                                isToday: day == DayKey.today,
                                isSelected: day == selectedDay,
                                subLabel: subLabel,
                                hasMemo: store.settings.dayMemos[day.description] != nil,
                                hasSwap: swapDaySet.contains(day),
                                hasWarning: warningDaySet.contains(day),
                                hasWorkLog: workLogDaySet.contains(day),
                                highlightShiftName: highlightShiftName
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("calendar.day.\(day.description)")
                    }
                }
            }
        }
        .card(padding: 8)
        .id(monthDays.first?.description ?? mode.rawValue)
        .transition(reduceMotion ? .identity : .asymmetric(insertion: .move(edge: flipForward ? .trailing : .leading).combined(with: .opacity),
                                removal: .opacity))
        // 仅将水平切月手势限定在月历网格卡片上，避免与上方 overlayBar 横向滚动冲突
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 2 else { return }
            if value.translation.width < -60 { move(1) }
            if value.translation.width > 60 { move(-1) }
        })
    }

    @ViewBuilder
    private func selectedDetails(_ monthDays: [DayKey]) -> some View {
        SelectedDayDrawer(
            day: selectedDay,
            compareColleague: overlayMode == .compare ? activeCompareName : nil,
            onOpenEditor: { editing = selectedDay },
            selectStart: select
        )

        DutyCalendarIndex(days: monthDays, selected: selectedDay, select: select)
        MonthSummary(days: monthDays, isWeek: mode == .week, selectedShiftName: $highlightShiftName)
    }

    private func overlayLabel(for day: DayKey) -> (text: String, tint: Color)? {
        switch overlayMode {
        case .mine:
            return nil
        case .telemetry:
            let names = store.dayRoster(day).filter { WorkloadCounter.isDuty($0.post) }.flatMap(\.names)
            guard let first = names.first else { return nil }
            let short = names.count > 1 ? "\(first)等" : first
            return (short, DS.Palette.vivid[1])
        case .preview:
            if let name = previewTelemetryMap[day] {
                return ("预:\(name)", DS.Palette.info)
            }
            return nil
        case .compare:
            guard let col = activeCompareName, let raw = store.roster[col]?[day] else { return nil }
            let name = store.matcher.displayName(raw)
            return name.isEmpty ? nil : (name, DS.Palette.vivid[4])
        }
    }

    private var overlayBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(OverlayMode.allCases) { mode in
                    let active = overlayMode == mode
                    Button {
                        Haptics.select()
                        withAnimation(DS.Motion.snappy) { overlayMode = mode }
                    } label: {
                        DutySectionLabel(title: mode.rawValue, selected: active)
                    }
                    .buttonStyle(.plain)
                }
                if overlayMode == .compare, !colleagueNames.isEmpty {
                    Menu {
                        ForEach(colleagueNames, id: \.self) { name in
                            Button(name) { compareColleague = name }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "person.2")
                            Text(activeCompareName ?? "选同事")
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(DS.Palette.vivid[4].opacity(0.16), in: Capsule())
                        .foregroundStyle(DS.Palette.vivid[4])
                    }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    @ViewBuilder
    private func timelineRow(_ day: DayKey, swapDaySet: Set<DayKey>, warningDaySet: Set<DayKey>,
                             workLogDaySet: Set<DayKey>) -> some View {
        let display = ShiftDisplay.resolved(raw: store.shift(on: day), covered: store.isCovered(day), matcher: store.matcher)
        let subLabel = overlayLabel(for: day)
        Button {
            Haptics.tap()
            select(day)
            editing = day
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.xxs) {
                AppActionRow {
                    Text(day.dateText).font(DS.Font.headline)
                    if day == DayKey.today {
                        Chip(text: "今天", color: DS.Palette.accent)
                    }
                    if day == selectedDay {
                        Chip(text: "已选", color: DS.Palette.info)
                    }
                }
                if mode == .timeline, let interval = DutyWorkbench.window(
                    on: day, schedule: store.mySchedule, matcher: store.matcher,
                    handover: store.settings.dutyStart, calendar: .app
                ) {
                    Label("接班 " + interval.start.formatted(Date.FormatStyle(timeZone: Calendar.app.timeZone).hour().minute()) +
                          " · 交班 " + interval.end.formatted(Date.FormatStyle(timeZone: Calendar.app.timeZone).month().day().hour().minute()),
                          systemImage: "clock")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                Text(display?.name ?? "暂无数据")
                    .font(DS.Font.body)
                    .foregroundStyle(display?.color ?? .secondary)
                if let subLabel {
                    Text(subLabel.text)
                        .font(DS.Font.caption)
                        .foregroundStyle(subLabel.tint)
                }
                AppActionRow {
                    if store.settings.dayMemos[day.description] != nil {
                        Label("备注", systemImage: "note.text").foregroundStyle(DS.Palette.warning)
                    }
                    if swapDaySet.contains(day) {
                        Label("换班", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(Color.purple)
                    }
                    if warningDaySet.contains(day) {
                        Label("提醒", systemImage: "exclamationmark.triangle.fill").foregroundStyle(DS.Palette.danger)
                    }
                    if workLogDaySet.contains(day) {
                        Label("留痕", systemImage: "doc.text").foregroundStyle(DS.Palette.info)
                    }
                }
                .font(DS.Font.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DS.Space.xs)
            .padding(.leading, mode == .timeline ? 18 : 0)
            .overlay(alignment: .leading) {
                if mode == .timeline {
                    let accent = display?.color ?? DS.Palette.hairline
                    ZStack(alignment: .top) {
                        Capsule().fill(accent.opacity(0.25)).frame(width: 2)
                        Circle().fill(accent).frame(width: 9, height: 9).padding(.top, 12)
                    }.accessibilityHidden(true)
                }
            }
            .opacity(highlightShiftName == nil || highlightShiftName == display?.name ? 1 : 0.52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("calendar.day.\(day.description)")
    }

    private func select(_ day: DayKey) {
        selectedDay = day
    }

    private var calendarModeSelector: some View {
        let picker = Picker("日历范围", selection: $mode) {
            ForEach(DutyCalendarMode.allCases, id: \.self) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        return Group {
            if typeSize >= .xxLarge { picker.pickerStyle(.menu) }
            else { picker.pickerStyle(.segmented) }
        }
        .accessibilityIdentifier("calendar.range")
        .onChange(of: mode) { _ in highlightShiftName = nil }
    }

    private var header: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                jumpDate = selectedDay.date(calendar: .app, hour: 12)
                jumping = true
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "\(year)年").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text(verbatim: mode == .week ? "\(month)月\(selectedDay.day)日" : "\(month)月").font(mode == .week ? DS.Font.title : DS.Font.display)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(year)年\(month)月，点按选择日期")
            .accessibilityIdentifier("calendar.selected.\(selectedDay.description)")
            .sheet(isPresented: $jumping) {
                NavigationStack {
                    DatePicker("日期", selection: $jumpDate, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .environment(\.calendar, .app)
                        .padding()
                        .navigationTitle("跳到")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("取消") { jumping = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("查看这天") {
                                    let day = DayKey(date: jumpDate, calendar: .app)
                                    jumping = false
                                    withAnimation(DS.Motion.spring) {
                                        selectedDay = day
                                        highlightShiftName = nil
                                    }
                                }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
            HStack(spacing: DS.Space.s) {
                Spacer()
                if year != DayKey.today.year || month != DayKey.today.month || selectedDay != DayKey.today {
                    Button("今天") {
                        Haptics.tap()
                        withAnimation {
                            selectedDay = DayKey.today
                            highlightShiftName = nil
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .clipShape(Capsule())
                    .frame(minHeight: 44)
                }
                Button { Haptics.tap(); move(-1) } label: {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
                        .background(DS.Palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(DS.Palette.hairline, lineWidth: 1))
                }
                .accessibilityLabel(mode == .week ? "上一周" : "上个月")
                Button { Haptics.tap(); move(1) } label: {
                    Image(systemName: "chevron.right").font(.headline).frame(width: 44, height: 44)
                        .background(DS.Palette.cardSurface, in: Circle())
                        .overlay(Circle().strokeBorder(DS.Palette.hairline, lineWidth: 1))
                }
                .accessibilityLabel(mode == .week ? "下一周" : "下个月")
            }
        }
        .padding(.horizontal, 4)
    }

    private func move(_ delta: Int) {
        flipForward = delta > 0
        if mode == .week {
            let day = selectedDay.adding(days: delta * 7)
            withAnimation(DS.Motion.spring) {
                select(day)
                highlightShiftName = nil
            }
            return
        }
        let next = Period.shiftMonth(year: year, month: month, by: delta)
        withAnimation(DS.Motion.spring) {
            let first = DayKey(year: next.year, month: next.month, day: 1)
            let count = Calendar.app.range(of: .day, in: .month, for: first.date(calendar: .app, hour: 12))?.count ?? 1
            selectedDay = DayKey(year: next.year, month: next.month, day: min(selectedDay.day, count))
            highlightShiftName = nil
        }
    }

    private var firstDay: DayKey { DayKey(year: year, month: month, day: 1) }

    /// 周一为一周第一天
    private var leadingBlanks: Int {
        let weekday = Calendar.app.component(.weekday, from: firstDay.date(calendar: .app, hour: 12))
        return (weekday + 5) % 7
    }
}

private struct CalendarConflictStrip: View {
    let days: [DayKey]
    let select: (DayKey) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Label("我的工作与休假重叠", systemImage: "exclamationmark.circle")
                    .foregroundStyle(DS.Palette.warning)
                ForEach(days) { day in
                    Button { select(day) } label: {
                        Text("\(day.month)/\(day.day)").fontWeight(.semibold)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(DS.Palette.accentSoft, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityLabel("查看" + day.dateText + "重叠排班")
                }
            }
            .font(.subheadline)
        }
        .accessibilityIdentifier("calendar.reviewDates")
    }
}

private struct DayCell: View {
    @EnvironmentObject private var store: AppStore
    let day: DayKey
    let isToday: Bool
    let isSelected: Bool
    let subLabel: (text: String, tint: Color)?
    let hasMemo: Bool
    let hasSwap: Bool
    let hasWarning: Bool
    let hasWorkLog: Bool
    let highlightShiftName: String?

    var body: some View {
        let display = ShiftDisplay.resolved(raw: store.shift(on: day), covered: store.isCovered(day), matcher: store.matcher)
        let holiday = ChinaHolidays.isHoliday(day)
        let makeup = ChinaHolidays.isWorkingWeekend(day)
        let dimmed: Bool = {
            guard let target = highlightShiftName else { return false }
            return display?.name != target
        }()

        VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Text("\(day.day)")
                    .font(.body.weight((isToday || isSelected) ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(isToday ? Color.white : (holiday ? DS.Palette.danger : Color.primary))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isToday ? DS.Palette.accentFill : Color.clear))
                if holiday || makeup {
                    Text(holiday ? "休" : "班")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(holiday ? DS.Palette.danger : DS.Palette.info)
                        .offset(x: 9, y: -2)
                }
            }
            if let display, store.role != .manager {
                ViewThatFits(in: .horizontal) {
                    Text(display.name).font(.footnote.weight(.medium)).fixedSize()
                    if display.name == "值班交接前" {
                        Text("交接前").font(.caption.weight(.medium)).fixedSize()
                    }
                    Image(systemName: display.symbol).font(.subheadline.weight(.medium))
                }
                .foregroundStyle(display.color)
                .accessibilityLabel(display.name)
            } else if store.role != .manager {
                Text("—").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityLabel("未发布")
            }
            if let subLabel {
                Text(subLabel.text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(subLabel.tint)
                    .lineLimit(1)
            }
            HStack(spacing: 3) {
                if hasMemo { Circle().fill(DS.Palette.warning).frame(width: 4, height: 4) }
                if hasSwap { Circle().fill(Color.purple).frame(width: 4, height: 4) }
                if hasWarning { Circle().fill(DS.Palette.danger).frame(width: 4, height: 4) }
                if hasWorkLog { Circle().fill(DS.Palette.info).frame(width: 4, height: 4) }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity, minHeight: subLabel == nil ? 68 : 86)
        .padding(.vertical, 3)
        .opacity(dimmed ? 0.28 : 1)
        .background {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
            if isSelected {
                shape.fill(DS.Palette.accent.opacity(0.14))
                    .overlay(shape.strokeBorder(DS.Palette.accent, lineWidth: 1.5))
            } else if let display, WorkloadCounter.isDuty(display.name) {
                shape.fill(display.color.opacity(0.12))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 日历下方内联选中日抽屉：即时呈现当日班次、组别工作、备注、遥测同事与一键换班/详情入口
private struct SelectedDayDrawer: View {
    @Environment(\.dynamicTypeSize) private var drawerSize
    @EnvironmentObject private var store: AppStore
    let day: DayKey
    let compareColleague: String?
    let onOpenEditor: () -> Void
    let selectStart: (DayKey) -> Void

    var body: some View {
        let raw = store.shift(on: day)
        let display = ShiftDisplay.resolved(raw: raw, covered: store.isCovered(day), matcher: store.matcher)
        let notes = store.notes(for: raw)
        let memo = store.settings.dayMemos[day.description]
        let dayRows = store.dayRoster(day)
        let overlap = DutyAgenda.conflicts(rows: dayRows, matcher: store.matcher)
        let telemetryNames = dayRows.filter { WorkloadCounter.isDuty($0.post) }.flatMap(\.names)
        let hasWorkPost = raw.map { !DayRules.posts($0, matcher: store.matcher).isEmpty } ?? false

        VStack(alignment: .leading, spacing: DS.Space.s) {
            let heading = drawerSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
                : AnyLayout(HStackLayout(spacing: DS.Space.xs))
            heading {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(day.dateText)
                            .font(DS.Font.headline)
                        if ChinaHolidays.isHoliday(day) {
                            Chip(text: "法定假日", color: DS.Palette.danger)
                        } else if ChinaHolidays.isWorkingWeekend(day) {
                            Chip(text: "调休上班", color: DS.Palette.info)
                        }
                    }
                    if let compareColleague {
                        let colRaw = store.roster[compareColleague]?[day]
                        Text("\(compareColleague)：\(colRaw.map(store.matcher.displayName) ?? "无数据")")
                            .font(.caption)
                            .foregroundStyle(DS.Palette.vivid[4])
                    }
                }
                Spacer()
                if let display, store.role != .manager {
                    ShiftLabel(display: display, font: DS.Font.callout)
                } else {
                    Text(store.publishedDays.contains(day) ? "已发布" : "未发布")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }

            DutyCrossDayTrack(day: day, select: selectStart)

            if !overlap.isEmpty {
                NavigationLink { DayRosterView(day: day) } label: {
                    Label("工作与休假重叠 · 核对 \(overlap.count) 人", systemImage: "exclamationmark.circle")
                        .foregroundStyle(DS.Palette.warning).font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
            }

            if !telemetryNames.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption)
                        .foregroundStyle(DS.Palette.vivid[1])
                    Text("当日遥测：\(telemetryNames.joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("共 \(Set(dayRows.flatMap(\.names)).count) 人排班")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if let memo, !memo.isEmpty {
                Label(memo, systemImage: "note.text")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.warning)
                    .lineLimit(2)
            }

            if let first = notes.first {
                let preview = GroupNotes.displayLines(GroupNotes.split(first.note).work).prefix(2).joined(separator: "；")
                if !preview.isEmpty {
                    Text(notes.count > 1 ? "\(first.group)：\(preview)" : preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            let actions = drawerSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
            actions {
                Button {
                    Haptics.tap()
                    onOpenEditor()
                } label: {
                    Label("详情与备注", systemImage: "square.and.pencil")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(DS.Palette.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(DS.Palette.accent)
                }
                .buttonStyle(.plain)

                if hasWorkPost {
                    NavigationLink {
                        SwapHelperView(day: day)
                    } label: {
                        Label("找人换班", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink {
                    DayRosterView(day: day)
                } label: {
                    Label("全员分工", systemImage: "tablecells")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
            }
            Divider()
            DutyDateChangesLink(day: day)
        }
        .card(tint: display?.color)
    }
}

private struct MonthSummary: View {
    @EnvironmentObject private var store: AppStore
    let days: [DayKey]
    let isWeek: Bool
    @Binding var selectedShiftName: String?

    var body: some View {
        let counts = Dictionary(grouping: days.compactMap { ShiftDisplay.resolved(raw: store.shift(on: $0), covered: store.isCovered($0), matcher: store.matcher) },
                                by: \.name)
            .map { (name: $0.key, symbol: $0.value[0].symbol, color: $0.value[0].color, count: $0.value.count) }
            .sorted { $0.count > $1.count }
        if !counts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: isWeek ? "本周分布" : "本月分布", icon: "chart.pie") {
                    if selectedShiftName != nil {
                        Button("重置") {
                            Haptics.tap()
                            withAnimation(DS.Motion.snappy) { selectedShiftName = nil }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                let total = max(1, counts.map(\.count).reduce(0, +))
                ForEach(counts, id: \.name) { item in
                    let active = selectedShiftName == item.name
                    Button {
                        Haptics.select()
                        withAnimation(DS.Motion.snappy) {
                            selectedShiftName = active ? nil : item.name
                        }
                    } label: {
                        VStack(spacing: DS.Space.xxs) {
                            HStack(spacing: DS.Space.xs) {
                                Image(systemName: item.symbol).font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(item.color).frame(width: 18)
                                Text(item.name)
                                    .font(DS.Font.body.weight(active ? .bold : .regular))
                                    .foregroundStyle(active ? DS.Palette.accent : .primary)
                                Spacer()
                                Text("\(item.count) 天").font(DS.Font.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                Capsule().fill(DS.Palette.surfaceSunken)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(item.color.opacity(active ? 1.0 : 0.7))
                                            .frame(width: geo.size.width * CGFloat(item.count) / CGFloat(total))
                                    }
                            }
                            .frame(height: active ? 6 : 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }
}

struct DayEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var log = WorkLogStore.shared
    @State private var activeDay: DayKey
    @State private var custom = ""
    @State private var memoDraft: String?
    @State private var proposed: ScheduleChange?
    @State private var proposedRevision: Int?
    @State private var proposedLocal: String?
    @State private var saveProblem: String?

    init(day: DayKey) {
        _activeDay = State(initialValue: day)
    }

    private var savedMemo: String { store.settings.dayMemos[activeDay.description] ?? "" }
    private var memoChanged: Bool {
        memoDraft.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) != savedMemo } ?? false
    }

    private func saveMemo() {
        guard let text = memoDraft else { return }
        memoDraft = nil
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != savedMemo else { return }
        store.settings.dayMemos[activeDay.description] = t.isEmpty ? nil : t
        ToastCenter.shared.show(t.isEmpty ? "备注已删除" : "备注已保存", style: .success)
    }

    private func proposeShift(_ raw: String?, on day: DayKey) {
        guard store.canEdit else { return }
        let next = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        proposedRevision = store.dataRevision
        proposedLocal = store.schedule[day]
        proposed = ScheduleChange(day: day, old: store.shift(on: day), new: next)
    }

    private func impact(_ change: ScheduleChange) -> String {
        let from = change.old ?? "无分工"
        let to = change.new ?? "清除"
        let next = change.day.adding(days: 1)
        let oldDuty = change.old.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } ?? false
        let newDuty = change.new.map { DutyWorkbench.isStandardTelemetryPost($0, matcher: store.matcher) } ?? false
        var text = "\(change.day.dateText) · \(from) → \(to)"
        if oldDuty || newDuty {
            let stamp = "\(next.month)月\(next.day)日 \(store.settings.dutyStart.text)"
            text += newDuty ? "\n预计交班 \(stamp)" : "\n请核对原定 \(stamp) 的交班"
        }
        if DutyAgenda.conflicts(rows: store.dayRoster(change.day), matcher: store.matcher).contains(where: { store.isMe($0) }) {
            text += "\n网站上工作与休假重叠，请先核对人员分工。"
        }
        if newDuty, let previous = store.shift(on: change.day.adding(days: -1)),
           DutyWorkbench.isStandardTelemetryPost(previous, matcher: store.matcher) {
            text += "\n与前一班连续值班，请核对休息安排。"
        }
        text += "\n只改本机班次并更新提醒。网站发布的全员排班优先显示。"
        return text
    }

    private func applyShift(_ change: ScheduleChange) {
        guard store.canEdit, activeDay == change.day, store.shift(on: activeDay) == change.old,
              store.dataRevision == proposedRevision, store.schedule[activeDay] == proposedLocal,
              !store.isSyncing, !store.persistenceBlocked else {
            saveProblem = "排班、权限或存储状态有变化，请核对当前班次后重试。"
            return
        }
        saveMemo()
        store.setShift(change.new, on: change.day)
        store.flushSave(wait: true)
        if store.shift(on: change.day) != change.new {
            ToastCenter.shared.show("已修改本机记录。当前仍显示网站发布的排班。", style: .info)
        }
        dismiss()
    }

    private func stepDay(_ delta: Int) {
        saveMemo()
        Haptics.select()
        withAnimation(DS.Motion.snappy) {
            activeDay = activeDay.adding(days: delta)
            custom = ""
        }
    }

    var body: some View {
        let day = activeDay
        let current = store.shift(on: day)
        let resolvedDisplay = ShiftDisplay.resolved(raw: current, covered: store.isCovered(day), matcher: store.matcher)
        NavigationStack {
            List {
                if let resolvedDisplay {
                    Section("我的班") {
                        ShiftLabel(display: resolvedDisplay, font: DS.Font.headline)
                        if let current {
                            ForEach(store.notes(for: current), id: \.group) { n in
                                let key = n.group.filter { !$0.isWhitespace }.uppercased()
                                GroupNoteView(
                                    group: n.group,
                                    note: n.note,
                                    previousNote: store.settings.previousDesktopGroupNotes[key],
                                    changedAt: store.settings.desktopNotesChangedAt
                                )
                            }
                        }
                    }
                }
                Section {
                    TaskChecklistCard(day: day, alwaysShowAdd: true)
                        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                Section {
                    TextField("输入当天备注", text: Binding(get: { memoDraft ?? savedMemo }, set: { memoDraft = $0 }),
                              axis: .vertical)
                        .accessibilityIdentifier("calendar.day.memo")
                } header: {
                    Text("我的备注")
                } footer: {
                    Text("那天的提醒里会带上，日历上有小点。")
                }
                let roster = store.dayRoster(day)
                if !roster.isEmpty {
                    Section("这天的分工（共 \(roster.count) 岗）") {
                        ForEach(Array(roster.prefix(8)), id: \.post) { item in
                            LabeledContent(item.post, value: item.names.joined(separator: "、"))
                        }
                        if roster.count > 8 {
                            NavigationLink("查看全部 \(roster.count) 个岗位") {
                                DayRosterView(day: day)
                            }
                        }
                    }
                }
                let logs = log.entries.filter { DayKey(date: $0.date, calendar: .app) == day }
                if !logs.isEmpty {
                    Section("这天的工作留痕") {
                        if store.settings.workLogLock && !log.unlocked {
                            NavigationLink { WorkLogView() } label: {
                                Label("有 \(logs.count) 条工作留痕（已锁定，点此解锁查看）", systemImage: "lock.fill")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            ForEach(Array(logs.prefix(5))) { entry in
                                NavigationLink { WorkLogDetailView(entry: entry) } label: { WorkLogRow(entry: entry) }
                            }
                        }
                    }
                }
                Section {
                    NavigationLink {
                        DayRosterView(day: day)
                    } label: {
                        Label("这天全部分工", systemImage: "tablecells")
                    }
                    if let current, !DayRules.posts(current, matcher: store.matcher).isEmpty {
                        NavigationLink {
                            SwapHelperView(day: day)
                        } label: {
                            Label("找人换班", systemImage: "person.2.badge.gearshape")
                        }
                    }
                    NavigationLink {
                        SwapLedgerView()
                    } label: {
                        Label("换班账本", systemImage: "book.closed")
                    }
                }
                if store.canEdit {
                    Section("改成（管理员）") {
                        ForEach(store.settings.shiftTypes) { type in
                            Button {
                                proposeShift(type.name, on: day)
                            } label: {
                                HStack(spacing: DS.Space.s) {
                                    Image(systemName: type.symbol)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Color(hex: type.colorHex))
                                        .frame(width: 20)
                                    Text(type.name).foregroundStyle(Color.primary)
                                    Spacer()
                                    Circle().fill(Color(hex: type.colorHex)).frame(width: 12, height: 12)
                                    if current.flatMap(store.matcher.match)?.id == type.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                    Section("自定义") {
                        TextField("例如：培训、加班、调休", text: $custom)
                        Button("应用自定义班次") {
                            proposeShift(custom, on: day)
                        }
                        .disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if current != nil {
                        Section {
                            Button("清除这一天", role: .destructive) { proposeShift(nil, on: day) }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .appList()
            .navigationTitle(day.dateText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    if memoChanged {
                        Button("保存备注") { saveMemo() }
                            .accessibilityIdentifier("calendar.day.keyboardSave")
                    }
                    Spacer()
                    Button("收起键盘") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { saveMemo(); dismiss() }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { stepDay(-1) } label: { Image(systemName: "chevron.left").accessibilityLabel("前一天") }
                    Button { stepDay(1) } label: { Image(systemName: "chevron.right").accessibilityLabel("后一天") }
                    if memoChanged {
                        AppSaveToolbarButton(accessibilityID: "calendar.day.saveMemo") { saveMemo(); dismiss() }
                    }
                }
            }
        }
        .alert("核对班次变更", isPresented: Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } }),
               presenting: proposed) { change in
            Button("保存变更") { applyShift(change) }
            Button("取消", role: .cancel) {}
        } message: { change in
            Text(impact(change))
        }
        .alert("班次未修改", isPresented: Binding(get: { saveProblem != nil }, set: { if !$0 { saveProblem = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(saveProblem ?? "")
        }
        .onDisappear { saveMemo() }
        .presentationDetents([.medium, .large])
    }
}

/// 分享出去的 .ics 文件
private struct CalendarShareRange: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date

    init(year: Int, month: Int) {
        let first = DayKey(year: year, month: month, day: 1)
        let next = DayKey(year: year + (month == 12 ? 1 : 0), month: month % 12 + 1, day: 1)
        _start = State(initialValue: first.date(calendar: .app, hour: 12))
        _end = State(initialValue: next.adding(days: -1, calendar: .app).date(calendar: .app, hour: 12))
    }

    var body: some View {
        let from = DayKey(date: start, calendar: .app)
        let to = DayKey(date: end, calendar: .app)
        let schedule = store.mySchedule.filter { $0.key >= from && $0.key <= to }
        NavigationStack {
            List {
                Section("仅包含我的排班 · 北京时间") {
                    DatePicker("开始", selection: $start, displayedComponents: .date)
                    DatePicker("结束", selection: $end, displayedComponents: .date)
                }
                if from > to {
                    Text("结束日期不能早于开始日期。")
                } else if schedule.isEmpty {
                    Text("这个时段没有可分享的记录。")
                } else {
                    ShareLink(item: ScheduleICS(schedule: schedule, matcher: store.matcher, from: from, to: to),
                              preview: SharePreview("我的排班.ics")) {
                        Label("分享 \(schedule.count) 条排班", systemImage: "square.and.arrow.up")
                    }
                    Section("导出预览") {
                        ForEach(schedule.keys.sorted(), id: \.self) { date in
                            LabeledContent(date.description, value: store.matcher.displayName(schedule[date] ?? ""))
                        }
                    }
                }
            }
            .environment(\.timeZone, Calendar.app.timeZone)
            .appList()
            .navigationTitle("导出排班")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }
}

struct ScheduleICS: Transferable {
    let schedule: [DayKey: String]
    let matcher: ShiftMatcher
    let from: DayKey
    let to: DayKey

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .calendarEvent) { item in
            let text = ICSExport.make(schedule: item.schedule, from: item.from, to: item.to,
                                      matcher: item.matcher, calendar: .app)
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("我的排班-\(item.from)-\(item.to).ics")
            try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            return SentTransferredFile(url)
        }
    }
}
