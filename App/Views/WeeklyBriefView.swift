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
                ForEach(paragraphs.indices, id: \.self) { index in
                    Section(WeeklyBrief.headings[index]) {
                        TextField("每行一条", text: $paragraphs[index], axis: .vertical)
                            .lineLimit(2...6).accessibilityLabel(WeeklyBrief.headings[index])
                    }
                }
                Section {
                    Toggle("已核对文字与脱敏内容", isOn: $confirmed)
                    if let output, chosen == source, confirmed {
                        ShareLink(item: output.pptx) { Label("分享可编辑 PPT", systemImage: "rectangle.on.rectangle") }
                        ShareLink(item: output.pdf) { Label("分享 PDF", systemImage: "doc.richtext") }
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
                .buttonStyle(DSButtonStyle())
                .disabled(chosen.isEmpty)
                .padding().background(.regularMaterial)
            }
        }
        .onChange(of: paragraphs) { _ in clearOutput() }
        .onChange(of: chosen) { _ in clearOutput() }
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
