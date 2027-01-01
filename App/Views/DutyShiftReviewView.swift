import SwiftUI

/// No imports, callbacks to editors, alert scheduling or conversation context.
/// Keep each load and all presentation state inside the bound personal scope.
@MainActor
struct DutyShiftReviewView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var account = AppAccountManager.shared
    var day: DayKey? = nil

    var body: some View {
        Group {
            if account.isExternalRestricted || DutyPlannerDrafts.scope(store) == nil {
                Label("请使用已绑定本人排班的个人值班账号。", systemImage: "lock").padding()
            } else if phase == .background {
                DS.Palette.background.ignoresSafeArea()
            } else if let owner = DutyPlannerDrafts.scope(store) {
                DutyReviewSelector(owner: owner, initial: day)
                    .id(owner)
            }
        }
        .navigationTitle("整班复盘")
        .navigationBarTitleDisplayMode(.inline)
        .appBackground()
        .hidesFloatingTabBar()
        .privacySensitive()
        .overlay { if phase != .active { DS.Palette.background.ignoresSafeArea() } }
    }

    static func available(_ day: DayKey, store: AppStore) -> Bool {
        guard DutyPlannerDrafts.scope(store) != nil, store.publishedDays.contains(day),
              let window = DutyWorkbench.window(on: day, schedule: store.mySchedule,
                                                matcher: store.matcher, handover: store.settings.dutyStart,
                                                calendar: .app) else { return false }
        return window.start <= Date()
    }
}

@MainActor
private struct DutyReviewSelector: View {
    @EnvironmentObject private var store: AppStore
    let owner: String
    let initial: DayKey?
    @State private var chosen: DayKey?

    private var shifts: [DutyWorkbench.Window] {
        let now = Date(), matcher = store.matcher, schedule = store.mySchedule, published = store.publishedDays
        let start = store.settings.dutyStart
        return schedule.keys.sorted(by: >).compactMap { day in
            guard published.contains(day),
                  let window = DutyWorkbench.window(on: day, schedule: schedule, matcher: matcher,
                                                    handover: start, calendar: .app),
                  window.start <= now else { return nil }
            return window
        }
    }

    var body: some View {
        let choices = shifts
        let day = chosen ?? initial ?? choices.first?.day
        VStack(spacing: 0) {
            if choices.isEmpty {
                AppEmptyStateCard(icon: "calendar", title: "没有可复盘的班次",
                                  message: "仅列出本人已发布、已开始的标准遥测班。请先核对班表与交接时间。")
                    .padding()
            } else {
                let selected = choices.first { $0.day == day }
                Menu {
                    ForEach(choices, id: \.day) { window in
                        Button { chosen = window.day } label: {
                            if window.day == day {
                                Label(window.day.description + " · " + window.label, systemImage: "checkmark")
                            } else { Text(window.day.description + " · " + window.label) }
                        }
                    }
                } label: {
                    HStack {
                        Image(systemName: "calendar")
                        Text(selected.map { $0.day.description + " · " + $0.label } ?? "重新选择班次")
                            .font(.headline).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote)
                        Spacer(minLength: 0)
                    }.padding(.horizontal).frame(minHeight: 48)
                }
                .accessibilityIdentifier("duty.review.shift")
                if let selected {
                    DutyReviewLoader(owner: owner, window: selected)
                        .id("\(selected.day)-\(selected.start.timeIntervalSince1970)")
                } else {
                    Text("所选班次不在当前班表范围内。").padding()
                }
            }
        }.frame(maxHeight: .infinity, alignment: .top)
    }
}

@MainActor
private struct DutyReviewLoader: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    let owner: String
    let window: DutyWorkbench.Window
    struct Loaded {
        let review: DutyShiftReview
        let draft: DutyPlannerDrafts.Entry?
        let draftFailed: Bool
        let checklist: TaskDayRecord?
        let isLive: Bool
    }

    @State private var data: Loaded?
    @State private var refresh = 0
    @State private var failed = false

    private var request: String {
        let latest = store.passPlanHistory.first?.id.uuidString ?? "-"
        return "\(store.dataRevision)-\(latest)-\(store.passPlanHistory.count)-\(refresh)"
    }

    var body: some View {
        let token = request
        Group {
            if failed {
                AppEmptyStateCard(icon: "lock", title: "本机资料暂不可用", message: "解锁后重新读取班次。",
                                  actionTitle: "重新读取") { refresh += 1 }
            } else if let data {
                DutyReviewDashboard(data: data)
                    .id(token)
            } else { ProgressView("核对本机版本和记录").padding() }
        }
        .task(id: token) { await load(token) }
        .onChange(of: phase) { if $0 == .active { refresh += 1 } }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { refresh += 1 } label: { Label("重新读取本机记录", systemImage: "arrow.clockwise") }
            }
        }
    }

    private func load(_ token: String) async {
        data = nil
        failed = false
        guard owner == DutyPlannerDrafts.scope(store), !store.persistenceBlocked else { failed = true; return }
        let now = Date(), scope = owner, target = window, calendar = Calendar.app
        let draft: DutyPlannerDrafts.Entry?
        var unavailable = false
        do { draft = try DutyPlannerDrafts.read(day: target.day, scope: scope) }
        catch { draft = nil; unavailable = true }
        let draftDate = draft?.updatedAt
        let history = DutyExecutionSource.ownedHistory(store)
        let edits = store.rosterLog.filter { store.isMe($0.name) && target.contains($0.at) }
        let live = target.contains(now)
        let tasks = live ? store.liveTaskRecord(on: target.day) : store.records.taskHistory[target.day.description]
        let job = Task.detached(priority: .userInitiated) {
            DutyShiftReview(window: target, now: now, owner: scope, history: history,
                            reports: try? DutyExecutionLedger.read(scope: scope), personalChanges: edits,
                            draftDate: draftDate, calendar: calendar)
        }
        let review = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
        guard !Task.isCancelled, request == token, scope == DutyPlannerDrafts.scope(store) else { return }
        guard let review else { failed = true; return }
        data = Loaded(review: review, draft: draft, draftFailed: unavailable,
                      checklist: store.recordsBlocked ? nil : tasks, isLive: live)
    }
}

@MainActor
private struct DutyReviewDashboard: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let data: DutyReviewLoader.Loaded
    private var review: DutyShiftReview { data.review }
    @State private var cursor: Date?
    @State private var selectedVersion: UUID?
    @State private var filter: DutyShiftReview.Filter = .all
    @State private var section = Page.passes

    private enum Page: String, CaseIterable {
        case passes = "圈次", events = "时间线", handover = "交接"
    }

    private var date: Date { cursor ?? review.through }
    private var version: DutyShiftReview.Version? {
        if let id = selectedVersion {
            return review.versions.first { $0.id == id && $0.saved <= date }
        }
        return review.version(at: date)
    }

    private func stamp(_ t: Date) -> String {
        t.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute().second())
    }

    private func seek(_ t: Date) {
        cursor = min(review.through, max(review.window.start, t))
        selectedVersion = nil
        filter = .all
    }

    var body: some View {
        GeometryReader { bounds in
            if bounds.size.width >= 760 && textSize < .xxLarge {
                HStack(spacing: 0) {
                    List {
                        timeControls
                        eventList
                    }.appList().frame(width: min(410, bounds.size.width * 0.44))
                    Divider()
                    List {
                        pages(includeEvents: false)
                    }.appList()
                }
            } else {
                List {
                    timeControls
                    pages(includeEvents: true)
                }.appList()
            }
        }
    }

    private var timeControls: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(stamp(date)).font(.title2.bold().monospacedDigit())
                Text("交班区间  " + stamp(review.window.start) + " – " + stamp(review.window.end))
                    .font(.footnote).foregroundStyle(.secondary)
                let span = review.through.timeIntervalSince(review.window.start)
                if span > 0 {
                    Slider(value: Binding(get: { date.timeIntervalSince(review.window.start) },
                                          set: { seek(review.window.start.addingTimeInterval($0)) }),
                           in: 0...span)
                        .accessibilityLabel("复盘时刻")
                        .accessibilityValue(stamp(date))
                        .accessibilityIdentifier("duty.review.time")
                }
                let previous = review.marks.last(where: { $0 < date })
                let next = review.marks.first(where: { $0 > date })
                HStack {
                    Button { if let previous { seek(previous) } } label: {
                        Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                    }.disabled(previous == nil).accessibilityLabel("上一处记录")
                    Spacer()
                    Button("回到最新") { seek(review.through) }.frame(minHeight: 44)
                    Spacer()
                    Button { if let next { seek(next) } } label: {
                        Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                    }.disabled(next == nil).accessibilityLabel("下一处记录")
                }.buttonStyle(.borderless)
            }.padding(.vertical, 4)
            NavigationLink { DutyGlobeView(reviewDate: date) } label: {
                Label("加载星历回看此刻", systemImage: "globe.asia.australia")
            }.accessibilityIdentifier("duty.review.globe")
        } footer: {
            Text("按本机交班设置划分班次。仅回看仍保留的版本和本人记录，未记录的状态无法还原。")
        }
    }

    @ViewBuilder
    private func pages(includeEvents: Bool) -> some View {
        let active = !includeEvents && section == .events ? Page.passes : section
        let picker = Picker("查看内容", selection: Binding(get: { active }, set: { section = $0 })) {
            ForEach(Page.allCases.filter { includeEvents || $0 != .events }, id: \.self) {
                Text($0.rawValue).tag($0)
            }
        }
        if textSize >= .xxLarge { picker.pickerStyle(.menu) }
        else { picker.pickerStyle(.segmented) }
        switch active {
        case .passes: passes
        case .events: eventList
        case .handover: handover
        }
    }

    private var eventList: some View {
        Section("本班时间线") {
            if review.events.isEmpty {
                Text("暂无带时刻的本机记录").foregroundStyle(.secondary)
            }
            ForEach(review.events) { event in
                Button {
                    seek(event.date)
                    selectedVersion = event.versionID
                    if event.kind == .draft { section = .handover }
                    else if event.versionID != nil {
                        section = .passes
                        if event.kind == .issue { filter = .issues }
                        if event.kind == .confirmed { filter = .confirmed }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(stamp(event.date)).font(.footnote.monospacedDigit())
                            if event.date == date { Image(systemName: "checkmark.circle.fill") }
                        }.foregroundStyle(DS.Palette.accent)
                        Text(event.title).font(.headline)
                        Text(event.detail).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var passes: some View {
        Section {
            let available = review.versions.filter { $0.saved <= date }
            if let version {
                Menu {
                    ForEach(available) { saved in
                        Button {
                            selectedVersion = saved.id
                            filter = .all
                        } label: {
                            let label = stamp(saved.saved) + " · " + String(saved.id.uuidString.prefix(6))
                            if saved.id == version.id { Label(label, systemImage: "checkmark") }
                            else { Text(label) }
                        }
                    }
                } label: {
                    Label("归档 " + stamp(version.saved) + " · 切换版本", systemImage: "clock.arrow.circlepath")
                        .frame(minHeight: 44)
                }.accessibilityIdentifier("duty.review.version")
                LabeledContent("原始导入", value: stamp(version.imported))
                Text("原表 \(version.rowCount) 行 · 与本班相交 \(version.items.count) 行")
                if version.missingStart > 0 {
                    Text("原表另有 \(version.missingStart) 行时间不明，未归入班次。").foregroundStyle(DS.Palette.warning)
                }
            } else {
                Label("此刻没有可核对的本机计划版本", systemImage: "doc.text.magnifyingglass")
                    .foregroundStyle(.secondary)
            }
            if !review.ledgerAvailable {
                Label("无法读取本人执行记录，请解锁后重新读取。", systemImage: "lock")
                    .foregroundStyle(DS.Palette.warning)
            }
        } header: {
            Text("本机数传计划")
        } footer: {
            Text("只查所选版本，不合并多个批次。保留最近 20 份快照，已取消及测试行不参与统计。")
            if review.skippedVersions > 0 { Text("\(review.skippedVersions) 份快照缺少可信导入时间，已跳过。") }
        }
        if let version, !version.items.isEmpty {
            let items = version.visibleItems(at: date)
            if review.ledgerAvailable {
                Section("按本人记录筛选") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize >= .xxLarge ? 180 : 110))], spacing: 8) {
                        ForEach(DutyShiftReview.Filter.allCases, id: \.self) { category in
                            let count = items.filter { category.includes($0, at: date) }.count
                            Button { filter = category } label: {
                                VStack(spacing: 4) {
                                    Text("\(count)").font(.title3.bold().monospacedDigit())
                                    Text(category.rawValue).font(.subheadline)
                                }.frame(maxWidth: .infinity, minHeight: 54)
                                    .padding(.vertical, 5)
                                    .background(filter == category ? DS.Palette.accent.opacity(0.15) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.borderless)
                            .accessibilityAddTraits(filter == category ? .isSelected : [])
                        }
                    }
                }
            }
            let rows = items.filter { filter.includes($0, at: date) }
            Section("圈次明细") {
                if rows.isEmpty { Text("所选分类暂无记录").foregroundStyle(.secondary) }
                ForEach(rows) { item in passRow(item) }
            }
            .id(version.id)
        }
    }

    private func passRow(_ item: DutyExecution.Item) -> some View {
        let pass = item.pass
        return DisclosureGroup {
            LabeledContent("计划结束", value: pass.end.map(stamp) ?? "待核对")
            if !pass.row.satelliteID.isEmpty { LabeledContent("卫星编号", value: pass.row.satelliteID) }
            if !pass.row.status.isEmpty { LabeledContent("原表状态", value: pass.row.status) }
            if item.duplicate { Text("存在重复行，未关联执行记录。").foregroundStyle(DS.Palette.warning) }
            if let report = item.report {
                LabeledContent("本人记录", value: stamp(report.recordedAt))
                if !report.note.isEmpty { Text(report.note) }
            }
            if review.window.contains(pass.start), pass.start <= review.through {
                Button("定位到计划开始") { seek(pass.start) }.frame(minHeight: 44)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(pass.title + (pass.row.orbit.isEmpty ? "" : " · 第\(pass.row.orbit)圈"))
                    .font(.headline)
                Text(stamp(pass.start) + " · " + (review.ledgerAvailable ? item.phase(at: date).rawValue : "执行记录不可用"))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }.frame(minHeight: 46)
        }
    }

    @ViewBuilder private var handover: some View {
        Section("本人交接稿") {
            if data.draftFailed {
                Label("暂时无法读取，请解锁后重试。", systemImage: "lock")
            } else if let draft = data.draft, draft.updatedAt <= date {
                Text("本机保存于 " + stamp(draft.updatedAt)).font(.footnote).foregroundStyle(.secondary)
                Text(draft.text.isEmpty ? "已保存空稿" : draft.text)
            } else if let draft = data.draft, draft.updatedAt > review.through, !data.isLive,
                      date == review.through, draft.updatedAt <= Date() {
                DisclosureGroup("班后保存 · " + stamp(draft.updatedAt)) {
                    Text(draft.text.isEmpty ? "已保存空稿" : draft.text)
                }
            } else {
                Text("此刻没有可还原的交接稿。只保留最近一次本机保存。").foregroundStyle(.secondary)
            }
        }
        Section {
            if let tasks = data.checklist {
                LabeledContent("已勾选", value: "\(tasks.done.count) / \(tasks.total)")
                if !tasks.todo.isEmpty {
                    ForEach(tasks.todo.indices, id: \.self) { index in
                        Label(tasks.todo[index], systemImage: "circle")
                    }
                }
                if !tasks.done.isEmpty {
                    DisclosureGroup("查看已勾选项") {
                        ForEach(tasks.done.indices, id: \.self) { index in
                            Label(tasks.done[index], systemImage: "checkmark.circle")
                        }
                    }
                }
            } else { Text("本机缺少可读取的清单，未结数量未知。").foregroundStyle(.secondary) }
        } header: {
            Text(data.isLive ? "当前清单" : "本班清单存档")
        } footer: {
            Text("清单没有逐项时间戳，不随复盘时刻变化。本人勾选和保存不代表已交班或对方已接收。")
        }
    }
}
