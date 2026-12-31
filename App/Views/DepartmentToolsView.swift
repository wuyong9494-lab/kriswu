import SwiftUI

extension View {
    func departmentToolError(_ error: Binding<String?>) -> some View {
        alert("部门小应用", isPresented: Binding(
            get: { error.wrappedValue != nil },
            set: { if !$0 { error.wrappedValue = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }

    func departmentToolSurface() -> some View {
        scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 54)
            .listRowSeparatorTint(DS.Palette.hairline)
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
            .background(DutySky())
            .scrollDismissesKeyboard(.interactively)
    }
}

@MainActor
struct DepartmentToolsView: View {
    @ObservedObject var workspace: WeeklyPlannerWorkspace
    @ObservedObject private var app: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var desk: DepartmentToolDesk
    @State private var compose = false
    @State private var search = ""
    @State private var needsReview = false

    init(workspace: WeeklyPlannerWorkspace) {
        self.workspace = workspace
        app = workspace.app
        _desk = StateObject(wrappedValue: DepartmentToolDesk(workspace: workspace))
    }

    private var visible: [DepartmentTool] {
        desk.tools.filter { tool in
            (!needsReview || tool.versions.contains { $0.pending > 0 }) &&
                (search.isEmpty || tool.versions.contains { $0.form.title.localizedCaseInsensitiveContains(search) })
        }
    }

    var body: some View {
        Group {
            if desk.ready && desk.authorized {
                NavigationStack {
                    library
                        .navigationTitle("部门小应用")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                            ToolbarItem(placement: .primaryAction) {
                                Button { compose = true } label: { Label("新建", systemImage: "plus") }
                            }
                        }
                        .sheet(isPresented: $compose) { DepartmentToolComposer(desk: desk) }
                }
            } else {
                VStack(spacing: 20) {
                    if let message = desk.problem {
                        Label(message, systemImage: "lock.shield")
                        if desk.authorized {
                            Button("重新载入") { Task { await desk.open() } }.disabled(desk.busy)
                        }
                    } else {
                        ProgressView("正在核对部门身份")
                    }
                    Button("返回工作台") { dismiss() }
                }.padding(24)
            }
        }
        .tint(HoursInk.accent)
        .privacySensitive()
        .task {
            await desk.open()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 300_000_000_000) } catch { return }
                if phase == .active { await desk.renew() }
            }
        }
        .onChange(of: desk.authorized) { allowed in
            if !allowed { desk.revoke(); dismiss() }
        }
        .onChange(of: phase) { value in
            if value == .active { Task { await desk.renew() } }
        }
    }

    private var library: some View {
        List {
            if !desk.tools.isEmpty {
                let pending = desk.tools.flatMap(\.versions).reduce(0) { $0 + $1.pending }
                Section {
                    Toggle(isOn: $needsReview) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(pending) 份待审批").font(.title3.bold().monospacedDigit())
                            Text("只看待审批 · 含历史版本").font(.footnote).foregroundStyle(HoursInk.muted)
                        }
                    }
                }
            }
            Section {
                NavigationLink {
                    DepartmentToolProgressSetup(desk: desk)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "chart.bar.doc.horizontal")
                            .frame(width: 40, height: 40).background(HoursInk.soft, in: Circle())
                            .foregroundStyle(HoursInk.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("新建任务进度演练").font(.headline)
                            Text("仅模拟数据 · 审批后更新演练看板")
                                .font(.subheadline).foregroundStyle(HoursInk.muted)
                        }
                    }.padding(.vertical, 6)
                }.accessibilityIdentifier("weekly.tools.progress")
            }
            if desk.tools.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "rectangle.stack.badge.plus").font(.largeTitle).foregroundStyle(HoursInk.accent)
                    Text("要收集什么？").font(.title2.bold())
                    Text("描述需求或选个模板，就能在本机登记、审批并导出 Excel。")
                        .foregroundStyle(HoursInk.muted)
                    Button("新建小应用") { compose = true }.buttonStyle(HoursPrimary())
                }
                .padding(22).padding(.vertical, 12)
                .background(HoursOrbit(progress: 0).allowsHitTesting(false))
                .hoursRow(0)
            } else if visible.isEmpty {
                Text("没有匹配的小应用").foregroundStyle(HoursInk.muted)
            } else {
                Section("本机 · 当前部门账号") {
                    ForEach(visible) { tool in
                        NavigationLink {
                            DepartmentToolDetail(desk: desk, id: tool.id)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: tool.template.icon).frame(width: 38, height: 38)
                                    .foregroundStyle(HoursInk.accent).background(HoursInk.soft, in: Circle())
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(tool.current.form.title).font(.headline)
                                    Text("第 \(tool.versions.count) 版 · \(tool.current.stateLabel)")
                                    Text("本版登记 \(tool.current.records.count) · 待审批 \(tool.current.pending)")
                                    let earlier = tool.versions.dropLast().reduce(0) { $0 + $1.pending }
                                    if earlier > 0 {
                                        Text("历史版本 \(earlier) 份待审批").foregroundStyle(HoursInk.warning)
                                    }
                                    Text(tool.current.form.end.formatted(date: .abbreviated, time: .shortened) + " 截止")
                                        .foregroundStyle(HoursInk.muted)
                                }
                                .font(.subheadline).foregroundStyle(HoursInk.text).padding(.vertical, 6)
                            }
                        }
                    }
                }
            }
        }
        .departmentToolSurface()
        .searchable(text: $search, prompt: "搜索应用名称")
        .refreshable { await desk.open() }
    }
}

@MainActor
private struct DepartmentToolComposer: View {
    @ObservedObject var desk: DepartmentToolDesk
    @Environment(\.dismiss) private var dismiss
    @State private var request = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("例如，加班统计，带工号和备注", text: $request, axis: .vertical)
                        .lineLimit(2...5)
                    destination(.matching(request), from: request) {
                        Label("生成草稿", systemImage: "wand.and.stars")
                    }
                    .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("用一句话建表")
                } footer: {
                    Text("在本机匹配模板，保存前可修改字段。")
                }
                Section("从模板开始") {
                    ForEach(DepartmentToolTemplate.allCases, id: \.self) { template in
                        destination(template, from: "") {
                            Label(template.rawValue, systemImage: template.icon)
                        }
                    }
                }
            }
            .departmentToolSurface()
            .navigationTitle("新建小应用")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }

    private func destination<Content: View>(_ template: DepartmentToolTemplate, from request: String,
                                            @ViewBuilder label: () -> Content) -> some View {
        NavigationLink {
            DepartmentToolEditor(desk: desk, form: DepartmentToolForm(template: template, request: request)) { form in
                try await desk.create(template: template, form: form)
                dismiss()
            }
        } label: { label() }
    }
}
