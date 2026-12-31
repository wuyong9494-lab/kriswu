import SwiftUI
import UIKit

// MARK: - 部门周工作台共用视觉样式与导出工具

enum WeeklyPlannerStyle {
    static func color(for status: WeeklyWorkStatus) -> Color {
        switch status {
        case .completed: return DS.Palette.success
        case .inProgress: return DS.Palette.accent
        case .delayed: return DS.Palette.danger
        case .stopped: return Color.secondary
        }
    }

    static func symbol(for status: WeeklyWorkStatus) -> String {
        switch status {
        case .completed: return "checkmark.circle.fill"
        case .inProgress: return "clock.arrow.circlepath"
        case .delayed: return "exclamationmark.triangle.fill"
        case .stopped: return "stop.circle.fill"
        }
    }

    static func color(for priority: WeeklyPriority) -> Color {
        switch priority {
        case .high: return DS.Palette.danger
        case .normal: return DS.Palette.accent
        case .low: return Color.secondary
        }
    }

    static func color(for role: WeeklyRole) -> Color {
        switch role {
        case .admin: return .purple
        case .chief: return DS.Palette.danger
        case .director: return DS.Palette.warning
        case .leader: return DS.Palette.accent
        case .member: return Color.secondary
        }
    }

    static func color(for itemType: WeeklyItemType) -> Color {
        switch itemType {
        case .plan: return .indigo
        case .work: return DS.Palette.info
        }
    }

    static func isoToDate(_ iso: String?) -> Date {
        guard let iso, iso.count >= 10 else { return Date() }
        let parts = iso.prefix(10).split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
            return Date()
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) ?? Date()
    }

    static func dateToISO(_ date: Date) -> String {
        WeeklyWeek.todayISO(date)
    }

    static func shortTimestamp(_ iso: String) -> String {
        let clean = iso.replacingOccurrences(of: "T", with: " ")
        if clean.count >= 16 { return String(clean.prefix(16)) }
        return clean
    }
}

struct WeeklyStatusBadge: View {
    let status: WeeklyWorkStatus

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: WeeklyPlannerStyle.symbol(for: status))
                .font(.caption2)
            Text(status.label)
                .font(DS.Font.overline)
        }
        .foregroundStyle(WeeklyPlannerStyle.color(for: status))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(WeeklyPlannerStyle.color(for: status).opacity(0.14), in: Capsule())
    }
}

struct WeeklyTagPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(DS.Font.overline)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.13), in: Capsule())
    }
}

struct WeeklyShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

enum WeeklyCSVExporter {
    static func write(filename: String, content: String) -> URL? {
        let safe = filename.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        do {
            try Data(content.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - 新增 / 编辑工作项弹窗（完整对齐 WorkBuddy WorkForm）

struct WeeklyWorkEditorSheet: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss

    let editing: WeeklyWork?
    let defaultWeekKey: String
    let defaultItemType: WeeklyItemType
    let defaultOwnerID: String?

    @State private var itemType: WeeklyItemType
    @State private var weekKey: String
    @State private var ownerID: String
    @State private var title: String
    @State private var detailText: String
    @State private var status: WeeklyWorkStatus
    @State private var progress: Double
    @State private var priority: WeeklyPriority
    @State private var hasPlannedDate: Bool
    @State private var plannedDate: Date
    @State private var hasCompletedDate: Bool
    @State private var completedDate: Date
    @State private var saving = false
    @State private var session: Int?
    @State private var compared: WeeklyWork?
    @State private var conflict: WeeklyWork?
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .caption) private var presetWidth: CGFloat = 60
    private var originalWeek: String { editing?.weekKey ?? defaultWeekKey }

    init(editing: WeeklyWork? = nil, defaultWeekKey: String,
         defaultItemType: WeeklyItemType = .plan, defaultOwnerID: String? = nil) {
        self.editing = editing
        self.defaultWeekKey = defaultWeekKey
        self.defaultItemType = defaultItemType
        self.defaultOwnerID = defaultOwnerID

        _itemType = State(initialValue: editing?.itemType ?? defaultItemType)
        _weekKey = State(initialValue: editing?.weekKey ?? defaultWeekKey)
        _ownerID = State(initialValue: editing?.ownerID ?? defaultOwnerID ?? "")
        _title = State(initialValue: editing?.title ?? "")
        _detailText = State(initialValue: editing?.description ?? "")
        _status = State(initialValue: editing?.status ?? .inProgress)
        _progress = State(initialValue: Double(editing?.progress ?? 0))
        _priority = State(initialValue: editing?.priority ?? .normal)
        _hasPlannedDate = State(initialValue: editing?.plannedDate != nil)
        _plannedDate = State(initialValue: WeeklyPlannerStyle.isoToDate(editing?.plannedDate ?? WeeklyWeek.range(of: editing?.weekKey ?? defaultWeekKey)?.end))
        _hasCompletedDate = State(initialValue: editing?.completedDate != nil)
        _completedDate = State(initialValue: WeeklyPlannerStyle.isoToDate(editing?.completedDate))
    }

    private var activeMembers: [WeeklyProfile] {
        store.weeklyPlanner.snapshot.profiles
            .filter { !$0.deleted && $0.approved && $0.active }
            .sorted {
                if $0.role.sortRank != $1.role.sortRank { return $0.role.sortRank < $1.role.sortRank }
                return $0.displayName < $1.displayName
            }
    }

    private var canPickOwner: Bool {
        WeeklyPermissions.canAddForOthers(me: store.weeklyPlannerMe) && !activeMembers.isEmpty
    }

    private var effectiveOwner: WeeklyProfile? {
        if !ownerID.isEmpty {
            return activeMembers.first { $0.userID == ownerID }
        }
        return store.weeklyPlannerMe
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("工作标题（必填）", text: $title, axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("weekly.work.title")
                    TextField("完成情况 / 进展备注（选填）", text: $detailText, axis: .vertical)
                        .lineLimit(3...8)
                } header: {
                    Text("工作内容")
                } footer: {
                    if store.isSatOps && !AppStore.isDemo {
                        Label("保存至部门周工作台。提交前请核对归属周和负责人。", systemImage: "person.2")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("安排") {
                    Picker("类型", selection: $itemType) {
                        ForEach(WeeklyItemType.allCases, id: \.self) { t in
                            Text(t.fullLabel).tag(t)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack(spacing: textSize.isAccessibilitySize ? 0 : DS.Space.xs) {
                        Button {
                            weekKey = WeeklyWeek.shift(weekKey, by: -1)
                        } label: {
                            Image(systemName: "chevron.left.circle.fill")
                                .font(.title3)
                                .foregroundStyle(DS.Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .accessibilityLabel("上一周")

                        VStack(spacing: 1) {
                            Text(weekKey)
                                .font(DS.Font.callout.monospacedDigit())
                            if let rng = WeeklyWeek.range(of: weekKey) {
                                Text(rng.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)

                        Button {
                            weekKey = WeeklyWeek.shift(weekKey, by: 1)
                        } label: {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.title3)
                                .foregroundStyle(DS.Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        .accessibilityLabel("下一周")
                    }

                    if weekKey != originalWeek {
                        Button("回到原选周 · " + originalWeek) { weekKey = originalWeek }
                            .accessibilityIdentifier("weekly.work.restoreWeek")
                    }

                    if canPickOwner {
                        Picker("负责人", selection: $ownerID) {
                            ForEach(activeMembers) { member in
                                let grp = store.weeklyPlanner.snapshot.groupName(for: member.groupID)
                                Text(grp.map { "\(member.displayName)（\($0)）" } ?? member.displayName)
                                    .tag(member.userID)
                            }
                        }
                    } else if let owner = effectiveOwner {
                        LabeledContent("负责人", value: owner.displayName)
                    }
                }

                Section("状态与进度") {
                    Picker("当前状态", selection: $status) {
                        ForEach(WeeklyWorkStatus.allCases, id: \.self) { s in
                            Label(s.label, systemImage: WeeklyPlannerStyle.symbol(for: s)).tag(s)
                        }
                    }
                    .onChange(of: status) { newStatus in
                        if newStatus == .completed {
                            progress = 100
                            if !hasCompletedDate {
                                hasCompletedDate = true
                                completedDate = Date()
                            }
                        } else if editing?.status == .completed || progress == 100 {
                            if newStatus != .stopped && progress == 100 {
                                progress = 80
                            }
                            hasCompletedDate = false
                        }
                    }

                    VStack(alignment: .leading, spacing: DS.Space.xs) {
                        HStack {
                            Text("完成进度")
                            Spacer()
                            Text("\(Int(progress))%")
                                .font(DS.Font.headline.monospacedDigit())
                                .foregroundStyle(WeeklyPlannerStyle.color(for: status))
                        }
                        Slider(value: $progress, in: 0...100, step: 5)
                            .tint(WeeklyPlannerStyle.color(for: status))
                            .accessibilityLabel("完成进度百分比")
                            .onChange(of: progress) { newVal in
                                let pct = Int(newVal.rounded())
                                if pct >= 100 && status != .completed && status != .stopped {
                                    status = .completed
                                    if !hasCompletedDate {
                                        hasCompletedDate = true
                                        completedDate = Date()
                                    }
                                } else if pct < 100 && status == .completed {
                                    status = .inProgress
                                    hasCompletedDate = false
                                }
                            }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: presetWidth), spacing: DS.Space.xs)], spacing: DS.Space.xs) {
                            ForEach([0, 30, 50, 80, 100], id: \.self) { preset in
                                Button("\(preset)%") {
                                    progress = Double(preset)
                                    if preset == 100 {
                                        status = .completed
                                        if !hasCompletedDate {
                                            hasCompletedDate = true
                                            completedDate = Date()
                                        }
                                    } else if status == .completed {
                                        status = .inProgress
                                        hasCompletedDate = false
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(Int(progress) == preset ? DS.Palette.accent : .secondary)
                                .frame(minHeight: 44)
                                .accessibilityAddTraits(Int(progress) == preset ? .isSelected : [])
                            }
                        }
                    }

                    Picker("优先级", selection: $priority) {
                        ForEach(WeeklyPriority.allCases, id: \.self) { p in
                            Text(p.label).tag(p)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    Toggle("设定计划完成时间", isOn: $hasPlannedDate)
                    if hasPlannedDate {
                        DatePicker("计划完成时间", selection: $plannedDate, displayedComponents: .date)
                    }
                    Toggle("记录实际完成时间", isOn: $hasCompletedDate)
                    if hasCompletedDate {
                        DatePicker("实际完成时间", selection: $completedDate, displayedComponents: .date)
                    }
                } header: {
                    Text("时间节点")
                } footer: {
                    if hasPlannedDate && hasCompletedDate &&
                        WeeklyPlannerStyle.dateToISO(completedDate) > WeeklyPlannerStyle.dateToISO(plannedDate) {
                        Label("实际完成日晚于计划日，请核对日期。", systemImage: "calendar.badge.exclamationmark")
                            .foregroundStyle(DS.Palette.warning)
                    } else {
                        Text("计划完成日晚于今天的工作，暂不计入计划完成率。")
                    }
                }
            }
            .environment(\.calendar, Calendar.dayMath)
            .environment(\.timeZone, Calendar.dayMath.timeZone)
            .scrollDismissesKeyboard(.interactively)
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .navigationTitle(editing == nil ? "新增\(itemType.shortLabel)" : "编辑工作项")
            .navigationBarTitleDisplayMode(.inline)
            .appList()
            .dutyEditorToolbar(
                id: "weekly.work.save", isSaving: saving,
                disabled: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                cancel: { dismiss() }
            ) {
                Task { await submit() }
            }
            .onAppear {
                if session == nil { session = store.weeklyPlannerSessionEpoch }
                if ownerID.isEmpty, let me = store.weeklyPlannerMe {
                    ownerID = me.userID
                }
            }
            .alert("工作项尚未保存", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("继续编辑", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .sheet(item: $conflict) { latest in
                NavigationStack {
                    List {
                        Section("工作台最新内容") {
                            comparison(title: latest.title, detail: latest.description, week: latest.weekKey,
                                       owner: latest.ownerName ?? store.weeklyPlanner.snapshot.profile(for: latest.ownerID)?.displayName,
                                       status: latest.status, progress: latest.progress, priority: latest.priority,
                                       kind: latest.itemType, planned: latest.plannedDate, completed: latest.completedDate)
                        }
                        Section("我的草稿") {
                            comparison(title: title, detail: detailText, week: weekKey,
                                       owner: effectiveOwner?.displayName, status: status, progress: Int(progress),
                                       priority: priority, kind: itemType,
                                       planned: hasPlannedDate ? WeeklyPlannerStyle.dateToISO(plannedDate) : nil,
                                       completed: hasCompletedDate ? WeeklyPlannerStyle.dateToISO(completedDate) : nil)
                        }
                        Section {
                            Button("已核对，保留草稿继续编辑") {
                                compared = latest
                                conflict = nil
                            }
                            .accessibilityIdentifier("weekly.work.reconcile")
                        } footer: {
                            Text("工作台记录已改变。当前没有提交。再次保存时，草稿中的字段将覆盖核对过的版本。")
                        }
                    }
                    .appList()
                    .navigationTitle("核对两版内容")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("返回") { conflict = nil }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func comparison(title: String, detail: String?, week: String, owner: String?,
                                         status: WeeklyWorkStatus, progress: Int, priority: WeeklyPriority,
                                         kind: WeeklyItemType, planned: String?, completed: String?) -> some View {
        Text(title).font(.headline).textSelection(.enabled)
        if let detail, !detail.isEmpty { Text(detail).textSelection(.enabled) }
        LabeledContent("负责人", value: owner ?? "待核对")
        LabeledContent("归属", value: "\(week) · \(kind.shortLabel) · \(priority.label)")
        LabeledContent("状态", value: "\(status.label) · \(progress)%")
        LabeledContent("计划", value: planned ?? "未填")
        LabeledContent("完成", value: completed ?? "未填")
    }

    @MainActor
    private func submit() async {
        guard !saving else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        guard session == store.weeklyPlannerSessionEpoch else { return }
        saving = true
        defer { saving = false }
        if let initial = compared ?? editing {
            // Best-effort conflict detection on a server without conditional updates.
            // Do not replay an edit after another user changed or deleted the work.
            guard store.weeklyWorkMutationTail[initial.id] == nil else {
                problem = "正在同步该事项的进度。草稿已保留，稍后再保存。"
                return
            }
            let refreshed = await store.refreshWeeklyPlanner(silent: true, force: true)
            guard session == store.weeklyPlannerSessionEpoch, !Task.isCancelled else { return }
            guard refreshed else {
                problem = "暂时无法核对最新版本。草稿保留在此页，网络恢复后请重试。"
                return
            }
            let versions = store.weeklyPlanner.snapshot.works.filter { $0.id == initial.id }
            guard versions.count == 1, let current = versions.first,
                  WeeklyPermissions.canEditWork(me: store.weeklyPlannerMe, work: current) else {
                problem = "工作项已删除或权限发生变化。请回到列表核对。"
                return
            }
            guard current == initial else { conflict = current; return }
        }
        guard let owner = effectiveOwner, let me = store.weeklyPlannerMe,
              me.active, me.approved, !me.deleted else {
            problem = "负责人或账号状态发生变化，请核对后再保存。"
            return
        }
        if owner.userID != me.userID && owner.userID != (compared ?? editing)?.ownerID &&
            !WeeklyPermissions.canAddForOthers(me: me) {
            problem = "当前账号无法变更为这位负责人。"
            return
        }

        let trimmedDesc = detailText.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalProgress = status == .completed ? 100 : Int(progress.rounded())
        let plannedStr = hasPlannedDate ? WeeklyPlannerStyle.dateToISO(plannedDate) : nil
        let completedStr: String? = {
            if hasCompletedDate { return WeeklyPlannerStyle.dateToISO(completedDate) }
            if status == .completed { return WeeklyWeek.todayISO() }
            return nil
        }()

        let payload = WorkBuddyWorkWritePayload(
            ownerID: owner.userID,
            ownerName: owner.displayName,
            groupID: owner.groupID,
            weekKey: weekKey,
            itemType: itemType,
            title: trimmedTitle,
            description: trimmedDesc.isEmpty ? nil : trimmedDesc,
            status: status,
            plannedDate: plannedStr,
            completedDate: completedStr,
            progress: finalProgress,
            priority: priority,
            createdBy: editing?.createdBy ?? store.weeklyPlannerMe?.userID ?? owner.userID
        )
        let ok = await store.saveWeeklyWork(editingID: editing?.id, payload: payload, expected: compared ?? editing)
        if ok {
            Haptics.success()
            dismiss()
        }
    }
}

// MARK: - 从「工作留痕」一键导入本周工作项

struct WeeklyWorkLogImportSheet: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var workLog = WorkLogStore.shared

    let weekKey: String
    @State private var query = ""
    @State private var itemType: WeeklyItemType = .work
    @State private var importingID: UUID?

    private var entries: [WorkLogEntry] {
        let sorted = workLog.entries.sorted { $0.date > $1.date }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Array(sorted.prefix(40)) }
        return sorted.filter { $0.matches(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("导入为类型", selection: $itemType) {
                        Text("工作任务").tag(WeeklyItemType.work)
                        Text("工作计划").tag(WeeklyItemType.plan)
                    }
                    .adaptiveChoiceStyle()
                } footer: {
                    Text("选择任意一条值班工作留痕（文字、录音转写、通话或照片说明），将一键转为 \(weekKey) 的周工作项并同步至云端工作台。")
                }

                if entries.isEmpty {
                    Section {
                        AppEmptyStateCard(
                            icon: "tray",
                            title: "暂无可导入的工作留痕",
                            message: "在「工作留痕」里记一笔、拍照或录音转文字后，可在这里一键转为本周周报。"
                        )
                    }
                } else {
                    Section("最近留痕（\(entries.count) 条）") {
                        ForEach(entries) { entry in
                            let headline = !entry.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? entry.note
                                : (entry.transcript?.isEmpty == false ? entry.transcript! : "\(entry.kind.title)记录")
                            HStack(spacing: DS.Space.s) {
                                IconBadge(icon: entry.kind.symbol, size: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(headline)
                                        .font(DS.Font.callout)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                        if let shift = entry.shift, !shift.isEmpty {
                                            Text("· \(shift)")
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    Task {
                                        importingID = entry.id
                                        let ok = await store.createWeeklyWorkFromWorkLog(
                                            entry, weekKey: weekKey, itemType: itemType
                                        )
                                        importingID = nil
                                        if ok { dismiss() }
                                    }
                                } label: {
                                    if importingID == entry.id {
                                        ProgressView()
                                    } else {
                                        Text("转入")
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(importingID != nil)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索工作留痕说明或转写文字")
            .appList()
            .navigationTitle("从工作留痕导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
