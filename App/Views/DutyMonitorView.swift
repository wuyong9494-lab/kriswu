import SwiftUI

/// No connection on entry. Only the administrator's deliberate action with a
/// separate, approved platform credential starts a foreground session.
struct DutyMonitorView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var link = DutyMonitorSession.shared
    @State private var endpoint = ""
    @State private var credential = ""
    @State private var confirmed = false
    @State private var voice = false
    @State private var shiftFeed = false
    @FocusState private var editing: Field?
    private enum Field { case url, token }

    init(homeFeed: Bool = false) {
        _shiftFeed = State(initialValue: homeFeed)
    }

    private var authorized: Bool { DutyMonitorSession.grant(store) != nil }

    var body: some View {
        Form {
            Section {
                DutySecondaryBanner(title: "部门监控平台",
                                    subtitle: "仅在值班工作区前台接收。锁屏、退出或切换工作区后断开，不能替代原平台告警。",
                                    icon: "waveform.path.ecg", badge: link.running ? "本次连接" : "未连接")
                Text(link.message).font(.callout).foregroundStyle(link.failed ? DS.Palette.warning : Color.secondary)
                    .accessibilityIdentifier("duty.monitor.state")
                if let date = link.lastUpdate, authorized {
                    LabeledContent("平台更新时间", value: date.formatted(date: .abbreviated, time: .standard))
                }
            }
            if !authorized {
                Section {
                    Label("需要值班管理员登录、部门账号已获批准，以及单位提供的只读接口授权。", systemImage: "lock")
                        .accessibilityIdentifier("duty.monitor.locked")
                }
            } else if link.running {
                Section {
                    Toggle("播报级别和数量", isOn: Binding(get: { link.spoken }, set: { link.setSpeech($0) }))
                    Button("断开并清除本次记录", role: .destructive) { link.stop() }
                }
                if !link.recent.isEmpty {
                    Section("本次已提醒 · 最近 32 条以内") {
                        ForEach(Array(link.recent.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 5) {
                                let closed = item.state == .recovered
                                Text(closed ? "已恢复" : (item.level == .critical ? "紧急" : "异常"))
                                    .font(.headline).foregroundStyle(closed ? DS.Palette.success : DS.Palette.warning)
                                Text(item.code).font(.body.monospaced())
                                Text(item.occurredAt.formatted(date: .numeric, time: .standard)).font(.caption)
                            }
                        }
                    }
                }
            } else {
                Section {
                    Picker("接口类型", selection: $shiftFeed) {
                        Text("遥测事件 · v1").tag(false)
                        Text("首页本班快照 · v2").tag(true)
                    }
                    .onChange(of: shiftFeed) { _ in clear() }
                    TextField("单位批准的 HTTPS 只读地址", text: $endpoint, axis: .vertical)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .lineLimit(1...4).focused($editing, equals: .url)
                    SecureField("监控平台短期访问凭证", text: $credential)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($editing, equals: .token).privacySensitive()
                    Toggle("播报级别和数量", isOn: $voice)
                    Toggle("已获单位授权，并核对接口地址", isOn: $confirmed)
                } header: { Text("本次授权") } footer: {
                    Text("使用监控专用的短期 Bearer 凭证，不要填网站密码。每分钟只读一次，最长一小时。凭证不落盘。")
                }
                Section {
                    Button("连接监控平台") {
                        editing = nil
                        link.connect(store: store, endpoint: endpoint, bearer: credential, confirmed: confirmed, voice: voice, shiftFeed: shiftFeed)
                        credential = ""
                        confirmed = false
                    }
                    .disabled(!confirmed || endpoint.isEmpty || credential.isEmpty)
                    .accessibilityIdentifier("duty.monitor.connect")
                }
                .onChange(of: endpoint) { _ in credential = ""; confirmed = false }
            }
            Section {
                DisclosureGroup("接口要求") {
                    Text("HTTPS GET，返回版本 1 的 JSON 事件窗口。需提供生成时间、事件编号、版本、级别、状态、发生时间及代号。")
                    Text("未接入时五类异常使用本机模拟数据，不播报。连接单位批准的版本 2 本班快照后，只显示获授权的监控数据。设备可独立告警，缺少设备来源时显示未接入。版本 1 仅接收遥测事件。")
                    Text("只有平台明确返回恢复状态才播报恢复。重复、过期或无效的事件不播报，连续异常会合并提醒。")
                }
            }
        }
        .appList()
        .navigationTitle("遥测异常提醒")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { editing = nil }
            }
        }
        .onChange(of: phase) { if $0 != .active { clear() } }
        .overlay { if phase != .active { DS.Palette.background.ignoresSafeArea() } }
        .onChange(of: store.dutyAdminLoginID) { _ in clear() }
        .onChange(of: account.workspace.map { ObjectIdentifier($0) }) { _ in clear() }
        .onDisappear { clear() }
    }

    private func clear() {
        credential = ""
        endpoint = ""
        confirmed = false
        voice = false
    }
}

struct DutyMonitorStatus: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var department: SatOpsAccount
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var link = DutyMonitorSession.shared
    @State private var open = false
    let visible: Bool

    var body: some View {
        Group {
            if visible && phase == .active && link.active(for: store) {
                Button { open = true } label: {
                    HStack {
                        Image(systemName: link.failed ? "exclamationmark.triangle" : "waveform.path.ecg")
                        Text(link.failed ? "监控读取失败" : (link.lastUpdate == nil ? "正在连接监控" : (link.operations == nil ? "遥测提醒已连接" : "本班监控已连接")))
                        Spacer()
                        Text("查看").font(.caption.bold())
                    }
                    .frame(minHeight: 44).padding(.horizontal)
                    .foregroundStyle(link.failed ? DS.Palette.warning : DS.Palette.accent)
                    .background(DS.Palette.cardSurface)
                }
                .sheet(isPresented: $open) {
                    NavigationStack {
                        DutyMonitorView().toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("关闭") { open = false } }
                        }
                    }
                }
            }
        }
        .onChange(of: visible) { if !$0 { disconnect() } }
        .onChange(of: phase) { if $0 != .active { disconnect() } }
        .onChange(of: store.dutyAdminLoginID) { _ in link.checkIdentity(store) }
        .onChange(of: department.workspace.map { ObjectIdentifier($0) }) { _ in link.checkIdentity(store) }
        .onDisappear { disconnect() }
    }

    private func disconnect() {
        open = false
        if link.running { link.stop() }
    }
}
