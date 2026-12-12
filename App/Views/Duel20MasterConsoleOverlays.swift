import Foundation
#if canImport(SwiftUI)
import SwiftUI
#if canImport(GameController)
import GameController
#endif
struct Duel20LobbyMasterConsoleBar: View {
    let onSyncLobbyHero: (DuelGame.Hero) -> Void
    let onStart20Bout: () -> Void
    let onStartCouch2P: () -> Void
    let onStartSolo8Warriors: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void
    @State private var showingHub = false
    @State private var pendingHubLaunch = false
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    @ObservedObject private var controlPrefs = DuelControlPreferences.shared
    @ObservedObject private var remoteService = DuelRemoteOnlineService.shared
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)
    private let cinnabar = Color(red: 0.68, green: 0.16, blue: 0.14)
    private var claimableBountyCount: Int {
        store.bounties.filter { !$0.claimed && $0.progress >= $0.targetCount }.count
    }
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Button {
                    showingHub = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "seal.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(gold)
                        Text("\(store.rankTitleZh) \(store.rankPointsLP)LP · 玄铁\(store.forgeIngots)")
                            .font(.system(size: 10.5, weight: .black, design: .serif))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if claimableBountyCount > 0 {
                            Text("赏\(claimableBountyCount)")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(gold, in: Capsule())
                        }
                    }
                    .foregroundStyle(Color(red: 0.97, green: 0.92, blue: 0.80))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6.5)
                    .padding(.horizontal, 8)
                    .background(
                        LinearGradient(colors: [cinnabar.opacity(0.92), Color(red: 0.22, green: 0.07, blue: 0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.60), lineWidth: 0.95))
                }
                .buttonStyle(.plain)
                Button {
                    controlPrefs.controlStyle = (controlPrefs.controlStyle == .modern) ? .classic : .modern
                    DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.7)
                } label: {
                    Text(controlPrefs.controlStyle == .modern ? "M 现代一键" : "C 经典搓招")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .foregroundStyle(controlPrefs.controlStyle == .modern ? .black : gold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6.5)
                        .background(
                            controlPrefs.controlStyle == .modern ? gold : Color.black.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.50), lineWidth: 0.85))
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 5) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(0..<8, id: \.self) { bIdx in
                            let baseOpt = DuelEsportsEcosystemStore.warriorOption(forId: bIdx * 2)
                            let selected = (store.selectedP1WarriorId / 2) == bIdx
                            Button {
                                let curStance = store.selectedP1WarriorId % 2
                                let nextOpt = DuelEsportsEcosystemStore.warriorOption(forId: bIdx * 2 + curStance)
                                store.applyP1Warrior(nextOpt)
                                onSyncLobbyHero(Self.slotToHero(nextOpt.baseHeroSlot))
                                DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.7)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(baseOpt.sealChar)
                                        .font(.system(size: 10, weight: .black, design: .serif))
                                        .foregroundStyle(selected ? .black : gold)
                                        .frame(width: 16, height: 16)
                                        .background(selected ? gold : Color.black.opacity(0.55), in: Circle())
                                    Text(baseOpt.nameZh)
                                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                                        .foregroundStyle(selected ? .white : Color.white.opacity(0.75))
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4.5)
                                .background(selected ? cinnabar.opacity(0.85) : Color.white.opacity(0.06), in: Capsule())
                                .overlay(Capsule().stroke(selected ? gold : Color.white.opacity(0.14), lineWidth: selected ? 1.1 : 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 6) {
                    let bIdx = store.selectedP1WarriorId / 2
                    let opt0 = DuelEsportsEcosystemStore.warriorOption(forId: bIdx * 2)
                    let opt1 = DuelEsportsEcosystemStore.warriorOption(forId: bIdx * 2 + 1)
                    let isStance0 = (store.selectedP1WarriorId % 2) == 0
                    Button {
                        store.applyP1Warrior(opt0)
                        onSyncLobbyHero(Self.slotToHero(opt0.baseHeroSlot))
                    } label: {
                        Text("流派壹·\(opt0.stanceZh)")
                            .font(.system(size: 10, weight: .heavy, design: .serif))
                            .foregroundStyle(isStance0 ? .black : Color.white.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .background(isStance0 ? gold : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.applyP1Warrior(opt1)
                        onSyncLobbyHero(Self.slotToHero(opt1.baseHeroSlot))
                    } label: {
                        Text("流派贰·\(opt1.stanceZh)")
                            .font(.system(size: 10, weight: .heavy, design: .serif))
                            .foregroundStyle(!isStance0 ? .black : Color.white.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4.5)
                            .background(!isStance0 ? gold : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .background(Color.black.opacity(0.50), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(gold.opacity(0.28), lineWidth: 0.75))
            HStack(spacing: 6) {
                Button(action: onStartCouch2P) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.2.fill").font(.system(size: 10.5, weight: .bold))
                        Text("双人同屏·分席选人").font(.system(size: 11, weight: .black, design: .serif)).lineLimit(1)
                    }
                    .foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 7.5)
                    .background(gold, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                Button(action: onStartSolo8Warriors) {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.shield.fill").font(.system(size: 10.5, weight: .bold))
                        Text("八武者·选角决战").font(.system(size: 11, weight: .black, design: .serif)).lineLimit(1)
                    }
                    .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 7.5)
                    .background(cinnabar.opacity(0.92), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.6), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                Button(action: onStartRemoteQuick) {
                    Text("全球排位选人")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 6.5)
                        .background(Color(red: 0.12, green: 0.36, blue: 0.54).opacity(0.90), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.cyan.opacity(0.45), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(remoteService.isSearching)
                Button(action: onStartRemoteInvite) {
                    Text("好友联机约战")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 6.5)
                        .background(Color(red: 0.16, green: 0.44, blue: 0.36).opacity(0.90), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.38), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                Button {
                    showingHub = true
                } label: {
                    Text("悬赏·锻造坊")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .foregroundStyle(gold).padding(.horizontal, 9).padding(.vertical, 6.5)
                        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(gold.opacity(0.45), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showingHub, onDismiss: {
            if pendingHubLaunch {
                pendingHubLaunch = false
                onStart20Bout()
            }
        }) {
            DuelNextGen20HubSheet(onLaunchBout: {
                let opt = DuelEsportsEcosystemStore.warriorOption(forId: store.selectedP1WarriorId)
                onSyncLobbyHero(Self.slotToHero(opt.baseHeroSlot))
                pendingHubLaunch = true
                showingHub = false
            })
        }
    }
    private static func slotToHero(_ slot: Int) -> DuelGame.Hero {
        switch slot {
        case 0: return .wuYong
        case 1: return .gale
        case 2: return .ember
        default: return .liu
        }
    }
}
struct DuelLiveTouchStanceAnd2PPalette: View {
    let p1OptionId: Int
    let p2OptionId: Int
    let p2ControlMode: Int
    let p1GuardMeter: Int
    let onStanceMorphP1: () -> Void
    let onStanceMorphP2: () -> Void
    let onTakeover10s: () -> Void
    let onSendP2Action: (_ moveX: Int, _ weapon: Bool, _ heavy: Bool, _ guardHeld: Bool, _ special: Bool) -> Void
    @State private var show2PTouchDeck: Bool = true
    private let gold = Color(red: 0.93, green: 0.78, blue: 0.40)
    private let cinnabar = Color(red: 0.78, green: 0.20, blue: 0.16)
    private let jade = Color(red: 0.20, green: 0.78, blue: 0.92)
    private var p1Opt: DuelWarriorVariantOption { DuelEsportsEcosystemStore.warriorOption(forId: p1OptionId) }
    private var p2Opt: DuelWarriorVariantOption { DuelEsportsEcosystemStore.warriorOption(forId: p2OptionId) }
    private var connectedGamepadCount: Int {
        #if canImport(GameController)
        return GCController.controllers().filter { $0.extendedGamepad != nil }.count
        #else
        return 0
        #endif
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    DuelBladeHapticsEngine.shared.playForUnityStyle(style: 2, intensity: 0.92)
                    onStanceMorphP1()
                } label: {
                    HStack(spacing: 5) {
                        Text(p1Opt.sealChar)
                            .font(.system(size: 11, weight: .black, design: .serif))
                            .foregroundStyle(.black).frame(width: 18, height: 18)
                            .background(gold, in: Circle())
                        Text("流派变招+3F · \(p1Opt.stanceZh)")
                            .font(.system(size: 11, weight: .black, design: .serif))
                            .foregroundStyle(p1GuardMeter >= 200 ? .white : Color.white.opacity(0.55))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(LinearGradient(colors: [cinnabar.opacity(0.92), Color(red: 0.26, green: 0.08, blue: 0.08)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    .overlay(Capsule().stroke(gold, lineWidth: 1.15))
                }
                .buttonStyle(.plain)
                Button(action: onTakeover10s) {
                    Text("10s残局接管")
                        .font(.system(size: 10, weight: .heavy, design: .serif))
                        .foregroundStyle(jade).padding(.horizontal, 8).padding(.vertical, 4.5)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .overlay(Capsule().stroke(jade.opacity(0.55), lineWidth: 0.85))
                }
                .buttonStyle(.plain)
                if p2ControlMode == 1 && connectedGamepadCount == 0 {
                    Spacer()
                    Button { show2PTouchDeck.toggle() } label: {
                        Text(show2PTouchDeck ? "收起2P触控" : "展开2P同屏触控")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(jade).padding(.horizontal, 8).padding(.vertical, 4.5)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay(Capsule().stroke(jade.opacity(0.6), lineWidth: 0.85))
                    }
                    .buttonStyle(.plain)
                }
            }
            if p2ControlMode == 1 && connectedGamepadCount == 0 && show2PTouchDeck {
                HStack {
                    Spacer()
                    HStack(spacing: 5) {
                        Text("2P \(p2Opt.nameZh)").font(.system(size: 10, weight: .black, design: .serif)).foregroundStyle(jade)
                        p2DeckBtn("←") { onSendP2Action(-1, false, false, false, false) }
                        p2DeckBtn("→") { onSendP2Action(1, false, false, false, false) }
                        p2DeckBtn("轻斩") { onSendP2Action(0, true, false, false, false) }
                        p2DeckBtn("重破") { onSendP2Action(0, false, true, false, false) }
                        p2DeckBtn("SP技") { onSendP2Action(0, false, false, false, true) }
                        p2DeckBtn("防") { onSendP2Action(0, false, false, true, false) }
                        p2DeckBtn("变招") {
                            DuelBladeHapticsEngine.shared.playForUnityStyle(style: 2, intensity: 0.85)
                            onStanceMorphP2()
                        }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color(red: 0.04, green: 0.08, blue: 0.12).opacity(0.86), in: Capsule())
                    .overlay(Capsule().stroke(jade.opacity(0.70), lineWidth: 1.0))
                }
            }
        }
    }
    private func p2DeckBtn(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 10.5, weight: .black)).foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 4.5)
                .background(jade.opacity(0.28), in: Capsule())
                .overlay(Capsule().stroke(jade.opacity(0.65), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}
#endif
