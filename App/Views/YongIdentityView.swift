import SwiftUI

/// Never lists another wallet or department. Only the current signed-in identity
/// can request a check, and a stored "last checked" date grants no access.
struct YongIdentityView: View {
    @EnvironmentObject private var app: AppStore
    @ObservedObject private var wallet = WuMindStore.shared
    @ObservedObject private var identity = AppAccountManager.shared
    @Environment(\.scenePhase) private var phase
    @State private var requested = ""
    @State private var checking = false
    @State private var reconnectTarget: String?
    @State private var status: String?
    @State private var showBackup = false
    @State private var check: Task<Void, Never>?
    @State private var attempt = UUID()

    private var id: String { wallet.managedAccountID }
    private var internalUser: Bool { !AppStore.isDemo && !identity.isExternalRestricted }
    private var canInspectHours: Bool { internalUser && app.role == .admin && app.dutyAdminLoginID != nil }
    private var configured: Bool { wallet.hasGatewayURL && wallet.gatewayBaseURL == WuMindGatewayConfiguration.bundledAddress() }
    private var missingID: Bool { id.isEmpty || id.hasPrefix("WM-LOC-") }
    private var canRestore: Bool {
        internalUser && missingID && configured && !wallet.needsProtectedStoreReload
            && wallet.reconnectableRosterID != nil
    }

    private var verifiedAt: Date? {
        guard canInspectHours, let workspace = app.department.approvedWorkspace,
              let department = workspace.hoursDepartmentID,
              let connection = try? DutyHoursConnection(department: department, workspace: workspace) else { return nil }
        return connection.verifiedAt
    }

    var body: some View {
        List {
            Section {
                LabeledContent("账号 ID", value: id.isEmpty ? "尚未连接" : id)
                    .privacySensitive().accessibilityIdentifier("identity.current")
                LabeledContent("当前通道", value: wallet.channel == .managed ? "内置" : "自有")
                LabeledContent("内置服务", value: configured ? "已配置" : "请联系管理员")
                if internalUser {
                    LabeledContent("值班身份", value: canInspectHours ? "管理员已登录" : "普通访问")
                    if canInspectHours {
                        LabeledContent("部门账号", value: app.department.approvedWorkspace == nil ? "待登录或审批" : "已获批")
                        if let date = verifiedAt {
                            LabeledContent("收表最近核验", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                }
                if let status {
                    Text(status).font(.callout).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("identity.result")
                }
                if wallet.needsProtectedStoreReload {
                    Text("请解锁设备后再打开本页，原账号尚未读入。").font(.callout)
                } else if canRestore {
                    Button(checking ? "正在核验…" : "验证本人并恢复本机账号") {
                        guard let target = wallet.reconnectableRosterID else {
                            status = "暂时无法读取本机凭据，请解锁设备后重试。"
                            return
                        }
                        verify(restoring: target)
                    }
                    .disabled(checking)
                    .accessibilityIdentifier("identity.restoreDevice")
                } else if !missingID {
                    Button { verify() } label: {
                        HStack {
                            if checking { ProgressView() }
                            Text(checking ? "正在核验…" : "核验当前账号")
                        }
                    }
                    .disabled(checking || !configured || !WuMindIdentityPolicy.isWallet(id) || AppStore.isDemo)
                    .accessibilityIdentifier("identity.check")
                }
            } header: { Text("当前设备") } footer: {
                Text("只核验已有登录状态，不会创建新账号或发起模型调用。")
            }
            if internalUser && !wallet.needsProtectedStoreReload && (missingID || wallet.managedSessionToken == nil) {
                Section {
                    if canRestore {
                        DisclosureGroup("手动输入账号编号") { manualRecovery }
                    } else {
                        manualRecovery
                    }
                } header: { Text("重新连接本机账号") } footer: {
                    Text("仅可恢复本机钥匙串中留有凭据的账号。更换设备后，请从仍登录的设备配对。")
                }
            }
            Section {
                if internalUser {
                    if let date = app.settings.lastSync {
                        LabeledContent("排班最近同步", value: date.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        LabeledContent("排班最近同步", value: "暂无记录")
                    }
                }
                Button { showBackup = true } label: { Label("加密备份与设备配对", systemImage: "lock.icloud") }
                    .disabled(checking)
                if internalUser && app.canEdit {
                    NavigationLink("值班备份与恢复") { BackupView() }
                }
            } header: { Text("数据与设备") } footer: {
                if canInspectHours { Text("工时原表仅保存在收表设备。请在任务菜单单独保存加密归档。") }
            }
        }
        .appList()
        .navigationTitle("账号与数据")
        .navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .sheet(isPresented: $showBackup) { WuMindSyncSheet(store: wallet) }
        .onDisappear { reset() }
        .onChange(of: phase) { if $0 == .background { reset() } }
        .onChange(of: wallet.managedSessionID) { _ in
            if reconnectTarget == id {
                reconnectTarget = nil
                requested = ""
            } else {
                reset()
            }
        }
        .onChange(of: app.dutyAdminLoginID) { _ in reset() }
        .onChange(of: identity.isExternalRestricted) { _ in reset() }
    }

    private func reset() {
        attempt = UUID()
        check?.cancel()
        checking = false
        status = nil
        requested = ""
        reconnectTarget = nil
    }

    @ViewBuilder private var manualRecovery: some View {
        TextField("WM- 后的六位数字", text: $requested)
            .keyboardType(.numberPad)
            .onChange(of: requested) { value in
                requested = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
            }
        Button("验证本人并重新连接") { verify(restoring: "WM-" + requested) }
            .disabled(checking || !configured || requested.count != 6 || (!missingID && id != "WM-" + requested))
    }

    private func verify(restoring number: String? = nil) {
        guard !checking, !wallet.needsProtectedStoreReload else { return }
        checking = true
        status = nil
        let start = UUID()
        attempt = start
        reconnectTarget = number
        check = Task { @MainActor in
            defer { if attempt == start { checking = false } }
            do {
                if let number {
                    try await wallet.reconnectExistingWallet(number)
                } else {
                    try await wallet.verifyExistingWallet()
                }
                guard attempt == start, !Task.isCancelled else { return }
                status = "内置账号已核验。"
                #if !HOURS_CLOUDBASE_TRIAL
                guard canInspectHours else { return }
                guard let workspace = app.department.approvedWorkspace,
                      let department = workspace.hoursDepartmentID else {
                    status = "内置账号已核验。请在部门周工作台登录已获批的部门账号。"
                    return
                }
                guard await workspace.confirmHoursMembership(refresh: true) else {
                    if attempt == start && !Task.isCancelled {
                        status = "内置账号已核验。部门审批未能重新确认，请刷新周工作台后重试。"
                    }
                    return
                }
                guard attempt == start, !Task.isCancelled, workspace === app.department.approvedWorkspace,
                      workspace.hoursDepartmentID == department else { throw DutyHoursCollection.Failure.permission }
                let connection = try DutyHoursConnection(department: department, workspace: workspace)
                try await connection.verifyAccess()
                try connection.validate()
                guard attempt == start, !Task.isCancelled else { return }
                status = "账号、部门审批与收表权限均已通过核验。"
                #endif
            } catch {
                guard attempt == start, !Task.isCancelled else { return }
                reconnectTarget = nil
                if let reason = error as? DutyHoursCollection.Failure { status = reason.rawValue }
                else if error is URLError { status = "暂时无法联网，请检查网络后重试。已保留本机数据。" }
                else { status = "核验未完成。请解锁设备、确认账号和连接后重试。未更改原账号授权。" }
            }
        }
    }
}
