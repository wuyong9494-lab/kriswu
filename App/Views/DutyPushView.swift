#if DEBUG || DUTY_CLOUD_TESTING
import SwiftUI

@MainActor
struct DutyPushView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var department: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var push = DutyPushSession.shared
    @State private var endpoint = ""
    @State private var token = ""
    @State private var consent = false

    var body: some View {
        Form {
            Section {
                Label(push.status, systemImage: "bell.badge").accessibilityIdentifier("duty.push.state")
                if let end = push.expiry {
                    LabeledContent("订阅截止", value: end.formatted(date: .abbreviated, time: .standard))
                    Button("撤销测试订阅", role: .destructive) { push.stop() }.disabled(push.busy)
                }
            } footer: {
                Text("仅接收独立测试源的脱敏提醒，不连接单位内网。锁屏送达受系统通知权限、专注模式和网络影响。")
            }
            if DutyMonitorSession.grant(store) == nil {
                Label("需要内部值班管理员及已批准的部门账号", systemImage: "lock")
                    .accessibilityIdentifier("duty.push.locked")
            } else if push.expiry == nil {
                Section {
                    TextField("专用 HTTPS 订阅地址", text: $endpoint).keyboardType(.URL)
                        .onChange(of: endpoint) { _ in token = ""; consent = false }
                    SecureField("测试推送专用短期凭证", text: $token)
                    Toggle("已获准将设备推送令牌交给该测试服务", isOn: $consent)
                    Button("订阅测试告警") {
                        let address = endpoint, key = token
                        token = ""; consent = false
                        Task { await push.start(store, endpoint: address, bearer: key) }
                    }
                    .disabled(!consent || token.isEmpty || endpoint.isEmpty)
                    .accessibilityIdentifier("duty.push.enroll")
                } header: { Text("仅限已批准的测试服务") }
                  footer: { Text("路径为 /v1/subscriptions，订阅最长 1 小时。请勿使用内网监控凭证。") }
                .textInputAutocapitalization(.never).autocorrectionDisabled().disabled(push.busy)
            }
        }.appList().navigationTitle("后台异常推送").navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .task(id: phase) {
            guard phase == .active else { token = ""; consent = false; return }
            while !Task.isCancelled {
                push.verify(store)
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
            }
        }
        .onChange(of: store.dutyAdminLoginID) { _ in token = ""; consent = false }
        .onChange(of: department.workspace.map { ObjectIdentifier($0) }) { _ in token = ""; consent = false }
        .onDisappear { token = ""; consent = false }
    }
}
#endif
