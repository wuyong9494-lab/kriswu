import Foundation
#if canImport(SwiftUI)
import SwiftUI
#if canImport(GameController)
import GameController
#endif

enum DuelVersusLobbyEntryKind: Identifiable, Equatable, Sendable {
    case couchTwoPlayer
    case remoteQuickMatch
    case remoteFriendInvite

    var id: String {
        switch self {
        case .couchTwoPlayer: return "couch2p"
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
    let stageTheme: DuelStageTheme
    let roundsToWin: Int
}

struct DuelVersusCharacterSelectView: View {
    let entryKind: DuelVersusLobbyEntryKind
    let initialP1Hero: DuelGame.Hero
    let initialP2Hero: DuelGame.Hero
    let initialStage: DuelStageTheme
    let onCancel: () -> Void
    let onConfirmCouchMatch: (DuelVersusLaunchSelection) -> Void
    let onStartRemoteSearch: (DuelVersusLaunchSelection, Bool) -> Void

    @ObservedObject private var store = DuelEsportsEcosystemStore.shared
    @ObservedObject private var controlPrefs = DuelControlPreferences.shared
    @ObservedObject private var remoteService = DuelRemoteOnlineService.shared

    @State private var p1BaseIndex: Int = 0
    @State private var p1StanceBit: Int = 0
    @State private var p2BaseIndex: Int = 2
    @State private var p2StanceBit: Int = 0
    @State private var p1Ready: Bool = false
    @State private var p2Ready: Bool = false
    @State private var stageIndex: Int = 0
    @State private var roundsToWin: Int = 2
    @State private var showingVsCurtain: Bool = false
    @State private var vsCountdownTicks: Int = 0
    @State private var pendingCouchLaunch: DuelVersusLaunchSelection? = nil
    @State private var connectedPadSummary: String = "双端分屏触控选人 · 蓝牙手柄即插即用"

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

    var body: some View {
        ZStack {
            DuelObsidianArenaBackdrop()

            VStack(spacing: 10) {
                DuelVersusSelectTopHeader(
                    entryKind: entryKind,
                    padSummary: connectedPadSummary,
                    onCancel: {
                        if entryKind != .couchTwoPlayer {
                            remoteService.disconnect()
                        }
                        onCancel()
                    }
                )

                if entryKind == .couchTwoPlayer {
                    HStack(spacing: 12) {
                        DuelPlayerSeatSelectColumn(
                            seatIndex: 0,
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
                            onLockChanged: { checkBothSeatsReady() }
                        )

                        DuelPlayerSeatSelectColumn(
                            seatIndex: 1,
                            accentColor: Color(red: 0.16, green: 0.66, blue: 0.84),
                            goldColor: Color(red: 0.56, green: 0.86, blue: 0.98),
                            selectedBaseIndex: $p2BaseIndex,
                            selectedStanceBit: $p2StanceBit,
                            isReady: $p2Ready,
                            isModern: controlPrefs.p2ControlStyle == .modern,
                            onToggleModern: {
                                controlPrefs.toggleControlStyle(forSeat: 1)
                                DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.7)
                            },
                            onLockChanged: { checkBothSeatsReady() }
                        )
                    }
                } else {
                    HStack(spacing: 12) {
                        DuelPlayerSeatSelectColumn(
                            seatIndex: 0,
                            accentColor: Color(red: 0.84, green: 0.24, blue: 0.20),
                            goldColor: Color(red: 0.90, green: 0.75, blue: 0.40),
                            selectedBaseIndex: $p1BaseIndex,
                            selectedStanceBit: $p1StanceBit,
                            isReady: $p1Ready,
                            isModern: controlPrefs.controlStyle == .modern,
                            onToggleModern: {
                                controlPrefs.toggleControlStyle(forSeat: 0)
                            },
                            onLockChanged: {}
                        )

                        DuelRemoteMatchmakingChamberCard(
                            statusText: remoteService.statusText,
                            isSearching: remoteService.isSearching,
                            isConnected: remoteService.isConnected,
                            pingMs: remoteService.pingMs,
                            remoteName: remoteService.remotePlayerName,
                            onQuickMatch: { triggerRemoteAction(invite: false) },
                            onInviteFriend: { triggerRemoteAction(invite: true) },
                            onCancelSearch: { remoteService.disconnect() }
                        )
                    }
                }

                DuelVersusStageAndRulesBar(
                    stageNames: Self.stageNamesZh,
                    stageIndex: $stageIndex,
                    roundsToWin: $roundsToWin,
                    isCouchMode: entryKind == .couchTwoPlayer,
                    canForceLaunch: p1Ready && p2Ready,
                    onImmediateLaunch: { triggerCouchCountdownAndLaunch() }
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if showingVsCurtain {
                DuelCeremonialVsCurtain(
                    p1Option: p1Option,
                    p2Option: p2Option,
                    p1Modern: controlPrefs.controlStyle == .modern,
                    p2Modern: controlPrefs.p2ControlStyle == .modern,
                    stageName: Self.stageNamesZh[stageIndex]
                )
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            initializeFromCurrentPrefs()
        }
        .onReceive(pollTimer) { _ in
            if vsCountdownTicks > 0 {
                vsCountdownTicks -= 1
                if vsCountdownTicks == 0, let sel = pendingCouchLaunch {
                    pendingCouchLaunch = nil
                    onConfirmCouchMatch(sel)
                }
                return
            }
            pollConnectedGamepads()
        }
    }

    private func initializeFromCurrentPrefs() {
        let p1Slot = Self.heroToSlot(initialP1Hero)
        let p2Slot = Self.heroToSlot(initialP2Hero)
        if store.warriorOptionMatchesSlot(store.selectedP1WarriorId, slot: p1Slot) {
            p1BaseIndex = store.selectedP1WarriorId / 2
            p1StanceBit = store.selectedP1WarriorId % 2
        } else {
            p1BaseIndex = p1Slot * 2
            p1StanceBit = 0
        }
        if store.warriorOptionMatchesSlot(store.selectedP2WarriorId, slot: p2Slot) {
            p2BaseIndex = store.selectedP2WarriorId / 2
            p2StanceBit = store.selectedP2WarriorId % 2
        } else {
            p2BaseIndex = p2Slot * 2
            p2StanceBit = 0
        }
        if let sIdx = Self.stageThemes.firstIndex(of: initialStage) {
            stageIndex = sIdx
        }
    }

    private func checkBothSeatsReady() {
        guard entryKind == .couchTwoPlayer, p1Ready, p2Ready, !showingVsCurtain else { return }
        triggerCouchCountdownAndLaunch()
    }

    private func triggerCouchCountdownAndLaunch() {
        guard !showingVsCurtain else { return }
        store.applyP1Warrior(p1Option)
        store.applyP2Warrior(p2Option)
        DuelBladeHapticsEngine.shared.playForUnityStyle(style: 3, intensity: 1.0)
        withAnimation(.easeOut(duration: 0.22)) {
            showingVsCurtain = true
        }
        pendingCouchLaunch = buildSelection()
        vsCountdownTicks = 20
    }

    private func triggerRemoteAction(invite: Bool) {
        store.applyP1Warrior(p1Option)
        DuelBladeHapticsEngine.shared.playForUnityStyle(style: 1, intensity: 0.95)
        onStartRemoteSearch(buildSelection(), invite)
    }

    private func buildSelection() -> DuelVersusLaunchSelection {
        DuelVersusLaunchSelection(
            p1Hero: Self.slotToHero(p1Option.baseHeroSlot),
            p2Hero: Self.slotToHero(p2Option.baseHeroSlot),
            p1WarriorOptionId: p1Option.id,
            p2WarriorOptionId: p2Option.id,
            stageTheme: Self.stageThemes[max(0, min(Self.stageThemes.count - 1, stageIndex))],
            roundsToWin: roundsToWin
        )
    }

    private static func heroToSlot(_ hero: DuelGame.Hero) -> Int {
        switch hero {
        case .wuYong: return 0
        case .gale: return 1
        case .ember: return 2
        case .liu: return 3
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

    private func pollConnectedGamepads() {
        #if canImport(GameController)
        guard !showingVsCurtain else { return }
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
        if pads.count >= 2 {
            connectedPadSummary = "已连接 \(pads.count) 支手柄 · 1P(\(pads[0].vendorName ?? "手柄1")) vs 2P(\(pads[1].vendorName ?? "手柄2"))"
            driveSeatFromGamepad(pad: pads[0], seat: 0, prevDir: &pad0PrevDir, prevBtns: &pad0PrevBtns)
            if entryKind == .couchTwoPlayer {
                driveSeatFromGamepad(pad: pads[1], seat: 1, prevDir: &pad1PrevDir, prevBtns: &pad1PrevBtns)
            }
        } else if pads.count == 1 {
            let name = pads[0].vendorName ?? "蓝牙手柄"
            if entryKind == .couchTwoPlayer {
                connectedPadSummary = "已连接 \(name) · 1P 触屏选人 vs 2P 手柄独立选人"
                driveSeatFromGamepad(pad: pads[0], seat: 1, prevDir: &pad1PrevDir, prevBtns: &pad1PrevBtns)
            } else {
                connectedPadSummary = "已连接 \(name) · 手柄选人已激活"
                driveSeatFromGamepad(pad: pads[0], seat: 0, prevDir: &pad0PrevDir, prevBtns: &pad0PrevBtns)
            }
        } else {
            connectedPadSummary = "双端分屏触控选人 · 蓝牙手柄即插即用"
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
            if seat == 0 { p1Ready = false } else { p2Ready = false }
            return
        }
        if (risingBtns & 1) != 0 && !locked {
            if seat == 0 { p1Ready = true } else { p2Ready = true }
            DuelBladeHapticsEngine.shared.playForUnityStyle(style: 3, intensity: 0.92)
            checkBothSeatsReady()
            return
        }
        guard !locked else { return }

        if newDir != 0 {
            var idx = (seat == 0) ? p1BaseIndex : p2BaseIndex
            switch newDir {
            case 1: idx = (idx + 7) % 8
            case 2: idx = (idx + 1) % 8
            case 3: idx = (idx + 4) % 8
            case 4: idx = (idx + 4) % 8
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

private extension DuelEsportsEcosystemStore {
    func warriorOptionMatchesSlot(_ id: Int, slot: Int) -> Bool {
        Self.warriorOption(forId: id).baseHeroSlot == slot
    }
}

private struct DuelObsidianArenaBackdrop: View {
    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.042, blue: 0.058).ignoresSafeArea()
            HStack(spacing: 0) {
                LinearGradient(
                    colors: [Color(red: 0.42, green: 0.10, blue: 0.09).opacity(0.26), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                LinearGradient(
                    colors: [.clear, Color(red: 0.08, green: 0.32, blue: 0.44).opacity(0.26)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            .ignoresSafeArea()
        }
    }
}

private struct DuelVersusSelectTopHeader: View {
    let entryKind: DuelVersusLobbyEntryKind
    let padSummary: String
    let onCancel: () -> Void

    private var titleText: String {
        switch entryKind {
        case .couchTwoPlayer: return "裂隙武录 · 同屏双人战备选人台"
        case .remoteQuickMatch: return "裂隙武录 · 全球远程联机战备席"
        case .remoteFriendInvite: return "裂隙武录 · 好友约战联机战备席"
        }
    }

    var body: some View {
        HStack {
            Button(action: onCancel) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                    Text("返回大厅")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(Color(red: 0.90, green: 0.78, blue: 0.48))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.06), in: Capsule())
                .overlay(Capsule().stroke(Color(red: 0.90, green: 0.78, blue: 0.48).opacity(0.35), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 2) {
                Text(titleText)
                    .font(.system(size: 16, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.82))
                Text(padSummary)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
            }

            Spacer()

            Text("十字键选人 · X切流派 · Y切现代 · A锁定")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(red: 0.88, green: 0.74, blue: 0.42).opacity(0.85))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.45), in: Capsule())
        }
    }
}

private struct DuelPlayerSeatSelectColumn: View {
    let seatIndex: Int
    let accentColor: Color
    let goldColor: Color
    @Binding var selectedBaseIndex: Int
    @Binding var selectedStanceBit: Int
    @Binding var isReady: Bool
    let isModern: Bool
    let onToggleModern: () -> Void
    let onLockChanged: () -> Void

    private var currentOpt: DuelWarriorVariantOption {
        DuelEsportsEcosystemStore.warriorOption(forId: selectedBaseIndex * 2 + selectedStanceBit)
    }

    private let baseIndices = Array(0..<8)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(accentColor.opacity(0.28))
                        .frame(width: 42, height: 42)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(goldColor.opacity(0.75), lineWidth: 1.1))
                    Text(currentOpt.sealChar)
                        .font(.system(size: 21, weight: .black, design: .serif))
                        .foregroundStyle(goldColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(seatIndex == 0 ? "1P 朱砂席" : "2P 苍玉席")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(goldColor)
                        Text("\(currentOpt.nameZh) · \(currentOpt.titleZh)")
                            .font(.system(size: 15, weight: .heavy, design: .serif))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Text("主修：\(currentOpt.stanceZh)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(goldColor.opacity(0.92))
                }

                Spacer(minLength: 4)

                Button(action: onToggleModern) {
                    Text(isModern ? "M 现代" : "C 经典")
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(isModern ? .black : .white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(isModern ? goldColor : Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(baseIndices, id: \.self) { bIdx in
                    let sample = DuelEsportsEcosystemStore.warriorOption(forId: bIdx * 2)
                    let active = (selectedBaseIndex == bIdx)
                    Button {
                        guard !isReady else { return }
                        selectedBaseIndex = bIdx
                        DuelBladeHapticsEngine.shared.playForUnityStyle(style: 0, intensity: 0.65)
                    } label: {
                        VStack(spacing: 2) {
                            Text(sample.sealChar)
                                .font(.system(size: 14, weight: .black, design: .serif))
                                .foregroundStyle(active ? goldColor : Color.white.opacity(0.75))
                            Text(sample.nameZh)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(active ? .white : Color.white.opacity(0.68))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            active ? accentColor.opacity(0.38) : Color.white.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(active ? goldColor : Color.white.opacity(0.10), lineWidth: active ? 1.2 : 0.6)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 8) {
                ForEach(0..<2, id: \.self) { sBit in
                    let stOpt = DuelEsportsEcosystemStore.warriorOption(forId: selectedBaseIndex * 2 + sBit)
                    let chosen = (selectedStanceBit == sBit)
                    Button {
                        guard !isReady else { return }
                        selectedStanceBit = sBit
                    } label: {
                        Text("流派\(sBit == 0 ? "壹" : "贰")·\(stOpt.stanceZh)")
                            .font(.system(size: 10.5, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(chosen ? .black : Color.white.opacity(0.82))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .background(chosen ? goldColor : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }

            DuelWarriorTacticalReadout(opt: currentOpt, barColor: goldColor)

            Spacer(minLength: 2)

            Button {
                isReady.toggle()
                if isReady {
                    DuelBladeHapticsEngine.shared.playForUnityStyle(style: 3, intensity: 0.95)
                }
                onLockChanged()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isReady ? "checkmark.seal.fill" : "seal")
                        .font(.system(size: 13, weight: .bold))
                    Text(isReady ? "\(seatIndex == 0 ? "1P" : "2P") 战备已锁定（点击解除）" : "锁定 \(seatIndex == 0 ? "1P" : "2P") 出战武者")
                        .font(.system(size: 12.5, weight: .heavy, design: .serif))
                }
                .foregroundStyle(isReady ? .black : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    isReady ? goldColor : accentColor.opacity(0.78),
                    in: RoundedRectangle(cornerRadius: 9)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(goldColor.opacity(0.85), lineWidth: 1.0)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .background(Color(red: 0.06, green: 0.07, blue: 0.10).opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isReady ? goldColor : accentColor.opacity(0.45), lineWidth: isReady ? 1.5 : 0.9)
        )
    }
}

private struct DuelWarriorTacticalReadout: View {
    let opt: DuelWarriorVariantOption
    let barColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                DuelMiniStatGauge(label: "距离", value: opt.rangeStat, tint: barColor)
                DuelMiniStatGauge(label: "破势", value: opt.shredStat, tint: barColor)
                DuelMiniStatGauge(label: "机动", value: opt.mobilityStat, tint: barColor)
            }
            Text("绝技：\(opt.specialtyZh)")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.88))
                .lineLimit(1)
            Text("拆招：\(opt.counterTipZh)")
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.58))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
    }
}

private struct DuelMiniStatGauge: View {
    let label: String
    let value: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.65))
            HStack(spacing: 1.5) {
                ForEach(1...5, id: \.self) { step in
                    Rectangle()
                        .fill(step <= value ? tint : Color.white.opacity(0.14))
                        .frame(width: 7, height: 5)
                }
            }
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
    let onCancelSearch: () -> Void

    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("2P 远程联机席 · 60Hz GGPO 回滚通道")
                    .font(.system(size: 13.5, weight: .heavy, design: .serif))
                    .foregroundStyle(gold)
                Spacer()
                if isConnected {
                    Text("\(pingMs) ms")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.green)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(statusText.isEmpty ? "在左侧选定你的出战武者、流派与现代/经典模式后即可发起全球匹配或邀请好友。" : statusText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.86))
                if !remoteName.isEmpty {
                    Text("已锁定对手：\(remoteName)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.cyan)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

            Spacer()

            Button(action: onQuickMatch) {
                HStack(spacing: 6) {
                    Image(systemName: "globe.asia.australia.fill")
                    Text(isSearching ? "正在搜索对手..." : "发起全球快速匹配")
                        .font(.system(size: 13, weight: .heavy, design: .serif))
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(gold, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)

            Button(action: onInviteFriend) {
                HStack(spacing: 6) {
                    Image(systemName: "person.2.wave.2.fill")
                    Text("邀请 Game Center 好友约战")
                        .font(.system(size: 12.5, weight: .bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color(red: 0.14, green: 0.44, blue: 0.58), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.cyan.opacity(0.5), lineWidth: 0.9))
            }
            .buttonStyle(.plain)

            if isSearching || isConnected {
                Button("断开当前匹配队列", action: onCancelSearch)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.06, green: 0.07, blue: 0.10).opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(gold.opacity(0.38), lineWidth: 0.9))
    }
}

private struct DuelVersusStageAndRulesBar: View {
    let stageNames: [String]
    @Binding var stageIndex: Int
    @Binding var roundsToWin: Int
    let isCouchMode: Bool
    let canForceLaunch: Bool
    let onImmediateLaunch: () -> Void

    private let gold = Color(red: 0.90, green: 0.75, blue: 0.40)

    var body: some View {
        HStack(spacing: 8) {
            Text("决战擂台")
                .font(.system(size: 11, weight: .bold, design: .serif))
                .foregroundStyle(gold)

            ForEach(0..<stageNames.count, id: \.self) { idx in
                let chosen = (stageIndex == idx)
                Button {
                    stageIndex = idx
                } label: {
                    Text(stageNames[idx])
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(chosen ? .black : Color.white.opacity(0.8))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(chosen ? gold : Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 6)

            Button {
                roundsToWin = (roundsToWin == 2) ? 3 : 2
            } label: {
                Text(roundsToWin == 2 ? "赛制：三局两胜" : "赛制：五局三胜")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(gold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.07), in: Capsule())
                    .overlay(Capsule().stroke(gold.opacity(0.4), lineWidth: 0.8))
            }
            .buttonStyle(.plain)

            if isCouchMode && canForceLaunch {
                Button("双人拔刀开战", action: onImmediateLaunch)
                    .font(.system(size: 12, weight: .heavy, design: .serif))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(gold, in: Capsule())
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(gold.opacity(0.25), lineWidth: 0.8))
    }
}

private struct DuelCeremonialVsCurtain: View {
    let p1Option: DuelWarriorVariantOption
    let p2Option: DuelWarriorVariantOption
    let p1Modern: Bool
    let p2Modern: Bool
    let stageName: String

    private let gold = Color(red: 0.93, green: 0.78, blue: 0.42)

    var body: some View {
        ZStack {
            Color.black.opacity(0.90).ignoresSafeArea()

            VStack(spacing: 18) {
                Text("宿 命 交 锋 · \(stageName)")
                    .font(.system(size: 14, weight: .bold, design: .serif))
                    .foregroundStyle(gold)

                HStack(spacing: 28) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(p1Option.nameZh) · \(p1Option.titleZh)")
                            .font(.system(size: 24, weight: .black, design: .serif))
                            .foregroundStyle(.white)
                        Text("\(p1Option.stanceZh)  [\(p1Modern ? "M 现代" : "C 经典")]")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(red: 0.96, green: 0.42, blue: 0.36))
                    }

                    Text("VS")
                        .font(.system(size: 44, weight: .black, design: .serif))
                        .foregroundStyle(gold)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(p2Option.nameZh) · \(p2Option.titleZh)")
                            .font(.system(size: 24, weight: .black, design: .serif))
                            .foregroundStyle(.white)
                        Text("\(p2Option.stanceZh)  [\(p2Modern ? "M 现代" : "C 经典")]")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(red: 0.46, green: 0.86, blue: 0.98))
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
