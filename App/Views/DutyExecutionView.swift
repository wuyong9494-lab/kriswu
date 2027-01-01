import SwiftUI
import UserNotifications

@MainActor
struct DutyExecutionView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase
    @State private var history = false

    var body: some View {
        Group {
            if account.isExternalRestricted || DutyPlannerDrafts.scope(store) == nil {
                Label(AppStore.isDemo ? "演示模式不载入数传执行记录" : "请先绑定本人的值班表，使用个人值班身份查看。",
                      systemImage: "lock")
                    .padding()
            } else {
                TimelineView(.everyMinute) { context in
                    let now = max(context.date, Date())
                    if let batch = DutyExecutionSource.active(store, now: now) {
                        DutyExecutionQueue(batch: batch, now: now).id(batch.stamp)
                    } else {
                        empty
                    }
                }
            }
        }
        .navigationTitle("数传执行")
        .navigationBarTitleDisplayMode(.inline)
        .appBackground()
        .hidesFloatingTabBar()
        .privacySensitive()
        .overlay { if phase == .background { DS.Palette.background.ignoresSafeArea() } }
    }

    private var empty: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("没有当前批次", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.title3.bold())
                    Text(store.passPlan.isHistory ? "当前打开的是历史批次。请导入本次计划，历史不会触发提醒。" :
                         "支持 Excel、拍照、粘贴或手动录入。批次从导入起有效 24 小时，编辑不会延长。")
                        .foregroundStyle(.secondary)
                    NavigationLink { PassPlanView() } label: {
                        Label("导入数传计划", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("duty.execution.import")
                }.padding(.vertical, 8)
            }
            Button { history = true } label: { Label("查看历史批次", systemImage: "clock.arrow.circlepath") }
            NavigationLink { DutyShiftReviewView() } label: {
                Label("整班复盘", systemImage: "clock.arrow.2.circlepath")
            }.accessibilityIdentifier("duty.execution.review")
        }
        .appList()
        .sheet(isPresented: $history) { PassPlanHistoryDiffView(onlyOwned: true) }
    }
}

@MainActor
private struct DutyExecutionQueue: View {
    enum Filter: String, CaseIterable {
        case open = "待跟进", issue = "异常", review = "待核对", confirmed = "已确认", all = "全部"

        func includes(_ item: DutyExecution.Item, now: Date) -> Bool {
            switch self {
            case .open: return item.phase(at: now) != .confirmed
            case .issue: return item.phase(at: now) == .issue
            case .review: return item.needsReview || !item.pass.overlaps.isEmpty
            case .confirmed: return item.phase(at: now) == .confirmed
            case .all: return true
            }
        }
    }

    struct Loaded {
        let passes: DutyPlanner.Passes
        let baseline: UUID?
        let changes: PassPlanBatchDiff?
        var reports: DutyExecutionLedger.Reports
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @State private var state: Loaded?
    @State private var problem = false
    @State private var filter: Filter = .open
    @State private var search = ""
    @State private var selected: DutyExecution.Item?
    @State private var history = false
    @State private var refresh = 0

    let batch: DutyExecutionSource.Batch
    let now: Date

    var body: some View {
        List {
            if problem {
                Section {
                    Label("无法读取执行记录，请解锁后重试。", systemImage: "lock.trianglebadge.exclamationmark")
                    Button("重试") { refresh += 1 }
                }
            } else if let state {
                content(state)
            } else {
                ProgressView("整理数传计划")
            }
        }
        .appList()
        .searchable(text: $search, prompt: "卫星、站点或圈号")
        .refreshable { await load() }
        .task(id: refresh) { await load() }
        .onChange(of: phase) { if $0 == .active { refresh += 1 } }
        .onChange(of: store.passPlanHistory.first?.id) { _ in refresh += 1 }
        .sheet(isPresented: $history) {
            PassPlanHistoryDiffView(currentRows: batch.rows, currentLayout: batch.layout,
                                    currentBatchRoutes: store.passPlan.executionOwner == batch.owner ? store.passPlan.batchRoutes : [:],
                                    onlyOwned: true, preferredBaselineID: state?.baseline)
        }
        .sheet(item: $selected) { item in
            DutyExecutionEditor(item: item, batch: batch) { updated in
                state?.reports = updated
                selected = nil
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink { PassPlanView() } label: {
                    Label("导入或复核计划", systemImage: "square.and.arrow.down")
                }.accessibilityIdentifier("duty.execution.plan")
            }
        }
    }

    private func load() async {
        let previous = DutyExecutionSource.ownedHistory(store).first {
            guard let date = $0.importedAt else { return false }
            return date < batch.importedAt
        }
        let source = batch, calendar = Calendar.app, instant = now
        let result = await Task.detached(priority: .userInitiated) {
            let parsed = source.parsed(at: instant, calendar: calendar)
            let changes = previous.map {
                PassPlanBatchDiff.compare(previous: $0.rows, current: source.rows, layout: source.layout ?? $0.layout)
            }
            return (parsed, changes, try? DutyExecutionLedger.read(scope: source.owner))
        }.value
        guard !Task.isCancelled, DutyExecutionSource.active(store, now: Date())?.stamp == source.stamp else { return }
        guard let reports = result.2 else { problem = true; return }
        problem = false
        state = Loaded(passes: result.0, baseline: previous?.id, changes: result.1, reports: reports)
    }

    @ViewBuilder
    private func content(_ value: Loaded) -> some View {
        let items = DutyExecution.items(value.passes, reports: value.reports, now: now)
        let open = items.filter { $0.phase(at: now) != .confirmed }
        let issues = open.filter { $0.phase(at: now) == .issue }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = items.filter { item in
            let pass = item.pass
            let text = [pass.title, pass.row.satelliteID, pass.row.orbit].joined(separator: " ")
            return filter.includes(item, now: now) && (query.isEmpty || text.localizedCaseInsensitiveContains(query))
        }
        let future = visible.filter { ($0.pass.end ?? $0.pass.start) > now && $0.pass.start < batch.expiresAt }
        let past = visible.filter { ($0.pass.end ?? $0.pass.start) <= now }
        let beyond = visible.filter { $0.pass.start >= batch.expiresAt }
        Section {
            VStack(alignment: .leading, spacing: 5) {
                Text("待跟进 \(open.count) 圈").font(.title2.bold()).monospacedDigit()
                Text("已确认 \(items.count - open.count) · 异常 \(issues.count) · 共 \(items.count) 圈")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("\(batch.restored ? "已恢复本机批次" : "本机导入") · \(executionStamp(batch.importedAt))")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("当前批次有效至 \(executionStamp(batch.expiresAt))")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(.vertical, 4)
            Button { history = true } label: {
                Label(value.changes?.summaryText ?? "历史批次与变更", systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityIdentifier("duty.execution.changes")
            NavigationLink {
                List { DutyExecutionNotifications() }
                    .appList().navigationTitle("过境提醒").navigationBarTitleDisplayMode(.inline)
            } label: {
                Label(store.settings.passUpcomingReminder ? "提前 \(store.settings.passUpcomingLeadMinutes) 分钟提醒" : "设置过境提醒",
                      systemImage: "bell")
            }
            NavigationLink { DutyShiftReviewView() } label: {
                Label("整班复盘", systemImage: "clock.arrow.2.circlepath")
            }.accessibilityIdentifier("duty.execution.review")
            if value.passes.missingStart > 0 {
                NavigationLink { PassPlanView() } label: {
                    Label("\(value.passes.missingStart) 条起始时间不明，返回原表核对", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.warning)
                }
            }
        } footer: {
            Text("时间按本机时区显示，执行情况由本人记录。异常和未确认项会列入本班交接。")
        }
        Section {
            let selector = Picker("执行状态", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if type >= .large { selector.pickerStyle(.menu) } else { selector.pickerStyle(.segmented) }
        }
        if visible.isEmpty {
            if items.isEmpty { Text("没有可排入队列的圈次，请核对原表及状态。").foregroundStyle(.secondary) }
            else { Text("没有符合当前筛选条件的圈次。").foregroundStyle(.secondary) }
        }
        if !future.isEmpty { rows("当前与后续", items: future) }
        if !past.isEmpty { rows("已过时段", items: past) }
        if !beyond.isEmpty { rows("超出批次有效期 · 不提醒", items: beyond) }
    }

    private func rows(_ title: String, items: [DutyExecution.Item]) -> some View {
        Section(title) {
            ForEach(items) { item in
                Button { selected = item } label: {
                    DutyExecutionRow(item: item, now: now)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("duty.execution.row.\(item.id)")
            }
        }
    }
}

private func executionStamp(_ date: Date, seconds: Bool = false) -> String {
    let cal = Calendar.app
    let day = DayKey(date: date, calendar: cal)
    let time = ClockTime(hour: cal.component(.hour, from: date), minute: cal.component(.minute, from: date))
    let suffix = seconds ? String(format: ":%02d", cal.component(.second, from: date)) : ""
    return "\(day.month)/\(day.day) \(time.text)" + suffix
}

private struct DutyExecutionRow: View {
    @Environment(\.dynamicTypeSize) private var type
    let item: DutyExecution.Item
    let now: Date

    private var color: Color {
        switch item.phase(at: now) {
        case .confirmed: return DS.Palette.success
        case .issue: return DS.Palette.danger
        case .review, .elapsed: return DS.Palette.warning
        case .active: return DS.Palette.accent
        case .scheduled: return DS.Palette.textSecondary
        }
    }

    var body: some View {
        let pass = item.pass
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        VStack(alignment: .leading, spacing: 6) {
            layout {
                Text(executionStamp(pass.start, seconds: true)).font(.headline.monospacedDigit())
                if type < .xxLarge { Spacer(minLength: 0) }
                Text(item.phase(at: now).rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(color)
            }
            Text(pass.title + (pass.row.orbit.isEmpty ? "" : " · 第\(pass.row.orbit)圈"))
                .font(.body)
            if !pass.overlaps.isEmpty {
                Label(pass.overlaps.sorted().joined(separator: "、") + "时段重叠", systemImage: "rectangle.on.rectangle")
                    .font(.subheadline).foregroundStyle(DS.Palette.warning)
            }
            if let note = item.report?.note, !note.isEmpty {
                Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .padding(.vertical, 5).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private struct DutyExecutionEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var note = ""
    @State private var undo = false
    @State private var error: String?

    let item: DutyExecution.Item
    let batch: DutyExecutionSource.Batch
    let saved: (DutyExecutionLedger.Reports) -> Void

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                let now = max(context.date, Date())
                if DutyExecutionSource.active(store, now: now)?.stamp == batch.stamp {
                    form(now: now)
                } else {
                    Text("账号或批次已变化，请关闭后重新选择。").padding()
                }
            }
            .navigationTitle("执行记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .confirmationDialog("撤销本圈的执行记录？", isPresented: $undo, titleVisibility: .visible) {
                Button("撤销记录", role: .destructive) { save(nil) }
            }
            .alert("未保存", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("知道了", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .onAppear { note = item.report?.note ?? "" }
        .privacySensitive()
        .overlay { if phase == .background { DS.Palette.background.ignoresSafeArea() } }
    }

    private func form(now: Date) -> some View {
        let pass = item.pass
        return Form {
            Section("计划") {
                Text(pass.title).font(.headline)
                if !pass.row.orbit.isEmpty { LabeledContent("圈号", value: pass.row.orbit) }
                LabeledContent("开始", value: executionStamp(pass.start, seconds: true))
                LabeledContent("结束", value: pass.end.map { executionStamp($0, seconds: true) } ?? "待核对")
                if !pass.row.status.isEmpty { LabeledContent("原表状态", value: pass.row.status) }
                if !pass.row.info.isEmpty { Text(pass.row.info).font(.subheadline) }
                if item.needsReview {
                    Label(item.duplicate ? "存在重复圈次，请在原表核对并去重。" : "请先到原表核对时间、卫星、站点及识别问题。",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.warning)
                }
            }
            if !item.duplicate {
                Section {
                    if let report = item.report {
                        LabeledContent(report.outcome == .confirmed ? "已确认" : "已记录异常",
                                       value: executionStamp(report.recordedAt, seconds: true))
                    }
                    TextField("异常必填，确认时选填", text: $note, axis: .vertical).lineLimit(2...6)
                        .accessibilityIdentifier("duty.execution.note")
                    if note.count > 300 { Text("请缩短至 300 字以内。").foregroundStyle(DS.Palette.warning) }
                    if item.canConfirm(at: now) {
                        Button(item.report?.outcome == .issue ? "已处理，确认完成" : "确认已执行") {
                            save(.confirmed)
                        }
                        .disabled(note.count > 300)
                        .accessibilityIdentifier("duty.execution.confirm")
                    } else if pass.start > now {
                        Text("尚未到计划开始时间，可先记录异常。").foregroundStyle(.secondary)
                    }
                    Button(item.report?.outcome == .issue ? "更新异常" : "记录异常") { save(.issue) }
                        .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || note.count > 300)
                        .accessibilityIdentifier("duty.execution.issue")
                    if item.report != nil {
                        Button("撤销记录", role: .destructive) { undo = true }
                            .accessibilityIdentifier("duty.execution.undo")
                    }
                } header: {
                    Text("我的记录")
                } footer: {
                    Text("仅保存在本机。交接稿只列状态，不带备注。不会修改排班、原表或收件回执。")
                }
            }
        }.appList()
    }

    private func save(_ outcome: DutyExecution.Outcome?) {
        let now = Date()
        guard DutyExecutionSource.active(store, now: now)?.stamp == batch.stamp,
              !item.duplicate, outcome != .confirmed || item.canConfirm(at: now) else {
            error = "圈次或批次已变化，请返回列表重新选择。"
            return
        }
        let report = outcome.flatMap { DutyExecution.Report(outcome: $0, note: note, recordedAt: now) }
        guard outcome == nil || report != nil else { error = "请核对备注内容。"; return }
        do {
            saved(try DutyExecutionLedger.record(scope: batch.owner, item: item, value: report))
        } catch {
            self.error = "记录可能已在其他窗口更新，或本机存储不可用。请关闭后下拉刷新。"
        }
    }
}

@MainActor
private struct DutyExecutionNotifications: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var status: UNAuthorizationStatus?
    @State private var requesting = false

    var body: some View {
        Section {
            Toggle("过境前提醒", isOn: $store.settings.passUpcomingReminder)
                .accessibilityIdentifier("duty.execution.reminders")
            if store.settings.passUpcomingReminder {
                Picker("提前提醒", selection: $store.settings.passUpcomingLeadMinutes) {
                    ForEach([5, 10, 15, 30], id: \.self) { value in Text("\(value) 分钟").tag(value) }
                }
                if status == .notDetermined {
                    Button("允许系统通知") {
                        requesting = true
                        Task {
                            _ = await NotificationService.requestAuthorization()
                            status = await NotificationService.authorizationStatus()
                            requesting = false
                            store.scheduleUpcomingPassRemindersNow()
                        }
                    }.disabled(requesting)
                } else if status == .denied {
                    Button("通知权限已关闭，前往设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
        } footer: {
            Text("仅安排当前批次中可核实的过境时段，最多 8 条。系统通知权限和专注模式会影响送达。")
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let previous = status
            status = await NotificationService.authorizationStatus()
            if previous == .denied && status != .denied { store.scheduleUpcomingPassRemindersNow() }
        }
        DutyPassCoverageSection()
    }
}

@MainActor
struct DutyExecutionHandover: View {
    @EnvironmentObject private var store: AppStore
    @State private var summary: String?
    let window: DutyWorkbench.Window

    var body: some View {
        NavigationLink { DutyExecutionView() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Label("核对数传执行", systemImage: "checklist")
                if let summary {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            summary = DutyExecutionSource.handover(store, from: window.start, until: window.end, now: Date())
        }
    }
}
