import Foundation
#if canImport(SwiftUI)
import SwiftUI

struct Duel20LobbyQuickEntryRow: View {
    let onStart20Bout: () -> Void
    @State private var showingHub = false
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)
    private let cinnabar = Color(red: 0.62, green: 0.16, blue: 0.14)

    var body: some View {
        HStack(spacing: 6) {
            Button {
                showingHub = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "seal.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(gold)
                    Text("武道中枢 · \(store.rankTitleZh) · 锻造/悬赏/武道杯")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
                .foregroundStyle(Color(red: 0.97, green: 0.91, blue: 0.76))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .background(
                    LinearGradient(colors: [cinnabar.opacity(0.88), Color(red: 0.24, green: 0.08, blue: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.55), lineWidth: 0.9))
            }
            .buttonStyle(.plain)

            Button {
                store.ghostChallengeEnabled.toggle()
                DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.75)
                if store.ghostChallengeEnabled {
                    onStart20Bout()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "person.crop.circle.badge.moon.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(store.ghostChallengeEnabled ? "武魂AI:战" : "武魂真身")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .lineLimit(1)
                }
                .foregroundStyle(store.ghostChallengeEnabled ? .black : gold)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    store.ghostChallengeEnabled ? gold : Color.black.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.48), lineWidth: 0.9))
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showingHub) {
            DuelNextGen20HubSheet(onLaunchBout: {
                showingHub = false
                onStart20Bout()
            })
        }
    }
}

struct DuelLiveMartialStyleSealOverlay: View {
    let styleGrade: Int
    let stylePoints: Int

    private var sealColor: Color {
        switch styleGrade {
        case 1: return Color(red: 0.78, green: 0.62, blue: 0.42)
        case 2: return Color(red: 0.74, green: 0.84, blue: 0.94)
        case 3: return Color(red: 0.94, green: 0.78, blue: 0.34)
        case 4: return Color(red: 0.96, green: 0.36, blue: 0.28)
        default: return Color(red: 0.42, green: 0.92, blue: 0.98)
        }
    }

    var body: some View {
        if styleGrade >= 1 {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.78))
                        .frame(width: 30, height: 30)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(sealColor, lineWidth: 1.3))
                    Text(DuelEsportsEcosystemStore.styleGradeLabel(for: styleGrade))
                        .font(.system(size: styleGrade >= 4 ? 12 : 16, weight: .black, design: .serif))
                        .foregroundStyle(sealColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(DuelEsportsEcosystemStore.styleGradeSubtitle(for: styleGrade))
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .foregroundStyle(sealColor)
                    Text("武技 \(stylePoints) pt")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.72))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(red: 0.05, green: 0.06, blue: 0.09).opacity(0.82), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(sealColor.opacity(0.50), lineWidth: 0.9))
        }
    }
}

// Matches SF4BladeClashDirector.SignatureRoute. Only resolved inputs may appear in the HUD.
struct DuelCourtArt {
    let name: String
    let opener: Int
    let finish: Int
    let effect: String

    static func route(_ hero: DuelGame.Hero) -> DuelCourtArt {
        switch hero {
        case .wuYong: return .init(name: "回锋", opener: 2, finish: 1, effect: "延长硬直，贴身追斩")
        case .gale:   return .init(name: "摧城", opener: 1, finish: 3, effect: "崩架，额外削去敌方架势")
        case .ember:  return .init(name: "游龙", opener: 3, finish: 2, effect: "推开对手，回复架势")
        case .liu:    return .init(name: "擒刃", opener: 2, finish: 3, effect: "贴身夺取对手架势")
        }
    }

    static func mark(_ choice: Int) -> String {
        switch choice {
        case 1: return "压"
        case 2: return "卸"
        case 3: return "撞"
        default: return "空"
        }
    }

    var sequence: String { Self.mark(opener) + "→" + Self.mark(finish) }
}

struct DuelLiveClashBindPromptBanner: View {
    let snap: DuelUnityHudSnapshot
    let hero: DuelGame.Hero
    let opponent: DuelGame.Hero
    let onHeavy: () -> Void
    let onDeflect: () -> Void
    let onKick: () -> Void

    private var elapsed: Int { max(0, 36 - snap.clashBindTicks) }
    private var phase: Int { elapsed % 12 }
    private var accent: Bool { abs(phase - 7) <= 1 }
    private var gap: CGFloat { CGFloat(abs(phase - 7)) * 8 }
    private let gold = Color(red: 0.97, green: 0.84, blue: 0.56)
    private let jade = Color(red: 0.52, green: 0.93, blue: 0.83)
    private let vermilion = Color(red: 1, green: 0.64, blue: 0.52)

    // A missed opener leaves the ordinary win available. A draw preserves the route.
    private var read: String {
        let art = DuelCourtArt.route(hero)
        let rival = DuelCourtArt.route(opponent)
        let beat = elapsed / 12 + 1
        let danger = snap.courtRules && snap.clashReadP2 == rival.opener
        let prefix = danger ? "防敌" + DuelCourtArt.mark(rival.finish) : "第\(beat)拍"
        guard snap.courtRules else { return "听锋   " + prefix }
        if snap.clashReadP1 == art.opener {
            return prefix + "   " + art.name + " · " + DuelCourtArt.mark(art.finish)
        }
        if snap.clashReadP1 != 0 || beat == 3 { return prefix + "   争胜" }
        return prefix + "   " + art.name + " " + art.sequence
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Text("我 \(snap.clashWinsP1)" + (elapsed >= 12 ? "  上拍" + DuelCourtArt.mark(snap.clashLastP1) : ""))
                    .foregroundStyle(jade)
                Spacer(minLength: 1)
                Text(read).font(.system(size: 14, weight: .black, design: .serif)).foregroundStyle(gold)
                Spacer(minLength: 1)
                Text((elapsed >= 12 ? "上拍" + DuelCourtArt.mark(snap.clashLastP2) + "  " : "") + "\(snap.clashWinsP2) 敌")
                    .foregroundStyle(vermilion)
            }
            .font(.system(size: 12, weight: .bold))
            .lineLimit(1).minimumScaleFactor(0.86)
            HStack(spacing: 10) {
                ZStack {
                    Capsule().fill(gold.opacity(0.28)).frame(width: 122, height: 2)
                    Capsule().fill(accent ? jade.opacity(0.82) : gold.opacity(0.36)).frame(width: 20, height: 6)
                    ForEach([-1, 1], id: \.self) { sign in
                        Capsule().fill(accent ? Color.white : gold)
                            .frame(width: 3, height: 12)
                            .offset(x: CGFloat(sign) * gap)
                    }
                }
                .accessibilityHidden(true)
                Text(snap.clashLocked ? "已出手" : accent ? "出手！" : "合线出招")
                    .foregroundStyle(accent ? Color.white : gold)
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 50)
            }
            HStack(spacing: 10) {
                option(1, color: vermilion, action: onHeavy)
                option(2, color: jade, action: onDeflect)
                option(3, color: gold, action: onKick)
            }
            .disabled(snap.clashLocked)
            .opacity(snap.clashLocked ? 0.64 : 1)
        }
        .frame(width: 326)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            LinearGradient(colors: [Color(red: 0.05, green: 0.14, blue: 0.16, opacity: 0.92), Color.black.opacity(0.92)],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(gold.opacity(0.61), lineWidth: 0.8))
    }

    private func option(_ choice: Int, color: Color, action: @escaping () -> Void) -> some View {
        let blocked = choice == 1 && snap.p1Guard < 220
        let title = DuelCourtArt.mark(choice)
        let hint = blocked ? "势不足" : "克" + DuelCourtArt.mark(choice % 3 + 1)
        let art = DuelCourtArt.route(hero)
        let finish = snap.courtRules && snap.clashReadP1 == art.opener && art.finish == choice && !blocked
        return Button {
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.85)
            action()
        } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 22, weight: .black, design: .serif)).foregroundStyle(color)
                Text(hint).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 102, height: 42)
            .background(color.opacity(finish ? 0.32 : 0.11), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(finish ? 1 : 0.62), lineWidth: finish ? 2 : 0.8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .opacity(blocked ? 0.58 : 1)
        .accessibilityLabel(title + "，" + hint)
        .accessibilityIdentifier("duel.unity.clash.\(choice)")
    }
}

struct Duel20InMatchActionPills: View {
    let onTriggerTakeover10s: () -> Void
    let onTriggerStanceMorph: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onTriggerTakeover10s) {
                Text("10s 接管复盘")
                    .font(.system(size: 10, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.54, green: 0.90, blue: 1.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.68)))
                    .overlay(Capsule().stroke(Color.cyan.opacity(0.55), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            Button(action: onTriggerStanceMorph) {
                Text("流派切换 +3F")
                    .font(.system(size: 10, weight: .heavy, design: .serif))
                    .foregroundStyle(gold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.68)))
                    .overlay(Capsule().stroke(gold.opacity(0.60), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            Button {
                store.toggleHighlightRecording()
            } label: {
                Text(store.isRecordingHighlight ? "结束切片" : "高光切片")
                    .font(.system(size: 10, weight: .heavy, design: .serif))
                    .foregroundStyle(store.isRecordingHighlight ? Color.red : Color.white.opacity(0.88))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.black.opacity(0.68)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
        }
    }
}

struct DuelNextGen20HubSheet: View {
    let onLaunchBout: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    @State private var activeTab: Int = 0
    @State private var importTokenInput: String = ""

    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)
    private let tabTitles = ["八武者流派", "每日悬赏", "武魂真身", "武道杯/江湖录", "名匠锻造"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Duel20PrestigeProfileBanner()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<tabTitles.count, id: \.self) { idx in
                            let selected = (activeTab == idx)
                            Button {
                                activeTab = idx
                            } label: {
                                Text(tabTitles[idx])
                                    .font(.system(size: 12, weight: .heavy, design: .serif))
                                    .foregroundStyle(selected ? .black : gold)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(selected ? gold : Color.white.opacity(0.06), in: Capsule())
                                    .overlay(Capsule().stroke(gold.opacity(0.45), lineWidth: 0.8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                }

                if !store.statusBannerZh.isEmpty {
                    Text(store.statusBannerZh)
                        .font(.system(size: 11.5, weight: .bold, design: .serif))
                        .foregroundStyle(gold)
                        .padding(.horizontal, 14)
                }

                ScrollView {
                    switch activeTab {
                    case 0: Duel20StanceSection(onLaunch: onLaunchBout)
                    case 1: Duel20BountiesSection()
                    case 2: Duel20GhostSection(importText: $importTokenInput, onLaunch: onLaunchBout)
                    case 3: Duel20CupAndChroniclesSection(onLaunch: onLaunchBout)
                    default: Duel20ForgeSection()
                    }
                    if activeTab == 0 {
                        DisclosureGroup("听锋拼刀 · 出招与胜负") {
                            Text("单人对决中，远程键改为探步。点按或前＋远程可前冲，后＋远程可后撤。挥刀相交或在敌刃将至时按影接刃，进入拼刀。普通接刃不耗能，满气时按上＋影可耗尽影能延长接刃时间。每拍金线合拢时按一次，压克卸、卸克撞、撞克压。准点有利，连用同招减力。先胜两拍或三拍后胜数多者破势。按顺序赢下两拍可施展绝技，中间平或负仍可接续。吴庸卸→压回锋，徐骁压→撞摧城，孙登撞→卸游龙，刘泉纬卸→撞擒刃。")
                                .font(.footnote).padding(.top, 6)
                        }
                        .padding(.horizontal)
                        DisclosureGroup("角色模型与许可") {
                            Text("""
                    《止战之殇》角色身体模型署名 / Character body model credits
                    徐骁 / xuXiao
                    作品 / Title  Knight (Final)
                    作者 / Author  Daniel Gryningstjerna (https://sketchfab.com/dangry)
                    来源 / Source  https://sketchfab.com/3d-models/knight-final-6234171380f14c77b3d89efe973e9fab
                    刘泉纬 / liuQuanwei
                    作品 / Title  Paladin
                    作者 / Author  DJMaesen (https://sketchfab.com/bumstrum)
                    来源 / Source  https://sketchfab.com/3d-models/paladin-4f1c320f2cec49dc9bf38c6aad2d8ea9
                    孙登 / sunDeng
                    作品 / Title  Viking lamellar armor
                    作者 / Author  nordwar (https://sketchfab.com/nordwar)
                    来源 / Source  https://sketchfab.com/3d-models/viking-lamellar-armor-297c2536534c4045aa0be028d10d39d4
                    三件作品均采用知识共享署名 4.0 国际许可协议。
                    https://creativecommons.org/licenses/by/4.0/
                    改动说明  选取上述作品的身体和服装部分，适配比例、几何形状和领口，重新绑定至各角色原有骨架。另对孙登的袖口、护臂与膝部蒙皮权重作了调整。各角色原有头部、颈部连接件、武器和动作保留，权利归各自权利人所有。上述作者未为本游戏背书。
                    """)
                            .font(.caption)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding()
                    }
                }
            }
            .padding(.top, 8)
            .background(Color(red: 0.04, green: 0.05, blue: 0.07).ignoresSafeArea())
            .navigationTitle("刀道中枢")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { dismiss() }
                        .foregroundStyle(gold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct Duel20PrestigeProfileBanner: View {
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("武阶：\(store.rankTitleZh)")
                    .font(.system(size: 15, weight: .black, design: .serif))
                    .foregroundStyle(gold)
                Text("刀道积分 \(store.rankPointsLP) / \(store.nextRankFloorLP) LP  ·  武道杯 \(store.cupChampionships) 冠")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.72))
            }
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "diamond.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(gold)
                Text("玄铁精粹 \(store.forgeIngots)")
                    .font(.system(size: 12.5, weight: .heavy, design: .serif))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color(red: 0.45, green: 0.14, blue: 0.12).opacity(0.75), in: Capsule())
            .overlay(Capsule().stroke(gold.opacity(0.6), lineWidth: 0.9))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.28), lineWidth: 0.8))
        .padding(.horizontal, 14)
    }
}

private struct Duel20StanceSection: View {
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("八武者 × 双形态流派矩阵（实战可按【↓+辅助+脚】或局内按钮消耗 200 架势发动 +3F 流派切换取消）")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.68))
            ForEach(DuelEsportsEcosystemStore.allWarriorVariants) { item in
                Duel20VariantRow(
                    item: item,
                    isSelected: store.selectedP1WarriorId == item.id,
                    onSelect: {
                        store.applyP1Warrior(item)
                        store.statusBannerZh = "已披挂：\(item.nameZh) · \(item.stanceZh)"
                    }
                )
            }
            Button(action: onLaunch) {
                Text("披挂当前流派拔刀出战")
                    .font(.system(size: 14, weight: .black, design: .serif))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(gold, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
    }
}

private struct Duel20VariantRow: View {
    let item: DuelWarriorVariantOption
    let isSelected: Bool
    let onSelect: () -> Void
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Text(item.sealChar)
                    .font(.system(size: 17, weight: .black, design: .serif))
                    .foregroundStyle(isSelected ? .black : gold)
                    .frame(width: 34, height: 34)
                    .background(isSelected ? gold : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.nameZh) · \(item.stanceZh)")
                        .font(.system(size: 13.5, weight: .heavy, design: .serif))
                        .foregroundStyle(.white)
                    Text(item.specialtyZh)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer()
                Text(isSelected ? "主修中" : "参悟")
                    .font(.system(size: 11, weight: .bold, design: .serif))
                    .foregroundStyle(isSelected ? .black : gold)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(isSelected ? gold : Color.clear, in: Capsule())
                    .overlay(Capsule().stroke(gold.opacity(0.5), lineWidth: 0.8))
            }
            .padding(10)
            .background(Color.white.opacity(isSelected ? 0.09 : 0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? gold : Color.white.opacity(0.08), lineWidth: isSelected ? 1.2 : 0.6))
        }
        .buttonStyle(.plain)
    }
}

private struct Duel20BountiesSection: View {
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("完成武道悬赏可获玄铁精粹，用于名匠锻造坊解锁稀有大马士革钢纹、水墨刀光与识破琴音。")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.68))
            ForEach(store.bounties) { b in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.titleZh)
                            .font(.system(size: 13.5, weight: .bold, design: .serif))
                            .foregroundStyle(.white)
                        Text("进度 \(b.progress)/\(b.targetCount)  ·  赏金 +\(b.rewardIngots) 玄铁精粹")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(gold)
                    }
                    Spacer()
                    if b.claimed {
                        Text("已领赏")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                    } else if b.progress >= b.targetCount {
                        Button("领赏") {
                            store.claimBounty(b.id)
                            DuelBladeHapticsEngine.shared.playForUnityStyle(style: 3, intensity: 0.95)
                        }
                        .font(.system(size: 12, weight: .heavy, design: .serif))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(gold, in: Capsule())
                        .buttonStyle(.plain)
                    } else {
                        Text("修行中")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                }
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.25), lineWidth: 0.8))
            }
        }
        .padding(14)
    }
}

private struct Duel20GhostSection: View {
    @Binding var importText: String
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的武魂真身印记：\(store.ghostShareToken)")
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(gold)
            Text("端侧引擎每局自动拟合你的立回距离、迎刃识破时机、下段择率与版边破势倾向，凝练为 30-bit 武魂码。可随时与自己的镜像武魂对练查漏补缺，或输入好友武魂码异步切磋。")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.72))
            HStack(spacing: 8) {
                TextField("输入好友武魂印记 (如 BR2-1A96A59E)", text: $importText)
                    .font(.system(size: 13, design: .monospaced))
                    .padding(9)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.35), lineWidth: 0.8))
                Button("载入印记") {
                    _ = store.importGhostShareToken(importText)
                }
                .font(.system(size: 12, weight: .heavy, design: .serif))
                .foregroundStyle(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(gold, in: RoundedRectangle(cornerRadius: 8))
                .buttonStyle(.plain)
            }
            Button {
                store.ghostChallengeEnabled = true
                onLaunch()
            } label: {
                Text("拔刀挑战当前武魂真身")
                    .font(.system(size: 14, weight: .black, design: .serif))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(gold, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
    }
}

private struct Duel20CupAndChroniclesSection: View {
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("周末八人快闪武道杯 · 累计夺冠 \(store.cupChampionships) 届")
                    .font(.system(size: 15, weight: .black, design: .serif))
                    .foregroundStyle(gold)
                Text("当前轮次：\(store.currentCupStageNameZh)  ·  夺冠赏金 +300 玄铁精粹")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.8))
                Button {
                    store.isCupMatchActive = true
                    store.ghostChallengeEnabled = true
                    onLaunch()
                } label: {
                    Text("出战本轮武道杯淘汰赛")
                        .font(.system(size: 13.5, weight: .black, design: .serif))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(gold, in: RoundedRectangle(cornerRadius: 9))
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(gold.opacity(0.40), lineWidth: 0.9))

            Text("江湖问道录 · 机制首领远征")
                .font(.system(size: 14, weight: .black, design: .serif))
                .foregroundStyle(gold)

            ForEach(DuelEsportsEcosystemStore.chronicleNodes) { node in
                let cleared = store.clearedChronicleIds.contains(node.id)
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(node.titleZh)
                            .font(.system(size: 13.5, weight: .bold, design: .serif))
                            .foregroundStyle(.white)
                        Text("\(node.modifierZh) · 首通 +\(node.rewardIngots) 玄铁")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.68))
                    }
                    Spacer()
                    Button(cleared ? "重温" : "讨伐") {
                        store.activeChronicleNodeId = node.id
                        let bossOptId = max(0, min(15, node.bossHeroSlot * 4 + node.bossVariantCode))
                        store.applyP2Warrior(DuelEsportsEcosystemStore.warriorOption(forId: bossOptId))
                        onLaunch()
                    }
                    .font(.system(size: 12, weight: .heavy, design: .serif))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(cleared ? Color.white.opacity(0.14) : Color(red: 0.72, green: 0.18, blue: 0.16), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
                .padding(11)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.22), lineWidth: 0.7))
            }
        }
        .padding(14)
    }
}

private struct Duel20ForgeSection: View {
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("名匠兵刃锻造坊 · 100% 公平竞技外观（零数值加成，全凭实战玄铁精粹锻造解锁）")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.white.opacity(0.68))

            DuelForgeCategoryCard(
                title: "大马士革钢纹",
                category: "steel",
                names: DuelBladeForgeLoadout.steelNames,
                costs: DuelBladeForgeLoadout.steelCosts,
                equippedIndex: store.forgeLoadout.steelPatternIdx
            )
            DuelForgeCategoryCard(
                title: "刀锷古篆铭文",
                category: "motto",
                names: DuelBladeForgeLoadout.mottoNames,
                costs: DuelBladeForgeLoadout.mottoCosts,
                equippedIndex: store.forgeLoadout.tsubaMottoIdx
            )
            DuelForgeCategoryCard(
                title: "水墨刀锋拖尾",
                category: "trail",
                names: DuelBladeForgeLoadout.trailNames,
                costs: DuelBladeForgeLoadout.trailCosts,
                equippedIndex: store.forgeLoadout.bladeTrailIdx
            )
            DuelForgeCategoryCard(
                title: "迎刃识破音色",
                category: "chime",
                names: DuelBladeForgeLoadout.chimeNames,
                costs: DuelBladeForgeLoadout.chimeCosts,
                equippedIndex: store.forgeLoadout.parryChimeIdx
            )
        }
        .padding(14)
    }
}

private struct DuelForgeCategoryCard: View {
    let title: String
    let category: String
    let names: [String]
    let costs: [Int]
    let equippedIndex: Int
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .black, design: .serif))
                .foregroundStyle(gold)
            ForEach(0..<names.count, id: \.self) { idx in
                let key = "\(category)_\(idx)"
                let unlocked = store.unlockedForgeKeys.contains(key)
                let equipped = (equippedIndex == idx)
                let cost = idx < costs.count ? costs[idx] : 200
                Button {
                    store.unlockOrEquipForgeItem(category: category, index: idx, cost: cost)
                } label: {
                    HStack {
                        Text(names[idx])
                            .font(.system(size: 12.5, weight: .bold, design: .serif))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(equipped ? "已佩刀" : (unlocked ? "装配" : "锻造 \(cost) 玄铁"))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(equipped ? .black : gold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(equipped ? gold : Color.white.opacity(0.07), in: Capsule())
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(11)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.24), lineWidth: 0.8))
    }
}
#endif
