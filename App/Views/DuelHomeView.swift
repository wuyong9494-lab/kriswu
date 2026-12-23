import SwiftUI
import UIKit
import QuartzCore

struct DuelHomeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var music = DuelMusicLease(scene: .lobby)
    @StateObject private var gamepad = DuelGamepadMenuMonitor()
    @State private var musicVisible = false
    @State private var hero = DuelGame.Hero.wuYong
    @State private var opponentHero = DuelGame.Hero.gale
    @State private var difficulty = DuelGame.Difficulty.learning
    @State private var matchFormat = DuelMatchFormat.solo1v1
    @State private var squadReserve2: DuelGame.Hero? = nil
    @State private var squadReserve3: DuelGame.Hero? = nil
    @State private var stageSelection = DuelStageSelection.fixed(.sanctuary)
    @State private var heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout] = [:]
    @State private var showingTalentSheet = false
    #if targetEnvironment(simulator)
    // Screenshot the real sheet without unlocking an unavailable Unity runtime.
    @State private var detail: CourtDetail? = ProcessInfo.processInfo.arguments.contains("-court-trial-picker") ? .courtTrials : nil
    #else
    @State private var detail: CourtDetail?
    #endif
    fileprivate struct SelectedMatch: Identifiable {
        let setup: DuelSetup
        let index: DuelWeaponAssetIndex?
        var id: UUID { setup.id }
    }
    @State private var match: SelectedMatch?
    @State private var activeVersusSelectEntry: DuelVersusLobbyEntryKind? = nil
    @State private var showingAsyncDojoSheet = false
    @State private var showingOpeningRelicDraft = false
    @State private var showingNetworkEntry = false
    @State private var showingHeroPreview = false
    @State private var showroomRegion: CGRect?
    @State private var catalogIdentity: DuelLobbyIdentitySnapshot?
    @State private var verifiedIndex: DuelWeaponAssetIndex?
    @State private var catalogLoadFailed = false
    @State private var preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    @State private var stageLoadFailed = false
    @State private var displayedHero: DuelGame.Hero?
    @ObservedObject private var controlPrefs = DuelControlPreferences.shared
    private let bronze = Color(red: 0.83, green: 0.66, blue: 0.39)
    private var usesOriginalWeapons: Bool {
        false
    }
    private var roster: DuelLocalRoster {
        .init(originalWeapons: usesOriginalWeapons, identity: catalogIdentity, displayedHero: displayedHero)
    }
    private var choices: [DuelGame.Hero] { roster.choices }
    private var selectedOpponent: DuelGame.Hero {
        roster.opponent(for: hero, preferred: opponentHero) ?? opponentHero
    }
    private var previewStageTheme: DuelStageTheme {
        switch stageSelection {
        case .fixed(let theme): return theme
        case .random: return .sanctuary
        }
    }
    private var activeSquad: [DuelGame.Hero] {
        let base = DuelGame.defaultSquad(leadingWith: hero)
        var picked: [DuelGame.Hero] = [hero]
        if let r2 = squadReserve2, r2 != hero { picked.append(r2) }
        if let r3 = squadReserve3, !picked.contains(r3) { picked.append(r3) }
        for fallback in base where picked.count < 3 && !picked.contains(fallback) {
            picked.append(fallback)
        }
        return Array(picked.prefix(3))
    }
    private var canStart: Bool { roster.canStart(hero: hero, opponent: selectedOpponent) }
    private static let hasLobbyStage = DuelStageAsset.bundledURL(for: .autumnLobby) != nil
    private var hasShowroom: Bool {
        DuelCascadeurCharacterAsset.bundledURL(for: hero) != nil ||
            (Self.hasLobbyStage && (usesOriginalWeapons || DuelCharacterAsset.bundledURL(for: hero) != nil))
    }

    var body: some View {
        DuelLobbySurfaceHostView(
            hero: $hero,
            opponentHero: $opponentHero,
            difficulty: $difficulty,
            matchFormat: $matchFormat,
            stageSelection: $stageSelection,
            heroTalents: $heroTalents,
            showingTalentSheet: $showingTalentSheet,
            showingHeroPreview: $showingHeroPreview,
            bgmMuted: $controlPrefs.bgmMuted,
            showroomRegion: $showroomRegion,
            catalogIdentity: $catalogIdentity,
            displayedHero: $displayedHero,
            usesOriginalWeapons: usesOriginalWeapons,
            roster: roster,
            choices: choices,
            selectedOpponent: selectedOpponent,
            previewStageTheme: previewStageTheme,
            activeSquad: activeSquad,
            canStart: canStart,
            hasShowroom: hasShowroom,
            isLobbyActive: match == nil && !showingNetworkEntry,
            verifiedIndex: verifiedIndex,
            preparedLobbyStage: preparedLobbyStage,
            catalogLoadFailed: catalogLoadFailed,
            stageLoadFailed: stageLoadFailed,
            hasGamepad: gamepad.hasController,
            bronze: bronze,
            onDismiss: { dismiss() },
            onCycleSquadReserve: { cycleSquadReserve(slot: $0) },
            onStart: { start($0) },
            onStartCourtTrial: startCourtTrial,
            onStartRiftTower: { startRiftTower() },
            onOpenNetworkEntry: openNetworkEntry,
            onStartCouch2P: startCouchTwoPlayer,
            onStartRemoteQuick: { startRemoteOnlineMatch(inviteFriend: false) },
            onStartRemoteInvite: { startRemoteOnlineMatch(inviteFriend: true) },
            detail: $detail
        )
        .modifier(
            DuelLobbyPrewarmModifier(
                usesOriginalWeapons: usesOriginalWeapons,
                hero: hero,
                opponentHero: opponentHero,
                selectedOpponent: selectedOpponent,
                roster: roster,
                isLobbyActive: match == nil && !showingNetworkEntry,
                catalogIdentity: $catalogIdentity,
                verifiedIndex: $verifiedIndex,
                catalogLoadFailed: $catalogLoadFailed,
                preparedLobbyStage: $preparedLobbyStage,
                stageLoadFailed: $stageLoadFailed
            )
        )
        .modifier(
            DuelLobbyAudioGamepadModifier(
                music: music,
                gamepad: gamepad,
                usesOriginalWeapons: usesOriginalWeapons,
                matchID: match?.id,
                showingNetworkEntry: showingNetworkEntry,
                bgmMuted: controlPrefs.bgmMuted,
                musicVisible: $musicVisible,
                onGamepadAction: { handleLobbyGamepad($0) }
            )
        )
        .modifier(
            DuelLobbyCoversModifier(
                match: $match,
                showingNetworkEntry: $showingNetworkEntry,
                usesOriginalWeapons: usesOriginalWeapons,
                hero: hero,
                selectedOpponent: selectedOpponent,
                onTowerAdvance: { advanceRiftTower(relic: $0) },
                onTowerRestart: { restartRiftTower() }
            )
        )
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("br20.syncLobbyHero"))) { note in
            if let h = note.object as? DuelGame.Hero {
                hero = h
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("br20.openSolo8Warriors"))) { _ in
            guard match == nil, !showingNetworkEntry else { return }
            activeVersusSelectEntry = .soloEightWarriors
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("br20.openAsyncDojo"))) { _ in
            guard match == nil, !showingNetworkEntry else { return }
            showingAsyncDojoSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("br20.startDailyRift"))) { _ in
            guard match == nil, !showingNetworkEntry else { return }
            startDailyRiftTower()
        }
        .sheet(isPresented: $showingAsyncDojoSheet) {
            DuelAsyncDojoSheet(
                selectedHero: hero,
                onDismiss: { showingAsyncDojoSheet = false },
                onLaunchAsyncDojo: { rival, autoPilot in
                    showingAsyncDojoSheet = false
                    startAsyncDojoMatch(rival: rival, autoPilot: autoPilot)
                },
                onStartDailyRift: {
                    showingAsyncDojoSheet = false
                    startDailyRiftTower()
                }
            )
        }
        .sheet(isPresented: $showingOpeningRelicDraft) {
            DuelRiftOpeningDraftSheet(
                hero: hero,
                onChooseRelic: { relic in
                    showingOpeningRelicDraft = false
                    if let updatedRun = DuelRiftTowerStore.shared.chooseOpeningRelic(relic) {
                        launchTowerRun(updatedRun)
                    }
                },
                onSkipToBattle: {
                    showingOpeningRelicDraft = false
                    if let active = DuelRiftTowerStore.shared.activeRun {
                        launchTowerRun(active)
                    }
                },
                onCancel: {
                    showingOpeningRelicDraft = false
                }
            )
        }
        .fullScreenCover(item: $activeVersusSelectEntry) { entry in
            DuelVersusCharacterSelectView(
                entryKind: entry,
                initialP1Hero: hero,
                initialP2Hero: opponentHero,
                initialStage: stageSelection.resolve(),
                onCancel: { activeVersusSelectEntry = nil },
                onConfirmMatch: { sel in
                    activeVersusSelectEntry = nil
                    launchConfirmedCouchTwoPlayer(sel)
                },
                onStartRemoteSearch: { sel, invite in
                    beginConfiguredRemoteSearch(sel, inviteFriend: invite)
                },
                onOpenClassicRoom: {
                    activeVersusSelectEntry = nil
                    openNetworkEntry()
                }
            )
        }
    }

    private func handleLobbyGamepad(_ action: DuelGamepadMenuAction) {
        guard match == nil, !showingNetworkEntry, detail == nil, !showingTalentSheet, !showingHeroPreview,
              !showingOpeningRelicDraft, !showingAsyncDojoSheet, activeVersusSelectEntry == nil else { return }
        switch action {
        case .up, .down:
            let delta: Int
            if case .up = action { delta = -1 } else { delta = 1 }
            if let next = DuelGamepadListNavigation.step(in: choices, current: hero, delta: delta) {
                if next == selectedOpponent { opponentHero = hero }
                hero = next
            }
        case .left:
            let opps = roster.opponents(for: hero)
            if let next = DuelGamepadListNavigation.step(in: opps, current: selectedOpponent, delta: -1) { opponentHero = next }
        case .right:
            let opps = roster.opponents(for: hero)
            if let next = DuelGamepadListNavigation.step(in: opps, current: selectedOpponent, delta: 1) { opponentHero = next }
        case .shoulderLeft:
            if let next = DuelGamepadListNavigation.step(in: DuelGame.Difficulty.allCases, current: difficulty, delta: -1) {
                difficulty = next
            }
        case .shoulderRight:
            if let next = DuelGamepadListNavigation.step(in: DuelGame.Difficulty.allCases, current: difficulty, delta: 1) {
                difficulty = next
            }
        case .confirm:
            start(.versus)
        case .secondary:
            start(.practice)
        case .tertiary:
            openNetworkEntry()
        case .cancel:
            if DuelBrandIdentity.showsDismissButton { dismiss() }
        case .menu:
            break
        }
    }

    private func openNetworkEntry() {
        let legacyGaleBlocked = usesOriginalWeapons && (hero == .gale || selectedOpponent == .gale)
        guard match == nil, !showingNetworkEntry, canStart, !legacyGaleBlocked else { return }
        releaseShowroomPreparation()
        showingNetworkEntry = true
    }

    private func cycleSquadReserve(slot: Int) {
        let current = activeSquad
        let others = DuelGame.Hero.allCases.filter { $0 != hero }
        let existing = current[slot]
        let idx = others.firstIndex(of: existing) ?? 0
        let next = others[(idx + 1) % others.count]
        if slot == 1 {
            if next == current[2] { squadReserve3 = existing }
            squadReserve2 = next
        } else if slot == 2 {
            if next == current[1] { squadReserve2 = existing }
            squadReserve3 = next
        }
        DuelCascadeurCharacterAsset.prewarm(heroes: DuelGame.Hero.allCases)
    }

    private func releaseShowroomPreparation() {
        preparedLobbyStage = nil
        displayedHero = nil
    }

    private func launchTowerRun(_ run: DuelRiftRunState) {
        let p0Talent = heroTalents[run.hero] ?? .standard
        let setup = DuelSetup.riftTower(run: run, talents: [p0Talent, .standard])
        releaseShowroomPreparation()
        match = SelectedMatch(setup: setup, index: nil)
    }

    private func startRiftTower() {
        guard match == nil, !showingNetworkEntry, !usesOriginalWeapons else { return }
        DuelEsportsEcosystemStore.shared.activeDojoRivalId = nil
        DuelEsportsEcosystemStore.shared.p1AutoPilotLaunch = false
        DuelEsportsEcosystemStore.shared.ghostChallengeEnabled = false
        let store = DuelRiftTowerStore.shared
        let run: DuelRiftRunState
        if let existing = store.activeRun, !existing.isCompleted, !existing.isDefeated, existing.hero == hero {
            run = existing
        } else {
            run = store.startNewRun(hero: hero)
        }
        if run.currentFloor == 1 && run.relics.isEmpty {
            _ = store.prepareOpeningDraft()
            showingOpeningRelicDraft = true
            return
        }
        launchTowerRun(run)
    }

    private func startDailyRiftTower() {
        guard match == nil, !showingNetworkEntry, !usesOriginalWeapons else { return }
        DuelEsportsEcosystemStore.shared.activeDojoRivalId = nil
        DuelEsportsEcosystemStore.shared.p1AutoPilotLaunch = false
        DuelEsportsEcosystemStore.shared.ghostChallengeEnabled = false
        let store = DuelRiftTowerStore.shared
        let run = store.startDailyRun(hero: hero)
        if run.relics.isEmpty {
            _ = store.prepareOpeningDraft()
            showingOpeningRelicDraft = true
            return
        }
        launchTowerRun(run)
    }

    private func startAsyncDojoMatch(rival: DuelAsyncDojoRival, autoPilot: Bool) {
        guard match == nil, !showingNetworkEntry, !usesOriginalWeapons else { return }
        DuelEsportsEcosystemStore.shared.prepareAsyncDojoInvasion(rival, autoPilot: autoPilot)
        let rivalHero: DuelGame.Hero
        switch rival.heroSlot {
        case 0: rivalHero = .wuYong
        case 1: rivalHero = .gale
        case 2: rivalHero = .ember
        default: rivalHero = .liu
        }
        let rivalStage: DuelStageTheme
        switch rival.stageIndex {
        case 1: rivalStage = .bambooShrine
        case 2: rivalStage = .crimsonCliff
        case 3: rivalStage = .frostBridge
        default: rivalStage = .sanctuary
        }
        let rivalDiff: DuelGame.Difficulty = rival.rankOrder >= 6 ? .master : (rival.rankOrder >= 3 ? .challenging : .learning)
        let p0Talent = heroTalents[hero] ?? .standard
        let setup = DuelSetup(
            hero: hero,
            difficulty: rivalDiff,
            mode: .versus,
            originalWeapons: false,
            opponentHero: rivalHero,
            matchFormat: .solo1v1,
            talents: [p0Talent, .standard],
            squadRosters: [[], []],
            stageTheme: rivalStage,
            roundsToWin: 2,
            p2ControlMode: 0,
            localPlayerSeat: 0
        )
        releaseShowroomPreparation()
        match = SelectedMatch(setup: setup, index: nil)
    }

    private func advanceRiftTower(relic: DuelRiftRelic) {
        guard let nextRun = DuelRiftTowerStore.shared.chooseRelic(relic) else {
            match = nil
            return
        }
        let p0Talent = heroTalents[nextRun.hero] ?? .standard
        let setup = DuelSetup.riftTower(run: nextRun, talents: [p0Talent, .standard])
        match = SelectedMatch(setup: setup, index: nil)
    }

    private func restartRiftTower() {
        let wasDaily = DuelRiftTowerStore.shared.activeRun?.isDailyChallenge == true
        let newRun = wasDaily
            ? DuelRiftTowerStore.shared.startDailyRun(hero: hero)
            : DuelRiftTowerStore.shared.startNewRun(hero: hero)
        let p0Talent = heroTalents[newRun.hero] ?? .standard
        let setup = DuelSetup.riftTower(run: newRun, talents: [p0Talent, .standard])
        match = SelectedMatch(setup: setup, index: nil)
    }

    private func start(_ mode: DuelGame.Mode) {
        DuelEsportsEcosystemStore.shared.activeDojoRivalId = nil
        DuelEsportsEcosystemStore.shared.p1AutoPilotLaunch = false
        let resolvedFormat: DuelMatchFormat = (!usesOriginalWeapons && mode == .versus) ? matchFormat : .solo1v1
        let resolvedStage: DuelStageTheme = usesOriginalWeapons ? .sanctuary : stageSelection.resolve()
        let p0Talent = heroTalents[hero] ?? .standard
        let p1Talent = heroTalents[selectedOpponent] ?? .standard
        let squads: [[DuelGame.Hero]] = resolvedFormat == .squad3v3
            ? [activeSquad, DuelGame.defaultSquad(leadingWith: selectedOpponent)]
            : [[], []]
        guard match == nil, !showingNetworkEntry,
              let setup = roster.setup(hero: hero, preferredOpponent: opponentHero,
                                       difficulty: difficulty, mode: mode,
                                       matchFormat: resolvedFormat,
                                       talents: [p0Talent, p1Talent],
                                       squadRosters: squads,
                                       stageTheme: resolvedStage) else { return }
        presentLocalMatch(setup)
    }

    private func startCourtTrial(_ trial: DuelCourtTrial) {
        // Always resolve the opponent and validate resources again after dismissing
        // the picker. Trial rules never inherit a squad, tower, or remote session.
        let remote = DuelRemoteOnlineService.shared
        guard match == nil, !showingNetworkEntry, activeVersusSelectEntry == nil,
              !showingOpeningRelicDraft, !showingAsyncDojoSheet, !showingHeroPreview, !showingTalentSheet,
              !remote.isSearching, !remote.isConnected, !usesOriginalWeapons,
              let base = roster.setup(hero: hero, preferredOpponent: opponentHero, difficulty: difficulty,
                                      mode: .versus, matchFormat: .solo1v1, stageTheme: stageSelection.resolve()),
              base.hero != base.opponentHero, base.supportsUnityArenaRenderer else { return }
        let setup = DuelSetup(
            hero: base.hero, difficulty: base.difficulty, mode: .versus, originalWeapons: false,
            opponentHero: base.opponentHero, stageTheme: base.stageTheme,
            roundsToWin: 1, courtTrial: trial
        )
        let eco = DuelEsportsEcosystemStore.shared
        eco.activeDojoRivalId = nil
        eco.p1AutoPilotLaunch = false
        eco.ghostChallengeEnabled = false
        presentLocalMatch(setup)
    }

    private func presentLocalMatch(_ setup: DuelSetup) {
        let selected = SelectedMatch(setup: setup, index: verifiedIndex?.reservingShowroomModel(for: setup.hero))
        releaseShowroomPreparation()
        match = selected
    }

    private func startCouchTwoPlayer() {
        guard match == nil, !showingNetworkEntry else { return }
        activeVersusSelectEntry = .couchTwoPlayer
    }

    private func launchConfirmedCouchTwoPlayer(_ sel: DuelVersusLaunchSelection) {
        hero = sel.p1Hero
        opponentHero = sel.p2Hero
        let p0Talent = heroTalents[sel.p1Hero] ?? .standard
        let p1Talent = heroTalents[sel.p2Hero] ?? .standard
        guard match == nil,
              let base = roster.setup(hero: sel.p1Hero, preferredOpponent: sel.p2Hero,
                                      difficulty: difficulty, mode: .versus,
                                      matchFormat: .solo1v1,
                                      talents: [p0Talent, p1Talent],
                                      squadRosters: [[], []],
                                      stageTheme: sel.stageTheme) else { return }
        let setup = DuelSetup(
            hero: sel.p1Hero,
            difficulty: base.difficulty,
            mode: .versus,
            originalWeapons: false,
            opponentHero: sel.p2Hero,
            matchFormat: .solo1v1,
            talents: base.talents,
            squadRosters: base.squadRosters,
            stageTheme: sel.stageTheme,
            roundsToWin: sel.roundsToWin,
            p2ControlMode: sel.isSoloVsAI ? 0 : 1,
            localPlayerSeat: 0
        )
        let selected = SelectedMatch(setup: setup, index: verifiedIndex?.reservingShowroomModel(for: setup.hero))
        releaseShowroomPreparation()
        match = selected
    }

    private func startRemoteOnlineMatch(inviteFriend: Bool) {
        guard match == nil, !showingNetworkEntry else { return }
        activeVersusSelectEntry = inviteFriend ? .remoteFriendInvite : .remoteQuickMatch
    }

    private func beginConfiguredRemoteSearch(_ sel: DuelVersusLaunchSelection, inviteFriend: Bool) {
        hero = sel.p1Hero
        let p0Talent = heroTalents[sel.p1Hero] ?? .standard
        let p1Talent = heroTalents[sel.p2Hero] ?? .standard
        guard let base = roster.setup(hero: sel.p1Hero, preferredOpponent: sel.p2Hero,
                                      difficulty: difficulty, mode: .versus,
                                      matchFormat: .solo1v1,
                                      talents: [p0Talent, p1Talent],
                                      squadRosters: [[], []],
                                      stageTheme: sel.stageTheme) else { return }
        let isModern = DuelControlPreferences.shared.controlStyle == .modern
        DuelRemoteOnlineService.shared.onRemoteMatchReady = { seat, remoteHeroRaw, _ in
            let opp = DuelGame.Hero(rawValue: remoteHeroRaw) ?? sel.p2Hero
            let p1 = seat == 0 ? sel.p1Hero : opp
            let p2 = seat == 0 ? opp : sel.p1Hero
            activeVersusSelectEntry = nil
            let setup = DuelSetup(
                hero: p1,
                difficulty: base.difficulty,
                mode: .versus,
                originalWeapons: false,
                opponentHero: p2,
                matchFormat: .solo1v1,
                talents: base.talents,
                squadRosters: base.squadRosters,
                stageTheme: sel.stageTheme,
                roundsToWin: sel.roundsToWin,
                p2ControlMode: 2,
                localPlayerSeat: seat
            )
            let selected = SelectedMatch(setup: setup, index: verifiedIndex?.reservingShowroomModel(for: setup.hero))
            releaseShowroomPreparation()
            match = selected
        }
        if inviteFriend {
            DuelRemoteOnlineService.shared.presentInviteMatchmaker(localHeroRaw: sel.p1Hero.rawValue, isModern: isModern)
        } else {
            DuelRemoteOnlineService.shared.startQuickMatch(localHeroRaw: sel.p1Hero.rawValue, isModern: isModern)
        }
    }
}

private enum DuelLobbyCopy {
    static func readinessMessage(
        for hero: DuelGame.Hero,
        catalogLoadFailed: Bool,
        stageLoadFailed: Bool,
        verifiedIndex: DuelWeaponAssetIndex?,
        hasShowroom: Bool,
        catalogIdentity: DuelLobbyIdentitySnapshot?
    ) -> String {
        if catalogLoadFailed || stageLoadFailed || (verifiedIndex != nil && !hasShowroom) {
            return "大厅资源未能载入，请返回后重试"
        }
        return catalogIdentity?.unavailableMessage(for: hero) ?? "人物准备中"
    }
}

private struct DuelLobbySurfaceHostView: View {
    @Binding var hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    @Binding var heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    @Binding var showingTalentSheet: Bool
    @Binding var showingHeroPreview: Bool
    @Binding var bgmMuted: Bool
    @Binding var showroomRegion: CGRect?
    @Binding var catalogIdentity: DuelLobbyIdentitySnapshot?
    @Binding var displayedHero: DuelGame.Hero?
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let choices: [DuelGame.Hero]
    let selectedOpponent: DuelGame.Hero
    let previewStageTheme: DuelStageTheme
    let activeSquad: [DuelGame.Hero]
    let canStart: Bool
    let hasShowroom: Bool
    let isLobbyActive: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    let hasGamepad: Bool
    let bronze: Color
    let onDismiss: () -> Void
    let onCycleSquadReserve: (Int) -> Void
    let onStart: (DuelGame.Mode) -> Void
    let onStartCourtTrial: (DuelCourtTrial) -> Void
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void
    @Binding var detail: CourtDetail?

    var body: some View {
        DuelLobbyViewportView(
            hero: $hero,
            opponentHero: $opponentHero,
            difficulty: $difficulty,
            matchFormat: $matchFormat,
            stageSelection: $stageSelection,
            showingTalentSheet: $showingTalentSheet,
            showingHeroPreview: $showingHeroPreview,
            bgmMuted: $bgmMuted,
            showroomRegion: showroomRegion,
            catalogIdentity: $catalogIdentity,
            displayedHero: $displayedHero,
            usesOriginalWeapons: usesOriginalWeapons,
            roster: roster,
            choices: choices,
            selectedOpponent: selectedOpponent,
            previewStageTheme: previewStageTheme,
            activeSquad: activeSquad,
            canStart: canStart,
            hasShowroom: hasShowroom,
            isLobbyActive: isLobbyActive,
            verifiedIndex: verifiedIndex,
            preparedLobbyStage: preparedLobbyStage,
            catalogLoadFailed: catalogLoadFailed,
            stageLoadFailed: stageLoadFailed,
            hasGamepad: hasGamepad,
            bronze: bronze,
            onDismiss: onDismiss,
            onCycleSquadReserve: onCycleSquadReserve,
            onStart: onStart,
            onStartCourtTrial: onStartCourtTrial,
            onStartRiftTower: onStartRiftTower,
            onOpenNetworkEntry: onOpenNetworkEntry,
            onStartCouch2P: onStartCouch2P,
            onStartRemoteQuick: onStartRemoteQuick,
            onStartRemoteInvite: onStartRemoteInvite,
            detail: $detail
        )
        .coordinateSpace(name: "duel.lobby.layout")
        .sheet(isPresented: $showingHeroPreview) {
            DuelLobbyHeroPreviewSheetView(
                hero: hero,
                previewStageTheme: previewStageTheme,
                usesOriginalWeapons: usesOriginalWeapons,
                roster: roster,
                hasShowroom: hasShowroom,
                isLobbyActive: isLobbyActive,
                verifiedIndex: verifiedIndex,
                preparedLobbyStage: preparedLobbyStage,
                catalogLoadFailed: catalogLoadFailed,
                stageLoadFailed: stageLoadFailed,
                catalogIdentity: $catalogIdentity,
                displayedHero: $displayedHero,
                showingHeroPreview: $showingHeroPreview
            )
        }
        .sheet(isPresented: $showingTalentSheet) {
            DuelLobbyTalentSheetView(
                hero: hero,
                bronze: bronze,
                heroTalents: $heroTalents,
                showingTalentSheet: $showingTalentSheet
            )
        }
        .onPreferenceChange(DuelLobbyLayoutFrames.self) { frames in
            // Both measurements share a coordinate space, including the scene
            // extending under the navigation bar and home-indicator safe area.
            guard let stage = frames[.stage], let center = frames[.center],
                  stage.width > 0, stage.height > 0 else {
                showroomRegion = nil
                return
            }
            // Track the unobstructed 3D area. The name and the scroll-free
            // selector sit outside it, and the header is open over the fighter.
            let clear = CGRect(x: center.minX, y: stage.minY,
                               width: center.width, height: center.maxY - stage.minY)
            showroomRegion = CGRect(x: (clear.minX - stage.minX) / stage.width,
                                    y: (clear.minY - stage.minY) / stage.height,
                                    width: clear.width / stage.width, height: clear.height / stage.height)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .modifier(ArenaLandscape())
    }
}

private struct DuelLobbyViewportView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    @Binding var showingTalentSheet: Bool
    @Binding var showingHeroPreview: Bool
    @Binding var bgmMuted: Bool
    let showroomRegion: CGRect?
    @Binding var catalogIdentity: DuelLobbyIdentitySnapshot?
    @Binding var displayedHero: DuelGame.Hero?
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let choices: [DuelGame.Hero]
    let selectedOpponent: DuelGame.Hero
    let previewStageTheme: DuelStageTheme
    let activeSquad: [DuelGame.Hero]
    let canStart: Bool
    let hasShowroom: Bool
    let isLobbyActive: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    let hasGamepad: Bool
    let bronze: Color
    let onDismiss: () -> Void
    let onCycleSquadReserve: (Int) -> Void
    let onStart: (DuelGame.Mode) -> Void
    let onStartCourtTrial: (DuelCourtTrial) -> Void
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var controls = DuelControlPreferences.shared
    @ObservedObject private var tower = DuelRiftTowerStore.shared
    @ObservedObject private var eco = DuelEsportsEcosystemStore.shared
    @ObservedObject private var remote = DuelRemoteOnlineService.shared
    @State private var section: CourtSection = .bout
    @State private var wantsVersus = false
    @State private var wantsPractice = false
    @State private var pendingTrial: DuelCourtTrial?
    @Binding var detail: CourtDetail?

    private let ink = Color(red: 0.026, green: 0.066, blue: 0.076)
    private let paper = Color(red: 0.99, green: 0.95, blue: 0.84)
    private let gold = Color(red: 0.95, green: 0.8, blue: 0.54)
    private let seal = Color(red: 0.72, green: 0.17, blue: 0.11)

    private var signature: CourtSignature { CourtSignature(hero) }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let stacked = size.width < 568 || size.height < 284 || size.width <= size.height || dynamicTypeSize.isAccessibilitySize
            ZStack {
                ink.ignoresSafeArea()
                if UIDevice.current.userInterfaceIdiom == .phone && size.width <= size.height {
                    DuelLobbyOrientationWaitView(bronze: bronze, onDismiss: onDismiss)
                } else if stacked {
                    stackedCourt
                } else {
                    landscapeCourt(size)
                }
            }
            .foregroundStyle(paper)
            .tint(gold)
            .buttonStyle(.plain)
        }
        .sheet(item: $detail, onDismiss: {
            if let trial = pendingTrial {
                pendingTrial = nil
                if canStartCourtTrial { onStartCourtTrial(trial) }
            } else if wantsPractice {
                wantsPractice = false
                if canStart { onStart(.practice) }
            } else if wantsVersus {
                wantsVersus = false
                NotificationCenter.default.post(name: Notification.Name("br20.openSolo8Warriors"), object: nil)
            }
        }) { page in
            detailView(page)
        }
        .onAppear { syncHero(hero) }
        .onChange(of: hero) { next in syncHero(next) }
    }

    private func syncHero(_ next: DuelGame.Hero) {
        // Keep touch and controller selections on the same actor. Do not erase
        // the exact variant selected in the forge when its base hero matches.
        let selected = DuelEsportsEcosystemStore.warriorOption(forId: eco.selectedP1WarriorId)
        let slot = CourtSignature(next).slot
        if selected.baseHeroSlot != slot {
            eco.applyP1Warrior(DuelEsportsEcosystemStore.warriorOption(forId: slot * 4 + (selected.id % 2)))
        }
    }

    @ViewBuilder private func detailView(_ page: CourtDetail) -> some View {
        switch page {
        case .courtTrials:
            CourtTrialSheet(
                hero: hero, opponent: selectedOpponent, difficulty: difficulty,
                difficultyName: difficultyName, stage: stageSelection, available: canStartCourtTrial,
                dismiss: { detail = nil }, choose: { trial in
                    guard canStartCourtTrial, pendingTrial == nil else { return }
                    pendingTrial = trial
                    detail = nil
                }
            )
        case .rules:
            CourtLesson(hero: hero, canPractice: canStart, dismiss: { detail = nil }, practice: {
                wantsPractice = true
                detail = nil
            })
        case .settings, .display:
            DuelSettingsAndStoreSheet(
                initialTab: page == .display ? .gamepadTV : .controls,
                onDismiss: { detail = nil }
            )
        case .match:
            DuelLobbyMatchConfigSheetView(
                hero: hero, opponentHero: $opponentHero, difficulty: $difficulty,
                matchFormat: $matchFormat, stageSelection: $stageSelection,
                roster: roster, selectedOpponent: selectedOpponent, activeSquad: activeSquad,
                bronze: bronze, onCycleSquadReserve: onCycleSquadReserve,
                onDismiss: { detail = nil }
            )
        case .forge:
            DuelNextGen20HubSheet(onLaunchBout: {
                let picked = DuelEsportsEcosystemStore.warriorOption(forId: eco.selectedP1WarriorId)
                if let next = choices.first(where: { CourtSignature($0).slot == picked.baseHeroSlot }) {
                    hero = next
                }
                wantsVersus = true
                detail = nil
            })
        }
    }

    private var courtyard: some View {
        DuelLobbyStageView(
            hero: hero, previewStageTheme: previewStageTheme,
            usesOriginalWeapons: usesOriginalWeapons, roster: roster,
            hasShowroom: hasShowroom, isLobbyActive: isLobbyActive && !showingHeroPreview,
            verifiedIndex: verifiedIndex, preparedLobbyStage: preparedLobbyStage,
            visibleRegion: showroomRegion, catalogLoadFailed: catalogLoadFailed,
            stageLoadFailed: stageLoadFailed, catalogIdentity: $catalogIdentity, displayedHero: $displayedHero
        )
        .background(DuelLobbyFrameReader(region: .stage))
    }

    private func landscapeCourt(_ size: CGSize) -> some View {
        let tight = size.height < 345 || size.width < 670
        let side: CGFloat = tight ? 12 : min(38, size.width * 0.031)
        let panelWidth = min(358, max(221, size.width * 0.327))
        return ZStack {
            courtyard.ignoresSafeArea()
            // Tone the text margins only. Keep the fighter free of tint.
            LinearGradient(stops: [
                .init(color: ink.opacity(0.94), location: 0),
                .init(color: ink.opacity(0.58), location: 0.12),
                .init(color: .clear, location: 0.24),
                .init(color: .clear, location: 0.49),
                .init(color: ink.opacity(0.86), location: 0.65),
                .init(color: ink.opacity(0.98), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
                .ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    masthead
                    Spacer(minLength: 0)
                    utilities
                }
                .background(alignment: .top) {
                    LinearGradient(colors: [ink.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top).allowsHitTesting(false)
                }
                HStack(spacing: side) {
                    characterColumn(height: size.height - 54)
                    VStack(spacing: tight ? 2 : 10) {
                        if remote.isSearching { searchStatus } else { tabs }
                        menuContent(tight: tight)
                    }
                    .frame(width: panelWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("duel.lobby.actions")
                }
            }
            .padding(.horizontal, side)
            .padding(.bottom, tight ? 3 : 9)
        }
    }

    private var stackedCourt: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    masthead
                    Spacer(minLength: 1)
                    utilities
                }
                ZStack {
                    courtyard
                    characterColumn(height: 290)
                }
                .frame(height: 290)
                tabs
                menuContent(tight: false)
                if remote.isSearching { searchStatus }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 20)
        }
    }

    private var masthead: some View {
        HStack(spacing: 10) {
            if DuelBrandIdentity.showsDismissButton { DuelLobbyCloseButton(onDismiss: onDismiss) }
            CourtMonogram()
                .fill(LinearGradient(colors: [paper, bronze], startPoint: .top, endPoint: .bottom))
                .frame(width: 31, height: 31)
                .accessibilityHidden(true)
            Text(DuelBrandIdentity.displayTitle)
                .font(.system(size: 20, weight: .bold, design: .serif))
                .tracking(3).lineLimit(1).minimumScaleFactor(0.65)
        }
        .shadow(color: .black.opacity(0.65), radius: 4, y: 2)
    }

    private var utilities: some View {
        HStack(spacing: 0) {
            utility(bgmMuted ? "speaker.slash" : "speaker.wave.2", label: bgmMuted ? "开启战乐" : "静音战乐",
                    id: "bgmToggle") { bgmMuted.toggle() }
            utility(hasGamepad ? "gamecontroller.fill" : "tv", label: hasGamepad ? "手柄已连接，上下换武者，左右换对手，A 开战，X 练习，Y 联机，打开投屏设置" : "手柄与投屏",
                    id: "gamepadTVButton") { detail = .display }
            utility("slider.horizontal.3", label: "操控、画质与录像", id: "settingsButton") { detail = .settings }
        }
        .fixedSize()
    }

    private func utility(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(paper)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("duel.lobby.\(id)")
    }

    private func characterColumn(height: CGFloat) -> some View {
        let weapon = DuelBrandIdentity.identity(for: hero).zhWeapon
        let nameSize = min(57, max(29, (height - 126) / 3.4))
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack(alignment: .top, spacing: 5) {
                        Text(hero.name.map { String($0) }.joined(separator: "\n"))
                            .font(.system(size: nameSize, weight: .heavy, design: .serif))
                            .multilineTextAlignment(.center)
                            .lineSpacing(0)
                            .minimumScaleFactor(0.65)
                            .accessibilityLabel(hero.name)
                            .accessibilityIdentifier("duel.lobby.selectedHero")
                        Text(weapon.map { String($0) }.joined(separator: "\n"))
                            .font(.system(size: 12, weight: .bold, design: .serif))
                            .foregroundStyle(paper)
                            .padding(.horizontal, 4).padding(.vertical, 7)
                            .background(seal, in: RoundedRectangle(cornerRadius: 2))
                            .overlay(RoundedRectangle(cornerRadius: 2).inset(by: 2).stroke(paper.opacity(0.57), lineWidth: 0.6))
                            .accessibilityLabel(weapon)
                            .accessibilityIdentifier("duel.lobby.weaponIdentity")
                    }
                    .id(hero)
                    .transition(.opacity)
                    .shadow(color: .black.opacity(0.72), radius: 5, y: 2)
                    headgear
                }
                .frame(width: nameSize + 38)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: hero)
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DuelLobbyFrameReader(region: .center))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            rosterStrip
        }
    }

    private var headgear: some View {
        let worn = controls.isHeadgearWorn(for: hero)
        let action = DuelHeroHeadgear.pauseButtonLabel(for: hero, worn: worn)
        return Button {
            controls.toggleHeadgear(for: hero)
            DuelHapticsEngine.shared.play(.uiTick)
        } label: {
            Text(action)
                .font(.system(size: 13, weight: .medium, design: .serif))
                .foregroundStyle(gold).lineLimit(1).minimumScaleFactor(0.72)
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(ink.opacity(0.8))
                .overlay(Rectangle().stroke(bronze.opacity(0.6), lineWidth: 0.6))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("\(hero.name) · \(action)")
        .accessibilityIdentifier("duel.lobby.headgearToggle")
    }

    private var rosterStrip: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { choice in
                let selected = choice == hero
                Button {
                    guard hero != choice else { return }
                    DuelHapticsEngine.shared.play(.uiTick)
                    if choice == selectedOpponent { opponentHero = hero }
                    hero = choice
                } label: {
                    Text(choice.name)
                        .font(.system(size: 16, weight: selected ? .bold : .regular, design: .serif))
                        .tracking(2).lineLimit(1).minimumScaleFactor(0.72)
                        .foregroundStyle(selected ? paper : paper.opacity(0.75))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(alignment: .top) {
                            if selected {
                                LinearGradient(colors: [bronze.opacity(0.34), .clear],
                                               startPoint: .top, endPoint: .bottom)
                                    .overlay(alignment: .top) { Rectangle().fill(gold).frame(height: 1.5) }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .disabled(!roster.isAvailable(choice))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("duel.hero.\(choice.rawValue)")
            }
        }
        .frame(maxWidth: 510)
        .background(ink.opacity(0.78))
        .overlay(alignment: .top) { Rectangle().fill(bronze.opacity(0.35)).frame(height: 0.5) }
        .background(DuelLobbyFrameReader(region: .rail))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("duel.lobby.roster")
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(CourtSection.allCases, id: \.self) { tab in
                let active = tab == section
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { section = tab }
                    DuelHapticsEngine.shared.play(.uiTick)
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 15, weight: active ? .bold : .medium, design: .serif))
                        .tracking(1).foregroundStyle(active ? gold : paper.opacity(0.67))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .bottom) {
                            if active {
                                Rectangle().fill(gold).frame(height: 1)
                                    .overlay { Rectangle().fill(gold).frame(width: 5, height: 5).rotationEffect(.degrees(45)) }
                            }
                        }
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("duel.lobby.section.\(tab.rawValue)")
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(bronze.opacity(0.36)).frame(height: 0.5) }
    }

    @ViewBuilder private func menuContent(tight: Bool) -> some View {
        if section == .bout {
            duelPanel(tight: tight)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    switch section {
                    case .bout: EmptyView()
                    case .trials: trials
                    case .multiplayer: multiplayer
                    case .equipment: equipment
                    }
                }
            }
            .frame(minHeight: 194)
            .id(section)
        }
    }

    private var difficultyName: String {
        switch difficulty {
        case .learning: return "入门"
        case .challenging: return "进阶"
        case .master: return "大师"
        }
    }

    private func duelPanel(tight: Bool) -> some View {
        let solo = matchFormat == .solo1v1
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            Button {
                if solo { detail = .rules } else { detail = .match }
            } label: {
                VStack(alignment: .leading, spacing: tight ? 3 : 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(solo ? "交锋" : "车轮战")
                            .font(.system(size: tight ? 26 : 34, weight: .heavy, design: .serif))
                            .tracking(4)
                        Spacer(minLength: 0)
                        Text(solo ? "反击时机" : "编队")
                            .font(.system(size: 13, weight: .medium, design: .serif))
                            .foregroundStyle(gold)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(gold)
                    }
                    if solo {
                        Text("\(signature.art.name)  ·  \(signature.art.effect)")
                            .font(.system(size: tight ? 13 : 15, weight: .medium, design: .serif))
                            .foregroundStyle(gold)
                            .accessibilityIdentifier("duel.lobby.signature")
                    } else {
                        Text(activeSquad.map(\.name).joined(separator: "   ·   ")).foregroundStyle(gold)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, minHeight: tight ? 54 : 74, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("duel.lobby.clashLesson")
            Spacer(minLength: 0)
            matchSettings
            Button {
                DuelHapticsEngine.shared.play(.uiTick, intensity: 0.9)
                onStart(.versus)
            } label: {
                HStack(spacing: 10) {
                    Text("入阵")
                        .font(.system(size: 21, weight: .heavy, design: .serif))
                        .tracking(7)
                    Image(systemName: "arrow.right").font(.system(size: 16, weight: .medium))
                }
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: tight ? 45 : 54)
                .background {
                    let blade = CourtBlade()
                    blade.fill(LinearGradient(colors: [bronze, gold, paper.opacity(0.96), gold],
                                              startPoint: .bottomLeading, endPoint: .topTrailing))
                        .overlay { blade.stroke(paper.opacity(0.83), lineWidth: 1) }
                        .overlay { blade.stroke(ink.opacity(0.45), lineWidth: 0.7).padding(4) }
                }
                .opacity(canStart ? 1 : 0.44)
                .contentShape(Rectangle())
            }
            .disabled(!canStart)
            .accessibilityLabel("入阵，\(hero.name)对\(selectedOpponent.name)，\(difficultyName)")
            .accessibilityIdentifier("duel.start")
            HStack(spacing: 0) {
                Button { onStart(.practice) } label: {
                    Text("拼刀练习").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                    .accessibilityIdentifier("duel.practice")
                    .accessibilityHint("进入单人练习场，直接练习弹刀和接刃")
                    .disabled(!canStart)
                Rectangle().fill(bronze.opacity(0.4)).frame(width: 1, height: 12)
                Button { detail = .rules } label: {
                    Text("拼刀教学").frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                    .accessibilityIdentifier("duel.tutorial")
            }
            .font(.system(size: 15, weight: .medium, design: .serif))
            .foregroundStyle(paper.opacity(0.9))
        }
    }

    private var matchSettings: some View {
        Button { detail = .match } label: {
            HStack(spacing: 8) {
                Text("对 \(selectedOpponent.name)").fontWeight(.semibold)
                Spacer(minLength: 0)
                Text(difficultyName).foregroundStyle(gold)
                Text(stageSelection.title).foregroundStyle(paper.opacity(0.78))
                Image(systemName: "chevron.down").font(.caption2)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .font(.system(size: 14, design: .serif))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("备战，对手\(selectedOpponent.name)，\(difficultyName)，\(stageSelection.title)")
        .accessibilityIdentifier("duel.lobby.matchConfig")
    }

    private var canStartCourtTrial: Bool {
        isLobbyActive && canStart && !usesOriginalWeapons && selectedOpponent != hero
            && !remote.isSearching && !remote.isConnected && DuelUnityRuntime.shared.shouldUseUnityRenderer
    }

    @ViewBuilder private var trials: some View {
        let run = tower.activeRun
        let resume = run?.hero == hero && run?.isDefeated == false && run?.isCompleted == false
        menuItem("问锋三试", "seal", id: "duel.lobby.courtTrials") { detail = .courtTrials }
            .disabled(!canStartCourtTrial)
            .accessibilityHint(canStartCourtTrial ? "任选一项单局试炼" : "需要启用 Unity 单人对战")
        if !DuelUnityRuntime.shared.shouldUseUnityRenderer {
            Text("问锋三试需启用 Unity 单人对战")
                .font(.footnote)
                .foregroundStyle(gold)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        }
        menuItem(resume ? "续战第\(run?.currentFloor ?? 1)重" : "闯塔", "square.stack.3d.up",
                 id: "duel.lobby.riftTower", action: onStartRiftTower)
        menuItem("每日试炼", "sun.max", id: "duel.lobby.dailyRift") {
            NotificationCenter.default.post(name: Notification.Name("br20.startDailyRift"), object: nil)
        }
        menuItem("踢馆", "flag", id: "duel.lobby.asyncDojo") {
            NotificationCenter.default.post(name: Notification.Name("br20.openAsyncDojo"), object: nil)
        }
        menuItem("宗师选将", "person.3", id: "duel.lobby.soloWarriors") {
            NotificationCenter.default.post(name: Notification.Name("br20.openSolo8Warriors"), object: nil)
        }
    }

    @ViewBuilder private var multiplayer: some View {
        menuItem("同屏双人", "gamecontroller", id: "duel.lobby.couch2p", action: onStartCouch2P)
        menuItem("局域网房间", "network", id: "duel.network.enter", action: onOpenNetworkEntry)
        menuItem("排位匹配", "trophy", id: "duel.lobby.remoteQuick", action: onStartRemoteQuick)
        menuItem("邀请好友", "person.badge.plus", id: "duel.lobby.remoteInvite", action: onStartRemoteInvite)
    }

    @ViewBuilder private var equipment: some View {
        if matchFormat == .solo1v1 {
            menuItem("拼刀教学", "shield", id: "duel.lobby.artLesson") { detail = .rules }
            menuItem("单人练习", "figure.fencing", id: "duel.lobby.artPractice") { onStart(.practice) }
                .disabled(!canStart)
        } else {
            HStack(spacing: 0) {
                ForEach(0..<2, id: \.self) { index in
                    let option = DuelEsportsEcosystemStore.warriorOption(forId: signature.slot * 4 + index)
                    let active = eco.selectedP1WarriorId == option.id
                    Button { eco.applyP1Warrior(option) } label: {
                        Text(option.stanceZh)
                            .font(.system(size: 14, weight: .semibold, design: .serif))
                            .lineLimit(1).minimumScaleFactor(0.72)
                            .foregroundStyle(active ? gold : paper.opacity(0.63))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(active ? bronze.opacity(0.14) : .clear)
                    }
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            menuItem("车轮战天赋", "sparkles", id: "duel.lobby.talents") { showingTalentSheet = true }
        }
        menuItem("锻造与赏金", "hammer", id: "duel.lobby.forgeHub") { detail = .forge }
        menuItem("检视武者", "viewfinder", id: "duel.lobby.openHeroPreview") { showingHeroPreview = true }
    }

    private func menuItem(_ title: String, _ icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(gold)
                Text(title).font(.system(size: 17, weight: .medium, design: .serif))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(bronze)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .overlay(alignment: .bottom) { Rectangle().fill(bronze.opacity(0.22)).frame(height: 0.5) }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
        .disabled(!canStart && section != .equipment)
    }

    private var searchStatus: some View {
        HStack {
            ProgressView().tint(gold)
            Text(remote.statusText.isEmpty ? "搜索对手中" : remote.statusText).lineLimit(1)
            Button("取消") { remote.disconnect() }.frame(minHeight: 44).foregroundStyle(gold)
        }
        .font(.caption)
    }
}

private enum CourtSection: String, CaseIterable {
    case bout = "对决", trials = "试炼", multiplayer = "联机", equipment = "武备"
}

private enum CourtDetail: String, Identifiable {
    case rules, match, forge, settings, display, courtTrials
    var id: String { rawValue }
}

private struct CourtTrialSheet: View {
    let hero: DuelGame.Hero
    let opponent: DuelGame.Hero
    let difficulty: DuelGame.Difficulty
    let difficultyName: String
    let stage: DuelStageSelection
    let available: Bool
    let dismiss: () -> Void
    let choose: (DuelCourtTrial) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    private let ink = Color(red: 0.026, green: 0.066, blue: 0.076)
    private let gold = Color(red: 0.95, green: 0.8, blue: 0.54)
    private let paper = Color(red: 0.99, green: 0.95, blue: 0.84)
    private let seals = "达标获一印，取胜再得一印。胜时剩余生命至少 60% 可获三印。"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    Text("\(hero.name)  对  \(opponent.name)（电脑）    ·    \(difficultyName)    ·    \(stage.title)")
                        .font(.system(.subheadline, design: .serif).weight(.semibold))
                        .foregroundStyle(gold)
                        .accessibilityIdentifier("duel.trials.match")
                    Text("单局定胜负，任选一试。\(seals)")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("duel.trials.scoring")
                    VStack(spacing: 0) {
                        ForEach(DuelCourtTrial.allCases) { trial in
                            Divider().overlay(gold.opacity(0.35))
                            trialButton(trial)
                        }
                        Divider().overlay(gold.opacity(0.35))
                    }
                    Text(available ? "个人最佳按武者与难度分别记录。" : "需要启用 Unity 单人对战后才能挑战。")
                        .font(.footnote).foregroundStyle(paper.opacity(0.77))
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(paper)
            .background(ink.ignoresSafeArea())
            .navigationTitle("问锋三试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回", action: dismiss)
                        .accessibilityIdentifier("duel.trials.close")
                }
            }
        }
        .tint(gold)
        .preferredColorScheme(.dark)
    }

    private func trialButton(_ trial: DuelCourtTrial) -> some View {
        let score = trial.best(hero: hero, difficulty: difficulty)
        return Button {
            choose(trial)
        } label: {
            HStack(spacing: 12) {
                if !textSize.isAccessibilitySize {
                    Image(systemName: trial.symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(gold)
                        .frame(width: 30)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(trial.title)
                        .font(.system(.headline, design: .serif))
                    Text(trial.task)
                        .font(.subheadline)
                        .foregroundStyle(paper.opacity(0.83))
                        .fixedSize(horizontal: false, vertical: true)
                    if textSize.isAccessibilitySize { scoreLabel(score) }
                }
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize { scoreLabel(score) }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(gold)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(trial.title)，\(trial.task)")
        .accessibilityValue("\(hero.name)，\(difficultyName)，个人最佳 \(score) 印，共三印")
        .accessibilityHint("开始一局手动对战")
        .accessibilityIdentifier("duel.trials.\(trial.rawValue)")
    }

    private func scoreLabel(_ score: Int) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Image(systemName: index < score ? "seal.fill" : "seal")
                        .foregroundStyle(gold.opacity(index < score ? 1 : 0.5))
                }
            }
            .font(.caption)
            Text("最佳 \(score) 印").font(.caption.monospacedDigit()).foregroundStyle(gold)
        }
        .fixedSize()
    }
}

private struct CourtMonogram: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        p.move(to: pt(0.54,0)); p.addLine(to: pt(0.57,0.16)); p.addLine(to: pt(0.55,0.7))
        p.addLine(to: pt(0.91,0.67)); p.addLine(to: pt(1,0.76)); p.addLine(to: pt(0.01,0.84))
        p.addLine(to: pt(0.1,0.73)); p.addLine(to: pt(0.44,0.71)); p.addLine(to: pt(0.45,0.19)); p.closeSubpath()
        p.move(to: pt(0,0.12)); p.addLine(to: pt(0.4,0.4)); p.addLine(to: pt(0.4,0.56)); p.closeSubpath()
        p.move(to: pt(1,0.04)); p.addLine(to: pt(0.63,0.47)); p.addLine(to: pt(0.63,0.32)); p.closeSubpath()
        p.move(to: pt(0.45,0.86)); p.addLine(to: pt(0.55,0.85)); p.addLine(to: pt(0.5,1)); p.closeSubpath()
        return p
    }
}

private struct CourtBlade: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 14, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - 14, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

private struct CourtSignature {
    let slot: Int
    let art: DuelCourtArt
    private let detail: String

    init(_ hero: DuelGame.Hero) {
        art = DuelCourtArt.route(hero)
        switch hero {
        case .wuYong:
            slot = 0
            detail = "前＋武器「逐浪」追退敌，下＋武器「掠沙」破站防。直接按武器出「回锋」，命中后按住御能提前转防。"
        case .gale:
            slot = 1
            detail = "被挡时削去 490 点架势。"
        case .ember:
            slot = 2
            detail = "留出一段距离再反击。"
        case .liu:
            slot = 3
            detail = "近身命中最多夺取 130 点架势。"
        }
    }

    var explanation: String {
        "弹刀或接刃成功后，在 24 帧（0.4 秒）内按「武器」使出「\(art.name)」。\(art.effect)。\(detail)"
    }

    static let guardTip = "落刃前点「御」弹刀，提前按住则格挡。连续点御会缩短弹刀时机。"
    static let catchTip = "轻点「影」接刃，满气自动强化至 26 帧。强化时接住才耗尽影能，额外削去 100 点架势。接空会露出破绽，「影」仍会冷却。"
    static let crossing = "撞刀时前压克回中，后卸克前压，回中克后卸。架势不足会自动守线。站稳长按武器出重斩，再向前推。双方前压且重斩方架势高于 120，重斩多花 48 点架势，抢先 6 帧。刀弹开后仍能改招。对手抢斩时，按住「御」转守或点「影」接刃。接空会短暂失防。后拉点「远」能撤步，贴身时仍可能被追上。大师局可连压两次，第三次回中截后卸。"
    static let tactics = "进攻被挡也能削减架势。对手崩架时，靠近按「武器」处决。点「远」向前探步，后拉点「远」后撤。"
}

/// These are three independent training situations, not successive inputs.
/// The two catch situations use the same single button as the match.
private enum CourtDefense: String, CaseIterable {
    case guardTap = "御 · 弹刀"
    case catchBlade = "影 · 接刃"
    case chargedCatch = "影 · 满气"

    var button: String { self == .guardTap ? "御" : "影" }
    var success: String {
        switch self {
        case .guardTap: return "弹刀"
        case .catchBlade: return "接刃"
        case .chargedCatch: return "强化接刃"
        }
    }

    // SF4CourtTempo.GuardPress and SF4CombatEngine.CatchWindow run at 60 Hz.
    // Uncharged catches have two startup ticks. A full meter removes that delay.
    var ticks: Int {
        switch self {
        case .guardTap: return 7
        case .catchBlade: return 15
        case .chargedCatch: return 26
        }
    }
    var startupTicks: Int { self == .catchBlade ? 2 : 0 }

    var introduction: String {
        switch self {
        case .guardTap: return "点御弹刀，长按格挡"
        case .catchBlade: return "点影接刃，留出两帧起手"
        case .chargedCatch: return "满气点影，接住才耗气"
        }
    }

    func prompt(slow: Bool) -> String {
        let scale = (slow ? 2.0 : 1.0) * 1000 / 60
        let ahead = Int((Double(ticks) * scale).rounded())
        let startup = Int((Double(startupTicks) * scale).rounded())
        let interval = startup == 0 ? "\(ahead) 毫秒内" : "\(startup) 至 \(ahead) 毫秒"
        return (slow ? "慢练" : "实速") + "  ·  落刀前 \(interval)点「\(button)」"
    }
}

/// A single strike on the same monotonic time base as UITouch.timestamp.
/// Timing is independent of SwiftUI updates, animation rate and display refresh.
private struct CourtStrike {
    enum Outcome { case approaching, hit, late, released, blocked, whiffed, deflected, countered }
    let defense: CourtDefense
    let start: TimeInterval
    let impact: TimeInterval
    let windowOpens: TimeInterval
    let windowCloses: TimeInterval
    let deadline: TimeInterval
    private(set) var guardDown: TimeInterval?
    private(set) var guardUp: TimeInterval?
    private(set) var counter: TimeInterval?

    init(start: TimeInterval, windup: TimeInterval, slow: Bool, defense: CourtDefense) {
        let scale = slow ? 2.0 : 1.0
        self.defense = defense
        self.start = start
        impact = start + windup * scale
        windowOpens = impact - Double(defense.ticks) / 60.0 * scale
        windowCloses = impact - Double(defense.startupTicks) / 60.0 * scale
        deadline = impact + 24.0 / 60.0 * scale
    }

    mutating func defend(_ down: Bool, at time: TimeInterval) {
        guard time >= start && time <= deadline else { return }
        if down {
            // One press per strike. Repeated taps cannot refresh a mistimed guard.
            if guardDown == nil { guardDown = time }
        } else if let guardDown, time >= guardDown && guardUp == nil {
            guardUp = time
        }
    }

    mutating func attack(at time: TimeInterval) {
        guard time <= deadline, outcome(at: time) == .deflected else { return }
        counter = time
    }

    func outcome(at time: TimeInterval) -> Outcome {
        guard time >= impact else { return .approaching }
        guard let guardDown else { return .hit }
        if guardDown > windowCloses { return .late }
        if guardDown >= windowOpens { return counter == nil ? .deflected : .countered }
        guard defense == .guardTap else { return .whiffed }
        return (guardUp ?? .infinity) >= impact ? .blocked : .released
    }

    func feedback(at time: TimeInterval, title: String) -> String {
        let ms = Int((abs((guardDown ?? impact) - impact) * 1000).rounded())
        let lead = ms == 0 ? "正中" : "提前 \(ms) 毫秒"
        switch outcome(at: time) {
        case .approaching:
            if let guardDown {
                if defense != .guardTap {
                    if time > guardDown + (impact - windowOpens) { return "接空  ·  冷却中" }
                    return defense.success + "中"
                }
                if guardDown >= windowOpens { return "迎刀" }
                return guardUp == nil ? "按住「御」，等刀落下" : "松手过早"
            }
            if time < windowOpens { return "看准金线" }
            return time <= windowCloses ? "点「\(defense.button)」" : "来刀已至"
        case .hit: return time < deadline ? "来刀已至" : "未出手，再试一次"
        case .late:
            let late = Int((((guardDown ?? impact) - windowCloses) * 1000).rounded())
            return "未接住  ·  晚了 \(max(1, late)) 毫秒"
        case .released: return "过早松手  ·  \(lead)按下"
        case .blocked: return "格挡  ·  \(lead)，再晚些按"
        case .whiffed: return "接空  ·  \(lead)，不耗气但有破绽"
        case .deflected:
            if time < deadline { return "\(defense.success)  ·  按武器反击" }
            return "\(defense.success)  ·  \(lead)，错过反击"
        case .countered:
            let delay = Int((((counter ?? impact) - impact) * 1000).rounded())
            return "\(title)  ·  \(lead)\(defense.success)，\(delay) 毫秒反击"
        }
    }
}

/// Capture the down edge, including taps released before contact. A SwiftUI
/// Button normally fires on release and would misjudge a held guard.
private struct CourtTouchPad: UIViewRepresentable {
    let title: String
    let identifier: String
    let onTouch: (Bool, TimeInterval) -> Void

    final class Pad: UIControl {
        var onTouch: ((Bool, TimeInterval) -> Void)?

        override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
            onTouch?(true, touch.timestamp)
            return true
        }

        override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
            onTouch?(false, touch?.timestamp ?? CACurrentMediaTime())
        }

        override func cancelTracking(with event: UIEvent?) {
            onTouch?(false, event?.timestamp ?? CACurrentMediaTime())
        }

        override func accessibilityActivate() -> Bool {
            let now = CACurrentMediaTime()
            onTouch?(true, now)
            onTouch?(false, now)
            return true
        }
    }

    func makeUIView(context: Context) -> Pad {
        let pad = Pad()
        pad.isAccessibilityElement = true
        pad.accessibilityTraits = .button
        return pad
    }

    func updateUIView(_ pad: Pad, context: Context) {
        pad.accessibilityLabel = title
        pad.accessibilityIdentifier = identifier
        pad.onTouch = onTouch
    }
}

private struct CourtLesson: View {
    let hero: DuelGame.Hero
    let canPractice: Bool
    let dismiss: () -> Void
    let practice: () -> Void
    @State private var defense: CourtDefense = .guardTap
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var strike: CourtStrike?
    @State private var running = false
    @State private var slow = UIAccessibility.isVoiceOverRunning
    @AccessibilityFocusState private var focusedPad: String?
    private var signature: CourtSignature { CourtSignature(hero) }
    private let gold = Color(red: 0.95, green: 0.8, blue: 0.54)
    private let jade = Color(red: 0.56, green: 0.9, blue: 0.79)
    private let ink = Color(red: 0.026, green: 0.066, blue: 0.076)

    private func start() {
        strike = CourtStrike(start: CACurrentMediaTime(), windup: .random(in: 1.16...1.62), slow: slow, defense: defense)
        running = true
    }

    private func reset() {
        strike = nil
        running = false
    }

    private func trackStrike() async {
        guard let attempt = strike else { return }
        if UIAccessibility.isVoiceOverRunning { focusedPad = "guard" }
        do {
            // A light warning affords reaction time even with Reduce Motion.
            let warning = attempt.windowOpens - (slow ? 0.25 : 0.13)
            try await waitUntil(warning)
            guard strike?.start == attempt.start else { return }
            DuelHapticsEngine.shared.play(.uiTick)
            try await waitUntil(attempt.impact)
            guard let current = strike, current.start == attempt.start else { return }
            switch current.outcome(at: attempt.impact) {
            case .deflected, .countered:
                DuelHapticsEngine.shared.play(.perfectParry)
                if UIAccessibility.isVoiceOverRunning { focusedPad = "weapon" }
            case .blocked: DuelHapticsEngine.shared.play(.blockParry)
            default: DuelHapticsEngine.shared.play(.lightTap)
            }
            try await waitUntil(attempt.deadline)
            guard let result = strike, result.start == attempt.start else { return }
            running = false
            if UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .announcement,
                                     argument: result.feedback(at: result.deadline, title: signature.art.name))
            }
        } catch { /* Leaving the lesson or restarting cancels the old cue. */ }
    }

    private func waitUntil(_ target: TimeInterval) async throws {
        let seconds = max(0, target - CACurrentMediaTime())
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 7) {
                Picker("演练情境", selection: $defense) {
                    ForEach(CourtDefense.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("duel.lesson.defense")
                .onChange(of: defense) { _ in reset() }
                Text(defense.prompt(slow: slow))
                    .font(.subheadline).foregroundStyle(gold)
                    .lineLimit(1).minimumScaleFactor(0.78)
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !running)) { _ in
                    readout(at: CACurrentMediaTime())
                }
                controls
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(reduceMotion || UIAccessibility.isVoiceOverRunning
                             ? "轻震后稍等一瞬，点「\(defense.button)」。"
                             : "金色区间点「\(defense.button)」，反击时点「武器」。")
                        Text("\(hero.name)  ·  \(signature.explanation)").foregroundStyle(jade)
                        Text(CourtSignature.guardTip)
                        Text(CourtSignature.catchTip)
                        Text(CourtSignature.crossing)
                        Text(CourtSignature.tactics)
                        Text("慢练只在演示中放慢来刀，练习场与对局均为实速。").foregroundStyle(.secondary)
                        Button("进入单人拼刀练习", action: practice)
                            .foregroundStyle(gold)
                            .frame(minHeight: 44)
                            .disabled(!canPractice)
                            .accessibilityIdentifier("duel.lesson.practice")
                    }
                    .font(.subheadline)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 7)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .frame(maxWidth: 660)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(ink.ignoresSafeArea())
            .navigationTitle("拼刀教学")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(slow ? "切至实速" : "切至慢练") {
                        reset()
                        slow.toggle()
                    }
                    .accessibilityIdentifier("duel.lesson.speed")
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成", action: dismiss) }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: strike?.start) { await trackStrike() }
        .onChange(of: scenePhase) { if $0 != .active { reset() } }
    }

    private func readout(at now: TimeInterval) -> some View {
        let preview = CourtStrike(start: 0, windup: 1.4, slow: slow, defense: defense)
        let attempt = strike ?? preview
        let instant = strike == nil ? preview.start : (running ? now : attempt.deadline)
        let result = attempt.outcome(at: instant)
        let success = result == .deflected || result == .countered
        let text = strike == nil ? defense.introduction : attempt.feedback(at: instant, title: signature.art.name)
        return VStack(spacing: 5) {
            Text(text)
                .font(.system(size: 20, weight: .bold, design: .serif))
                .lineLimit(1).minimumScaleFactor(0.62).monospacedDigit()
                .foregroundStyle(success ? jade : .white)
                .accessibilityIdentifier("duel.lesson.result")
            meter(attempt, now: instant, success: success)
        }
    }

    private func meter(_ attempt: CourtStrike, now: TimeInterval, success: Bool) -> some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width - 12)
            let duration = attempt.deadline - attempt.start
            let hit = width * CGFloat((attempt.impact - attempt.start) / duration)
            let open = width * CGFloat((attempt.windowOpens - attempt.start) / duration)
            let position = width * CGFloat(min(1, max(0, (now - attempt.start) / duration)))
            let close = width * CGFloat((attempt.windowCloses - attempt.start) / duration)
            let inWindow = now >= attempt.windowOpens && now <= attempt.windowCloses
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.18)).frame(height: 2)
                Rectangle().fill(gold.opacity(inWindow ? 1 : 0.54))
                    .frame(width: close - open, height: 11).offset(x: open)
                Rectangle().fill(jade.opacity(success ? 0.65 : 0.12))
                    .frame(width: width - hit, height: 6).offset(x: hit)
                Rectangle().fill(.white).frame(width: 2, height: 26).offset(x: hit - 1)
                if !reduceMotion {
                    Rectangle().fill(success ? jade : .white)
                        .frame(width: 8, height: 8).rotationEffect(.degrees(45))
                        .shadow(color: gold, radius: 4)
                        .offset(x: (success ? position : min(position, hit)) - 4)
                }
                if let pressed = attempt.guardDown {
                    let x = width * CGFloat((pressed - attempt.start) / duration)
                    Rectangle().fill(success ? jade : gold)
                        .frame(width: 3, height: 19).offset(x: x - 1.5)
                }
            }
            .frame(width: width, height: 26)
            .padding(.horizontal, 6)
        }
        .frame(height: 26)
        .accessibilityHidden(true)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button(action: start) {
                Text(strike == nil ? "开练" : "再来")
                    .frame(minWidth: 70, minHeight: 50)
                    .background(gold, in: CourtBlade())
                    .foregroundStyle(ink)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("duel.lesson.start")
            pad(defense.button, id: "guard", active: running && strike?.guardDown != nil && strike?.guardUp == nil) { down, time in
                strike?.defend(down, at: time)
            }
            pad("武器", id: "weapon", active: strike?.counter != nil) { down, time in
                guard down, strike?.counter == nil else { return }
                strike?.attack(at: time)
                if strike?.counter != nil { DuelHapticsEngine.shared.play(.katanaSharp) }
            }
        }
        .font(.system(size: 18, weight: .semibold, design: .serif))
    }

    private func pad(_ title: String, id: String, active: Bool,
                     onTouch: @escaping (Bool, TimeInterval) -> Void) -> some View {
        Text(title)
            .foregroundStyle(active ? jade : gold)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background((active ? jade : gold).opacity(active ? 0.2 : 0.07))
            .overlay(Rectangle().stroke(active ? jade : gold.opacity(0.65), lineWidth: 1))
            .accessibilityHidden(true)
            .overlay {
                CourtTouchPad(title: title, identifier: "duel.lesson.\(id)", onTouch: onTouch)
                    .accessibilityFocused($focusedPad, equals: id)
            }
            .accessibilityHidden(!running)
            .allowsHitTesting(running)
            .opacity(running ? 1 : 0.62)
    }
}

private struct DuelLobbyOrientationWaitView: View {
    let bronze: Color
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                DuelLobbyCloseButton(onDismiss: onDismiss)
                Spacer()
            }
            Spacer()
            ProgressView().tint(bronze)
                .accessibilityIdentifier("duel.lobby.orientationTransition")
            Text("正在进入横屏大厅…").font(.callout)
            Spacer()
        }
        .padding(16)
    }
}

private struct DuelLobbyStageView: View {
    let hero: DuelGame.Hero
    let previewStageTheme: DuelStageTheme
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let hasShowroom: Bool
    let isLobbyActive: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    let visibleRegion: CGRect?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    @Binding var catalogIdentity: DuelLobbyIdentitySnapshot?
    @Binding var displayedHero: DuelGame.Hero?
    @ObservedObject private var controlPrefs = DuelControlPreferences.shared

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.075, blue: 0.09)
            if (!usesOriginalWeapons || (verifiedIndex != nil && preparedLobbyStage != nil)) && hasShowroom && isLobbyActive {
                DuelLobbyPreview(hero: hero, stageTheme: previewStageTheme,
                    headgearWorn: controlPrefs.isHeadgearWorn(for: hero),
                    requiresIntendedCharacter: usesOriginalWeapons,
                    verifiedIndex: verifiedIndex, preparedAutumnLobby: preparedLobbyStage, visibleRegion: visibleRegion,
                    onCatalogIdentity: { catalogIdentity = $0 },
                    onSelectedHero: { displayedHero = $0 })
                    .opacity(!usesOriginalWeapons || (roster.isAvailable(hero) && displayedHero == hero) ? 1 : 0)
                    .accessibilityIdentifier("duel.lobby.preview")
            }
            if usesOriginalWeapons && (!roster.isAvailable(hero) || displayedHero != hero) {
                Text(
                    DuelLobbyCopy.readinessMessage(
                        for: hero,
                        catalogLoadFailed: catalogLoadFailed,
                        stageLoadFailed: stageLoadFailed,
                        verifiedIndex: verifiedIndex,
                        hasShowroom: hasShowroom,
                        catalogIdentity: catalogIdentity
                    )
                )
                .font(.callout).foregroundStyle(.white.opacity(0.75))
                .accessibilityIdentifier("duel.lobby.preparing")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("duel.lobby.showroom")
    }
}

private struct DuelLobbyHeroPreviewSheetView: View {
    let hero: DuelGame.Hero
    let previewStageTheme: DuelStageTheme
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let hasShowroom: Bool
    let isLobbyActive: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    @Binding var catalogIdentity: DuelLobbyIdentitySnapshot?
    @Binding var displayedHero: DuelGame.Hero?
    @Binding var showingHeroPreview: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                DuelLobbyStageView(
                    hero: hero,
                    previewStageTheme: previewStageTheme,
                    usesOriginalWeapons: usesOriginalWeapons,
                    roster: roster,
                    hasShowroom: hasShowroom,
                    isLobbyActive: isLobbyActive,
                    verifiedIndex: verifiedIndex,
                    preparedLobbyStage: preparedLobbyStage,
                    visibleRegion: nil,
                    catalogLoadFailed: catalogLoadFailed,
                    stageLoadFailed: stageLoadFailed,
                    catalogIdentity: $catalogIdentity,
                    displayedHero: $displayedHero
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text("拖动旋转 · 双指缩放").font(.footnote)
                    .accessibilityIdentifier("duel.lobby.gestureHelp")
            }
            .navigationTitle(hero.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingHeroPreview = false }
                        .accessibilityIdentifier("duel.lobby.closeHeroPreview")
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct DuelLobbyTalentSheetView: View {
    let hero: DuelGame.Hero
    let bronze: Color
    @Binding var heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    @Binding var showingTalentSheet: Bool

    var body: some View {
        let loadout = heroTalents[hero] ?? .standard
        let tiers = DuelHeroTalent.tiers(for: hero)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("每重可任选其一强化流派，再次点击可恢复经典平衡。联机与录像均完整同步。")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                    ForEach(tiers) { tier in
                        let current = loadout[tier: tier.id]
                        VStack(alignment: .leading, spacing: 8) {
                            Text(tier.label)
                                .font(.caption.weight(.heavy)).tracking(1.5)
                                .foregroundStyle(bronze)
                            HStack(spacing: 10) {
                                talentOptionCard(tier: tier.id, option: tier.left, selected: current == .left)
                                talentOptionCard(tier: tier.id, option: tier.right, selected: current == .right)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.06, green: 0.07, blue: 0.09).ignoresSafeArea())
            .navigationTitle("\(hero.name) · 武者天赋")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置经典") {
                        heroTalents[hero] = .standard
                    }
                    .accessibilityIdentifier("duel.talents.reset")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingTalentSheet = false }
                        .accessibilityIdentifier("duel.talents.done")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func talentOptionCard(tier: Int, option: DuelHeroTalent.Option, selected: Bool) -> some View {
        Button {
            var current = heroTalents[hero] ?? .standard
            current[tier: tier] = (current[tier: tier] == option.branch) ? .none : option.branch
            heroTalents[hero] = current
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(option.title).font(.subheadline.bold()).foregroundStyle(.white)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(bronze)
                    }
                }
                Text(option.summary)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.78))
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
            .padding(10)
            .background(selected ? bronze.opacity(0.26) : Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(selected ? bronze : Color.white.opacity(0.18), lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duel.talent.\(tier).\(option.branch.rawValue)")
    }
}

private struct DuelLobbyCloseButton: View {
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            Image(systemName: "chevron.backward")
                .font(.headline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回小游戏")
        .accessibilityIdentifier("duel.lobby.close")
    }
}

private struct DuelLobbyFrameReader: View {
    let region: DuelLobbyLayoutRegion

    var body: some View {
        GeometryReader { geometry in
            Color.clear.preference(key: DuelLobbyLayoutFrames.self,
                                   value: [region: geometry.frame(in: .named("duel.lobby.layout"))])
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DuelLobbySectionTitleView: View {
    let title: String
    let bronze: Color

    var body: some View {
        Text(title).font(.caption.weight(.semibold)).tracking(2).foregroundStyle(bronze)
    }
}

private struct DuelLobbyMatchConfigSheetView: View {
    let hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    let roster: DuelLocalRoster
    let selectedOpponent: DuelGame.Hero
    let activeSquad: [DuelGame.Hero]
    let bronze: Color
    let onCycleSquadReserve: (Int) -> Void
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DuelLobbyOpponentPickerView(
                        hero: hero,
                        roster: roster,
                        selectedOpponent: selectedOpponent,
                        opponentHero: $opponentHero,
                        bronze: bronze
                    )
                    DuelLobbyDifficultyPickerView(difficulty: $difficulty, bronze: bronze)
                    DuelLobbyMatchFormatPickerView(
                        matchFormat: $matchFormat,
                        activeSquad: activeSquad,
                        bronze: bronze,
                        onCycleSquadReserve: onCycleSquadReserve
                    )
                    DuelLobbyStagePickerView(stageSelection: $stageSelection, bronze: bronze)
                    if matchFormat == .solo1v1 {
                        Divider().overlay(bronze.opacity(0.32))
                        VStack(alignment: .leading, spacing: 6) {
                            DuelLobbySectionTitleView(title: "\(hero.name) · 拼刀与反击", bronze: bronze)
                            DuelLobbySkillHelpView(hero: hero)
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.06, green: 0.07, blue: 0.09).ignoresSafeArea())
            .navigationTitle("备战配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", action: onDismiss)
                        .accessibilityIdentifier("duel.lobby.matchConfig.done")
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct DuelLobbyDifficultyPickerView: View {
    @Binding var difficulty: DuelGame.Difficulty
    let bronze: Color

    private let options: [(DuelGame.Difficulty, String)] = [
        (.learning, "入门"),
        (.challenging, "进阶"),
        (.master, "大师")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DuelLobbySectionTitleView(title: "剑道难度", bronze: bronze)
            HStack(spacing: 4) {
                ForEach(options, id: \.0) { level, title in
                    difficultyChip(level: level, title: title)
                }
            }
        }
    }

    private func difficultyChip(level: DuelGame.Difficulty, title: String) -> some View {
        let active: Bool = difficulty == level
        let weight: Font.Weight = active ? .black : .semibold
        let fg: Color = active ? .black : Color.white.opacity(0.82)
        let bg: Color = active ? bronze : Color.black.opacity(0.45)
        let border: Color = active ? bronze : bronze.opacity(0.24)
        let traits: AccessibilityTraits = active ? .isSelected : []
        return Button {
            DuelHapticsEngine.shared.play(.uiTick)
            difficulty = level
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: weight, design: .serif))
                .foregroundStyle(fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(bg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(traits)
    }
}

private struct DuelLobbyMatchFormatPickerView: View {
    @Binding var matchFormat: DuelMatchFormat
    let activeSquad: [DuelGame.Hero]
    let bronze: Color
    let onCycleSquadReserve: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DuelLobbySectionTitleView(title: "对战赛制", bronze: bronze)
            HStack(spacing: 6) {
                formatTab("1v1 单挑", target: .solo1v1)
                formatTab("3v3 车轮战", target: .squad3v3)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("duel.lobby.format")
            if matchFormat == .squad3v3 {
                HStack(spacing: 4) {
                    ForEach(Array(activeSquad.enumerated()), id: \.offset) { idx, member in
                        squadMemberChip(idx: idx, member: member)
                    }
                }
            }
        }
    }

    private func squadMemberChip(idx: Int, member: DuelGame.Hero) -> some View {
        let isLead: Bool = idx == 0
        let bg: Color = isLead ? bronze.opacity(0.32) : Color.white.opacity(0.08)
        let border: Color = isLead ? bronze : Color.white.opacity(0.20)
        let a11yText: String = isLead ? "首发武者 \(member.name)" : "点击切换第 \(idx + 1) 位接力武者：\(member.name)"
        return Button {
            guard idx > 0 else { return }
            onCycleSquadReserve(idx)
        } label: {
            Text("\(idx + 1).\(member.name)")
                .font(.system(size: 10, weight: .bold, design: .serif))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4.5)
                .background(bg, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(border, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(isLead)
        .accessibilityLabel(a11yText)
        .accessibilityIdentifier("duel.lobby.squad.\(idx)")
    }

    private func formatTab(_ title: String, target: DuelMatchFormat) -> some View {
        let active: Bool = matchFormat == target
        let weight: Font.Weight = active ? .black : .semibold
        let fg: Color = active ? .black : Color.white.opacity(0.84)
        let bg: Color = active ? bronze : Color.black.opacity(0.45)
        let border: Color = active ? bronze : bronze.opacity(0.28)
        let traits: AccessibilityTraits = active ? .isSelected : []
        return Button {
            DuelHapticsEngine.shared.play(.uiTick)
            matchFormat = target
        } label: {
            Text(title)
                .font(.system(size: 11, weight: weight, design: .serif))
                .foregroundStyle(fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(bg, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(border, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(traits)
    }
}

private struct DuelLobbyOpponentPickerView: View {
    let hero: DuelGame.Hero
    let roster: DuelLocalRoster
    let selectedOpponent: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    let bronze: Color

    var body: some View {
        let opponents = roster.opponents(for: hero)
        if !opponents.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                DuelLobbySectionTitleView(title: "宿敌对手", bronze: bronze)
                HStack(spacing: 4) {
                    ForEach(opponents, id: \.self) { opp in
                        opponentChip(opp)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("duel.opponent")
            }
        }
    }

    private func opponentChip(_ opp: DuelGame.Hero) -> some View {
        let active: Bool = selectedOpponent == opp
        let weight: Font.Weight = active ? .black : .semibold
        let fg: Color = active ? .black : Color.white.opacity(0.84)
        let bg: Color = active ? bronze : Color.black.opacity(0.45)
        let border: Color = active ? bronze : bronze.opacity(0.24)
        let traits: AccessibilityTraits = active ? .isSelected : []
        return Button {
            DuelHapticsEngine.shared.play(.uiTick)
            opponentHero = opp
        } label: {
            Text(opp.name)
                .font(.system(size: 10, weight: weight, design: .serif))
                .foregroundStyle(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .padding(.horizontal, 2)
                .background(bg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(border, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(traits)
    }
}

private struct DuelLobbyStagePickerView: View {
    @Binding var stageSelection: DuelStageSelection
    let bronze: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DuelLobbySectionTitleView(title: "决斗舞台", bronze: bronze)
            Menu {
                ForEach(DuelStageTheme.allCases) { theme in
                    Button {
                        stageSelection = .fixed(theme)
                        Task(priority: .utility) {
                            await DuelEnvironmentAssetCache.prewarmStageAsync(theme: theme)
                        }
                    } label: {
                        Label(theme.title, systemImage: stageSelection == .fixed(theme) ? "checkmark" : "mountain.2")
                    }
                }
                Divider()
                Button {
                    stageSelection = .random
                } label: {
                    Label("随机舞台", systemImage: stageSelection == .random ? "checkmark" : "shuffle")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: stageSelection == .random ? "shuffle" : "mountain.2.fill")
                        .font(.caption)
                        .foregroundStyle(bronze)
                    Text(stageSelection.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(bronze.opacity(0.35), lineWidth: 0.9))
            }
            .accessibilityLabel("选择决斗舞台：\(stageSelection.title)")
            .accessibilityIdentifier("duel.lobby.stage")
        }
    }
}

private struct DuelLobbySkillHelpView: View {
    let hero: DuelGame.Hero

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CourtSignature.guardTip)
            Text(CourtSignature.catchTip)
            Text(CourtSignature(hero).explanation)
                .foregroundStyle(Color(red: 0.56, green: 0.9, blue: 0.79))
                .accessibilityIdentifier("duel.skillHelp")
            Text(CourtSignature.crossing)
            Text(CourtSignature.tactics)
        }
        .font(.subheadline)
        .foregroundStyle(.white.opacity(0.82))
    }
}

private struct DuelLobbyPrewarmModifier: ViewModifier {
    let usesOriginalWeapons: Bool
    let hero: DuelGame.Hero
    let opponentHero: DuelGame.Hero
    let selectedOpponent: DuelGame.Hero
    let roster: DuelLocalRoster
    let isLobbyActive: Bool
    @Binding var catalogIdentity: DuelLobbyIdentitySnapshot?
    @Binding var verifiedIndex: DuelWeaponAssetIndex?
    @Binding var catalogLoadFailed: Bool
    @Binding var preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    @Binding var stageLoadFailed: Bool

    func body(content: Content) -> some View {
        content
            .task {
                if !usesOriginalWeapons {
                    DuelOriginalSound.shared.prewarmAsync()
                    DuelAdaptiveBGM.shared.prewarmAsync()
                    DuelHapticsEngine.shared.prepare()
                    DuelProceduralVFXAssets.startPrewarm()
                    DuelGroundDecalPool.prewarmTextures()
                    DuelHeroPortraitRenderer.shared.prewarm(heroes: [hero, selectedOpponent])
                    DuelCascadeurCharacterAsset.prewarm(heroes: [hero, selectedOpponent])
                    return
                }
                guard verifiedIndex == nil else { return }
                do {
                    let index = try await DuelWeaponAssetIndex.loadBundled()
                    try Task.checkCancellation()
                    // The index authenticated the profiles and their installed GLBs. Selection
                    // need not wait for SceneKit to construct the showroom and its first actor.
                    // Starting a match still requires the actual selected actor to be visible.
                    catalogIdentity = DuelLobbyIdentitySnapshot(verifiedProfiles: index.resolution.profiles,
                        unavailableReasons: index.resolution.unavailableHeroes.mapValues { _ in "角色资源校验未通过" })
                    verifiedIndex = index
                    catalogLoadFailed = false
                } catch {
                    if !Task.isCancelled { catalogLoadFailed = true }
                }
            }
            .onChange(of: hero) { newHero in
                guard !usesOriginalWeapons else { return }
                let opp = roster.opponent(for: newHero, preferred: opponentHero) ?? opponentHero
                DuelCascadeurCharacterAsset.prewarm(heroes: [newHero, opp])
            }
            .onChange(of: opponentHero) { _ in
                guard !usesOriginalWeapons else { return }
                DuelCascadeurCharacterAsset.prewarm(heroes: [hero, selectedOpponent])
            }
            .task(id: isLobbyActive) {
                guard usesOriginalWeapons else { return }
                guard isLobbyActive else { return }
                guard preparedLobbyStage == nil, let url = DuelStageAsset.bundledURL(for: .autumnLobby) else { return }
                do {
                    let prepared = try await DuelStageAsset.prepareAutumnLobby(url: url)
                    try Task.checkCancellation()
                    preparedLobbyStage = prepared
                    stageLoadFailed = false
                } catch {
                    if !Task.isCancelled { stageLoadFailed = true }
                }
            }
    }
}

private struct DuelLobbyAudioGamepadModifier: ViewModifier {
    @ObservedObject var music: DuelMusicLease
    @ObservedObject var gamepad: DuelGamepadMenuMonitor
    let usesOriginalWeapons: Bool
    let matchID: UUID?
    let showingNetworkEntry: Bool
    let bgmMuted: Bool
    @Binding var musicVisible: Bool
    let onGamepadAction: (DuelGamepadMenuAction) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                musicVisible = true
                let lobbyOpen = matchID == nil && !showingNetworkEntry
                if usesOriginalWeapons {
                    music.update(visible: lobbyOpen)
                } else {
                    DuelAdaptiveBGM.shared.setMode(lobbyOpen ? .lobby : .stopped, paused: bgmMuted)
                }
                gamepad.onAction = { action in onGamepadAction(action) }
                gamepad.start()
                gamepad.setMenuActive(lobbyOpen)
            }
            .onDisappear {
                musicVisible = false
                if usesOriginalWeapons {
                    music.update(visible: false)
                } else if matchID == nil && !showingNetworkEntry {
                    DuelAdaptiveBGM.shared.setMode(.stopped)
                }
                gamepad.stop()
            }
            .onChange(of: matchID) { newMatchID in
                let visible = newMatchID == nil && !showingNetworkEntry
                if usesOriginalWeapons {
                    music.update(visible: musicVisible && visible)
                } else {
                    DuelAdaptiveBGM.shared.setMode((musicVisible && visible) ? .lobby : .stopped, paused: bgmMuted)
                }
                gamepad.setMenuActive(visible)
            }
            .onChange(of: showingNetworkEntry) { newShowingNetworkEntry in
                let visible = matchID == nil && !newShowingNetworkEntry
                if usesOriginalWeapons {
                    music.update(visible: musicVisible && visible)
                } else {
                    DuelAdaptiveBGM.shared.setMode((musicVisible && visible) ? .lobby : .stopped, paused: bgmMuted)
                }
                gamepad.setMenuActive(visible)
            }
            .onChange(of: bgmMuted) { muted in
                guard !usesOriginalWeapons else { return }
                let visible = musicVisible && matchID == nil && !showingNetworkEntry
                DuelAdaptiveBGM.shared.setMode(visible ? .lobby : .stopped, paused: muted)
            }
    }
}

private struct DuelLobbyCoversModifier: ViewModifier {
    @Binding var match: DuelHomeView.SelectedMatch?
    @Binding var showingNetworkEntry: Bool
    let usesOriginalWeapons: Bool
    let hero: DuelGame.Hero
    let selectedOpponent: DuelGame.Hero
    let onTowerAdvance: (DuelRiftRelic) -> Void
    let onTowerRestart: () -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $match) { selected in
                DuelMatchView(
                    setup: selected.setup,
                    verifiedIndex: selected.index,
                    onTowerAdvance: onTowerAdvance,
                    onTowerRestart: onTowerRestart
                )
            }
            .fullScreenCover(isPresented: $showingNetworkEntry) {
                DuelNetworkEntryView(
                    heroes: usesOriginalWeapons ? [hero, selectedOpponent] : DuelGame.Hero.allCases,
                    usesShadowArena: !usesOriginalWeapons,
                    initialHero: hero
                )
            }
    }
}

// Internal so native integration tests can observe the real preference values
// without adding accessibility containers or replacing the production layout.
enum DuelLobbyLayoutRegion: Hashable, Sendable { case stage, center, rail }

struct DuelLobbyLayoutFrames: PreferenceKey {
    static let defaultValue: [DuelLobbyLayoutRegion: CGRect] = [:]
    static func reduce(value: inout [DuelLobbyLayoutRegion: CGRect],
                       nextValue: () -> [DuelLobbyLayoutRegion: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}


/// Immediate Floor-1 Roguelite Opening Scroll Draft ("开局赐卷 · 三选一") so Pillar A build crafting
/// and 4-school Resonance Awakening are experienced within the very first 10 seconds of play.
private struct DuelRiftOpeningDraftSheet: View {
    let hero: DuelGame.Hero
    let onChooseRelic: (DuelRiftRelic) -> Void
    let onSkipToBattle: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var towerStore = DuelRiftTowerStore.shared

    private let brushedGold = Color(red: 0.92, green: 0.78, blue: 0.44)
    private let vermilion = Color(red: 0.78, green: 0.15, blue: 0.11)
    private let ricePaper = Color(red: 0.98, green: 0.95, blue: 0.88)
    private let obsidian = Color(red: 0.055, green: 0.06, blue: 0.08)

    private func schoolColor(_ school: DuelRiftBuildSchool) -> Color {
        switch school {
        case .thunder: return Color(red: 0.44, green: 0.88, blue: 1.0)
        case .flame: return Color(red: 1.0, green: 0.54, blue: 0.24)
        case .blood: return Color(red: 0.98, green: 0.30, blue: 0.36)
        case .shadow: return Color(red: 0.78, green: 0.56, blue: 1.0)
        }
    }

    var body: some View {
        let run = towerStore.activeRun
        let choices = run?.pendingDraftChoices.isEmpty == false
            ? (run?.pendingDraftChoices ?? [])
            : Array(DuelRiftRelic.allCases.prefix(3))
        let isDaily = run?.isDailyChallenge == true
        let rerolls = run?.rerollsRemaining ?? 0
        let floorTitle = run?.activeFloorSpec.title ?? "第一重 · 古寺问剑"

        ZStack {
            LinearGradient(
                colors: [Color(red: 0.045, green: 0.048, blue: 0.065), Color(red: 0.11, green: 0.075, blue: 0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(isDaily ? "每日刀道奇遇 · 开局赐卷" : "无尽刀途 · 开局赐卷")
                                .font(.system(size: 18, weight: .black, design: .serif))
                                .tracking(2.0)
                                .foregroundStyle(ricePaper)
                            Text(floorTitle)
                                .font(.system(size: 10.5, weight: .bold, design: .serif))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(brushedGold, in: Capsule())
                        }
                        Text("为 \(hero.name) 择一卷开局秘卷；后续每通关一重再择一卷，集齐同流派 2 卷即刻触发「流派共鸣觉醒」！")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(brushedGold.opacity(0.88))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    Spacer()
                    Button(action: onCancel) {
                        Text("收卷")
                            .font(.system(size: 11.5, weight: .black, design: .serif))
                            .foregroundStyle(ricePaper)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(brushedGold.opacity(0.50), lineWidth: 0.85))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回大厅取消本次开局择卷")
                    .accessibilityIdentifier("duel.openingDraft.cancel")
                }

                HStack(spacing: 10) {
                    ForEach(choices) { relic in
                        relicScrollCard(relic)
                    }
                }
                .frame(maxHeight: .infinity)

                HStack(spacing: 10) {
                    Button {
                        DuelHapticsEngine.shared.play(.uiTick, intensity: 0.8)
                        _ = towerStore.rerollDraft()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .bold))
                                .accessibilityHidden(true)
                            Text(rerolls > 0 ? "重掷秘卷（剩 \(rerolls) 次）" : "本轮重掷已用尽")
                                .font(.system(size: 11.5, weight: .black, design: .serif))
                        }
                        .foregroundStyle(rerolls > 0 ? brushedGold : ricePaper.opacity(0.42))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(obsidian.opacity(0.85), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(brushedGold.opacity(rerolls > 0 ? 0.65 : 0.20), lineWidth: 0.9))
                    }
                    .buttonStyle(.plain)
                    .disabled(rerolls <= 0)
                    .accessibilityLabel("消耗一次重掷次数刷新三卷候选秘卷")
                    .accessibilityIdentifier("duel.openingDraft.reroll")

                    Spacer()

                    Button(action: onSkipToBattle) {
                        Text("空手直入第一重")
                            .font(.system(size: 11, weight: .semibold, design: .serif))
                            .foregroundStyle(ricePaper.opacity(0.68))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("跳过开局秘卷直接进入第一重战斗")
                    .accessibilityIdentifier("duel.openingDraft.skip")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
        .preferredColorScheme(.dark)
    }

    private func relicScrollCard(_ relic: DuelRiftRelic) -> some View {
        let accent = schoolColor(relic.school)
        return Button {
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.95)
            onChooseRelic(relic)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: relic.school.sfSymbol)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text(relic.school.title)
                        .font(.system(size: 10.5, weight: .black, design: .serif))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(relic.rarityTag)
                        .font(.system(size: 9.5, weight: .black, design: .serif))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(brushedGold, in: Capsule())
                }

                HStack(spacing: 6) {
                    Image(systemName: relic.sfSymbol)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(ricePaper)
                        .frame(width: 28, height: 28)
                        .background(accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(accent.opacity(0.62), lineWidth: 0.8))
                        .accessibilityHidden(true)

                    Text(relic.title)
                        .font(.system(size: 15, weight: .black, design: .serif))
                        .tracking(1.0)
                        .foregroundStyle(ricePaper)
                        .lineLimit(1)
                }

                Text(relic.summary)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ricePaper.opacity(0.88))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Text(relic.school.resonanceSummary)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.92))
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                Text("择此秘卷 · 拔刀启程")
                    .font(.system(size: 11.5, weight: .black, design: .serif))
                    .tracking(1.2)
                    .foregroundStyle(ricePaper)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        LinearGradient(
                            colors: [vermilion.opacity(0.92), Color(red: 0.44, green: 0.09, blue: 0.07)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(brushedGold.opacity(0.82), lineWidth: 0.9))
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(obsidian.opacity(0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.55), lineWidth: 1.1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择开局秘卷 \(relic.title)，所属流派 \(relic.school.title)，效果：\(relic.summary)")
        .accessibilityIdentifier("duel.openingDraft.relic.\(relic.rawValue)")
    }
}


