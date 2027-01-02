import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook

@MainActor
private final class HoursDesk: ObservableObject {
    typealias Item = DutyHoursCollection
    @Published var tasks: [Item] = []
    @Published var savedHistory: [DutyHoursSavedHistory] = []
    @Published var intake: DutyHoursIntake?
    var timeline: [Item] { DutyHoursSavedHistory.timeline(live: tasks, saved: savedHistory) }
    @Published var activeID: String?
    @Published var changes: DutyHoursRollover.Differences?
    @Published var preview: DutyHoursImport?
    @Published var deadline = Date().addingTimeInterval(7 * 86400)
    @Published var busy = false
    @Published private(set) var transferring = false
    @Published var problem: String?
    @Published var share: Share?
    @Published var loaded = false
    @Published var legacy = false
    @Published var table: Report?
    struct DeliveryReview: Identifiable {
        let id = UUID()
        let changes: [Item.CellChange]
        let generatedAt: Date
        let syncedAt: Date?
    }
    @Published var deliveryReview: DeliveryReview?

    func compareDelivery() async {
        guard loaded, !busy, let item = active, let baseline = item.lastDelivery,
              let client = connection else { return }
        guard baseline.contents != nil else {
            problem = "旧版导出只记录了人员变动。下次成功导出后可逐格核对。"
            return
        }
        let token = session
        let screen = presentation
        busy = true
        defer { if session == token { busy = false } }
        do {
            try client.validate()
            let cells = try await Task.detached(priority: .userInitiated) {
                let source = try DutyHoursFiles.readOriginal(item, scope: client.scope)
                return try item.cellChanges(in: source)
            }.value
            guard session == token, screen == presentation, !Task.isCancelled,
                  active?.id == item.id, active?.matchesForExport(item) == true,
                  let cells else { return }
            try client.validate()
            deliveryReview = DeliveryReview(changes: cells, generatedAt: baseline.generatedAt,
                                            syncedAt: item.lastSync)
        } catch {
            guard token == session, screen == presentation else { return }
            if let reason = error as? Item.Failure, reason.requiresReauthorization { handle(reason) }
            else { problem = "本机原表缺失或无法与当前任务核对，无法逐格对照。已保留上次导出记录。" }
        }
    }

    @Published var archive: ArchiveRequest?
    struct ArchiveRequest: Identifiable {
        let id = UUID()
        let source: Item?
    }

    func authorizeArchive(_ request: ArchiveRequest, workspace: WeeklyPlannerWorkspace) async throws -> DutyHoursConnection {
        guard let client = connection, loaded, !busy, archive?.id == request.id,
              request.source?.id == activeID else { throw Item.Failure.permission }
        try client.validate()
        let started = session
        guard await workspace.confirmHoursMembership() else { throw Item.Failure.permission }
        guard started == session, archive?.id == request.id else { throw CancellationError() }
        try await client.verifyAccess()
        try client.validate()
        guard started == session, archive?.id == request.id, !Task.isCancelled else { throw CancellationError() }
        return client
    }
    struct Report: Identifiable {
        let id = UUID()
        let snapshot: Item
        let person: Item.Participant?
        let rows: [Item.TableRow]
        var savedMonth: String?
        #if HOURS_CLOUDBASE_TRIAL
        var trial: DutyHoursTrialReport?
        #endif
    }
    // A file picker and a detached import can both outlive the current login.
    private(set) var session = UUID()
    private var presentation = UUID()
    private var connection: DutyHoursConnection?
    private var exportDirectory: URL?
    struct Share: Identifiable {
        let id = UUID()
        let content: Any
        var onExported: (@MainActor @Sendable () -> Void)? = nil
    }

    var active: Item? { tasks.first { $0.id == activeID } }

    func handle(_ error: Error) {
        if error is CancellationError { return }
        if let reason = error as? Item.Failure, reason.requiresReauthorization {
            invalidate()
        }
        problem = (error as? LocalizedError)?.errorDescription ?? Item.Failure.network.rawValue
    }

    func invalidate() {
        session = UUID()
        busy = false
        transferring = false
        problem = nil
        presentation = UUID()
        tasks = []
        savedHistory = []
        intake = nil
        activeID = nil
        table = nil
        deliveryReview = nil
        archive = nil
        preview = nil
        changes = nil
        share = nil
        cleanup()
        connection = nil
        loaded = false
    }

    func load(_ department: String, workspace: WeeklyPlannerWorkspace, refresh: Bool = false) async {
        invalidate()
        let loading = session
        guard workspace.hoursDepartmentID == department, workspace.app.dutyAdminLoginID != nil else { return }
        #if !HOURS_CLOUDBASE_TRIAL
        guard !WuMindStore.shared.managedAccountID.isEmpty else { return }
        #endif
        busy = true
        defer { if session == loading { busy = false } }
        do {
            let client = try DutyHoursConnection(department: department, workspace: workspace, legacy: legacy)
            guard await workspace.confirmHoursMembership(refresh: refresh) else {
                if session == loading { lockForDepartmentRefresh() }
                return
            }
            guard loading == session, !Task.isCancelled else { return }
            try await client.verifyAccess()
            guard loading == session, !Task.isCancelled else { return }
            try client.validate()
            let saved = try await Task.detached { try DutyHoursFiles.load(client.scope) }.value
            guard session == loading else { return }
            try Task.checkCancellation()
            try client.validate()
            connection = client
            tasks = saved.items
            savedHistory = saved.history
            loaded = true
            problem = saved.unavailable > 0 ? "有 \(saved.unavailable) 份本机记录不完整或暂时无法读取。请解锁后重新打开，勿重复建表。" : nil
        } catch { if session == loading { handle(error) } }
    }

    private func lockForDepartmentRefresh() {
        invalidate()
        problem = "无法核验部门账号，请连接可信部门网络后重试。"
    }

    func recheck(_ workspace: WeeklyPlannerWorkspace) async {
        guard let client = connection else { return }
        let before = session
        guard await workspace.confirmHoursMembership() else {
            if before == session { lockForDepartmentRefresh() }
            return
        }
        guard before == session, !Task.isCancelled else { return }
        do { try await client.verifyAccess() }
        catch {
            guard before == session else { return }
            handle(error)
        }
    }

    func accessHistory(_ selected: DutyHoursSavedHistory, month: String,
                       workspace: WeeklyPlannerWorkspace, remove: Bool = false) async {
        guard loaded, !busy, activeID == nil, let client = connection,
              let record = savedHistory.first(where: { $0.id == selected.id && $0.archivedAt == selected.archivedAt }),
              record.snapshot.monthIndex(month) != nil else { return }
        let started = session
        busy = true
        defer { if session == started { busy = false } }
        do {
            try client.validate()
            guard await workspace.confirmHoursMembership() else {
                if session == started { lockForDepartmentRefresh() }
                return
            }
            guard session == started, !Task.isCancelled else { return }
            try await client.verifyAccess()
            guard session == started, !Task.isCancelled else { return }
            try client.validate()
            if remove {
                try await Task.detached {
                    try DutyHoursFiles.removeHistory(record, scope: client.scope)
                }.value
                if session == started { savedHistory.removeAll { $0.id == record.id } }
            } else {
                let rows = try await Task.detached { try record.snapshot.tableRows() }.value
                guard session == started, !Task.isCancelled, activeID == nil else { return }
                try client.validate()
                table = Report(snapshot: record.snapshot, person: nil, rows: rows, savedMonth: month)
            }
        } catch { if session == started { handle(error) } }
    }

    func inspect(_ url: URL, requestedMonth: String? = nil) async {
        guard !busy, !legacy, let client = connection else { return }
        let importing = session
        busy = true
        defer { if session == importing { busy = false } }
        do {
            try client.validate()
            let records = timeline
            let (parsed, checks, delta) = try await Task.detached(priority: .userInitiated) {
                let incoming = try DutyHoursImport(url: url)
                let checks = DutyHoursIntake(incoming.workbook, digest: incoming.digest, timeline: records)
                let delta = DutyHoursRollover(records, before: incoming.workbook.months)?.compare(incoming.workbook)
                return (incoming, checks, delta)
            }.value
            guard session == importing else { return }
            try client.validate()
            if let requestedMonth, !DutyHoursHistorySummary.allowsImport(months: parsed.workbook.months, requested: requestedMonth) {
                let found = parsed.workbook.months.map(\.key).joined(separator: "、")
                problem = "所选原表包含 " + found + "，没有 " + requestedMonth + "。请换一份原表或切换月份。"
                return
            }
            if let prior = checks.conflicts.first(where: {
                $0.kind == .identical && !$0.source.closed
            })?.source, tasks.contains(where: { $0.id == prior.id }) {
                activeID = prior.id
                if prior.awaitingTransfer {
                    busy = false
                    await perform("status")
                } else {
                    problem = "已打开同一原表的进行中任务，无需重复创建。"
                }
                return
            }
            let dates = DutyHoursFiles.deadlines(from: Date(), weChat: true)
            guard dates.upperBound > dates.lowerBound else {
                problem = "微信试填已停止新建任务，请联系管理员。"
                return
            }
            deadline = min(dates.upperBound, Date().addingTimeInterval(7 * 86400))
            intake = checks
            changes = delta
            preview = parsed
        } catch { if session == importing { handle(error) } }
    }

    func create(reviewedOverlap: Bool) async {
        guard !busy, !legacy, let source = preview, let client = connection, let intake,
              !intake.requiresConfirmation || reviewedOverlap else { return }
        let date = deadline
        let creating = session
        preview = nil
        busy = true
        do {
            try client.validate()
            let task = try await Task.detached(priority: .userInitiated) {
                try DutyHoursFiles.prepare(source, deadline: date, scope: client.scope)
            }.value
            guard session == creating else { return }
            try client.validate()
            tasks.insert(task, at: 0)
            activeID = task.id
            busy = false
            await perform("create")
        } catch {
            if session == creating { busy = false; handle(error) }
        }
    }

    @discardableResult
    func remind(_ task: Item, hours: Int) async -> Date? {
        guard let connection, !busy, activeID == task.id else { return nil }
        let started = session
        do {
            return try await DutyHoursReminder.set(task, hours: hours) {
                guard started == self.session, self.activeID == task.id, let current = self.active,
                      current.deadline == task.deadline, !current.closed else { return false }
                do { try connection.validate(); return true } catch { return false }
            }
        } catch is CancellationError { return nil }
        catch {
            if session == started { handle(error) }
            return nil
        }
    }

    func perform(_ action: String, ref: String? = nil, extensionDate: Date? = nil,
                 expectedVersion: Int? = nil) async -> Bool {
        guard !busy, let original = active, let client = connection else { return false }
        if let expectedVersion, original.status?.members.first(where: { $0.ref == ref })?.version != expectedVersion {
            problem = "该成员已重新提交，请核对最新记录。"
            return false
        }
        let started = session
        let history = action == "create" || action == "enhance"
            ? DutyHoursRollover(timeline, before: original.months) : nil
        busy = true
        transferring = original.awaitingTransfer && action == "status"
        defer {
            if session == started { transferring = false; busy = false }
        }
        do {
            try client.validate()
            if original.awaitingTransfer && action != "status" && !(original.expired && action == "delete") {
                problem = "请先核对腾讯云汇总，再操作原任务。"
                return false
            }
            if action == "delete" {
                if !original.expired { _ = try await client.update(original, action: action) }
                try client.validate()
                guard session == started else { return false }
                try DutyHoursFiles.remove(original, scope: client.scope)
                DutyHoursReminder.cancel(original.id)
                tasks.removeAll { $0.id == original.id }
                activeID = nil
                return true
            }
            let item = try await client.update(original, action: action, ref: ref, extensionDate: extensionDate, rollover: history)
            guard session == started, activeID == original.id, item.id == original.id,
                  let index = tasks.firstIndex(where: { $0.id == item.id }) else { return false }
            try client.validate()
            // Persist the verified route and the readback in one atomic write.
            // A failed save leaves the prior route unshareable and safe to retry.
            try DutyHoursFiles.save(item, scope: client.scope)
            tasks[index] = item
            if item.closed || item.deadline != original.deadline {
                DutyHoursReminder.cancel(item.id)
            }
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
            if session == started {
                if transferring, let failure = error as? URLError, failure.code != .cancelled {
                    problem = "连接中断，尚未核对腾讯云汇总。本机记录已保留，请重试核对。"
                } else { handle(error) }
            }
            return false
        }
    }

    func review(_ person: Item.Participant, version: Int, approved: Bool) async {
        guard !busy, var item = active, !item.awaitingTransfer || item.expired, let client = connection,
              let index = tasks.firstIndex(where: { $0.id == item.id }) else { return }
        let started = session
        busy = true
        defer { if session == started { busy = false } }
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
        deliveryReview = nil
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
        let workingSession = session
        defer { if session == workingSession { busy = false } }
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
            if !snapshot.awaitingTransfer, kind != .cached, snapshot.status?.closed != true {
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
            // Cancelling a share must not erase an earlier "changed" warning.
            share = Share(content: file, onExported: { [weak self] in
                guard let self, self.session == workingSession, self.activeID == snapshot.id,
                      let index = self.tasks.firstIndex(where: { $0.id == snapshot.id }),
                      self.tasks[index].matchesForExport(snapshot) else { return }
                do {
                    try client.validate()
                    var current = self.tasks[index]
                    current.rememberDelivery()
                    try DutyHoursFiles.save(current, scope: client.scope)
                    self.tasks[index] = current
                } catch { self.handle(error) }
            })
        } catch { if started == presentation { cleanup(); handle(error) } }
    }

    func showTable(_ person: Item.Participant? = nil) async {
        guard !busy, let current = active, let client = connection, current.status != nil else { return }
        let opening = session
        if person == nil, !current.awaitingTransfer, !current.expired, current.status?.closed != true,
           Date().timeIntervalSince(current.lastSync ?? .distantPast) > 10 {
            guard await perform("status") else { return }
        }
        guard opening == session, let task = active, task.id == current.id else { return }
        busy = true
        let workingSession = session
        defer { if session == workingSession { busy = false } }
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
            guard workingSession == session, activeID == task.id, connection?.scope == client.scope else { return }
            table = report
        } catch { if workingSession == session { handle(error) } }
    }

    #if HOURS_CLOUDBASE_TRIAL
    // Read-only. Never create a task, write to local history or pass a demo
    // identifier to the gateway. Recheck access after leaving the file picker.
    func inspectTrial(_ url: URL, workspace: WeeklyPlannerWorkspace) async {
        guard loaded, !busy, active == nil, let client = connection else { return }
        let started = session
        busy = true
        defer { if started == session { busy = false } }
        do {
            try client.validate()
            guard await workspace.confirmHoursMembership() else {
                if started == session { lockForDepartmentRefresh() }
                return
            }
            guard started == session, !Task.isCancelled else { return }
            try await client.verifyAccess()
            guard started == session, !Task.isCancelled else { return }
            try client.validate()
            let report = try await Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard url.pathExtension.lowercased() == "json",
                      let file = try? FileHandle(forReadingFrom: url) else { throw Item.Failure.mismatch }
                defer { try? file.close() }
                let bytes = try file.read(upToCount: DutyHoursTrialReport.maximumBytes + 1) ?? Data()
                let trial = try DutyHoursTrialReport(data: bytes)
                return Report(snapshot: trial.snapshot, person: nil, rows: try trial.snapshot.tableRows(), trial: trial)
            }.value
            guard started == session, !Task.isCancelled, active == nil else { return }
            try client.validate()
            table = report
        } catch {
            guard started == session else { return }
            if (error as? Item.Failure) == .mismatch {
                problem = "请选择本次微信试填导出的完整 JSON 汇总文件。"
            } else { handle(error) }
        }
    }
    #endif

    func previewFile(_ report: Report) async throws -> URL {
        guard !busy, let client = connection, table?.id == report.id, report.savedMonth == nil else {
            throw Item.Failure.account
        }
        busy = true
        let workingSession = session
        defer { if session == workingSession { busy = false } }
        try client.validate()
        let file = try await Task.detached(priority: .userInitiated) {
            #if HOURS_CLOUDBASE_TRIAL
            if let trial = report.trial { return try DutyHoursFiles.exportTrial(trial) }
            #endif
            let snapshot = report.snapshot
            return try DutyHoursFiles.export(snapshot, scope: client.scope, kind: snapshot.exportKind)
        }.value
        do {
            try client.validate()
            guard workingSession == session, table?.id == report.id, connection?.scope == client.scope else { throw Item.Failure.account }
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
        guard !task.awaitingTransfer, activeID == task.id, await perform("status"),
              let latest = active, latest.id == task.id else { return }
        guard !latest.pending.isEmpty else { problem = "已收齐，无需再催报。"; return }
        guard latest.pending == task.pending else {
            problem = "待交名单刚刚更新，请重新核对后再分享。"
            return
        }
        invite(latest, .remind)
    }

    func invite(_ task: Item, _ action: LinkAction) {
        guard !busy, !task.awaitingTransfer, activeID == task.id, let client = connection, task.status != nil,
              active?.useWeChat == task.useWeChat else { return }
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
            let address = try client.invitationAddress(task, secret: secret)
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
                let notice = task.migratedToWeChat == true ? "填报链接已更新，已交同事无需重填。\n" : ""
                let guidance = task.useWeChat == true ? notice + "微信试填 · 仅用模拟数据。首次点「确定访问」后核对姓名和工号。\n" : ""
                let text = guidance + (action == .remind ? "待交 \(task.pending.count) 人 · " + message : message)
                // A single plain-text item preserves the link for WeChat. No URL preview fetch.
                share = Share(content: SharePayload(text, title: task.invitationPeriod + "工时填报",
                                                    preview: UIImage(named: "DutyHoursMark")))
            }
        } catch { handle(error) }
    }
}

struct DutyHoursView: View {
    let department: String
    @ObservedObject var workspace: WeeklyPlannerWorkspace
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var desk = HoursDesk()
    @State private var picking = false
    @State private var pickerSession: UUID?
    #if HOURS_CLOUDBASE_TRIAL
    @State private var pickingTrial = false
    #endif

    @State private var showIdentity = false
    @State private var viewingHistory = false
    @State private var taskSearch = ""
    @State private var historyMonth: String?
    @State private var pickerMonth: String?
    @State private var removingHistory: DutyHoursSavedHistory?

    private var selectedHistoryMonth: String {
        historyMonth ?? DutyHoursHistory(desk.timeline).keys.first ?? DutyHoursHistorySummary.currentMonth()
    }

    private var emptyMonth: String? {
        guard viewingHistory, desk.activeID == nil else { return nil }
        let key = selectedHistoryMonth
        return desk.timeline.contains(where: { $0.monthIndex(key) != nil }) ? nil : key
    }
    @State private var openedMonth: String?

    private func importWorkbook() { chooseWorkbook(for: emptyMonth) }

    private func chooseWorkbook(for requestedMonth: String?) {
        guard desk.loaded, !desk.legacy, !desk.busy, !AppStore.isDemo else { return }
        // Keep the selected month and task intact if the picker is cancelled.
        pickerSession = desk.session
        pickerMonth = requestedMonth
        picking = true
    }

    private func openIndex(history: Bool, month: String?) {
        guard !desk.busy else { return }
        if history { historyMonth = month }
        viewingHistory = history
        openedMonth = nil
        desk.leaveDetail()
        desk.activeID = nil
    }

    @Environment(\.dynamicTypeSize) private var textSize
    private var matchingTasks: [DutyHoursCollection] {
        let term = taskSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return desk.tasks }
        return desk.tasks.filter { task in
            ([task.originalName, task.invitationPeriod, task.collectionState] + task.months.map(\.key))
                .contains { $0.localizedStandardContains(term) }
        }
    }

    private var taskSearchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(HoursInk.muted)
            TextField("搜索月份、原表或状态", text: $taskSearch)
                .autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("hours.index.search")
            if !taskSearch.isEmpty {
                Button { taskSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.buttonStyle(.borderless).accessibilityLabel("清除任务搜索")
            }
        }
        .frame(minHeight: 46).padding(.horizontal, 12)
        .background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
        .hoursRow(20, vertical: 6)
    }

    private var index: some View {
        List {
            VStack(alignment: .leading, spacing: 12) {
                Label(desk.legacy ? "原账号任务" : "工时填报", systemImage: "calendar.badge.clock")
                    .font(.title2.bold())
                if desk.loaded && !desk.savedHistory.isEmpty {
                    Text("本机任务 \(desk.tasks.count) 份 · 历史副本 \(desk.savedHistory.count) 份")
                        .foregroundStyle(HoursInk.muted)
                } else if desk.loaded && desk.tasks.isEmpty {
                    Text(desk.legacy ? "当前账号暂无旧任务。请返回管理员收表导入原表。" :
                         "本机暂无任务。直接导入原表开始收集，也可以先选历史月份。")
                        .foregroundStyle(HoursInk.muted)
                } else if desk.loaded {
                    Text("本机任务 · \(desk.tasks.count) 份").foregroundStyle(HoursInk.muted)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 24).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(HoursOrbit(progress: 0))
            .hoursRow(0)

            if desk.busy {
                ProgressView(desk.loaded ? "正在核对原表…" : "正在验证权限…").hoursRow(20, vertical: 12)
            } else if !desk.loaded {
                #if HOURS_CLOUDBASE_TRIAL
                Button(desk.legacy ? "重新连接原账号任务" : "重新连接收表服务") {
                    Task { await desk.load(department, workspace: workspace, refresh: true) }
                }
                .buttonStyle(HoursPrimary())
                .accessibilityIdentifier("hours.access.retry")
                .hoursRow(20, vertical: 12)
                #else
                let account = WuMindStore.shared.managedAccountID
                let hasAccount = !account.isEmpty && !account.hasPrefix("WM-LOC-")
                VStack(alignment: .leading, spacing: 12) {
                    if hasAccount {
                        Label("内置账号  \(account)", systemImage: "person.crop.circle")
                            .font(.headline.monospacedDigit())
                            .accessibilityIdentifier("hours.access.account")
                    }
                    Text(hasAccount
                         ? "请用当前账号核验收表权限。通过后可直接导入新表。"
                         : "请先在 Yong 登录内置账号。这里不会为你创建新账号。")
                        .foregroundStyle(HoursInk.muted).fixedSize(horizontal: false, vertical: true)
                    if hasAccount {
                        Button("重新验证收表权限") {
                            Task { await desk.load(department, workspace: workspace, refresh: true) }
                        }
                        .buttonStyle(HoursPrimary())
                        .accessibilityIdentifier("hours.access.retry")
                    }
                    Button {
                        showIdentity = true
                    } label: {
                        Label("账号与数据", systemImage: "person.crop.circle.badge.checkmark")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("hours.access.identity")
                }
                .hoursRow(20, vertical: 12)
                HoursNotice(text: "不同账号的任务和原表分开保存。使用当前账号收表无需恢复旧账号。", icon: "lock")
                    .hoursRow(20, vertical: 8)
                #endif
            }
            #if HOURS_CLOUDBASE_TRIAL
            if !desk.busy && (desk.legacy || DutyHoursFiles.hasLegacyDirectory(for: department) || (viewingHistory && WuMindIdentityPolicy.isWallet(WuMindStore.shared.managedAccountID))) {
                Button {
                    taskSearch = ""
                    desk.legacy.toggle()
                    desk.invalidate()
                    viewingHistory = false
                    historyMonth = nil
                    pickerSession = nil
                    openedMonth = nil
                    Task { await desk.load(department, workspace: workspace) }
                } label: {
                    Label(desk.legacy ? "返回管理员收表" : "查看原内置账号任务", systemImage: "arrow.left.arrow.right")
                        .frame(minHeight: 44)
                }
                .hoursRow(20, vertical: 4)
                .accessibilityIdentifier("hours.legacy.switch")
            }
            #endif
            #if HOURS_CLOUDBASE_TRIAL
            if desk.loaded && !desk.legacy, let warning = DutyHoursCollection.renewalWarning() {
                HoursNotice(text: warning, icon: "calendar.badge.exclamationmark")
                    .hoursRow(20, vertical: 8)
                    .accessibilityIdentifier("hours.renewal")
            }
            #endif
            if desk.loaded {
                Picker("浏览方式", selection: $viewingHistory) {
                    Text("全部任务").tag(false)
                    Text("历史月份").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("hours.index.mode")
                .hoursRow(20, vertical: 8)
                if viewingHistory {
                    history
                } else {
                    if !desk.legacy, let next = DutyHoursHistorySummary.nextImportMonth(in: desk.timeline) {
                        Button { chooseWorkbook(for: next) } label: {
                            Label("导入下一期原表 · " + next, systemImage: "calendar.badge.plus")
                                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .disabled(desk.busy || AppStore.isDemo)
                        .accessibilityIdentifier("hours.import.next")
                        .hoursRow(20, vertical: 4)
                    }
                    if desk.tasks.count > 1 || !taskSearch.isEmpty { taskSearchField }
                    let matches = matchingTasks
                    if matches.isEmpty && !taskSearch.isEmpty {
                        Button("没有匹配的任务，清除搜索") { taskSearch = "" }
                            .frame(minHeight: 44).hoursRow(20, vertical: 8)
                    }
                    ForEach(matches) { task in taskRow(task, month: nil) }
                }
            }
            #if HOURS_CLOUDBASE_TRIAL
            if desk.loaded && !AppStore.isDemo {
                Button {
                    pickerSession = desk.session
                    pickingTrial = true
                } label: {
                    Label("打开微信试填汇总", systemImage: "doc.text.magnifyingglass")
                }
                .hoursRow(20, vertical: 10)
                .accessibilityIdentifier("hours.trial.report")
                .disabled(desk.busy)
                .fileImporter(isPresented: $pickingTrial, allowedContentTypes: [.json]) { result in
                    guard let pickerSession, pickerSession == desk.session else { return }
                    switch result {
                    case .success(let url):
                        Task {
                            guard pickerSession == desk.session else { return }
                            await desk.inspectTrial(url, workspace: workspace)
                        }
                    case .failure: desk.problem = "请先把试填汇总文件下载到「文件」。"
                    }
                }
            }
            #endif
            if desk.loaded && !AppStore.isDemo {
                Button {
                    desk.archive = .init(source: nil)
                } label: {
                    Label("打开加密归档", systemImage: "lock.doc")
                }
                .hoursRow(20, vertical: 10).disabled(desk.busy)
                .accessibilityIdentifier("hours.archive.open")
            }
            if desk.loaded {
                HoursNotice(text: "原表保存在本机。换机前请结束收集，在任务菜单保存加密归档。", icon: "lock")
                    .hoursRow(20, vertical: 14)
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: viewingHistory) { _ in taskSearch = "" }
        .onChange(of: desk.session) { _ in taskSearch = "" }
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if desk.loaded && !desk.legacy {
                Button(action: importWorkbook) {
                    Label(emptyMonth.map { "导入 " + $0 + " 原表" } ??
                          (viewingHistory ? "导入其他月份原表" : "导入上级原表"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(HoursPrimary())
                .disabled(desk.busy || AppStore.isDemo)
                .accessibilityIdentifier("hours.import")
                .hoursDock()
            }
        }
    }

    @ViewBuilder private var history: some View {
        let archive = DutyHoursHistory(desk.timeline)
        let key = selectedHistoryMonth
        if desk.loaded {
            let year = String(key.prefix(4))
            let matches = archive.tasks(in: key)
            let summary = DutyHoursHistorySummary(archive, year: year)
            VStack(alignment: .leading, spacing: 8) {
                let vertical = textSize.isAccessibilitySize
                let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
                    AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Menu {
                        ForEach(DutyHoursHistorySummary.yearChoices(known: archive.years, selected: year), id: \.self) { value in
                            Button(value + " 年") {
                                historyMonth = archive.months(in: value).first ?? (value + "-" + String(key.suffix(2)))
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(year + " 年").font(.headline)
                            Image(systemName: "chevron.down").font(.footnote.bold())
                        }.frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("hours.history.year")
                    if !vertical { Spacer(minLength: 0) }
                    if let amount = summary.reportedHundredths {
                        Text("已报 " + (Double(amount) / 100).formatted() + " 人天")
                            .font(.headline).monospacedDigit()
                            .multilineTextAlignment(vertical ? .leading : .trailing)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("hours.history.total")
                    }
                }
                HoursHistoryOverview(summary: summary, selected: key) { historyMonth = $0 }
                if let comparison = DutyHoursHistorySummary.comparison(archive, selected: key) {
                    HoursPreviousPeriod(value: comparison) { historyMonth = comparison.previous }
                } else if !matches.isEmpty {
                    Text("本月与上月各有一份已收齐、已核对的原表时显示人天对比。")
                        .font(.footnote).foregroundStyle(HoursInk.muted)
                }
            }
            .buttonStyle(.borderless)
            .hoursRow(20, vertical: 6)
            if matches.isEmpty {
                HoursNotice(text: key + (desk.legacy ? " 暂无旧任务。" : " 暂无任务。请选择含本月的原表，多月原表只需导入一次。"), icon: "calendar.badge.plus")
                    .hoursRow(20, vertical: 8)
            }
            ForEach(matches) { task in
                if let record = desk.savedHistory.first(where: { $0.id == task.id }) {
                    archivedRow(record, month: key)
                } else {
                    taskRow(task, month: key)
                }
            }
        }
    }

    private func archivedRow(_ record: DutyHoursSavedHistory, month: String) -> some View {
        let task = record.snapshot
        return HStack(spacing: 12) {
            Button {
                Task { await desk.accessHistory(record, month: month, workspace: workspace) }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("只读归档 · " + task.invitationPeriod, systemImage: "lock.doc").font(.headline)
                    if let column = task.monthIndex(month) {
                        Text(task.monthSummary(column)).monospacedDigit()
                    }
                    Text("已交 \(task.count)/\(task.participants.count) 人 · 查看填报表")
                        .font(.subheadline).foregroundStyle(HoursInk.accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("hours.history.saved")
            Menu {
                Button("移除本机历史副本", role: .destructive) { removingHistory = record }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("管理只读副本")
        }
        .disabled(desk.busy)
        .hoursRow(20, vertical: 12)
    }

    private func taskRow(_ task: DutyHoursCollection, month: String?) -> some View {
        Button {
            openedMonth = month
            desk.activeID = task.id
        } label: {
            HStack(spacing: 16) {
                if !textSize.isAccessibilitySize {
                    HoursRing(sent: task.count, total: task.participants.count, compact: true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.invitationPeriod + "工时填报").font(.headline)
                    Text(task.originalName).font(.footnote).foregroundStyle(HoursInk.muted)
                    if !task.closed && !task.expired && task.status != nil {
                        Label(task.deadline.formatted(date: .abbreviated, time: .shortened) + " 截止", systemImage: "clock")
                            .font(.footnote.monospacedDigit()).foregroundStyle(HoursInk.muted)
                    }
                    #if HOURS_CLOUDBASE_TRIAL
                    Text(task.expired ? "本机记录" : task.awaitingTransfer ? "待核对腾讯云" : "腾讯云收表")
                        .font(.caption.weight(.medium)).foregroundStyle(HoursInk.muted)
                        .accessibilityIdentifier("hours.collection.route")
                    #endif
                    if let i = task.monthIndex(month) {
                        Text(task.monthSummary(i)).font(.subheadline.weight(.medium)).monospacedDigit()
                        Text("创建于 " + task.created.formatted(date: .abbreviated, time: .standard))
                            .font(.caption).foregroundStyle(HoursInk.muted)
                        if let date = task.lastSync {
                            Text("本机快照 " + date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(HoursInk.muted)
                        }
                    }
                    Text(task.status == nil ? "创建未确认 · 查看详情" :
                         "\(task.collectionState)　整表已交 \(task.count)/\(task.participants.count) 人")
                        .font(.subheadline).foregroundStyle(HoursInk.accent)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(HoursInk.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 13).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(desk.busy)
        .accessibilityIdentifier("hours.task.\(task.id)")
    }

    var body: some View {
        VStack(spacing: 0) {
            if let task = desk.active {
                HoursDetail(desk: desk, task: task, initialMonth: openedMonth,
                            openIndex: openIndex, importWorkbook: importWorkbook).id(task.id)
            } else {
                index
                    .sheet(item: $desk.table, onDismiss: { desk.cleanup() }) { report in
                        HoursProjectSheet(desk: desk, report: report, initialMonth: report.savedMonth)
                    }
                    .alert("移除本机历史副本？", isPresented: Binding(
                        get: { removingHistory != nil }, set: { if !$0 { removingHistory = nil } }
                    ), presenting: removingHistory) { record in
                        Button("移除副本", role: .destructive) {
                            let month = selectedHistoryMonth
                            Task { await desk.accessHistory(record, month: month, workspace: workspace, remove: true) }
                        }
                        Button("取消", role: .cancel) {}
                    } message: { _ in
                        Text("仅移除此设备恢复的只读明细。外部归档、收表任务与同事提交不变。")
                    }
            }
        }
        .tint(HoursInk.accent)
        .foregroundStyle(HoursInk.text)
        .background(HoursInk.paper)
        .task { await desk.load(department, workspace: workspace) }
        .sheet(isPresented: $showIdentity, onDismiss: {
            guard !desk.busy, !desk.loaded, workspace.hoursDepartmentID == department else { return }
            Task { await desk.load(department, workspace: workspace) }
        }) {
            NavigationStack {
                YongIdentityView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { showIdentity = false } }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .hoursAccountChanged)) { _ in
            #if HOURS_CLOUDBASE_TRIAL
            guard desk.legacy else { return }
            desk.legacy = false
            #endif
            desk.invalidate()
            pickerSession = nil
            pickerMonth = nil
            picking = false
            #if HOURS_CLOUDBASE_TRIAL
            pickingTrial = false
            #endif
            viewingHistory = false
            historyMonth = nil
            openedMonth = nil
            if !showIdentity { Task { await desk.load(department, workspace: workspace) } }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task { await desk.recheck(workspace) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .spreadsheet]) { result in
            guard let pickerSession, pickerSession == desk.session else { return }
            switch result {
            case .success(let url):
                let requestedMonth = pickerMonth
                Task {
                    guard pickerSession == desk.session else { return }
                    await desk.inspect(url, requestedMonth: requestedMonth)
                    guard pickerSession == desk.session else { return }
                    if desk.preview != nil { openedMonth = requestedMonth }
                }
            case .failure: desk.problem = "无法打开原表，请先下载到「文件」再选择。"
            }
        }
        .sheet(isPresented: Binding(get: { desk.preview != nil }, set: { if !$0 { desk.preview = nil } })) {
            if let source = desk.preview, let intake = desk.intake {
                HoursPreview(desk: desk, source: source, intake: intake) { conflict in
                    guard !desk.busy else { return }
                    desk.preview = nil
                    if desk.tasks.contains(where: { $0.id == conflict.id }) {
                        openedMonth = conflict.months.first
                        desk.activeID = conflict.id
                    } else {
                        openIndex(history: true, month: conflict.months.first)
                    }
                }
            }
        }
        .sheet(item: $desk.archive) { request in
            HoursArchiveSheet(request: request, desk: desk, workspace: workspace) { month in
                openIndex(history: true, month: month)
            }
        }
        .sheet(item: $desk.share, onDismiss: { desk.cleanup() }) { share in
            HoursShareSheet(content: share.content, onExported: share.onExported)
        }
        .alert("工时填报", isPresented: Binding(get: { desk.problem != nil }, set: { if !$0 { desk.problem = nil } })) {
            Button("知道了", role: .cancel) {}
        } message: { Text(desk.problem ?? "") }
        .onDisappear { desk.leaveDetail() }
    }
}

/// Restored app preferences alone do not unlock another person's timesheet history.
struct HoursAdminUnlock: View {
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool
    @EnvironmentObject private var app: AppStore
    @State private var password = ""
    @State private var checking = false
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("确认管理员身份", systemImage: "lock").font(.title2.bold())
                Text("输入值班 App 管理员密码即可收表。")
                    .font(.subheadline).foregroundStyle(HoursInk.muted)
                SecureField("值班 App 管理员密码", text: $password)
                    .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(14).background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
                    .focused($editing)
                    .submitLabel(.done)
                    .onSubmit { editing = false }
                    .disabled(checking)
                    .privacySensitive()
                    .accessibilityIdentifier("hours.unlock.password")
                    .onChange(of: password) { value in if !value.isEmpty { failed = false } }
                if failed {
                    Label("密码不正确，请重新输入。", systemImage: "exclamationmark.circle")
                        .foregroundStyle(HoursInk.warning)
                }
                Button(checking ? "正在验证…" : "进入工时填报") {
                    guard !checking, app.role == .admin else { return }
                    checking = true
                    let input = password
                    editing = false
                    password = ""
                    Task {
                        guard app.role == .admin, !AppStore.isDemo else { checking = false; return }
                        let verified = await app.login(password: input, as: .admin)
                        checking = false
                        failed = !verified
                        if !verified && phase == .active { editing = true }
                    }
                }.buttonStyle(HoursPrimary()).disabled(checking || password.isEmpty)
                    .accessibilityIdentifier("hours.unlock.confirm")
            }
            .padding(22).frame(maxWidth: 540)
        }
        .frame(maxWidth: .infinity)
        .background(HoursInk.paper)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if editing {
                    Spacer()
                    Button("收起键盘") { editing = false }
                }
            }
        }
        .onChange(of: phase) { value in
            if value == .background { password = ""; editing = false }
        }
        .onDisappear { password = "" }
    }
}

private extension DutyHoursCollection {
    var collectionState: String {
        if expired && status?.closed != true { return "本机记录" }
        if status?.closed == true { return "已封存" }
        return closed ? "已截止" : "收集中"
    }

    func monthSummary(_ i: Int) -> String {
        let value = count == 0 ? "暂无提交" : "合计 " + total(i).formatted() + " 人天"
        return months[i].key + " · " + value + " · 每人标准 \(months[i].days) 天"
    }

    var completionRatio: Double { Double(count) / Double(max(participants.count, 1)) }
}

private struct HoursPreviousPeriod: View {
    let value: DutyHoursHistorySummary.Comparison
    let previous: () -> Void

    private func bar(_ key: String, _ total: Int, _ people: Int, _ accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            LabeledContent(key + " · " + String(people) + " 人",
                           value: (Double(total) / 100).formatted() + " 人天")
                .font(.subheadline.monospacedDigit())
            ProgressView(value: Double(total), total: Double(max(1, value.oldHundredths, value.newHundredths)))
                .tint(accent).accessibilityHidden(true)
        }
    }

    var body: some View {
        let delta = value.difference
        let amount = (Double(abs(delta)) / 100).formatted()
        let label = delta == 0 ? "与上月持平" : ("较上月" + (delta > 0 ? "增加 " : "减少 ") + amount + " 人天")
        VStack(alignment: .leading, spacing: 9) {
            Text(label).font(.headline.monospacedDigit())
            bar(value.previous, value.oldHundredths, value.previousPeople, HoursInk.muted)
            bar(value.current, value.newHundredths, value.currentPeople, HoursInk.accent)
            if !value.sameRoster {
                Text("两个月的成员名单不同。").font(.footnote).foregroundStyle(HoursInk.warning)
            }
            Button("查看上月原表记录", action: previous)
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
        .padding(.horizontal, 14).padding(.top, 12)
        .background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("hours.month.compare")
    }
}

private struct HoursHistoryOverview: View {
    let summary: DutyHoursHistorySummary
    let selected: String
    let select: (String) -> Void

    private var basis: String {
        var caption = summary.reportedMonths > 0
            ? "本机快照 · 汇总 \(summary.reportedMonths) 个月的提交"
            : "本机快照 · 暂无可汇总数据"
        let multiple = summary.months.contains { month in
            if case .multiple = month.state { return true }
            return false
        }
        let unsynced = summary.months.contains { $0.state == .unsynced }
        if multiple || unsynced {
            let reasons = [multiple ? "同月多表" : nil, unsynced ? "未刷新" : nil].compactMap { $0 }
            caption += "。\(reasons.joined(separator: "、"))的月份不计入。"
        }
        return caption
    }

    private func item(_ month: DutyHoursHistorySummary.Month) -> some View {
        let chosen = selected == month.id
        let title = String(Int(month.id.suffix(2)) ?? 0) + "月"
        let detail: String
        let value: String
        let tone: Color
        switch month.state {
        case .missing:
            detail = "未建表"
            value = "可导入原表"
            tone = HoursInk.muted
        case .multiple(let count):
            detail = "\(count) 份原表"
            value = "分开查看"
            tone = HoursInk.warning
        case .unsynced:
            detail = "未刷新"
            value = "暂无快照"
            tone = HoursInk.warning
        case let .snapshot(sent, people, amount):
            detail = sent == people ? "已收齐" : "已交 \(sent)/\(people)"
            value = sent == 0 ? "暂无提交" : (Double(amount) / 100).formatted() + " 人天"
            tone = sent == people ? HoursInk.success : HoursInk.accent
        }
        return Button { select(month.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption.weight(.medium))
                    .foregroundStyle(chosen ? HoursInk.onAction : tone)
                if summary.reportedMonths > 0 {
                    Text(month.reportedHundredths == nil ? " " : value)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(chosen ? HoursInk.onAction : HoursInk.muted)
                }
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .foregroundStyle(chosen ? HoursInk.onAction : HoursInk.text)
            .background(chosen ? HoursInk.action : HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityLabel(String(month.id.prefix(4)) + "年" + title)
        .accessibilityValue(detail + "，" + value)
        .accessibilityIdentifier("hours.month." + month.id)
    }

    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 88

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: columnWidth), spacing: 8)], spacing: 8) {
            ForEach(summary.calendar) { month in item(month) }
        }
        Text(basis)
            .font(.footnote)
            .foregroundStyle(HoursInk.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct HoursMonthStrip: View {
    let keys: [String]
    let selected: String?
    let includesAll: Bool
    let select: (String?) -> Void

    private var spansYears: Bool {
        Set(keys.map { $0.prefix(4) }).count > 1
    }

    private func chip(_ key: String?, title: String) -> some View {
        let chosen = selected == key
        return Button { select(key) } label: {
            Text(title)
                .font(.subheadline.weight(chosen ? .semibold : .regular))
                .fixedSize()
                .padding(.horizontal, 13).frame(minWidth: 52, minHeight: 36)
                .foregroundStyle(chosen ? HoursInk.onAction : HoursInk.text)
                .background(chosen ? HoursInk.action : HoursInk.wash, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityLabel(key ?? "整表")
        .accessibilityIdentifier("hours.month." + (key ?? "all"))
        .id(key ?? "all")
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if includesAll { chip(nil, title: "整表") }
                    ForEach(keys, id: \.self) { key in
                        let number = String(Int(key.suffix(2)) ?? 0) + "月"
                        chip(key, title: spansYears ? String(key.prefix(4)) + "年" + number : number)
                    }
                }
            }
            .onAppear { reader.scrollTo(selected ?? "all", anchor: .center) }
            .onChange(of: selected) { key in reader.scrollTo(key ?? "all", anchor: .center) }
        }
    }
}

private struct HoursPreview: View {
    @ObservedObject var desk: HoursDesk
    let source: DutyHoursImport
    let intake: DutyHoursIntake
    let openExisting: (DutyHoursIntake.Conflict) -> Void
    @Environment(\.scenePhase) private var phase
    @State private var consent = false
    @State private var reviewedOverlap = false

    @ViewBuilder private var previousFiles: some View {
        if !intake.conflicts.isEmpty {
            Text("本机已有同月记录").font(.headline)
            ForEach(intake.conflicts) { conflict in
                let file = conflict.source
                let saved = desk.savedHistory.contains { $0.id == conflict.id }
                VStack(alignment: .leading, spacing: 5) {
                    Text(conflict.heading + " · " + conflict.months.joined(separator: "、"))
                        .font(.subheadline.bold()).foregroundStyle(HoursInk.warning)
                    Text(file.originalName).font(.subheadline)
                    Text("相同工号 \(conflict.sharedPeople) 人 · 已交 \(file.count)/\(file.participants.count) 人")
                        .font(.subheadline).foregroundStyle(HoursInk.muted)
                    ForEach(conflict.differentLimits, id: \.self) { value in
                        Text("上限变更　" + value).font(.subheadline)
                    }
                    Button(saved ? "查看历史月份" : "打开已有任务") { openExisting(conflict) }
                        .frame(minHeight: 44).accessibilityIdentifier("hours.import.existing")
                }
            }
            HoursNotice(text: "另建任务会生成独立链接，不会合并、覆盖或转移已有提交。")
        }
        if !intake.repeatedCodes.isEmpty {
            DisclosureGroup("同人项目编号相近 · \(intake.repeatedCodes.count) 组") {
                ForEach(intake.repeatedCodes, id: \.self) { Text($0).font(.subheadline) }
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(source.name, systemImage: "doc.text").font(.headline)
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("\(source.people) 人　·　\(source.workbook.lines.count) 行（含隐藏行）")
                        .font(.title3.bold()).monospacedDigit()
                    ForEach(source.workbook.months, id: \.key) { month in
                        LabeledContent(month.key, value: "核对 \(month.days) 天")
                    }
                    previousFiles
                    Divider()
                    LabeledContent("可选项目", value: "\(source.workbook.catalog.count) 项")
                    if !intake.departures.isEmpty {
                        DisclosureGroup("原表已填离职 · \(intake.departures.count) 人") {
                            ForEach(intake.departures, id: \.self) { Text($0).font(.subheadline) }
                        }
                    }
                    if let changes = desk.changes {
                        Text("对比上期封存表").font(.headline)
                        Text("新增 \(changes.added) · 移出 \(changes.removed) · 变化 \(changes.changed)")
                        Text(changes.baseline).font(.subheadline).foregroundStyle(HoursInk.muted)
                        if !changes.details.isEmpty {
                            DisclosureGroup("逐项核对人员与项目") {
                                LazyVStack(alignment: .leading, spacing: 10) {
                                    ForEach(changes.details.indices, id: \.self) { i in
                                        Text(changes.details[i]).font(.subheadline).textSelection(.enabled)
                                    }
                                }.padding(.top, 8)
                            }.accessibilityElement(children: .contain).accessibilityIdentifier("hours.rollover.details")
                        }
                        HoursNotice(text: "仅向本人推荐上月用过且本期仍有效的目录项目，不带入天数。")
                    }
                    Divider()
                    DatePicker("截止时间", selection: $desk.deadline,
                               in: DutyHoursFiles.deadlines(from: Date(), weChat: true))
                    #if HOURS_CLOUDBASE_TRIAL
                    HoursNotice(text: "微信试填 · 仅用模拟表格。通过腾讯云体验环境收集。", icon: "message")
                    #endif
                    HoursNotice(text: "填报人可搜索项目清单、补充新项目和离职时间。原表、姓名和工号留在本机，项目和任职信息加密传输。持群链接并通过姓名、工号核对的人可查看清单及本人信息。仅限内部分享，截止 30 天后清理在线记录。", icon: "lock")
                    if intake.requiresConfirmation {
                        Toggle("已核对重复项，确认另建任务", isOn: $reviewedOverlap)
                            .tint(HoursInk.action).accessibilityIdentifier("hours.import.confirmSeparate")
                    }
                    Toggle("已获授权使用测试服务收集此表", isOn: $consent)
                        .tint(HoursInk.action)
                }
                .padding(20).frame(maxWidth: 680)
            }
            .frame(maxWidth: .infinity)
            .background(alignment: .top) { HoursOrbit(progress: 0).frame(height: 126) }
            .background(HoursInk.paper)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button("创建填报链接") { Task { await desk.create(reviewedOverlap: reviewedOverlap) } }
                    .buttonStyle(HoursPrimary())
                    .disabled(!consent || desk.busy || (intake.requiresConfirmation && !reviewedOverlap)).hoursDock()
            }
            .navigationTitle("核对填报任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { desk.preview = nil } }
            }
        }
        .tint(HoursInk.accent)
        .privacySensitive()
        .overlay { if phase != .active { HoursInk.paper.ignoresSafeArea() } }
    }
}

private struct HoursDetail: View {
    @ObservedObject var desk: HoursDesk
    let task: DutyHoursCollection
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var textSize
    let openIndex: (Bool, String?) -> Void
    let importWorkbook: () -> Void
    @State private var month: String?
    @State private var filter: Filter
    @State private var searching = false
    @State private var narrow = false
    @State private var showingInfo = false
    @State private var showChecklist = false
    @State private var profile: DutyHoursCollection.Participant?
    @State private var followUp: HoursMemberAction?

    init(desk: HoursDesk, task: DutyHoursCollection, initialMonth: String?,
         openIndex: @escaping (Bool, String?) -> Void, importWorkbook: @escaping () -> Void) {
        self.desk = desk
        self.task = task
        self.openIndex = openIndex
        self.importWorkbook = importWorkbook
        let focus = task.monthIndex(initialMonth) == nil ? nil : initialMonth
        _month = State(initialValue: focus)
        let activeFilter: Filter = !task.pending.isEmpty ? .pending : task.exceptions.isEmpty ? .all : .review
        _filter = State(initialValue: focus == nil ? activeFilter : (task.count > 0 ? .sent : .all))
    }

    @State private var jump = UUID()
    @State private var exportSnapshot: DutyHoursCollection?
    @State private var reminderPreview: DutyHoursCollection?
    @State private var confirmedReminder: DutyHoursCollection?
    @State private var selectedVersion: Int?
    @State private var search = ""
    @State private var decision: Decision?
    @State private var extending = false
    @State private var extensionDate = Date()
    @State private var selected: DutyHoursCollection.Participant?

    private enum Filter: String, CaseIterable {
        case all = "全部", sent = "已交", checked = "已核对", pending = "待交", review = "需核对", updated = "导出后变化"
        case departed = "离职", added = "新增项目", overLimit = "超额"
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
        case .updated: candidates = task.updatedAfterDelivery
        case .pending: candidates = task.pending
        case .review: candidates = task.exceptions
        case .departed: candidates = task.departedPeople
        case .added: candidates = task.peopleWithNewProjects
        case .overLimit: candidates = task.overLimitPeople
        }
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? candidates : candidates.filter { task.matchesRoster($0, term: term) }
    }

    var body: some View {
        ScrollViewReader { scroll in
            content.background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { narrow = geo.size.width < 365 }
                        .onChange(of: geo.size.width) { narrow = $0 < 365 }
                }
            }.onChange(of: jump) { _ in
                scroll.scrollTo("hours.roster", anchor: .top)
            }
        }
    }

    private func select(_ value: Filter) {
        search = ""
        filter = value
        jump = UUID()
    }

    private var compactActions: Bool { textSize >= .xLarge }

    @ViewBuilder private var manage: some View {
        Menu {
            if task.status != nil {
                Button("查看填报表") { Task { await desk.showTable() } }
                Button("按原表导出 Excel") { prepareExport() }
                Button("汇总与原表") { showingInfo = true }
                if task.status?.closed == true || task.expired {
                    Button("保存加密归档") { desk.archive = .init(source: task) }
                }
            }
            if task.status != nil && !task.expired && !task.awaitingTransfer {
                Button("刷新汇总") { Task { await desk.perform("status") } }
                if !task.closed {
                    Section {
                        Button("分享群链接") { desk.invite(task, .share) }
                        Button("分享邀请卡") { desk.invite(task, .card) }
                        Button("复制群链接") { desk.invite(task, .copy) }
                        if !task.pending.isEmpty {
                            Button("分享催报通知") { previewReminder() }
                        }
                    }
                }
                if task.status?.closed != true {
                    Button("延长截止时间") {
                        let dates = DutyHoursFiles.deadlines(from: max(Date(), task.deadline), weChat: task.useWeChat == true)
                        guard dates.upperBound > dates.lowerBound else {
                            desk.problem = "已达当前测试服务可选的最晚截止时间。"
                            return
                        }
                        extensionDate = min(dates.upperBound, dates.lowerBound.addingTimeInterval(86400))
                        extending = true
                    }
                    if task.complete {
                        Button("结束收集") {
                            if task.readyForDelivery { decision = .close }
                            else { select(.review); desk.problem = "先核对异常，结束后无法退回重填。" }
                        }
                    }
                }
            }
            if !desk.legacy { Button("导入其他月份原表", action: importWorkbook) }
            if !task.awaitingTransfer || task.expired {
                Button("删除任务", role: .destructive) { decision = .archive }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("管理工时任务")
    }

    private var hero: some View {
        VStack(spacing: 0) {
            HStack {
                Button { openIndex(false, nil) } label: {
                    Label("全部任务", systemImage: "chevron.left").font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                Spacer()
                if desk.busy {
                    ProgressView()
                } else {
                    Button { openIndex(true, month ?? task.months.map(\.key).max()) } label: {
                        ViewThatFits(in: .horizontal) {
                            Text("历史月份").font(.subheadline.weight(.medium)).fixedSize()
                            Image(systemName: "calendar")
                        }.frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("历史月份")
                    .accessibilityIdentifier("hours.history")
                }
                manage
            }
            .buttonStyle(.borderless).disabled(desk.busy)
            .padding(.horizontal, 18)
            let axis = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) :
                AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            axis {
                Button { showingInfo = true } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 5) {
                            Text(task.invitationPeriod + "工时").font(.headline)
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                        if task.status == nil {
                            Text("创建未确认").font(.title2.bold())
                        } else if task.closed || task.complete {
                            Text(task.closed ? task.collectionState : "已收齐").font(.largeTitle.bold())
                        } else {
                            (Text("还差 ") + Text(String(task.pending.count)).foregroundColor(HoursInk.accent) + Text(" 人"))
                                .font(.largeTitle.bold()).monospacedDigit()
                        }
                        Label(task.invitationDeadline + " 截止", systemImage: "clock")
                            .font(.footnote).foregroundStyle(HoursInk.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }.accessibilityIdentifier("hours.info")
                if task.status != nil {
                    Button { select(.sent) } label: {
                        if textSize.isAccessibilitySize {
                            Text("已交 \(task.count) / \(task.participants.count) 人").font(.headline)
                        } else {
                            HoursRing(sent: task.count, total: task.participants.count)
                        }
                    }
                    .accessibilityIdentifier("hours.count.已交")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 22).padding(.vertical, 6).padding(.bottom, 46)
        }
        .background(HoursOrbit(progress: task.completionRatio))
    }

    private func taskButton(_ title: String, _ symbol: String, _ id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).foregroundStyle(HoursInk.accent).accessibilityHidden(true)
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hours." + id)
    }

    private var actions: some View {
        VStack(spacing: 7) {
            let stacked = compactActions || narrow
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                taskButton("查看填报表", "tablecells", "table") { Task { await desk.showTable() } }
                if !stacked { Divider().frame(height: 18) }
                taskButton("导出 Excel", "square.and.arrow.down", "export") { prepareExport() }
                if !task.closed && !task.awaitingTransfer {
                    if !stacked { Divider().frame(height: 18) }
                    taskButton("分享群链接", "square.and.arrow.up", "share") { desk.invite(task, .share) }
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 3)
            .background(HoursInk.bar, in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(HoursInk.accent.opacity(0.12)))
            .shadow(color: Color.black.opacity(0.055), radius: 7, y: 4)
            if let baseline = task.lastDelivery {
                let count = task.updatedAfterDelivery.count
                if count > 0 {
                    Button { select(.updated) } label: {
                        Label("上次导出 Excel 后有 \(count) 人变化，查看并重新核对", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline.weight(.medium)).foregroundStyle(HoursInk.warning)
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain).accessibilityIdentifier("hours.delivery.changes")
                } else {
                    Text("上次导出 Excel　" + baseline.generatedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote).foregroundStyle(HoursInk.muted)
                }
            }
            if task.status?.closed == true || task.expired {
                Button { desk.archive = .init(source: task) } label: {
                    Label("保存加密归档", systemImage: "lock.doc")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.buttonStyle(.borderless).accessibilityIdentifier("hours.archive.save")
            }
            if task.useWeChat == true, !task.expired, let recent = task.lastSync {
                Label("腾讯云收表 · " + recent.formatted(date: .omitted, time: .standard) + " 更新", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(HoursInk.muted)
                if task.migratedToWeChat == true && !task.closed {
                    HoursNotice(text: "请重新分享群链接或邀请卡。已交记录已保留，无需重填。", icon: "checkmark.circle")
                }
            }
            if !task.enhanced && !task.closed && !task.awaitingTransfer {
                Button("启用新项目与离职填报") { decision = .enhance }
                    .buttonStyle(.borderless).frame(minHeight: 44)
            }
            if task.expired && task.status?.closed != true {
                HoursNotice(text: "在线保存期已结束，仅显示本机最后一次汇总。")
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 8).disabled(desk.busy)
    }

    private func focusMonth(_ key: String?) {
        if month == nil, key != nil, filter == .pending, !searching {
            filter = task.count > 0 ? .sent : .all
        }
        month = key
    }

    private var monthControls: some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = compactActions || narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
                AnyLayout(HStackLayout(spacing: 8))
            layout {
                HoursMonthStrip(keys: task.months.map(\.key), selected: month, includesAll: true, select: focusMonth)
                if !desk.legacy {
                    Button(action: importWorkbook) {
                        Label("其他月份", systemImage: "plus")
                            .font(.subheadline.weight(.medium)).fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: false)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("导入其他月份原表")
                    .accessibilityIdentifier("hours.import.other")
                }
            }
            if let i = task.monthIndex(month) {
                Text(task.monthSummary(i)).font(.subheadline.weight(.medium)).monospacedDigit()
                    .accessibilityIdentifier("hours.month.summary")
                if task.months.count > 1 {
                    Text("提交、核对和导出均按整表处理。").font(.footnote).foregroundStyle(HoursInk.muted)
                }
            }
        }
        .disabled(desk.busy)
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    private func filterCount(_ value: Filter) -> Int {
        switch value {
        case .all: return task.participants.count
        case .pending: return task.pending.count
        case .review: return task.exceptions.count
        case .sent: return task.count
        case .checked: return task.checked.count
        case .updated: return task.updatedAfterDelivery.count
        case .departed: return task.departedPeople.count
        case .added: return task.peopleWithNewProjects.count
        case .overLimit: return task.overLimitPeople.count
        }
    }

    private func checkRow(_ choice: Filter, _ count: Int) -> some View {
        Button { select(choice) } label: {
            HStack {
                Image(systemName: count == 0 ? "checkmark.circle" : "circle.dotted")
                    .foregroundStyle(count == 0 ? HoursInk.success : HoursInk.accent)
                Text(choice.rawValue)
                Spacer(minLength: 6)
                Text("\(count) 人").monospacedDigit()
                if count > 0 { Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .disabled(count == 0)
    }

    private var monthEnd: some View {
        let changes = task.updatedAfterDelivery.count
        let canArchive = task.status?.closed == true || task.expired
        let summary = changes > 0 ? "导出后有 \(changes) 人变化" :
            task.awaitingTransfer ? "待核对迁移" :
            task.exportKind == .cached ? "仅有缓存" :
            task.readyForDelivery ? (canArchive ? "可归档" : "已核齐") : "查看差异"
        return DisclosureGroup(isExpanded: $showChecklist) {
            VStack(alignment: .leading, spacing: 2) {
                if showChecklist {
                    HoursBriefPreview(value: DutyHoursBrief(task: task, history: DutyHoursHistory(desk.timeline)))
                    if !task.closed && !task.awaitingTransfer {
                        HoursReminderMenu(desk: desk, task: task).id(task.id + String(task.deadline.timeIntervalSince1970))
                    }
                }
                checkRow(.pending, task.pending.count)
                checkRow(.review, task.exceptions.count)
                checkRow(.overLimit, task.overLimitPeople.count)
                if task.lastDelivery != nil {
                    checkRow(.updated, changes)
                    Button { Task { await desk.compareDelivery() } } label: {
                        Label("逐格对照上次导出", systemImage: "rectangle.split.2x1")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("hours.delivery.review")
                }
                if !task.departedPeople.isEmpty { checkRow(.departed, task.departedPeople.count) }
                if !task.peopleWithNewProjects.isEmpty { checkRow(.added, task.peopleWithNewProjects.count) }
                if let baseline = task.lastDelivery {
                    Text("上次导出 " + baseline.generatedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote.monospacedDigit()).foregroundStyle(HoursInk.muted)
                }
                Text("按整表核对，各项可能重叠。未交留空，填报 0 天保留零值。")
                    .font(.footnote).foregroundStyle(HoursInk.muted).fixedSize(horizontal: false, vertical: true)
                if canArchive {
                    Button { desk.archive = .init(source: task) } label: {
                        Label("保存并校验加密归档", systemImage: "lock.shield").frame(minHeight: 44)
                    }
                } else {
                    Text("换机前请先结束收集再保存加密归档。进行中的任务不会自动转移。")
                        .font(.footnote).foregroundStyle(HoursInk.muted).padding(.top, 6)
                }
            }
            .buttonStyle(.borderless)
            .font(.subheadline)
            .padding(.bottom, 12)
        } label: {
            let axis = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 10))
            axis {
                Text("月末核对").font(.subheadline.weight(.semibold))
                Text(summary).font(.footnote).foregroundStyle(changes > 0 ? HoursInk.warning : HoursInk.muted)
            }
            .frame(minHeight: 44)
        }
        .disabled(desk.busy)
        .padding(.horizontal, 12)
        .background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 18)
        .accessibilityIdentifier("hours.monthEnd")
    }

    private var rosterBar: some View {
        VStack(spacing: 4) {
            let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) :
                AnyLayout(HStackLayout(spacing: 8))
            layout {
                Menu {
                    ForEach(Filter.allCases.filter { $0 != .updated || task.lastDelivery != nil }, id: \.self) { value in
                        Button("\(value.rawValue) \(filterCount(value))") { select(value) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("\(filter.rawValue) \(filterCount(filter))").font(.title3.bold())
                        Image(systemName: "chevron.down").font(.footnote.bold())
                    }
                    .foregroundStyle(HoursInk.text)
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("hours.filter")
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    let other: Filter = filter == .review ? .pending : .review
                    Button("\(other.rawValue) \(filterCount(other))") { select(other) }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("hours.count." + other.rawValue)
                    Button {
                        searching.toggle()
                        if !searching { search = "" }
                    } label: {
                        Image(systemName: searching ? "xmark" : "magnifyingglass")
                            .frame(width: 44, height: 44)
                            .foregroundStyle(HoursInk.text).background(HoursInk.wash, in: Circle())
                    }
                    .accessibilityLabel(searching ? "收起搜索" : "搜索名单")
                }
            }
            .buttonStyle(.borderless)
            if searching {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(HoursInk.muted)
                    TextField("姓名、工号或项目", text: $search).autocorrectionDisabled()
                        .submitLabel(.search)
                    if !search.isEmpty {
                        Button("清除") { search = "" }.buttonStyle(.borderless)
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 46)
                .background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var dock: some View {
        if !searching && task.awaitingTransfer && !task.expired {
            Button(desk.transferring ? "正在核对腾讯云汇总…" : "重试核对腾讯云") {
                Task { await desk.perform("status") }
            }
            .buttonStyle(HoursPrimary()).accessibilityIdentifier("hours.transfer.retry").hoursDock()
        } else if !searching && task.status != nil {
            if filter == .review, let first = people.first {
                Button { profile = first } label: { Label("开始核对", systemImage: "arrow.right") }
                    .buttonStyle(HoursPrimary()).accessibilityIdentifier("hours.startReview").hoursDock()
            } else if !task.closed && !task.pending.isEmpty {
                Button { previewReminder() } label: {
                    Label("提醒 \(task.pending.count) 位同事", systemImage: "bell")
                }
                .buttonStyle(HoursPrimary()).accessibilityIdentifier("hours.remind").hoursDock()
            } else if !task.exceptions.isEmpty {
                Button("查看需核对") { select(.review) }.buttonStyle(HoursPrimary()).hoursDock()
            } else if task.readyForDelivery && !task.closed {
                Button("结束收集") { decision = .close }.buttonStyle(HoursPrimary()).hoursDock()
            }
        }
    }

    private var content: some View {
        List {
            VStack(spacing: 0) {
                hero
                if task.awaitingTransfer && !task.expired {
                    HoursNotice(text: "核对完成前仅显示本机记录。请保留原任务，暂停分享旧链接。", icon: "lock")
                        .padding(.horizontal, 18).padding(.bottom, 10)
                }
                if task.status == nil && !task.awaitingTransfer {
                    HoursNotice(text: "创建结果未确认，原表已保留。重试会使用同一任务编号。")
                    Button("重试创建链接") { Task { await desk.perform("create") } }
                        .buttonStyle(HoursPrimary()).disabled(desk.busy || task.expired).padding()
                } else if task.status != nil {
                    actions
                    monthControls
                    monthEnd
                }
            }
            .hoursRow(0)

            if task.status != nil {
                rosterBar.id("hours.roster").hoursRow()
                if people.isEmpty {
                    VStack(spacing: 8) {
                        Text(search.isEmpty ? "此名单暂时为空" : "没有符合条件的成员")
                            .foregroundStyle(HoursInk.muted)
                        Button("查看全部") { search = ""; select(.all) }
                            .buttonStyle(.borderless).frame(minHeight: 44)
                    }
                    .frame(maxWidth: .infinity).hoursRow(18, vertical: 16)
                }
                ForEach(people) { person in
                    participant(person)
                        .hoursRow()
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { dock.disabled(desk.busy) }
        .sheet(item: $desk.deliveryReview) { summary in
            HoursDeliveryReview(desk: desk, summary: summary)
        }
        .sheet(item: $reminderPreview, onDismiss: sendReminder) { snapshot in
            HoursReminderSheet(task: snapshot) {
                confirmedReminder = snapshot
                reminderPreview = nil
            }
        }
        .sheet(isPresented: $showingInfo) {
            HoursSummarySheet(task: task, selectMonth: focusMonth)
        }
        .sheet(item: $profile, onDismiss: finishProfile) { person in
            HoursMemberSheet(task: task, person: person, month: month) { action in
                followUp = action
                profile = nil
            }
        }
        .refreshable {
            if (task.status != nil || task.awaitingTransfer) && !task.expired { await desk.perform("status") }
        }
        .task(id: "\(phase)-\(task.status != nil)-\(task.deadline.timeIntervalSince1970)-\(task.awaitingTransfer)") {
            guard phase == .active, !task.expired else { return }
            if task.awaitingTransfer {
                // Also reconcile sealed tasks and unconfirmed legacy creates.
                // Never loop on errors or repeat a write after a lost response.
                if desk.activeID == task.id { await desk.perform("status") }
                return
            }
            guard task.status != nil, task.status?.closed != true else { return }
            var quietChecks = 0
            while !Task.isCancelled {
                if let item = desk.active, item.id == task.id, item.status?.closed != true,
                   Date().timeIntervalSince(item.lastSync ?? .distantPast) >= (item.useWeChat == true ? 12 : 25),
                   desk.share == nil, desk.problem == nil, desk.deliveryReview == nil, desk.table == nil, desk.archive == nil, reminderPreview == nil, decision == nil, !extending, profile == nil, !showingInfo {
                    if await desk.perform("status"), let fresh = desk.active {
                        quietChecks = fresh.matchesForExport(item) ? min(quietChecks + 1, 8) : 0
                    }
                }
                if desk.active?.closed == true { return }
                // Keep manual refresh immediate. After an idle minute, slow polling.
                let seconds: UInt64 = task.useWeChat != true || quietChecks >= 8 ? 60 : quietChecks >= 4 ? 30 : 15
                do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
            }
        }
        .sheet(item: $desk.table, onDismiss: { desk.cleanup() }) { report in
            HoursProjectSheet(desk: desk, report: report, initialMonth: month)
        }
        .sheet(isPresented: $extending) {
            NavigationStack {
                ScrollView {
                  VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(task.invitationPeriod + "工时", systemImage: "calendar.badge.clock").font(.headline)
                        Text("原截止时间 " + task.invitationDeadline + "（北京时间）")
                            .font(.footnote).foregroundStyle(HoursInk.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                     .padding(.bottom, 36)
                     .background { HoursOrbit(progress: task.completionRatio).padding(.horizontal, -20).padding(.top, -20) }
                    DatePicker("新截止时间", selection: $extensionDate,
                               in: DutyHoursFiles.deadlines(from: max(Date(), task.deadline), weChat: task.useWeChat == true))
                    Button("确认延期") {
                        extending = false
                        Task { await desk.perform("extend", extensionDate: extensionDate) }
                    }.buttonStyle(HoursPrimary())
                     .disabled(extensionDate <= max(Date(), task.deadline) || extensionDate.timeIntervalSinceNow >= 180 * 86400)
                    HoursNotice(text: "延期后可继续使用原链接。邀请卡上的时间不会自动更新，请重新分享。")
                  }.padding(20)
                }
                .frame(maxWidth: .infinity)
                .background(HoursInk.paper)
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
                Button("结束并保存加密归档") { closeCollection(thenArchive: true) }
                Button("仅结束收集", role: .destructive) { closeCollection(thenArchive: false) }
            case .export:
                Button("生成 Excel") {
                    if let exportSnapshot { Task { await desk.export(exportSnapshot) } }
                }
                if !task.overLimitPeople.isEmpty { Button("查看超额人员") { select(.overLimit) } }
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
            case .close: Text("结束后无法再修改。选择归档后，请单独保管恢复码并将加密文件存到安全位置。")
            case .sendBack:
                let removed = selected.flatMap { task.submission($0) }?.accepted == true ? 1 : 0
                Text("请通知\(selected?.name ?? "该成员")重新填写全部 \(task.months.count) 个月。退回后已交 \(task.count - removed) 人，待交 \(task.pending.count + removed) 人，旧记录不计入汇总。")
            case .export: Text(exportMessage)
            }
        }
    }

    private func previewReminder() {
        Task {
            guard !desk.busy, !task.closed, !task.awaitingTransfer else { return }
            if Date().timeIntervalSince(task.lastSync ?? .distantPast) > 15 {
                guard await desk.perform("status") else { return }
            }
            guard let latest = desk.active, latest.id == task.id, !latest.closed else { return }
            guard !latest.pending.isEmpty else { desk.problem = "已收齐，无需再催报。"; return }
            reminderPreview = latest
        }
    }

    private func sendReminder() {
        guard let snapshot = confirmedReminder else { return }
        confirmedReminder = nil
        Task { await desk.remind(snapshot) }
    }

    private func closeCollection(thenArchive: Bool) {
        Task {
            guard let current = desk.active, current.id == task.id, current.matchesForExport(task) else {
                desk.problem = "汇总有变化，请重新核对后再结束收集。"
                return
            }
            guard await desk.perform("close"), thenArchive, let closed = desk.active,
                  closed.id == task.id, closed.status?.closed == true else { return }
            desk.archive = .init(source: closed)
        }
    }

    private func prepareExport() {
        Task {
            // Confirm the exact snapshot that will be written. A failed refresh
            // never silently falls back to an older local copy.
            if !task.awaitingTransfer && !task.expired && task.status?.closed != true {
                guard await desk.perform("status") else { return }
            }
            guard let latest = desk.active, latest.id == task.id else { return }
            exportSnapshot = latest
            decision = .export
        }
    }

    private var exportMessage: String {
        guard let task = exportSnapshot else { return "请重新打开汇总。" }
        let local = task.awaitingTransfer || task.exportKind == .cached
        let label = local ? "本机记录" : task.readyForDelivery ? "交付副本" : task.complete ? "待核对表" : "进度表"
        var message = label + " · 已交 \(task.count)/\(task.participants.count) 人，待交 \(task.pending.count) 人。\n"
        message += task.months.indices.map { task.months[$0].key + " 合计 " + task.total($0).formatted() + " 天" }
            .joined(separator: "\n") + "\n"
        if local {
            let time = task.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? "时间未知"
            message += "仅导出本机记录（\(time)），可能缺少后续提交。"
        }
        if !task.complete { message += "未交、退回或无法读取的工时留空。" }
        if !task.overLimitPeople.isEmpty { message += "有 \(task.overLimitPeople.count) 人超额，仅供核对，请先退回重填。" }
        if !task.departedPeople.isEmpty { message += "含 \(task.departedPeople.count) 人离职日期。" }
        if !task.updatedAfterDelivery.isEmpty { message += "上次导出后 \(task.updatedAfterDelivery.count) 人有变化。" }
        if task.additionCount > 0 { message += "表尾追加 \(task.additionCount) 行新项目。" }
        if !task.exceptions.isEmpty { message += "\(task.exceptions.count) 人需核对。" }
        message += "导出后回读表头、工号、公式、合并区域和月合计，核对通过后才能分享。原筛选将保留，查看全员请清除筛选。"
        if task.status?.closed != true && !task.expired { message += "导出不结束收集。" }
        return message
    }

    private func finishProfile() {
        guard let followUp else { return }
        self.followUp = nil
        guard desk.activeID == task.id else { return }
        switch followUp {
        case .detail(let person):
            Task { await desk.showTable(person) }
        case .review(let person, let version, let approved):
            Task { await desk.review(person, version: version, approved: approved) }
        case .sendBack(let person, let version):
            selected = person
            selectedVersion = version
            decision = .sendBack
        }
    }

    private func participant(_ person: DutyHoursCollection.Participant) -> some View {
        let submission = task.submission(person)
        let review = task.needsReview(person)
        let reason = review ? task.reviewReasons(person).first : nil
        let approved = task.isReviewed(person)
        return Button { profile = person } label: {
            HStack(spacing: 13) {
                if !textSize.isAccessibilitySize { HoursAvatar(name: person.name) }
                VStack(alignment: .leading, spacing: 3) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(person.name).font(.headline)
                            Text(person.employeeID).font(.footnote.monospacedDigit()).foregroundStyle(HoursInk.muted)
                        }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) {
                            Text(person.name).font(.headline)
                            Text(person.employeeID).font(.footnote.monospacedDigit()).foregroundStyle(HoursInk.muted)
                        }
                    }
                    if let month, let actual = task.reportedDays(for: person, in: month) {
                        Text("\(month) · 实填 \(actual.formatted()) 天")
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                    if filter == .updated, let revision = task.revisionReason(person) {
                        Text(revision.rawValue).fontWeight(.semibold).foregroundStyle(HoursInk.accent)
                    }
                    if filter == .departed {
                        Text("离职 " + task.departure(person)).monospacedDigit()
                    } else if filter == .added, let submission {
                        Text("新增 " + submission.additions.map(\.code).joined(separator: "、"))
                            .lineLimit(2)
                    }
                    if let reason {
                        Text(reason).foregroundStyle(HoursInk.warning).lineLimit(2)
                    } else if submission?.returned == true {
                        Text("已退回，待重填").foregroundStyle(HoursInk.warning)
                    } else if submission?.accepted == true {
                        Text(approved ? "本机已核对" : "已提交").foregroundStyle(HoursInk.success)
                    } else if filter != .pending {
                        Text("未提交").foregroundStyle(HoursInk.muted)
                    }
                }.font(.footnote)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(HoursInk.muted)
            }
            .frame(minHeight: 52).padding(.vertical, 9)
            .overlay(alignment: .bottom) {
                Rectangle().fill(HoursInk.muted.opacity(0.22)).frame(height: 0.5)
                    .padding(.leading, textSize.isAccessibilitySize ? 0 : 55)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(desk.busy)
        .accessibilityIdentifier("hours.member." + person.id)
    }
}

private enum HoursMemberAction {
    typealias Person = DutyHoursCollection.Participant
    case detail(Person), review(Person, Int, Bool), sendBack(Person, Int)
}

private struct HoursMemberSheet: View {
    @Environment(\.scenePhase) private var phase
    let task: DutyHoursCollection
    let person: DutyHoursCollection.Participant
    let month: String?
    let finish: (HoursMemberAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    private var submitted: DutyHoursCollection.Submission? { task.submission(person) }

    // Project navigation stays above the list of monthly totals
    // and away from the return confirmation in the bottom action bar.
    private var memberHeader: some View {
        let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) :
            AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                HoursAvatar(name: person.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("工号 " + person.employeeID).font(.subheadline.monospacedDigit())
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { finish(.detail(person)) } label: {
                Label("项目明细", systemImage: "list.bullet.rectangle")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .accessibilityIdentifier("hours.person.detail")
        }
        .padding(.bottom, 32)
        .background { HoursOrbit(progress: task.completionRatio).padding(.horizontal, -20).padding(.top, -20) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    memberHeader
                    if !task.departure(person).isEmpty {
                        LabeledContent("离职时间", value: task.departure(person))
                    }
                    if let submitted, submitted.accepted {
                        Label("第 \(submitted.version) 版 · " + Date(timeIntervalSince1970: TimeInterval(submitted.submittedAt))
                            .formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                            .font(.footnote).foregroundStyle(HoursInk.muted)
                        if task.updatedAfterDelivery.contains(person) {
                            HoursNotice(text: "上次导出后，这条记录有变化。请按当前版本核对。", icon: "doc.badge.clock")
                        }
                        if task.migratedToWeChat == true && !task.closed {
                            HoursNotice(text: "换用新链接后，首次提交的浏览器可能无法直接修改。仅在本人要求重新填写时退回。")
                        }
                        if !submitted.additions.isEmpty {
                            LabeledContent("新增项目", value: "\(submitted.additions.count) 项")
                        }
                        let reasons = task.reviewReasons(person)
                        if !reasons.isEmpty {
                            HoursNotice(text: reasons.joined(separator: "\n"), icon: "exclamationmark.circle")
                        }
                        if let date = task.reviewedAt(person) {
                            Text("本机核对于 " + date.formatted(date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundStyle(HoursInk.success)
                        }
                        Text("实填 / 原表").font(.headline)
                        ForEach(task.months.indices, id: \.self) { i in
                            monthComparison(submitted, index: i)
                        }
                    } else if submitted?.unreadable == true {
                        HoursNotice(text: "日期或项目无法核对，未计入汇总，请退回重填。")
                    } else {
                        HoursNotice(text: submitted?.returned == true ? "已退回，请通知本人重新填写。" : "还未提交工时。")
                    }
                }
                .padding(20).frame(maxWidth: 680)
            }
            .frame(maxWidth: .infinity)
            .background(HoursInk.paper)
            .safeAreaInset(edge: .bottom, spacing: 0) { reviewActions }
            .navigationTitle("成员填报").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .tint(HoursInk.accent)
        .presentationDetents(textSize.isAccessibilitySize || submitted != nil ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .privacySensitive()
        .overlay { if phase != .active { HoursInk.paper.ignoresSafeArea() } }
    }

    private func monthComparison(_ record: DutyHoursCollection.Submission, index: Int) -> some View {
        let column = task.months[index]
        let amount = record.hundredths(index)
        let delta = amount - column.days * 100
        let selected = column.key == month
        let stacked = textSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 5) {
            layout {
                Text(column.key + (selected ? " · 当前" : ""))
                    .foregroundStyle(selected ? HoursInk.accent : HoursInk.text)
                if !stacked { Spacer() }
                Text("\((Double(amount) / 100).formatted()) / \(column.days) 天").font(.body.weight(.semibold))
            }
            if delta != 0 {
                Text((delta > 0 ? "超出 " : "少于原表 ") + (Double(abs(delta)) / 100).formatted() + " 天")
                    .font(.footnote).foregroundStyle(HoursInk.warning)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .padding(.vertical, 4)
    }

    @ViewBuilder private var reviewActions: some View {
        if let submitted, !task.awaitingTransfer || task.expired {
            let canReturn = !task.closed && !submitted.returned && submitted.submittedAt > 0
            let canReview = submitted.accepted && !task.exceedsLimit(submitted) && !task.reviewReasons(person).isEmpty
            if canReturn || canReview {
                let layout = textSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    if canReturn {
                        Button("退回重填") { finish(.sendBack(person, submitted.version)) }
                            .frame(minWidth: 92, minHeight: 44)
                            .accessibilityIdentifier("hours.person.return")
                    }
                    if canReview {
                        let approved = task.isReviewed(person)
                        Button(approved ? "撤销核对" : "核对通过") {
                            finish(.review(person, submitted.version, !approved))
                        }
                        .buttonStyle(HoursPrimary())
                        .accessibilityIdentifier("hours.person.review")
                    }
                }.hoursDock()
            }
        }
    }
}

private struct HoursSummarySheet: View {
    @Environment(\.scenePhase) private var phase
    let task: DutyHoursCollection
    let selectMonth: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(task.originalName, systemImage: "doc.text").font(.headline)
                        LabeledContent(task.collectionState, value: "\(task.count) / \(task.participants.count) 人已交")
                        ProgressView(value: task.completionRatio).tint(HoursInk.accent)
                            .accessibilityLabel("已提交比例")
                    }
                    .padding(.bottom, 36)
                    .background { HoursOrbit(progress: task.completionRatio).padding(.horizontal, -20).padding(.top, -20) }
                    Divider()
                    LabeledContent("已核对（含无异常）", value: "\(task.checked.count) 人")
                    LabeledContent("待交", value: "\(task.pending.count) 人")
                    LabeledContent("需核对", value: "\(task.exceptions.count) 人")
                    if let baseline = task.lastDelivery {
                        LabeledContent("最近导出", value: baseline.generatedAt.formatted(date: .abbreviated, time: .shortened))
                        let updates = task.updatedAfterDelivery.count
                        if updates > 0 {
                            HoursNotice(text: "导出后有 \(updates) 人记录变化。请返回任务查看「导出后变化」。")
                        }
                    }
                    if task.status?.members.contains(where: { $0.unreadable == true }) == true {
                        HoursNotice(text: "无法读取的记录同时计入待交和需核对，不计入有效工时。")
                    }
                    if task.enhanced || task.additionCount > 0 || !task.departedPeople.isEmpty {
                        LabeledContent("新增项目", value: "\(task.additionCount) 项")
                        LabeledContent("离职", value: "\(task.departedPeople.count) 人")
                    }
                    if !task.overLimitPeople.isEmpty {
                        LabeledContent("超额需退回", value: "\(task.overLimitPeople.count) 人")
                            .foregroundStyle(HoursInk.warning)
                    }
                    Divider()
                    ForEach(task.months.indices, id: \.self) { i in
                        Button {
                            selectMonth(task.months[i].key)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(task.months[i].key).font(.headline.monospacedDigit())
                                    Text(task.count == 0 ? "暂无提交" : "已报 " + task.total(i).formatted() + " 人天")
                                        .font(.body.weight(.medium))
                                    Text("每人标准 \(task.months[i].days) 天")
                                        .font(.footnote).foregroundStyle(HoursInk.muted)
                                }
                                .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("hours.summary.month." + task.months[i].key)
                        .disabled(task.status == nil)
                    }
                    LabeledContent("截止（北京时间）", value: task.invitationDeadline)
                    if let updated = task.lastSync {
                        LabeledContent("最近同步", value: updated.formatted(date: .abbreviated, time: .standard))
                    }
                    if task.expired {
                        HoursNotice(text: "在线保存期已结束。可在原任务菜单保存本机加密归档。", icon: "archivebox")
                    } else {
                        HoursNotice(text: "在线记录预计于 " + cleanupDate + " 清理（北京时间）。请先核对、结束收集并保存加密归档。导出不会结束收集。", icon: "archivebox")
                    }
                }.padding(20).frame(maxWidth: 680)
            }
            .frame(maxWidth: .infinity)
            .background(HoursInk.paper)
            .navigationTitle("汇总与原表").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.tint(HoursInk.accent)
        .privacySensitive()
        .overlay { if phase != .active { HoursInk.paper.ignoresSafeArea() } }
    }

    private var cleanupDate: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "zh_CN")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        format.dateFormat = "yyyy年M月d日 HH:mm"
        return format.string(from: task.deadline.addingTimeInterval(30 * 86400))
    }
}

private struct HoursProjectSheet: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var vertical
    typealias Row = DutyHoursCollection.TableRow
    @ObservedObject var desk: HoursDesk
    let report: HoursDesk.Report
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var query = ""
    @State private var month: String?
    @State private var viewMode: Mode
    @State private var preview: URL?
    @State private var previewError: String?
    #if HOURS_CLOUDBASE_TRIAL
    @State private var trialShare: HoursDesk.Share?
    #endif

    private enum Mode: String, CaseIterable {
        case submitted = "已交", attended = "有出勤", all = "全部", new = "新增项目", departed = "离职", review = "需核对"
    }

    init(desk: HoursDesk, report: HoursDesk.Report, initialMonth: String?) {
        self.desk = desk
        self.report = report
        _month = State(initialValue: initialMonth)
        _viewMode = State(initialValue: report.person != nil || report.snapshot.count == 0 ? .all : .submitted)
    }

    private var task: DutyHoursCollection { report.snapshot }
    private var columns: [Int] { task.displayedColumns(for: month) }
    private var showColumns: Bool { columns.count <= 2 && textSize < .xLarge }
    @ScaledMetric(relativeTo: .caption) private var columnWidth: CGFloat = 62
    private var rows: [Row] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let indexes = columns
        return report.rows.filter { row in
            guard row.matches(key) else { return false }
            switch viewMode {
            case .submitted: return row.days != nil
            case .attended:
                guard let days = row.days else { return false }
                return indexes.contains { days.indices.contains($0) && days[$0] > 0 }
            case .all: return true
            case .new: return row.added
            case .departed: return !row.departure.isEmpty
            case .review: return row.review
            }
        }
    }

    private var scrollControls: Bool { textSize >= .xxLarge || vertical == .compact }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !scrollControls {
                    controls
                        .padding(.bottom, 38)
                        .background(HoursOrbit(progress: task.completionRatio))
                }
                results(rows)
            }
            .background(HoursInk.paper)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(report.person.map { $0.name + " · 项目明细" } ?? "填报表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "姓名、工号、项目编号或名称")
            .quickLookPreview($preview)
            #if HOURS_CLOUDBASE_TRIAL
            .sheet(item: $trialShare) { share in ActivityView(items: [share.content]) }
            #endif
        }
        .tint(HoursInk.accent)
        .privacySensitive()
        .overlay { if phase != .active { HoursInk.paper.ignoresSafeArea() } }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            let stacked = textSize >= .xxLarge
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) :
                AnyLayout(HStackLayout(spacing: 6))
            layout {
                Picker("查看范围", selection: $viewMode) {
                    ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.pickerStyle(.menu)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("hours.table.scope")
                if task.months.count > 1 {
                    Menu {
                        Button("整表") { month = nil }
                        ForEach(task.months, id: \.key) { column in
                            Button(column.key) { month = column.key }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(month ?? "整表")
                            Image(systemName: "chevron.down").font(.caption2.bold())
                        }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("hours.table.month")
                }
                if !stacked { Spacer(minLength: 0) }
                if desk.busy { ProgressView() }
                if report.person == nil && report.savedMonth == nil {
                    Button("原表预览") { Task { await openPreview() } }
                        .disabled(desk.busy)
                }
            }.frame(minHeight: 44)
            syncInfo
            if let previewError { Text(previewError).font(.footnote).foregroundStyle(.orange) }
        }.padding(.horizontal)
    }

    @ViewBuilder private var syncInfo: some View {
        #if HOURS_CLOUDBASE_TRIAL
        if let trial = report.trial {
            Text("模拟试填 · 已交 \(task.count)/39 人 · 需核对 \(task.exceptions.count) 人")
                .font(.subheadline.weight(.medium))
            Text("只读快照 · " + trial.capturedAt.formatted(date: .abbreviated, time: .standard))
                .font(.caption).foregroundStyle(.secondary)
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 20))
            layout {
                Button("导出模拟 Excel") {
                    Task {
                        do {
                            previewError = nil
                            let file = try await desk.previewFile(report)
                            desk.keepPreview(file)
                            trialShare = .init(content: file)
                        } catch { previewError = "未能导出模拟表，请重新打开试填汇总。" }
                    }
                }.frame(minHeight: 44)
                if let address = trial.invitationAddress, Date() < task.deadline {
                    Button("分享试填链接") {
                        guard desk.table?.id == report.id, Date() < task.deadline else { return }
                        let text = "工时试填 · 仅限模拟数据\n请选不同的体验员，勿填真实信息。\n" + address
                        trialShare = .init(content: SharePayload(text, title: "微信工时试填", preview: UIImage(named: "DutyHoursMark")))
                    }.frame(minHeight: 44)
                }
            }.disabled(desk.busy)
        } else { lastSync }
        #else
        lastSync
        #endif
    }

    @ViewBuilder private var lastSync: some View {
        if report.savedMonth != nil {
            Text("只读历史 · 原表和汇总 Excel 请从加密归档提取")
                .font(.caption).foregroundStyle(.secondary)
        } else if let date = task.lastSync {
            Text((task.expired || task.awaitingTransfer ? "本机记录 " : "同步于 ") + date.formatted(date: .abbreviated, time: .standard))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func results(_ visible: [Row]) -> some View {
        if visible.isEmpty {
            ScrollView {
                VStack(spacing: 14) {
                    if scrollControls { controls }
                    Image(systemName: "tablecells").font(.largeTitle).foregroundStyle(.secondary)
                    Text(viewMode == .submitted && task.count == 0 ? "还没有人提交" : "没有匹配的项目")
                    Button("查看全部") { query = ""; viewMode = .all }.frame(minHeight: 44)
                }.frame(maxWidth: .infinity).padding(.vertical)
            }.scrollDismissesKeyboard(.interactively)
        } else {
            let people = Set(visible.map { $0.person.id }).count
            List {
                if scrollControls {
                    controls
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                        .buttonStyle(.borderless)
                        .listRowBackground(HoursInk.wash)
                }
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
                    ForEach(visible) { row in projectRow(row).listRowBackground(HoursInk.paper) }
                } header: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(people) 人 · \(visible.count) 行").font(.subheadline.bold())
                            if let sum = visibleDays(visible) {
                                Text("所列行合计 " + sum.formatted() + " 人天")
                                    .font(.caption.monospacedDigit())
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if showColumns {
                            ForEach(columns, id: \.self) { i in
                                Text(task.months[i].key).font(.caption.monospacedDigit())
                                    .frame(width: columnWidth, alignment: .trailing)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain).scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden)
        }
    }

    private func visibleDays(_ visible: [Row]) -> Double? {
        let indexes = columns
        var total = 0
        var submitted = false
        for row in visible {
            guard let days = row.days else { continue }
            for i in indexes where days.indices.contains(i) {
                total += Int((days[i] * 100).rounded())
                submitted = true
            }
        }
        return submitted ? Double(total) / 100 : nil
    }

    private func projectRow(_ row: Row) -> some View {
        let layout = textSize >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(alignment: .leading, spacing: 7) {
            layout {
                HStack {
                    HoursAvatar(name: row.person.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.person.name).font(.headline)
                        Text(row.person.employeeID).font(.caption.monospacedDigit()).foregroundStyle(HoursInk.muted)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(row.state).font(.caption.bold()).foregroundStyle(row.review ? HoursInk.warning : HoursInk.muted)
            }
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text((row.added ? "新增 · " : "") + row.project.title)
                        .font(.subheadline.weight(.medium)).foregroundStyle(row.added ? HoursInk.accent : HoursInk.text)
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
            ForEach(columns, id: \.self) { i in
                let value = row.days.map { $0[i].formatted() + " 天" } ?? "—"
                HStack(spacing: 6) {
                    if !showColumns { Text(task.months[i].key).font(.caption).foregroundStyle(.secondary) }
                    Text(value).font(.subheadline.bold()).foregroundStyle(row.days == nil ? HoursInk.muted : HoursInk.text)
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
            let file = try await desk.previewFile(report)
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

/// Separate read-only recovery keeps an old archive from replacing newer
/// submissions. Neither the original task file nor the Keychain is modified.
private struct HoursArchiveSheet: View {
    let request: HoursDesk.ArchiveRequest
    @ObservedObject var desk: HoursDesk
    @ObservedObject var workspace: WeeklyPlannerWorkspace
    let openSavedMonth: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var recovery = ""
    @State private var saved = false
    @State private var picking = false
    @State private var working = false
    @State private var errorText: String?
    @State private var preview: DutyHoursFiles.Archive?
    @State private var sharing: HoursDesk.Share?
    @State private var folder: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let preview {
                        summary(preview)
                    } else if let source = request.source {
                        saveForm(source)
                    } else {
                        restoreForm
                    }
                    if let errorText { HoursNotice(text: errorText) }
                    if working { ProgressView("正在核对权限与归档…") }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding(20)
                .disabled(working)
            }
            .frame(maxWidth: .infinity)
            .background(HoursInk.paper)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.defaultMinListRowHeight, 54)
            .navigationTitle(request.source == nil ? "打开加密归档" : "保存加密归档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(working) }
            }
        }
        .interactiveDismissDisabled(working)
        .tint(HoursInk.accent)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): Task { await run(.restore(url)) }
            case .failure: errorText = "请从「文件」选择完整的 .yonghours 归档。"
            }
        }
        .sheet(item: $sharing, onDismiss: cleanup) { share in ActivityView(items: [share.content]) }
        .onAppear {
            if request.source != nil && recovery.isEmpty { recovery = DutyHoursFiles.recoveryCode() }
        }
        .onDisappear { cleanup() }
        .privacySensitive()
        .overlay {
            if phase != .active { HoursInk.paper.ignoresSafeArea() }
        }
    }

    private func saveForm(_ item: DutyHoursCollection) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.invitationPeriod + "工时").font(.title2.bold())
            Text("已交 \(item.count)/\(item.participants.count) 人 · 需核对 \(item.exceptions.count) 人")
            if item.expired && item.status?.closed != true {
                HoursNotice(text: "在线保存期已结束。归档仅包含最后一次收到的记录。")
            }
            Text("分享前自动解密试读，核对原表、成员和导出结果。归档不含群链接及登录凭据。")
                .foregroundStyle(HoursInk.muted)
            Divider()
            Text("先单独保存恢复码").font(.headline)
            Text(recovery).font(.system(.body, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true).padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
            Button("复制恢复码到本机 · 3 分钟有效") {
                guard !recovery.isEmpty else { return }
                UIPasteboard.general.setItems([[UTType.plainText.identifier: recovery]],
                                             options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(180)])
                ToastCenter.shared.show("请保存到自己的密码管理器", style: .success)
            }.frame(minHeight: 44)
            HoursNotice(text: "每份归档有独立恢复码，关闭后无法找回。请勿与文件放在一起或发到群里。", icon: "lock")
            Toggle("已单独保存恢复码", isOn: $saved)
            Button("保存加密归档") { Task { await run(.save(item)) } }
                .buttonStyle(HoursPrimary()).disabled(!saved || recovery.isEmpty)
        }
    }

    private var restoreForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("恢复历史汇总").font(.title2.bold())
            Text(desk.legacy ? "使用原内置账号和原部门打开 .yonghours 归档。" :
                 "换机后登录同一部门账号，输入恢复码并选择 .yonghours 文件。恢复为只读历史，不会重开填报。")
                .foregroundStyle(HoursInk.muted)
            SecureField("粘贴该归档的恢复码", text: $recovery)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(14).background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 14))
            Button("选择加密归档") { picking = true }
                .buttonStyle(HoursPrimary()).disabled(recovery.isEmpty)
        }
    }

    private func summary(_ file: DutyHoursFiles.Archive) -> some View {
        let item = file.snapshot
        return VStack(alignment: .leading, spacing: 14) {
            Text(item.invitationPeriod + "工时").font(.title2.bold())
            Label("原表和汇总校验通过 · 只读", systemImage: "lock.shield").foregroundStyle(HoursInk.success)
            if let current = desk.timeline.first(where: { $0.id == item.id }) {
                if current.digest != item.digest {
                    HoursNotice(text: "同编号的本机原表与归档不一致，请核对来源。现有任务不会被覆盖。", icon: "exclamationmark.shield")
                } else if let status = current.status, let saved = item.status {
                    let versions = Dictionary(uniqueKeysWithValues: saved.members.map { ($0.ref, $0.version) })
                    let changed = status.members.filter { versions[$0.ref] != $0.version }.count
                    if changed > 0 {
                        HoursNotice(text: "归档与本机有 " + String(changed) + " 人的填报版本不同，请核对后再提取。", icon: "clock.arrow.circlepath")
                    }
                }
            }
            Text(file.date.formatted(date: .abbreviated, time: .shortened))
            Text("已交 \(item.count)/\(item.participants.count) 人 · 需核对 \(item.exceptions.count) 人")
            ForEach(item.months.indices, id: \.self) { index in
                Text(item.monthSummary(index)).monospacedDigit()
            }
            if desk.timeline.contains(where: { $0.id == item.id }) {
                HoursNotice(text: "本机已有同一任务，请在历史月份中查看。", icon: "calendar")
            } else {
                Button("恢复到本机历史月份") { Task { await run(.store(file)) } }
                    .buttonStyle(HoursPrimary()).accessibilityIdentifier("hours.archive.retain")
                Text("仅加密保存填报明细，供本机查看和上月项目比对。原表与恢复码仍需单独保管。")
                    .font(.footnote).foregroundStyle(HoursInk.muted)
            }
            HoursNotice(text: "提取后为普通 Excel，含个人填报信息。请仅保存至获授权的位置。", icon: "lock")
            Button("提取汇总 Excel") { Task { await run(.extract(file, false)) } }.frame(minHeight: 44)
            Button("提取空白原表") { Task { await run(.extract(file, true)) } }.frame(minHeight: 44)
        }
    }

    private enum Operation: Sendable {
        case save(DutyHoursCollection), restore(URL), extract(DutyHoursFiles.Archive, Bool), store(DutyHoursFiles.Archive)
    }

    @MainActor private func run(_ operation: Operation) async {
        guard !working else { return }
        working = true
        errorText = nil
        defer { working = false }
        var generated: URL?
        do {
            let client = try await desk.authorizeArchive(request, workspace: workspace)
            let code = recovery
            switch operation {
            case .restore(let url):
                let value = try await Task.detached(priority: .userInitiated) {
                    try DutyHoursFiles.restoreArchive(url, scope: client.archiveScope, code: code)
                }.value
                try client.validate()
                guard request.id == desk.archive?.id, !Task.isCancelled else { throw CancellationError() }
                preview = value
                recovery = ""
            case .save(let item):
                generated = try await Task.detached(priority: .userInitiated) {
                    try DutyHoursFiles.archive(item, scope: client.scope, archiveScope: client.archiveScope, code: code)
                }.value
            case .store(let file):
                let saved = try await Task.detached(priority: .userInitiated) {
                    try DutyHoursFiles.storeHistory(file, scope: client.scope)
                }.value
                try client.validate()
                guard request.id == desk.archive?.id, !Task.isCancelled,
                      let month = saved.snapshot.months.map(\.key).max() else { throw CancellationError() }
                desk.savedHistory.append(saved)
                openSavedMonth(month)
                dismiss()
            case .extract(let file, let original):
                generated = try await Task.detached(priority: .userInitiated) {
                    try DutyHoursFiles.extract(file, original: original)
                }.value
            }
            if let generated {
                try client.validate()
                guard request.id == desk.archive?.id, !Task.isCancelled else { throw CancellationError() }
                folder = generated.deletingLastPathComponent()
                sharing = .init(content: generated)
            }
        } catch {
            if let generated { try? FileManager.default.removeItem(at: generated.deletingLastPathComponent()) }
            if let failure = error as? DutyHoursCollection.Failure,
               failure.requiresReauthorization {
                if request.id == desk.archive?.id { desk.handle(failure) }
                return
            }
            errorText = (error as? LocalizedError)?.errorDescription ?? "归档操作未完成，请检查网络、文件和剩余空间后重试。"
        }
    }

    private func cleanup() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }
}


private struct HoursShareSheet: UIViewControllerRepresentable {
    let content: Any
    let onExported: (@MainActor @Sendable () -> Void)?

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [content], applicationActivities: nil)
        if let onExported {
            sheet.completionWithItemsHandler = { _, completed, _, error in
                guard completed, error == nil else { return }
                Task { @MainActor in onExported() }
            }
        }
        return sheet
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}


private struct HoursReminderSheet: View {
    let task: DutyHoursCollection
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let pending = task.pending
        let names = pending.filter {
            search.isEmpty || PinyinMatcher.matches(name: $0.name, query: search) || $0.employeeID.localizedStandardContains(search)
        }
        NavigationStack {
            List {
                Section {
                    HoursNotice(text: "名单仅供核对。通知只包含月份、截止时间、待交人数和群链接。请在分享时选择对应群聊。", icon: "lock")
                }
                ForEach(names) { person in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(person.name).font(.headline)
                        Text(person.employeeID + (task.submission(person)?.returned == true ? " · 已退回" : " · 未交"))
                            .font(.subheadline).foregroundStyle(HoursInk.muted)
                    }
                }
                if names.isEmpty { Text("没有符合条件的成员").foregroundStyle(HoursInk.muted) }
            }
            .departmentToolSurface()
            .searchable(text: $search, prompt: "姓名、拼音或工号")
            .navigationTitle("待交 \(pending.count) 人")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button("分享催报通知", action: confirm).buttonStyle(HoursPrimary()).disabled(pending.isEmpty).hoursDock()
            }
        }
        .tint(HoursInk.accent)
    }
}

private struct HoursBriefPreview: View {
    let value: DutyHoursBrief
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(value.step.rawValue, systemImage: "arrow.right.circle.fill")
                .font(.headline).foregroundStyle(HoursInk.accent)
            DisclosureGroup("月报草稿") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(value.report).font(.callout.monospacedDigit())
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    ShareLink(item: value.report) {
                        Label("分享月报", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                    }
                    if let reminder = value.reminder {
                        Divider()
                        Text(reminder).font(.callout).textSelection(.enabled)
                        ShareLink(item: reminder) {
                            Label("分享催办文字", systemImage: "bell").frame(minHeight: 44)
                        }
                    }
                }.padding(.vertical, 8)
            }
            .accessibilityIdentifier("hours.brief")
            Divider()
        }.padding(.top, 6)
    }
}

private struct HoursReminderMenu: View {
    @ObservedObject var desk: HoursDesk
    let task: DutyHoursCollection
    @State private var pending: Date?
    @State private var changing = false

    var body: some View {
        Menu {
            ForEach([24, 1], id: \.self) { hours in
                Button("提前 \(hours) 小时") {
                    changing = true
                    Task {
                        if let result = await desk.remind(task, hours: hours) { pending = result }
                        changing = false
                    }
                }.disabled(DutyHoursBrief.reminderDate(deadline: task.deadline, hours: hours) == nil)
            }
            if pending != nil {
                Button("取消本机提醒", role: .destructive) {
                    DutyHoursReminder.cancel(task.id)
                    pending = nil
                }
            }
        } label: {
            Label(pending.map { "提醒我核对 · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "截止前提醒我核对",
                  systemImage: pending == nil ? "bell" : "bell.badge")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .task { pending = await DutyHoursReminder.pending(task.id) }
        .disabled(changing || (pending == nil && DutyHoursBrief.reminderDate(deadline: task.deadline, hours: 1) == nil))
        .accessibilityIdentifier("hours.remind.organizer")
    }
}

private struct HoursDeliveryReview: View {
    @ObservedObject var desk: HoursDesk
    let summary: HoursDesk.DeliveryReview
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            if desk.deliveryReview?.id == summary.id, desk.loaded {
                results
                    .navigationTitle("上次导出与当前汇总")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dismiss() }.accessibilityIdentifier("hours.delivery.close")
                        }
                    }
                    .searchable(text: $query, prompt: "姓名、工号、项目、月份或单元格")
            }
        }
        .privacySensitive()
        .overlay { if phase != .active { HoursInk.paper.ignoresSafeArea() } }
    }

    private var results: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = summary.changes.indices.filter { i in
            let entry = summary.changes[i]
            return term.isEmpty || [entry.member, entry.project, entry.field, entry.address].contains {
                $0.localizedStandardContains(term)
            }
        }
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(rows.isEmpty ? "没有匹配的单元格变化" : "共 \(rows.count) 项单元格变化",
                          systemImage: rows.isEmpty ? "equal.circle" : "arrow.left.arrow.right.circle")
                        .font(.headline).foregroundStyle(HoursInk.accent)
                    Text("上次导出 " + summary.generatedAt.formatted(date: .abbreviated, time: .shortened))
                    if let synced = summary.syncedAt {
                        Text("本机汇总 " + synced.formatted(date: .abbreviated, time: .shortened))
                    }
                    Text("空白表示未写值，0 天为明确填零。人员状态与审核标记变化不一定改变单元格。")
                        .foregroundStyle(HoursInk.muted)
                }.font(.footnote).padding(.vertical, 6)
            }
            Section {
                ForEach(rows, id: \.self) { i in
                    let entry = summary.changes[i]
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.member).font(.headline)
                        Text(entry.project).font(.subheadline).foregroundStyle(HoursInk.muted)
                        Text(entry.field + "  ·  " + entry.address).font(.footnote.monospacedDigit())
                        Text(entry.previous + "  →  " + entry.current)
                            .font(.body.weight(.medium).monospacedDigit()).foregroundStyle(HoursInk.accent)
                    }
                    .padding(.vertical, 5).textSelection(.enabled)
                }
            }
        }.listStyle(.insetGrouped)
    }
}
