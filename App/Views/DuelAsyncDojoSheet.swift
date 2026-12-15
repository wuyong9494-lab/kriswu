import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Flagship ABD Pillar A + D Sheet:
/// - Tab 1: 「剑魂道场 · 异步踢馆」 (8 curated Async Master Dojos, Sword-Soul AI Auto-Invasion + Live Takeover, Ghost Token Share/Import)
/// - Tab 2: 「武馆心法 · 每日奇遇」 (Global Daily Seeded Roguelite Challenge + 4 Persistent Honor Meta-Upgrades + 4 School Resonance Codex)
struct DuelAsyncDojoSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case dojoLadder = "剑魂踢馆"
        case metaForge = "武馆心法"
        var id: String { rawValue }
    }

    let selectedHero: DuelGame.Hero
    let onDismiss: () -> Void
    let onLaunchAsyncDojo: (DuelAsyncDojoRival, Bool) -> Void
    let onStartDailyRift: () -> Void

    @State private var activeTab: Tab = .dojoLadder
    @State private var importTokenInput: String = ""
    @State private var feedbackText: String = ""
    @ObservedObject private var eco = DuelEsportsEcosystemStore.shared
    @ObservedObject private var towerStore = DuelRiftTowerStore.shared

    private let brushedGold = Color(red: 0.92, green: 0.78, blue: 0.44)
    private let vermilion = Color(red: 0.80, green: 0.16, blue: 0.12)
    private let lacquer = Color(red: 0.06, green: 0.06, blue: 0.08)
    private let ricePaper = Color(red: 0.98, green: 0.95, blue: 0.88)

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.05, blue: 0.07), Color(red: 0.11, green: 0.08, blue: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 12) {
                headerBar
                tabSwitcher
                if !feedbackText.isEmpty {
                    Text(feedbackText)
                        .font(.system(size: 11.5, weight: .bold, design: .serif))
                        .foregroundStyle(brushedGold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(vermilion.opacity(0.24), in: Capsule())
                        .overlay(Capsule().stroke(brushedGold.opacity(0.55), lineWidth: 0.8))
                }
                ScrollView(.vertical, showsIndicators: false) {
                    if activeTab == .dojoLadder {
                        dojoLadderContent
                    } else {
                        metaAndDailyContent
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("裂隙武馆 · 剑魂道场")
                    .font(.system(size: 19, weight: .black, design: .serif))
                    .tracking(2.0)
                    .foregroundStyle(ricePaper)
                Text("当前出战：\(selectedHero.name) · 零鬼服异步踢馆 × 水墨肉鸽养成")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(brushedGold.opacity(0.86))
            }
            Spacer()
            HStack(spacing: 8) {
                currencyPill(icon: "seal.fill", label: "荣耀", value: "\(towerStore.progress.honorTokens)", color: brushedGold)
                currencyPill(icon: "flame.fill", label: "玄铁", value: "\(eco.forgeIngots)", color: Color(red: 1.0, green: 0.56, blue: 0.30))
            }
            Button(action: onDismiss) {
                Text("收卷")
                    .font(.system(size: 12, weight: .black, design: .serif))
                    .foregroundStyle(ricePaper)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(brushedGold.opacity(0.55), lineWidth: 0.9))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭剑魂道场与武馆心法界面")
            .accessibilityIdentifier("duel.dojo.close")
        }
    }

    private func currencyPill(icon: String, label: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text("\(label) \(value)")
                .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(ricePaper)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.55), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.55), lineWidth: 0.8))
    }

    private var tabSwitcher: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { tab in
                let active = activeTab == tab
                Button {
                    DuelHapticsEngine.shared.play(.uiTick)
                    activeTab = tab
                } label: {
                    Text(tab == .dojoLadder ? "宗师剑魂踢馆 (\(eco.defeatedDojoIds.count)/\(DuelEsportsEcosystemStore.asyncDojoLadder.count))" : "武馆心法 & 每日奇遇")
                        .font(.system(size: 13, weight: .black, design: .serif))
                        .tracking(1.2)
                        .foregroundStyle(active ? Color.black : ricePaper.opacity(0.84))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            active ? brushedGold : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(active ? brushedGold : brushedGold.opacity(0.32), lineWidth: 0.9)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab == .dojoLadder ? "切换到宗师剑魂异步踢馆榜" : "切换到武馆心法与每日裂隙奇遇")
                .accessibilityIdentifier("duel.dojo.tab.\(tab.rawValue)")
            }
        }
    }

    private var dojoLadderContent: some View {
        VStack(spacing: 10) {
            ghostSoulCard
            ForEach(DuelEsportsEcosystemStore.asyncDojoLadder) { rival in
                dojoRivalCard(rival)
            }
        }
        .padding(.bottom, 16)
    }

    private var ghostSoulCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(brushedGold)
                    .accessibilityHidden(true)
                Text("我的专属剑魂印记：\(eco.ghostShareToken)")
                    .font(.system(size: 13, weight: .black, design: .monospaced))
                    .foregroundStyle(ricePaper)
                Spacer()
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = eco.ghostShareToken
                    #endif
                    DuelHapticsEngine.shared.play(.uiTick)
                    feedbackText = "已复制剑魂印记 \(eco.ghostShareToken)，可分享给好友异步切磋！"
                } label: {
                    Text("复制印记")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(brushedGold, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制我的剑魂印记 \(eco.ghostShareToken)")
                .accessibilityIdentifier("duel.dojo.copyToken")
            }

            Text("每场实战自动学习你的进攻距离、弹反频率与破势习惯。点击【剑魂出征】由 AI 替你踢馆，战中随时按【掌门亲临】零延迟接管！")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ricePaper.opacity(0.78))

            HStack(spacing: 8) {
                TextField("粘贴好友剑魂印记（如 BR2-1A96A59E）", text: $importTokenInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ricePaper)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(brushedGold.opacity(0.35), lineWidth: 0.8))
                    .accessibilityLabel("输入好友剑魂印记")
                    .accessibilityIdentifier("duel.dojo.importField")

                Button {
                    DuelHapticsEngine.shared.play(.uiTick)
                    if eco.importGhostShareToken(importTokenInput) {
                        feedbackText = eco.statusBannerZh
                        importTokenInput = ""
                    } else {
                        feedbackText = "印记格式有误，请输入如 BR2-1A96A59E 的八位印记"
                    }
                } label: {
                    Text("载入剑魂")
                        .font(.system(size: 11, weight: .black, design: .serif))
                        .foregroundStyle(ricePaper)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(vermilion.opacity(0.88), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("载入输入的好友剑魂印记")
                .accessibilityIdentifier("duel.dojo.importBtn")
            }
        }
        .padding(12)
        .background(lacquer.opacity(0.88), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(brushedGold.opacity(0.42), lineWidth: 0.9))
    }

    private func dojoRivalCard(_ rival: DuelAsyncDojoRival) -> some View {
        let cleared = eco.defeatedDojoIds.contains(rival.id)
        return HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text("第\(rival.rankOrder)馆")
                    .font(.system(size: 11, weight: .black, design: .serif))
                    .foregroundStyle(cleared ? Color.black : brushedGold)
                Text("\(rival.rankLP)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(cleared ? Color.black.opacity(0.82) : ricePaper.opacity(0.76))
            }
            .frame(width: 52, height: 52)
            .background(
                cleared ? brushedGold : Color.white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(cleared ? brushedGold : brushedGold.opacity(0.45), lineWidth: 1.0)
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rival.dojoNameZh)
                        .font(.system(size: 14, weight: .black, design: .serif))
                        .foregroundStyle(ricePaper)
                    Text(rival.styleTagZh)
                        .font(.system(size: 9.5, weight: .black, design: .serif))
                        .foregroundStyle(brushedGold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(brushedGold.opacity(0.16), in: Capsule())
                    if cleared {
                        Text("已踢破 ✓")
                            .font(.system(size: 9.5, weight: .black, design: .serif))
                            .foregroundStyle(Color(red: 0.45, green: 0.95, blue: 0.62))
                    }
                }
                Text("\(rival.masterTitleZh) · 「\(rival.mottoZh)」")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ricePaper.opacity(0.76))
                    .lineLimit(1)
                Text("首破赏格：+\(rival.rewardHonor) 荣耀 · +\(rival.rewardIngots) 玄铁精粹")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.42))
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button {
                    DuelHapticsEngine.shared.play(.heavyImpact, intensity: 0.8)
                    onLaunchAsyncDojo(rival, true)
                } label: {
                    VStack(spacing: 1) {
                        Text("剑魂出征")
                            .font(.system(size: 11.5, weight: .black, design: .serif))
                        Text("AI代战/接管")
                            .font(.system(size: 8.5, weight: .bold))
                            .opacity(0.88)
                    }
                    .foregroundStyle(ricePaper)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(colors: [vermilion, Color(red: 0.44, green: 0.08, blue: 0.08)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(brushedGold.opacity(0.75), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("派出剑魂自动踢馆 \(rival.dojoNameZh)，战中可随时接管")
                .accessibilityIdentifier("duel.dojo.auto.\(rival.id)")

                Button {
                    DuelHapticsEngine.shared.play(.uiTick)
                    onLaunchAsyncDojo(rival, false)
                } label: {
                    Text("亲自踢馆")
                        .font(.system(size: 11.5, weight: .black, design: .serif))
                        .foregroundStyle(brushedGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(brushedGold.opacity(0.55), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("亲自手操踢馆 \(rival.dojoNameZh)")
                .accessibilityIdentifier("duel.dojo.manual.\(rival.id)")
            }
        }
        .padding(10)
        .background(lacquer.opacity(0.82), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(cleared ? brushedGold.opacity(0.55) : Color.white.opacity(0.14), lineWidth: 0.9)
        )
    }

    private var metaAndDailyContent: some View {
        let daily = DuelRiftTower.dailyChallenge()
        let dailyCleared = towerStore.progress.clearedDailyDateKeys.contains(daily.dateKey)
        return VStack(spacing: 12) {
            // Daily Seeded Challenge banner
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("每日裂隙奇遇 · \(daily.dateKey)")
                            .font(.system(size: 10.5, weight: .black, design: .monospaced))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(brushedGold, in: Capsule())
                        if dailyCleared {
                            Text("今日已首通 ✓")
                                .font(.system(size: 10.5, weight: .black, design: .serif))
                                .foregroundStyle(Color(red: 0.45, green: 0.95, blue: 0.62))
                        }
                    }
                    Text(daily.title)
                        .font(.system(size: 15, weight: .black, design: .serif))
                        .foregroundStyle(ricePaper)
                    Text("\(daily.ruleSummary) · 首通额外 +\(daily.bonusHonor) 荣耀")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ricePaper.opacity(0.82))
                }
                Spacer(minLength: 6)
                Button {
                    DuelHapticsEngine.shared.play(.heavyImpact, intensity: 0.85)
                    onStartDailyRift()
                } label: {
                    Text(dailyCleared ? "再次冲榜" : "挑战今日奇遇")
                        .font(.system(size: 12.5, weight: .black, design: .serif))
                        .foregroundStyle(ricePaper)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            LinearGradient(colors: [vermilion, Color(red: 0.46, green: 0.08, blue: 0.07)], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(brushedGold, lineWidth: 1.0))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("使用 \(selectedHero.name) 开启今日每日裂隙奇遇：\(daily.title)")
                .accessibilityIdentifier("duel.dojo.startDaily")
            }
            .padding(12)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.24, green: 0.11, blue: 0.08).opacity(0.88), lacquer.opacity(0.92)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(brushedGold.opacity(0.70), lineWidth: 1.1))

            // 4 Persistent Dojo Meta-Upgrades (Rift Tower Roguelite Progression)
            VStack(alignment: .leading, spacing: 8) {
                Text("武馆永久心法（仅在《裂隙轮回》生效，排位/联机绝对公平）")
                    .font(.system(size: 12, weight: .black, design: .serif))
                    .foregroundStyle(brushedGold)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(DuelDojoMetaUpgrades.Kind.allCases) { kind in
                        metaUpgradeCard(kind)
                    }
                }
            }

            // 4 Build School Synergies Quick Codex
            VStack(alignment: .leading, spacing: 8) {
                Text("四大流派 2 件共鸣图谱（《裂隙轮回》收集同流派 2 卷秘卷自动觉醒）")
                    .font(.system(size: 12, weight: .black, design: .serif))
                    .foregroundStyle(brushedGold)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(DuelRiftBuildSchool.allCases) { school in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: school.sfSymbol)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(brushedGold)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(school.title)
                                    .font(.system(size: 12, weight: .black, design: .serif))
                                    .foregroundStyle(ricePaper)
                                Text(school.resonanceSummary)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(ricePaper.opacity(0.76))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background(lacquer.opacity(0.78), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(brushedGold.opacity(0.28), lineWidth: 0.8))
                    }
                }
            }
        }
        .padding(.bottom, 16)
    }

    private func metaUpgradeCard(_ kind: DuelDojoMetaUpgrades.Kind) -> some View {
        let meta = towerStore.progress.metaUpgrades
        let level = meta.level(for: kind)
        let nextCost = meta.nextCost(for: kind)
        let canAfford = nextCost.map { towerStore.progress.honorTokens >= $0 } ?? false
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(kind.title)
                    .font(.system(size: 13.5, weight: .black, design: .serif))
                    .foregroundStyle(ricePaper)
                Spacer()
                Text("Lv.\(level)/\(kind.maxLevel)")
                    .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(brushedGold)
            }
            Text(kind.effectPerLevel)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(ricePaper.opacity(0.78))
            HStack(spacing: 4) {
                ForEach(0..<kind.maxLevel, id: \.self) { idx in
                    Capsule()
                        .fill(idx < level ? brushedGold : Color.white.opacity(0.14))
                        .frame(height: 4)
                }
            }
            Button {
                if towerStore.purchaseMetaUpgrade(kind) {
                    DuelHapticsEngine.shared.play(.perfectParry, intensity: 0.85)
                    feedbackText = "【\(kind.title)】研习突破至 Lv.\(towerStore.progress.metaUpgrades.level(for: kind))！"
                } else {
                    DuelHapticsEngine.shared.play(.uiTick)
                    feedbackText = "荣耀点不足，挑战《裂隙轮回》或异步踢馆即可赚取！"
                }
            } label: {
                Text(nextCost.map { "研习升级 (\($0) 荣耀)" } ?? "已臻化境")
                    .font(.system(size: 11, weight: .black, design: .serif))
                    .foregroundStyle(nextCost == nil ? brushedGold : (canAfford ? Color.black : ricePaper.opacity(0.55)))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        nextCost == nil ? Color.white.opacity(0.06) : (canAfford ? brushedGold : Color.white.opacity(0.08)),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(nextCost == nil)
            .accessibilityLabel("\(kind.title)当前等级\(level)，\(kind.effectPerLevel)")
            .accessibilityIdentifier("duel.dojo.meta.\(kind.rawValue)")
        }
        .padding(10)
        .background(lacquer.opacity(0.86), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(brushedGold.opacity(canAfford ? 0.65 : 0.28), lineWidth: 0.9))
    }
}
