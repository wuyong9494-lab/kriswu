import SwiftUI
import UIKit

@MainActor
struct DepartmentToolDetail: View {
    @ObservedObject var desk: DepartmentToolDesk
    let id: UUID

    @State private var versionID: String?
    @State private var filter: DepartmentToolRecord.Status?
    @State private var search = ""
    @State private var failure: String?
    @State private var confirmClose = false
    @State private var file: ToolExport?
    @State private var publication = false
    @State private var revise = false

    var body: some View {
        Group {
            if let tool = desk.tool(id),
               let revision = tool.versions.first(where: { $0.id == (versionID ?? tool.current.id) }) {
                content(tool, revision)
            } else {
                Text("请返回重新核对部门身份。")
            }
        }
        .navigationTitle("收集与审批")
        .navigationBarTitleDisplayMode(.inline)
        .departmentToolError($failure)
        .sheet(item: $file) { item in
            DepartmentToolShareFile(url: item.url)
        }
    }

    private func content(_ tool: DepartmentTool, _ revision: DepartmentToolRevision) -> some View {
        let current = tool.current
        let online = revision.state == .online
        return List {
            summary(tool, revision)
            if DepartmentToolProgress.recognizes(revision.form) {
                Section {
                    NavigationLink {
                        DepartmentToolProgressView(desk: desk, id: id, version: revision.id)
                    } label: {
                        Label("查看演练进度与待审批", systemImage: "chart.bar").font(.headline)
                    }.accessibilityIdentifier("weekly.tools.progress.view")
                } footer: { Text("仅模拟数据。演练结果不写入部门工作台。") }
            }
            if revision.open {
                Section {
                    NavigationLink {
                        DepartmentToolEntry(form: revision.form, desk: desk, owner: id)
                    } label: {
                        Label("本机登记", systemImage: "square.and.pencil").foregroundStyle(HoursInk.accent)
                    }
                    #if HOURS_CLOUDBASE_TRIAL
                    if revision.state == .local {
                        Button { publication = true } label: {
                            Label("创建微信测试链接", systemImage: "link")
                        }
                    }
                    #endif
                    if let url = desk.link(revision) {
                        ShareLink(item: url, subject: Text(revision.form.title), message: Text("仅测试，请使用模拟数据")) {
                            Label("分享微信测试链接", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }

            if online && !revision.canArchive {
                Section {
                    Button { sync(.list, revision) } label: {
                        Label("同步线上登记", systemImage: "arrow.triangle.2.circlepath")
                    }
                } footer: {
                    if let sync = revision.synced {
                        Text("上次同步 \(sync.formatted(date: .abbreviated, time: .shortened)) · 测试环境")
                    } else {
                        Text("请先同步再审批和导出。线上记录截止 30 天后清理。")
                    }
                }
            }
            Section {
                NavigationLink {
                    DepartmentToolStats(revision: revision)
                } label: { Label("汇总统计", systemImage: "chart.bar") }
                Button { export(revision, excel: true) } label: {
                    Label("导出 Excel", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("导出本机已有的明细、汇总与审批记录。请妥善保管。")
            }
            entries(revision)
            if revision.open { collection(revision) }
            Section {
                if current.state == .local || current.state == .closed {
                    Button { revise = true } label: {
                        Label(current.id == revision.id ? "编辑并新建版本" : "从此版恢复为新版",
                              systemImage: "arrow.counterclockwise")
                    }
                }
                if revision.id == current.id && revision.state != .closed {
                    Button(role: .destructive) { confirmClose = true } label: {
                        Label(online && revision.canArchive ? "封存本机记录" : "结束收集", systemImage: "archivebox")
                    }
                }
            } footer: {
                if current.state == .online {
                    Text(current.canArchive ? "线上记录已超过保留期，只能封存本机已有数据。" : "请先结束当前版本的线上收集，再编辑或恢复版本。")
                }
            }
        }
        .departmentToolSurface()
        .disabled(desk.busy)
        .overlay { if desk.busy { ProgressView().padding().background(.regularMaterial, in: Circle()) } }
        .searchable(text: $search, prompt: "搜索登记内容")
        .sheet(isPresented: $publication) {
            NavigationStack {
                DepartmentToolPublication(desk: desk, id: id, form: revision.form)
            }
        }
        .sheet(isPresented: $revise) {
            NavigationStack {
                DepartmentToolEditor(desk: desk, form: revision.form.newRevision(), revising: true) { form in
                    try await desk.update(id) { try $0.revise(form, replacing: current.id) }
                    select(nil)
                    revise = false
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { revise = false } } }
            }
        }
        .confirmationDialog("结束后本版本不可继续提交或导入，已有数据仍可查看、审批和导出。", isPresented: $confirmClose,
                            titleVisibility: .visible) {
            Button("确认结束", role: .destructive) {
                if online && !revision.canArchive { sync(.close, revision) }
                else {
                    Task {
                        do {
                            try await desk.update(id) { tool in
                                guard tool.current.id == revision.id else {
                                    throw DepartmentToolError.stale
                                }
                                try tool.change(revision.id) { try $0.archive() }
                            }
                        } catch { failure = error.localizedDescription }
                    }
                }
            }
        }
    }

    private func select(_ id: String?) {
        versionID = id
        filter = nil
        search = ""
    }

    private func summary(_ tool: DepartmentTool, _ revision: DepartmentToolRevision) -> some View {
        let index = tool.versions.firstIndex(where: { $0.id == revision.id }) ?? 0
        let reviewed = revision.records.count - revision.pending
        return VStack(alignment: .leading, spacing: 10) {
            Menu {
                ForEach(tool.versions.indices.reversed(), id: \.self) { i in
                    let v = tool.versions[i]
                    Button("第 \(i + 1) 版 · \(v.form.title) · \(v.pending) 待审批") {
                        select(v.id == tool.current.id ? nil : v.id)
                    }
                }
            } label: {
                Label("第 \(index + 1) 版 · \(revision.stateLabel)", systemImage: "chevron.down.circle")
            }
            .disabled(tool.versions.count == 1)
            Text(revision.form.title).font(.title2.bold())
            Text("\(revision.pending) 待审批　\(revision.records.count) 已登记").font(.headline).monospacedDigit()
            Text("\(revision.form.end.formatted(date: .abbreviated, time: .shortened)) 截止")
                .font(.subheadline).foregroundStyle(HoursInk.muted)
        }
        .padding(22).padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HoursOrbit(progress: Double(reviewed) / Double(max(1, revision.records.count))).allowsHitTesting(false))
        .hoursRow(0)
    }

    private func entries(_ revision: DepartmentToolRevision) -> some View {
        let rows = revision.records.filter { row in
            (filter == nil || row.status == filter) &&
                (search.isEmpty || row.entry.values.values.contains { $0.localizedCaseInsensitiveContains(search) })
        }
        return Section {
            if rows.isEmpty {
                Text(revision.records.isEmpty ? "暂无登记" : "没有符合条件的登记").foregroundStyle(HoursInk.muted)
            }
            ForEach(rows) { row in
                NavigationLink {
                    DepartmentToolReview(desk: desk, id: id, form: revision.form, row: row)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(revision.form.fields.compactMap { row.entry.values[$0.id] }
                            .filter { !$0.isEmpty }.prefix(2).joined(separator: " · ")).font(.headline).lineLimit(2)
                        Text("\(row.status.rawValue) · \(row.channel.rawValue) · \(Date(timeIntervalSince1970: Double(row.entry.createdAt)).formatted(date: .abbreviated, time: .shortened))")
                            .font(.subheadline).foregroundStyle(HoursInk.muted)
                    }.padding(.vertical, 4)
                }
            }
        } header: {
            Menu {
                Button("全部") { filter = nil }
                ForEach(DepartmentToolRecord.Status.allCases, id: \.self) { value in
                    Button(value.rawValue) { filter = value }
                }
            } label: {
                Label("\(filter?.rawValue ?? "全部登记") · \(rows.count)", systemImage: "line.3.horizontal.decrease.circle")
            }
        }
    }

    private func collection(_ revision: DepartmentToolRevision) -> some View {
        Section {
            Button { export(revision, excel: false) } label: {
                Label("分享离线空表", systemImage: "doc.badge.arrow.up")
            }
            NavigationLink {
                DepartmentToolReturn(desk: desk, id: id, form: revision.form)
            } label: { Label("导入离线回执", systemImage: "doc.on.clipboard") }
        } header: { Text("收集方式") }
        footer: {
            Text("同事需用支持脚本的浏览器打开 HTML，填写后私发回执。离线回执未加密，无法核验填表人身份。")
        }
    }

    private func sync(_ action: DepartmentToolDesk.Operation, _ revision: DepartmentToolRevision) {
        Task {
            do { try await desk.online(action, id: id, version: revision.id) }
            catch { failure = error.localizedDescription }
        }
    }

    private func export(_ revision: DepartmentToolRevision, excel: Bool) {
        Task {
            do { file = ToolExport(url: try await desk.share(id, revision: revision.id, excel: excel)) }
            catch { failure = error.localizedDescription }
        }
    }
}

private struct DepartmentToolStats: View {
    let revision: DepartmentToolRevision
    var body: some View {
        let totals = revision.totals
        List {
            Section("登记与审核") {
                ForEach(0..<min(4, totals.count), id: \.self) { i in
                    LabeledContent(totals[i].label, value: totals[i].value)
                }
            }
            if totals.count > 4 {
                Section("数字合计和选项份数 · 仅已通过") {
                    ForEach(4..<totals.count, id: \.self) { i in
                        LabeledContent(totals[i].label, value: totals[i].value)
                    }
                }
            }
        }
        .departmentToolSurface().navigationTitle("汇总统计")
    }
}

@MainActor
private struct DepartmentToolPublication: View {
    @ObservedObject var desk: DepartmentToolDesk
    let id: UUID
    let form: DepartmentToolForm
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                Label("仅供模拟测试", systemImage: "exclamationmark.shield")
                    .font(.headline).foregroundStyle(HoursInk.warning).accessibilityAddTraits(.isHeader)
                Text("腾讯云测试环境将收到以下空表。持链接的人均可提交，最多 200 份。请勿使用真实姓名、工号、项目或其他内部信息。")
            }
            Section(form.title) {
                LabeledContent("截止", value: form.end.formatted(date: .abbreviated, time: .shortened))
                ForEach(form.fields) { field in
                    LabeledContent(field.label, value: field.options.isEmpty ? field.kind.label : field.options.joined(separator: "、"))
                }
            }
            Toggle("已确认只使用模拟数据", isOn: $confirmed)
        }
        .departmentToolSurface()
        .navigationTitle("核对空表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(desk.busy) } }
        .interactiveDismissDisabled(desk.busy)
        .safeAreaInset(edge: .bottom) {
            Button(desk.busy ? "正在核对服务…" : "创建测试链接") {
                Task {
                    do { try await desk.online(.publish, id: id, version: form.id); dismiss() }
                    catch { failure = error.localizedDescription }
                }
            }.buttonStyle(HoursPrimary()).disabled(!confirmed || desk.busy).hoursDock()
        }
        .departmentToolError($failure)
    }
}

private struct ToolExport: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct DepartmentToolShareFile: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    func makeCoordinator() -> URL { url }
    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: URL) {
        try? FileManager.default.removeItem(at: coordinator.deletingLastPathComponent())
    }
}
