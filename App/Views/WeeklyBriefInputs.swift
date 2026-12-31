import CryptoKit
import SwiftUI

/// Only presentation preferences migrate between weeks. Drafts are confined to their approved sheet.
enum WeeklyBriefStyleMemory {
    private struct Saved: Codable {
        let week: String
        let format: WeeklyBrief.Layout
    }

    private static func key(owner: String) -> String {
        let digest = SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
        return "weekly.brief.layout.v1." + digest
    }

    static func previous(week: String, owner: String) -> WeeklyBrief.Layout? {
        guard !owner.isEmpty, let value = UserDefaults.standard.data(forKey: key(owner: owner)),
              let saved = try? JSONDecoder().decode([Saved].self, from: value) else { return nil }
        return saved.first(where: { $0.week == WeeklyWeek.shift(week, by: -1) })?.format
    }

    static func remember(_ layout: WeeklyBrief.Layout, week: String, owner: String) {
        guard !owner.isEmpty else { return }
        let storageKey = key(owner: owner)
        let value = UserDefaults.standard.data(forKey: storageKey) ?? Data()
        var recent = (try? JSONDecoder().decode([Saved].self, from: value)) ?? []
        recent.removeAll { $0.week == week }
        recent.insert(Saved(week: week, format: layout), at: 0)
        if let encoded = try? JSONEncoder().encode(Array(recent.prefix(8))) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }
}

/// Do not use the original workbook, raw memo content or employee rows in any presentation.
@MainActor
final class WeeklyBriefInputs: ObservableObject {
    struct Hours: Identifiable, Equatable, Sendable {
        let id: UUID
        let line: String
        let date: Date
    }

    @Published private(set) var hours: [Hours] = []
    @Published private(set) var handoff: String?
    @Published private(set) var busy = false
    @Published private(set) var problem: String?
    @Published var chosenHours: UUID?
    @Published var includeHandoff = false
    private var version = UUID()
    private var client: DutyHoursConnection?
    private var authorizedAt: Date?
    private var memoScope: String?

    var lines: [String] {
        var result = [String]()
        if includeHandoff, let handoff { result.append(handoff) }
        if let choice = hours.first(where: { $0.id == chosenHours }) { result.append(choice.line) }
        return result
    }

    func invalidate() {
        version = UUID()
        busy = false
        problem = nil
        hours = []
        client = nil
        authorizedAt = nil
        chosenHours = nil
        includeHandoff = false
        memoScope = nil
        handoff = nil
    }

    static func personalScope(in workspace: WeeklyPlannerWorkspace) -> String? {
        let name = workspace.app.myRosterName ?? workspace.settings.aliases.first ?? ""
        guard !AppStore.isDemo, workspace.isSatOps, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name == workspace.weeklyPlannerMe?.displayName else { return nil }
        return name
    }

    func loadHandoff(week: String, workspace: WeeklyPlannerWorkspace) {
        problem = nil
        includeHandoff = false
        handoff = nil
        guard let scope = Self.personalScope(in: workspace), let monday = WeeklyWeek.mondayDayKey(of: week) else { return }
        do {
            var outstanding = 0, changes = 0, anomalies = 0
            for i in 0..<7 {
                let day = monday.adding(days: i, calendar: .dayMath)
                let counts = try DutyHandoffView.weeklyMemoCounts(day: day, personScope: scope)
                if counts.outstanding { outstanding += 1 }
                if counts.changes { changes += 1 }
                if counts.anomalies { anomalies += 1 }
            }
            guard outstanding + changes + anomalies > 0 else {
                problem = "本周没有可选的本人交班补记。"
                return
            }
            memoScope = scope
            handoff = "交班补记天数 · 待办 \(outstanding) 天、变更 \(changes) 天、异常 \(anomalies) 天"
        } catch { problem = "暂时无法读取交班补记，请解锁后重试。" }
    }

    func valid(in workspace: WeeklyPlannerWorkspace) -> Bool {
        if handoff != nil, Self.personalScope(in: workspace) != memoScope { return false }
        guard !hours.isEmpty else { return true }
        guard let client, let authorizedAt, (0.0..<600.0).contains(Date().timeIntervalSince(authorizedAt)) else { return false }
        do { try client.validate(); return true } catch { return false }
    }

    func loadClosedHours(in workspace: WeeklyPlannerWorkspace) async {
        guard !busy, let department = workspace.hoursDepartmentID, workspace.app.dutyAdminLoginID != nil else { return }
        let reading = version
        hours = []
        chosenHours = nil
        problem = nil
        busy = true
        defer { if version == reading { busy = false } }
        do {
            let connection = try DutyHoursConnection(department: department, workspace: workspace)
            guard await workspace.confirmHoursMembership(refresh: true), version == reading else {
                throw CancellationError()
            }
            try Task.checkCancellation()
            try await connection.verifyAccess()
            try connection.validate()
            guard version == reading else { return }
            let scope = connection.scope
            let result = try await Task.detached(priority: .userInitiated) { () throws -> [Hours] in
                let saved = try DutyHoursFiles.load(scope)
                // Never mix live estimates, an unverified copy, or a partial/returned sheet into a report.
                var projected = [Hours]()
                for task in saved.items where task.status?.closed == true && !task.awaitingTransfer &&
                    task.readyForDelivery && task.exportKind == .full {
                    for index in task.months.indices {
                        let period = task.months[index].key
                        let days = task.total(index).formatted(.number.precision(.fractionLength(0...2)))
                        let line = "\(period) 工时 · \(task.count) 人合计 \(days) 人天"
                        projected.append(Hours(id: UUID(), line: line, date: task.lastSync ?? task.created))
                    }
                }
                return projected.sorted { $0.date > $1.date }
            }.value
            try Task.checkCancellation()
            try connection.validate()
            guard version == reading else { return }
            client = connection
            authorizedAt = Date()
            hours = result
            if result.isEmpty { problem = "本机暂无已结束收集且核对完毕的月度工时。" }
        } catch {
            if version == reading && !Task.isCancelled {
                problem = "未能验证收表权限或读取本机记录，请先在工时填报中复核。"
            }
        }
    }
}
