import SwiftUI

/// 数传计划历史批次、增量变更对比与自学习纠偏词典管理视图。
struct PassPlanHistoryDiffView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var currentRows: [PassPlanRow] = []
    var currentLayout: PassPlan.Layout? = nil
    var currentBatchRoutes: [String: String] = [:]
    var onLoadSnapshot: ((PassPlanBatchSnapshot) -> Void)? = nil
    var onApplyDeltaFilter: ((PassPlanBatchDiff, Set<String>) -> Void)? = nil

    var onlyOwned = false
    var preferredBaselineID: UUID?

    @State private var tab = 0
    @State private var selectedBaselineID: UUID?

    private var visibleHistory: [PassPlanBatchSnapshot] {
        guard !AppAccountManager.shared.isExternalRestricted else { return [] }
        if onlyOwned { return DutyExecutionSource.ownedHistory(store) }
        let scope = DutyPlannerDrafts.scope(store)
        return store.passPlanHistory.filter { $0.executionOwner == nil || $0.executionOwner == scope }
    }

    private var rules: [PassPlan.OperatorRule] {
        store.settings.passPlanOperators.filter { !$0.name.isEmpty }
    }

    private var activeBaseline: PassPlanBatchSnapshot? {
        if let id = selectedBaselineID, let match = visibleHistory.first(where: { $0.id == id }) {
            return match
        }
        if let id = preferredBaselineID, let match = visibleHistory.first(where: { $0.id == id }) { return match }
        if onlyOwned && !currentRows.isEmpty { return nil }
        // 默认优先找与当前批次内容不同的最近一次历史批次
        if !currentRows.isEmpty {
            return visibleHistory.first(where: { $0.rows != currentRows }) ?? visibleHistory.first
        }
        return visibleHistory.count > 1 ? visibleHistory[1] : visibleHistory.first
    }

    private var activeCurrentRows: [PassPlanRow] {
        if !currentRows.isEmpty { return currentRows }
        return visibleHistory.first?.rows ?? []
    }

    private var diff: PassPlanBatchDiff? {
        guard let baseline = activeBaseline, !activeCurrentRows.isEmpty else { return nil }
        return PassPlanBatchDiff.compare(previous: baseline.rows, current: activeCurrentRows, layout: currentLayout ?? baseline.layout)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                let selector = Picker("模块", selection: $tab) {
                    Text("变更对比").tag(0)
                    Text("历史批次").tag(1)
                    Text("纠偏词库").tag(2)
                }
                Group {
                    if textSize.isAccessibilitySize || textSize >= .xxLarge {
                        selector.pickerStyle(.menu)
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    } else {
                        selector.pickerStyle(.segmented)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 10)

                switch tab {
                case 0: diffTab
                case 1: historyTab
                default: aliasTab
                }
            }
            .appBackground()
            .onAppear {
                if onlyOwned, preferredBaselineID == nil, selectedBaselineID == nil { tab = 1 }
            }
            .navigationTitle("历史 · 变更 · 词库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    // MARK: - 变更对比

    private var diffTab: some View {
        List {
            if let baseline = activeBaseline, let diff {
                Section {
                    let stacked = textSize >= .xLarge
                    let comparison = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 8))
                    comparison {
                        Text("对比基准").foregroundStyle(.secondary)
                        if !stacked { Spacer() }
                        Picker("基准批次", selection: Binding(
                            get: { selectedBaselineID ?? baseline.id },
                            set: { selectedBaselineID = $0 }
                        )) {
                            ForEach(visibleHistory) { snap in
                                Text("\(snap.label)（\(snap.sendableCount)条）").tag(snap.id)
                            }
                        }
                        .labelsHidden()
                    }
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 10),
                                        count: textSize.isAccessibilitySize ? 1 : stacked ? 2 : 4)
                    LazyVGrid(columns: columns, spacing: 10) {
                        summaryPill("新增", diff.added.count, DS.Palette.success)
                        summaryPill("调整", diff.modified.count, DS.Palette.warning)
                        summaryPill("未匹配", diff.removed.count, DS.Palette.danger)
                        summaryPill("未变", diff.unchangedCount, DS.Palette.textSecondary)
                    }
                    .padding(.vertical, 4)

                    if diff.isEmpty {
                        Label("与所选批次一致，无需重发", systemImage: "checkmark.circle")
                            .foregroundStyle(DS.Palette.success)
                    } else {
                        let affected = diff.affectedOperators(rules: rules, batchRoutes: currentBatchRoutes)
                        let sortedOps = affected.sorted()
                        Button {
                            let merged = sortedOps.map {
                                diff.deltaMessage(forOperator: $0, rules: rules, batchRoutes: currentBatchRoutes)
                            }.joined(separator: "\n\n")
                            UIPasteboard.general.string = merged
                            Haptics.success()
                            ToastCenter.shared.show("已复制 \(sortedOps.count) 家的增量变更文案", style: .success)
                        } label: {
                            Label("复制全部受影响厂家的变更通知（\(sortedOps.count) 家）", systemImage: "doc.on.doc")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(sortedOps.isEmpty)

                        if let onApplyDeltaFilter, !sortedOps.isEmpty {
                            Button {
                                onApplyDeltaFilter(diff, affected)
                                dismiss()
                            } label: {
                                Label("回到计划页，仅处理受影响的 \(sortedOps.count) 家", systemImage: "line.3.horizontal.decrease.circle.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DS.Palette.accentFill)
                        }
                    }
                } header: {
                    Text("变更汇总")
                }

                if !diff.added.isEmpty {
                    Section("新增圈次（\(diff.added.count)）") {
                        ForEach(Array(diff.added.enumerated()), id: \.offset) { _, row in
                            diffRowView(badge: "+", color: DS.Palette.success, row: row, detail: nil)
                        }
                    }
                }

                if !diff.modified.isEmpty {
                    Section("调整圈次（\(diff.modified.count)）") {
                        ForEach(Array(diff.modified.enumerated()), id: \.offset) { _, item in
                            diffRowView(
                                badge: "~",
                                color: DS.Palette.warning,
                                row: item.after,
                                detail: comparisonDetail(item)
                            )
                        }
                    }
                }

                if !diff.removed.isEmpty {
                    Section("本版未匹配 · 请核实是否取消（\(diff.removed.count)）") {
                        ForEach(Array(diff.removed.enumerated()), id: \.offset) { _, row in
                            diffRowView(badge: "?", color: DS.Palette.danger, row: row, detail: nil)
                        }
                    }
                }
            } else {
                Section {
                    Text("暂无可对比的历史批次。导入新的数传计划后会自动存档，下次收到调整计划时就能一键看出新增、未匹配或改时的圈次。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
        .scrollDismissesKeyboard(.interactively)
    }

    private func summaryPill(_ title: String, _ count: Int, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(count > 0 ? color : DS.Palette.textSecondary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(DS.Palette.cardElevated, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func comparisonDetail(_ item: PassPlanBatchDiff.ModifiedRow) -> String {
        func describe(_ row: PassPlanRow) -> String {
            [row.satellite, row.satelliteID, row.station, row.orbit, row.start, row.end, row.status, row.info,
             row.emergencyBadge == true ? "应急" : ""]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return "改动 " + item.changedFields.joined(separator: "、") +
            "\n原  " + describe(item.before) + "\n现  " + describe(item.after)
    }

    private func diffRowView(badge: String, color: Color, row: PassPlanRow, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(badge)
                .font(.subheadline.weight(.heavy).monospaced())
                .foregroundStyle(color)
                .frame(minWidth: 18)
                .accessibilityLabel(badge == "+" ? "新增" : badge == "-" ? "取消" : "调整")
            VStack(alignment: .leading, spacing: 3) {
                Text("\(row.satellite.isEmpty ? row.satelliteID : row.satellite) · \(row.station)")
                    .font(.subheadline.weight(.semibold))
                Text("\(row.start)\(row.end.isEmpty ? "" : " – \(row.end)")\(row.orbit.isEmpty ? "" : " · 圈\(row.orbit)")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(color)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 历史批次

    private var historyTab: some View {
        List {
            if visibleHistory.isEmpty {
                Section {
                    Text("还没有保存过历史批次。每次导入识别完成后会自动存档（最多保留最近 20 批）。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(visibleHistory) { snap in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(snap.label).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("\(snap.sendableCount) 条可发")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if snap.executionOwner == nil {
                                Text("旧版或未绑定归档 · 仅供手动核对").font(.caption).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 12) {
                                Text(snap.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !snap.ledger.confirmedReceipts.isEmpty {
                                    Text("已确认 \(snap.ledger.confirmedReceipts.count) 家")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(DS.Palette.success)
                                }
                            }
                            HStack(spacing: 10) {
                                if let onLoadSnapshot {
                                    Button("载入此批") {
                                        onLoadSnapshot(snap)
                                        dismiss()
                                    }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered)
                                }
                                Button("设为对比基准") {
                                    selectedBaselineID = snap.id
                                    tab = 0
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                            }
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { offsets in
                        let rows = visibleHistory
                        let ids = Set(offsets.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
                        store.passPlanHistory.removeAll { ids.contains($0.id) }
                        store.scheduleUpcomingPassRemindersNow()
                    }
                } header: {
                    Text("最近保存的批次（最多 20 批）")
                }
            }
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - 自学习纠偏词库

    private var aliasTab: some View {
        List {
            if store.passPlanAliases.isEmpty {
                Section {
                    Text("暂无已学习的纠偏映射。你在核对计划时手动修正卫星名或地面站名，App 会自动记住，下次识别到同样错字时自动纠正。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                let sats = store.passPlanAliases.satelliteAliases.sorted { $0.key < $1.key }
                if !sats.isEmpty {
                    Section("卫星名称纠偏（\(sats.count)）") {
                        ForEach(sats, id: \.key) { key, value in
                            HStack {
                                Text(key).foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                                Text(value).fontWeight(.semibold)
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets { store.deletePassPlanAlias(isStation: false, key: sats[idx].key) }
                        }
                    }
                }

                let stations = store.passPlanAliases.stationAliases.sorted { $0.key < $1.key }
                if !stations.isEmpty {
                    Section("地面站纠偏（\(stations.count)）") {
                        ForEach(stations, id: \.key) { key, value in
                            HStack {
                                Text(key).foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                                Text(value).fontWeight(.semibold)
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets { store.deletePassPlanAlias(isStation: true, key: stations[idx].key) }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .frame(maxWidth: DS.readableWidth)
        .frame(maxWidth: .infinity)
        .scrollDismissesKeyboard(.interactively)
    }
}
