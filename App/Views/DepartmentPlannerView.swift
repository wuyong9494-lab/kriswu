import SwiftUI

/// One private cookie session per sign-in. A failed request never switches to
/// WorkBuddy or puts department data in the old on-disk snapshot.
@MainActor
final class SatOpsAccount: ObservableObject {
    unowned let app: AppStore
    @Published private(set) var workspace: WeeklyPlannerWorkspace?
    @Published private(set) var changingPassword = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    private var connection: SatOpsPlannerClient?
    private var attempt = UUID()

    init(app: AppStore) { self.app = app }

    /// Cross-screen lookups must never fall back to a stored planner or a name match.
    var approvedWorkspace: WeeklyPlannerWorkspace? {
        guard !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted,
              let workspace, workspace.isSatOps, workspace.weeklyPlannerSignedIn, !workspace.weeklyPlannerNeedsRelogin,
              let me = workspace.weeklyPlannerMe, me.usesServerRolesOnly, me.approved, me.active, !me.deleted
        else { return nil }
        return workspace
    }

    func login(username: String, password: String, trustedNetwork: Bool) async {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trustedNetwork, !name.isEmpty, !password.isEmpty, !busy, workspace == nil,
              !changingPassword, !AppStore.isDemo, !AppAccountManager.shared.isExternalRestricted else { return }
        let client = SatOpsPlannerClient()
        let id = UUID()
        attempt = id
        connection = client
        busy = true
        error = nil
        defer { if attempt == id { busy = false } }
        do {
            let mustChange = try await client.signIn(username: name, password: password)
            guard attempt == id else { return }
            if mustChange { changingPassword = true; return }
            try await load(client, id: id)
        } catch {
            guard attempt == id else { return }
            if error as? SatOpsPayloadError == .passwordChangeRequired {
                changingPassword = true
            } else {
                disconnect()
                self.error = error.localizedDescription
            }
        }
    }

    func changePassword(old: String, new: String) async {
        guard let client = connection, !busy, !old.isEmpty, new.count >= 8, !AppStore.isDemo,
              !AppAccountManager.shared.isExternalRestricted else { return }
        let id = attempt
        busy = true
        error = nil
        defer { if attempt == id { busy = false } }
        do {
            try await client.changePassword(old: old, new: new)
            guard attempt == id else { return }
            changingPassword = false
            if workspace == nil {
                do { try await load(client, id: id) }
                catch {
                    guard attempt == id else { return }
                    disconnect()
                    self.error = "密码已修改，请使用新密码重新登录。"
                }
            } else {
                ToastCenter.shared.show("密码已修改", style: .success)
            }
        } catch {
            guard attempt == id else { return }
            if let reason = error as? WorkBuddyPlannerError, case .sessionExpired = reason { disconnect() }
            self.error = error.localizedDescription
        }
    }

    private func load(_ client: SatOpsPlannerClient, id: UUID) async throws {
        let snapshot = try await client.fetchSnapshot()
        guard attempt == id, !AppAccountManager.shared.isExternalRestricted else { return }
        guard let profile = snapshot.currentProfile, profile.active, !profile.deleted else {
            throw WorkBuddyPlannerError.serverError(403, "账号不可用，请联系部门管理员。")
        }
        workspace = WeeklyPlannerWorkspace(app: app, satOps: client, snapshot: snapshot)
    }

    func requirePasswordChange(_ sender: WeeklyPlannerWorkspace) {
        guard workspace === sender else { return }
        workspace = nil
        sender.invalidateDepartment()
        changingPassword = true
    }

    func disconnect(_ sender: WeeklyPlannerWorkspace? = nil, expired: Bool = false) {
        if let sender, workspace !== sender { return }
        attempt = UUID()
        let previous = workspace
        if previous != nil { DutyHoursReminder.clearAfterSignOut() }
        workspace = nil
        previous?.invalidateDepartment()
        changingPassword = false
        busy = false
        error = expired ? "登录已过期，请重新登录部门周工作台。" : nil
        if let connection {
            self.connection = nil
            Task { await connection.signOut() }
        }
    }
}

struct DepartmentPlannerView: View {
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var account: SatOpsAccount
    @EnvironmentObject private var app: AppStore
    @ObservedObject private var identity = AppAccountManager.shared

    var body: some View {
        Group {
            if identity.isExternalRestricted {
                ScrollView {
                    AppEmptyStateCard(icon: "person.crop.circle.badge.exclamationmark",
                                      title: "部门周工作台仅对内部人员开放。",
                                      message: "请使用已获批准的内部账号。")
                        .padding(DS.Space.m)
                        .frame(maxWidth: DS.readableWidth)
                        .frame(maxWidth: .infinity)
                }
                .appBackground()
                .accessibilityIdentifier("department.restricted")
            } else if AppStore.launchDemo && ProcessInfo.processInfo.arguments.contains("-departmentLoginReview") {
                SatOpsLoginForm()
            } else if AppStore.isDemo {
                DepartmentPlannerDemo(app: app)
            } else if let workspace = account.workspace {
                WeeklyPlannerView()
                    .environmentObject(workspace)
                    .id(ObjectIdentifier(workspace))
            } else {
                SatOpsLoginForm()
            }
        }
        .hidesFloatingTabBar()
        .privacySensitive()
        // Keep the current draft and navigation stack alive while hiding
        // internal work items from the app switcher.
        .overlay {
            if phase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                    .overlay { Label("部门周工作台", systemImage: "lock.fill").foregroundStyle(.secondary) }
            }
        }
    }
}

/// The simulator uses the native tabs with a local sample only. It cannot
/// sign in, post to SatOps, or change the saved WorkBuddy account.
struct DepartmentPlannerDemo: View {
    let initialTab: WeeklyPlannerView.PlannerTab
    @StateObject private var workspace: WeeklyPlannerWorkspace
    init(app: AppStore, initialTab: WeeklyPlannerView.PlannerTab = .dashboard) {
        self.initialTab = initialTab
        _workspace = StateObject(wrappedValue: WeeklyPlannerWorkspace(
            app: app, satOps: SatOpsPlannerClient(), snapshot: WeeklyPlannerFormatter.demoSnapshot()
        ))
    }
    var body: some View {
        WeeklyPlannerView(initialTab: initialTab).environmentObject(workspace)
    }
}

struct SatOpsLoginForm: View {
    @EnvironmentObject private var account: SatOpsAccount
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var newPassword = ""
    @State private var confirmation = ""
    @State private var trustedNetwork = false
    @FocusState private var focus: Field?
    private enum Field { case username, current, new, confirmation }
    private var changing: Bool { account.changingPassword || account.workspace != nil }
    private var canSubmit: Bool {
        guard !account.busy, !AppStore.isDemo, trustedNetwork, !password.isEmpty else { return false }
        if changing { return newPassword.count >= 8 && newPassword == confirmation }
        return !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            Section {
                if !changing {
                    TextField("部门账号", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focus = .current }
                        .accessibilityIdentifier("department.username")
                }
                SecureField(changing ? "原密码" : "密码", text: $password)
                    .accessibilityIdentifier("department.password")
                    .textContentType(.password)
                    .focused($focus, equals: .current)
                    .submitLabel(changing ? .next : .go)
                    .onSubmit { if changing { focus = .new } else { submit() } }
                if changing {
                    SecureField("新密码（至少 8 位）", text: $newPassword)
                        .textContentType(.newPassword)
                        .focused($focus, equals: .new)
                        .submitLabel(.next)
                        .onSubmit { focus = .confirmation }
                    SecureField("确认新密码", text: $confirmation)
                        .textContentType(.newPassword)
                        .focused($focus, equals: .confirmation)
                        .onSubmit { submit() }
                    if !newPassword.isEmpty && newPassword.count < 8 {
                        Label("新密码还差 \(8 - newPassword.count) 位", systemImage: "lock")
                            .font(.footnote).foregroundStyle(DS.Palette.warning)
                    } else if !confirmation.isEmpty && confirmation != newPassword {
                        Label("两次输入的密码不一致", systemImage: "exclamationmark.circle")
                            .font(.footnote).foregroundStyle(DS.Palette.danger)
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 8) {
                    Label(account.changingPassword ? "首次登录需修改密码" : changing ? "更新部门密码" : "登录部门账号",
                          systemImage: changing ? "key" : "person.crop.circle")
                        .font(.title3.bold()).foregroundStyle(DS.Palette.textPrimary)
                    Text("satops.jl1.cn").font(.subheadline.monospaced()).textCase(nil)
                }.padding(.vertical, 6)
            }
            .disabled(account.busy)
            Section {
                Toggle("我已连接可信的部门网络", isOn: $trustedNetwork)
                    .disabled(account.busy)
            } footer: {
                Label("部门服务使用 HTTP，密码和周报内容传输时未加密。请勿在公共网络使用。密码不会保存到本机。",
                      systemImage: "exclamationmark.shield")
                    .foregroundStyle(DS.Palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = account.error {
                Section { AppErrorBannerCard(message: error).accessibilityIdentifier("department.error") }
            }
            Section {
                Button(action: submit) {
                    HStack {
                        if account.busy { ProgressView() }
                        Text(account.busy ? (changing ? "正在修改密码…" : "正在登录…") : (changing ? "修改密码" : "登录"))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)
                .accessibilityIdentifier("department.submit")
                if account.changingPassword {
                    Button("返回登录") { account.disconnect() }.disabled(account.busy)
                }
            }
        }
        .appList()
        .navigationTitle(changing ? "修改密码" : "部门周工作台")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if focus != nil {
                    Spacer()
                    Button("收起键盘") { focus = nil }
                        .accessibilityIdentifier("department.keyboard.dismiss")
                }
            }
        }
        .onDisappear { clearPasswords() }
    }

    private func clearPasswords() {
        password = ""
        newPassword = ""
        confirmation = ""
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        let edit = changing
        let standalone = account.workspace != nil
        let old = password
        let next = newPassword
        clearPasswords()
        Task {
            if edit {
                await account.changePassword(old: old, new: next)
                if standalone && account.error == nil { dismiss() }
            } else {
                await account.login(username: username, password: old, trustedNetwork: trustedNetwork)
            }
        }
    }
}

struct DepartmentWeekSummary: View {
    @ObservedObject var workspace: WeeklyPlannerWorkspace
    var body: some View {
        let week = WeeklyWeek.weekKey(of: Date())
        let mine = workspace.myPendingWeeklyWorks(weekKey: week).count
        Text("本周待推进 \(mine) 项")
            .font(DS.Font.caption)
            .foregroundStyle(.secondary)
    }
}
