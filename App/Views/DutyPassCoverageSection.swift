import SwiftUI
import UserNotifications

@MainActor
struct DutyPassCoverageSection: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var account = AppAccountManager.shared
    @State private var revision = 0
    @State private var result: DutyPassCoverage?
    @State private var checked = ""

    private var key: String {
        guard phase == .active, !account.isExternalRestricted, !AppStore.isDemo,
              let owner = DutyPlannerDrafts.scope(store),
              let batch = DutyExecutionSource.active(store, now: Date()) else { return "" }
        return "\(owner)/\(batch.stamp)/\(store.settings.passUpcomingLeadMinutes)/\(store.settings.passUpcomingReminder)/\(revision)"
    }

    var body: some View {
        let request = key
        Section {
            if !request.isEmpty, checked == request, let result {
                if result.unexpected > 0 {
                    Label("系统仍有 \(result.unexpected) 条与当前计划不符的提醒，请重新核对。", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DS.Palette.warning)
                }
                LabeledContent("系统待发列表", value: "已登记 \(result.rows.filter { $0.status == .registered }.count) 条")
                Text(result.checkedAt, style: .time).font(.caption).foregroundStyle(.secondary)
                Button("重新登记并核对") { revision += 1 }
                if result.rows.isEmpty { Text("没有可安排提醒的后续圈次。") }
                ForEach(result.rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.pass.satellite + " · " + row.pass.station).font(.headline)
                        Text((row.pass.orbit.isEmpty ? "" : "圈 " + row.pass.orbit + " · ") +
                             row.pass.start.formatted(date: .abbreviated, time: .standard))
                            .font(.subheadline.monospacedDigit())
                        Text(detail(row)).font(.footnote).foregroundStyle(row.status == .registered ? DS.Palette.success : DS.Palette.textSecondary)
                    }
                }
            } else if !request.isEmpty { ProgressView("核对系统待发列表") }
        } header: { Text("本机提醒核对") }
          footer: { Text("仅列身份、日期、站点和起止时间已核实的未结束圈次。下次打开 App 或重新登记时，按余量补排。系统已登记不保证送达。") }
        .task(id: request) {
            guard !request.isEmpty else { result = nil; return }
            if revision > 0 { await store.scheduleUpcomingPassReminders() }
            while !Task.isCancelled, request == key {
                await inspect(request)
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
            }
        }
    }

    private func detail(_ row: DutyPassCoverage.Row) -> String {
        switch row.status {
        case .registered: return "已登记 · " + row.fire.formatted(date: .abbreviated, time: .shortened)
        case .denied: return "未获得系统通知权限"
        case .disabled: return "过境提醒已关闭"
        case .late: return "已到或接近提醒时刻，未核实送达"
        case .queued: return "超出前 8 条，等待补排"
        case .unverified: return "系统未确认登记，请重新核对"
        case .outside: return "超出未来 24 小时"
        }
    }

    private func inspect(_ request: String) async {
        let auth = await NotificationService.authorizationStatus()
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        guard !Task.isCancelled, request == key, let batch = DutyExecutionSource.active(store, now: Date()) else { return }
        let receipts: [DutyPassCoverage.Request] = pending.compactMap { item in
            guard item.identifier.hasPrefix("pass-upcoming-") else { return nil }
            return .init(id: item.identifier, fire: (item.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                         title: item.content.title, body: item.content.body)
        }
        let now = Date(), calendar = Calendar.app
        let enabled = store.settings.passUpcomingReminder, lead = store.settings.passUpcomingLeadMinutes
        let authorized = auth == .authorized || auth == .provisional || auth == .ephemeral
        let snapshot = await Task.detached(priority: .utility) {
            let safe = DutyExecution.reminderRows(batch.parsed(at: now, calendar: calendar), now: now, calendar: calendar)
            let passes = PassPlanSchedule.extractUpcomingPasses(from: safe, referenceDate: now, calendar: calendar)
            return DutyPassCoverage(passes, lead: lead, enabled: enabled, authorized: authorized,
                                    pending: receipts, now: now, calendar: calendar)
        }.value
        guard !Task.isCancelled, request == key else { return }
        result = snapshot
        checked = request
    }
}
