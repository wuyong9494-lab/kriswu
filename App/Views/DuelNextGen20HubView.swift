import Foundation
#if canImport(SwiftUI)
import SwiftUI

struct Duel20LobbyQuickEntryRow: View {
    let onStart20Bout: () -> Void
    @State private var showingHub = false
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        HStack(spacing: 6) {
            Button {
                showingHub = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles.tv.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("2.0 武道中枢 · 八武者/武道杯/锻造")
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.58))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(Color(red: 0.48, green: 0.20, blue: 0.14).opacity(0.86), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)

            Button {
                store.ghostChallengeEnabled.toggle()
                if store.ghostChallengeEnabled {
                    onStart20Bout()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 10, weight: .bold))
                    Text(store.ghostChallengeEnabled ? "武魂真身:开" : "挑战武魂AI")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    (store.ghostChallengeEnabled ? Color.cyan.opacity(0.65) : Color.white.opacity(0.12)),
                    in: RoundedRectangle(cornerRadius: 8)
                )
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

struct Duel20InMatchActionPills: View {
    let onTriggerTakeover10s: () -> Void
    let onTriggerStanceMorph: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onTriggerTakeover10s) {
                Text("10s 接管复盘")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.48, green: 0.90, blue: 1.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
                    .overlay(Capsule().stroke(Color.cyan.opacity(0.45), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            Button(action: onTriggerStanceMorph) {
                Text("流派切换")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.42))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
                    .overlay(Capsule().stroke(Color.orange.opacity(0.45), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            Button {
                store.toggleHighlightRecording()
            } label: {
                Text(store.isRecordingHighlight ? "停止切片" : "高光录制")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(store.isRecordingHighlight ? Color.red : Color.white.opacity(0.88))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.62)))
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

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("2.0 模块", selection: $activeTab) {
                    Text("八武者流派").tag(0)
                    Text("武魂AI").tag(1)
                    Text("武道杯").tag(2)
                    Text("江湖录").tag(3)
                    Text("锻造坊").tag(4)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)

                if !store.statusBannerZh.isEmpty {
                    Text(store.statusBannerZh)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 14)
                }

                ScrollView {
                    switch activeTab {
                    case 0: Duel20StanceSection(onLaunch: onLaunchBout)
                    case 1: Duel20GhostSection(importText: $importTokenInput, onLaunch: onLaunchBout)
                    case 2: Duel20CupSection(onLaunch: onLaunchBout)
                    case 3: Duel20ChroniclesSection(onLaunch: onLaunchBout)
                    default: Duel20ForgeSection()
                    }
                }
            }
            .padding(.top, 10)
            .background(Color(red: 0.07, green: 0.08, blue: 0.11).ignoresSafeArea())
            .navigationTitle("裂隙对决 2.0 武道中枢")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct Duel20StanceSection: View {
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择出战流派变体（支持局内消耗 200 架势一键【流派切换取消 +3F】）")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            ForEach(DuelEsportsEcosystemStore.allWarriorVariants) { item in
                Duel20VariantRow(
                    item: item,
                    isSelected: store.selectedP1VariantCode == item.variantCode,
                    onSelect: {
                        store.selectedP1VariantCode = item.variantCode
                        store.statusBannerZh = "已切换为 \(item.nameZh) · \(item.stanceZh)"
                    }
                )
            }
            Button("以此流派立即出战", action: onLaunch)
                .font(.system(size: 14, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.orange, in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(.black)
                .buttonStyle(.plain)
        }
        .padding(14)
    }
}

private struct Duel20VariantRow: View {
    let item: DuelWarriorVariantOption
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.nameZh) · \(item.stanceZh)")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text(item.specialtyZh)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(isSelected ? "当前启用" : "选用")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isSelected ? .black : .white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.orange : Color.white.opacity(0.14), in: Capsule())
            }
            .padding(10)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

private struct Duel20GhostSection: View {
    @Binding var importText: String
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的端侧武魂真身码：\(store.ghostShareToken)")
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(.cyan)
            Text("系统在对局中自动采样你的立回距离、迎刃识破频率、上下段择与版边破势习惯，生成 30-bit 轻量武魂权重。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            HStack {
                TextField("输入好友武魂码 (如 BR2-1A96A59E)", text: $importText)
                    .textFieldStyle(.roundedBorder)
                Button("载入") {
                    _ = store.importGhostShareToken(importText)
                }
                .buttonStyle(.borderedProminent)
            }
            Button {
                store.ghostChallengeEnabled = true
                onLaunch()
            } label: {
                Text("立即挑战当前武魂真身")
                    .font(.system(size: 14, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.cyan, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
    }
}

private struct Duel20CupSection: View {
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("周末八人快闪武道杯 · 累计夺冠 \(store.cupChampionships) 次")
                .font(.system(size: 15, weight: .bold))
            Text("当前赛程：\(store.currentCupStageNameZh)（零属性加成 · 纯公平竞技）")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
            Button {
                store.isCupMatchActive = true
                store.ghostChallengeEnabled = true
                onLaunch()
            } label: {
                Text("开始本轮锦标赛对决")
                    .font(.system(size: 14, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.orange, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
    }
}

private struct Duel20ChroniclesSection: View {
    let onLaunch: () -> Void
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(DuelEsportsEcosystemStore.chronicleNodes) { node in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(node.titleZh)
                            .font(.system(size: 14, weight: .bold))
                        Text(node.modifierZh)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(store.clearedChronicleIds.contains(node.id) ? "重战" : "讨伐") {
                        store.selectedP2VariantCode = node.bossVariantCode
                        store.markChronicleCleared(node.id)
                        onLaunch()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.8), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
    }
}

private struct Duel20ForgeSection: View {
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("100% 公平竞技承诺：所有锻造外观仅改变钢纹、铭文、刀光与识破音色，绝不附加任何攻击或血量属性。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Picker("钢纹材质", selection: $store.forgeLoadout.steelPatternIdx) {
                ForEach(0..<DuelBladeForgeLoadout.steelNames.count, id: \.self) { i in
                    Text(DuelBladeForgeLoadout.steelNames[i]).tag(i)
                }
            }
            Picker("刀锷铭文", selection: $store.forgeLoadout.tsubaMottoIdx) {
                ForEach(0..<DuelBladeForgeLoadout.mottoNames.count, id: \.self) { i in
                    Text(DuelBladeForgeLoadout.mottoNames[i]).tag(i)
                }
            }
            Picker("水墨刀光", selection: $store.forgeLoadout.bladeTrailIdx) {
                ForEach(0..<DuelBladeForgeLoadout.trailNames.count, id: \.self) { i in
                    Text(DuelBladeForgeLoadout.trailNames[i]).tag(i)
                }
            }
            Picker("识破音色", selection: $store.forgeLoadout.parryChimeIdx) {
                ForEach(0..<DuelBladeForgeLoadout.chimeNames.count, id: \.self) { i in
                    Text(DuelBladeForgeLoadout.chimeNames[i]).tag(i)
                }
            }
        }
        .padding(14)
    }
}
#endif
