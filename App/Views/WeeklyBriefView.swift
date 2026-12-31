import SwiftUI

/// Drafts and files stay on this device until the user chooses to share them.
@MainActor
struct WeeklyBriefView: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = AppAccountManager.shared
    let week: String
    let owner: String
    let epoch: Int
    @State private var selected = Set<Int>()
    @State private var source: [WeeklyWork]?
    @ObservedObject private var app = AppStore.shared
    @StateObject private var inputs = WeeklyBriefInputs()
    @Environment(\.scenePhase) private var scenePhase
    @State private var report = WeeklyBrief.Document([], week: "")
    @State private var layout = WeeklyBrief.Layout()
    @State private var editingSelection = false
    @State private var confirmClose = false
    @State private var checkingHours = false
    @State private var capturedAt: Date?
    @State private var output: ReportFiles?
    @State private var issue: String?
    @State private var confirmed = false
    @State private var referenceIndex: Int?

    private struct ReportFiles {
        let pdf: URL
        let pptx: URL
        func remove() {
            try? FileManager.default.removeItem(at: pptx)
            try? FileManager.default.removeItem(at: pdf)
        }
    }

    private var allowed: Bool {
        guard let me = store.weeklyPlannerMe else { return false }
        return store.isWeeklyPlannerSignedIn && !store.weeklyPlannerNeedsRelogin
            && store.weeklyPlannerSessionEpoch == epoch && me.userID == owner
            && me.active && me.approved && !me.deleted && !account.isExternalRestricted
            && (store.isSatOps || AppStore.isDemo)
    }

    private var items: [WeeklyWork] {
        WeeklyBrief.candidates(store.weeklyPlanner.snapshot.works, week: week, me: store.weeklyPlannerMe)
    }

    private var chosen: [WeeklyWork] { items.filter { selected.contains($0.id) } }
    private var editing: Bool { source == nil || editingSelection }
    private var styleOwner: String {
        guard !AppStore.isDemo, let profile = store.weeklyPlannerMe, !owner.isEmpty else { return "" }
        return "satops-\(profile.id)-\(owner)"
    }
    private var deck: WuMindPPTDeck? {
        guard let source, report.pending.isEmpty else { return nil }
        return WeeklyBrief.paginatedDeck(week: week, paragraphs: report.pages, layout: layout,
                                         selection: source, context: inputs.lines)
    }
    private var ready: Bool {
        allowed && !store.isSyncingWeeklyPlanner && !inputs.busy && !editing &&
            source == chosen && report.pending.isEmpty && inputs.valid(in: store)
    }

    var body: some View {
        NavigationStack {
            Group {
                if allowed {
                    GeometryReader { frame in
                        content(wide: frame.size.width >= 760)
                    }
                } else {
                    Text("部门登录或权限已变更，请关闭后重新验证。")
                }
            }
            .navigationTitle("周报 · \(week)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if source == nil { dismiss() } else { confirmClose = true }
                    }
                }
                if source != nil && editingSelection {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("取消改选") {
                            selected = Set(source?.map(\.id) ?? [])
                            editingSelection = false
                        }
                    }
                }
            }
            .confirmationDialog("关闭会移除本次草稿和临时文件", isPresented: $confirmClose) {
                Button("关闭周报", role: .destructive) { dismiss() }
                Button("继续编辑", role: .cancel) {}
            }
            .interactiveDismissDisabled(source != nil)
            .onChange(of: allowed) { if !$0 { discard(); dismiss() } }
            .onChange(of: week) { _ in discard(); layout = .init() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { expireInputsIfNeeded() }
            }
            .onChange(of: app.dutyAdminLoginID) { _ in inputs.invalidate(); clearOutput() }
            .onChange(of: store.hoursDepartmentID) { _ in inputs.invalidate(); clearOutput() }
            .onChange(of: WeeklyBriefInputs.personalScope(in: store)) { _ in inputs.invalidate(); clearOutput() }
            .onDisappear { clearOutput(); inputs.invalidate() }
        }
    }

    private func content(wide: Bool) -> some View {
        let options = items
        let selection = options.filter { selected.contains($0.id) }
        return HStack(spacing: 0) {
            List {
                if editing {
                    selectionSection(options: options, selection: selection)
                } else if let source {
                    sourceSection(source, selection: selection)
                    if source == selection {
                        contextSection
                        formatSection
                    }
                    ForEach(WeeklyBrief.headings.indices, id: \.self) { index in
                        paragraph(index)
                    }
                    if source == selection {
                        if !wide, let deck {
                            Section {
                                DisclosureGroup("逐页预览 · \(deck.slides.count) 页") { previews(deck) }
                            }
                        }
                        exportSection
                    }
                }
                if let issue { Text(issue).foregroundStyle(DS.Palette.danger) }
            }
            .appList()
            .scrollDismissesKeyboard(.interactively)
            if wide, !editing, source == selection, let deck {
                Divider()
                List {
                    Section("逐页预览 · \(deck.slides.count) 页") { previews(deck) }
                }
                .appList()
                .frame(maxWidth: 400)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if editing && !options.isEmpty {
                let title = source == nil ? "生成周报草稿" : "更新草稿，保留手改"
                Button("\(title) · \(selection.count) 项") { adopt(selection) }
                    .buttonStyle(DSButtonStyle(fullWidth: true))
                    .accessibilityIdentifier("weekly.brief.draft")
                    .disabled(selection.isEmpty || store.isSyncingWeeklyPlanner)
                    .padding().background(.regularMaterial)
            }
        }
        .sheet(isPresented: Binding(get: { referenceIndex != nil }, set: { if !$0 { referenceIndex = nil } })) {
            if let work = selection.first(where: { $0.id == referenceIndex }), source == selection, allowed {
                let page = work.weekKey != week ? 3 : (work.status == .delayed || work.status == .stopped ? 2 : 1)
                let names = store.weeklyPlanner.snapshot.profiles.map(\.displayName)
                WeeklyBriefLine(work: work, names: names, heading: WeeklyBrief.headings[page]) { line in
                    guard ready, report.pages.indices.contains(page) else { return }
                    report.pages[page] += "\n" + line
                }
            }
        }
        .onChange(of: report.pages) { _ in clearOutput() }
        .onChange(of: selection) { _ in referenceIndex = nil; clearOutput() }
        .onChange(of: options) { records in
            let visible = Set(records.map(\.id))
            if let source, !source.allSatisfy({ visible.contains($0.id) }) {
                // Removed or reassigned work may have lost its original disclosure grant.
                discard()
                issue = "已选工作移出本周范围或权限已变。为保护原记录，请重新选取。"
            }
            selected.formIntersection(visible)
        }
        .onChange(of: inputs.lines) { _ in clearOutput() }
        .onChange(of: layout) { _ in clearOutput() }
        .onChange(of: confirmed) { if !$0 { clearOutput() } }
        .task(id: checkingHours) {
            guard checkingHours, allowed else { return }
            await inputs.loadClosedHours(in: store)
            checkingHours = false
        }
        .task(id: inputs.hours.first?.id) {
            guard !inputs.hours.isEmpty else { return }
            do { try await Task.sleep(nanoseconds: 600_000_000_000) } catch { return }
            expireInputsIfNeeded()
        }
    }

    private func expireInputsIfNeeded() {
        guard !inputs.valid(in: store) else { return }
        inputs.invalidate()
        clearOutput()
        issue = "汇总授权已失效，请重新核对。"
    }

    private func adopt(_ selection: [WeeklyWork]) {
        guard allowed, selection == chosen, !selection.isEmpty,
              report.pending.isEmpty, !store.isSyncingWeeklyPlanner else { return }
        clearOutput()
        if source == nil {
            report = WeeklyBrief.Document(selection, week: week)
        } else {
            report.refresh(selection, week: week)
        }
        capturedAt = store.weeklyPlanner.lastSync
        source = selection
        editingSelection = false
    }

    private func discard() {
        clearOutput()
        referenceIndex = nil
        inputs.invalidate()
        source = nil
        editingSelection = false
        selected = []
        report = WeeklyBrief.Document([], week: week)
    }

    private func sourceSection(_ source: [WeeklyWork], selection: [WeeklyWork]) -> some View {
        Section {
            if source != selection {
                Label("已选记录有变化，导出已暂停。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                ForEach(selection.filter { !source.contains($0) }) { row in
                    VStack(alignment: .leading) {
                        Text(row.title)
                        if let old = source.first(where: { $0.id == row.id }) {
                            Text("\(old.weekKey) · \(old.status.label) → \(row.weekKey) · \(row.status.label)")
                                .font(.footnote)
                            if old.title != row.title { Text("原题　" + old.title).font(.footnote) }
                        }
                    }
                }
                Button("比较更新并保留手改") { adopt(selection) }
                    .disabled(!report.pending.isEmpty || store.isSyncingWeeklyPlanner || selection.isEmpty)
            } else {
                DisclosureGroup("已选工作 · \(source.count) 项") {
                    ForEach(source) { work in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(work.title)
                            Text("\(work.weekKey) · \(work.status.label)")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("预览可插入的摘要") { referenceIndex = work.id }
                                .buttonStyle(.borderless)
                                .disabled(!report.pending.isEmpty || store.isSyncingWeeklyPlanner || inputs.busy)
                        }
                    }
                }
            }
            if !report.pending.isEmpty {
                Label("还有 \(report.pending.count) 段需要你选择采用哪一版。", systemImage: "text.badge.checkmark")
                    .foregroundStyle(.secondary)
            }
            Button("重新选取工作") { clearOutput(); editingSelection = true }
                .disabled(!report.pending.isEmpty || inputs.busy)
        } header: {
            Text("工作来源")
        } footer: {
            if let capturedAt {
                Text("部门快照 · \(capturedAt.formatted(date: .abbreviated, time: .shortened))")
            }
        }
    }

    private func paragraph(_ index: Int) -> some View {
        Section {
            if let conflict = report.pending[index] {
                Text("原统计").font(.caption).foregroundStyle(.secondary)
                Text(conflict.previous)
                Text("新统计").font(.caption).foregroundStyle(.secondary)
                Text(conflict.proposed)
                Text("当前手稿").font(.caption).foregroundStyle(.secondary)
                Text(conflict.edited)
                Button("保留手稿") { report.resolve(index, decision: .keep) }
                if conflict.edited.hasPrefix(conflict.previous + "\n") {
                    Button("只更新统计，保留追加内容") { report.resolve(index, decision: .replaceSummary) }
                } else {
                    Button("本段改用新统计", role: .destructive) { report.resolve(index, decision: .reset) }
                }
            } else {
                TextField("每行一条", text: $report.pages[index], axis: .vertical)
                    .lineLimit(2...8)
                    .accessibilityLabel(WeeklyBrief.headings[index])
            }
        } header: {
            HStack {
                Text(WeeklyBrief.headings[index])
                Spacer()
                if report.pending[index] != nil { Text("需选择") }
                else if report.pages[index] != report.baseline[index] { Text("已手改") }
                else if report.changes.contains(index) { Text("已更新") }
            }
        } footer: {
            let next = index == 3
            let rows = (source ?? []).filter { ($0.weekKey != week) == next }
            Text("\(next ? "下周" : "本周") · \(rows.count) 项工作")
        }
    }

    private var formatSection: some View {
        Section("版式") {
            if let previous = WeeklyBriefStyleMemory.previous(week: week, owner: styleOwner) {
                Button("沿用上周版式 · " + previous.theme.title) { layout = previous }
            }
            Picker("主题", selection: $layout.theme) {
                ForEach(WuMindPPTTheme.allCases) { theme in Text(theme.title).tag(theme) }
            }
            Toggle("宽松排版 · 每页最多 3 条", isOn: $layout.spacious)
            if source?.contains(where: { $0.weekKey == week }) == true {
                Toggle("加入可编辑进度图表", isOn: $layout.chart)
            }
        }
    }

    private var contextSection: some View {
        let handoff = WeeklyBriefInputs.personalScope(in: store) != nil
        let hours = store.hoursDepartmentID != nil && app.dutyAdminLoginID != nil
        return Group {
            if handoff || hours {
                Section {
                    DisclosureGroup("补充概览 · 已选 \(inputs.lines.count) 条") {
                        if handoff {
                            Button("读取本周交班统计") { inputs.loadHandoff(week: week, workspace: store) }
                            if let text = inputs.handoff {
                                Toggle(text, isOn: $inputs.includeHandoff)
                            }
                        }
                        if hours {
                            if inputs.busy { ProgressView("正在核验收表权限") }
                            else {
                                Button("核验权限并读取已结束工时") { checkingHours = true }
                                if !inputs.hours.isEmpty {
                                    Button("不加入工时") { inputs.chosenHours = nil }
                                    ForEach(inputs.hours) { summary in
                                        Button {
                                            inputs.chosenHours = summary.id
                                        } label: {
                                            Label {
                                                VStack(alignment: .leading) {
                                                    Text(summary.line)
                                                    Text("本机快照 · \(summary.date.formatted())").font(.footnote)
                                                }
                                            } icon: {
                                                Image(systemName: inputs.chosenHours == summary.id ? "checkmark.circle.fill" : "circle")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if let error = inputs.problem { Text(error).foregroundStyle(.secondary) }
                    }
                } footer: {
                    Text("只加入已勾选的统计，不插入交班原文或成员明细。")
                }
            }
        }
    }

    private func previews(_ deck: WuMindPPTDeck) -> some View {
        let colors = WuMindPPTPDFRenderer.palette(for: deck.theme)
        return ForEach(deck.slides) { slide in
            VStack(alignment: .leading, spacing: 10) {
                Text("\(slide.id)　\(slide.title)").font(.headline)
                ForEach(slide.bullets.indices, id: \.self) { index in
                    Text(slide.bullets[index]).font(.body)
                }
                if let chart = slide.chart {
                    WuMindPPTChartView(chart: chart, theme: deck.theme)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .foregroundStyle(colors.primaryText)
            .background(LinearGradient(colors: [colors.bgStart, colors.bgEnd], startPoint: .topLeading,
                                       endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var exportSection: some View {
        Section {
            Toggle("已核对文字与脱敏内容", isOn: $confirmed)
                .disabled(!ready || deck == nil)
                .accessibilityIdentifier("weekly.brief.confirm")
            if let output, ready, confirmed {
                ShareLink(item: output.pptx) { Label("分享可编辑 PPT", systemImage: "rectangle.on.rectangle") }
                ShareLink(item: output.pdf) { Label("分享 PDF", systemImage: "doc.richtext") }
                    .accessibilityIdentifier("weekly.brief.pdf")
            } else {
                Button("本机生成 PPT 和 PDF") { export() }
                    .disabled(!confirmed || !ready || deck == nil)
                    .accessibilityIdentifier("weekly.brief.export")
            }
        } footer: {
            if report.pending.isEmpty && deck == nil {
                Text("请检查是否有空段或超过 40 页。保留原稿，缩短后再导出。")
            } else {
                Text("长段落自动拆页。周报不调用模型或同步到云端，成功生成后仅记住版式。")
            }
        }
    }

    private func selectionSection(options: [WeeklyWork], selection: [WeeklyWork]) -> some View {
        Section {
            if options.isEmpty { Text("这两周暂无可选工作。") }
            else {
                let mine = options.filter { $0.ownerID == owner }
                Menu {
                    Button("仅选我的工作") { selected = Set(mine.map(\.id)) }.disabled(mine.isEmpty)
                    Button("仅选本周工作") { selected = Set(options.filter { $0.weekKey == week }.map(\.id)) }
                    Button("全选可见工作") { selected = Set(options.map(\.id)) }
                    Button("清空选择") { selected = [] }
                } label: {
                    Label("快速选择 · 已选 \(selection.count) / \(options.count)", systemImage: "checklist")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("weekly.brief.select")
            }
            ForEach(options) { work in
                Button {
                    if !selected.insert(work.id).inserted { selected.remove(work.id) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(work.title).foregroundStyle(.primary)
                            Text("\(work.weekKey == week ? "本周" : "下周") · \(work.status.label)")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: selected.contains(work.id) ? "checkmark.circle.fill" : "circle")
                    }
                }
                .accessibilityIdentifier("weekly.brief.row.\(work.id)")
                .accessibilityValue(selected.contains(work.id) ? "已选" : "未选")
            }
        } header: {
            Text("从本周与下周选取")
        } footer: {
            Text("默认只汇总数量。事项标题、负责人、工号与备注不会自动写入文件。")
        }
    }

    private func clearOutput() {
        output?.remove()
        output = nil
        confirmed = false
        issue = nil
    }

    private func export() {
        guard ready, confirmed, let deck else { return }
        do {
            let data = try WuMindPPTXExporter.make(deck: deck)
            guard let pdf = WuMindPPTPDFRenderer.renderPDF(deck: deck) else {
                issue = "无法生成 PDF，请检查可用空间。"
                return
            }
            let pair = ReportFiles(pdf: pdf, pptx: pdf.deletingPathExtension().appendingPathExtension("pptx"))
            do {
                try data.write(to: pair.pptx, options: [.atomic, .completeFileProtection])
            } catch {
                pair.remove()
                throw error
            }
            issue = nil
            output = pair
            WeeklyBriefStyleMemory.remember(layout, week: week, owner: styleOwner)
        } catch { issue = "文件未能保存，请检查可用空间后重试。" }
    }
}


private struct WeeklyBriefLine: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    let heading: String
    let append: (String) -> Void

    init(work: WeeklyWork, names: [String], heading: String, append: @escaping (String) -> Void) {
        var title = work.title.components(separatedBy: .newlines).joined(separator: " ")
        for name in (names + [work.ownerName ?? "", work.ownerID]).filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) {
            title = title.replacingOccurrences(of: name, with: "成员")
        }
        for pattern in [#"(?i)(?:https?://|www\.)\S+"#, #"\S+@\S+"#, #"[0-9]{4,}"#] {
            title = title.replacingOccurrences(of: pattern, with: "…", options: .regularExpression)
        }
        _text = State(initialValue: title)
        self.heading = heading
        self.append = append
    }

    var body: some View {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            Form {
                Section {
                    TextField("编辑摘要", text: $text, axis: .vertical).lineLimit(2...5)
                } footer: {
                    Text("\(line.count) / 256 字 · 请手动核对内容，删除敏感信息。")
                }
            }
            .appList()
            .navigationTitle("加入「\(heading)」")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入") { append(line); dismiss() }
                        .disabled(line.isEmpty || line.count > 256 || line.rangeOfCharacter(from: .newlines) != nil)
                }
            }
        }
    }
}
