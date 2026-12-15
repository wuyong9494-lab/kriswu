import SwiftUI
/// stacked, scrollable layout instead of clipping the side panels.
struct DuelHomeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var music = DuelMusicLease(scene: .lobby)
    @StateObject private var gamepad = DuelGamepadMenuMonitor()
    @State private var musicVisible = false
    @State private var hero = DuelGame.Hero.liu
    @State private var opponentHero = DuelGame.Hero.ember
    @State private var difficulty = DuelGame.Difficulty.learning
    @State private var matchFormat = DuelMatchFormat.solo1v1
    @State private var squadReserve2: DuelGame.Hero? = nil
    @State private var squadReserve3: DuelGame.Hero? = nil
    @State private var stageSelection = DuelStageSelection.fixed(.sanctuary)
    @State private var heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout] = [:]
    @State private var showingTalentSheet = false
    fileprivate struct SelectedMatch: Identifiable {
        let setup: DuelSetup
        let index: DuelWeaponAssetIndex?
        var id: UUID { setup.id }
    }
    @State private var match: SelectedMatch?
    @State private var activeVersusSelectEntry: DuelVersusLobbyEntryKind? = nil
    @State private var showingAsyncDojoSheet = false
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
            onStartRiftTower: { startRiftTower() },
            onOpenNetworkEntry: openNetworkEntry,
            onStartCouch2P: startCouchTwoPlayer,
            onStartRemoteQuick: { startRemoteOnlineMatch(inviteFriend: false) },
            onStartRemoteInvite: { startRemoteOnlineMatch(inviteFriend: true) }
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
        guard match == nil, !showingNetworkEntry else { return }
        switch action {
        case .up:
            if let next = DuelGamepadListNavigation.step(in: choices, current: hero, delta: -1) { hero = next }
        case .down:
            if let next = DuelGamepadListNavigation.step(in: choices, current: hero, delta: 1) { hero = next }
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
        let p0Talent = heroTalents[run.hero] ?? .standard
        let setup = DuelSetup.riftTower(run: run, talents: [p0Talent, .standard])
        releaseShowroomPreparation()
        match = SelectedMatch(setup: setup, index: nil)
    }

    private func startDailyRiftTower() {
        guard match == nil, !showingNetworkEntry, !usesOriginalWeapons else { return }
        DuelEsportsEcosystemStore.shared.activeDojoRivalId = nil
        DuelEsportsEcosystemStore.shared.p1AutoPilotLaunch = false
        DuelEsportsEcosystemStore.shared.ghostChallengeEnabled = false
        let run = DuelRiftTowerStore.shared.startDailyRun(hero: hero)
        let p0Talent = heroTalents[run.hero] ?? .standard
        let setup = DuelSetup.riftTower(run: run, talents: [p0Talent, .standard])
        releaseShowroomPreparation()
        match = SelectedMatch(setup: setup, index: nil)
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
    static func detail(
        for hero: DuelGame.Hero,
        usesOriginalWeapons: Bool,
        catalogIdentity: DuelLobbyIdentitySnapshot?
    ) -> String {
        guard usesOriginalWeapons else { return hero.style }
        guard let identity = catalogIdentity?.intendedIdentity(for: hero) else { return "人物准备中" }
        if hero == .liu, let personal = catalogIdentity?.displaysSerpentPersonalHead {
            return identity.weaponTitle + (personal ? " · 本人面容" : " · 原装头盔")
        }
        return identity.weaponTitle
    }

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

    static func activeTalentCount(
        for target: DuelGame.Hero,
        in heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    ) -> Int {
        let loadout = heroTalents[target] ?? .standard
        return (0..<3).reduce(0) { $0 + (loadout[tier: $1] == .none ? 0 : 1) }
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
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    var body: some View {
        DuelLobbyViewportView(
            hero: $hero,
            opponentHero: $opponentHero,
            difficulty: $difficulty,
            matchFormat: $matchFormat,
            stageSelection: $stageSelection,
            heroTalents: heroTalents,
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
            onStartRiftTower: onStartRiftTower,
            onOpenNetworkEntry: onOpenNetworkEntry,
            onStartCouch2P: onStartCouch2P,
            onStartRemoteQuick: onStartRemoteQuick,
            onStartRemoteInvite: onStartRemoteInvite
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
            // The header is confined to the side columns. Its empty center
            // continues to the top of the full-screen stage, so do not sacrifice
            // that space and shrink the fighter merely to clear the bottom rail.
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
    let heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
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
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    private var lobbyEdgeScrim: LinearGradient {
        let leftAlpha: Double = usesOriginalWeapons ? 0.32 : 0.16
        let rightAlpha: Double = usesOriginalWeapons ? 0.34 : 0.18
        let leftClear: CGFloat = usesOriginalWeapons ? 0.28 : 0.14
        let rightClear: CGFloat = usesOriginalWeapons ? 0.68 : 0.84
        return LinearGradient(
            stops: [
                .init(color: Color.black.opacity(leftAlpha), location: 0),
                .init(color: Color.clear, location: leftClear),
                .init(color: Color.clear, location: rightClear),
                .init(color: Color.black.opacity(rightAlpha), location: 1)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var body: some View {
        GeometryReader { geometry in
            // An iPad split or Stage Manager window can be wider than tall while
            // still too narrow for both side panels and the fixed action rail.
            let wide = geometry.size.width > geometry.size.height && !dynamicTypeSize.isAccessibilitySize
                && (UIDevice.current.userInterfaceIdiom == .phone || geometry.size.width >= 600)
            ZStack {
                LinearGradient(colors: [Color(red: 0.055, green: 0.065, blue: 0.085),
                                        Color(red: 0.16, green: 0.13, blue: 0.11)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                if UIDevice.current.userInterfaceIdiom == .phone && geometry.size.width <= geometry.size.height {
                    // UIKit rotates asynchronously. Never expose a portrait lobby
                    // or mount its expensive showroom before landscape geometry.
                    DuelLobbyOrientationWaitView(bronze: bronze, onDismiss: onDismiss)
                } else if wide {
                    DuelLobbyStageView(
                        hero: hero,
                        previewStageTheme: previewStageTheme,
                        usesOriginalWeapons: usesOriginalWeapons,
                        roster: roster,
                        hasShowroom: hasShowroom,
                        isLobbyActive: isLobbyActive,
                        verifiedIndex: verifiedIndex,
                        preparedLobbyStage: preparedLobbyStage,
                        visibleRegion: showroomRegion,
                        catalogLoadFailed: catalogLoadFailed,
                        stageLoadFailed: stageLoadFailed,
                        catalogIdentity: $catalogIdentity,
                        displayedHero: $displayedHero
                    )
                    .background(DuelLobbyFrameReader(region: .stage))
                    .ignoresSafeArea()
                    // Ultra-subtle outer edge scrims: 82%+ of the sunlit 3D Ghost of Tsushima courtyard & warrior stay completely open!
                    lobbyEdgeScrim
                        .ignoresSafeArea().allowsHitTesting(false)
                    DuelLobbyLandscapeView(
                        width: geometry.size.width,
                        hero: $hero,
                        opponentHero: $opponentHero,
                        difficulty: $difficulty,
                        matchFormat: $matchFormat,
                        stageSelection: $stageSelection,
                        heroTalents: heroTalents,
                        showingTalentSheet: $showingTalentSheet,
                        bgmMuted: $bgmMuted,
                        usesOriginalWeapons: usesOriginalWeapons,
                        roster: roster,
                        choices: choices,
                        selectedOpponent: selectedOpponent,
                        activeSquad: activeSquad,
                        canStart: canStart,
                        hasShowroom: hasShowroom,
                        verifiedIndex: verifiedIndex,
                        catalogIdentity: catalogIdentity,
                        catalogLoadFailed: catalogLoadFailed,
                        stageLoadFailed: stageLoadFailed,
                        hasGamepad: hasGamepad,
                        bronze: bronze,
                        onDismiss: onDismiss,
                        onCycleSquadReserve: onCycleSquadReserve,
                        onStart: onStart,
                        onStartRiftTower: onStartRiftTower,
                        onOpenNetworkEntry: onOpenNetworkEntry,
                        onStartCouch2P: onStartCouch2P,
                        onStartRemoteQuick: onStartRemoteQuick,
                        onStartRemoteInvite: onStartRemoteInvite
                    )
                } else {
                    DuelLobbyStackedScrollView(
                        viewportHeight: geometry.size.height,
                        hero: $hero,
                        opponentHero: $opponentHero,
                        difficulty: $difficulty,
                        matchFormat: $matchFormat,
                        stageSelection: $stageSelection,
                        heroTalents: heroTalents,
                        showingTalentSheet: $showingTalentSheet,
                        showingHeroPreview: $showingHeroPreview,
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
                        bronze: bronze,
                        onDismiss: onDismiss,
                        onCycleSquadReserve: onCycleSquadReserve,
                        onStart: onStart,
                        onStartRiftTower: onStartRiftTower,
                        onOpenNetworkEntry: onOpenNetworkEntry,
                        onStartCouch2P: onStartCouch2P,
                        onStartRemoteQuick: onStartRemoteQuick,
                        onStartRemoteInvite: onStartRemoteInvite
                    )
                }
            }
            .foregroundStyle(.white)
            .tint(bronze)
        }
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

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.075, blue: 0.09)
            if (!usesOriginalWeapons || (verifiedIndex != nil && preparedLobbyStage != nil)) && hasShowroom && isLobbyActive {
                DuelLobbyPreview(hero: hero, stageTheme: previewStageTheme,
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

private struct DuelLobbyLandscapeView: View {
    let width: CGFloat
    @Binding var hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    let heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    @Binding var showingTalentSheet: Bool
    @Binding var bgmMuted: Bool
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let choices: [DuelGame.Hero]
    let selectedOpponent: DuelGame.Hero
    let activeSquad: [DuelGame.Hero]
    let canStart: Bool
    let hasShowroom: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    let hasGamepad: Bool
    let bronze: Color
    let onDismiss: () -> Void
    let onCycleSquadReserve: (Int) -> Void
    let onStart: (DuelGame.Mode) -> Void
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    private static func syncEsportsStoreHero(_ h: DuelGame.Hero) {
        let baseId: Int
        switch h {
        case .wuYong: baseId = 0
        case .gale: baseId = 4
        case .ember: baseId = 8
        case .liu: baseId = 12
        }
        let store = DuelEsportsEcosystemStore.shared
        let curStance = store.selectedP1WarriorId % 2
        store.applyP1Warrior(DuelEsportsEcosystemStore.warriorOption(forId: baseId + curStance))
    }

    var body: some View {
        let legacyWidth = min(198, max(154, width * 0.215))
        let leftRailWidth: CGFloat = usesOriginalWeapons ? legacyWidth : 80
        let rightRailWidth: CGFloat = usesOriginalWeapons ? legacyWidth : min(176, max(158, width * 0.195))
        VStack(spacing: usesOriginalWeapons ? 10 : 6) {
            DuelLobbyLandscapeHeaderView(
                sideWidth: max(leftRailWidth, 160),
                hasGamepad: hasGamepad,
                usesOriginalWeapons: usesOriginalWeapons,
                bronze: bronze,
                bgmMuted: $bgmMuted,
                onDismiss: onDismiss
            )
            HStack(alignment: .center, spacing: 10) {
                ScrollView {
                    VStack(alignment: usesOriginalWeapons ? .leading : .center, spacing: usesOriginalWeapons ? 8 : 6) {
                        if usesOriginalWeapons {
                            DuelLobbySectionTitleView(title: "选择武者", bronze: bronze)
                        }
                        ForEach(choices, id: \.self) { choice in
                            if usesOriginalWeapons {
                                DuelLobbyHeroRowButton(
                                    choice: choice,
                                    selected: hero == choice,
                                    usesOriginalWeapons: usesOriginalWeapons,
                                    roster: roster,
                                    catalogIdentity: catalogIdentity,
                                    catalogLoadFailed: catalogLoadFailed,
                                    stageLoadFailed: stageLoadFailed,
                                    verifiedIndex: verifiedIndex,
                                    hasShowroom: hasShowroom,
                                    bronze: bronze,
                                    onSelect: { hero = choice }
                                )
                            } else {
                                DuelLobbyHeroMedallionButton(
                                    choice: choice,
                                    selected: hero == choice,
                                    available: roster.isAvailable(choice),
                                    bronze: bronze,
                                    onSelect: {
                                        DuelHapticsEngine.shared.play(.uiTick)
                                        hero = choice
                                        Self.syncEsportsStoreHero(choice)
                                    }
                                )
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("duel.lobby.roster")
                .frame(width: leftRailWidth)
                // The empty center deliberately remains hit-test transparent.
                Color.clear
                    .frame(minWidth: 32, maxHeight: .infinity)
                    .background(DuelLobbyFrameReader(region: .center))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                ScrollView {
                    DuelLobbyActionsCardView(
                        hero: hero,
                        opponentHero: $opponentHero,
                        difficulty: $difficulty,
                        matchFormat: $matchFormat,
                        stageSelection: $stageSelection,
                        heroTalents: heroTalents,
                        showingTalentSheet: $showingTalentSheet,
                        usesOriginalWeapons: usesOriginalWeapons,
                        roster: roster,
                        selectedOpponent: selectedOpponent,
                        activeSquad: activeSquad,
                        canStart: canStart,
                        catalogIdentity: catalogIdentity,
                        bronze: bronze,
                        onCycleSquadReserve: onCycleSquadReserve,
                        onStartRiftTower: onStartRiftTower,
                        onOpenNetworkEntry: onOpenNetworkEntry,
                        onStartCouch2P: onStartCouch2P,
                        onStartRemoteQuick: onStartRemoteQuick,
                        onStartRemoteInvite: onStartRemoteInvite
                    )
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("duel.lobby.actions")
                .frame(width: rightRailWidth)
            }
            .frame(maxHeight: .infinity)
            DuelLobbyBottomRailView(
                hero: hero,
                matchFormat: matchFormat,
                usesOriginalWeapons: usesOriginalWeapons,
                canStart: canStart,
                catalogIdentity: catalogIdentity,
                bronze: bronze,
                onStart: onStart
            )
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 8)
    }
}

private struct DuelLobbyLandscapeHeaderView: View {
    let sideWidth: CGFloat
    let hasGamepad: Bool
    let usesOriginalWeapons: Bool
    let bronze: Color
    @Binding var bgmMuted: Bool
    let onDismiss: () -> Void
    @State private var showingSettingsSheet = false
    @State private var settingsInitialTab: DuelSettingsAndStoreSheet.Tab = .controls

    var body: some View {
        HStack(alignment: .center) {
            HStack(spacing: 8) {
                if DuelBrandIdentity.showsDismissButton {
                    DuelLobbyCloseButton(onDismiss: onDismiss)
                }
                Text(DuelBrandIdentity.displayTitle).font(.title3.weight(.semibold)).tracking(2)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
                .frame(minWidth: sideWidth, alignment: .leading)
            Spacer()
            HStack(spacing: 6) {
                if hasGamepad {
                    HStack(spacing: 4) {
                        Image(systemName: "gamecontroller.fill")
                        Text("手柄").lineLimit(1)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(red: 0.96, green: 0.86, blue: 0.62))
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.42), in: Capsule())
                    .overlay(Capsule().stroke(bronze.opacity(0.42), lineWidth: 0.8))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("手柄已连接 · ↑↓武者 ←→对手 A开战 X练习 Y联机")
                    .accessibilityIdentifier("duel.lobby.gamepadBadge")
                }
                if usesOriginalWeapons || ProcessInfo.processInfo.arguments.contains("-duel-legacy-controls") {
                    Text(DuelSourceMusic.temporaryLobbyNotice).font(.caption2)
                        .accessibilityIdentifier("duel.lobby.musicProvenance")
                } else {
                    Button {
                        bgmMuted.toggle()
                        DuelHapticsEngine.shared.play(.uiTick)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: bgmMuted ? "speaker.slash.fill" : "waveform")
                            Text(bgmMuted ? "静音" : "战乐").lineLimit(1)
                        }
                        .font(.caption2.weight(.semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.42), in: Capsule())
                        .overlay(Capsule().stroke(bronze.opacity(0.40), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(bgmMuted ? "取消战乐静音" : "静音原创东方战乐")
                    .accessibilityIdentifier("duel.lobby.bgmToggle")

                    Button {
                        DuelHapticsEngine.shared.play(.uiTick)
                        settingsInitialTab = .gamepadTV
                        showingSettingsSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "tv")
                            Text("手柄/投屏").lineLimit(1)
                        }
                        .font(.caption2.weight(.semibold))
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.42), in: Capsule())
                        .overlay(Capsule().stroke(bronze.opacity(0.48), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("手柄键位与电视投屏设置")
                    .accessibilityIdentifier("duel.lobby.gamepadTVButton")

                    Button {
                        DuelHapticsEngine.shared.play(.uiTick)
                        settingsInitialTab = .controls
                        showingSettingsSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.42), in: Capsule())
                            .overlay(Capsule().stroke(bronze.opacity(0.40), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("操控画质与典藏外观设置")
                    .accessibilityIdentifier("duel.lobby.settingsButton")
                }
            }
            .foregroundStyle(bronze)
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .sheet(isPresented: $showingSettingsSheet) {
            DuelSettingsAndStoreSheet(initialTab: settingsInitialTab, onDismiss: { showingSettingsSheet = false })
        }
    }
}

private struct DuelLobbyActionsCardView: View {
    let hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    let heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    @Binding var showingTalentSheet: Bool
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let selectedOpponent: DuelGame.Hero
    let activeSquad: [DuelGame.Hero]
    let canStart: Bool
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let bronze: Color
    let onCycleSquadReserve: (Int) -> Void
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void
    @State private var showingMatchConfigSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: usesOriginalWeapons ? 11 : 8) {
            if !usesOriginalWeapons {
                DuelLobbyRiftTowerButtonView(
                    hero: hero,
                    canStart: canStart,
                    bronze: bronze,
                    onStartRiftTower: onStartRiftTower
                )
            }
            DuelLobbyDifficultyPickerView(difficulty: $difficulty, bronze: bronze)
            DuelLobbyOpponentPickerView(
                hero: hero,
                roster: roster,
                selectedOpponent: selectedOpponent,
                opponentHero: $opponentHero,
                bronze: bronze
            )
            DuelLobbyNetworkEntryButtonView(
                hero: hero,
                selectedOpponent: selectedOpponent,
                usesOriginalWeapons: usesOriginalWeapons,
                canStart: canStart,
                onOpenNetworkEntry: onOpenNetworkEntry,
                onStartCouch2P: onStartCouch2P,
                onStartRemoteQuick: onStartRemoteQuick,
                onStartRemoteInvite: onStartRemoteInvite
            )
            if !usesOriginalWeapons {
                DuelLobbySF6QuickModesBar(
                    onStartCouch2P: onStartCouch2P,
                    onStartRemoteQuick: onStartRemoteQuick,
                    onStartRemoteInvite: onStartRemoteInvite
                )
            }
            if !usesOriginalWeapons {
                let talentCount = DuelLobbyCopy.activeTalentCount(for: hero, in: heroTalents)
                HStack(spacing: 6) {
                    Button {
                        DuelHapticsEngine.shared.play(.uiTick)
                        showingMatchConfigSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "mountain.2.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(bronze)
                            Text(matchFormat == .squad3v3 ? "3v3·舞台" : stageSelection.shortTitle)
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 7).padding(.vertical, 7)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(bronze.opacity(0.32), lineWidth: 0.9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("备战配置：舞台 \(stageSelection.title)，赛制 \(matchFormat == .squad3v3 ? "3v3车轮战" : "1v1")")
                    .accessibilityIdentifier("duel.lobby.matchConfig")

                    Button {
                        DuelHapticsEngine.shared.play(.uiTick)
                        showingTalentSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(bronze)
                            Text(talentCount == 0 ? "天赋" : "天赋\(talentCount)/3")
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 7).padding(.vertical, 7)
                        .background(talentCount > 0 ? bronze.opacity(0.22) : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(bronze.opacity(talentCount > 0 ? 0.65 : 0.32), lineWidth: 0.9))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("duel.lobby.talents")
                }
            } else {
                Divider().overlay(bronze.opacity(0.35))
                DuelLobbySkillHelpView(
                    hero: hero,
                    usesOriginalWeapons: usesOriginalWeapons,
                    catalogIdentity: catalogIdentity
                )
            }
        }
        .padding(usesOriginalWeapons ? 12 : 10)
        .background(.black.opacity(usesOriginalWeapons ? 0.48 : 0.38), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(bronze.opacity(0.28), lineWidth: 0.9))
        .sheet(isPresented: $showingMatchConfigSheet) {
            DuelLobbyMatchConfigSheetView(
                hero: hero,
                matchFormat: $matchFormat,
                stageSelection: $stageSelection,
                activeSquad: activeSquad,
                bronze: bronze,
                usesOriginalWeapons: usesOriginalWeapons,
                catalogIdentity: catalogIdentity,
                onCycleSquadReserve: onCycleSquadReserve,
                onDismiss: { showingMatchConfigSheet = false }
            )
        }
    }
}

private struct DuelLobbyBottomRailView: View {
    let hero: DuelGame.Hero
    let matchFormat: DuelMatchFormat
    let usesOriginalWeapons: Bool
    let canStart: Bool
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let bronze: Color
    let onStart: (DuelGame.Mode) -> Void

    var body: some View {
        HStack(spacing: 10) {
            DuelLobbySelectedIdentityView(
                hero: hero,
                usesOriginalWeapons: usesOriginalWeapons,
                catalogIdentity: catalogIdentity,
                bronze: bronze
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            DuelLobbyPracticeButtonView(canStart: canStart, onPractice: { onStart(.practice) })
            DuelLobbyTutorialButtonView(canStart: canStart, onTutorial: { onStart(.tutorial) })
            DuelLobbyStartButtonView(
                usesOriginalWeapons: usesOriginalWeapons,
                matchFormat: matchFormat,
                canStart: canStart,
                bronze: bronze,
                onStart: { onStart(.versus) }
            )
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(
            LinearGradient(
                colors: [Color.black.opacity(0.56), Color.black.opacity(0.76)],
                startPoint: .top, endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(alignment: .top) { Rectangle().fill(bronze.opacity(0.55)).frame(height: 1) }
        .background(DuelLobbyFrameReader(region: .rail))
    }
}

private struct DuelLobbyStackedScrollView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let viewportHeight: CGFloat
    @Binding var hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    let heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    @Binding var showingTalentSheet: Bool
    @Binding var showingHeroPreview: Bool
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
    let bronze: Color
    let onDismiss: () -> Void
    let onCycleSquadReserve: (Int) -> Void
    let onStart: (DuelGame.Mode) -> Void
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if DuelBrandIdentity.showsDismissButton {
                    HStack {
                        DuelLobbyCloseButton(onDismiss: onDismiss)
                        Spacer()
                    }
                }
                let previewHeight = min(viewportHeight * 0.47, 380)
                if !dynamicTypeSize.isAccessibilitySize {
                    DuelLobbyCompactShowroomView(
                        height: previewHeight,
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
                        bronze: bronze,
                        catalogIdentity: $catalogIdentity,
                        displayedHero: $displayedHero
                    )
                }
                DuelLobbyStackedActionsView(
                    hero: $hero,
                    opponentHero: $opponentHero,
                    difficulty: $difficulty,
                    matchFormat: $matchFormat,
                    stageSelection: $stageSelection,
                    heroTalents: heroTalents,
                    showingTalentSheet: $showingTalentSheet,
                    showingHeroPreview: $showingHeroPreview,
                    usesOriginalWeapons: usesOriginalWeapons,
                    roster: roster,
                    choices: choices,
                    selectedOpponent: selectedOpponent,
                    activeSquad: activeSquad,
                    canStart: canStart,
                    hasShowroom: hasShowroom,
                    verifiedIndex: verifiedIndex,
                    catalogIdentity: catalogIdentity,
                    catalogLoadFailed: catalogLoadFailed,
                    stageLoadFailed: stageLoadFailed,
                    bronze: bronze,
                    onCycleSquadReserve: onCycleSquadReserve,
                    onStart: onStart,
                    onStartRiftTower: onStartRiftTower,
                    onOpenNetworkEntry: onOpenNetworkEntry,
                    onStartCouch2P: onStartCouch2P,
                    onStartRemoteQuick: onStartRemoteQuick,
                    onStartRemoteInvite: onStartRemoteInvite
                )
            }
            .padding(16)
        }
        .accessibilityIdentifier("duel.lobby.actions")
    }
}

private struct DuelLobbyCompactShowroomView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let height: CGFloat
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
    let bronze: Color
    @Binding var catalogIdentity: DuelLobbyIdentitySnapshot?
    @Binding var displayedHero: DuelGame.Hero?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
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
            if !dynamicTypeSize.isAccessibilitySize {
                DuelLobbySelectedIdentityView(
                    hero: hero,
                    usesOriginalWeapons: usesOriginalWeapons,
                    catalogIdentity: catalogIdentity,
                    bronze: bronze
                )
                .padding(16)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .padding(12)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct DuelLobbyStackedActionsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var hero: DuelGame.Hero
    @Binding var opponentHero: DuelGame.Hero
    @Binding var difficulty: DuelGame.Difficulty
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    let heroTalents: [DuelGame.Hero: DuelHeroTalentLoadout]
    @Binding var showingTalentSheet: Bool
    @Binding var showingHeroPreview: Bool
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let choices: [DuelGame.Hero]
    let selectedOpponent: DuelGame.Hero
    let activeSquad: [DuelGame.Hero]
    let canStart: Bool
    let hasShowroom: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    let bronze: Color
    let onCycleSquadReserve: (Int) -> Void
    let onStart: (DuelGame.Mode) -> Void
    let onStartRiftTower: () -> Void
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(DuelBrandIdentity.displayTitle).font(DS.Font.title).accessibilityAddTraits(.isHeader)
            if !usesOriginalWeapons {
                DuelLobbyRiftTowerButtonView(
                    hero: hero,
                    canStart: canStart,
                    bronze: bronze,
                    onStartRiftTower: onStartRiftTower
                )
            }
            DuelLobbySectionTitleView(title: "选择武者", bronze: bronze)
            ForEach(choices, id: \.self) { choice in
                DuelLobbyHeroRowButton(
                    choice: choice,
                    selected: hero == choice,
                    usesOriginalWeapons: usesOriginalWeapons,
                    roster: roster,
                    catalogIdentity: catalogIdentity,
                    catalogLoadFailed: catalogLoadFailed,
                    stageLoadFailed: stageLoadFailed,
                    verifiedIndex: verifiedIndex,
                    hasShowroom: hasShowroom,
                    bronze: bronze,
                    onSelect: { hero = choice }
                )
            }
            if dynamicTypeSize.isAccessibilitySize {
                DuelLobbySelectedIdentityView(
                    hero: hero,
                    usesOriginalWeapons: usesOriginalWeapons,
                    catalogIdentity: catalogIdentity,
                    bronze: bronze
                )
                Button { showingHeroPreview = true } label: {
                    Label("查看武者外观", systemImage: "rotate.3d")
                        .font(.system(size: 13, weight: .bold, design: .serif))
                        .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.84))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            Color(red: 0.08, green: 0.07, blue: 0.07).opacity(0.86),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(bronze.opacity(0.55), lineWidth: 0.9)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("duel.lobby.openHeroPreview")
            }
            DuelLobbyDifficultyPickerView(difficulty: $difficulty, bronze: bronze)
            if !usesOriginalWeapons {
                DuelLobbyMatchFormatPickerView(
                    matchFormat: $matchFormat,
                    activeSquad: activeSquad,
                    bronze: bronze,
                    onCycleSquadReserve: onCycleSquadReserve
                )
            }
            DuelLobbyOpponentPickerView(
                hero: hero,
                roster: roster,
                selectedOpponent: selectedOpponent,
                opponentHero: $opponentHero,
                bronze: bronze
            )
            if !usesOriginalWeapons {
                DuelLobbyStagePickerView(stageSelection: $stageSelection, bronze: bronze)
                DuelLobbyTalentsButtonView(
                    hero: hero,
                    talentCount: DuelLobbyCopy.activeTalentCount(for: hero, in: heroTalents),
                    bronze: bronze,
                    onOpenTalents: { showingTalentSheet = true }
                )
            }
            DuelLobbyStartButtonView(
                usesOriginalWeapons: usesOriginalWeapons,
                matchFormat: matchFormat,
                canStart: canStart,
                bronze: bronze,
                onStart: { onStart(.versus) }
            )
            DuelLobbyPracticeButtonView(canStart: canStart, onPractice: { onStart(.practice) })
            DuelLobbyTutorialButtonView(canStart: canStart, onTutorial: { onStart(.tutorial) })
            DuelLobbyNetworkEntryButtonView(
                hero: hero,
                selectedOpponent: selectedOpponent,
                usesOriginalWeapons: usesOriginalWeapons,
                canStart: canStart,
                onOpenNetworkEntry: onOpenNetworkEntry,
                onStartCouch2P: onStartCouch2P,
                onStartRemoteQuick: onStartRemoteQuick,
                onStartRemoteInvite: onStartRemoteInvite
            )
            DuelLobbySkillHelpView(
                hero: hero,
                usesOriginalWeapons: usesOriginalWeapons,
                catalogIdentity: catalogIdentity
            )
        }
        .padding(16)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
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

private struct DuelLobbySelectedIdentityView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let hero: DuelGame.Hero
    let usesOriginalWeapons: Bool
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let bronze: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(hero.name).font(.headline).foregroundStyle(bronze)
                .accessibilityIdentifier("duel.lobby.selectedHero")
            Text(DuelLobbyCopy.detail(for: hero, usesOriginalWeapons: usesOriginalWeapons, catalogIdentity: catalogIdentity))
                .font(.caption).foregroundStyle(.white.opacity(0.8))
                .accessibilityIdentifier("duel.lobby.weaponIdentity")
            if !dynamicTypeSize.isAccessibilitySize {
                Text(usesOriginalWeapons ? "拖动旋转 · 双指缩放" : "拖动旋转 · 轻触演武")
                    .font(.caption2).foregroundStyle(.white.opacity(0.65))
                    .accessibilityIdentifier("duel.lobby.gestureHelp")
            }
        }
    }
}

private struct DuelLobbySectionTitleView: View {
    let title: String
    let bronze: Color

    var body: some View {
        Text(title).font(.caption.weight(.semibold)).tracking(2).foregroundStyle(bronze)
    }
}

/// Ghost of Tsushima crimson-gold Hanko kanji seal medallion for the open live 3D courtyard lobby.
private struct DuelLobbyHeroMedallionButton: View {
    let choice: DuelGame.Hero
    let selected: Bool
    let available: Bool
    let bronze: Color
    let onSelect: () -> Void

    private var hankoChar: String {
        switch choice {
        case .wuYong: return "武"
        case .liu: return "影"
        case .gale: return "骁"
        case .ember: return "圣"
        }
    }

    private let cinnabar = Color(red: 0.72, green: 0.16, blue: 0.14)

    var body: some View {
        let sealFg: Color = selected ? Color(red: 0.99, green: 0.95, blue: 0.86) : bronze.opacity(0.92)
        let sealBg: Color = selected ? cinnabar.opacity(0.94) : Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.74)
        let sealStroke: Color = selected ? bronze : bronze.opacity(0.32)
        let sealLineWidth: CGFloat = selected ? 1.4 : 0.8
        let sealShadow: Color = selected ? cinnabar.opacity(0.55) : .clear
        let nameWeight: Font.Weight = selected ? .black : .bold
        let nameFg: Color = selected ? Color(red: 0.98, green: 0.92, blue: 0.76) : .white.opacity(0.78)
        let cardBg: Color = selected ? Color.black.opacity(0.46) : Color.black.opacity(0.20)
        let cardStroke: Color = selected ? bronze.opacity(0.68) : Color.white.opacity(0.10)
        let cardLineWidth: CGFloat = selected ? 1.0 : 0.6
        let a11yValue: String = !available ? "人物准备中" : (selected ? "已选择" : "未选择")
        let a11yTraits: AccessibilityTraits = (selected && available) ? .isSelected : []

        return Button(action: onSelect) {
            VStack(spacing: 3) {
                Text(hankoChar)
                    .font(.system(size: 16, weight: .black, design: .serif))
                    .foregroundStyle(sealFg)
                    .frame(width: 34, height: 34)
                    .background(sealBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(sealStroke, lineWidth: sealLineWidth)
                    )
                    .shadow(color: sealShadow, radius: 5)

                Text(choice.name)
                    .font(.system(size: 10.5, weight: nameWeight, design: .serif))
                    .foregroundStyle(nameFg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.vertical, 3)
            .padding(.horizontal, 4)
            .background(cardBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(cardStroke, lineWidth: cardLineWidth)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.50)
        .accessibilityLabel("\(choice.name)，\(choice.style)")
        .accessibilityValue(a11yValue)
        .accessibilityAddTraits(a11yTraits)
        .accessibilityIdentifier("duel.hero.\(choice.rawValue)")
    }
}

/// Clean Zero-Form modal sheet for 3v3 squad reserves, 4 dynamic 3D stages, and hero move details.
private struct DuelLobbyMatchConfigSheetView: View {
    let hero: DuelGame.Hero
    @Binding var matchFormat: DuelMatchFormat
    @Binding var stageSelection: DuelStageSelection
    let activeSquad: [DuelGame.Hero]
    let bronze: Color
    let usesOriginalWeapons: Bool
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let onCycleSquadReserve: (Int) -> Void
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DuelLobbyMatchFormatPickerView(
                        matchFormat: $matchFormat,
                        activeSquad: activeSquad,
                        bronze: bronze,
                        onCycleSquadReserve: onCycleSquadReserve
                    )
                    DuelLobbyStagePickerView(stageSelection: $stageSelection, bronze: bronze)
                    Divider().overlay(bronze.opacity(0.32))
                    VStack(alignment: .leading, spacing: 6) {
                        DuelLobbySectionTitleView(title: "\(hero.name) · 招式与机制", bronze: bronze)
                        DuelLobbySkillHelpView(
                            hero: hero,
                            usesOriginalWeapons: usesOriginalWeapons,
                            catalogIdentity: catalogIdentity
                        )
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

private struct DuelLobbyHeroRowButton: View {
    let choice: DuelGame.Hero
    let selected: Bool
    let usesOriginalWeapons: Bool
    let roster: DuelLocalRoster
    let catalogIdentity: DuelLobbyIdentitySnapshot?
    let catalogLoadFailed: Bool
    let stageLoadFailed: Bool
    let verifiedIndex: DuelWeaponAssetIndex?
    let hasShowroom: Bool
    let bronze: Color
    let onSelect: () -> Void

    var body: some View {
        let available = roster.isAvailable(choice)
        let readiness = DuelLobbyCopy.readinessMessage(
            for: choice,
            catalogLoadFailed: catalogLoadFailed,
            stageLoadFailed: stageLoadFailed,
            verifiedIndex: verifiedIndex,
            hasShowroom: hasShowroom,
            catalogIdentity: catalogIdentity
        )
        let detailText = DuelLobbyCopy.detail(
            for: choice,
            usesOriginalWeapons: usesOriginalWeapons,
            catalogIdentity: catalogIdentity
        )
        Button(action: onSelect) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(selected ? bronze : .white.opacity(0.25))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(choice.name).font(.headline)
                    Text(usesOriginalWeapons && !available ? readiness : detailText)
                        .font(.caption).foregroundStyle(.white.opacity(0.78))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(bronze)
                        .accessibilityHidden(true)
                }
            }
            .padding(10)
            .frame(minHeight: 52)
            .background(
                LinearGradient(
                    colors: selected
                        ? [bronze.opacity(0.32), Color(red: 0.16, green: 0.12, blue: 0.06).opacity(0.88)]
                        : [Color.black.opacity(0.62), Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.52)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? bronze : .white.opacity(0.18), lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.55)
        .accessibilityValue(!available ? readiness : selected ? "已选择" : "未选择")
        .accessibilityAddTraits(selected && available ? .isSelected : [])
        .accessibilityIdentifier("duel.hero.\(choice.rawValue)")
    }
}

private struct DuelLobbyDifficultyPickerView: View {
    @Binding var difficulty: DuelGame.Difficulty
    let bronze: Color

    private let options: [(DuelGame.Difficulty, String)] = [
        (.learning, "初练"),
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

private struct DuelLobbyTalentsButtonView: View {
    let hero: DuelGame.Hero
    let talentCount: Int
    let bronze: Color
    let onOpenTalents: () -> Void

    var body: some View {
        Button(action: onOpenTalents) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.bold())
                    .foregroundStyle(bronze)
                Text("\(hero.name) · 武者天赋")
                    .font(.caption.weight(.bold))
                Spacer()
                Text(talentCount == 0 ? "经典" : "已配 \(talentCount)/3")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(talentCount > 0 ? bronze : .white.opacity(0.65))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(bronze.opacity(talentCount > 0 ? 0.65 : 0.28), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duel.lobby.talents")
    }
}

private struct DuelLobbyStartButtonView: View {
    let usesOriginalWeapons: Bool
    let matchFormat: DuelMatchFormat
    let canStart: Bool
    let bronze: Color
    let onStart: () -> Void

    var body: some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.9)
            onStart()
        } label: {
            VStack(spacing: 1) {
                Text("拔 刀 开 战")
                    .font(.system(size: 16, weight: .black, design: .serif))
                    .tracking(2.0)
                Text(!usesOriginalWeapons && matchFormat == .squad3v3 ? "3v3 车轮战" : "三局两胜")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(bronze)
            }
            .frame(minWidth: 118, minHeight: 44)
            .padding(.horizontal, 12)
            .foregroundStyle(Color(red: 0.99, green: 0.95, blue: 0.86))
            .background(
                LinearGradient(
                    colors: [Color(red: 0.76, green: 0.16, blue: 0.14), Color(red: 0.42, green: 0.08, blue: 0.08)],
                    startPoint: .top, endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(bronze.opacity(0.88), lineWidth: 1.2))
            .shadow(color: Color(red: 0.65, green: 0.12, blue: 0.10).opacity(0.45), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!canStart)
        .opacity(canStart ? 1 : 0.55)
        .accessibilityLabel("开始对决")
        .accessibilityIdentifier("duel.start")
    }
}

private struct DuelLobbyPracticeButtonView: View {
    let canStart: Bool
    let onPractice: () -> Void

    private let bronze = Color(red: 0.86, green: 0.70, blue: 0.42)

    var body: some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            onPractice()
        } label: {
            Text("演武练习")
                .font(.system(size: 13, weight: .heavy, design: .serif))
                .tracking(1.0)
                .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.82))
                .frame(minWidth: 78, minHeight: 42)
                .padding(.horizontal, 10)
                .background(Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.76), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(bronze.opacity(0.46), lineWidth: 0.95))
        }
        .buttonStyle(.plain)
        .disabled(!canStart)
        .opacity(canStart ? 1 : 0.50)
        .accessibilityLabel("练习场")
        .accessibilityIdentifier("duel.practice")
    }
}

private struct DuelLobbyTutorialButtonView: View {
    let canStart: Bool
    let onTutorial: () -> Void

    private let bronze = Color(red: 0.86, green: 0.70, blue: 0.42)

    var body: some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            onTutorial()
        } label: {
            Text("剑道教学")
                .font(.system(size: 13, weight: .heavy, design: .serif))
                .tracking(1.0)
                .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.82))
                .frame(minWidth: 78, minHeight: 42)
                .padding(.horizontal, 10)
                .background(Color(red: 0.08, green: 0.08, blue: 0.10).opacity(0.76), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(bronze.opacity(0.46), lineWidth: 0.95))
        }
        .buttonStyle(.plain)
        .disabled(!canStart)
        .opacity(canStart ? 1 : 0.50)
        .accessibilityLabel("操作教学")
        .accessibilityIdentifier("duel.tutorial")
    }
}

private struct DuelLobbyNetworkEntryButtonView: View {
    let hero: DuelGame.Hero
    let selectedOpponent: DuelGame.Hero
    let usesOriginalWeapons: Bool
    let canStart: Bool
    let onOpenNetworkEntry: () -> Void
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    private let bronze = Color(red: 0.86, green: 0.70, blue: 0.42)

    var body: some View {
        let legacyGaleBlocked = usesOriginalWeapons && (hero == .gale || selectedOpponent == .gale)
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            onOpenNetworkEntry()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(bronze)
                Text(usesOriginalWeapons ? "双人选角 · 联机对战" : "局域网联机")
                    .font(.system(size: 11, weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.82))
            }
            .frame(maxWidth: .infinity, minHeight: usesOriginalWeapons ? 36 : 30)
            .background(Color.black.opacity(0.50), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(bronze.opacity(0.38), lineWidth: 0.85))
        }
        .buttonStyle(.plain)
        .disabled(!canStart || legacyGaleBlocked)
        .opacity((!canStart || legacyGaleBlocked) ? 0.50 : 1)
        .accessibilityIdentifier("duel.network.enter")
    }
}

private struct DuelLobbySkillHelpView: View {
    let hero: DuelGame.Hero
    let usesOriginalWeapons: Bool
    let catalogIdentity: DuelLobbyIdentitySnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(usesOriginalWeapons ?
                 "左侧摇杆移动；持续向远离对手的方向后拉可防御，松开解除。配合右侧武器与踢击出招。暗影满能量且冷却结束后可施放。" :
                 "原版八方向摇杆 + 四键（武器 / 踢击 / 远程 / 暗影）；站立不动或后退自动防御，贴身前/后+武器施放破防投技，长按武器重击。")
                .foregroundStyle(.white.opacity(0.78))
            Text(usesOriginalWeapons ?
                 (catalogIdentity?.intendedIdentity(for: hero)?.skillHelp ?? "人物就绪后显示招式说明。") : hero.skillHelp)
                .foregroundStyle(.white.opacity(0.68))
                .accessibilityIdentifier("duel.skillHelp")
        }
        .font(.caption)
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

private struct DuelLobbyRiftTowerButtonView: View {
    @ObservedObject private var towerStore = DuelRiftTowerStore.shared
    @ObservedObject private var eco = DuelEsportsEcosystemStore.shared
    let hero: DuelGame.Hero
    let canStart: Bool
    let bronze: Color
    let onStartRiftTower: () -> Void

    var body: some View {
        let activeRun = towerStore.activeRun
        let resumable = activeRun != nil && activeRun?.isCompleted == false && activeRun?.isDefeated == false && activeRun?.hero == hero
        let mastery = towerStore.progress.masteryLevel(for: hero)
        let highest = towerStore.progress.highestFloorCleared
        let synergyCount = resumable ? DuelRiftTower.activeSynergies(for: activeRun?.relics ?? []).count : 0
        let dojoTotal = DuelEsportsEcosystemStore.asyncDojoLadder.count
        let dojoCleared = eco.defeatedDojoIds.count
        VStack(spacing: 5) {
            Button(action: onStartRiftTower) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.30))
                            .accessibilityHidden(true)
                        Text("裂隙轮回 · 水墨肉鸽")
                            .font(.system(size: 12.5, weight: .black, design: .serif))
                            .foregroundStyle(Color(red: 0.99, green: 0.96, blue: 0.90))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                        Spacer(minLength: 0)
                        Text("Lv.\(mastery)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color(red: 0.96, green: 0.82, blue: 0.44), in: Capsule())
                    }
                    Text(resumable
                         ? "续战第\(activeRun?.currentFloor ?? 1)重 · 秘卷×\(activeRun?.relics.count ?? 0)\(synergyCount > 0 ? " · 共鸣×\(synergyCount)" : "")"
                         : (highest > 0 ? "4流派共鸣 · 最高第\(highest)重 · 荣耀 \(towerStore.progress.honorTokens)" : "9重肉鸽构筑 · 4大流派共鸣 · 荣耀 \(towerStore.progress.honorTokens)"))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(red: 0.96, green: 0.86, blue: 0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.56, green: 0.14, blue: 0.10, opacity: 0.88),
                                 Color(red: 0.22, green: 0.08, blue: 0.06, opacity: 0.90)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(red: 0.96, green: 0.80, blue: 0.42).opacity(0.85), lineWidth: 1.2))
            }
            .buttonStyle(.plain)
            .disabled(!canStart)
            .accessibilityLabel("进入裂隙轮回水墨肉鸽主玩法")
            .accessibilityIdentifier("duel.lobby.riftTower")

            HStack(spacing: 5) {
                Button {
                    DuelHapticsEngine.shared.play(.uiTick)
                    NotificationCenter.default.post(name: Notification.Name("br20.startDailyRift"), object: nil)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.36))
                            .accessibilityHidden(true)
                        Text("每日奇遇")
                            .font(.system(size: 10, weight: .black, design: .serif))
                            .foregroundStyle(Color(red: 0.98, green: 0.94, blue: 0.84))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(bronze.opacity(0.62), lineWidth: 0.85))
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                .accessibilityLabel("挑战全服同种子每日裂隙奇遇")
                .accessibilityIdentifier("duel.lobby.dailyRift")

                Button {
                    DuelHapticsEngine.shared.play(.uiTick)
                    NotificationCenter.default.post(name: Notification.Name("br20.openAsyncDojo"), object: nil)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color(red: 0.96, green: 0.42, blue: 0.32))
                            .accessibilityHidden(true)
                        Text("道场心法 \(dojoCleared)/\(dojoTotal)")
                            .font(.system(size: 10, weight: .black, design: .serif))
                            .foregroundStyle(Color(red: 0.98, green: 0.94, blue: 0.84))
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5.5)
                    .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(bronze.opacity(0.62), lineWidth: 0.85))
                }
                .buttonStyle(.plain)
                .disabled(!canStart)
                .accessibilityLabel("打开剑魂道场异步踢馆与武馆永久心法，当前已踢破 \(dojoCleared) 馆")
                .accessibilityIdentifier("duel.lobby.asyncDojo")
            }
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

private struct DuelLobbySF6QuickModesBar: View {
    let onStartCouch2P: () -> Void
    let onStartRemoteQuick: () -> Void
    let onStartRemoteInvite: () -> Void

    @ObservedObject private var controlPrefs = DuelControlPreferences.shared
    @ObservedObject private var remoteService = DuelRemoteOnlineService.shared

    var body: some View {
        VStack(spacing: 8) {
            Duel20LobbyMasterConsoleBar(
                onSyncLobbyHero: { h in
                    NotificationCenter.default.post(name: Notification.Name("br20.syncLobbyHero"), object: h)
                },
                onStart20Bout: {
                    NotificationCenter.default.post(name: Notification.Name("br20.openSolo8Warriors"), object: nil)
                },
                onStartCouch2P: onStartCouch2P,
                onStartSolo8Warriors: {
                    NotificationCenter.default.post(name: Notification.Name("br20.openSolo8Warriors"), object: nil)
                },
                onStartRemoteQuick: onStartRemoteQuick,
                onStartRemoteInvite: onStartRemoteInvite
            )

            if remoteService.isSearching {
                HStack(spacing: 8) {
                    ProgressView()
                        .scaleEffect(0.75)
                    Text(remoteService.statusText.isEmpty ? "正在搜索对手..." : remoteService.statusText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(red: 0.96, green: 0.86, blue: 0.62))
                        .lineLimit(1)
                    Spacer()
                    Button("取消") {
                        remoteService.disconnect()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

