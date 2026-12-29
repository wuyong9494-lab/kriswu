import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
private final class HoursDesk: ObservableObject {
    typealias Item = DutyHoursCollection
    @Published var tasks: [Item] = []
    @Published var activeID: String?
    @Published var preview: DutyHoursImport?
    @Published var deadline = Date().addingTimeInterval(7 * 86400)
    @Published var busy = false
    @Published var problem: String?
    @Published var share: Share?
    @Published var loaded = false
    @Published var breakdown: Breakdown?
    struct Breakdown: Identifiable {
        let id = UUID()
        let name: String
        let projects: [DutyHoursWorkbook.Line]
        let values: [[Double]]
        let months: [DutyHoursWorkbook.Month]
    }
    private var connection: DutyHoursConnection?
    private var exportDirectory: URL?
    struct Share: Identifiable {
        let id = UUID()
        let content: Any
    }

    var active: Item? { tasks.first { $0.id == activeID } }

    func handle(_ error: Error) {
        if error is CancellationError { return }
        problem = (error as? LocalizedError)?.errorDescription ?? Item.Failure.network.rawValue
    }

    func load(_ department: String) async {
        tasks = []
        activeID = nil
        breakdown = nil
        preview = nil
        share = nil
        connection = nil
        loaded = false
        guard !AppStore.isDemo else { loaded = true; return }
        do {
            let client = try DutyHoursConnection(department: department)
            let saved = try await Task.detached { try DutyHoursFiles.load(client.scope) }.value
            try Task.checkCancellation()
            try client.validate()
            connection = client
            tasks = saved
            loaded = true
            problem = nil
        } catch { handle(error) }
    }

    func inspect(_ url: URL) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let parsed = try await Task.detached(priority: .userInitiated) { try DutyHoursImport(url: url) }.value
            guard let connection else { throw Item.Failure.account }
            try connection.validate()
            if let prior = tasks.first(where: { !$0.closed && $0.digest == parsed.digest }) {
                activeID = prior.id
                problem = "已打开同一原表的进行中任务，无需重复创建。"
                return
            }
            deadline = Date().addingTimeInterval(7 * 86400)
            preview = parsed
        } catch { handle(error) }
    }

    func create() async {
        guard !busy, let source = preview, let client = connection else { return }
        let date = deadline
        preview = nil
        busy = true
        do {
            try client.validate()
            let task = try await Task.detached(priority: .userInitiated) {
                try DutyHoursFiles.prepare(source, deadline: date, scope: client.scope)
            }.value
            try client.validate()
            tasks.insert(task, at: 0)
            activeID = task.id
            busy = false
            await perform("create")
        } catch { busy = false; handle(error) }
    }

    @discardableResult
    func perform(_ action: String, ref: String? = nil, extensionDate: Date? = nil) async -> Bool {
        guard !busy, let original = active, let client = connection else { return false }
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            if action == "delete" {
                if !original.expired { _ = try await client.update(original, action: action) }
                try client.validate()
                try DutyHoursFiles.remove(original, scope: client.scope)
                tasks.removeAll { $0.id == original.id }
                activeID = nil
                return true
            }
            let item = try await client.update(original, action: action, ref: ref, extensionDate: extensionDate)
            try client.validate()
            try DutyHoursFiles.save(item, scope: client.scope)
            guard let index = tasks.firstIndex(where: { $0.id == item.id }) else { return false }
            tasks[index] = item
            return true
        } catch { handle(error); return false }
    }

    func export(_ snapshot: Item) async {
        guard !busy, let client = connection, activeID == snapshot.id else { return }
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            let kind = snapshot.exportKind
            let file = try await Task.detached(priority: .userInitiated) {
                try DutyHoursFiles.export(snapshot, scope: client.scope, kind: kind)
            }.value
            exportDirectory = file.deletingLastPathComponent()
            try client.validate()
            guard activeID == snapshot.id, connection?.scope == client.scope else { cleanup(); return }
            share = Share(content: file)
        } catch { cleanup(); handle(error) }
    }

    func showBreakdown(_ person: Item.Participant) async {
        guard !busy, let task = active, let client = connection, let submission = task.submission(person),
              submission.accepted, let values = submission.values else { return }
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            let projects = try await Task.detached {
                try DutyHoursFiles.readOriginal(task, scope: client.scope).lines.filter { $0.employeeID == person.employeeID }
            }.value
            try client.validate()
            guard projects.map(\.row) == person.rows, projects.count == values.count else { throw Item.Failure.mismatch }
            breakdown = .init(name: person.name, projects: projects, values: values, months: task.months)
        } catch { handle(error) }
    }

    func cleanup() {
        if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
        exportDirectory = nil
    }

    func invite(_ task: Item, remind: Bool = false, copy: Bool = false) {
        guard !busy, let client = connection, !task.closed, task.status != nil else { return }
        do {
            try client.validate()
            guard let secret = Keychain.connectorToken(for: DutyHoursFiles.keyID(client.scope, task.id)) else {
                throw Item.Failure.local
            }
            let address = client.origin + "/hours/" + task.id + "#" + secret
            if copy {
                UIPasteboard.general.setItems([[UTType.plainText.identifier: address]],
                                             options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
                ToastCenter.shared.show("链接已复制，3 分钟内可粘贴", style: .success)
                return
            }
            let header = remind ? "请尚未提交或已退回的同事及时填报" : "请大家按项目填写出勤天数"
            share = Share(content: "\(task.title)\n\(header)，截止 \(task.deadline.formatted(date: .abbreviated, time: .shortened))。请在微信中输入本人姓名和工号，链接请勿外传。\n\(address)")
        } catch { handle(error) }
    }
}

struct DutyHoursView: View {
    let department: String
    @StateObject private var desk = HoursDesk()
    @State private var picking = false

    var body: some View {
        VStack(spacing: 0) {
            if let task = desk.active {
                HoursDetail(desk: desk, task: task).id(task.id)
            } else {
                List {
                    Section {
                        Button { picking = true } label: {
                            Label("导入上级原表", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!desk.loaded || desk.busy || AppStore.isDemo)
                        .accessibilityIdentifier("hours.import")
                        if desk.busy { ProgressView("正在核对原表…") }
                        if !desk.loaded {
                            Button("连接填报服务") {
                                Task {
                                    do {
                                        let store = WuMindStore.shared
                                        guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted,
                                              store.gatewayBaseURL == WuMindGatewayConfiguration.bundledAddress()
                                        else { throw DutyHoursCollection.Failure.server }
                                        if store.managedAccountID.isEmpty {
                                            _ = try await store.ensureManagedAccount(displayName: "部门填报人")
                                        }
                                        await desk.load(department)
                                    } catch { desk.handle(error) }
                                }
                            }
                            Text("复用本机 WuMind 内置账号。首次连接可创建填报身份，不调用模型。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("工时填报").font(.title3.bold()).foregroundStyle(.primary)
                    } footer: {
                        Text(AppStore.isDemo ? "演示模式仅展示入口，不上传表格。" : "选择空白 .xlsx 原表，核对月份和人员后生成微信群链接。仅本机保留原表，请勿卸载。")
                    }
                    if !desk.tasks.isEmpty {
                        Section("本机任务") {
                            ForEach(desk.tasks) { task in
                                Button {
                                    desk.activeID = task.id
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(task.title).font(.headline)
                                            Text(task.originalName).font(.caption).foregroundStyle(.secondary)
                                            Text(task.status == nil ? "未确认创建 · 点此重试" :
                                                 "\(task.closed ? "已截止" : "收集中")  ·  \(task.count)/\(task.participants.count) 人已交")
                                                .font(.subheadline).foregroundStyle(DS.Palette.accent)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .task { await desk.load(department) }
        .onReceive(NotificationCenter.default.publisher(for: .hoursAccountChanged)) { _ in
            Task { await desk.load(department) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
            switch result {
            case .success(let url): Task { await desk.inspect(url) }
            case .failure: desk.problem = "无法打开原表，请先下载到「文件」再选择。"
            }
        }
        .sheet(isPresented: Binding(get: { desk.preview != nil }, set: { if !$0 { desk.preview = nil } })) {
            if let source = desk.preview { HoursPreview(desk: desk, source: source) }
        }
        .sheet(item: $desk.share, onDismiss: { desk.cleanup() }) { share in ActivityView(items: [share.content]) }
        .alert("工时填报", isPresented: Binding(get: { desk.problem != nil }, set: { if !$0 { desk.problem = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(desk.problem ?? "") }
        .onDisappear { if desk.share == nil { desk.cleanup() } }
    }
}

private struct HoursPreview: View {
    @ObservedObject var desk: HoursDesk
    let source: DutyHoursImport
    @State private var consent = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(source.name).font(.headline)
                    LabeledContent("员工人数", value: String(source.people))
                    LabeledContent("项目行数（含隐藏行）", value: String(source.workbook.lines.count))
                    ForEach(source.workbook.months, id: \.key) { month in
                        LabeledContent(month.key, value: "核对 \(month.days) 天")
                    }
                } header: { Text("原表内容") }
                Section {
                    DatePicker("截止时间", selection: $desk.deadline,
                               in: Date()...Date().addingTimeInterval(179 * 86400))
                    Toggle("已获授权使用测试服务收集此表", isOn: $consent)
                } footer: {
                    Text("原表、姓名和工号保留在本机。测试服务保存校验摘要、加密项目和按随机编号汇总的天数，截止 30 天后清理。群链接加姓名和工号可访问个人项目，仅限内部分享。")
                }
                Button { Task { await desk.create() } } label: {
                    Text("创建填报链接").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).disabled(!consent || desk.busy)
            }
            .navigationTitle("核对填报任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { desk.preview = nil } }
            }
        }
    }
}

private struct HoursDetail: View {
    @ObservedObject var desk: HoursDesk
    let task: DutyHoursCollection
    @Environment(\.scenePhase) private var phase
    @State private var filter = Filter.all
    @State private var decision: Decision?
    @State private var extending = false
    @State private var extensionDate = Date()
    @State private var selected: DutyHoursCollection.Participant?

    private enum Filter: String, CaseIterable { case all = "全部", pending = "待提交", review = "需核对" }
    private enum Decision: String, Identifiable {
        case close = "结束收集", archive = "删除任务", export = "按原表导出", sendBack = "退回重填"
        var id: String { rawValue }
    }
    private var people: [DutyHoursCollection.Participant] {
        switch filter {
        case .all: return task.participants
        case .pending: return task.pending
        case .review: return task.exceptions
        }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Button { desk.activeID = nil } label: { Label("全部任务", systemImage: "chevron.left") }
                    Spacer()
                    if desk.busy { ProgressView() }
                    Menu {
                        if task.status != nil {
                            Button("按原表导出 Excel") { prepareExport() }
                        }
                        if task.status != nil && !task.expired {
                            Button("刷新汇总") { Task { await desk.perform("status") } }
                            if !task.closed {
                                Button("复制群链接") { desk.invite(task, copy: true) }
                            }
                            if !task.closed && !task.pending.isEmpty {
                                Button("分享催报通知") { desk.invite(task, remind: true) }
                            }
                            if task.status?.closed != true {
                                Button("延长截止时间") {
                                    extensionDate = max(Date(), task.deadline).addingTimeInterval(86400)
                                    extending = true
                                }
                            }
                            if task.status?.closed != true && task.complete {
                                Button("结束收集") { decision = .close }
                            }
                        }
                        Button("删除任务", role: .destructive) { decision = .archive }
                    } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("管理工时任务")
                }
                .buttonStyle(.borderless)
                .disabled(desk.busy)
                summary
                if task.status == nil {
                    Button("重试创建链接") { Task { await desk.perform("create") } }
                        .disabled(desk.busy || task.expired)
                } else {
                    actions
                }
            } footer: {
                if task.status == nil {
                    Text("创建结果未确认，原表已保留。重试会使用同一任务编号。")
                } else if task.expired {
                    Text("在线保存期已结束，当前仅显示本机最后一次汇总。")
                } else {
                    Text("导出不会结束收集。收齐后可在菜单中结束收集，截止 30 天后清理在线记录。")
                }
            }
            if task.status != nil {
                Section {
                    Picker("筛选", selection: $filter) {
                        ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if people.isEmpty { Text("没有符合条件的成员").foregroundStyle(.secondary) }
                    ForEach(people) { person in participant(person) }
                }
            }
        }
        .refreshable {
            if task.status != nil && !task.expired { await desk.perform("status") }
        }
        .task(id: "\(phase)-\(task.status != nil)") {
            guard phase == .active, task.status != nil, !task.expired, task.status?.closed != true else { return }
            while !Task.isCancelled {
                if let item = desk.active, item.id == task.id, item.status?.closed != true,
                   Date().timeIntervalSince(item.lastSync ?? .distantPast) >= 25,
                   desk.share == nil, desk.problem == nil, desk.breakdown == nil, decision == nil, !extending {
                    await desk.perform("status")
                }
                if desk.active?.closed == true { return }
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }
        .sheet(item: $desk.breakdown) { detail in
            HoursProjectSheet(detail: detail)
        }
        .sheet(isPresented: $extending) {
            NavigationStack {
                Form {
                    DatePicker("新截止时间", selection: $extensionDate,
                               in: max(Date(), task.deadline)...)
                    Button("确认延期") {
                        extending = false
                        Task { await desk.perform("extend", extensionDate: extensionDate) }
                    }.disabled(extensionDate <= task.deadline || extensionDate.timeIntervalSinceNow >= 180 * 86400)
                }
                .navigationTitle("延长截止时间")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { extending = false } } }
            }
        }
        .confirmationDialog(decision?.rawValue ?? "核对任务", isPresented: Binding(
            get: { decision != nil }, set: { if !$0 { decision = nil } }
        ), titleVisibility: .visible, presenting: decision) { choice in
            switch choice {
            case .archive:
                Button("删除原表、链接和全部记录", role: .destructive) { Task { await desk.perform("delete") } }
            case .close:
                Button("确认结束", role: .destructive) { Task { await desk.perform("close") } }
            case .export:
                Button("生成 Excel") { Task { await desk.export(task) } }
            case .sendBack:
                Button("确认退回", role: .destructive) {
                    if let selected { Task { await desk.perform("return", ref: selected.id) } }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { choice in
            switch choice {
            case .archive: Text("删除后群链接失效，本机原表和在线填报记录无法恢复。")
            case .close: Text("结束后所有成员都无法再修改，请先核对差异。")
            case .sendBack: Text("请通知\(selected?.name ?? "该成员")重新填写。重填前不计入汇总。")
            case .export: Text(exportMessage)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(task.title).font(.headline)
            Text(task.originalName).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text("\(task.count) / \(task.participants.count)").font(.title2.bold().monospacedDigit())
                Text("人已交").foregroundStyle(.secondary)
                Spacer()
                Text(task.closed ? "已截止" : "收集中").font(.subheadline.bold())
            }
            ProgressView(value: Double(task.count), total: Double(max(1, task.participants.count)))
                .tint(DS.Palette.accent)
            Text("待提交 \(task.pending.count) 人  ·  需核对 \(task.exceptions.count) 人").font(.subheadline)
            ForEach(task.months.indices, id: \.self) { index in
                LabeledContent(task.months[index].key + " 合计", value: task.total(index).formatted() + " 天")
            }
            Text("截止 \(task.deadline.formatted(date: .abbreviated, time: .shortened))").font(.caption)
            if let updated = task.lastSync {
                Text("更新于 \(updated.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }

    private func prepareExport() {
        Task {
            // Confirm the exact snapshot that will be written. A failed refresh
            // never silently falls back to an older local copy.
            if !task.expired && task.status?.closed != true {
                guard await desk.perform("status") else { return }
            }
            guard desk.activeID == task.id else { return }
            decision = .export
        }
    }

    private var exportMessage: String {
        var message = "已交 \(task.count)/\(task.participants.count) 人。"
        if task.exportKind == .cached {
            let time = task.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? "时间未知"
            message += "在线记录已过期，仅导出本机记录（\(time)），可能缺少后续提交。"
        }
        if !task.complete { message += "未交、已退回的工时留空。" }
        if !task.exceptions.isEmpty { message += "\(task.exceptions.count) 人需核对，保留实际填报值。" }
        message += "原表筛选会保留，查看全员请清除筛选。可在分享面板选「存储到文件」。"
        return message
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button { prepareExport() } label: {
                Label("按原表导出 Excel", systemImage: "tablecells").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.bordered).accessibilityIdentifier("hours.export")
            if !task.closed {
                Button { desk.invite(task) } label: {
                    Label("分享填报链接", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent)
            }
        }.disabled(desk.busy)
    }

    @ViewBuilder private func participant(_ person: DutyHoursCollection.Participant) -> some View {
        let submission = task.submission(person)
        let review = task.needsReview(person)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(person.name).font(.headline)
                Text(person.employeeID).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if submission?.returned == true { Text("已退回").foregroundStyle(.orange) }
                else if review { Text("需核对").foregroundStyle(.orange) }
                else if submission?.accepted == true { Text("已提交").foregroundStyle(.green) }
                else { Text("未提交").foregroundStyle(.secondary) }
            }
            if let submission, submission.accepted {
                ForEach(task.months.indices, id: \.self) { i in
                    let actual = Double(submission.hundredths(i)) / 100
                    let month = task.months[i]
                    LabeledContent(month.key, value: "\(actual.formatted()) / \(month.days) 天").font(.subheadline)
                }
                HStack {
                    Button("项目明细") { Task { await desk.showBreakdown(person) } }
                    Spacer()
                    if !task.closed {
                        Button("退回重填") { selected = person; decision = .sendBack }
                    }
                }.buttonStyle(.borderless).disabled(desk.busy).frame(minHeight: 44)
            }
        }.padding(.vertical, 4)
    }
}

private struct HoursProjectSheet: View {
    let detail: HoursDesk.Breakdown
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(detail.projects.indices, id: \.self) { index in
                projectRow(detail.projects[index], values: detail.values[index])
            }
            .navigationTitle(detail.name + " · 项目明细")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func projectRow(_ project: DutyHoursWorkbook.Line, values: [Double]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(project.projectName).font(.headline)
            Text(project.projectID).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            ForEach(detail.months.indices, id: \.self) { index in
                LabeledContent(detail.months[index].key, value: values[index].formatted() + " 天")
            }
        }
    }
}

extension Notification.Name {
    static let hoursAccountChanged = Notification.Name("duty.hours.account.changed")
}
