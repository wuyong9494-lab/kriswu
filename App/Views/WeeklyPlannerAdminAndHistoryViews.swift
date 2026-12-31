import SwiftUI

// MARK: - 历史工作查询、22 列 CSV 导出与操作审计日志（对应 WorkBuddy History.tsx）

struct WeeklyHistoryAndLogsView: View {
    enum Mode: String, CaseIterable {
        case history = "历史工作"
        case logs = "操作记录"
    }

    var embedded: Bool = false
    var onEditWork: ((WeeklyWork) -> Void)? = nil

    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @State private var mode: Mode = .history
    @State private var selectedGroupID: String = ""
    @State private var selectedOwnerID: String = ""
    @State private var selectedItemType: WeeklyItemType? = nil
    @State private var selectedStatus: WeeklyWorkStatus? = nil
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var selectedMonth = ""
    @State private var query = ""
    @State private var logQuery = ""
    private var activeQuery: Binding<String> { mode == .history ? $query : $logQuery }
    private var stacked: Bool { textSize >= .xLarge }

    // Work belongs to a week, not necessarily to a delivery date.
    // Index each distinct week once; a cross-month week is visible in both months.
    private var monthsByWeek: [String: Set<String>] {
        var index: [String: Set<String>] = [:]
        for key in Set(snap.works.map(\.weekKey)) {
            guard let range = WeeklyWeek.range(of: key),
                  WeeklyWeek.weekKey(ofISO: range.start) == key else { continue }
            index[key] = [String(range.start.prefix(7)), String(range.end.prefix(7))]
        }
        return index
    }

    private func resetFilters() {
        selectedMonth = ""
        selectedGroupID = ""
        selectedOwnerID = ""
        selectedItemType = nil
        selectedStatus = nil
        query = ""
    }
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

    // Keep historical owners selectable even when the current directory no
    // longer contains their profile. Only use names actually stored on work.
    private var historicalOwners: [(id: String, name: String)] {
        let known = Set(snap.profiles.map(\.userID))
        var names: [String: Set<String>] = [:]
        for work in snap.works where !work.ownerID.isEmpty && !known.contains(work.ownerID) {
            guard let name = work.ownerName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { continue }
            names[work.ownerID, default: []].insert(name)
        }
        var owners: [(id: String, name: String)] = []
        for (id, entries) in names {
            owners.append((id, entries.sorted().joined(separator: " / ")))
        }
        owners.sort { lhs, rhs in
            if lhs.name == rhs.name { return lhs.id < rhs.id }
            return lhs.name < rhs.name
        }
        return owners
    }

    private func filteredWorks(_ index: [String: Set<String>]) -> [WeeklyWork] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let weeks: Set<String>? = selectedMonth.isEmpty ? nil :
            Set(index.filter { $0.value.contains(selectedMonth) }.keys)
        return snap.works.filter { w in
            if let weeks, !weeks.contains(w.weekKey) { return false }
            let effGroup = w.groupID ?? snap.profile(for: w.ownerID)?.groupID ?? ""
            if !selectedGroupID.isEmpty && effGroup != selectedGroupID { return false }
            if !selectedOwnerID.isEmpty && w.ownerID != selectedOwnerID { return false }
            if let selectedItemType, w.itemType != selectedItemType { return false }
            if let selectedStatus, w.status != selectedStatus { return false }
            if !q.isEmpty {
                let hay: [String] = [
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

    private func groupedWeeks(_ filteredWorks: [WeeklyWork]) -> [(weekKey: String, items: [WeeklyWork])] {
        let dict = Dictionary(grouping: filteredWorks, by: \.weekKey)
        return dict.keys.sorted(by: >).map { ($0, dict[$0] ?? []) }
    }

    private var hasActiveFilters: Bool {
        !selectedMonth.isEmpty || !selectedGroupID.isEmpty || !selectedOwnerID.isEmpty || selectedItemType != nil || selectedStatus != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func exportMenu(matches: [WeeklyWork]) -> some View {
        Menu {
            Button {
                let label = selectedOwnerID.isEmpty ? "筛选结果" : (snap.profile(for: selectedOwnerID)?.displayName ?? "个人")
                exportCSV(works: matches, label: label)
            } label: {
                Label("导出匹配的 \(matches.count) 项工作（22 列 CSV）", systemImage: "tablecells")
            }
            .disabled(matches.isEmpty)
            Button {
                exportCSV(works: snap.works, label: "部门全量")
            } label: {
                Label("导出全部历史（22 列 CSV）", systemImage: "square.and.arrow.up")
            }
            .disabled(snap.works.isEmpty)
        } label: {
            Label(embedded ? "导出" : "导出 CSV", systemImage: "square.and.arrow.up")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
        }
    }

    var body: some View {
        let index = monthsByWeek
        let matches = filteredWorks(index)
        let listView = List {
            Section {
                let modes = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
                    : AnyLayout(HStackLayout(spacing: DS.Space.s))
                modes {
                    Picker("视图", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .adaptiveChoiceStyle()

                    if embedded { exportMenu(matches: matches) }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
            }

            if embedded {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(mode == .history ? "搜工作内容、人员、分组或周次" : "搜操作人、动作或目标", text: activeQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .accessibilityIdentifier(mode == .history ? "weekly.history.query" : "weekly.logs.query")
                        if !activeQuery.wrappedValue.isEmpty {
                            Button {
                                activeQuery.wrappedValue = ""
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
                historyContent(matches: matches, index: index)
            } else {
                logsContent
            }
        }
        .appList()
        .scrollDismissesKeyboard(.interactively)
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
                .searchable(text: activeQuery, prompt: mode == .history ? "搜工作内容、人员、分组或周次" : "搜操作人、动作或目标")
                .hidesFloatingTabBar()
                .navigationTitle("历史与记录")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        exportMenu(matches: matches)
                    }
                }
        }
    }

    @ViewBuilder
    private func historyContent(matches: [WeeklyWork], index: [String: Set<String>]) -> some View {
        let weeks = groupedWeeks(matches)
        let kpi = WeeklyPlannerAnalytics.kpi(for: matches, todayISO: todayISO)
        let months = Set(index.values.flatMap { $0 }).sorted(by: >)

        Section {
            Picker("工作月份", selection: $selectedMonth) {
                Text("全部月份").tag("")
                ForEach(months, id: \.self) { month in Text(month).tag(month) }
                if !selectedMonth.isEmpty && !months.contains(selectedMonth) {
                    Text(selectedMonth + "（暂无记录）").tag(selectedMonth)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("weekly.history.month")
            Picker("负责人", selection: $selectedOwnerID) {
                Text("全部人员").tag("")
                ForEach(allMembers) { m in
                    let suffix: String? = m.deleted ? "已移出" : snap.groupName(for: m.groupID)
                    Text(m.displayName + (suffix.map { "（" + $0 + "）" } ?? "")).tag(m.userID)
                }
                ForEach(historicalOwners, id: \.id) { owner in
                    Text(owner.name + "（历史记录）").tag(owner.id)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("weekly.history.owner")
            if !selectedMonth.isEmpty {
                Text("按工作周筛选，跨月周在两个月均可查看。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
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

            if hasActiveFilters {
                Button("重置筛选", action: resetFilters)
                    .accessibilityIdentifier("weekly.history.reset")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: stacked ? 126 : 72), spacing: DS.Space.s)],
                      alignment: .leading, spacing: DS.Space.s) {
                statPill(label: "匹配总数", value: "\(kpi.total)", color: DS.Palette.accent)
                statPill(label: "已完成", value: "\(kpi.done)", color: DS.Palette.success)
                statPill(label: "计划中", value: "\(kpi.planningCount)", color: DS.Palette.info)
                statPill(label: "计划完成率", value: kpi.dueCount > 0 ? "\(kpi.planCompletionRate)%" : "—",
                         color: kpi.dueCount > 0 ? DS.Palette.accent : DS.Palette.textSecondary)
            }
            .padding(.vertical, 2)
        }

        if weeks.isEmpty {
            Section {
                AppEmptyStateCard(
                    icon: "clock.arrow.circlepath",
                    title: "没有匹配的历史工作",
                    message: "检查月份、负责人或关键词，也可重置筛选。"
                )
            }
        } else {
            ForEach(weeks, id: \.weekKey) { section in
                Section {
                    ForEach(section.items) { w in
                        if let onEditWork, WeeklyPermissions.canEditWork(me: store.weeklyPlannerMe, work: w) {
                            Button {
                                onEditWork(w)
                            } label: {
                                historyRow(w, editable: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            historyRow(w, editable: false)
                        }
                    }
                } header: {
                    let rng = WeeklyWeek.range(of: section.weekKey)?.label
                    Text(rng.map { "\(section.weekKey) · \($0)（\(section.items.count) 项）" } ?? "\(section.weekKey)（\(section.items.count) 项）")
                }
            }
        }
    }

    @ViewBuilder
    private func historyRow(_ w: WeeklyWork, editable: Bool = false) -> some View {
        let owner = w.ownerName ?? snap.profile(for: w.ownerID)?.displayName ?? "未知"
        let grp = snap.groupName(for: w.groupID ?? snap.profile(for: w.ownerID)?.groupID) ?? "未分组"
        let timing = WeeklyPlannerAnalytics.timingLabel(for: w, todayISO: todayISO)
        let dateText = WeeklyPlannerAnalytics.dateDisplayText(for: w)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.xs))

        VStack(alignment: .leading, spacing: 6) {
            layout {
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

            layout {
                WeeklyTagPill(text: w.itemType.shortLabel, color: WeeklyPlannerStyle.color(for: w.itemType))
                WeeklyStatusBadge(status: w.status)
                Text("\(w.progress)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("· \(timing)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(stacked ? nil : 1)
                if !stacked { Spacer(minLength: 4) }
                Text(dateText)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if editable {
                    Image(systemName: "pencil")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var logsContent: some View {
        let q = logQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredLogs = q.isEmpty ? snap.logs : snap.logs.filter { log in
            [log.actorName ?? "", log.action, log.target ?? "", log.detail ?? ""]
                .contains { $0.localizedCaseInsensitiveContains(q) }
        }

        if filteredLogs.isEmpty {
            Section {
                AppEmptyStateCard(icon: "list.bullet.clipboard",
                                  title: q.isEmpty ? "暂无操作记录" : "没有匹配的操作记录",
                                  message: q.isEmpty ? "下拉刷新以获取最新记录。" : "可按操作人、动作或目标重新查找。")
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
                .background(active ? DS.Palette.accentSoft : DS.Palette.surfaceSunken, in: Capsule())
                .foregroundStyle(active ? DS.Palette.accent : DS.Palette.textPrimary)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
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
    var onOpenGroupWorks: ((WeeklyGroup) -> Void)? = nil
    var onOpenMemberWorks: ((WeeklyProfile) -> Void)? = nil
    var onAddWorkForMember: ((WeeklyProfile) -> Void)? = nil
    var onEditWork: ((WeeklyWork) -> Void)? = nil

    @EnvironmentObject private var store: WeeklyPlannerWorkspace

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var memberQuery = ""
    private var nameFilter: String { memberQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matchedMembers: [WeeklyProfile] {
        let filter = nameFilter
        guard !filter.isEmpty else { return activeMembers }
        return activeMembers.filter { person in
            [person.displayName, person.role.label, snap.groupName(for: person.groupID) ?? "未分组"]
                .contains { $0.localizedStandardContains(filter) }
        }
    }

    private var memberSearch: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("查找在职成员、职务或分组", text: $memberQuery)
                .autocorrectionDisabled()
                .accessibilityIdentifier("weekly.organization.search")
            if !memberQuery.isEmpty {
                Button { memberQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("清除成员搜索")
            }
        }.frame(minHeight: 44)
    }

    @State private var expandedGroupIDs: Set<String> = []
    @State private var editingGroup: WeeklyGroup?
    @State private var addingGroup = false
    @State private var groupToDelete: WeeklyGroup?
    @State private var inspectingMember: WeeklyProfile?
    @State private var editingMember: WeeklyProfile?
    @State private var memberToDelete: WeeklyProfile?
    @State private var membershipDecision: WeeklyProfile?
    @State private var membershipBusy = false
    @State private var localEditingWork: WeeklyWork?
    @State private var localAddingWorkForMember: WeeklyProfile?

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }
    private var canManage: Bool { WeeklyPermissions.canManageSettings(me: me) }
    private var canApprove: Bool { canManage && (!store.isSatOps || WeeklyPermissions.canRemoveMember(me: me)) }
    private var isPrivilegedOwner: Bool { WeeklyPermissions.isPrivilegedOwner(me) }
    private var currentWeekKey: String { WeeklyWeek.weekKey(of: Date()) }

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

    private var unassignedMembers: [WeeklyProfile] {
        let validGroupIDs = Set(snap.groups.map(\.idString))
        return activeMembers.filter { m in
            guard let gid = m.groupID, !gid.isEmpty else { return true }
            return !validGroupIDs.contains(gid)
        }
    }

    private var deletedMembers: [WeeklyProfile] {
        snap.profiles.filter { $0.deleted }
    }

    private var allExpandableGroupKeys: [String] {
        snap.groups.map(\.idString) + (unassignedMembers.isEmpty ? [] : ["__unassigned__"])
    }

    private func members(in group: WeeklyGroup) -> [WeeklyProfile] {
        activeMembers.filter { $0.groupID == group.idString }
    }

    private func supervisors(of group: WeeklyGroup) -> [WeeklyProfile] {
        activeMembers.filter { $0.groupID != group.idString && $0.managedGroupIDs.contains(group.idString) }
    }

    private func workCountThisWeek(for member: WeeklyProfile) -> Int {
        snap.works.filter { $0.ownerID == member.userID && $0.weekKey == currentWeekKey }.count
    }

    private func decide(_ member: WeeklyProfile, approve: Bool) {
        guard !membershipBusy, !store.isSyncingWeeklyPlanner, canApprove,
              pendingMembers.filter({ $0.userID == member.userID }) == [member] else {
            ToastCenter.shared.show("申请或权限已变化，请刷新后重新核对。", style: .warning)
            return
        }
        membershipBusy = true
        Task { @MainActor in
            defer { membershipBusy = false }
            guard canApprove, pendingMembers.contains(member) else { return }
            _ = await store.approveWeeklyMember(member, pass: approve)
        }
    }

    private func toggleGroup(_ key: String) {
        withAnimation(DS.Motion.snappy) {
            if expandedGroupIDs.contains(key) {
                expandedGroupIDs.remove(key)
            } else {
                expandedGroupIDs.insert(key)
            }
        }
    }

    var body: some View {
        let listContent = List {
            if isPrivilegedOwner && me?.role == .member {
                Section {
                    HStack(alignment: .top, spacing: DS.Space.s) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(DS.Palette.accent)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(me?.displayName ?? "当前账号") · 可编辑全员工作")
                                .font(DS.Font.callout.weight(.semibold))
                            Text("同步提示权限不足时，请联系部门管理员核对账号权限。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else if !canManage {
                Section {
                    HStack(spacing: DS.Space.s) {
                        Image(systemName: "person.badge.shield.checkmark")
                            .foregroundStyle(DS.Palette.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前角色：\(me?.role.label ?? "未建档")（只读查看组织架构）")
                                .font(DS.Font.callout)
                            Text("可查找成员和查看分组。组织变更请联系管理员。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section { memberSearch }
            // 1. 待审批成员（管理员可见）
            if nameFilter.isEmpty && canApprove && !pendingMembers.isEmpty {
                Section {
                    ForEach(pendingMembers) { p in
                        let stacked = textSize >= .xLarge
                        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.s))
                            : AnyLayout(HStackLayout(spacing: DS.Space.s))
                        layout {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(p.displayName)
                                    .font(DS.Font.callout)
                                Text("申请加入：\(snap.groupName(for: p.groupID) ?? "未选择分组")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !stacked { Spacer() }
                            Button("核对申请") { membershipDecision = p }
                                .buttonStyle(.bordered)
                                .disabled(membershipBusy || store.isSyncingWeeklyPlanner)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Label("待审批新成员（\(pendingMembers.count)）", systemImage: "person.badge.clock")
                        .foregroundStyle(DS.Palette.warning)
                }
            }

            // 2. 部门分组（点击每个组即可展开查看组内全部人员与分管领导；管理员可增删改）
            if nameFilter.isEmpty {
                Section {
                    ForEach(snap.groups) { g in
                        let groupMembers = members(in: g)
                        let groupSupervisors = supervisors(of: g)
                        let isExpanded = expandedGroupIDs.contains(g.idString)

                        HStack(spacing: DS.Space.s) {
                            Button {
                                Haptics.select()
                                toggleGroup(g.idString)
                            } label: {
                                HStack(spacing: DS.Space.s) {
                                    Image(systemName: isExpanded ? "chevron.down.circle.fill" : "chevron.right.circle")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(isExpanded ? DS.Palette.accent : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(g.name)
                                            .font(DS.Font.callout.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        if let desc = g.description, !desc.isEmpty {
                                            Text(desc)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    Text("\(groupMembers.count) 人")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(isExpanded ? DS.Palette.accent : .secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("weekly.org.group.\(g.idString)")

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

                        if isExpanded {
                            if !groupSupervisors.isEmpty {
                                ForEach(groupSupervisors) { sup in
                                    expandedGroupMemberRow(
                                        member: sup,
                                        badgeText: "分管本组",
                                        badgeColor: DS.Palette.warning
                                    )
                                }
                            }
                            if groupMembers.isEmpty {
                                Text("该分组暂无在职成员")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 26)
                            } else {
                                ForEach(groupMembers) { member in
                                    expandedGroupMemberRow(member: member, badgeText: nil, badgeColor: nil)
                                }
                            }
                            if let onOpenGroupWorks {
                                Button {
                                    onOpenGroupWorks(g)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "list.bullet.rectangle")
                                            .font(.caption.weight(.semibold))
                                        Text("查看「\(g.name)」全组工作")
                                            .font(.caption.weight(.semibold))
                                        Spacer()
                                        Image(systemName: "arrow.right")
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(DS.Palette.accent)
                                    .padding(.leading, 26)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !unassignedMembers.isEmpty {
                        let isExpanded = expandedGroupIDs.contains("__unassigned__")
                        Button {
                            Haptics.select()
                            toggleGroup("__unassigned__")
                        } label: {
                            HStack(spacing: DS.Space.s) {
                                Image(systemName: isExpanded ? "chevron.down.circle.fill" : "chevron.right.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isExpanded ? DS.Palette.accent : .secondary)
                                Text("未分组")
                                    .font(DS.Font.callout.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(unassignedMembers.count) 人")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            ForEach(unassignedMembers) { member in
                                expandedGroupMemberRow(member: member, badgeText: nil, badgeColor: nil)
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
                    HStack {
                        Text("部门分组（\(snap.groups.count)）")
                        Spacer()
                        if !allExpandableGroupKeys.isEmpty {
                            let allOpen = allExpandableGroupKeys.allSatisfy { expandedGroupIDs.contains($0) }
                            Button(allOpen ? "全部收起" : "全部展开") {
                                withAnimation(DS.Motion.snappy) {
                                    expandedGroupIDs = allOpen ? [] : Set(allExpandableGroupKeys)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                } footer: {
                    Text("展开分组查看成员和工作记录。")
                }
            }

            // 3. 在职成员（全员可见，点击查看成员工作与修改权限；管理员可编辑与移出）
            Section {
                if matchedMembers.isEmpty {
                    Text(nameFilter.isEmpty ? "暂无在职成员" : "没有匹配的在职成员")
                        .foregroundStyle(.secondary)
                }
                ForEach(matchedMembers) { member in
                    let isSelf = member.userID == me?.userID
                    let groupName = snap.groupName(for: member.groupID) ?? "未分组"
                    let managedLabel = WeeklyPermissions.managedGroupsLabel(for: member, groups: snap.groups)

                    HStack(spacing: DS.Space.xs) {
                        Button {
                            inspectingMember = member
                        } label: {
                            memberRowBody(member: member, isSelf: isSelf, groupName: groupName,
                                          managedLabel: managedLabel, showChevron: true)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if canManage {
                            Button {
                                editingMember = member
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.subheadline)
                                    .foregroundStyle(DS.Palette.accent)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑成员\(member.displayName)权限")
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
                Text(nameFilter.isEmpty ? "在职成员（\(activeMembers.count)）" : "找到 \(matchedMembers.count) 位在职成员")
            } footer: {
                if canManage {
                    Text("点右侧图标调整职务与分组。移出成员后仍保留历史工作。")
                }
            }

            // 4. 已移出成员（管理员可见）
            if nameFilter.isEmpty && canApprove && !deletedMembers.isEmpty {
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
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("核对加入申请", isPresented: Binding(
            get: { membershipDecision != nil }, set: { if !$0 { membershipDecision = nil } }
        ), titleVisibility: .visible, presenting: membershipDecision) { member in
            Button("批准加入") { decide(member, approve: true) }
            Button("拒绝申请", role: .destructive) { decide(member, approve: false) }
            Button("取消", role: .cancel) {}
        } message: { member in
            Text("\(member.displayName) · \(snap.groupName(for: member.groupID) ?? "未选择分组") · \(member.role.label)")
        }
        .sheet(isPresented: $addingGroup) {
            WeeklyGroupEditorSheet(group: nil)
        }
        .sheet(item: $editingGroup) { grp in
            WeeklyGroupEditorSheet(group: grp)
        }
        .sheet(item: $inspectingMember) { member in
            WeeklyMemberDetailSheet(
                member: member,
                onEditProfile: canManage ? {
                    inspectingMember = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        editingMember = member
                    }
                } : nil,
                onEditWork: { work in
                    inspectingMember = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        if let onEditWork {
                            onEditWork(work)
                        } else {
                            localEditingWork = work
                        }
                    }
                },
                onAddWork: WeeklyPermissions.canAddForOthers(me: me) ? {
                    inspectingMember = nil
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        if let onAddWorkForMember {
                            onAddWorkForMember(member)
                        } else {
                            localAddingWorkForMember = member
                        }
                    }
                } : nil,
                onOpenInDepartment: onOpenMemberWorks.map { open in
                    {
                        inspectingMember = nil
                        open(member)
                    }
                }
            )
        }
        .sheet(item: $editingMember) { member in
            WeeklyMemberEditorSheet(member: member)
        }
        .sheet(item: $localEditingWork) { work in
            WeeklyWorkEditorSheet(
                editing: work,
                defaultWeekKey: work.weekKey,
                defaultItemType: work.itemType,
                defaultOwnerID: work.ownerID
            )
        }
        .sheet(item: $localAddingWorkForMember) { member in
            WeeklyWorkEditorSheet(
                editing: nil,
                defaultWeekKey: currentWeekKey,
                defaultItemType: .work,
                defaultOwnerID: member.userID
            )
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
    private func expandedGroupMemberRow(member: WeeklyProfile, badgeText: String?, badgeColor: Color?) -> some View {
        let isSelf = member.userID == me?.userID
        let weekCount = workCountThisWeek(for: member)
        Button {
            inspectingMember = member
        } label: {
            HStack(spacing: DS.Space.xs) {
                Circle()
                    .fill(WeeklyPlannerStyle.color(for: member.role).opacity(0.2))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Text(String(member.displayName.prefix(1)))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(WeeklyPlannerStyle.color(for: member.role))
                    }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(member.displayName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        if isSelf {
                            WeeklyTagPill(text: "我", color: DS.Palette.accent)
                        }
                        WeeklyTagPill(text: member.role.label, color: WeeklyPlannerStyle.color(for: member.role))
                        if let badgeText, let badgeColor {
                            WeeklyTagPill(text: badgeText, color: badgeColor)
                        }
                    }
                    if let subGroup = snap.groupName(for: member.groupID), badgeText != nil {
                        Text("所属：\(subGroup)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if weekCount > 0 {
                    Text("本周 \(weekCount) 项")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, 18)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

/// 成员详情与工作面板：从「组织」点击任意组内人员后弹出，展示该成员近期各周工作并支持直接编辑、代录与调整角色分组。
private struct WeeklyMemberDetailSheet: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss

    let member: WeeklyProfile
    var onEditProfile: (() -> Void)?
    var onEditWork: ((WeeklyWork) -> Void)?
    var onAddWork: (() -> Void)?
    var onOpenInDepartment: (() -> Void)?

    private var snap: WeeklyPlannerSnapshot { store.weeklyPlanner.snapshot }
    private var me: WeeklyProfile? { store.weeklyPlannerMe }
    private var todayISO: String { WeeklyWeek.todayISO() }

    @Environment(\.dynamicTypeSize) private var textSize
    @State private var workQuery = ""
    private var memberWorksByWeek: [(weekKey: String, items: [WeeklyWork])] {
        let filter = workQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let owned = snap.works.filter { work in
            guard work.ownerID == member.userID else { return false }
            return filter.isEmpty || [work.title, work.description ?? "", work.meetingNote ?? "", work.weekKey]
                .contains { $0.localizedStandardContains(filter) }
        }
        let grouped = Dictionary(grouping: owned, by: \.weekKey)
        return grouped.keys.sorted(by: >).map { wk in
            let sorted = (grouped[wk] ?? []).sorted { $0.id > $1.id }
            return (wk, sorted)
        }
    }

    var body: some View {
        let groupName = snap.groupName(for: member.groupID) ?? "未分组"
        let managed = WeeklyPermissions.managedGroupsLabel(for: member, groups: snap.groups)
        let weeks = memberWorksByWeek

        NavigationStack {
            List {
                Section {
                    HStack(spacing: DS.Space.s) {
                        Circle()
                            .fill(WeeklyPlannerStyle.color(for: member.role).opacity(0.18))
                            .frame(width: 44, height: 44)
                            .overlay {
                                Text(String(member.displayName.prefix(1)))
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(WeeklyPlannerStyle.color(for: member.role))
                            }
                        VStack(alignment: .leading, spacing: 4) {
                            AppActionRow {
                                Text(member.displayName)
                                    .font(DS.Font.headline)
                                WeeklyTagPill(text: member.role.label, color: WeeklyPlannerStyle.color(for: member.role))
                            }
                            Text("所属：\(groupName)" + (managed != "—" ? " · 分管：\(managed)" : ""))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)

                    if onAddWork != nil || onEditProfile != nil || onOpenInDepartment != nil {
                        AppActionRow {
                            if let onAddWork {
                                Button {
                                    onAddWork()
                                } label: {
                                    Label("为 TA 新增", systemImage: "plus.circle.fill")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.regular)
                            }
                            if let onEditProfile {
                                Button {
                                    onEditProfile()
                                } label: {
                                    Label("调整职务/分组", systemImage: "slider.horizontal.3")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                            }
                            if let onOpenInDepartment {
                                Button {
                                    onOpenInDepartment()
                                } label: {
                                    Label("部门页", systemImage: "arrow.up.right.square")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                            }
                        }
                    }
                }

                if weeks.isEmpty {
                    Section("工作记录") {
                        Text(workQuery.isEmpty ? "暂无已同步的周工作内容" : "没有匹配的工作，请更换关键词。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(weeks, id: \.weekKey) { section in
                        Section {
                            ForEach(section.items) { work in
                                let editable = WeeklyPermissions.canEditWork(me: me, work: work) && onEditWork != nil
                                Group {
                                    if editable, let onEditWork {
                                        Button {
                                            onEditWork(work)
                                        } label: {
                                            memberWorkRow(work, editable: true)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        memberWorkRow(work, editable: false)
                                    }
                                }
                            }
                        } header: {
                            let rng = WeeklyWeek.range(of: section.weekKey)?.label
                            Text(rng.map { "\(section.weekKey) · \($0)（\(section.items.count) 项）" } ?? "\(section.weekKey)（\(section.items.count) 项）")
                        }
                    }
                }
            }
            .appList()
            .searchable(text: $workQuery, placement: .navigationBarDrawer(displayMode: .always), prompt: "工作、周次或例会备注")
            .navigationTitle("\(member.displayName)的工作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func memberWorkRow(_ w: WeeklyWork, editable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text(w.title)
                    .font(DS.Font.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if editable {
                    Label("修改", systemImage: "pencil")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DS.Palette.accent)
                }
            }
            if let desc = w.description, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if let note = w.meetingNote, !note.isEmpty {
                Label(note, systemImage: "text.bubble").font(.footnote).foregroundStyle(.secondary)
            }
            let stacked = textSize >= .xLarge
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(spacing: DS.Space.xs))
            layout {
                WeeklyTagPill(text: w.itemType.shortLabel, color: WeeklyPlannerStyle.color(for: w.itemType))
                WeeklyStatusBadge(status: w.status)
                Text("\(w.progress)%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if !stacked { Spacer(minLength: 4) }
                Text(WeeklyPlannerAnalytics.dateDisplayText(for: w))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

private struct WeeklyGroupEditorSheet: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss

    let group: WeeklyGroup?
    @State private var name: String
    @State private var desc: String
    @State private var saving = false

    @FocusState private var editingDescription: Bool
    private var duplicateName: Bool {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && store.weeklyPlanner.snapshot.groups.contains {
            $0.idString != group?.idString &&
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(text) == .orderedSame
        }
    }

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
                        .submitLabel(.next)
                        .onSubmit { editingDescription = true }
                        .accessibilityIdentifier("weekly.group.name")
                    if duplicateName {
                        Label("已有同名分组，请核对名称。", systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(DS.Palette.warning)
                    }
                }
                Section("分组职责") {
                    TextField("职责说明（选填）", text: $desc, axis: .vertical)
                        .focused($editingDescription)
                        .lineLimit(2...5)
                }
            }
            .navigationTitle(group == nil ? "新建分组" : "编辑分组")
            .navigationBarTitleDisplayMode(.inline)
            .appList()
            .dutyEditorToolbar(
                id: "weekly.group.save", isSaving: saving,
                disabled: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                cancel: { dismiss() }
            ) {
                guard !saving else { return }
                saving = true
                Task { @MainActor in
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
        }
    }
}

private struct WeeklyMemberEditorSheet: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss

    let member: WeeklyProfile
    @State private var displayName: String
    @State private var role: WeeklyRole
    @State private var groupID: String
    @State private var managedGroupIDs: Set<String>
    @State private var saving = false

    private var assignmentsChanged: Bool {
        role != member.role || groupID != (member.groupID ?? "") ||
            managedGroupIDs != Set(member.managedGroupIDs)
    }

    private func restoreAssignments() {
        role = member.role
        groupID = member.groupID ?? ""
        managedGroupIDs = Set(member.managedGroupIDs)
    }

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
                        .accessibilityIdentifier("weekly.member.name")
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
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .accessibilityValue(selected ? "已勾选" : "未勾选")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    } header: {
                        Text("额外分管分组 · 已选 \(groups.filter { managedGroupIDs.contains($0.idString) }.count) 项")
                    } footer: {
                        if role == .chief && managedGroupIDs.isEmpty {
                            Label("主任未勾选时默认管理全部分组。", systemImage: "info.circle")
                        } else {
                            Text("可选择多个分管分组。")
                        }
                    }
                }

                if assignmentsChanged {
                    Section("本次调整") {
                        if role != member.role {
                            LabeledContent("职务", value: member.role.label + " → " + role.label)
                        }
                        if groupID != (member.groupID ?? "") {
                            let before = store.weeklyPlanner.snapshot.groupName(for: member.groupID) ?? ((member.groupID ?? "").isEmpty ? "未分组" : "原分组不可用")
                            let after = store.weeklyPlanner.snapshot.groupName(for: groupID) ?? "未分组"
                            LabeledContent("分组", value: before + " → " + after)
                        }
                        Button("撤销职务与分组调整", action: restoreAssignments)
                            .disabled(saving)
                            .accessibilityIdentifier("weekly.member.restoreAssignments")
                    }
                }
            }
            .navigationTitle("编辑成员权限")
            .navigationBarTitleDisplayMode(.inline)
            .appList()
            .dutyEditorToolbar(
                id: "weekly.member.save", isSaving: saving,
                disabled: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                cancel: { dismiss() }
            ) {
                guard !saving else { return }
                saving = true
                Task { @MainActor in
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
        }
    }
}
