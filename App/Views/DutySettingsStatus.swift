import SwiftUI

/// Read-only descriptions. Access stays with the existing session and server checks.
extension AppStore {
    var rosterHealth: DutySyncHealth {
        DutySyncHealth(syncing: isSyncing, changes: pendingScheduleReview != nil,
                       login: settings.syncState == .needsLogin,
                       failed: settings.syncState == .failed,
                       incomplete: syncLooksBroken || settings.syncState == .anomaly,
                       hasData: !schedule.isEmpty || !roster.isEmpty || !publishedDays.isEmpty,
                       hasToday: publishedDays.contains(.today) || schedule[.today] != nil,
                       confirmed: settings.lastSync != nil)
    }
}

struct DutySettingsStatus: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let state = store.rosterHealth
        let stack = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                    : AnyLayout(HStackLayout(spacing: 14))
        stack {
            Image(systemName: store.role.symbol)
                .font(.title3.weight(.medium))
                .foregroundStyle(DutyInk.link)
                .frame(width: 44, height: 44)
                .background(DutyInk.link.opacity(0.11), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(store.role.title).font(.headline)
                Label(state.title, systemImage: state == .current ? "checkmark.circle" : "calendar.badge.clock")
                    .foregroundStyle(state == .current ? DutyInk.verified : DutyInk.review)
                    .font(.subheadline.weight(.medium))
                if let date = store.settings.lastSync {
                    Text("上次成功 " + date.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote.monospacedDigit()).foregroundStyle(DS.Palette.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 6).accessibilityElement(children: .combine)
    }
}

struct DutyAccessSummary: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var department: SatOpsAccount

    private var hoursExplanation: String {
        guard store.role == .admin else { return "仅值班管理员可以进入收表管理。个人填报仍使用分享链接。" }
        guard store.dutyAdminLoginID != nil else { return "请在身份里重新验证管理员密码。恢复设置不会恢复管理员登录凭据。" }
        guard department.approvedWorkspace?.hoursDepartmentID != nil else { return "请在部门周工作台核对账号登录与审批状态。" }
        return "本机条件已满足。进入收表前还需由填报服务核验权限。"
    }

    private var dateRange: String {
        let days = store.publishedDays.union(store.schedule.keys)
        guard let first = days.min(), let last = days.max() else { return "尚无已知日期" }
        return "\(first.description) — \(last.description) · 已知 \(days.count) 天"
    }

    var body: some View {
        List {
            Section("账号与权限") {
                Label(store.role.title, systemImage: store.role.symbol).font(.headline)
                Text(store.role == .manager ? "可查看全员班表和统计，不能修改班表。" :
                        (store.canEdit ? "可以按现有权限管理班表与规则。" : "使用个人设置和排班，班表数据只读。"))
                NavigationLink("核对值班身份") { RoleView() }
            }
            Section("工时收集") {
                Text(hoursExplanation)
                NavigationLink("部门周工作台") { DepartmentPlannerView() }
            }
            Section("数据与同步") {
                Text(store.rosterHealth.title).font(.headline)
                Text(dateRange).monospacedDigit()
                Text(store.rosterHealth.action).foregroundStyle(DS.Palette.textSecondary)
                NavigationLink("查看同步诊断") { DiagnosticsView() }
            }
            Section("通知与提醒") {
                if store.role != .manager {
                    NavigationLink("未来七天提醒核对") { DutyReminderAuditView() }
                }
                Text("系统登记代表提醒已加入队列，无法据此确认是否已送达。")
                    .font(.subheadline).foregroundStyle(DS.Palette.textSecondary)
            }
        }
        .appList().navigationTitle("权限与数据状态").navigationBarTitleDisplayMode(.inline)
    }
}
