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
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                stancePill(option: pair.0, labelPrefix: "壹式", active: !isStanceB)
                stancePill(option: pair.1, labelPrefix: "贰式", active: isStanceB)
            }
            forgeRankBadgeButton
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .background(obsidian.opacity(0.54), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(gold.opacity(0.28), lineWidth: 0.8))
    }

    private func stancePill(option: DuelWarriorVariantOption, labelPrefix: String, active: Bool) -> some View {
        let fg: Color = active ? .black : Color.white.opacity(0.84)
        let bg: Color = active ? gold : Color.white.opacity(0.06)
        return Button {
            store.applyP1Warrior(option)
            onSyncLobbyHero(Self.slotToHero(option.baseHeroSlot))
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.75)
        } label: {
            Text("\(labelPrefix)·\(option.stanceZh)")
                .font(.system(size: 10, weight: .heavy, design: .serif))
                .foregroundStyle(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .padding(.vertical, 4.5)
                .background(bg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(active ? gold : gold.opacity(0.22), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
    }

    private var forgeRankBadgeButton: some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.7)
            showingHub = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(gold)
                Text("锻造 · \(store.rankTitleZh)")
                    .font(.system(size: 10, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.96, green: 0.90, blue: 0.76))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if claimableBountyCount > 0 {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.36, blue: 0.28))
                        .frame(width: 6, height: 6)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(gold.opacity(0.75))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(gold.opacity(0.38), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }

    private var zenPrimaryActionDock: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                Button {
                    DuelHapticsEngine.shared.play(.uiTick, intensity: 0.78)
                    NotificationCenter.default.post(name: Notification.Name("br20.openAsyncDojo"), object: nil)
                } label: {
                    Text("剑魂踢馆")
                        .font(.system(size: 10.5, weight: .black, design: .serif))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            LinearGradient(colors: [cinnabar.opacity(0.94), Color(red: 0.34, green: 0.08, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(gold.opacity(0.68), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开剑魂道场异步踢馆与武馆心法")

                Button(action: onStartSolo8Warriors) {
                    Text("宗师选将")
                        .font(.system(size: 10.5, weight: .black, design: .serif))
                        .lineLimit(1)
                        .foregroundStyle(Color(red: 0.98, green: 0.93, blue: 0.82))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(obsidian.opacity(0.84), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(gold.opacity(0.48), lineWidth: 0.85))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开宗师选将")

                Button(action: onStartCouch2P) {
                    Text("同屏2P")
                        .font(.system(size: 10.5, weight: .black, design: .serif))
                        .lineLimit(1)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(gold.opacity(0.92), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("开启双人同屏对战")
            }

            HStack(spacing: 5) {
                Button(action: onStartRemoteQuick) {
                    Text("排位匹配")
                        .font(.system(size: 10.5, weight: .heavy, design: .serif))
                        .lineLimit(1)
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(obsidian.opacity(0.76), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(gold.opacity(0.42), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(remoteService.isSearching)

                Button(action: onStartRemoteInvite) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(gold)
                        .frame(width: 34, height: 28)
                        .background(obsidian.opacity(0.76), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(gold.opacity(0.42), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("好友联机约战")
            }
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
            if p2ControlMode == 1 && connectedGamepadCount == 0 {
                HStack(spacing: 6) {
                    Button { show2PTouchDeck.toggle() } label: {
                        Text(show2PTouchDeck ? "收起2P" : "2P触控")
                            .font(.system(size: 9.5, weight: .heavy, design: .serif))
                            .foregroundStyle(jade).padding(.horizontal, 7).padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(jade.opacity(0.55), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            if p2ControlMode == 1 && connectedGamepadCount == 0 && show2PTouchDeck {
                HStack(spacing: 4) {
                    Text("2P \(p2Opt.nameZh)").font(.system(size: 9.5, weight: .black, design: .serif)).foregroundStyle(jade)
                    p2HoldBtn("←", onPress: { onSendP2Action(-1, false, false, false, false) }, onRelease: { onSendP2Action(0, false, false, false, false) })
                    p2HoldBtn("→", onPress: { onSendP2Action(1, false, false, false, false) }, onRelease: { onSendP2Action(0, false, false, false, false) })
                    p2HoldBtn("斩", onPress: { onSendP2Action(0, true, false, false, false) }, onRelease: { onSendP2Action(0, false, false, false, false) })
                    p2HoldBtn("破", onPress: { onSendP2Action(0, false, true, false, false) }, onRelease: { onSendP2Action(0, false, false, false, false) })
                    p2HoldBtn("技", onPress: { onSendP2Action(0, false, false, false, true) }, onRelease: { onSendP2Action(0, false, false, false, false) })
                    p2HoldBtn("防", onPress: { onSendP2Action(0, false, false, true, false) }, onRelease: { onSendP2Action(0, false, false, false, false) })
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
    private func p2HoldBtn(_ label: String, onPress: @escaping () -> Void, onRelease: @escaping () -> Void) -> some View {
        Text(label).font(.system(size: 11, weight: .black)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(jade.opacity(0.28), in: Capsule())
            .overlay(Capsule().stroke(jade.opacity(0.60), lineWidth: 0.75))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in onPress() }
                    .onEnded { _ in onRelease() }
            )
    }
    private func p2DeckBtn(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .black)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(jade.opacity(0.28), in: Capsule())
                .overlay(Capsule().stroke(jade.opacity(0.60), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}
#endif
