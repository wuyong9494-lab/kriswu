import SwiftUI

// MARK: - 历史工作查询、22 列 CSV 导出与操作审计日志（对应 WorkBuddy History.tsx）

struct WeeklyHistoryAndLogsView: View {
    enum Mode: String, CaseIterable {
        case history = "历史工作"
        case logs = "操作记录"
    }

    var embedded: Bool = false

    @EnvironmentObject private var store: AppStore
    @State private var mode: Mode = .history
    @State private var selectedGroupID: String = ""
    @State private var selectedOwnerID: String = ""
    @State private var selectedItemType: WeeklyItemType? = nil
    @State private var selectedStatus: WeeklyWorkStatus? = nil
    @State private var query = ""
    @State private var shareFile: WeeklyShareFile?

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var todayISO: String { WeeklyWeek.todayISO() }

    private var allMembers: [WeeklyProfile] {
        snap.profiles.sorted {
            if $0.deleted != $1.deleted { return !$0.deleted }
            if $0.role.sortRank != $1.role.sortRank { return $0.role.sortRank < $1.role.sortRank }
            return $0.displayName < $1.displayName
        }
    }

    private var filteredWorks: [WeeklyWork] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return snap.works.filter { w in
            let effGroup = w.groupID ?? snap.profile(for: w.ownerID)?.groupID ?? ""
            if !selectedGroupID.isEmpty && effGroup != selectedGroupID { return false }
            if !selectedOwnerID.isEmpty && w.ownerID != selectedOwnerID { return false }
            if let selectedItemType, w.itemType != selectedItemType { return false }
            if let selectedStatus, w.status != selectedStatus { return false }
            if !q.isEmpty {
                let hay = [
                    w.title,
                    w.description ?? "",
                    w.meetingNote ?? "",
                    w.weekKey,
                    w.ownerName ?? snap.profile(for: w.ownerID)?.displayName ?? "",
                    snap.groupName(for: effGroup) ?? "",
                ]
                if !hay.contains(where: { $0.localizedCaseInsensitiveContains(q) }) { return false }
            }
            return true
        }
        .sorted {
            if $0.weekKey != $1.weekKey { return $0.weekKey > $1.weekKey }
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.createdAt > $1.createdAt
        }
    }

    private var groupedWeeks: [(weekKey: String, items: [WeeklyWork])] {
        let dict = Dictionary(grouping: filteredWorks, by: \.weekKey)
        return dict.keys.sorted(by: >).map { ($0, dict[$0] ?? []) }
    }

    private var hasActiveFilters: Bool {
        !selectedGroupID.isEmpty || !selectedOwnerID.isEmpty || selectedItemType != nil || selectedStatus != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let listView = List {
            Section {
                HStack(spacing: DS.Space.s) {
                    Picker("视图", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    if embedded {
                        Menu {
                            Button {
                                exportCSV(works: filteredWorks, label: selectedOwnerID.isEmpty ? "筛选结果" : (snap.profile(for: selectedOwnerID)?.displayName ?? "个人"))
                            } label: {
                                Label("导出当前筛选（22 列 CSV）", systemImage: "tablecells")
                            }
                            .disabled(filteredWorks.isEmpty)

                            Button {
                                exportCSV(works: snap.works, label: "部门全量")
                            } label: {
                                Label("导出全部历史（22 列 CSV）", systemImage: "square.and.arrow.up")
                            }
                            .disabled(snap.works.isEmpty)
                        } label: {
                            Label("导出", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(DS.Palette.accentSoft, in: Capsule())
                                .foregroundStyle(DS.Palette.accent)
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
            }

            if embedded {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(mode == .history ? "搜工作内容、人员、分组或周次" : "搜操作人、动作或目标", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除搜索词")
                        }
                    }
                }
            }

            if mode == .history {
                historyContent
            } else {
                logsContent
            }
        }
        .appList()
        .refreshable {
            await store.refreshWeeklyPlannerDetached(silent: false)
        }
        .sheet(item: $shareFile) { file in
            ActivityView(items: [file.url])
        }

        if embedded {
            listView
        } else {
            listView
                .searchable(text: $query, prompt: mode == .history ? "搜工作内容、人员、分组或周次" : "搜操作人、动作或目标")
                .hidesFloatingTabBar()
                .navigationTitle("历史与记录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Menu {
                            Button {
                                exportCSV(works: filteredWorks, label: selectedOwnerID.isEmpty ? "筛选结果" : (snap.profile(for: selectedOwnerID)?.displayName ?? "个人"))
                            } label: {
                                Label("导出当前筛选（22 列 CSV）", systemImage: "tablecells")
                            }
                            .disabled(filteredWorks.isEmpty)

                            Button {
                                exportCSV(works: snap.works, label: "部门全量")
                            } label: {
                                Label("导出全部历史（22 列 CSV）", systemImage: "square.and.arrow.up")
                            }
                            .disabled(snap.works.isEmpty)
                        } label: {
                            Label("导出 CSV", systemImage: "square.and.arrow.up")
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        let kpi = WeeklyPlannerAnalytics.kpi(for: filteredWorks, todayISO: todayISO)

        Section {
            // 分组筛选
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.xs) {
                    filterChip(title: "全部分组", active: selectedGroupID.isEmpty) { selectedGroupID = "" }
                    ForEach(snap.groups) { g in
                        filterChip(title: g.name, active: selectedGroupID == g.idString) { selectedGroupID = g.idString }
                    }
                }
                .padding(.vertical, 2)
            }

            // 类型 + 状态筛选
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.xs) {
                    filterChip(title: "全部类型", active: selectedItemType == nil) { selectedItemType = nil }
                    ForEach(WeeklyItemType.allCases, id: \.self) { t in
                        filterChip(title: t.shortLabel, active: selectedItemType == t) { selectedItemType = t }
                    }
                    Divider().frame(height: 16)
                    filterChip(title: "全部状态", active: selectedStatus == nil) { selectedStatus = nil }
                    ForEach(WeeklyWorkStatus.allCases, id: \.self) { st in
                        filterChip(title: st.label, active: selectedStatus == st) { selectedStatus = st }
                    }
                }
                .padding(.vertical, 2)
            }

            HStack {
                Picker("人员筛选", selection: $selectedOwnerID) {
                    Text("全部人员").tag("")
                    ForEach(allMembers) { m in
                        Text(m.deleted ? "\(m.displayName)（已移出）" : m.displayName).tag(m.userID)
                    }
                }
                .pickerStyle(.menu)

                Spacer()

                if hasActiveFilters {
                    Button("重置筛选") {
                        selectedGroupID = ""
                        selectedOwnerID = ""
                        selectedItemType = nil
                        selectedStatus = nil
                        query = ""
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                }
            }

            HStack(spacing: DS.Space.m) {
                statPill(label: "匹配总数", value: "\(kpi.total)", color: DS.Palette.accent)
                statPill(label: "已完成", value: "\(kpi.done)", color: DS.Palette.success)
                statPill(label: "计划中", value: "\(kpi.planningCount)", color: DS.Palette.info)
                statPill(label: "计划完成率", value: "\(kpi.planCompletionRate)%", color: .indigo)
            }
            .padding(.vertical, 2)
        }

        if groupedWeeks.isEmpty {
            Section {
                AppEmptyStateCard(
                    icon: "clock.arrow.circlepath",
                    title: "没有匹配的历史工作",
                    message: "调整分组、人员、类型、状态或关键词后再试。"
                )
            }
        } else {
            ForEach(groupedWeeks, id: \.weekKey) { section in
                Section {
                    ForEach(section.items) { w in
                        historyRow(w)
                    }
                } header: {
                    let rng = WeeklyWeek.range(of: section.weekKey)?.label
                    Text(rng.map { "\(section.weekKey) · \($0)（\(section.items.count) 项）" } ?? "\(section.weekKey)（\(section.items.count) 项）")
                }
            }
        }
    }

    @ViewBuilder
    private func historyRow(_ w: WeeklyWork) -> some View {
        let owner = w.ownerName ?? snap.profile(for: w.ownerID)?.displayName ?? "未知"
        let grp = snap.groupName(for: w.groupID ?? snap.profile(for: w.ownerID)?.groupID) ?? "未分组"
        let timing = WeeklyPlannerAnalytics.timingLabel(for: w, todayISO: todayISO)
        let dateText = WeeklyPlannerAnalytics.dateDisplayText(for: w)

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: DS.Space.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(owner)
                        .font(DS.Font.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(grp)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 68, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text(w.title)
                        .font(DS.Font.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let desc = w.description, !desc.isEmpty {
                        Text(desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    if let note = w.meetingNote, !note.isEmpty {
                        Label("例会备注：\(note)", systemImage: "text.bubble")
                            .font(.caption)
                            .foregroundStyle(DS.Palette.accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: DS.Space.xs) {
                WeeklyTagPill(text: w.itemType.shortLabel, color: WeeklyPlannerStyle.color(for: w.itemType))
                WeeklyStatusBadge(status: w.status)
                Text("\(w.progress)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("· \(timing)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(dateText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var logsContent: some View {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredLogs = q.isEmpty ? snap.logs : snap.logs.filter { log in
            [log.actorName ?? "", log.action, log.target ?? "", log.detail ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }

        if filteredLogs.isEmpty {
            Section {
                AppEmptyStateCard(icon: "list.bullet.clipboard", title: "暂无操作记录", message: "新增、更新、顺延及组织调整都会自动留痕。")
            }
        } else {
            Section("最近 \(filteredLogs.count) 条审计记录") {
                ForEach(filteredLogs) { log in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(log.actorName ?? "系统")
                                .font(DS.Font.callout)
                            WeeklyTagPill(text: log.action, color: DS.Palette.accent)
                            Spacer()
                            Text(WeeklyPlannerStyle.shortTimestamp(log.createdAt))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let target = log.target, !target.isEmpty {
                            Text(target)
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }
                        if let detail = log.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? DS.Palette.accent : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func statPill(label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(DS.Font.headline.monospacedDigit())
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exportCSV(works: [WeeklyWork], label: String) {
        let csv = WeeklyPlannerFormatter.exportWorksCSV(
            works: works, profiles: snap.profiles, groups: snap.groups, todayISO: todayISO
        )
        let name = "部门周工作台_\(label)_\(todayISO).csv"
        if let url = WeeklyCSVExporter.write(filename: name, content: csv) {
            shareFile = WeeklyShareFile(url: url)
        } else {
            ToastCenter.shared.show("生成 CSV 文件失败", style: .error)
        }
    }
}

// MARK: - 组织与权限管理（对应 WorkBuddy Admin.tsx：全员可看组织架构 + 管理员审批/增删改）

struct WeeklyAdminView: View {
    var embedded: Bool = false

    @EnvironmentObject private var store: AppStore

    @State private var editingGroup: WeeklyGroup?
    @State private var addingGroup = false
    @State private var groupToDelete: WeeklyGroup?
    @State private var editingMember: WeeklyProfile?
    @State private var memberToDelete: WeeklyProfile?

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }
    private var canManage: Bool { WeeklyPermissions.canManageSettings(me: me) }

    private var pendingMembers: [WeeklyProfile] {
        snap.profiles.filter { !$0.deleted && !$0.approved }
    }

    private var activeMembers: [WeeklyProfile] {
        snap.profiles
            .filter { !$0.deleted && $0.approved }
            .sorted {
                if $0.role.sortRank != $1.role.sortRank { return $0.role.sortRank < $1.role.sortRank }
                return $0.displayName < $1.displayName
            }
    }

    private var deletedMembers: [WeeklyProfile] {
        snap.profiles.filter { $0.deleted }
    }

    var body: some View {
        let listContent = List {
            if !canManage {
                Section {
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: "person.badge.shield.checkmark")
                            .foregroundStyle(DS.Palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前角色：\(me?.role.label ?? "未建档")（只读查看组织架构）")
                                .font(DS.Font.callout)
                            Text("分组调整、角色授权与新成员审批由管理员 / 主任 / 副主任操作。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            // 1. 待审批成员（管理员可见）
            if canManage && !pendingMembers.isEmpty {
                Section {
                    ForEach(pendingMembers) { p in
                        HStack(spacing: DS.Space.s) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.displayName)
                                    .font(DS.Font.callout)
                                Text("申请加入：\(snap.groupName(for: p.groupID) ?? "未选择分组")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("拒绝", role: .destructive) {
                                Task { await store.approveWeeklyMember(p, pass: false) }
                            }
                            .buttonStyle(.bordered)
                            .font(.caption.weight(.semibold))

                            Button("批准") {
                                Task { await store.approveWeeklyMember(p, pass: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DS.Palette.success)
                            .font(.caption.weight(.semibold))
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Label("待审批新成员（\(pendingMembers.count)）", systemImage: "person.badge.clock")
                        .foregroundStyle(DS.Palette.warning)
                }
            }

            // 2. 分组架构（全员可见，管理员可增删改）
            Section {
                ForEach(snap.groups) { g in
                    let count = activeMembers.filter { $0.groupID == g.idString }.count
                    HStack(spacing: DS.Space.s) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.name)
                                .font(DS.Font.callout)
                            if let desc = g.description, !desc.isEmpty {
                                Text(desc)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("\(count) 人")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if canManage {
                            Button {
                                editingGroup = g
                            } label: {
                                Image(systemName: "pencil.circle")
                                    .font(.title3)
                                    .foregroundStyle(DS.Palette.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑分组\(g.name)")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if canManage {
                            Button(role: .destructive) {
                                groupToDelete = g
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }

                if canManage {
                    Button {
                        addingGroup = true
                    } label: {
                        Label("新建分组", systemImage: "plus.circle.fill")
                    }
                }
            } header: {
                Text("部门分组（\(snap.groups.count)）")
            }

            // 3. 在职成员（全员可见，管理员可编辑与移出）
            Section {
                ForEach(activeMembers) { member in
                    let isSelf = member.userID == me?.userID
                    let groupName = snap.groupName(for: member.groupID) ?? "未分组"
                    let managedLabel = WeeklyPermissions.managedGroupsLabel(for: member, groups: snap.groups)

                    Group {
                        if canManage {
                            Button {
                                editingMember = member
                            } label: {
                                memberRowBody(member: member, isSelf: isSelf, groupName: groupName, managedLabel: managedLabel, showChevron: true)
                            }
                        } else {
                            memberRowBody(member: member, isSelf: isSelf, groupName: groupName, managedLabel: managedLabel, showChevron: false)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if canManage && WeeklyPermissions.canRemoveMember(me: me) && !isSelf {
                            Button(role: .destructive) {
                                memberToDelete = member
                            } label: {
                                Label("移出", systemImage: "person.badge.minus")
                            }
                        }
                    }
                }
            } header: {
                Text("在职成员（\(activeMembers.count)）")
            } footer: {
                if canManage {
                    Text("点击成员可修改姓名、职务、所属分组及分管分组；管理员/主任左滑可软删除移出，历史工作记录完整保留。")
                }
            }

            // 4. 已移出成员（管理员可见）
            if canManage && !deletedMembers.isEmpty {
                Section("已移出成员（\(deletedMembers.count)）") {
                    ForEach(deletedMembers) { member in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.displayName)
                                    .font(DS.Font.callout)
                                    .foregroundStyle(.secondary)
                                Text(member.role.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("恢复") {
                                Task { await store.restoreWeeklyMember(member) }
                            }
                            .buttonStyle(.bordered)
                            .font(.caption.weight(.semibold))
                        }
                    }
                }
            }
        }
        .appList()
        .refreshable {
            await store.refreshWeeklyPlannerDetached(silent: false)
        }
        .sheet(isPresented: $addingGroup) {
            WeeklyGroupEditorSheet(group: nil)
        }
        .sheet(item: $editingGroup) { grp in
            WeeklyGroupEditorSheet(group: grp)
        }
        .sheet(item: $editingMember) { member in
            WeeklyMemberEditorSheet(member: member)
        }
        .confirmationDialog("删除分组「\(groupToDelete?.name ?? "")」？",
                            isPresented: Binding(get: { groupToDelete != nil }, set: { if !$0 { groupToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("确认删除", role: .destructive) {
                if let g = groupToDelete {
                    groupToDelete = nil
                    Task { await store.deleteWeeklyGroup(g) }
                }
            }
            Button("取消", role: .cancel) { groupToDelete = nil }
        } message: {
            Text("该分组下的成员与历史工作不会被删除，分组归属将置空。")
        }
        .confirmationDialog("移出成员「\(memberToDelete?.displayName ?? "")」？",
                            isPresented: Binding(get: { memberToDelete != nil }, set: { if !$0 { memberToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("确认移出", role: .destructive) {
                if let m = memberToDelete {
                    memberToDelete = nil
                    Task { await store.deleteWeeklyMember(m) }
                }
            }
            Button("取消", role: .cancel) { memberToDelete = nil }
        } message: {
            Text("移出后该成员的历史周报仍完整保留，随时可在下方「已移出成员」中恢复。")
        }

        if embedded {
            listContent
        } else {
            listContent
                .hidesFloatingTabBar()
                .navigationTitle("组织与权限")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func memberRowBody(member: WeeklyProfile, isSelf: Bool, groupName: String,
                               managedLabel: String, showChevron: Bool) -> some View {
        HStack(spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(member.displayName)
                        .font(DS.Font.callout)
                        .foregroundStyle(.primary)
                    if isSelf {
                        WeeklyTagPill(text: "我", color: DS.Palette.accent)
                    }
                    WeeklyTagPill(text: member.role.label, color: WeeklyPlannerStyle.color(for: member.role))
                }
                Text("所属：\(groupName)" + (managedLabel != "—" ? " · 分管：\(managedLabel)" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct WeeklyGroupEditorSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let group: WeeklyGroup?
    @State private var name: String
    @State private var desc: String
    @State private var saving = false

    init(group: WeeklyGroup?) {
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _desc = State(initialValue: group?.description ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("分组信息") {
                    TextField("分组名称（必填）", text: $name)
                    TextField("职责说明（选填）", text: $desc, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle(group == nil ? "新建分组" : "编辑分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") {
                        Task {
                            saving = true
                            let trimmedDesc = desc.trimmingCharacters(in: .whitespacesAndNewlines)
                            let ok: Bool
                            if let group {
                                ok = await store.updateWeeklyGroup(group, name: name, description: trimmedDesc.isEmpty ? nil : trimmedDesc)
                            } else {
                                ok = await store.addWeeklyGroup(name: name, description: trimmedDesc.isEmpty ? nil : trimmedDesc)
                            }
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .bold()
                    .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct WeeklyMemberEditorSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let member: WeeklyProfile
    @State private var displayName: String
    @State private var role: WeeklyRole
    @State private var groupID: String
    @State private var managedGroupIDs: Set<String>
    @State private var saving = false

    init(member: WeeklyProfile) {
        self.member = member
        _displayName = State(initialValue: member.displayName)
        _role = State(initialValue: member.role)
        _groupID = State(initialValue: member.groupID ?? "")
        _managedGroupIDs = State(initialValue: Set(member.managedGroupIDs))
    }

    var body: some View {
        let groups = store.weeklyPlanner.snapshot.groups
        NavigationStack {
            Form {
                Section("成员信息") {
                    TextField("姓名", text: $displayName)
                    Picker("角色职务", selection: $role) {
                        ForEach(WeeklyRole.allCases, id: \.self) { r in
                            Text(r.label).tag(r)
                        }
                    }
                    Picker("所属分组", selection: $groupID) {
                        Text("未分组").tag("")
                        ForEach(groups) { g in
                            Text(g.name).tag(g.idString)
                        }
                    }
                }

                if role == .director || role == .leader || role == .chief {
                    Section {
                        ForEach(groups) { g in
                            let selected = managedGroupIDs.contains(g.idString)
                            Button {
                                if selected { managedGroupIDs.remove(g.idString) } else { managedGroupIDs.insert(g.idString) }
                            } label: {
                                HStack {
                                    Text(g.name).foregroundStyle(.primary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(DS.Palette.accent)
                                            .fontWeight(.semibold)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("额外分管分组（多选）")
                    } footer: {
                        Text("主任未勾选项时默认管理全部分组；副主任 / 组长可勾选具体分管的小组。")
                    }
                }
            }
            .navigationTitle("编辑成员权限")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "保存中…" : "保存") {
                        Task {
                            saving = true
                            let orderedManaged = groups.map(\.idString).filter { managedGroupIDs.contains($0) }
                            let ok = await store.updateWeeklyMember(
                                member,
                                displayName: displayName,
                                role: role,
                                groupID: groupID.isEmpty ? nil : groupID,
                                managedGroupIDs: orderedManaged
                            )
                            saving = false
                            if ok { dismiss() }
                        }
                    }
                    .bold()
                    .disabled(saving || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
