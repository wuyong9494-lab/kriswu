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
            .filter { !$0.deleted && $0.approved }
            .sorted {
                if $0.role.sortRank != $1.role.sortRank { return $0.role.sortRank < $1.role.sortRank }
                return $0.displayName < $1.displayName
            }
    }

    private var canPickOwner: Bool {
        WeeklyPermissions.canAddForOthers(me: store.weeklyPlannerMe) && !activeMembers.isEmpty
    }

    private var effectiveOwner: WeeklyProfile? {
        if !ownerID.isEmpty, let match = activeMembers.first(where: { $0.userID == ownerID }) {
            return match
        }
        return store.weeklyPlannerMe ?? activeMembers.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本属性") {
                    Picker("类型", selection: $itemType) {
                        ForEach(WeeklyItemType.allCases, id: \.self) { t in
                            Text(t.fullLabel).tag(t)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            weekKey = WeeklyWeek.shift(weekKey, by: -1)
                        } label: {
                            Image(systemName: "chevron.left.circle.fill")
                                .font(.title3)
                                .foregroundStyle(DS.Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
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
                        .frame(minWidth: 96)

                        Button {
                            weekKey = WeeklyWeek.shift(weekKey, by: 1)
                        } label: {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.title3)
                                .foregroundStyle(DS.Palette.accent)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("下一周")
                        Spacer(minLength: 0)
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

                Section("工作内容") {
                    TextField("工作标题（必填）", text: $title, axis: .vertical)
                        .lineLimit(1...3)
                    TextField("完成情况 / 进展备注（选填）", text: $detailText, axis: .vertical)
                        .lineLimit(3...8)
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
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: DS.Space.xs)], spacing: DS.Space.xs) {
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
                    Text("计划完成率规则：完成率 = 实际完成（完成时间 ≤ 今天） ÷ 应统计，计划时间晚于今天的不计入。")
                }
            }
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
                if ownerID.isEmpty, let me = store.weeklyPlannerMe {
                    ownerID = me.userID
                }
            }
        }
    }

    @MainActor
    private func submit() async {
        guard !saving else { return }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        guard let owner = effectiveOwner else {
            ToastCenter.shared.show("未找到负责人信息，请先刷新同步", style: .error)
            return
        }
        saving = true
        defer { saving = false }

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
        let ok = await store.saveWeeklyWork(editingID: editing?.id, payload: payload)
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
                    .pickerStyle(.segmented)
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

// MARK: - 连接设置、账号与旧版金山文档入口

struct WeeklyPlannerConnectionSheet: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss

    let weekKey: String
    let onRequestLogin: () -> Void
    let onRequestWebFallback: () -> Void

    @State private var urlDraft = ""
    @State private var reportDraft = ""
    @State private var showingReport = false
    @State private var pushingWeChat = false
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("周报网址", text: $reportDraft)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("weekly.report.address")
                    HStack {
                        Button("保存网址") {
                            if store.updateWeeklyReportURL(reportDraft) {
                                reportDraft = store.weeklyPlanner.reportURL?.absoluteString ?? reportDraft
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("恢复默认") {
                            reportDraft = WeeklyPlannerEndpoint.defaultURLString
                            _ = store.updateWeeklyReportURL(reportDraft)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button {
                        guard WeeklyPlannerEndpoint.reportURL(reportDraft) != nil else {
                            ToastCenter.shared.show("请先核对周报网址", style: .error)
                            return
                        }
                        showingReport = true
                    } label: {
                        Label("在浏览器中打开备用网址", systemImage: "safari")
                    }
                } header: {
                    Text("备用网页 · 不改变原生工作台连接")
                } footer: {
                    if WeeklyPlannerEndpoint.reportURL(reportDraft)?.scheme?.lowercased() == "http" {
                        Text("此网址使用未加密的 HTTP。请在可信网络访问。")
                    }
                }

                Section("WorkBuddy 同步") {
                    LabeledContent("登录状态", value: store.isWeeklyPlannerSignedIn ? "已连接" : "未登录")
                    if let me = store.weeklyPlannerMe {
                        LabeledContent("当前账号", value: "\(me.displayName)（\(me.role.label)）")
                        if let grp = store.weeklyPlanner.snapshot.groupName(for: me.groupID) {
                            LabeledContent("所属分组", value: grp)
                        }
                    }
                    if let sync = store.weeklyPlanner.lastSync {
                        LabeledContent("上次同步", value: sync.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let err = store.weeklyPlanner.lastError, !err.isEmpty {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(DS.Palette.danger)
                    }
                }

                Section {
                    TextField("WorkBuddy 应用链接（含 sharecode）", text: $urlDraft, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(2...4)
                    HStack {
                        Button("保存地址") {
                            _ = store.updateWeeklyPlannerURL(urlDraft)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("恢复默认") {
                            urlDraft = WeeklyPlannerEndpoint.workBuddyURLString
                            _ = store.updateWeeklyPlannerURL(urlDraft)
                        }
                        .buttonStyle(.bordered)
                    }
                } header: {
                    Text("WorkBuddy 同步地址")
                } footer: {
                    Text("此地址只用于原生同步，周报网页单独登录。")
                }

                Section("快捷操作") {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { onRequestLogin() }
                    } label: {
                        Label(store.isWeeklyPlannerSignedIn ? "重新登录 / 刷新会话" : "登录部门周工作台",
                              systemImage: "person.badge.key")
                    }

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { onRequestWebFallback() }
                    } label: {
                        Label("打开 WorkBuddy 网页版", systemImage: "safari")
                    }

                    Button {
                        Task {
                            pushingWeChat = true
                            _ = await store.pushWeeklyPlannerToWeChatIfDue(force: true, weekKey: weekKey)
                            pushingWeChat = false
                        }
                    } label: {
                        HStack {
                            Label("立即推送本周摘要到微信", systemImage: "paperplane")
                            Spacer()
                            if pushingWeChat { ProgressView() }
                        }
                    }
                    .disabled(pushingWeChat)

                    if store.isWeeklyPlannerSignedIn && !AppStore.isDemo {
                        Button(role: .destructive) {
                            confirmSignOut = true
                        } label: {
                            Label("退出工作台登录", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    }
                }
            }
            .appList()
            .navigationTitle("工作台连接与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                urlDraft = store.weeklyPlanner.nativeConnectionURL
                reportDraft = store.weeklyPlanner.reportURL?.absoluteString ?? WeeklyPlannerEndpoint.defaultURLString
            }
            .sheet(isPresented: $showingReport) {
                if let url = WeeklyPlannerEndpoint.reportURL(reportDraft) {
                    WeeklyReportBrowser(url: url).ignoresSafeArea()
                }
            }
            .confirmationDialog("退出部门周工作台登录？", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    Task {
                        await store.signOutWeeklyPlanner()
                        dismiss()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出后将清除本机钥匙串里的会话凭证和缓存，不会影响云端任何数据。")
            }
        }
    }
}
