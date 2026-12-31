import SwiftUI

/// The department account stays authoritative. This view never talks to the
/// CloudBase trial. Saving goes through the regular work editor's conflict checks.
@MainActor
struct WeeklyPlannerBoardView: View {
    typealias Board = WeeklyPlannerBoard
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var anchor: Date
    @State private var period = Board.Period.week
    @State private var layout = Board.Layout.progress
    @State private var focus = Board.Focus.all
    @State private var query = ""
    @State private var draft: BoardDraft?
    @State private var adding = false
    @State private var editing: WeeklyWork?
    @State private var checked = false

    init(week: String) {
        let now = Date()
        _anchor = State(initialValue: week == WeeklyWeek.weekKey(of: now) ? now : WeeklyWeek.mondayDate(of: week) ?? now)
    }

    private var authorized: Bool {
        store.hoursDepartmentID != nil && store.app.dutyAdminLoginID != nil && !AppStore.isDemo
    }

    private var ready: Bool {
        authorized && checked && !store.isSyncingWeeklyPlanner && !store.reloadNeeded &&
            store.weeklyPlanner.lastError == nil && store.weeklyPlanner.lastSync != nil
    }

    var body: some View {
        NavigationStack {
            if authorized {
                let board = Board(snapshot: store.weeklyPlanner.snapshot, anchor: anchor,
                                  period: period, focus: focus, query: query)
                content(board)
                    .navigationTitle("部门任务")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                        ToolbarItem(placement: .primaryAction) {
                            Button { adding = true } label: { Label("新建任务", systemImage: "plus") }
                                .disabled(!ready)
                                .accessibilityIdentifier("weekly.board.add")
                        }
                    }
                    .sheet(isPresented: $adding) {
                        if authorized {
                            WeeklyWorkEditorSheet(defaultWeekKey: board.week, defaultItemType: .work,
                                                  defaultOwnerID: store.weeklyPlannerMe?.userID)
                        }
                    }
                    .sheet(item: $editing) { work in
                        if authorized, WeeklyPermissions.canEditWork(me: store.weeklyPlannerMe, work: work) {
                            WeeklyWorkEditorSheet(editing: work, defaultWeekKey: work.weekKey)
                        }
                    }
                    .sheet(item: $draft) { copy in
                        if authorized {
                            WeeklyBoardDraftView(copy: copy, canShare: ready && copy.source == board)
                        }
                    }
            } else {
                Button("身份已变化，返回工作台") { dismiss() }
            }
        }
        .privacySensitive()
        .task { checked = await store.confirmHoursMembership() }
        .onChange(of: phase) { next in
            if next == .active {
                checked = false
                Task { checked = await store.confirmHoursMembership() }
            }
        }
        .onChange(of: authorized) { allowed in if !allowed { dismiss() } }
    }

    private func content(_ board: Board) -> some View {
        List {
            Section {
                dateControls
                if !ready {
                    if store.isSyncingWeeklyPlanner {
                        ProgressView("正在核对部门数据")
                    } else {
                        Button { Task { await refresh() } } label: {
                            Label("当前快照待核对，点此刷新", systemImage: "arrow.clockwise")
                        }
                    }
                } else if let stamp = store.weeklyPlanner.lastSync {
                    Label("部门工作台 · \(stamp.formatted(date: .abbreviated, time: .shortened)) 更新",
                          systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                if period == .month {
                    Text("按实际完成日归月，其次按计划日，无日期时按所属周周一。新增任务默认归入所选日期所在周。")
                }
            }
            Section {
                if !board.items.isEmpty { summary(board) }
                HStack {
                    Picker("筛选任务", selection: $focus) {
                        ForEach(Board.Focus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.menu)
                    Spacer()
                    Menu {
                        Button("生成\(period.rawValue)报草稿") { makeDraft(board, reminder: false) }
                        Button("生成提醒草稿") { makeDraft(board, reminder: true) }
                            .disabled(board.pending.isEmpty)
                    } label: {
                        Label("拟稿", systemImage: "square.and.pencil").font(.headline).frame(minHeight: 44)
                    }.disabled(!ready || (board.items.isEmpty && board.meetings.isEmpty))
                }
                if typeSize >= .xxLarge {
                    layoutPicker.pickerStyle(.menu)
                } else {
                    layoutPicker.pickerStyle(.segmented)
                }
            } footer: {
                if board.filtered { Text("只整理匹配的工作，不附加整场例会纪要。") }
            }
            if board.items.isEmpty {
                Section {
                    if board.filtered {
                        Button("没有匹配的工作，清除筛选") { query = ""; focus = .all }
                    } else {
                        Label(ready ? "所选时段暂无工作记录" : "等待核对工作记录", systemImage: "tray")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(board.lanes(layout)) { lane in
                Section("\(lane.title) · \(lane.items.count)") {
                    ForEach(lane.items) { row in
                        DisclosureGroup {
                            detail(row.work)
                        } label: {
                            WeeklyBoardItem(row: row)
                        }
                    }
                }
            }
            if !board.meetings.isEmpty {
                Section("关联周例会") {
                    ForEach(Array(board.meetings.enumerated()), id: \.offset) { _, meeting in
                        DisclosureGroup(meeting.meetingDate ?? meeting.weekKey) {
                            if let location = meeting.location, !location.isEmpty {
                                Label(location, systemImage: "mappin")
                            }
                            Text(meeting.notes?.isEmpty == false ? meeting.notes ?? "" : "尚无纪要")
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .appList()
        .searchable(text: $query, prompt: "负责人、任务或例会意见")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh() }
        .alert("暂无可整理的文字", isPresented: $emptyDraft) { Button("知道了") {} }
    }

    private var layoutPicker: some View {
        Picker("查看方式", selection: $layout) {
            ForEach(Board.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var dateControls: some View {
        VStack(spacing: 10) {
            HStack {
                Text(period == .week ? WeeklyWeek.weekKey(of: anchor) : String(WeeklyWeek.todayISO(anchor).prefix(7)))
                    .font(.title3.bold().monospacedDigit())
                Spacer()
                Picker("区间", selection: $period) {
                    ForEach(Board.Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(maxWidth: 128)
            }
            HStack(spacing: 6) {
                step(-1)
                Spacer()
                DatePicker("定位日期", selection: $anchor, displayedComponents: .date)
                    .labelsHidden().environment(\.calendar, Calendar.dayMath)
                    .environment(\.timeZone, Calendar.dayMath.timeZone)
                Spacer()
                step(1)
            }
        }.buttonStyle(.borderless)
    }

    private func step(_ delta: Int) -> some View {
        Button {
            anchor = Calendar.dayMath.date(byAdding: period == .week ? .weekOfYear : .month,
                                           value: delta, to: anchor) ?? anchor
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).background(DS.Palette.accentSoft, in: Circle())
        }.accessibilityLabel((delta < 0 ? "上一" : "下一") + period.rawValue)
    }

    private func summary(_ board: Board) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("待推进 \(board.pending.count) 项").font(.title2.bold().monospacedDigit())
            ProgressView(value: Double(board.complete), total: Double(board.items.count))
                .tint(DS.Palette.success).accessibilityLabel("全部工作中的完成占比")
            Text("全部 \(board.items.count)   已完成 \(board.complete)   到期或延期 \(board.due)")
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
    }

    @ViewBuilder
    private func detail(_ work: WeeklyWork) -> some View {
        LabeledContent("归属周", value: work.weekKey)
        LabeledContent("优先级", value: work.priority.label)
        LabeledContent("计划", value: work.plannedDate ?? "未填")
        LabeledContent("完成", value: work.completedDate ?? "未填")
        if let note = work.description, !note.isEmpty { Text(note).textSelection(.enabled) }
        if let note = work.meetingNote, !note.isEmpty {
            Label(note, systemImage: "text.bubble").textSelection(.enabled)
        }
        if WeeklyPermissions.canEditWork(me: store.weeklyPlannerMe, work: work) {
            Button("核对并更新工作") { editing = work }
                .disabled(!ready)
        }
    }

    @State private var emptyDraft = false
    private func makeDraft(_ board: Board, reminder: Bool) {
        guard ready else { return }
        guard let text = board.draft(reminder: reminder) else { emptyDraft = true; return }
        draft = BoardDraft(source: board, text: text)
    }

    private func refresh() async {
        guard authorized, !store.isSyncingWeeklyPlanner else { return }
        checked = await store.refreshWeeklyPlanner()
    }
}

private struct WeeklyBoardItem: View {
    let row: WeeklyPlannerBoard.Item
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.work.title).font(.headline).foregroundStyle(.primary)
            Text([row.owner, row.work.status.label, row.milestone].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(row.due ? DS.Palette.danger : DS.Palette.textSecondary)
                .font(.subheadline)
            HStack {
                ProgressView(value: Double(min(100, max(0, row.work.progress))), total: 100)
                    .tint(WeeklyPlannerStyle.color(for: row.work.status))
                Text("\(row.work.progress)%").font(.caption.bold().monospacedDigit())
            }
        }.padding(.vertical, 6)
    }
}

private struct BoardDraft: Identifiable {
    let id = UUID()
    let source: WeeklyPlannerBoard
    let text: String
}

private struct WeeklyBoardDraftView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    let canShare: Bool

    init(copy: BoardDraft, canShare: Bool) {
        _text = State(initialValue: copy.text)
        self.canShare = canShare
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Label(canShare ? "仅本机草稿，请核对内容和接收人后再分享。" : "来源已变更或待刷新，请返回重新拟稿。",
                      systemImage: "lock.shield")
                    .font(.subheadline).foregroundStyle(.secondary)
                TextEditor(text: $text)
                    .accessibilityLabel("草稿正文")
                    .scrollDismissesKeyboard(.interactively)
            }
            .padding().appBackground()
            .navigationTitle("核对草稿").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: text) { Label("分享", systemImage: "square.and.arrow.up") }
                        .disabled(!canShare || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
