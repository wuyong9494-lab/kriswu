import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook

@MainActor
private final class HoursDesk: ObservableObject {
    typealias Item = DutyHoursCollection
    @Published var tasks: [Item] = []
    @Published var activeID: String?
    @Published var changes: DutyHoursRollover.Differences?
    @Published var preview: DutyHoursImport?
    @Published var deadline = Date().addingTimeInterval(7 * 86400)
    @Published var busy = false
    @Published var problem: String?
    @Published var share: Share?
    @Published var loaded = false
    @Published var table: Report?
    struct Report: Identifiable {
        let id = UUID()
        let snapshot: Item
        let person: Item.Participant?
        let rows: [Item.TableRow]
    }
    // A file picker and a detached import can both outlive the current login.
    private(set) var session = UUID()
    private var presentation = UUID()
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
        let loading = UUID()
        session = loading
        presentation = UUID()
        tasks = []
        activeID = nil
        table = nil
        preview = nil
        changes = nil
        share = nil
        cleanup()
        connection = nil
        loaded = false
        guard !AppStore.isDemo else { loaded = true; return }
        do {
            let client = try DutyHoursConnection(department: department)
            let saved = try await Task.detached { try DutyHoursFiles.load(client.scope) }.value
            guard session == loading else { return }
            try Task.checkCancellation()
            try client.validate()
            connection = client
            tasks = saved.items
            loaded = true
            problem = saved.unavailable > 0 ? "有 \(saved.unavailable) 份本机任务暂时无法读取，原文件已保留。请解锁后重新打开，勿重复建表。" : nil
        } catch { if session == loading { handle(error) } }
    }

    func inspect(_ url: URL) async {
        guard !busy, let client = connection else { return }
        let importing = session
        busy = true
        defer { busy = false }
        do {
            let parsed = try await Task.detached(priority: .userInitiated) { try DutyHoursImport(url: url) }.value
            guard session == importing else { return }
            try client.validate()
            if let prior = tasks.first(where: { !$0.closed && $0.digest == parsed.digest }) {
                activeID = prior.id
                problem = "已打开同一原表的进行中任务，无需重复创建。"
                return
            }
            deadline = Date().addingTimeInterval(7 * 86400)
            changes = DutyHoursRollover(tasks, before: parsed.workbook.months)?.compare(parsed.workbook)
            preview = parsed
        } catch { if session == importing { handle(error) } }
    }

    func create() async {
        guard !busy, let source = preview, let client = connection else { return }
        let date = deadline
        let creating = session
        preview = nil
        busy = true
        do {
            try client.validate()
            let task = try await Task.detached(priority: .userInitiated) {
                try DutyHoursFiles.prepare(source, deadline: date, scope: client.scope)
            }.value
            guard session == creating else { busy = false; return }
            try client.validate()
            tasks.insert(task, at: 0)
            activeID = task.id
            busy = false
            await perform("create")
        } catch {
            busy = false
            if session == creating { handle(error) }
        }
    }

    @discardableResult
    func perform(_ action: String, ref: String? = nil, extensionDate: Date? = nil,
                 expectedVersion: Int? = nil) async -> Bool {
        guard !busy, let original = active, let client = connection else { return false }
        if let expectedVersion, original.status?.members.first(where: { $0.ref == ref })?.version != expectedVersion {
            problem = "该成员已重新提交，请核对最新记录。"
            return false
        }
        let started = session
        let history = action == "create" || action == "enhance"
            ? DutyHoursRollover(tasks, before: original.months) : nil
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            if action == "delete" {
                if !original.expired { _ = try await client.update(original, action: action) }
                try client.validate()
                guard session == started else { return false }
                try DutyHoursFiles.remove(original, scope: client.scope)
                tasks.removeAll { $0.id == original.id }
                activeID = nil
                return true
            }
            let item = try await client.update(original, action: action, ref: ref, extensionDate: extensionDate, rollover: history)
            guard session == started else { return false }
            try client.validate()
            try DutyHoursFiles.save(item, scope: client.scope)
            guard let index = tasks.firstIndex(where: { $0.id == item.id }) else { return false }
            tasks[index] = item
            // New imports include consent for the catalog. Older invitations
            // stay unchanged until the organizer enables it from the task.
            if action == "create", original.invitation.format == 2, !item.enhanced, !item.closed {
                let enabled = try await client.update(item, action: "enhance", rollover: history)
                guard session == started else { return false }
                try client.validate()
                guard let updated = tasks.firstIndex(where: { $0.id == enabled.id }) else { return false }
                try DutyHoursFiles.save(enabled, scope: client.scope)
                tasks[updated] = enabled
            }
            return true
        } catch {
            if session == started { handle(error) }
            return false
        }
    }

    func review(_ person: Item.Participant, version: Int, approved: Bool) async {
        guard !busy, var item = active, let client = connection,
              let index = tasks.firstIndex(where: { $0.id == item.id }) else { return }
        let started = session
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            try item.setReviewed(approved, for: person, version: version)
            let updated = item
            try await Task.detached(priority: .userInitiated) {
                try DutyHoursFiles.save(updated, scope: client.scope)
            }.value
            guard session == started else { return }
            try client.validate()
            tasks[index] = updated
        } catch { if session == started { handle(error) } }
    }

    func leaveDetail() {
        presentation = UUID()
        if share == nil && table == nil { cleanup() }
    }

    func export(_ snapshot: Item) async {
        let started = presentation
        guard !busy, let client = connection, activeID == snapshot.id else { return }
        guard active?.matchesForExport(snapshot) == true else {
            problem = "汇总有变化，请重新查看后导出。"
            return
        }
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            let kind = snapshot.exportKind
            let file = try await Task.detached(priority: .userInitiated) {
                try DutyHoursFiles.export(snapshot, scope: client.scope, kind: kind)
            }.value
            guard started == presentation, !Task.isCancelled else {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                return
            }
            exportDirectory = file.deletingLastPathComponent()
            try client.validate()
            guard activeID == snapshot.id, connection?.scope == client.scope else { cleanup(); return }
            // An open task may change while Excel is being generated. Never
            // offer its previous version as the current delivery.
            if kind != .cached, snapshot.status?.closed != true {
                let fresh = try await client.update(snapshot, action: "status")
                guard started == presentation, activeID == snapshot.id, !Task.isCancelled else { cleanup(); return }
                try client.validate()
                try DutyHoursFiles.save(fresh, scope: client.scope)
                if let index = tasks.firstIndex(where: { $0.id == fresh.id }) { tasks[index] = fresh }
                guard fresh.matchesForExport(snapshot), fresh.exportKind == kind else {
                    cleanup()
                    let changed = fresh.changedParticipants(since: snapshot)
                    let who = changed.prefix(3).map(\.name).joined(separator: "、")
                    let reason = who.isEmpty ? "任务状态已变化" : "\(who)等 \(changed.count) 人有更新"
                    problem = "导出时" + reason + "，已刷新汇总。请核对后重新导出。"
                    return
                }
            }
            share = Share(content: file)
        } catch { if started == presentation { cleanup(); handle(error) } }
    }

    func showTable(_ person: Item.Participant? = nil) async {
        guard !busy, let current = active, let client = connection, current.status != nil else { return }
        if person == nil, !current.expired, current.status?.closed != true,
           Date().timeIntervalSince(current.lastSync ?? .distantPast) > 10 {
            guard await perform("status") else { return }
        }
        guard let task = active, task.id == current.id else { return }
        busy = true
        defer { busy = false }
        do {
            try client.validate()
            let report = try await Task.detached(priority: .userInitiated) {
                var snapshot = task
                if snapshot.profiles == nil {
                    try snapshot.index(DutyHoursFiles.readOriginal(task, scope: client.scope))
                }
                let rows = try snapshot.tableRows().filter { person == nil || $0.person.id == person?.id }
                return Report(snapshot: snapshot, person: person, rows: rows)
            }.value
            try client.validate()
            guard activeID == task.id, connection?.scope == client.scope else { return }
            table = report
        } catch { handle(error) }
    }

    func previewFile(_ snapshot: Item) async throws -> URL {
        guard !busy, let client = connection, table?.snapshot.id == snapshot.id else { throw Item.Failure.account }
        busy = true
        defer { busy = false }
        try client.validate()
        let file = try await Task.detached(priority: .userInitiated) {
            try DutyHoursFiles.export(snapshot, scope: client.scope, kind: snapshot.exportKind)
        }.value
        do {
            try client.validate()
            guard table?.snapshot.id == snapshot.id, connection?.scope == client.scope else { throw Item.Failure.account }
            return file
        } catch {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
    }

    func keepPreview(_ url: URL) {
        cleanup()
        exportDirectory = url.deletingLastPathComponent()
    }

    func cleanup() {
        if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
        exportDirectory = nil
    }

    enum LinkAction { case share, copy, remind, card }

    func remind(_ task: Item) async {
        guard activeID == task.id, await perform("status"),
              let latest = active, latest.id == task.id else { return }
        guard !latest.pending.isEmpty else { problem = "已收齐，无需再催报。"; return }
        invite(latest, .remind)
    }

    func invite(_ task: Item, _ action: LinkAction) {
        guard !busy, activeID == task.id, let client = connection, task.status != nil else { return }
        guard !task.closed else {
            problem = task.status?.closed == true ? "收集已结束，无法分享。" : "已到截止时间。请先延长截止时间，再分享。"
            return
        }
        do {
            try client.validate()
            guard let secret = Keychain.connectorToken(for: DutyHoursFiles.keyID(client.scope, task.id)),
                  secret.utf8.count == 64, secret.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
                throw Item.Failure.local
            }
            let address = client.origin + "/hours/" + task.id + "#" + secret
            switch action {
            case .copy:
                UIPasteboard.general.setItems([[UTType.plainText.identifier: address]],
                                             options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
                ToastCenter.shared.show("链接已复制，3 分钟内可粘贴", style: .success)
            case .card:
                guard let image = DutyHoursInvitationCard.render(task, address: address) else {
                    problem = "邀请卡生成失败，请用「分享群链接」发送原链接。"
                    return
                }
                share = Share(content: SharePayload(image, title: "工时填报邀请卡", preview: image))
            case .share, .remind:
                let message = task.invitationMessage(address: address, reminder: action == .remind)
                let text = action == .remind ? "待交 \(task.pending.count) 人 · " + message : message
                // A single plain-text item preserves the link for WeChat. No URL preview fetch.
                share = Share(content: SharePayload(text, title: task.invitationPeriod + "工时填报",
                                                    preview: UIImage(named: "DutyHoursMark")))
            }
        } catch { handle(error) }
    }
}

struct DutyHoursView: View {
    let department: String
    @StateObject private var desk = HoursDesk()
    @State private var picking = false
    @State private var pickerSession: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if let task = desk.active {
                HoursDetail(desk: desk, task: task).id(task.id)
            } else {
                List {
                    Section {
                        Button {
                            pickerSession = desk.session
                            picking = true
                        } label: {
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
                                            Text(task.invitationPeriod + "工时填报").font(.headline)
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
            pickerSession = nil
            picking = false
            Task { await desk.load(department) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
            guard let pickerSession, pickerSession == desk.session else { return }
            switch result {
            case .success(let url):
                Task {
                    guard pickerSession == desk.session else { return }
                    await desk.inspect(url)
                }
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
        .onDisappear { desk.leaveDetail() }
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
                    LabeledContent("可选项目", value: "\(source.workbook.catalog.count) 项")
                    if let changes = desk.changes {
                        LabeledContent("对比上期封存表", value: "新增 \(changes.added) · 移出 \(changes.removed) · 变化 \(changes.changed)")
                        Text("仅向本人推荐上月用过且本期仍有效的目录项目，不带入天数。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("原表已填离职", value: "\(Set(source.workbook.lines.filter { !$0.departure.isEmpty }.map(\.employeeID)).count) 人")
                    ForEach(source.workbook.months, id: \.key) { month in
                        LabeledContent(month.key, value: "核对 \(month.days) 天")
                    }
                } header: { Text("原表内容") }
                Section {
                    DatePicker("截止时间", selection: $desk.deadline,
                               in: Date()...Date().addingTimeInterval(179 * 86400))
                    Toggle("已获授权使用测试服务收集此表", isOn: $consent)
                } footer: {
                    Text("填报人可搜索项目清单、补充新项目和离职时间。原表、姓名和工号留在本机，项目和任职信息加密传输。持群链接并通过姓名、工号核对的人可查看清单及本人信息。仅限内部分享，截止 30 天后清理。")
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
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var filter = Filter.all
    @State private var jump = UUID()
    @State private var exportSnapshot: DutyHoursCollection?
    @State private var selectedVersion: Int?
    @State private var search = ""
    @State private var decision: Decision?
    @State private var extending = false
    @State private var extensionDate = Date()
    @State private var selected: DutyHoursCollection.Participant?

    private enum Filter: String, CaseIterable {
        case all = "全部", sent = "已交", checked = "已核对", pending = "待交", review = "需核对"
    }
    private enum Decision: String, Identifiable {
        case close = "结束收集", archive = "删除任务", export = "按原表导出", sendBack = "退回重填"
        case enhance = "启用新项目与离职填报"
        var id: String { rawValue }
    }
    private var people: [DutyHoursCollection.Participant] {
        let candidates: [DutyHoursCollection.Participant]
        switch filter {
        case .all: candidates = task.participants
        case .sent: candidates = task.participants.filter { task.submission($0)?.accepted == true }
        case .checked: candidates = task.checked
        case .pending: candidates = task.pending
        case .review: candidates = task.exceptions
        }
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? candidates : candidates.filter {
            $0.name.localizedStandardContains(term) || $0.employeeID.localizedStandardContains(term)
        }
    }

    var body: some View {
        ScrollViewReader { scroll in
            content.onChange(of: jump) { _ in
                scroll.scrollTo("hours.roster", anchor: .top)
            }
        }
    }

    private func select(_ value: Filter) {
        search = ""
        filter = value
        jump = UUID()
    }

    private var rosterPicker: some View {
        Picker("筛选", selection: $filter) {
            ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var content: some View {
        List {
            Section {
                HStack {
                    Button { desk.leaveDetail(); desk.activeID = nil } label: { Label("全部任务", systemImage: "chevron.left") }
                    Spacer()
                    if desk.busy { ProgressView() }
                    Menu {
                        if task.status != nil {
                            Button("查看填报表") { Task { await desk.showTable() } }
                            Button("按原表导出 Excel") { prepareExport() }
                        }
                        if task.status != nil && !task.expired {
                            Button("刷新汇总") { Task { await desk.perform("status") } }
                            if !task.closed {
                                Button("分享群链接") { desk.invite(task, .share) }
                                Button("分享邀请卡") { desk.invite(task, .card) }
                                Button("复制群链接") { desk.invite(task, .copy) }
                            }
                            if !task.closed && !task.pending.isEmpty {
                                Button("分享催报通知") { Task { await desk.remind(task) } }
                            }
                            if task.status?.closed != true {
                                Button("延长截止时间") {
                                    extensionDate = max(Date(), task.deadline).addingTimeInterval(86400)
                                    extending = true
                                }
                            }
                            if task.status?.closed != true && task.complete {
                                Button("结束收集") {
                                    if task.readyForDelivery { decision = .close }
                                    else { select(.review); desk.problem = "先核对异常，结束后无法退回重填。" }
                                }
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
                    ViewThatFits(in: .horizontal) {
                        if textSize < .xLarge {
                            rosterPicker.pickerStyle(.segmented).frame(minWidth: 282)
                        }
                        HStack {
                            Text("查看名单")
                            Spacer()
                            rosterPicker.pickerStyle(.menu)
                        }
                    }.id("hours.roster")
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("姓名或工号", text: $search).autocorrectionDisabled()
                        if !search.isEmpty {
                            Button("清除") { search = "" }.buttonStyle(.borderless)
                        }
                    }
                    if people.isEmpty { Text("没有符合条件的成员").foregroundStyle(.secondary) }
                    ForEach(people) { person in participant(person) }
                }
            }
        }
        .refreshable {
            if task.status != nil && !task.expired { await desk.perform("status") }
        }
        .task(id: "\(phase)-\(task.status != nil)-\(task.deadline.timeIntervalSince1970)") {
            guard phase == .active, task.status != nil, !task.expired, task.status?.closed != true else { return }
            while !Task.isCancelled {
                if let item = desk.active, item.id == task.id, item.status?.closed != true,
                   Date().timeIntervalSince(item.lastSync ?? .distantPast) >= 25,
                   desk.share == nil, desk.problem == nil, desk.table == nil, decision == nil, !extending {
                    await desk.perform("status")
                }
                if desk.active?.closed == true { return }
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }
        .sheet(item: $desk.table, onDismiss: { desk.cleanup() }) { report in
            HoursProjectSheet(desk: desk, report: report)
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
            case .enhance:
                Button("在原链接启用") { Task { await desk.perform("enhance") } }
            case .archive:
                Button("删除原表、链接和全部记录", role: .destructive) { Task { await desk.perform("delete") } }
            case .close:
                Button("确认结束", role: .destructive) { Task { await desk.perform("close") } }
            case .export:
                Button("生成 Excel") {
                    if let exportSnapshot { Task { await desk.export(exportSnapshot) } }
                }
                if !task.exceptions.isEmpty { Button("先看需核对") { select(.review) } }
                if !task.pending.isEmpty { Button("查看待交名单") { select(.pending) } }
            case .sendBack:
                Button("确认退回", role: .destructive) {
                    guard let selected, let selectedVersion,
                          desk.active?.submission(selected)?.version == selectedVersion else {
                        desk.problem = "提交已变化，请重新核对后退回。"
                        return
                    }
                    Task { await desk.perform("return", ref: selected.id, expectedVersion: selectedVersion) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { choice in
            switch choice {
            case .enhance:
                Text("已交数据和链接不变。启用后通过姓名、工号核对的填报人可搜索原表项目清单，查看本人任职时间并补填。有匹配的上期封存表时，会向本人推荐仍有效的项目编号。请确认已获授权，提醒大家重新打开原链接。")
            case .archive: Text("删除后群链接失效，本机原表和在线填报记录无法恢复。")
            case .close: Text("结束后所有成员都无法再修改，请先核对差异。")
            case .sendBack: Text("请通知\(selected?.name ?? "该成员")重新填写。重填前不计入汇总。")
            case .export: Text(exportMessage)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(task.invitationPeriod + "工时填报").font(.headline)
            Text(task.originalName).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Button { select(.sent) } label: {
                    Text("\(task.count) / \(task.participants.count)").font(.title2.bold().monospacedDigit()) +
                    Text(" 人已交").font(.subheadline)
                }
                .buttonStyle(.plain)
                .disabled(task.status == nil)
                .accessibilityHint("查看已交人员")
                Spacer()
                Text(task.status?.closed == true ? "已封存" : task.closed ? "已截止" : "收集中").font(.subheadline.bold())
            }
            ProgressView(value: Double(task.count), total: Double(max(1, task.participants.count)))
                .tint(DS.Palette.accent)
            if task.status != nil {
                let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    metric("已核对", task.checked.count, .checked)
                    metric("待交", task.pending.count, .pending)
                    metric("需核对", task.exceptions.count, .review)
                }
            }
            if task.enhanced {
                Text("新增 \(task.additionCount) 项  ·  离职 \(task.participants.filter { !task.departure($0).isEmpty }.count) 人")
                    .font(.subheadline)
            }
            ForEach(task.months.indices, id: \.self) { index in
                LabeledContent(task.months[index].key + " 合计", value: task.total(index).formatted() + " 天")
            }
            Text("截止 \(task.invitationDeadline) · 北京时间").font(.caption)
            if let updated = task.lastSync {
                Text("更新于 \(updated.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 4)
    }

    private func metric(_ label: String, _ count: Int, _ value: Filter) -> some View {
        Button { select(value) } label: {
            HStack(spacing: 4) {
                Text(label)
                Text(String(count)).monospacedDigit().bold()
                Image(systemName: "chevron.right").font(.caption2)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(DS.Palette.accent)
            .background(DS.Palette.accent.opacity(filter == value ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(count) 人")
        .accessibilityIdentifier("hours.count." + value.rawValue)
    }

    private func prepareExport() {
        Task {
            // Confirm the exact snapshot that will be written. A failed refresh
            // never silently falls back to an older local copy.
            if !task.expired && task.status?.closed != true {
                guard await desk.perform("status") else { return }
            }
            guard let latest = desk.active, latest.id == task.id else { return }
            exportSnapshot = latest
            decision = .export
        }
    }

    private var exportMessage: String {
        guard let task = exportSnapshot else { return "请重新打开汇总。" }
        let label = task.readyForDelivery ? "交付副本" : (task.exportKind == .cached ? "本机记录" : task.complete ? "待核对表" : "进度表")
        var message = label + " · 已交 \(task.count)/\(task.participants.count) 人，待交 \(task.pending.count) 人。\n"
        message += task.months.indices.map { task.months[$0].key + " 合计 " + task.total($0).formatted() + " 天" }
            .joined(separator: "\n") + "\n"
        if task.exportKind == .cached {
            let time = task.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? "时间未知"
            message += "在线记录已过期，仅导出本机记录（\(time)），可能缺少后续提交。"
        }
        if !task.complete { message += "未交、退回或无法读取的工时留空。" }
        if task.additionCount > 0 { message += "表尾追加 \(task.additionCount) 行新项目。" }
        if !task.exceptions.isEmpty { message += "\(task.exceptions.count) 人需核对。" }
        message += "导出后会回读原表格式与数值。原筛选将保留，查看全员请清除筛选。"
        if task.status?.closed != true && !task.expired { message += "导出不结束收集。" }
        return message
    }

    private var actions: some View {
        let layout = textSize >= .xLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(spacing: 8) {
            Button { Task { await desk.showTable() } } label: {
                Label("查看填报表", systemImage: "tablecells").frame(maxWidth: .infinity, minHeight: 44)
            }.buttonStyle(.borderedProminent).accessibilityIdentifier("hours.table")
            layout {
                taskButton("导出 Excel", icon: "square.and.arrow.down") { prepareExport() }
                    .accessibilityIdentifier("hours.export")
                if !task.closed {
                    taskButton("分享群链接", icon: "square.and.arrow.up") { desk.invite(task, .share) }
                        .accessibilityIdentifier("hours.share")
                }
            }
            if !task.enhanced && !task.closed {
                Button("启用新项目与离职填报") { decision = .enhance }
                    .buttonStyle(.borderless).frame(minHeight: 44)
            }
        }.disabled(desk.busy)
    }

    private func taskButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).imageScale(.small).accessibilityHidden(true)
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(DS.Palette.accent)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(DS.Palette.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func participant(_ person: DutyHoursCollection.Participant) -> some View {
        let submission = task.submission(person)
        let review = task.needsReview(person)
        let reasons = task.reviewReasons(person)
        let approved = task.isReviewed(person)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(person.name).font(.headline)
                Text(person.employeeID).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if submission?.returned == true { Text("已退回").foregroundStyle(.orange) }
                else if review { Text("需核对").foregroundStyle(.orange) }
                else if approved { Text("已核对").foregroundStyle(.green) }
                else if submission?.accepted == true { Text("已提交").foregroundStyle(.green) }
                else { Text("未提交").foregroundStyle(.secondary) }
            }
            if !task.departure(person).isEmpty {
                Text("离职时间 \(task.departure(person))").font(.subheadline)
            }
            if let submission, submission.accepted {
                if !submission.additions.isEmpty {
                    Text("新增 \(submission.additions.count) 个项目").font(.subheadline).foregroundStyle(.secondary)
                }
                if !reasons.isEmpty {
                    Text(reasons.joined(separator: "\n")).font(.subheadline)
                        .foregroundStyle(approved ? Color.secondary : Color.orange)
                }
                if let date = task.reviewedAt(person) {
                    Text("本机核对于 " + date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(task.months.indices, id: \.self) { i in
                    let actual = Double(submission.hundredths(i)) / 100
                    let month = task.months[i]
                    LabeledContent(month.key, value: "\(actual.formatted()) / \(month.days) 天").font(.subheadline)
                }
            } else if submission?.unreadable == true {
                Text("日期或项目无法核对，未计入汇总，请退回重填。").font(.subheadline).foregroundStyle(.orange)
            }
            let row = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 14))
            row {
                Button("项目明细") { Task { await desk.showTable(person) } }
                if let submission, submission.accepted, !reasons.isEmpty {
                    Button(approved ? "撤销核对" : "核对通过") {
                        Task { await desk.review(person, version: submission.version, approved: !approved) }
                    }
                }
                if !task.closed, let submission, !submission.returned, submission.submittedAt > 0 {
                    Button("退回重填") { selected = person; selectedVersion = submission.version; decision = .sendBack }
                }
            }.buttonStyle(.borderless).disabled(desk.busy).frame(minHeight: 44)
        }.padding(.vertical, 4)
    }
}

private struct HoursProjectSheet: View {
    typealias Row = DutyHoursCollection.TableRow
    @ObservedObject var desk: HoursDesk
    let report: HoursDesk.Report
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var query = ""
    @State private var viewMode: Mode = .submitted
    @State private var preview: URL?
    @State private var previewError: String?

    private enum Mode: String, CaseIterable {
        case submitted = "已交", all = "全部", new = "新增项目", departed = "离职", review = "需核对"
    }

    private var task: DutyHoursCollection { report.snapshot }
    private var showColumns: Bool { task.months.count <= 2 && textSize <= .xLarge }
    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 62
    private var rows: [Row] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return report.rows.filter { row in
            guard row.matches(key) else { return false }
            switch viewMode {
            case .submitted: return row.days != nil
            case .all: return true
            case .new: return row.added
            case .departed: return !row.departure.isEmpty
            case .review: return row.review
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controls
                results(rows)
            }
            .navigationTitle(report.person.map { $0.name + " · 项目明细" } ?? "填报表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "姓名、工号、项目编号或名称")
            .quickLookPreview($preview)
            .onAppear {
                if report.person != nil || task.count == 0 { viewMode = .all }
            }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("查看范围", selection: $viewMode) {
                    ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.pickerStyle(.menu)
                Spacer()
                if desk.busy { ProgressView() }
                if report.person == nil {
                    Button("原表预览") { Task { await openPreview() } }
                        .disabled(desk.busy)
                }
            }.frame(minHeight: 44)
            if let date = task.lastSync {
                Text((task.expired ? "本机记录 " : "同步于 ") + date.formatted(date: .abbreviated, time: .standard))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let previewError { Text(previewError).font(.footnote).foregroundStyle(.orange) }
        }.padding(.horizontal)
    }

    @ViewBuilder private func results(_ visible: [Row]) -> some View {
        if visible.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "tablecells").font(.largeTitle).foregroundStyle(.secondary)
                Text(viewMode == .submitted && task.count == 0 ? "还没有人提交" : "没有匹配的项目")
                Button("查看全部") { query = ""; viewMode = .all }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let people = Set(visible.map { $0.person.id }).count
            List {
                if viewMode == .new, report.person == nil, query.isEmpty {
                    Section {
                        DisclosureGroup("按项目编号汇总") {
                            ForEach(task.additionGroups) { group in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(group.code + " · " + group.titles.joined(separator: " / ")).font(.headline)
                                    if group.hasConflict {
                                        Text("编号或名称有差异，请比对原表").foregroundStyle(.orange)
                                    }
                                    Text(group.participants.map(\.name).joined(separator: "、"))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                    Button("查看相关行") { query = group.code }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                Section {
                    ForEach(visible) { row in projectRow(row) }
                } header: {
                    HStack(spacing: 8) {
                        Text("\(people) 人 · \(visible.count) 行").font(.subheadline.bold())
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if showColumns {
                            ForEach(task.months, id: \.key) { month in
                                Text(month.key).font(.caption.monospacedDigit())
                                    .frame(width: columnWidth, alignment: .trailing)
                            }
                        }
                    }
                }
            }.listStyle(.plain).scrollDismissesKeyboard(.immediately)
        }
    }

    private func projectRow(_ row: Row) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.person.name).font(.headline)
                Text(row.person.employeeID).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text(row.state).font(.caption.bold()).foregroundStyle(row.review ? Color.orange : Color.secondary)
            }
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text((row.added ? "新增 · " : "") + row.project.title).font(.subheadline)
                    Text(row.project.code).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                monthValues(row).monospacedDigit().layoutPriority(1)
            }
            if !row.project.start.isEmpty || !row.project.end.isEmpty {
                Text("项目 " + (row.project.start.isEmpty ? "未注明" : row.project.start) + " 至 " +
                     (row.project.end.isEmpty ? "进行中" : row.project.end)).font(.caption).foregroundStyle(.secondary)
            }
            Text("入职 " + (row.joined.isEmpty ? "未注明" : row.joined) +
                 (row.departure.isEmpty ? " · 在职" : " · 离职 " + row.departure))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 5).accessibilityElement(children: .combine)
    }

    private func monthValues(_ row: Row) -> some View {
        let layout = showColumns ? AnyLayout(HStackLayout(spacing: 8)) :
            AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
        return layout {
            ForEach(task.months.indices, id: \.self) { i in
                let value = row.days.map { $0[i].formatted() + " 天" } ?? "—"
                HStack(spacing: 6) {
                    if !showColumns { Text(task.months[i].key).font(.caption).foregroundStyle(.secondary) }
                    Text(value).font(.subheadline.bold())
                }
                .frame(width: showColumns ? columnWidth : nil, alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(task.months[i].key + " " + value)
            }
        }
    }

    private func openPreview() async {
        do {
            previewError = nil
            let file = try await desk.previewFile(task)
            guard QLPreviewController.canPreview(file as NSURL) else {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                previewError = "系统无法预览此文件，请返回任务页导出 Excel。"
                return
            }
            desk.keepPreview(file)
            preview = file
        } catch {
            previewError = (error as? LocalizedError)?.errorDescription ?? "暂时无法预览，请返回任务页刷新。"
        }
    }
}

extension Notification.Name {
    static let hoursAccountChanged = Notification.Name("duty.hours.account.changed")
}
