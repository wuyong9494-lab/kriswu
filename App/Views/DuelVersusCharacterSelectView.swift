import Foundation
#if canImport(SwiftUI)
import SwiftUI
#if canImport(GameController)
import GameController
#endif
enum DuelVersusLobbyEntryKind: Identifiable, Equatable, Sendable {
    case couchTwoPlayer
    case soloEightWarriors
    case remoteQuickMatch
    case remoteFriendInvite
    var id: String {
        switch self {
        case .couchTwoPlayer: return "couch2p"
        case .soloEightWarriors: return "solo8w"
        case .remoteQuickMatch: return "remoteQuick"
        case .remoteFriendInvite: return "remoteInvite"
        }
    }
}
struct DuelVersusLaunchSelection: Equatable, Sendable {
    let p1Hero: DuelGame.Hero
    let p2Hero: DuelGame.Hero
    let p1WarriorOptionId: Int
    let p2WarriorOptionId: Int
    let p1ModernControls: Bool
    let p2ModernControls: Bool
    let stageTheme: DuelStageTheme
    let roundsToWin: Int
    let isSoloVsAI: Bool
}
struct DuelVersusCharacterSelectView: View {
    let entryKind: DuelVersusLobbyEntryKind
    let initialP1Hero: DuelGame.Hero
    let initialP2Hero: DuelGame.Hero
    let initialStage: DuelStageTheme
    let onCancel: () -> Void
    let onConfirmMatch: (DuelVersusLaunchSelection) -> Void
    let onStartRemoteSearch: (DuelVersusLaunchSelection, Bool) -> Void
    var onOpenClassicRoom: (() -> Void)? = nil
    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    @ObservedObject private var controlPrefs = DuelControlPreferences.shared
    @ObservedObject private var remoteService = DuelRemoteOnlineService.shared
    @State private var activeMode: DuelVersusLobbyEntryKind = .couchTwoPlayer
    @State private var p1BaseIndex: Int = 0
    @State private var p1StanceBit: Int = 0
    @State private var p2BaseIndex: Int = 3
    @State private var p2StanceBit: Int = 0
    @State private var p1Ready: Bool = false
    @State private var p2Ready: Bool = false
    @State private var stageIndex: Int = 0
    @State private var roundsToWin: Int = 2
    @State private var showingVsCurtain: Bool = false
    @State private var vsCountdownTicks: Int = 0
    @State private var pendingLaunch: DuelVersusLaunchSelection? = nil
    @State private var connectedPadSummary: String = "双席分屏触控选人 · 蓝牙手柄即插即用"
    @State private var pad0PrevDir: Int = 0
    @State private var pad0PrevBtns: Int = 0
    @State private var pad1PrevDir: Int = 0
    @State private var pad1PrevBtns: Int = 0
    private let pollTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private static let stageThemes: [DuelStageTheme] = [.sanctuary, .bambooShrine, .crimsonCliff, .frostBridge]
    private static let stageNamesZh: [String] = ["天守圣殿", "暮霭竹林祠", "赤裂断崖", "霜月断桥"]
    private var p1OptionId: Int { max(0, min(15, p1BaseIndex * 2 + p1StanceBit)) }
    private var p2OptionId: Int { max(0, min(15, p2BaseIndex * 2 + p2StanceBit)) }
    private var p1Option: DuelWarriorVariantOption { DuelEsportsEcosystemStore.warriorOption(forId: p1OptionId) }
    private var p2Option: DuelWarriorVariantOption { DuelEsportsEcosystemStore.warriorOption(forId: p2OptionId) }
    private var isRemoteMode: Bool { activeMode == .remoteQuickMatch || activeMode == .remoteFriendInvite }
    var body: some View {
        ZStack {
            DuelObsidianArenaBackdrop()
            VStack(spacing: 8) {
                DuelVersusSelectTopHeader(
                    activeMode: activeMode,
                    padSummary: connectedPadSummary,
                    hasClassicRoomEntry: onOpenClassicRoom != nil,
                    onSelectMode: { newMode in
                        if isRemoteMode && newMode != activeMode {
                            remoteService.disconnect()
                        }
                        p1Ready = false
                        p2Ready = (newMode == .soloEightWarriors)
                        activeMode = newMode
                    },
                    onOpenClassicRoom: {
                        store.applyP1Warrior(p1Option)
                        store.applyP2Warrior(p2Option)
                        if isRemoteMode { remoteService.disconnect() }
                        onOpenClassicRoom?()
                    },
                    onCancel: {
                        if isRemoteMode {
                            remoteService.disconnect()
                        }
                        onCancel()
                    }
                )
                if !isRemoteMode {
                    HStack(spacing: 12) {
                        DuelPlayerSeatSelectColumn(
                            seatIndex: 0,
                            seatHeaderLabel: "1P 主席 · 朱砂金印",
                            accentColor: Color(red: 0.84, green: 0.24, blue: 0.20),
                            goldColor: Color(red: 0.90, green: 0.75, blue: 0.40),
                            selectedBaseIndex: $p1BaseIndex,
                            selectedStanceBit: $p1StanceBit,
                            isReady: $p1Ready,
                            isModern: controlPrefs.controlStyle == .modern,
                            onToggleModern: {
                                controlPrefs.toggleControlStyle(forSeat: 0)
                                DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.7)
                            },
                            onLockChanged: {
                                store.applyP1Warrior(p1Option)
                                checkSeatsReadyToLaunch()
                            }
                        )
                        DuelPlayerSeatSelectColumn(
                            seatIndex: 1,
                            seatHeaderLabel: activeMode == .soloEightWarriors ? "对手 AI · 宿敌武者与流派" : "2P 副席 · 苍玉寒铁",
                            accentColor: Color(red: 0.16, green: 0.66, blue: 0.84),
                            goldColor: Color(red: 0.56, green: 0.86, blue: 0.98),
                            selectedBaseIndex: $p2BaseIndex,
                            selectedStanceBit: $p2StanceBit,
                            isReady: $p2Ready,
                            isModern: controlPrefs.p2ControlStyle == .modern,
                            isAiOpponentSeat: activeMode == .soloEightWarriors,
                            ghostEnabled: store.ghostChallengeEnabled,
                            onToggleGhost: {
                                store.ghostChallengeEnabled.toggle()
                            },
                            onToggleModern: {
                                controlPrefs.toggleControlStyle(forSeat: 1)
                                DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.7)
                            },
                            onLockChanged: {
                                store.applyP2Warrior(p2Option)
                                checkSeatsReadyToLaunch()
                            }
                        )
                    }
                } else {
                    HStack(spacing: 12) {
                        DuelPlayerSeatSelectColumn(
                            seatIndex: 0,
                            seatHeaderLabel: "本机出战席 · 朱砂金印",
                            accentColor: Color(red: 0.84, green: 0.24, blue: 0.20),
                            goldColor: Color(red: 0.90, green: 0.75, blue: 0.40),
                            selectedBaseIndex: $p1BaseIndex,
                            selectedStanceBit: $p1StanceBit,
                            isReady: $p1Ready,
                            isModern: controlPrefs.controlStyle == .modern,
                            onToggleModern: {
                                controlPrefs.toggleControlStyle(forSeat: 0)
                            },
                            onLockChanged: {
                                store.applyP1Warrior(p1Option)
                            }
                        )
                        DuelRemoteMatchmakingChamberCard(
                            statusText: remoteService.statusText,
                            isSearching: remoteService.isSearching,
                            isConnected: remoteService.isConnected,
                            pingMs: remoteService.pingMs,
                            remoteName: remoteService.remotePlayerName,
                            onQuickMatch: { triggerRemoteAction(invite: false) },
                            onInviteFriend: { triggerRemoteAction(invite: true) },
                            onSwitchToClassicRoom: onOpenClassicRoom == nil ? nil : {
                                store.applyP1Warrior(p1Option)
                                remoteService.disconnect()
                                onOpenClassicRoom?()
                            },
                            onCancelSearch: { remoteService.disconnect() }
                        )
                    }
                }
                DuelVersusStageAndRulesBar(
                    stageNames: Self.stageNamesZh,
                    stageIndex: $stageIndex,
                    roundsToWin: $roundsToWin,
                    isLocalBoutMode: !isRemoteMode,
                    isSoloMode: activeMode == .soloEightWarriors,
                    bothLocked: p1Ready && p2Ready,
                    onImmediateLaunch: {
                        p1Ready = true
                        p2Ready = true
                        triggerCountdownAndLaunch()
                    }
                )
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            if showingVsCurtain {
                DuelCeremonialVsCurtain(
                    p1Option: p1Option,
                    p2Option: p2Option,
                    p1Modern: controlPrefs.controlStyle == .modern,
                    p2Modern: controlPrefs.p2ControlStyle == .modern,
                    isSoloVsAI: activeMode == .soloEightWarriors,
                    stageName: Self.stageNamesZh[stageIndex]
                ).transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            activeMode = entryKind
            initializeFromCurrentPrefs()
            if entryKind == .soloEightWarriors {
                p2Ready = true
            }
        }
        .onReceive(pollTimer) { _ in
            if vsCountdownTicks > 0 {
                vsCountdownTicks -= 1
                if vsCountdownTicks == 0, let sel = pendingLaunch {
                    pendingLaunch = nil
                    onConfirmMatch(sel)
                }
                return
            }
            pollConnectedGamepads()
        }
    }
    private func initializeFromCurrentPrefs() {
        p1BaseIndex = max(0, min(7, store.selectedP1WarriorId / 2))
        p1StanceBit = store.selectedP1WarriorId % 2
        let savedP2 = store.selectedP2WarriorId
        if savedP2 == store.selectedP1WarriorId {
            p2BaseIndex = (p1BaseIndex + 3) % 8
            p2StanceBit = 0
        } else {
            p2BaseIndex = max(0, min(7, savedP2 / 2))
            p2StanceBit = savedP2 % 2
        }
        if let sIdx = Self.stageThemes.firstIndex(of: initialStage) {
            stageIndex = sIdx
        }
    }
    private func checkSeatsReadyToLaunch() {
        guard !isRemoteMode, !showingVsCurtain else { return }
        if activeMode == .soloEightWarriors && p1Ready {
            p2Ready = true
            triggerCountdownAndLaunch()
        } else if activeMode == .couchTwoPlayer && p1Ready && p2Ready {
            triggerCountdownAndLaunch()
        }
    }
    private func triggerCountdownAndLaunch() {
        guard !showingVsCurtain else { return }
        store.applyP1Warrior(p1Option)
        store.applyP2Warrior(p2Option)
        DuelBladeHapticsEngine.shared.playForUnityStyle(style: 3, intensity: 1.0)
        withAnimation(.easeOut(duration: 0.18)) {
            showingVsCurtain = true
        }
        pendingLaunch = buildSelection()
        vsCountdownTicks = 14
    }
    private func triggerRemoteAction(invite: Bool) {
        store.applyP1Warrior(p1Option)
        store.applyP2Warrior(p2Option)
        DuelBladeHapticsEngine.shared.playForUnityStyle(style: 1, intensity: 0.95)
        onStartRemoteSearch(buildSelection(), invite)
    }
    private func buildSelection() -> DuelVersusLaunchSelection {
        DuelVersusLaunchSelection(
            p1Hero: Self.slotToHero(p1Option.baseHeroSlot),
            p2Hero: Self.slotToHero(p2Option.baseHeroSlot),
            p1WarriorOptionId: p1Option.id,
            p2WarriorOptionId: p2Option.id,
            p1ModernControls: controlPrefs.controlStyle == .modern,
            p2ModernControls: controlPrefs.p2ControlStyle == .modern,
            stageTheme: Self.stageThemes[max(0, min(Self.stageThemes.count - 1, stageIndex))],
            roundsToWin: roundsToWin,
            isSoloVsAI: activeMode == .soloEightWarriors
        )
    }
    static func slotToHero(_ slot: Int) -> DuelGame.Hero {
        switch slot {
        case 0: return .wuYong
        case 1: return .gale
        case 2: return .ember
        default: return .liu
        }
    }
    private func pollConnectedGamepads() {
        #if canImport(GameController)
        guard !showingVsCurtain else { return }
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
        if pads.count >= 2 {
            connectedPadSummary = "已连接 \(pads.count) 支手柄 · 1P(\(pads[0].vendorName ?? "手柄1")) vs 2P(\(pads[1].vendorName ?? "手柄2"))"
            driveSeatFromGamepad(pad: pads[0], seat: 0, prevDir: &pad0PrevDir, prevBtns: &pad0PrevBtns)
            if !isRemoteMode {
                driveSeatFromGamepad(pad: pads[1], seat: 1, prevDir: &pad1PrevDir, prevBtns: &pad1PrevBtns)
            }
        } else if pads.count == 1 {
            let name = pads[0].vendorName ?? "蓝牙手柄"
            if activeMode == .couchTwoPlayer {
                connectedPadSummary = "已连接 \(name) · 1P 触屏操控 + 2P 手柄独立操控"
                driveSeatFromGamepad(pad: pads[0], seat: 1, prevDir: &pad1PrevDir, prevBtns: &pad1PrevBtns)
            } else {
                connectedPadSummary = "已连接 \(name) · 手柄选人已激活"
                driveSeatFromGamepad(pad: pads[0], seat: 0, prevDir: &pad0PrevDir, prevBtns: &pad0PrevBtns)
            }
        } else {
            connectedPadSummary = activeMode == .couchTwoPlayer
                ? "同屏双席触控选人 · 战中支持同屏双触控或外接蓝牙手柄"
                : "八武者双流派战备台 · 支持触屏与蓝牙手柄"
        }
        #endif
    }
    #if canImport(GameController)
    private func driveSeatFromGamepad(pad: GCController, seat: Int, prevDir: inout Int, prevBtns: inout Int) {
        guard let gp = pad.extendedGamepad else { return }
        let rawX = gp.dpad.xAxis.value != 0 ? gp.dpad.xAxis.value : gp.leftThumbstick.xAxis.value
        let rawY = gp.dpad.yAxis.value != 0 ? gp.dpad.yAxis.value : gp.leftThumbstick.yAxis.value
        var dir = 0
        if rawX < -0.52 { dir = 1 }
        else if rawX > 0.52 { dir = 2 }
        else if rawY > 0.52 { dir = 3 }
        else if rawY < -0.52 { dir = 4 }
        var btns = 0
        if gp.buttonA.isPressed { btns |= 1 }
        if gp.buttonB.isPressed { btns |= 2 }
        if gp.buttonX.isPressed || gp.leftShoulder.isPressed { btns |= 4 }
        if gp.buttonY.isPressed || gp.rightShoulder.isPressed { btns |= 8 }
        let newDir = (dir != prevDir) ? dir : 0
        let risingBtns = btns & ~prevBtns
        prevDir = dir
        prevBtns = btns
        let locked = (seat == 0) ? p1Ready : p2Ready
        if (risingBtns & 2) != 0 && locked {
            if seat == 0 { p1Ready = false } else if activeMode != .soloEightWarriors { p2Ready = false }
            return
        }
        if (risingBtns & 1) != 0 && !locked {
            if seat == 0 {
                p1Ready = true
                store.applyP1Warrior(p1Option)
            } else {
                p2Ready = true
                store.applyP2Warrior(p2Option)
            }
            DuelBladeHapticsEngine.shared.playForUnityStyle(style: 3, intensity: 0.92)
            checkSeatsReadyToLaunch()
            return
        }
        guard !locked || (seat == 1 && activeMode == .soloEightWarriors) else { return }
        if newDir != 0 {
            var idx = (seat == 0) ? p1BaseIndex : p2BaseIndex
            switch newDir {
            case 1: idx = (idx + 7) % 8
            case 2: idx = (idx + 1) % 8
            case 3, 4: idx = (idx + 4) % 8
            default: break
            }
            if seat == 0 { p1BaseIndex = idx } else { p2BaseIndex = idx }
        }
        if (risingBtns & 4) != 0 {
            if seat == 0 { p1StanceBit = 1 - p1StanceBit } else { p2StanceBit = 1 - p2StanceBit }
        }
        if (risingBtns & 8) != 0 {
            controlPrefs.toggleControlStyle(forSeat: seat)
        }
    }
    #endif
}
private struct DuelObsidianArenaBackdrop: View {
    var body: some View {
        ZStack {
            Color(red: 0.032, green: 0.038, blue: 0.052).ignoresSafeArea()
            HStack(spacing: 0) {
                LinearGradient(colors: [Color(red: 0.46, green: 0.11, blue: 0.09).opacity(0.30), .clear], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.clear, Color(red: 0.08, green: 0.34, blue: 0.46).opacity(0.30)], startPoint: .leading, endPoint: .trailing)
            }
            .ignoresSafeArea()
        }
    }
}
private struct DuelVersusSelectTopHeader: View {
    let activeMode: DuelVersusLobbyEntryKind
    let padSummary: String
    let hasClassicRoomEntry: Bool
    let onSelectMode: (DuelVersusLobbyEntryKind) -> Void
    let onOpenClassicRoom: () -> Void
    let onCancel: () -> Void
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button(action: onCancel) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 11.5, weight: .bold))
                        Text("返回大厅").font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundStyle(gold).padding(.horizontal, 11).padding(.vertical, 5)
                    .background(Color.white.opacity(0.06), in: Capsule())
                    .overlay(Capsule().stroke(gold.opacity(0.38), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                Spacer()
                VStack(spacing: 1) {
                    Text("裂隙武录 · 八武者双流派分席选人台").font(.system(size: 15, weight: .black, design: .serif))
                        .foregroundStyle(Color(red: 0.97, green: 0.92, blue: 0.80))
                    Text(padSummary).font(.system(size: 10, weight: .medium)).foregroundStyle(Color.white.opacity(0.66))
                }
                Spacer()
                Text("手柄: 十字键选人 · X切流派 · Y切现代 · A锁定").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(gold.opacity(0.85))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.black.opacity(0.45), in: Capsule())
            }
            HStack(spacing: 8) {
                modeTabPill(title: "同屏双人分席", icon: "gamecontroller.fill", selected: activeMode == .couchTwoPlayer) {
                    onSelectMode(.couchTwoPlayer)
                }
                modeTabPill(title: "单人八武者对决", icon: "bolt.shield.fill", selected: activeMode == .soloEightWarriors) {
                    onSelectMode(.soloEightWarriors)
                }
                modeTabPill(title: "全球远程排位/好友", icon: "globe.asia.australia.fill", selected: activeMode == .remoteQuickMatch || activeMode == .remoteFriendInvite) {
                    onSelectMode(.remoteQuickMatch)
                }
                if hasClassicRoomEntry {
                    modeTabPill(title: "面对面局域网 / 房间号", icon: "antenna.radiowaves.left.and.right", selected: false) {
                        onOpenClassicRoom()
                    }
                }
            }
        }
    }
    private func modeTabPill(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 11, weight: .heavy, design: .serif)).lineLimit(1)
            }
            .foregroundStyle(selected ? .black : gold).frame(maxWidth: .infinity).padding(.vertical, 5.5)
            .background(selected ? gold : Color.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().stroke(gold.opacity(selected ? 0.95 : 0.35), lineWidth: 0.85))
        }
        .buttonStyle(.plain)
    }
}
private struct DuelPlayerSeatSelectColumn: View {
    let seatIndex: Int
    let seatHeaderLabel: String
    let accentColor: Color
    let goldColor: Color
    @Binding var selectedBaseIndex: Int
    @Binding var selectedStanceBit: Int
    @Binding var isReady: Bool
    let isModern: Bool
    var isAiOpponentSeat: Bool = false
    var ghostEnabled: Bool = false
    var onToggleGhost: (() -> Void)? = nil
    let onToggleModern: () -> Void
    let onLockChanged: () -> Void
    private static let warriorBaseIndices = Array(0..<8)
    private var activeOption: DuelWarriorVariantOption {
        DuelEsportsEcosystemStore.warriorOption(forId: max(0, min(15, selectedBaseIndex * 2 + selectedStanceBit)))
    }
    private var stance0Option: DuelWarriorVariantOption {
        DuelEsportsEcosystemStore.warriorOption(forId: max(0, min(15, selectedBaseIndex * 2)))
    }
    private var stance1Option: DuelWarriorVariantOption {
        DuelEsportsEcosystemStore.warriorOption(forId: max(0, min(15, selectedBaseIndex * 2 + 1)))
    }
    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                HStack(spacing: 6) {
                    Text(seatHeaderLabel).font(.system(size: 12, weight: .black, design: .serif)).foregroundStyle(goldColor)
                    if isReady && !isAiOpponentSeat {
                        Text("已锁定").font(.system(size: 9.5, weight: .black)).foregroundStyle(.black).padding(.horizontal, 6)
                            .padding(.vertical, 2).background(goldColor, in: Capsule())
                    }
                }
                Spacer()
                if isAiOpponentSeat, let toggleGhost = onToggleGhost {
                    Button(action: toggleGhost) {
                        Text(ghostEnabled ? "武魂克隆AI:开" : "标准宗师AI").font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(ghostEnabled ? .black : goldColor).padding(.horizontal, 8).padding(.vertical, 3.5)
                            .background(ghostEnabled ? goldColor : Color.white.opacity(0.08), in: Capsule())
                            .overlay(Capsule().stroke(goldColor.opacity(0.5), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(action: onToggleModern) {
                        Text(isModern ? "M 现代一键连段" : "C 经典全指令搓招").font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(isModern ? .black : .white).padding(.horizontal, 8).padding(.vertical, 3.5)
                            .background(isModern ? goldColor : accentColor.opacity(0.85), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Self.warriorBaseIndices, id: \.self) { bIdx in
                    let opt = DuelEsportsEcosystemStore.warriorOption(forId: bIdx * 2)
                    let chosen = (selectedBaseIndex == bIdx)
                    let isNewChallenger = (opt.variantCode >= 2)
                    Button {
                        if !isReady || isAiOpponentSeat {
                            selectedBaseIndex = bIdx
                            DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.65)
                        }
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 3) {
                                Text(opt.sealChar).font(.system(size: 11, weight: .black, design: .serif))
                                    .foregroundStyle(chosen ? .black : goldColor).frame(width: 17, height: 17)
                                    .background(chosen ? goldColor : Color.black.opacity(0.55), in: Circle())
                                if isNewChallenger {
                                    Text("2.0").font(.system(size: 8, weight: .black)).foregroundStyle(chosen ? .black : accentColor)
                                }
                            }
                            Text(opt.nameZh).font(.system(size: 11.5, weight: .heavy, design: .serif))
                                .foregroundStyle(chosen ? .white : Color.white.opacity(0.82)).lineLimit(1)
                            Text(opt.titleZh).font(.system(size: 8.5, weight: .medium)).foregroundStyle(Color.white.opacity(0.56)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background(chosen ? accentColor.opacity(0.46) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? goldColor : Color.white.opacity(0.12), lineWidth: chosen ? 1.4 : 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                stancePill(bit: 0, title: "壹 · \(stance0Option.stanceZh)")
                stancePill(bit: 1, title: "贰 · \(stance1Option.stanceZh)")
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(activeOption.nameZh) · 【\(activeOption.stanceZh)】")
                        .font(.system(size: 12.5, weight: .black, design: .serif)).foregroundStyle(.white)
                    Spacer()
                    HStack(spacing: 8) {
                        miniStatLabel("距", val: activeOption.rangeStat)
                        miniStatLabel("破", val: activeOption.shredStat)
                        miniStatLabel("敏", val: activeOption.mobilityStat)
                    }
                }
                Text("武技特性：\(activeOption.specialtyZh)").font(.system(size: 10, weight: .semibold)).foregroundStyle(goldColor).lineLimit(1)
                Text("克制博弈：\(activeOption.counterTipZh)").font(.system(size: 9.5)).foregroundStyle(Color.white.opacity(0.70)).lineLimit(1)
            }
            .padding(8)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(goldColor.opacity(0.26), lineWidth: 0.7))
            if !isAiOpponentSeat {
                Button {
                    isReady.toggle()
                    DuelBladeHapticsEngine.shared.playForUnityStyle(style: isReady ? 3 : 0, intensity: 0.9)
                    onLockChanged()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isReady ? "checkmark.seal.fill" : "flame.fill")
                        Text(isReady ? "已锁定出战（点击可改选）" : "锁定 \(seatIndex == 0 ? "1P" : "2P") 武者与流派")
                            .font(.system(size: 12, weight: .black, design: .serif))
                    }
                    .foregroundStyle(isReady ? .black : .white).frame(maxWidth: .infinity).padding(.vertical, 7)
                    .background(isReady ? goldColor : accentColor, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "cpu.fill").foregroundStyle(goldColor)
                    Text("已指定宿敌：\(activeOption.nameZh)（\(activeOption.stanceZh)）")
                        .font(.system(size: 11, weight: .bold, design: .serif)).foregroundStyle(goldColor)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(10).frame(maxWidth: .infinity)
        .background(Color(red: 0.055, green: 0.065, blue: 0.09).opacity(0.90), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isReady ? goldColor : accentColor.opacity(0.45), lineWidth: isReady ? 1.5 : 0.9))
    }
    private func stancePill(bit: Int, title: String) -> some View {
        let active = (selectedStanceBit == bit)
        return Button {
            if !isReady || isAiOpponentSeat {
                selectedStanceBit = bit
                DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.7)
            }
        } label: {
            Text(title).font(.system(size: 10.5, weight: .heavy, design: .serif)).foregroundStyle(active ? .black : .white)
                .frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(active ? goldColor : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(goldColor.opacity(active ? 0.9 : 0.25), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
    private func miniStatLabel(_ prefix: String, val: Int) -> some View {
        HStack(spacing: 2) {
            Text(prefix).font(.system(size: 9, weight: .bold)).foregroundStyle(Color.white.opacity(0.6))
            Text("\(val)/5").font(.system(size: 9.5, weight: .black, design: .monospaced)).foregroundStyle(goldColor)
        }
    }
}
private struct DuelRemoteMatchmakingChamberCard: View {
    let statusText: String
    let isSearching: Bool
    let isConnected: Bool
    let pingMs: Int
    let remoteName: String
    let onQuickMatch: () -> Void
    let onInviteFriend: () -> Void
    let onSwitchToClassicRoom: (() -> Void)?
    let onCancelSearch: () -> Void
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("全球远程联机战备席 · 回滚净码同步").font(.system(size: 13, weight: .black, design: .serif)).foregroundStyle(gold)
                Spacer()
                if isConnected {
                    Text("\(pingMs) ms").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(.green)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("当前联机状态：\(statusText)").font(.system(size: 11.5, weight: .bold)).foregroundStyle(.white)
                if !remoteName.isEmpty {
                    Text("已锁定远端对手：\(remoteName)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.cyan)
                } else {
                    Text("左侧选定出战武者、主副流派与现代/经典模式后，点击下方按钮立即发起匹配或好友约战，连接成功后自动同步双方 2.0 流派进入 3D 擂台。").font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.68))
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
            Button(action: onQuickMatch) {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.circle.fill")
                    Text(isSearching ? "正在搜索全球裂隙对手..." : "发起 Game Center 全球快速排位")
                        .font(.system(size: 12.5, weight: .black, design: .serif))
                }
                .foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(gold, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            Button(action: onInviteFriend) {
                HStack(spacing: 6) {
                    Image(systemName: "person.2.wave.2.fill")
                    Text("邀请 Game Center 好友约战").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 8.5)
                .background(Color(red: 0.14, green: 0.44, blue: 0.58), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.cyan.opacity(0.5), lineWidth: 0.9))
            }
            .buttonStyle(.plain)
            if let openRoom = onSwitchToClassicRoom {
                Button(action: openRoom) {
                    HStack(spacing: 6) {
                        Image(systemName: "number.square.fill")
                        Text("使用 4 位房间口令 / 附近面对面联机").font(.system(size: 11.5, weight: .bold))
                    }
                    .foregroundStyle(gold).frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(gold.opacity(0.38), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
            if isSearching || isConnected {
                Button("断开当前匹配队列", action: onCancelSearch).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.red)
                    .frame(maxWidth: .infinity).buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity)
        .background(Color(red: 0.06, green: 0.07, blue: 0.10).opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.38), lineWidth: 0.9))
    }
}
private struct DuelVersusStageAndRulesBar: View {
    let stageNames: [String]
    @Binding var stageIndex: Int
    @Binding var roundsToWin: Int
    let isLocalBoutMode: Bool
    let isSoloMode: Bool
    let bothLocked: Bool
    let onImmediateLaunch: () -> Void
    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)
    private let cinnabar = Color(red: 0.78, green: 0.20, blue: 0.16)
    var body: some View {
        HStack(spacing: 8) {
            Text("决战擂台").font(.system(size: 11, weight: .bold, design: .serif)).foregroundStyle(gold)
            ForEach(0..<stageNames.count, id: \.self) { idx in
                let chosen = (stageIndex == idx)
                Button { stageIndex = idx } label: {
                    Text(stageNames[idx]).font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(chosen ? .black : Color.white.opacity(0.82)).padding(.horizontal, 8).padding(.vertical, 4.5)
                        .background(chosen ? gold : Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Button { roundsToWin = (roundsToWin == 2) ? 3 : 2 } label: {
                Text(roundsToWin == 2 ? "BO3 三局两胜" : "BO5 五局三胜").font(.system(size: 10.5, weight: .bold)).foregroundStyle(gold)
                    .padding(.horizontal, 9).padding(.vertical, 4.5)
                    .background(Color.white.opacity(0.07), in: Capsule())
                    .overlay(Capsule().stroke(gold.opacity(0.4), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            if isLocalBoutMode {
                Button(action: onImmediateLaunch) {
                    HStack(spacing: 5) {
                        Image(systemName: "burst.fill")
                        Text(isSoloMode ? "立即拔刀开战" : (bothLocked ? "双人拔刀开战" : "一键锁定双席开战"))
                            .font(.system(size: 11.5, weight: .black, design: .serif))
                    }
                    .foregroundStyle(bothLocked ? .black : .white).padding(.horizontal, 13).padding(.vertical, 5.5)
                    .background(bothLocked ? gold : cinnabar, in: Capsule())
                    .overlay(Capsule().stroke(gold, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.28), lineWidth: 0.8))
    }
}
private struct DuelCeremonialVsCurtain: View {
    let p1Option: DuelWarriorVariantOption
    let p2Option: DuelWarriorVariantOption
    let p1Modern: Bool
    let p2Modern: Bool
    let isSoloVsAI: Bool
    let stageName: String
    private let gold = Color(red: 0.93, green: 0.78, blue: 0.42)
    var body: some View {
        ZStack {
            Color.black.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 18) {
                Text("宿 命 交 锋 · \(stageName)").font(.system(size: 14, weight: .bold, design: .serif)).foregroundStyle(gold)
                HStack(spacing: 28) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(p1Option.nameZh) · \(p1Option.titleZh)").font(.system(size: 24, weight: .black, design: .serif)).foregroundStyle(.white)
                        Text("\(p1Option.stanceZh)  [\(p1Modern ? "M 现代" : "C 经典")]").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(red: 0.96, green: 0.42, blue: 0.36))
                    }
                    Text("VS").font(.system(size: 44, weight: .black, design: .serif)).foregroundStyle(gold)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(p2Option.nameZh) · \(p2Option.titleZh)").font(.system(size: 24, weight: .black, design: .serif)).foregroundStyle(.white)
                        Text("\(p2Option.stanceZh)  [\(isSoloVsAI ? "宗师 AI" : (p2Modern ? "M 现代" : "C 经典"))]")
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(Color(red: 0.46, green: 0.86, blue: 0.98))
                    }
                }
            }
            .padding(28)
            .background(Color(red: 0.08, green: 0.09, blue: 0.12), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(gold, lineWidth: 1.4))
        }
    }
}
#endif
