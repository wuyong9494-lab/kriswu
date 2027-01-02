import SwiftUI
import UserNotifications

/// Read-only first. Repair is scoped to the exact registration differences
/// shown to the user and never schedules alarms, calendars or pass alerts.
@MainActor
struct DutyReminderAuditView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var account = AppAccountManager.shared
    var selectedDay: DayKey? = nil
    @State private var confirming = false
    @State private var busy = false
    @State private var current: Snapshot?
    @State private var changesOnly = false
    @State private var revision = 0
    @State private var afterRepair = false

    private struct Snapshot {
        let identity: SyncInputIdentity
        let plan: [PlannedNotification]
        let audit: DutyShiftAudit
        let authorized: Bool
        let checked: Date

        var changes: Int { audit.writeIDs.count + audit.removeIDs.count }
    }

    var body: some View {
        List {
            if account.isExternalRestricted || store.dutyAuditIdentity == nil {
                Label(AppStore.isDemo ? "演示模式不读取或修改系统通知。" : "请解锁设备并切回个人值班账号。", systemImage: "lock")
            } else if let current, current.identity == store.dutyAuditIdentity {
                summary(current)
                entries(current.audit)
            } else {
                ProgressView("正在读取系统登记")
            }
        }
        .appList()
        .navigationTitle("七天提醒核对")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { revision += 1 } label: { Label("重新核对", systemImage: "arrow.clockwise") }
                    .disabled(busy)
            }
        }
        .task(id: revision) { await refresh() }
        .onChange(of: phase) { if $0 == .active && !busy { revision += 1 } }
        .onChange(of: store.dutyAuditIdentity) { _ in
            current = nil
            confirming = false
            revision += 1
        }
        .alert("按清单修复值班提醒？", isPresented: $confirming, presenting: current) { snapshot in
            Button("取消", role: .cancel) {}
            Button("确认修复") {
                busy = true
                Task {
                    await store.repairDutyReminders(snapshot.audit, identity: snapshot.identity, plan: snapshot.plan)
                    busy = false
                    afterRepair = true
                    revision += 1
                }
            }
        } message: { snapshot in
            Text("补登或更新 \(snapshot.audit.writeIDs.count) 条，移除 \(snapshot.audit.removeIDs.count) 条。仅限清单中的值班提醒，班表或系统登记有变化时会停止并重新核对。")
        }
    }

    private func refresh() async {
        guard let identity = store.dutyAuditIdentity, !busy else { return }
        let status = await NotificationService.authorizationStatus()
        guard !Task.isCancelled, identity == store.dutyAuditIdentity else { return }
        let plan = store.currentDutyPlan()
        let audit = await NotificationService.dutyAudit(plan: plan)
        guard identity == store.dutyAuditIdentity, !Task.isCancelled else { return }
        current = Snapshot(identity: identity, plan: plan, audit: audit,
                           authorized: status != .denied && status != .notDetermined, checked: Date())
    }

    private func summary(_ snapshot: Snapshot) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("未来 7 天 · 按提醒发出日期核对").font(.subheadline).foregroundStyle(.secondary)
                let registered = snapshot.audit.rows.count - snapshot.changes
                Text("\(registered) 条匹配   \(snapshot.changes) 条待核")
                    .font(.title2.bold().monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                Text("系统回读 " + snapshot.checked.formatted(date: .abbreviated, time: .standard))
                    .font(.footnote).foregroundStyle(.secondary)
                if store.pendingScheduleReview != nil || store.settings.syncState?.isFailure == true {
                    Label("按本机保留的班表核对，请留意同步状态。", systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(DS.Palette.warning)
                }
            }
            if !snapshot.authorized {
                Label("通知尚未获准，请在系统设置中开启。", systemImage: "bell.slash").foregroundStyle(DS.Palette.warning)
            } else if snapshot.changes > 0 {
                if afterRepair {
                    Text("仍有差异。请检查班表、通知权限和待发队列。").font(.footnote).foregroundStyle(.secondary)
                }
                Button { confirming = true } label: {
                    Label(busy ? "正在回读" : "按下方清单修复", systemImage: "bell.badge")
                        .frame(minHeight: 44)
                }.disabled(busy).accessibilityIdentifier("duty.audit.repair")
                Toggle("只看差异", isOn: $changesOnly)
            }
        } footer: {
            Text("仅核对早间、前晚、接班前和周预告，以及队列中过期的排班提醒。系统已登记不代表已响铃或送达。")
        }
    }

    @ViewBuilder private func entries(_ audit: DutyShiftAudit) -> some View {
        let filtered = audit.rows.filter { !changesOnly || audit.writeIDs.isEmpty && audit.removeIDs.isEmpty || $0.status != .registered }
        let groups = Dictionary(grouping: filtered, by: \.day)
        let dates = groups.keys.sorted()
        if dates.isEmpty { Text("暂无待发的值班提醒。").foregroundStyle(.secondary) }
        ForEach(dates, id: \.self) { day in
            Section {
                ForEach(groups[day] ?? []) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        let correct = item.status == .registered
                        Label("\(item.kind) · \(item.status.rawValue)", systemImage: correct ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.headline).foregroundStyle(correct ? DS.Palette.success : DS.Palette.warning)
                        if let expected = item.expected {
                            Text("计划 " + expected.formatted(date: .abbreviated, time: .shortened))
                        }
                        if !correct, let actual = item.actual {
                            Text("原登记 " + actual.formatted(date: .abbreviated, time: .shortened))
                        }
                        if audit.removeIDs.contains(item.id) { Text("将移除").foregroundStyle(.secondary) }
                    }.font(.subheadline.monospacedDigit())
                }
            } header: {
                Text((day == selectedDay ? "所选班次 · " : "") + day.dateText)
            }
        }
    }
}
