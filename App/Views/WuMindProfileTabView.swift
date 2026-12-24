import SwiftUI

/// Clean 4th-tab **我的 (Profile)** hub for Yong in pure-black obsidian aesthetic:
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
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Yong 钱包")
                                .font(WuMindStudioTheme.Typo.section)
                                .foregroundStyle(Color.white)
                            Text(WuMindStudioTheme.brandTagline)
                                .font(WuMindStudioTheme.Typo.meta)
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        }
                        Spacer()
                        Button("充值 / 明细", action: onOpenWallet)
                            .buttonStyle(YongPrimaryButtonStyle(compact: true))
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(store.managedBalanceYuan.map { String(format: "¥%.2f", $0) } ?? "未连接")
                            .font(.system(size: 34, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white)
                        if store.managedBalanceYuan != nil {
                            Text("按秒现结 · 永不过期")
                                .font(WuMindStudioTheme.Typo.meta)
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        }
                    }
                }
                .yongObsidianCard(cornerRadius: 18, padding: 16)

                // Official Direct Channels live readiness card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("官方直连通道状态")
                            .font(WuMindStudioTheme.Typo.cardTitle)
                            .foregroundStyle(Color.white)
                        Spacer()
                        Button {
                            Task { await store.refreshOfficialCapabilities() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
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
                    channelRow(
                        title: "火山引擎视觉 / 即梦直连",
                        subtitle: "支持配置火山引擎 AK/SK 与即梦推理接入点",
                        connected: caps?.officialChannels.volcengineVisualDirect == true
                    )

                    if caps?.hasAnyOfficialDirect != true {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("管理员直接在 App 后台配置官方直连")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(WuMindStudioTheme.klingLimeStart)
                            Text("无需登录 Cloudflare 或修改代码：点击「充值 / 明细」或「Yong 设置 → 管理员计费后台 → 官方直连 API 配置」，即可直接填入可灵、即梦与火山引擎密钥，AES-256 加密保存并即时生效。")
                                .font(.system(size: 11))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                            HStack(spacing: 6) {
                                envKeyChip("可灵 AK/SK")
                                envKeyChip("火山方舟 Key")
                                envKeyChip("火山引擎 AK/SK")
                            }
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WuMindStudioTheme.klingTileFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(WuMindStudioTheme.klingLimeStart.opacity(0.28), lineWidth: 0.6)
                        )
                    }
                }
                .yongObsidianCard(cornerRadius: 18, padding: 14)

                // Quick Management List
                VStack(spacing: 0) {
                    menuRow("模型中心", subtitle: "视频 / 生图 / 对话模型分档与单价", icon: "cpu", action: onOpenModelHub)
                    Divider().overlay(WuMindStudioTheme.cinemaHairline).padding(.leading, 48)
                    menuRow("项目与记忆", subtitle: "管理跨对话上下文与知识空间", icon: "folder", action: onOpenProjects)
                    Divider().overlay(WuMindStudioTheme.cinemaHairline).padding(.leading, 48)
                    menuRow("定时任务", subtitle: "自动化晨报与后台监控任务", icon: "clock.badge.checkmark", action: onOpenSchedules)
                    Divider().overlay(WuMindStudioTheme.cinemaHairline).padding(.leading, 48)
                    menuRow("技能与智能体", subtitle: "自定义工作流与提示词模板", icon: "wand.and.stars", action: onOpenSkills)
                    Divider().overlay(WuMindStudioTheme.cinemaHairline).padding(.leading, 48)
                    menuRow("外部连接器", subtitle: "GitHub / 搜索 / 工具集成", icon: "link", action: onOpenConnectors)
                    Divider().overlay(WuMindStudioTheme.cinemaHairline).padding(.leading, 48)
                    menuRow("Yong 设置", subtitle: "通道切换、外观、导出与隐私", icon: "gearshape", action: onOpenSettings)
                }
                .background(WuMindStudioTheme.cinemaSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.75)
                )
            }
            .padding(16)
        }
        .background(YongAmbientCanvas())
        .preferredColorScheme(.dark)
        .task {
            await store.refreshOfficialCapabilities()
        }
    }

    private func channelRow(title: String, subtitle: String, connected: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(connected ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.cinemaTextTertiary)
                .frame(width: 6.5, height: 6.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }
            Spacer()
            YongDotBadge(
                text: connected ? "已就绪" : "待开通",
                dotColor: connected ? WuMindStudioTheme.economyGreen : WuMindStudioTheme.cinemaTextTertiary
            )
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
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.92))
                Image(systemName: copiedKeyName == name ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private func menuRow(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.white)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
