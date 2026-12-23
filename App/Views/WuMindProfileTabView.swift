import SwiftUI

/// Clean 4th-tab **我的 (Profile)** hub for Yong:
/// Consolidates Wallet/Balance, Official Direct Channels live readiness (Kling + Volcengine Ark),
/// Model Hub, Projects/Schedules/Skills, Settings, and Admin Billing Console.
struct WuMindProfileTabView: View {
    @ObservedObject var store: WuMindStore
    let onOpenWallet: () -> Void
    let onOpenModelHub: () -> Void
    let onOpenProjects: () -> Void
    let onOpenSchedules: () -> Void
    let onOpenSkills: () -> Void
    let onOpenSettings: () -> Void
    let onOpenConnectors: () -> Void

    @State private var copiedKeyName: String?

    private var caps: WuMindOfficialChannelStatus? {
        store.officialCapabilities
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Brand + Wallet Hero Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Yong 钱包")
                                .font(.headline.weight(.bold))
                            Text(WuMindStudioTheme.brandTagline)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(action: onOpenWallet) {
                            Text("充值 / 明细")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(DS.Palette.accent, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(store.managedBalanceYuan.map { String(format: "¥%.2f", $0) } ?? "未连接")
                            .font(.system(size: 32, weight: .bold).monospacedDigit())
                        if store.managedBalanceYuan != nil {
                            Text("按秒现结 · 永不过期")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(16)
                .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(DS.Palette.hairline, lineWidth: 1)
                )

                // Official Direct Channels live readiness card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("官方直连通道状态", systemImage: "bolt.shield.fill")
                            .font(.subheadline.weight(.bold))
                        Spacer()
                        Button {
                            Task { await store.refreshOfficialCapabilities() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                    }

                    channelRow(
                        title: "AIHubMix 全能聚合通道",
                        subtitle: "20+ 全球视频/图像/对话引擎 · 开箱即用",
                        connected: caps?.officialChannels.aihubmix ?? store.hasGatewayURL
                    )
                    channelRow(
                        title: "可灵官方开放平台直连",
                        subtitle: "解锁独立对口型 / 原生运动笔刷 / 6轴运镜 / 原生延长",
                        connected: caps?.officialChannels.klingDirect == true
                    )
                    channelRow(
                        title: "火山方舟 Ark（即梦 Seedance）直连",
                        subtitle: "解锁无损尾帧接续 / 国内低延迟直连 / 更低官方成本",
                        connected: caps?.officialChannels.volcengineArkDirect == true
                    )

                    if caps?.hasAnyOfficialDirect != true {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("管理员一步激活官方直连（无需改代码）")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(WuMindStudioTheme.flagshipAmber)
                            Text("在 Cloudflare Worker → wumind-billing-gateway → Variables & Secrets 添加以下密钥并保存，App 将自动切换为官方直连：")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                envKeyChip("KLING_ACCESS_KEY")
                                envKeyChip("KLING_SECRET_KEY")
                            }
                            envKeyChip("VOLCENGINE_ARK_API_KEY")
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WuMindStudioTheme.flagshipAmber.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(14)
                .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(DS.Palette.hairline, lineWidth: 1)
                )

                // Quick Management List
                VStack(spacing: 0) {
                    menuRow("模型中心", subtitle: "20 款视频 / 生图 / 对话模型分档与单价", icon: "cpu", action: onOpenModelHub)
                    Divider().padding(.leading, 48)
                    menuRow("项目与记忆", subtitle: "管理跨对话上下文与知识空间", icon: "folder.fill", action: onOpenProjects)
                    Divider().padding(.leading, 48)
                    menuRow("定时任务", subtitle: "自动化晨报与后台监控任务", icon: "clock.badge.checkmark", action: onOpenSchedules)
                    Divider().padding(.leading, 48)
                    menuRow("技能与智能体", subtitle: "自定义工作流与提示词模板", icon: "wand.and.stars", action: onOpenSkills)
                    Divider().padding(.leading, 48)
                    menuRow("外部连接器", subtitle: "GitHub / 搜索 / 工具集成", icon: "link.circle.fill", action: onOpenConnectors)
                    Divider().padding(.leading, 48)
                    menuRow("Yong 设置", subtitle: "通道切换、外观、导出与隐私", icon: "gearshape.fill", action: onOpenSettings)
                }
                .background(DS.Palette.cardSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(DS.Palette.hairline, lineWidth: 1)
                )
            }
            .padding(16)
        }
        .background(DS.Palette.background.ignoresSafeArea())
        .task {
            await store.refreshOfficialCapabilities()
        }
    }

    private func channelRow(title: String, subtitle: String, connected: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(connected ? WuMindStudioTheme.economyGreen : Color.secondary.opacity(0.35))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(connected ? "已就绪" : "待开通")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(connected ? WuMindStudioTheme.economyGreen : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((connected ? WuMindStudioTheme.economyGreen : Color.secondary).opacity(0.14), in: Capsule())
        }
    }

    private func envKeyChip(_ name: String) -> some View {
        Button {
            UIPasteboard.general.string = name
            copiedKeyName = name
            Haptics.tap()
        } label: {
            HStack(spacing: 4) {
                Text(name)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                Image(systemName: copiedKeyName == name ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func menuRow(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Palette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
