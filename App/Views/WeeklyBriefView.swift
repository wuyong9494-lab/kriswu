import SwiftUI

/// No WuMind login, cloud sync, analytics, or automatic sharing for departmental material.
struct WeeklyBriefView: View {
    @EnvironmentObject private var store: WeeklyPlannerWorkspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var account = AppAccountManager.shared
    let week: String
    let owner: String
    let epoch: Int
    @State private var selected = Set<Int>()
    @State private var source: [WeeklyWork]?
    @State private var paragraphs: [String] = []
    @State private var output: ReportFiles?
    @State private var issue: String?
    @State private var confirmed = false
    @State private var showRebuild = false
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

    var body: some View {
        NavigationStack {
            Group {
                if allowed {
                    content
                } else {
                    Text("部门登录或权限已变更，请关闭后重新验证。")
                }
            }
            .navigationTitle("周报 · \(week)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .onChange(of: allowed) { if !$0 { clearOutput(); dismiss() } }
            .onDisappear { clearOutput() }
        }
    }

    private var content: some View {
        let options = items
        let chosen = options.filter { selected.contains($0.id) }
        return List {
            if let source {
                if chosen != source {
                    Section {
                        Label("已选工作有更新，请重新核对后生成。", systemImage: "exclamationmark.triangle")
                    }
                }
                Section {
                    Button("重新选取工作（已选 \(source.count) 项）") { showRebuild = true }
                        .confirmationDialog("重新选取会重置本次编辑", isPresented: $showRebuild) {
                            Button("重新选取", role: .destructive) {
                                clearOutput()
                                self.source = nil
                                paragraphs = []
                                selected.formIntersection(options.map(\.id))
                            }
                        }
                }
                if chosen == source {
                    Section("核对来源") {
                        DisclosureGroup("已选工作 · \(source.count) 项") {
                            ForEach(source) { work in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(work.title).font(.body)
                                    Text("\(work.weekKey) · \(work.status.label)").font(.footnote)
                                        .foregroundStyle(.secondary)
                                    Button("预览可插入的摘要") { referenceIndex = work.id }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                ForEach(paragraphs.indices, id: \.self) { index in
                    Section(WeeklyBrief.headings[index]) {
                        TextField("每行一条", text: $paragraphs[index], axis: .vertical)
                            .lineLimit(2...6).accessibilityLabel(WeeklyBrief.headings[index])
                    }
                }
                Section {
                    Toggle("已核对文字与脱敏内容", isOn: $confirmed)
                        .accessibilityIdentifier("weekly.brief.confirm")
                    if let output, chosen == source, confirmed {
                        ShareLink(item: output.pptx) { Label("分享可编辑 PPT", systemImage: "rectangle.on.rectangle") }
                        ShareLink(item: output.pdf) { Label("分享 PDF", systemImage: "doc.richtext") }
                            .accessibilityIdentifier("weekly.brief.pdf")
                    } else {
                        Button("本机生成 PPT 和 PDF") { export(source) }
                            .disabled(!confirmed || source != chosen || store.isSyncingWeeklyPlanner)
                            .accessibilityIdentifier("weekly.brief.export")
                    }
                    if let issue { Text(issue).foregroundStyle(DS.Palette.danger) }
                } footer: {
                    Text("每页最多 5 行，每行 32 字。不调用模型，不写入云端资产。")
                }
            } else {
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
                            Label("快速选择 · 已选 \(chosen.count) / \(options.count)", systemImage: "checklist")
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
        }
        .appList()
        .safeAreaInset(edge: .bottom) {
            if source == nil && !options.isEmpty {
                Button("生成四页草稿 · \(chosen.count) 项") {
                    paragraphs = WeeklyBrief.summary(chosen, week: week)
                    source = chosen
                }
                .buttonStyle(DSButtonStyle(fullWidth: true))
                .accessibilityIdentifier("weekly.brief.draft")
                .disabled(chosen.isEmpty)
                .padding().background(.regularMaterial)
            }
        }
        .sheet(isPresented: Binding(get: { referenceIndex != nil }, set: { if !$0 { referenceIndex = nil } })) {
            if let work = chosen.first(where: { $0.id == referenceIndex }), source == chosen, allowed {
                let page = work.weekKey != week ? 3 : (work.status == .delayed || work.status == .stopped ? 2 : 1)
                let names = store.weeklyPlanner.snapshot.profiles.map(\.displayName)
                WeeklyBriefLine(work: work, names: names, heading: WeeklyBrief.headings[page]) { line in
                    guard allowed, items.filter({ selected.contains($0.id) }) == source,
                          paragraphs.indices.contains(page) else { return }
                    paragraphs[page] += "\n" + line
                }
            }
        }
        .onChange(of: paragraphs) { _ in clearOutput() }
        .onChange(of: chosen) { _ in referenceIndex = nil; clearOutput() }
        .onChange(of: confirmed) { if !$0 { clearOutput() } }
    }

    private func clearOutput() {
        output?.remove()
        output = nil
        confirmed = false
        issue = nil
    }

    private func export(_ source: [WeeklyWork]) {
        guard allowed, confirmed, items.filter({ selected.contains($0.id) }) == source else { return }
        guard let deck = WeeklyBrief.deck(week: week, paragraphs: paragraphs) else {
            issue = "请检查四页内容，每页 1 至 5 行，每行最多 32 字。"
            return
        }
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
                    Text("\(line.count) / 32 字 · 请手动核对内容，删除敏感信息。")
                }
            }
            .appList()
            .navigationTitle("加入「\(heading)」")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("加入") { append(line); dismiss() }
                        .disabled(line.isEmpty || line.count > 32 || line.rangeOfCharacter(from: .newlines) != nil)
                }
            }
        }
    }
}
