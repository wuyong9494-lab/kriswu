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

    private let gold = Color(red: 0.90, green: 0.76, blue: 0.44)
    private let cinnabar = Color(red: 0.72, green: 0.18, blue: 0.15)
    private let obsidian = Color(red: 0.06, green: 0.07, blue: 0.10)

    /// Route-A 4 High-Detail Original Masters (indices in allWarriorVariants: 0, 4, 8, 12)
    private static let masterBaseIds: [Int] = [0, 4, 8, 12]

    private var claimableBountyCount: Int {
        store.bounties.filter { !$0.claimed && $0.progress >= $0.targetCount }.count
    }

    private var activeMasterSlot: Int {
        DuelEsportsEcosystemStore.warriorOption(forId: store.selectedP1WarriorId).baseHeroSlot
    }

    private var activeStancePair: (DuelWarriorVariantOption, DuelWarriorVariantOption) {
        let baseId = Self.masterBaseIds[max(0, min(3, activeMasterSlot))]
        return (
            DuelEsportsEcosystemStore.warriorOption(forId: baseId),
            DuelEsportsEcosystemStore.warriorOption(forId: baseId + 1)
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            zenMasterAndStanceStrip
            zenPrimaryActionDock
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

    private var zenMasterAndStanceStrip: some View {
        let pair = activeStancePair
        let isStanceB = (store.selectedP1WarriorId % 2) == 1
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { slot in
                    masterChip(slot: slot)
                }
                Spacer(minLength: 2)
                forgeRankBadgeButton
            }
            HStack(spacing: 6) {
                stancePill(option: pair.0, labelPrefix: "壹式", active: !isStanceB)
                stancePill(option: pair.1, labelPrefix: "贰式", active: isStanceB)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(obsidian.opacity(0.68), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(gold.opacity(0.32), lineWidth: 0.8))
    }

    private func masterChip(slot: Int) -> some View {
        let baseId = Self.masterBaseIds[slot]
        let baseOpt = DuelEsportsEcosystemStore.warriorOption(forId: baseId)
        let selected = activeMasterSlot == slot
        let fg: Color = selected ? .white : Color.white.opacity(0.72)
        let bg: Color = selected ? cinnabar.opacity(0.88) : Color.white.opacity(0.06)
        let border: Color = selected ? gold : Color.white.opacity(0.14)
        return Button {
            let curStance = store.selectedP1WarriorId % 2
            let nextOpt = DuelEsportsEcosystemStore.warriorOption(forId: baseId + curStance)
            store.applyP1Warrior(nextOpt)
            onSyncLobbyHero(Self.slotToHero(slot))
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.72)
        } label: {
            HStack(spacing: 4) {
                Text(baseOpt.sealChar)
                    .font(.system(size: 10, weight: .black, design: .serif))
                    .foregroundStyle(selected ? .black : gold)
                    .frame(width: 17, height: 17)
                    .background(selected ? gold : Color.black.opacity(0.55), in: Circle())
                Text(baseOpt.nameZh)
                    .font(.system(size: 11, weight: .heavy, design: .serif))
                    .foregroundStyle(fg)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(bg, in: Capsule())
            .overlay(Capsule().stroke(border, lineWidth: selected ? 1.1 : 0.6))
        }
        .buttonStyle(.plain)
    }

    private func stancePill(option: DuelWarriorVariantOption, labelPrefix: String, active: Bool) -> some View {
        let fg: Color = active ? .black : Color.white.opacity(0.82)
        let bg: Color = active ? gold : Color.white.opacity(0.07)
        return Button {
            store.applyP1Warrior(option)
            onSyncLobbyHero(Self.slotToHero(option.baseHeroSlot))
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.75)
        } label: {
            Text("\(labelPrefix) · \(option.stanceZh)")
                .font(.system(size: 10.5, weight: .heavy, design: .serif))
                .foregroundStyle(fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(bg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var forgeRankBadgeButton: some View {
        Button {
            showingHub = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(gold)
                Text("锻造 · \(store.rankTitleZh)")
                    .font(.system(size: 10, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.96, green: 0.90, blue: 0.76))
                    .lineLimit(1)
                if claimableBountyCount > 0 {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.36, blue: 0.28))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.60), in: Capsule())
            .overlay(Capsule().stroke(gold.opacity(0.50), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private var zenPrimaryActionDock: some View {
        HStack(spacing: 7) {
            Button(action: onStartSolo8Warriors) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.shield.fill").font(.system(size: 11, weight: .bold))
                    Text("演武 · 宗师选将").font(.system(size: 11.5, weight: .black, design: .serif)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(
                    LinearGradient(colors: [cinnabar.opacity(0.95), Color(red: 0.34, green: 0.08, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(gold.opacity(0.65), lineWidth: 1.0))
            }
            .buttonStyle(.plain)

            Button(action: onStartCouch2P) {
                HStack(spacing: 4) {
                    Image(systemName: "person.2.fill").font(.system(size: 10.5, weight: .bold))
                    Text("双人同屏").font(.system(size: 11, weight: .black, design: .serif)).lineLimit(1)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 8.5)
                .background(gold, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            Button(action: onStartRemoteQuick) {
                HStack(spacing: 4) {
                    Image(systemName: "globe.asia.australia.fill").font(.system(size: 10.5, weight: .bold))
                    Text("排位").font(.system(size: 11, weight: .heavy, design: .serif)).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 8.5)
                .background(Color(red: 0.12, green: 0.30, blue: 0.44).opacity(0.92), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.cyan.opacity(0.42), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .disabled(remoteService.isSearching)

            Button(action: onStartRemoteInvite) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(gold)
                    .frame(width: 34, height: 32)
                    .background(obsidian.opacity(0.80), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(gold.opacity(0.42), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("好友联机约战")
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    DuelHapticsEngine.shared.play(.chargeLock, intensity: 0.88)
                    onStanceMorphP1()
                } label: {
                    HStack(spacing: 4) {
                        Text(p1Opt.sealChar)
                            .font(.system(size: 10, weight: .black, design: .serif))
                            .foregroundStyle(.black).frame(width: 16, height: 16)
                            .background(gold, in: Circle())
                        Text(p1Opt.stanceZh)
                            .font(.system(size: 10, weight: .heavy, design: .serif))
                            .foregroundStyle(p1GuardMeter >= 200 ? .white : Color.white.opacity(0.50))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(LinearGradient(colors: [cinnabar.opacity(0.86), Color(red: 0.22, green: 0.07, blue: 0.08)], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    .overlay(Capsule().stroke(gold.opacity(0.80), lineWidth: 0.95))
                }
                .buttonStyle(.plain)
                if p2ControlMode == 1 && connectedGamepadCount == 0 {
                    Button { show2PTouchDeck.toggle() } label: {
                        Text(show2PTouchDeck ? "收起2P" : "2P触控")
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundStyle(jade).padding(.horizontal, 7).padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay(Capsule().stroke(jade.opacity(0.55), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            if p2ControlMode == 1 && connectedGamepadCount == 0 && show2PTouchDeck {
                HStack(spacing: 4) {
                    Text("2P \(p2Opt.nameZh)").font(.system(size: 9.5, weight: .black, design: .serif)).foregroundStyle(jade)
                    p2DeckBtn("←") { onSendP2Action(-1, false, false, false, false) }
                    p2DeckBtn("→") { onSendP2Action(1, false, false, false, false) }
                    p2DeckBtn("斩") { onSendP2Action(0, true, false, false, false) }
                    p2DeckBtn("破") { onSendP2Action(0, false, true, false, false) }
                    p2DeckBtn("技") { onSendP2Action(0, false, false, false, true) }
                    p2DeckBtn("防") { onSendP2Action(0, false, false, true, false) }
                    p2DeckBtn("变") {
                        DuelHapticsEngine.shared.play(.chargeLock, intensity: 0.80)
                        onStanceMorphP2()
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color(red: 0.04, green: 0.08, blue: 0.12).opacity(0.84), in: Capsule())
                .overlay(Capsule().stroke(jade.opacity(0.65), lineWidth: 0.9))
            }
        }
    }
    private func p2DeckBtn(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 10, weight: .black)).foregroundStyle(.white)
                .padding(.horizontal, 6.5).padding(.vertical, 4)
                .background(jade.opacity(0.28), in: Capsule())
                .overlay(Capsule().stroke(jade.opacity(0.60), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}
#endif
