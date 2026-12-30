import SwiftUI

/// Flagship **04 我的 (Profile)** tab in **Yong Obsidian** aesthetic:
/// - Clean top identity + balance card (avatar, account name, prominent balance, lime 充值 button)
/// - 4 restrained graphite system-settings groups
/// - Zero technical channel dumps, zero env key copy chips, zero promotional copy
/// - Admin console is strictly hidden unless the user already configured an admin secret
struct WuMindProfileTabView: View {
    @EnvironmentObject private var appStore: AppStore
    @ObservedObject private var account = AppAccountManager.shared
    @State private var showingAdmin = false
    @State private var showingIdentity = false
    @ObservedObject var store: WuMindStore
    let onOpenWallet: () -> Void
    let onOpenModelHub: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenSettings: () -> Void
    let onOpenConnectors: () -> Void

    private var accountTitle: String {
        let name = store.managedAccountStatus?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Yong 账户" : name
    }

    private var accountInitial: String {
        String(accountTitle.prefix(1)).uppercased()
    }

    private var hasAdminAccess: Bool {
        guard !account.isExternalRestricted, appStore.canEdit, store.hasGatewayURL else { return false }
        let secret = Keychain.wuMindGatewayAdminSecret(for: store.gatewayBaseURL)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !secret.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WuMindStudioTheme.Layout.space3) {
                Text("我的")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)

                accountHeroCard

                settingsGroup(title: "账户与钱包") {
                    settingsRow("账号与数据", icon: "person.crop.circle.badge.checkmark") { showingIdentity = true }
                    rowDivider
                    settingsRow("充值与账单", icon: "wallet.bifold", action: onOpenWallet)
                }

                settingsGroup(title: "模型与连接") {
                    settingsRow("模型中心", icon: "cpu", action: onOpenModelHub)
                    rowDivider
                    settingsRow("外部连接器", icon: "link", action: onOpenConnectors)
                }

                settingsGroup(title: "项目、记忆与定时任务") {
                    settingsRow("项目与记忆", icon: "folder", action: onOpenProjects)
                    rowDivider
                    settingsRow("定时任务", icon: "clock", action: onOpenSchedules)
                    rowDivider
                    settingsRow("技能与智能体", icon: "wand.and.stars", action: onOpenSkills)
                }

                settingsGroup(title: "外观、隐私与设置") {
                    settingsRow("Yong 设置", icon: "gearshape", action: onOpenSettings)
                    if hasAdminAccess {
                        rowDivider
                        settingsRow("管理员后台", icon: "lock.shield") { showingAdmin = true }
                            .accessibilityIdentifier("wumind.profile.admin")
                    }
                }
            }
            .padding(.horizontal, WuMindStudioTheme.Layout.pageHorizontal)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(WuMindStudioTheme.cinemaBG.ignoresSafeArea())
        .fontDesign(.default)
        .sheet(isPresented: $showingIdentity) {
            NavigationStack {
                YongIdentityView().toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { showingIdentity = false } }
                }
            }
        }
        .sheet(isPresented: $showingAdmin) {
            NavigationStack {
                if hasAdminAccess {
                    WuMindAdminBillingView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("关闭") { showingAdmin = false }
                            }
                        }
                } else {
                    Button("返回我的") { showingAdmin = false }
                }
            }
        }
        .onChange(of: account.isExternalRestricted) { if $0 { showingAdmin = false } }
        .onChange(of: appStore.canEdit) { if !$0 { showingAdmin = false } }
    }

    private var balanceLabel: String {
        store.managedBalanceYuan.map { String(format: "¥%.2f", $0) } ?? "未连接"
    }

    private var accountHeroCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            AppActionRow {
                Circle()
                    .fill(WuMindStudioTheme.cinemaElevated)
                    .frame(width: 48, height: 48)
                    .overlay(
                        Text(accountInitial)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(accountTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(store.channel == .managed ? "内置通道" : "自有密钥模式")
                        .font(.footnote)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
                Spacer()
            }

            AppActionRow {
                Text(balanceLabel)
                    .font(.largeTitle.weight(.semibold).monospacedDigit())
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                Button("充值", action: onOpenWallet)
                    .buttonStyle(YongPrimaryButtonStyle(compact: true))
            }
        }
        .yongObsidianCard(cornerRadius: WuMindStudioTheme.Layout.cardRadius, padding: 18)
    }

    private func settingsGroup<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .background(
                WuMindStudioTheme.cinemaSurface,
                in: RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.cardRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.cardRadius, style: .continuous)
                    .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
            )
        }
    }

    private var rowDivider: some View {
        Divider()
            .overlay(WuMindStudioTheme.cinemaHairline)
            .padding(.leading, 54)
    }

    private func settingsRow(
        _ title: String,
        icon: String,
        trailingText: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    .frame(width: 24)
                AppActionRow {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                    if let trailingText {
                        Text(trailingText)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
