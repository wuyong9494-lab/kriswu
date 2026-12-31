import SwiftUI

@MainActor
struct DepartmentToolProgressSetup: View {
    @ObservedObject var desk: DepartmentToolDesk
    @State private var tasks = 3
    @State private var members = 6
    @State private var deadline = Date().addingTimeInterval(7 * 86400)
    @State private var failure: String?
    @State private var created: UUID?
    @State private var saving = false

    var body: some View {
        Group {
            if let created {
                DepartmentToolDetail(desk: desk, id: created)
            } else {
                setup
            }
        }
    }

    private var setup: some View {
        Form {
            Section {
                Label("仅模拟数据", systemImage: "lock.shield").font(.headline)
                Text("使用固定编号演练微信收进度。不会导入真实姓名、工作内容或写回部门系统。")
                Text("同事选任务和成员代号，再选进度与是否需要协助。每次提交都保留，审批后更新看板。")
                    .foregroundStyle(HoursInk.muted)
            }
            Section("填报选项") {
                Stepper("任务代号 · \(tasks) 个", value: $tasks, in: 2...30)
                Stepper("成员代号 · \(members) 个", value: $members, in: 2...30)
                DatePicker("截止", selection: $deadline)
            }
            Section {
                LabeledContent("任务", value: String(format: "01 – %02d", tasks))
                LabeledContent("成员", value: String(format: "01 – %02d", members))
                LabeledContent("进度", value: "0% – 100%")
                LabeledContent("需要协助", value: "是 / 否")
            } header: { Text("空表预览") } footer: {
                #if HOURS_CLOUDBASE_TRIAL
                Text("先保存到本机。在线发布前会再次核对空表，截止时间需在 1 至 90 天内，最晚至 2027 年 5 月 28 日。")
                #else
                Text("保存在本机，可导出离线空表。")
                #endif
            }
        }
        .departmentToolSurface()
        .navigationTitle("任务进度演练")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(saving || desk.busy)
        .safeAreaInset(edge: .bottom) {
            Button("创建演练空表") { Task { await create() } }
                .buttonStyle(HoursPrimary()).disabled(desk.busy || saving).hoursDock()
        }
        .departmentToolError($failure)
    }

    private func create() async {
        guard !saving, !desk.busy, desk.authorized else { return }
        saving = true
        defer { saving = false }
        do {
            let form = try DepartmentToolProgress.form(tasks: tasks, members: members, deadline: deadline)
            try await desk.create(template: .progress, form: form)
            created = desk.tools.first(where: { $0.current.id == form.id })?.id
        } catch { failure = error.localizedDescription }
    }
}

@MainActor
struct DepartmentToolProgressView: View {
    typealias Model = DepartmentToolProgress
    @ObservedObject var desk: DepartmentToolDesk
    let id: UUID
    let version: String
    @State private var scope = Scope.all
    @State private var failure: String?

    private enum Scope: String, CaseIterable {
        case all = "全部任务"
        case assistance = "需协助"
        case pending = "未完成"
        case missing = "无已核准进度"
    }

    var body: some View {
        Group {
            if let version = desk.tool(id)?.versions.first(where: { $0.id == self.version }),
               let summary = Model.summarize(version) {
                content(version, summary)
            } else {
                Text("版本或权限已变化，请返回核对。")
            }
        }
        .navigationTitle("演练进度").navigationBarTitleDisplayMode(.inline)
        .departmentToolError($failure)
    }

    private func content(_ revision: DepartmentToolRevision, _ summary: Model.Summary) -> some View {
        let relevant = summary.tasks.filter { task in
            switch scope {
            case .all: return true
            case .assistance: return task.reports.contains(where: \.needsHelp)
            case .pending: return task.reports.contains { $0.percent < 100 }
            case .missing: return task.reports.isEmpty
            }
        }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("模拟 · \(summary.latest.count) 份有效进度").font(.title2.bold())
                    Text("需协助 \(summary.needsHelp.count) · 待审批 \(revision.pending)").font(.headline)
                    if let sync = revision.synced {
                        Text("上次同步 \(sync.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(HoursInk.muted)
                    }
                }.padding(.vertical, 6)
                if revision.state == .online && !revision.canArchive {
                    Button {
                        Task {
                            do { try await desk.online(.list, id: id, version: version) }
                            catch { failure = error.localizedDescription }
                        }
                    } label: {
                        if desk.busy { ProgressView() }
                        else { Label("同步进度", systemImage: "arrow.triangle.2.circlepath") }
                    }.disabled(desk.busy)
                }
                if let url = desk.link(revision) {
                    ShareLink(item: "【任务进度演练】请仅使用模拟代号，选择进度和是否需要协助。\n\(url.absoluteString)") {
                        Label("分享演练提醒", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("同一任务、同一代号只统计最新通过的提交。代号无法验证身份。仅本机汇总，不更新部门周工作。")
            }
            if revision.pending > 0 {
                Section("待审批") {
                    ForEach(revision.records.filter { $0.status == .pending }) { row in
                        NavigationLink {
                            DepartmentToolReview(desk: desk, id: id, form: revision.form, row: row)
                        } label: {
                            Text(revision.form.fields.prefix(3).compactMap { row.entry.values[$0.id] }.joined(separator: " · "))
                        }
                    }
                }
            }
            if !summary.conflicts.isEmpty {
                Section {
                    ForEach(summary.conflicts) { row in
                        report(row, form: revision.form)
                    }
                } header: { Text("同时提交，暂不统计") } footer: {
                    Text("请核对同一秒内的重复提交，只保留一条通过记录。")
                }
            }
            Picker("进度筛选", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if relevant.isEmpty { Text("没有匹配的演练任务").foregroundStyle(HoursInk.muted) }
            ForEach(relevant) { task in
                Section(task.id + " · 完成 \(task.completed) / \(task.reports.count)") {
                    if task.reports.isEmpty { Text("暂无核准进度").foregroundStyle(HoursInk.muted) }
                    ForEach(task.reports) { row in report(row, form: revision.form) }
                }
            }
        }
        .departmentToolSurface()
    }

    private func report(_ row: Model.Report, form: DepartmentToolForm) -> some View {
        NavigationLink {
            DepartmentToolReview(desk: desk, id: id, form: form, row: row.record)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(row.task) · \(row.member)").font(.headline)
                if row.needsHelp {
                    Label("需协助", systemImage: "hand.raised").foregroundStyle(HoursInk.warning)
                }
                HStack {
                    ProgressView(value: Double(row.percent), total: 100)
                    Text("\(row.percent)%").monospacedDigit()
                }
            }.padding(.vertical, 6)
        }
    }
}
