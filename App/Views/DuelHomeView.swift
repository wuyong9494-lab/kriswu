import SwiftUI

/// The landscape lobby keeps the stage continuous and the three local play
/// actions outside every scroll view. Enlarged accessibility text uses the
/// stacked, scrollable layout instead of clipping the side panels.
struct DuelHomeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
    private struct SelectedMatch: Identifiable {
        let setup: DuelSetup
        let index: DuelWeaponAssetIndex?
        var id: UUID { setup.id }
    }
    @State private var match: SelectedMatch?
    @State private var showingNetworkEntry = false
    @State private var showingHeroPreview = false
    @State private var showroomRegion: CGRect?
    @State private var catalogIdentity: DuelLobbyIdentitySnapshot?
    @State private var verifiedIndex: DuelWeaponAssetIndex?
    @State private var catalogLoadFailed = false
    @State private var preparedLobbyStage: DuelStageAsset.PreparedAutumnLobby?
    @State private var stageLoadFailed = false
    @State private var displayedHero: DuelGame.Hero?
    @State private var bgmMuted = false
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
    private func activeTalentCount(for target: DuelGame.Hero) -> Int {
        let loadout = heroTalents[target] ?? .standard
        return (0..<3).reduce(0) { $0 + (loadout[tier: $1] == .none ? 0 : 1) }
    }
    private func detail(_ hero: DuelGame.Hero) -> String {
        guard usesOriginalWeapons else { return hero.style }
        guard let identity = catalogIdentity?.intendedIdentity(for: hero) else { return "人物准备中" }
        if hero == .liu, let personal = catalogIdentity?.displaysSerpentPersonalHead {
            return identity.weaponTitle + (personal ? " · 本人面容" : " · 原装头盔")
        }
        return identity.weaponTitle
    }
    private var canStart: Bool { roster.canStart(hero: hero, opponent: selectedOpponent) }
    private static let hasLobbyStage = DuelStageAsset.bundledURL(for: .autumnLobby) != nil
    private var hasShowroom: Bool {
        DuelCascadeurCharacterAsset.bundledURL(for: hero) != nil ||
            (Self.hasLobbyStage && (usesOriginalWeapons || DuelCharacterAsset.bundledURL(for: hero) != nil))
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
                    VStack(spacing: 16) {
                        HStack { closeButton; Spacer() }
                        Spacer()
                        ProgressView().tint(bronze)
                            .accessibilityIdentifier("duel.lobby.orientationTransition")
                        Text("正在进入横屏大厅…").font(.callout)
                        Spacer()
                    }
                    .padding(16)
                } else if wide {
                    stage(visibleRegion: showroomRegion)
                        .background(lobbyFrame(.stage))
                        .ignoresSafeArea()
                    // Only the edge scrims darken the scenery. These decorative
                    // layers must never capture the showroom's pan or pinch.
                    LinearGradient(stops: [.init(color: .black.opacity(0.58), location: 0),
                                           .init(color: .clear, location: 0.32),
                                           .init(color: .clear, location: 0.64),
                                           .init(color: .black.opacity(0.58), location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .ignoresSafeArea().allowsHitTesting(false)
                    landscapeLobby(width: geometry.size.width)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            HStack { closeButton; Spacer() }
                            let previewHeight = min(geometry.size.height * 0.47, 380)
                            if !dynamicTypeSize.isAccessibilitySize {
                                compactShowroom(height: previewHeight)
                            }
                            stackedActions
                        }
                        .padding(16)
                    }
                    .accessibilityIdentifier("duel.lobby.actions")
                }
            }
            .foregroundStyle(.white)
            .tint(bronze)
        }
        .coordinateSpace(name: "duel.lobby.layout")
        .sheet(isPresented: $showingHeroPreview) {
            NavigationStack {
                VStack(spacing: 8) {
                    stage().frame(maxWidth: .infinity, maxHeight: .infinity)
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
        .sheet(isPresented: $showingTalentSheet) {
            talentSheet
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
        .task {
            if !usesOriginalWeapons {
                DuelOriginalSound.shared.prewarmAsync()
                DuelAdaptiveBGM.shared.prewarmAsync()
                DuelProceduralVFXAssets.startPrewarm()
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
        .task(id: match == nil && !showingNetworkEntry) {
            guard usesOriginalWeapons else { return }
            guard match == nil && !showingNetworkEntry else { return }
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
        .onAppear {
            musicVisible = true
            let lobbyOpen = match == nil && !showingNetworkEntry
            if usesOriginalWeapons {
                music.update(visible: lobbyOpen)
            } else {
                DuelAdaptiveBGM.shared.setMode(lobbyOpen ? .lobby : .stopped, paused: bgmMuted)
            }
            gamepad.onAction = { action in handleLobbyGamepad(action) }
            gamepad.start()
            gamepad.setMenuActive(lobbyOpen)
        }
        .onDisappear {
            musicVisible = false
            if usesOriginalWeapons {
                music.update(visible: false)
            } else if match == nil && !showingNetworkEntry {
                DuelAdaptiveBGM.shared.setMode(.stopped)
            }
            gamepad.stop()
        }
        .onChange(of: match?.id) { _ in
            let visible = match == nil && !showingNetworkEntry
            if usesOriginalWeapons {
                music.update(visible: musicVisible && visible)
            } else {
                DuelAdaptiveBGM.shared.setMode((musicVisible && visible) ? .lobby : .stopped, paused: bgmMuted)
            }
            gamepad.setMenuActive(visible)
        }
        .onChange(of: showingNetworkEntry) { _ in
            let visible = match == nil && !showingNetworkEntry
            if usesOriginalWeapons {
                music.update(visible: musicVisible && visible)
            } else {
                DuelAdaptiveBGM.shared.setMode((musicVisible && visible) ? .lobby : .stopped, paused: bgmMuted)
            }
            gamepad.setMenuActive(visible)
        }
        .onChange(of: bgmMuted) { muted in
            guard !usesOriginalWeapons else { return }
            let visible = musicVisible && match == nil && !showingNetworkEntry
            DuelAdaptiveBGM.shared.setMode(visible ? .lobby : .stopped, paused: muted)
        }
        .fullScreenCover(item: $match) { selected in
            DuelMatchView(setup: selected.setup, verifiedIndex: selected.index)
        }
        .fullScreenCover(isPresented: $showingNetworkEntry) {
            DuelNetworkEntryView(
                heroes: usesOriginalWeapons ? [hero, selectedOpponent] : DuelGame.Hero.allCases,
                usesShadowArena: !usesOriginalWeapons,
                initialHero: hero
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
            let legacyGaleBlocked = usesOriginalWeapons && (hero == .gale || selectedOpponent == .gale)
            guard canStart, !legacyGaleBlocked else { return }
            releaseShowroomPreparation()
            showingNetworkEntry = true
        case .cancel:
            dismiss()
        case .menu:
            break
        }
    }

    private func stage(visibleRegion: CGRect? = nil) -> some View {
        ZStack {
            Color(red: 0.07, green: 0.075, blue: 0.09)
            if (!usesOriginalWeapons || (verifiedIndex != nil && preparedLobbyStage != nil)) && hasShowroom && match == nil && !showingNetworkEntry {
                DuelLobbyPreview(hero: hero, stageTheme: previewStageTheme,
                    requiresIntendedCharacter: usesOriginalWeapons,
                    verifiedIndex: verifiedIndex, preparedAutumnLobby: preparedLobbyStage, visibleRegion: visibleRegion,
                    onCatalogIdentity: { catalogIdentity = $0 },
                    onSelectedHero: { displayedHero = $0 })
                    .opacity(!usesOriginalWeapons || (roster.isAvailable(hero) && displayedHero == hero) ? 1 : 0)
                    .accessibilityIdentifier("duel.lobby.preview")
            }
            if usesOriginalWeapons && (!roster.isAvailable(hero) || displayedHero != hero) {
                Text(readinessMessage(hero)).font(.callout).foregroundStyle(.white.opacity(0.75))
                    .accessibilityIdentifier("duel.lobby.preparing")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("duel.lobby.showroom")
    }

    private func landscapeLobby(width: CGFloat) -> some View {
        let sideWidth = min(218, max(164, width * 0.235))
        return VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 8) {
                    closeButton
                    Text("裂隙对决").font(.title3.weight(.semibold)).tracking(2)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                    .frame(width: sideWidth, alignment: .leading)
                Spacer()
                if gamepad.hasController {
                    Label("手柄已连接 · ↑↓武者 ←→对手 A开战 X练习 Y联机", systemImage: "gamecontroller.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(red: 0.96, green: 0.86, blue: 0.62))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: Capsule())
                        .overlay(Capsule().stroke(bronze.opacity(0.45), lineWidth: 0.8))
                        .accessibilityIdentifier("duel.lobby.gamepadBadge")
                    Spacer()
                }
                VStack(alignment: .trailing, spacing: 3) {
                    if usesOriginalWeapons || ProcessInfo.processInfo.arguments.contains("-duel-legacy-controls") {
                        Text(DuelSourceMusic.temporaryLobbyNotice).font(.caption2)
                            .accessibilityIdentifier("duel.lobby.musicProvenance")
                    } else {
                        Button {
                            bgmMuted.toggle()
                        } label: {
                            Label(bgmMuted ? "战乐已静音" : "原创东方战乐",
                                  systemImage: bgmMuted ? "speaker.slash.fill" : "waveform")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.45), in: Capsule())
                                .overlay(Capsule().stroke(bronze.opacity(0.40), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(bgmMuted ? "取消战乐静音" : "静音原创东方战乐")
                        .accessibilityIdentifier("duel.lobby.bgmToggle")
                    }
                }
                    .foregroundStyle(bronze)
                    .frame(width: sideWidth, alignment: .trailing)
            }
            HStack(alignment: .top, spacing: 16) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle("选择武者")
                        ForEach(choices, id: \.self) { choice in heroButton(choice) }
                    }
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("duel.lobby.roster")
                .frame(width: sideWidth)
                // The empty center deliberately remains hit-test transparent.
                Color.clear
                    .frame(minWidth: 32, maxHeight: .infinity)
                    .background(lobbyFrame(.center))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        difficultyPicker
                        if !usesOriginalWeapons {
                            matchFormatPicker
                        }
                        opponentPicker
                        if !usesOriginalWeapons {
                            stagePicker
                            talentsButton
                        }
                        networkEntry
                        Divider().overlay(bronze.opacity(0.35))
                        skillHelp
                    }
                    .padding(12)
                    .background(.black.opacity(0.48), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(bronze.opacity(0.28), lineWidth: 1))
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("duel.lobby.actions")
                .frame(width: sideWidth)
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 12) {
                selectedIdentity.frame(maxWidth: .infinity, alignment: .leading)
                practiceButton
                tutorialButton
                startButton
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .top) { Rectangle().fill(bronze.opacity(0.6)).frame(height: 1) }
            .background(lobbyFrame(.rail))
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.backward")
                .font(.headline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回小游戏")
        .accessibilityIdentifier("duel.lobby.close")
    }

    private func lobbyFrame(_ region: DuelLobbyLayoutRegion) -> some View {
        GeometryReader { geometry in
            Color.clear.preference(key: DuelLobbyLayoutFrames.self,
                                   value: [region: geometry.frame(in: .named("duel.lobby.layout"))])
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var selectedIdentity: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(hero.name).font(.headline).foregroundStyle(bronze)
                .accessibilityIdentifier("duel.lobby.selectedHero")
            Text(detail(hero)).font(.caption).foregroundStyle(.white.opacity(0.8))
                .accessibilityIdentifier("duel.lobby.weaponIdentity")
            if !dynamicTypeSize.isAccessibilitySize {
                Text("拖动旋转 · 双指缩放").font(.caption2).foregroundStyle(.white.opacity(0.65))
                    .accessibilityIdentifier("duel.lobby.gestureHelp")
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).tracking(2).foregroundStyle(bronze)
    }

    private func heroButton(_ choice: DuelGame.Hero) -> some View {
        let selected = hero == choice
        return Button { hero = choice } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(selected ? bronze : .white.opacity(0.25))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(choice.name).font(.headline)
                    Text(usesOriginalWeapons && !roster.isAvailable(choice) ? readinessMessage(choice) : detail(choice))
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
            .background(LinearGradient(colors: selected ? [bronze.opacity(0.32), Color(red: 0.16, green: 0.12, blue: 0.06).opacity(0.88)] : [Color.black.opacity(0.62), Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.52)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? bronze : .white.opacity(0.18), lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!roster.isAvailable(choice))
        .opacity(roster.isAvailable(choice) ? 1 : 0.55)
        .accessibilityValue(!roster.isAvailable(choice) ? readinessMessage(choice) : selected ? "已选择" : "未选择")
        .accessibilityAddTraits(selected && roster.isAvailable(choice) ? .isSelected : [])
        .accessibilityIdentifier("duel.hero.\(choice.rawValue)")
    }

    private func readinessMessage(_ hero: DuelGame.Hero) -> String {
        if catalogLoadFailed || stageLoadFailed || (verifiedIndex != nil && !hasShowroom) { return "大厅资源未能载入，请返回后重试" }
        return catalogIdentity?.unavailableMessage(for: hero) ?? "人物准备中"
    }

    private var difficultyPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("电脑难度")
            Picker("电脑难度", selection: $difficulty) {
                Text("初练").tag(DuelGame.Difficulty.learning)
                Text("进阶").tag(DuelGame.Difficulty.challenging)
                Text("大师").tag(DuelGame.Difficulty.master)
            }
            .pickerStyle(.segmented)
            .environment(\.colorScheme, .dark)
        }
    }

    private var matchFormatPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("对战赛制")
            Picker("对战赛制", selection: $matchFormat) {
                Text("1v1").tag(DuelMatchFormat.solo1v1)
                Text("3v3 车轮战").tag(DuelMatchFormat.squad3v3)
            }
            .pickerStyle(.segmented)
            .environment(\.colorScheme, .dark)
            .accessibilityIdentifier("duel.lobby.format")
            if matchFormat == .squad3v3 {
                let squad = activeSquad
                HStack(spacing: 4) {
                    ForEach(Array(squad.enumerated()), id: \.offset) { idx, member in
                        Button {
                            guard idx > 0 else { return }
                            cycleSquadReserve(slot: idx)
                        } label: {
                            Text("\(idx + 1).\(member.name)")
                                .font(.system(size: 10, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(idx == 0 ? bronze.opacity(0.32) : Color.white.opacity(0.10),
                                            in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .stroke(idx == 0 ? bronze : Color.white.opacity(0.20), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .disabled(idx == 0)
                        .accessibilityLabel(idx == 0 ? "首发武者 \(member.name)" : "点击切换第 \(idx + 1) 位接力武者：\(member.name)")
                        .accessibilityIdentifier("duel.lobby.squad.\(idx)")
                    }
                }
            }
        }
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

    @ViewBuilder private var opponentPicker: some View {
        if !roster.opponents(for: hero).isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionTitle("对手")
                Picker("对手", selection: Binding(get: { selectedOpponent }, set: { opponentHero = $0 })) {
                    ForEach(roster.opponents(for: hero), id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .environment(\.colorScheme, .dark)
                .accessibilityIdentifier("duel.opponent")
            }
        }
    }

    private var stagePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("决斗舞台")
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
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(bronze.opacity(0.32), lineWidth: 0.9))
            }
            .accessibilityLabel("选择决斗舞台：\(stageSelection.title)")
            .accessibilityIdentifier("duel.lobby.stage")
        }
    }

    private var talentsButton: some View {
        let count = activeTalentCount(for: hero)
        return Button {
            showingTalentSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.bold())
                    .foregroundStyle(bronze)
                Text("\(hero.name) · 武者天赋")
                    .font(.caption.weight(.bold))
                Spacer()
                Text(count == 0 ? "经典" : "已配 \(count)/3")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(count > 0 ? bronze : .white.opacity(0.65))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(bronze.opacity(count > 0 ? 0.65 : 0.28), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duel.lobby.talents")
    }

    private var talentSheet: some View {
        let loadout = heroTalents[hero] ?? .standard
        let tiers = DuelHeroTalent.tiers(for: hero)
        return NavigationStack {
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

    private var startButton: some View {
        Button { start(.versus) } label: {
            VStack(spacing: 2) {
                Text("开始对决").font(.headline.bold())
                Text(!usesOriginalWeapons && matchFormat == .squad3v3 ? "3v3 车轮战" : "三局两胜").font(.caption2)
            }
            .frame(minWidth: 104, minHeight: 44)
            .padding(.horizontal, 10)
            .foregroundStyle(Color(red: 0.12, green: 0.09, blue: 0.05))
            .background(bronze, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(!canStart)
        .opacity(canStart ? 1 : 0.55)
        .accessibilityIdentifier("duel.start")
    }
    private var practiceButton: some View {
        Button("练习场") { start(.practice) }
            .buttonStyle(.bordered).controlSize(.large)
            .disabled(!canStart)
            .accessibilityIdentifier("duel.practice")
    }
    private var tutorialButton: some View {
        Button("操作教学") { start(.tutorial) }
            .buttonStyle(.bordered).controlSize(.large)
            .disabled(!canStart)
            .accessibilityIdentifier("duel.tutorial")
    }
    private var networkEntry: some View {
        let legacyGaleBlocked = usesOriginalWeapons && (hero == .gale || selectedOpponent == .gale)
        return Button {
            guard match == nil, !showingNetworkEntry, canStart, !legacyGaleBlocked else { return }
            releaseShowroomPreparation()
            showingNetworkEntry = true
        } label: {
            Label("双人选角 · 联机对战", systemImage: "person.2.fill")
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .disabled(!canStart || legacyGaleBlocked)
        .accessibilityIdentifier("duel.network.enter")
    }

    private var skillHelp: some View {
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

    private func compactShowroom(height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            stage()
            if !dynamicTypeSize.isAccessibilitySize {
                selectedIdentity.padding(16)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    .padding(12)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var stackedActions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("裂隙对决").font(DS.Font.title).accessibilityAddTraits(.isHeader)
            sectionTitle("选择武者")
            ForEach(choices, id: \.self) { choice in heroButton(choice) }
            if dynamicTypeSize.isAccessibilitySize {
                selectedIdentity
                Button { showingHeroPreview = true } label: {
                    Label("查看武者外观", systemImage: "rotate.3d").frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("duel.lobby.openHeroPreview")
            }
            difficultyPicker
            if !usesOriginalWeapons {
                matchFormatPicker
            }
            opponentPicker
            if !usesOriginalWeapons {
                stagePicker
                talentsButton
            }
            startButton
            practiceButton
            tutorialButton
            networkEntry
            skillHelp
        }
        .padding(16)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
    private func releaseShowroomPreparation() {
        preparedLobbyStage = nil
        displayedHero = nil
    }

    private func start(_ mode: DuelGame.Mode) {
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
