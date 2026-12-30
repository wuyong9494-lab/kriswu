import SceneKit
import SwiftUI
import UIKit
import simd

// MARK: - 大厅

/// 勇者乱斗的大厅（iPhone 上横着）：中间是自己选的角色（3D，站在台子上，手指拖着能转、点一下出手），
/// 上边奖杯（点开奖杯之路）、金币、赛季等级、名字，左边「冒险」「角色」「赛季」「和同事打」，
/// 右下普通 / 排位、带的本事、玩法卡片和大大的「开打」
struct ArenaHomeView: View {
    /// The normal entry keeps the full roster and all modes. The focused slice
    /// is opt-in through its own entry or the explicit simulator flow capture.
    var threeHeroSample = false
    @State private var sampleHero = ArenaQualitySample.selected(Brawler(rawValue: UserDefaults.standard.integer(forKey: "arena.sample.brawler")) ?? .ranger)
    @ObservedObject private var records = ArenaRecords.shared
    @ObservedObject private var growth = ArenaProgressStore.shared
    @ObservedObject private var resourcePack = ArenaResourcePackStore.shared
    @ObservedObject private var sourceLocalization = ArenaImportedLocalization.shared
    @ObservedObject private var sourceControls = ArenaImportedSourceControls.shared
    @State private var localizationRevision: UUID?
    @State private var mode = ArenaGame.Mode(rawValue: UserDefaults.standard.string(forKey: "arena.mode") ?? "") ?? .teamFight
    @State private var mapSelectionError: String?
    @State private var selectedMapID = UserDefaults.standard.string(forKey: "arena.map")
    @State private var brawler = Brawler(rawValue: UserDefaults.standard.integer(forKey: "arena.brawler")) ?? .knight
    @State private var playing: ArenaEntry?
    @State private var lobby: LobbyEntry?
    @State private var sheet: Sheet?
    @State private var lobbyPresented = false
    @Environment(\.accessibilityReduceMotion) private var reduceLobbyMotion
    /// 角色墙里点开的那一个（第三层：本事、攻击、大招）
    @State private var inspected: Brawler?
    /// 在「和同事打」里开的房间（面板收起来以后再进房间）
    @State private var pendingRoom: GameRoom?
    @State private var pendingBenchmark: ArenaEntry?
    /// 冒险
    @State private var adventure = false
    /// 组队开几个人的房间（2 是双人，3–6 是多人）
    @State private var partySize = 2
    @State private var friends = ArenaFriends.load()
    @State private var friendName = ""
    @State private var removingFriend: ArenaFriend?
    @State private var roomIssue: String?
    @Environment(\.dynamicTypeSize) private var textSize
    @FocusState private var socialInput: SocialInput?
    private enum SocialInput: Hashable { case friend, room }
    @State private var roomCode = ""
    /// 排位赛（只打 3v3，按段位加减排位分）
    @AppStorage("arena.ranked") private var ranked = false
    @AppStorage(ArenaSound.muteKey) private var muted = false
    @AppStorage("arena.performanceOverlay") private var performanceOverlay = false
    @AppStorage("arena.diagnosticVariant") private var diagnosticVariant = "baseline"
    @AppStorage("arena.purpleSample") private var purpleSample = false
    @AppStorage(ArenaSound.volumeKey) private var volume = 0.7
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    struct LobbyEntry: Identifiable {
        let id = UUID()
        let lobby: ArenaLobby
    }

    struct ArenaEntry: Identifiable {
        let id = UUID()
        let setup: ArenaController.Setup
    }

    enum Sheet: String, Identifiable {
        case brawlers, modes, loadout, road, together, season, settings, friends, party, shop, diagnostics, sample, threeHeroes, resources
        var id: String { rawValue }
    }

    private var resourceStatusText: String {
        if resourcePack.importing {
            let fraction = resourcePack.progress.isFinite ? max(0, min(1, resourcePack.progress)) : 0
            return "准备资源 · \(Int(fraction * 100))%"
        }
        if resourcePack.preparingResources { return "检查内置资源…" }
        return resourcePack.lobbySceneError == nil ? "游戏资源未就绪，查看并重试" : "大厅动画未加载，查看并重试"
    }

    @ViewBuilder private var lobbyStatus: some View {
        if let notice = growth.saveNotice ?? records.saveNotice {
            Button { sheet = .settings } label: {
                Label(notice, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.callout).padding(10).foregroundStyle(.white)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).frame(maxWidth: 440).padding(.top, 52)
        } else if resourcePack.preparingResources || resourcePack.error != nil || resourcePack.lobbySceneError != nil {
            Button { sheet = .resources } label: {
                HStack(spacing: 8) {
                    if resourcePack.preparingResources { ProgressView().tint(.white) }
                    else { Image(systemName: "exclamationmark.circle") }
                    Text(resourceStatusText)
                        .font(.caption).multilineTextAlignment(.leading)
                }.foregroundStyle(.white).padding(10)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).frame(maxWidth: 300).padding(.top, 52)
        }
    }

    private var progress: ArenaProgress { growth.progress }

    private var sourceControlRequest: ArenaLobbySourceControl.Request {
        .init(revision: resourcePack.contentRevision,
              values: .init(coins: progress.coins, trophies: progress.totalTrophies,
                            playerName: name, season: sourceSeason))
    }

    /// 选的角色还没解锁（比如换了一台手机）就用第一个
    private var chosen: Brawler {
        if ProcessInfo.processInfo.arguments.contains("-demo"),
           let raw = UserDefaults.standard.string(forKey: "arena.previewBrawler"),
           let number = Int(raw), let preview = Brawler(rawValue: number) { return preview }
        if ProcessInfo.processInfo.arguments.contains("-demo"), UserDefaults.standard.bool(forKey: "arena.previewRanger") { return .ranger }
        return threeHeroSample ? sampleHero : (progress.isUnlocked(brawler) ? brawler : .knight)
    }

    /// 一对一另外带的两个：解锁了的里面奖杯最多的
    private var duelPartners: [Brawler] {
        let others = Brawler.allCases.filter { $0 != chosen && progress.isUnlocked($0) }
        return Array(others.sorted {
            progress.trophies($0) != progress.trophies($1) ? progress.trophies($0) > progress.trophies($1) : $0.rawValue < $1.rawValue
        }.prefix(2))
    }

    private var name: String {
        let value = (store.settings.aliases.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "我" : value
    }

    private var sourceSeason: ArenaLobbySourceControl.Season {
        .init(tier: progress.season.tier, points: seasonTierPoints,
              pointsPerTier: ArenaSeason.pointsPerTier, hasReward: hasSeasonPrize)
    }

    var body: some View {
        GeometryReader { geo in
            let composition = ArenaLobbyComposition(size: geo.size)
            let compact = composition.compact
            ZStack {
                ArenaLobbyBackground(live: playing == nil && lobby == nil && !adventure && sheet == nil)
                Group {
                    if let hero = sourceHero, let entry = resourcePack.manifest?.heroes.first(where: { $0.id == hero.id }),
                       let path = entry.modelFile, let url = resourcePack.url(for: path) {
                        ArenaImportedHeroView(url: url, name: hero.name, idleAnimation: entry.idleAnimation, heroID: hero.id,
                            live: playing == nil && lobby == nil && !adventure && sheet == nil)
                    } else {
                        ArenaShowcase(brawler: chosen, skin: progress.skin(chosen),
                            live: playing == nil && lobby == nil && !adventure && sheet == nil, qualitySample: threeHeroSample)
                    }
                }
                    .frame(width: composition.heroSize.width, height: composition.heroSize.height)
                    .position(composition.heroCenter)
                VStack(spacing: 0) {
                    compactTopBar(composition: composition)
                    Spacer(minLength: 0)
                    lobbyFooter(composition: composition)
                }.padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
                    .offset(y: lobbyPresented || reduceLobbyMotion ? 0 : 12)
                    .opacity(lobbyPresented || reduceLobbyMotion ? 1 : 0)
                Group {
                    if let hero = sourceHero {
                        Button { sheet = .resources } label: {
                            VStack(spacing: 3) {
                                Text(hero.name).font(.headline)
                                Text("生命 \(hero.health) · \(hero.weapon?.ammoCapacity ?? 0) 发弹药").font(.caption)
                                let record = ArenaSourceProgressStore.shared.record(for: hero.id)
                                Text("\(record.matches) 场 · \(record.wins) 胜").font(.caption2)
                            }.foregroundStyle(.white).padding(8).background(.black.opacity(0.45), in: Capsule())
                        }.buttonStyle(.plain)
                    } else { heroStatus }
                }
                    .frame(width: composition.heroBadgeFrame.width, height: composition.heroBadgeFrame.height)
                    .position(composition.heroBadgeCenter)
                    .opacity(lobbyPresented ? 1 : 0)
                // Reference composition: event tile above a compact left rail,
                // social rail on the right, equipment beside the hero's feet.
                Button { sheet = .season } label: {
                    VStack(spacing: 1) {
                        ArenaLobbyIcon("ArenaIconSeason").frame(width: 29, height: 29)
                        Text("赛季活动").font(.system(size: 10, weight: .black))
                    }.foregroundStyle(.white).frame(width: 68, height: 47)
                }.buttonStyle(ArenaLobbyRailStyle())
                    .position(x: compact ? 120 : 48, y: 82)
                VStack(spacing: composition.railGap) {
                    quietMenu("商店", symbol: "bag.fill", compact: compact) { sheet = .shop }
                    quietMenu("英雄", symbol: "person.crop.square.fill", compact: compact) {
                        sheet = resourcePack.manifest?.heroes.isEmpty == false ? .resources : .brawlers
                    }
                    quietMenu("活动", symbol: "star.circle.fill", compact: compact) { sheet = .season }
                }.position(composition.leftCenter)
                VStack(spacing: composition.railGap) {
                    quietMenu("好友", symbol: "person.2.fill", compact: compact) { sheet = .friends }
                    quietMenu("联机", symbol: "shield.fill", compact: compact) { withPlayableHero { sheet = .together } }
                    quietMenu("组队", symbol: "person.3.fill", compact: compact) { withPlayableHero { sheet = .party } }
                }.position(composition.socialCenter)
                Button { withPlayableHero { adventure = true } } label: {
                    HStack(spacing: 5) {
                        ArenaLobbyIcon("ArenaIconAdventure").frame(width: 35, height: 35)
                        Text("冒险乐园").font(.system(size: 15, weight: .black))
                    }.frame(width: composition.adventureSize.width, height: composition.adventureSize.height)
                }.buttonStyle(ArenaLobbyButtonStyle(tint: .yellow, primary: true))
                    .position(composition.adventureCenter)
                VStack(spacing: 8) {
                    Button { sheet = sourceHero == nil ? .loadout : .resources } label: {
                        ArenaLobbyIcon(sourceHero == nil ? "ArenaIconUpgrade" : "ArenaIconHero").frame(width: 29, height: 29)
                            .frame(width: 44, height: 44)
                    }.buttonStyle(ArenaLobbyButtonStyle(tint: .green))
                        .accessibilityLabel(sourceHero == nil ? "金币升级英雄与装备技能" : "原版英雄资料")
                    Button { sheet = .brawlers } label: {
                        Image(systemName: "tshirt.fill").font(.system(size: 23, weight: .heavy))
                            .frame(width: 44, height: 44)
                    }.buttonStyle(ArenaLobbyButtonStyle(tint: .white))
                        .accessibilityLabel("选择英雄和皮肤")
                }.position(composition.equipmentCenter)
                inviteButton(composition: composition)
            }
            .overlay(alignment: .top) { lobbyStatus }
        }
        .modifier(ArenaLandscape())
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // Identifiers on this container propagate to buttons and overwrite their IDs.
        .onAppear {
            if reduceLobbyMotion { lobbyPresented = true }
            else { withAnimation(.easeOut(duration: 0.24)) { lobbyPresented = true } }
            growth.refreshSeason()
            if resourcePack.manifest != nil || !resourcePack.enabled { reconcileMapSelection() }
            if UserDefaults.standard.bool(forKey: "arena.openSettings") { sheet = .settings }
            ArenaSound.shared.enterLobby()
        }
        .alert("暂时无法开始对战", isPresented: Binding(get: { mapSelectionError != nil }, set: { if !$0 { mapSelectionError = nil } })) {
            Button("知道了", role: .cancel) { mapSelectionError = nil }
        } message: { Text(mapSelectionError ?? "") }
        .onChange(of: volume) { _ in ArenaSound.shared.volumeChanged() }
        .onChange(of: resourcePack.combatHeroID) { _ in reconcileMapSelection() }
        .onChange(of: resourcePack.contentRevision) { _ in reconcileMapSelection() }
        .task { await ArenaResourcePackStore.shared.loadBundledPackIfNeeded() }
        .task(id: sourceControlRequest) {
            let request = sourceControlRequest
            if localizationRevision != request.revision {
                await sourceLocalization.load(store: resourcePack)
                guard !Task.isCancelled else { return }
                localizationRevision = request.revision
            }
            await sourceControls.load(store: resourcePack, localization: sourceLocalization, values: request.values)
        }
        .fullScreenCover(item: $sheet, onDismiss: {
            socialInput = nil
            roomIssue = nil
            if let entry = pendingBenchmark {
                pendingBenchmark = nil
                playing = entry
                return
            }
            guard let room = pendingRoom else { return }
            pendingRoom = nil
            lobby = LobbyEntry(lobby: ArenaLobby(room: room, mode: mode, brawler: chosen, sourceHero: sourceHero))
        }) { item in
            sheetContent(item)
        }
        .fullScreenCover(isPresented: $adventure, onDismiss: { ArenaSound.shared.enterLobby() }) {
            ArenaStoryView(brawler: chosen, partners: duelPartners, name: name, sourceHero: sourceHero)
        }
        .fullScreenCover(item: $playing, onDismiss: { ArenaSound.shared.enterLobby() }) { entry in
            ArenaPlayView(setup: entry.setup)
        }
        .fullScreenCover(item: $lobby, onDismiss: { ArenaSound.shared.enterLobby() }) { entry in
            ArenaRoomView(lobby: entry.lobby)
        }
    }

    private var heroStatus: some View {
        let loadout = progress.loadout(for: chosen)
        return Button { sheet = .loadout } label: {
            HStack(spacing: 5) {
                HStack(spacing: 4) {
                    ArenaLobbyIcon("ArenaIconTrophy").frame(width: 22, height: 24)
                    Text("\(progress.trophies(chosen))").monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                }.padding(.horizontal, 8).frame(height: 30)
                    .background(Color(red: 0.13, green: 0.72, blue: 0.83))
                    .overlay(Rectangle().stroke(.black.opacity(0.7), lineWidth: 2))
                Text("\(progress.level(chosen))")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .frame(width: 32, height: 36)
                    .background(Color.purple, in: Capsule())
                    .overlay(Capsule().stroke(Color(red: 0.93, green: 0.49, blue: 1), lineWidth: 3))
                HStack(spacing: 3) {
                    equipmentBadge("bolt.fill", tint: .green, unlocked: loadout.gadget != nil)
                    equipmentBadge("star.fill", tint: .yellow, unlocked: loadout.starPower != nil)
                    equipmentBadge("bolt.shield.fill", tint: .purple, unlocked: loadout.hypercharge)
                }.padding(4)
                    .background(Color(red: 0.14, green: 0.13, blue: 0.25), in: RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.7), lineWidth: 2))
            }.font(.system(size: 17, weight: .black, design: .rounded))
                .foregroundStyle(.white).arenaOutline(1)
                .padding(.vertical, 4)
        }.buttonStyle(.plain).accessibilityLabel("\(chosen.name)，等级\(progress.level(chosen))，小道具\(loadout.gadget?.name ?? "未解锁")，星徽\(loadout.starPower?.name ?? "未解锁")，超级充能\(loadout.hypercharge ? "已解锁" : "未解锁")，打开升级与技能")
    }

    private func equipmentBadge(_ symbol: String, tint: Color, unlocked: Bool) -> some View {
        Image(systemName: unlocked ? symbol : "lock.fill")
            .font(.system(size: 14, weight: .black))
            .foregroundStyle(unlocked ? Color.white : .white.opacity(0.55))
            .frame(width: 25, height: 25)
            .background(unlocked ? tint : Color.gray.opacity(0.35), in: Circle())
            .overlay(Circle().stroke(Color.black.opacity(0.65), lineWidth: 1.5))
    }

    private var seasonTierPoints: Int {
        progress.season.tier >= ArenaSeason.tiers ? ArenaSeason.pointsPerTier : progress.season.points % ArenaSeason.pointsPerTier
    }

    private var hasSeasonPrize: Bool {
        let tier = min(progress.season.tier, ArenaSeason.tiers)
        return tier > 0 && (1...max(tier, 1)).contains { !progress.season.claimed.contains($0) }
    }

    @ViewBuilder
    private func quietMenu(_ title: String, symbol: String, compact: Bool = false, action: @escaping () -> Void) -> some View {
        if resourcePack.enabled,
           let role = ArenaLobbySourceControl.Role.allCases.first(where: { $0.title == title }),
           let control = sourceControls.controls[role] {
            Button(action: action) {
                ArenaSourceControlVisual(control: control, live: playing == nil && lobby == nil && !adventure && sheet == nil)
                    .id(resourcePack.contentRevision)
                    .frame(width: 67, height: compact ? 44 : 49)
                    .contentShape(ArenaSourceControlHitShape(imageSize: control.image.size, region: control.hitRegion))
            }.buttonStyle(.plain)
                .accessibilityLabel(sourceLocalization.menuTitle(title))
                .accessibilityIdentifier(title == "英雄" ? "arena.openHeroes" : "arena.menu.\(title)")
        } else {
            nativeQuietMenu(title, symbol: symbol, compact: compact, action: action)
        }
    }

    private func nativeQuietMenu(_ title: String, symbol: String, compact: Bool, action: @escaping () -> Void) -> some View {
        let item = ArenaLobbyEmblem.menu(symbol)
        return Button(action: action) {
            VStack(spacing: -2) {
                Group {
                    if let role = ["英雄": "heroes", "商店": "shop", "好友": "friends"][title],
                       let image = ArenaImportedMenuAssets.shared.image(for: role) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else { ArenaLobbyIcon(item.asset).foregroundStyle(item.tint) }
                }.frame(width: 35, height: 31).rotationEffect(.degrees(-5))
                    .shadow(color: .black.opacity(0.8), radius: 0, x: 1, y: 2)
                Text(sourceLocalization.menuTitle(title)).font(.system(size: 13, weight: .black, design: .rounded)).arenaOutline(1)
            }.foregroundStyle(.white).frame(width: 67, height: compact ? 44 : 49)
        }.buttonStyle(ArenaLobbyRailStyle())
            .accessibilityLabel(sourceLocalization.menuTitle(title))
            .accessibilityIdentifier(title == "英雄" ? "arena.openHeroes" : "arena.menu.\(title)")
    }

    private func compactTopBar(composition: ArenaLobbyComposition) -> some View {
        HStack(spacing: composition.topGap) {
            profileButton(width: composition.profileWidth)
            trophyRoadButton(width: composition.roadWidth)
            Spacer(minLength: 0)
            coinCounter(width: composition.coinWidth)
            lobbyCounter("\(progress.season.points)", asset: "ArenaIconSeason", tint: .green, label: "赛季经验", width: composition.counterWidth) { sheet = .season }
            lobbyCounter("\(progress.season.tier)", asset: "ArenaIconRank", tint: .purple, label: "通行证等级", width: composition.counterWidth) { sheet = .season }
            Button { muted.toggle(); ArenaSound.shared.muteChanged(battle: false) } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 18, weight: .black))
                    .frame(width: 44, height: 44)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .white)).accessibilityLabel(muted ? "打开声音" : "静音")
            settingsButton
            Button {
                ArenaOrientation.releaseAll(); ArenaSound.shared.leaveLobby(); dismiss()
            } label: {
                Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .white)).accessibilityLabel("离开勇者乱斗")
        }.foregroundStyle(.white).frame(height: 44)
    }

    @ViewBuilder
    private func profileButton(width: CGFloat) -> some View {
        if resourcePack.enabled, let control = sourceControls.controls[.profile], control.title == name {
            Button { sheet = .brawlers } label: {
                ArenaSourceControlVisual(control: control, live: false)
                    .frame(width: width, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("\(name)，英雄收藏")
                .accessibilityIdentifier("arena.profile")
        } else {
            Button { sheet = .brawlers } label: {
                HStack(spacing: 5) {
                    ArenaLobbyIcon("ArenaIconHero").foregroundStyle(.white)
                        .frame(width: 29, height: 29).padding(3).background(.purple)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.system(size: 12, weight: .black)).lineLimit(1)
                        Text("英雄收藏").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.75))
                    }
                }.padding(.horizontal, 6).frame(width: width, height: 44)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .purple))
                .accessibilityLabel("\(name)，英雄收藏")
                .accessibilityIdentifier("arena.profile")
        }
    }

    @ViewBuilder
    private func trophyRoadButton(width: CGFloat) -> some View {
        if resourcePack.enabled, let control = sourceControls.controls[.trophies],
           control.title == String(progress.totalTrophies) {
            Button { sheet = .road } label: {
                ArenaSourceControlVisual(control: control, live: false)
                    .frame(width: width, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("奖杯之路，\(progress.totalTrophies) 奖杯")
                .accessibilityIdentifier("arena.trophyRoad")
        } else {
            Button { sheet = .road } label: {
                HStack(spacing: 3) {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    Text(compactCounter(String(progress.totalTrophies)))
                        .font(.system(size: 14, weight: .black)).lineLimit(1).minimumScaleFactor(0.5)
                }.frame(width: width, height: 44)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .yellow))
                .accessibilityLabel("奖杯之路，\(progress.totalTrophies) 奖杯")
                .accessibilityIdentifier("arena.trophyRoad")
        }
    }

    @ViewBuilder
    private func coinCounter(width: CGFloat) -> some View {
        if resourcePack.enabled, let control = sourceControls.controls[.coins],
           control.title == String(progress.coins) {
            Button { sheet = .shop } label: {
                ArenaSourceControlVisual(control: control, live: false)
                    .frame(width: width, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("金币，打开商店，\(progress.coins)")
                .accessibilityIdentifier("arena.coins")
        } else {
            lobbyCounter(String(progress.coins), asset: "ArenaIconCoins", tint: .yellow,
                         label: "金币，打开商店", width: width) { sheet = .shop }
                .accessibilityIdentifier("arena.coins")
        }
    }

    @ViewBuilder
    private func inviteButton(composition: ArenaLobbyComposition) -> some View {
        if resourcePack.enabled, let control = sourceControls.controls[.invite] {
            let frame = composition.sourceInviteFrame
            Button { withPlayableHero { sheet = .party } } label: {
                ArenaSourceControlVisual(control: control, live: false)
                    .frame(width: frame.width, height: frame.height)
                    .contentShape(ArenaSourceControlHitShape(imageSize: control.image.size, region: control.hitRegion))
            }.buttonStyle(.plain)
                .position(x: frame.midX, y: frame.midY)
                .accessibilityLabel("邀请队友")
                .accessibilityIdentifier("arena.inviteTeam")
        } else {
            Button { withPlayableHero { sheet = .party } } label: {
                Image(systemName: "plus").font(.system(size: 28, weight: .black))
                    .frame(width: 44, height: 44)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .green))
                .position(composition.inviteCenter)
                .accessibilityLabel("邀请队友")
                .accessibilityIdentifier("arena.inviteTeam")
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        if resourcePack.enabled, let control = sourceControls.controls[.menu] {
            Button { sheet = .settings } label: {
                ArenaSourceControlVisual(control: control, live: false)
                    .frame(width: 44, height: 44)
                    // Keep the header's full 44-point tap target while fitting
                    // the original wide button without stretching its artwork.
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("游戏设置")
                .accessibilityIdentifier("arena.settings")
        } else {
            Button { sheet = .settings } label: {
                Group {
                    if let image = ArenaImportedMenuAssets.shared.image(for: "settings") {
                        Image(uiImage: image).resizable().scaledToFit().padding(9)
                    } else { Image(systemName: "line.3.horizontal").font(.system(size: 22, weight: .black)) }
                }.frame(width: 44, height: 44)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .white)).accessibilityLabel("游戏设置")
                .accessibilityIdentifier("arena.settings")
        }
    }

    private func lobbyCounter(_ value: String, asset: String, tint: Color, label: String, width: CGFloat = 76,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: width < 70 ? 3 : 5) {
                ArenaLobbyIcon(asset).foregroundStyle(tint).frame(width: width < 70 ? 18 : 25, height: 25)
                Text(compactCounter(value)).font(.system(size: width < 70 ? 14 : 17, weight: .black, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.55)
            }.foregroundStyle(.white).arenaOutline(1)
                .padding(.horizontal, width < 70 ? 4 : 6).frame(width: width, height: 44)
                .background(Color(red: 0.04, green: 0.11, blue: 0.24).opacity(0.88))
        }.buttonStyle(.plain).accessibilityLabel("\(label)，\(value)")
    }

    private func compactCounter(_ value: String) -> String {
        guard let number = Int(value) else { return value }
        if number >= 100_000_000 { return String(format: "%.1f亿", Double(number) / 100_000_000) }
        if number >= 100_000 { return String(format: "%.1f万", Double(number) / 10_000) }
        return value
    }

    private var seasonPassButton: some View {
        Group {
            if resourcePack.enabled, let control = sourceControls.controls[.season],
               control.binding == sourceControlRequest.values.binding(for: .season,
                   localizedTitle: sourceLocalization.menuTitle(ArenaLobbySourceControl.Role.season.title)) {
                Button { sheet = .season } label: {
                    ArenaSourceControlVisual(control: control,
                        live: playing == nil && lobby == nil && !adventure && sheet == nil)
                        .id(control.id)
                        .frame(width: 110, height: 69).contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                Button { sheet = .season } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            ArenaLobbyIcon("ArenaIconPass").frame(width: 42, height: 31)
                            Text("\(progress.season.tier)").font(.system(size: 22, weight: .black))
                        }
                        Text("乱斗通行证").font(.system(size: 11, weight: .black))
                        ProgressView(value: Double(seasonTierPoints), total: Double(ArenaSeason.pointsPerTier))
                            .tint(.yellow).frame(width: 90)
                        Text("\(seasonTierPoints)/\(ArenaSeason.pointsPerTier)")
                            .font(.system(size: 9, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                    }.padding(.horizontal, 8).frame(width: 110, height: 69)
                }.buttonStyle(ArenaLobbyButtonStyle(tint: .yellow))
            }
        }
        .overlay(alignment: .topTrailing) {
            if hasSeasonPrize {
                Text("!").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                    .frame(width: 20, height: 20).background(.red, in: Circle())
                    .overlay(Circle().stroke(.black, lineWidth: 1.5)).offset(x: 5, y: -5)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityLabel("乱斗通行证，等级\(progress.season.tier)，进度\(seasonTierPoints)/\(ArenaSeason.pointsPerTier)\(hasSeasonPrize ? "，有奖励可领取" : "")")
        .accessibilityIdentifier("arena.seasonPass")
    }

    private func lobbyFooter(composition: ArenaLobbyComposition) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            seasonPassButton
            if resourcePack.enabled, let control = sourceControls.controls[.quests] {
                Button { sheet = .season } label: {
                    ArenaSourceControlVisual(control: control, live: false)
                        .frame(width: 44, height: 56)
                        .contentShape(ArenaSourceControlHitShape(imageSize: control.image.size, region: control.hitRegion))
                }.buttonStyle(.plain).accessibilityLabel(sourceLocalization.menuTitle("任务"))
                    .accessibilityIdentifier("arena.menu.任务")
            } else {
                Button { sheet = .season } label: {
                    VStack(spacing: 1) {
                        ArenaLobbyIcon("ArenaIconQuest").frame(width: 34, height: 34)
                        Text("任务").font(.system(size: 12, weight: .black))
                    }.frame(width: 44, height: 56)
                }.buttonStyle(ArenaLobbyButtonStyle(tint: .cyan))
            }
            Spacer(minLength: 0)
            Button { sheet = .modes } label: {
                HStack(spacing: 8) {
                    ArenaLobbyIcon("ArenaIconBattle").foregroundStyle(.purple).frame(width: 34, height: 39)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(threeHeroSample && sourceHero == nil ? "双闸交汇" : playMode.title).font(.system(size: 21, weight: .black, design: .rounded))
                        if threeHeroSample && sourceHero == nil {
                            Text("本地对战 · 电脑队友 / 对手").font(.system(size: 10, weight: .bold))
                        } else {
                            Text(selectedMapTitle)
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.75))
                        }
                    }.lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(.system(size: 15, weight: .black))
                }.padding(.horizontal, 9).frame(width: composition.modeWidth, height: 61)
            }.buttonStyle(ArenaLobbyButtonStyle(tint: .purple))
                .overlay(alignment: .topTrailing) {
                    if !composition.compact && !threeHeroSample {
                        ArenaLobbyQuestCountdown().offset(y: -16).allowsHitTesting(false)
                    }
                }
            VStack(spacing: 3) {
                Text(sourceHero != nil ? "原版英雄 · 普通对战" : threeHeroSample ? "三英雄对战 · 本地" : (ranked ? "排位对战" : "普通对战")).font(.system(size: 11, weight: .black))
                    .foregroundStyle(.white).frame(width: composition.battleWidth, height: 24)
                if resourcePack.enabled, let control = sourceControls.controls[.battle] {
                    Button { start() } label: {
                        ArenaSourceControlVisual(control: control, live: false)
                            .id(resourcePack.contentRevision)
                            .frame(width: composition.battleWidth, height: 61)
                            .contentShape(ArenaSourceControlHitShape(imageSize: control.image.size, region: control.hitRegion))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(sourceLocalization.menuTitle("对战"))
                        .accessibilityIdentifier("arena.start")
                } else {
                    Button { start() } label: {
                        Text("对战").font(.system(size: 30, weight: .black, design: .rounded))
                            .frame(width: composition.battleWidth, height: 61)
                            .background {
                                if let image = ArenaImportedMenuAssets.shared.image(for: "play") {
                                    Image(uiImage: image).resizable(capInsets: ArenaImportedMenuAssets.shared.capInsets(for: "play"), resizingMode: .stretch).allowsHitTesting(false)
                                }
                            }
                    }.buttonStyle(ArenaLobbyButtonStyle(tint: .yellow, primary: true))
                        .accessibilityIdentifier("arena.start")
                }
            }
        }.foregroundStyle(.white).frame(height: 92)
    }

    // MARK: 上边

    private var topBar: some View {
        HStack(spacing: DS.Space.s) {
            Button {
                ArenaOrientation.releaseAll()
                ArenaSound.shared.leaveLobby()
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.black.opacity(0.3), in: Circle())
            }
            .accessibilityLabel("离开勇者乱斗")
            Button {
                muted.toggle()
                ArenaSound.shared.muteChanged(battle: false)
            } label: {
                Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.black.opacity(0.3), in: Circle())
            }
            .accessibilityLabel(muted ? "打开声音" : "静音")
            Button {
                sheet = .settings
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(.black.opacity(0.3), in: Circle())
            }
            .accessibilityLabel("游戏设置")
            trophyPill
            coinPill
            gemPill
            seasonPill
            Spacer()
            pill {
                Image(systemName: "person.crop.circle.fill").foregroundStyle(.white.opacity(0.9))
                Text(name).lineLimit(1)
            }
        }
    }

    /// 奖杯：总数，下面一条走到奖杯之路下一个点的进度（点一下看奖杯之路）
    private var trophyPill: some View {
        Button {
            sheet = .road
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "trophy.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(progress.totalTrophies)")
                    if let next = progress.nextMilestone {
                        let start = ArenaProgress.road.last { $0.trophies <= max(progress.totalTrophies, progress.reached) }?.trophies ?? 0
                        let fraction = CGFloat(min(max(progress.totalTrophies - start, 0), next.trophies - start)) / CGFloat(max(next.trophies - start, 1))
                        Capsule().fill(.black.opacity(0.45))
                            .frame(width: 70, height: 5)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.orange).frame(width: 70 * fraction, height: 5)
                            }
                    }
                }
            }
            .font(.system(size: 18, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .arenaOutline(2)
            .padding(.horizontal, 14)
            .frame(height: 54)
            .background(Color(red: 0.18, green: 0.22, blue: 0.38), in: Capsule())
            .overlay(Capsule().strokeBorder(.black, lineWidth: 4))
            .overlay(alignment: .top) {
                Capsule().fill(.white.opacity(0.28)).frame(height: 8).padding(.horizontal, 18).padding(.top, 7)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("奖杯 \(progress.totalTrophies)，看奖杯之路")
    }

    /// 金币：大号黑边，点一下进商店
    private var coinPill: some View {
        Button {
            sheet = .shop
        } label: {
            HStack(spacing: 6) {
                Text("币")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(Color(red: 0.35, green: 0.18, blue: 0))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color(red: 1, green: 0.82, blue: 0.2)))
                    .overlay(Circle().strokeBorder(.black, lineWidth: 2))
                Text("\(progress.coins)")
            }
            .font(.system(size: 28, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .arenaOutline(3)
            .padding(.horizontal, 14)
            .frame(height: 54)
            .background(Color(red: 0.42, green: 0.28, blue: 0.05), in: Capsule())
            .overlay(Capsule().strokeBorder(.black, lineWidth: 4))
            .overlay(alignment: .top) {
                Capsule().fill(.white.opacity(0.28)).frame(height: 8).padding(.horizontal, 18).padding(.top, 7)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("金币 \(progress.coins)，打开商店")
    }

    /// 宝石先占位，和金币对齐，还不能花
    private var gemPill: some View {
        HStack(spacing: 6) {
            Text("宝")
                .font(.system(size: 16, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color(red: 0.2, green: 0.85, blue: 0.95)))
                .overlay(Circle().strokeBorder(.black, lineWidth: 2))
            Text("0")
        }
        .font(.system(size: 22, weight: .black, design: .rounded).monospacedDigit())
        .foregroundStyle(.white.opacity(0.7))
        .arenaOutline(2)
        .padding(.horizontal, 12)
        .frame(height: 54)
        .background(Color(red: 0.08, green: 0.28, blue: 0.34), in: Capsule())
        .overlay(Capsule().strokeBorder(.black, lineWidth: 4))
        .overlay(alignment: .top) {
            Capsule().fill(.white.opacity(0.28)).frame(height: 8).padding(.horizontal, 18).padding(.top, 7)
        }
        .accessibilityLabel("宝石还没开放")
    }

    /// 赛季：几级，下面一条到下一级的经验；有能领的奖励、没做完的任务冒个点
    private var seasonPill: some View {
        let state = progress.season
        let into = state.tier >= ArenaSeason.tiers ? ArenaSeason.pointsPerTier : state.points % ArenaSeason.pointsPerTier
        let waiting = (1...max(state.tier, 1)).contains { $0 <= state.tier && !state.claimed.contains($0) }
        return Button {
            sheet = .season
        } label: {
            HStack(spacing: 6) {
                Text("季")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color(red: 0.55, green: 0.32, blue: 0.95)))
                    .overlay(Circle().strokeBorder(.black, lineWidth: 2))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(state.tier)级")
                    Capsule().fill(.black.opacity(0.45))
                        .frame(width: 70, height: 5)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color(red: 0.7, green: 0.5, blue: 1))
                                .frame(width: 70 * CGFloat(into) / CGFloat(ArenaSeason.pointsPerTier), height: 5)
                        }
                }
            }
            .font(.system(size: 16, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .arenaOutline(2)
            .padding(.horizontal, 12)
            .frame(height: 54)
            .background(Color(red: 0.28, green: 0.16, blue: 0.48), in: Capsule())
            .overlay(Capsule().strokeBorder(.black, lineWidth: 4))
            .overlay(alignment: .top) {
                Capsule().fill(.white.opacity(0.28)).frame(height: 8).padding(.horizontal, 18).padding(.top, 7)
            }
            .overlay(alignment: .topTrailing) {
                if waiting {
                    Circle().fill(Color(uiColor: ArenaPalette.gold)).frame(width: 10, height: 10).offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("赛季 \(state.tier) 级，看任务和奖励")
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6, content: content)
            .font(.system(size: 18, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .arenaInk()
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(.black.opacity(0.45), in: Capsule())
            .overlay(Capsule().strokeBorder(.black, lineWidth: 3))
    }

    // MARK: 左边

    /// 左边的方块按钮：上面图标、下面字，底下一道深色的边
    private func tile<Icon: View>(_ title: String, face: Color, edge: Color, @ViewBuilder icon: () -> Icon,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                icon().frame(height: 34)
                Text(title)
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 82, height: 72)
        }
        .buttonStyle(ArenaTileButton(face: face, edge: edge))
    }

    private func miniTile(_ title: String, mark: String, face: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(mark)
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                    .frame(height: 22)
                Text(title)
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: 58, height: 52)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(face)
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.22))
                            .frame(height: 12).padding(.horizontal, 4).padding(.top, 3)
                    }
            )
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black, lineWidth: 3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: 中间：角色的名字、等级、升级

    private var brawlerPlate: some View {
        let level = progress.level(chosen)
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text("\(level)")
                    .font(.system(size: 15, weight: .black, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color(red: 0.55, green: 0.3, blue: 0.95)))
                    .overlay(Circle().strokeBorder(.black.opacity(0.7), lineWidth: 2))
                    .accessibilityLabel("\(level) 级")
                Text(chosen.name)
                    .font(.system(size: 26, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(2)
                Button {
                    sheet = .party
                } label: {
                    Text("+")
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color(red: 0.2, green: 0.72, blue: 0.45)))
                        .overlay(Circle().strokeBorder(.black.opacity(0.75), lineWidth: 3))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("组队")
            }
            HStack(spacing: 8) {
                Label("\(progress.trophies(chosen))", systemImage: "trophy.fill")
                    .foregroundStyle(.orange)
                Text(chosen.role)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.3)))
            }
            .font(.system(size: 13, weight: .heavy, design: .rounded).monospacedDigit())
            .arenaInk()
            if let cost = progress.upgradeCost(chosen) {
                Button {
                    ArenaSound.shared.menu(growth.upgrade(chosen) ? .uiUpgrade : .uiError)
                } label: {
                    HStack(spacing: 4) {
                        Text("升到 \(level + 1) 级")
                        Image(systemName: "dollarsign.circle.fill").foregroundStyle(.yellow)
                        Text("\(cost)").monospacedDigit()
                    }
                }
                .buttonStyle(ArenaGameButton(face: ArenaGameButton.green.face, edge: ArenaGameButton.green.edge, height: 38))
                .disabled(progress.coins < cost)
                .opacity(progress.coins < cost ? 0.55 : 1)
            } else {
                Text("满级了")
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .foregroundStyle(Color(uiColor: ArenaPalette.gold))
                    .arenaOutline(1)
            }
        }
    }

    // MARK: 右边：带的本事、玩法、开打

    private var rightPanel: some View {
        VStack(alignment: .trailing, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                rankedSwitch
                loadoutChips
            }
            modeCard
            Button {
                start()
            } label: {
                Text("开打").frame(width: 248)
            }
            .buttonStyle(ArenaGameButton(face: ArenaGameButton.yellow.face, edge: ArenaGameButton.yellow.edge, height: 78))
        }
    }

    /// 带的小道具、星徽、超级充能（没解锁的灰着带锁），点一下去选
    private var loadoutChips: some View {
        let loadout = progress.loadout(for: chosen)
        return Button {
            sheet = .loadout
        } label: {
            HStack(spacing: 6) {
                chip(color: ArenaPalette.gadget, locked: loadout.gadget == nil) {
                    Image(systemName: loadout.gadget == nil ? "lock.fill" : "sparkles")
                        .font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                }
                chip(color: ArenaPalette.gold, locked: loadout.starPower == nil) {
                    Image(systemName: loadout.starPower == nil ? "lock.fill" : "star.fill")
                        .font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                }
                chip(color: ArenaPalette.hyper, locked: !loadout.hypercharge) {
                    Image(systemName: loadout.hypercharge ? "bolt.fill" : "lock.fill")
                        .font(.system(size: 15, weight: .black)).foregroundStyle(.white)
                }
                Text("本事")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaInk()
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(.black.opacity(0.28), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选带的小道具、星徽")
    }

    private func chip<Content: View>(color: UIColor, locked: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: 32, height: 32)
            .background(Circle().fill(locked ? Color.gray.opacity(0.6) : Color(uiColor: color)))
            .overlay(Circle().strokeBorder(.black.opacity(0.6), lineWidth: 2))
    }

    /// 普通 / 排位
    private var rankedSwitch: some View {
        HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { item in
                Button {
                    ranked = item
                } label: {
                    Text(item ? "排位" : "普通")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .arenaInk()
                        .frame(width: 46, height: 44)
                        .background(Capsule().fill(ranked == item ? (item ? Color(red: 0.86, green: 0.3, blue: 0.3) : Color(red: 0.25, green: 0.55, blue: 1)) : .clear))
                }
                .buttonStyle(.plain)
                .disabled(item && sourceHero != nil)
            }
        }
        .padding(4)
        .background(.black.opacity(0.28), in: Capsule())
        .accessibilityLabel(ranked ? "排位赛" : "普通赛")
    }

    /// 排位赛打哪个玩法：选的是 3v3 的就打它，不然打 3v3 团战
    private var sourceHero: ArenaSourceHero? {
        guard resourcePack.enabled, let id = resourcePack.combatHeroID else { return nil }
        return ArenaImportedCombatAssets.shared.hero(id: id)
    }
    private func reconcileMapSelection() {
        let importedHero = sourceHero != nil
        if importedHero { ranked = false }
        let maps = Dictionary(uniqueKeysWithValues: ArenaGame.Mode.allCases.map {
            ($0, ArenaImportedMapAssets.shared.maps(for: $0).map(\.id))
        })
        let selection = ArenaMapSelection.resolve(mode: mode, mapID: selectedMapID,
                                                  importedHero: importedHero, importedMaps: maps)
        mode = selection.mode
        selectedMapID = selection.mapID
        UserDefaults.standard.set(mode.rawValue, forKey: "arena.mode")
        UserDefaults.standard.set(selectedMapID, forKey: "arena.map")
    }
    private func withPlayableHero(_ action: () -> Void) {
        guard sourceHero?.canPlay != false else {
            mapSelectionError = "此英雄的技能资源尚未完整适配，请选择已可上场的英雄。"
            return
        }
        action()
    }
    private var playMode: ArenaGame.Mode { threeHeroSample && sourceHero == nil ? .zone : (ranked && !ArenaRank.allows(mode) ? .teamFight : mode) }

    private var selectedMap: ArenaMap? {
        ArenaMap.selectionPool(for: playMode).first { $0.id == selectedMapID }
    }
    private var selectedMapTitle: String {
        let maps = ArenaImportedMapAssets.shared.maps(for: playMode)
        if sourceHero != nil {
            return selectedMap?.title ?? maps.first(where: { $0.id == selectedMapID })?.title
                ?? maps.first?.title ?? "请选择地图"
        }
        return selectedMap?.title ?? maps.first(where: { $0.id == selectedMapID })?.title ?? "地图随机轮换"
    }

    /// 现在的玩法：颜色、图标、名字、赢了几局（排位赛是段位和分数）；点一下换
    private var modeCard: some View {
        Button {
            sheet = .modes
        } label: {
            HStack(spacing: 10) {
                if let id = selectedMapID, id.hasPrefix("imported:") {
                    ArenaImportedMapThumb(id: id)
                        .frame(width: 46, height: 46)
                        .accessibilityLabel("原资源地图 \(selectedMapTitle)")
                } else if let map = selectedMap ?? ArenaMap.pool(for: playMode).first {
                    ArenaMapThumb(map: map)
                        .frame(width: 46, height: 46)
                        .accessibilityLabel("地图 \(map.title)")
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(ranked ? "排位 · \(playMode.title)" : playMode.title)
                        .font(.system(size: 17, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .arenaOutline(1.2)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9))
                    Text(dayLeft)
                        .font(.system(size: 10, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: "map.fill").font(.system(size: 13, weight: .black)).foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 10)
            .frame(width: 268, height: 82)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(playMode.tint))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.black, lineWidth: 4))
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.black.opacity(0.55))
                    .offset(y: 6)
            )
            .padding(.bottom, 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("玩法：\(playMode.title)，点一下换")
    }

    private var subtitle: String {
        if ranked {
            let points = progress.season.rankPoints
            let tier = ArenaRank.tiers[ArenaRank.tier(points)]
            return ArenaRank.allows(mode) ? "\(tier.name) \(points) 分 · 电脑 \(tier.botLevel) 级" : "排位只打 3v3 · \(tier.name) \(points) 分"
        }
        return records.tally.played[mode.rawValue].map { "赢了 \(records.tally.won[mode.rawValue] ?? 0)/\($0) 局" } ?? "点一下看地图"
    }

    /// 玩法卡上的倒计时：到今晚零点还剩多久（不是新玩法）
    private var dayLeft: String {
        let now = Date()
        let end = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? now
        let left = max(0, Int(end.timeIntervalSince(now)))
        return String(format: "今日还剩 %d:%02d", left / 3600, (left / 60) % 60)
    }

    private func start() {
        if threeHeroSample && sourceHero == nil {
            playing = ArenaEntry(setup: ArenaController.Setup(mode: .zone, brawler: chosen, name: name,
                level: progress.level(chosen), loadout: progress.loadout(for: chosen),
                mapID: ArenaMap.twinGates.id,
                qualitySample: true, threeHeroSample: true))
            return
        }
        var imported: ArenaImportedMapChoice?
        if let id = selectedMapID, id.hasPrefix("imported:") {
            do { imported = try ArenaImportedMapAssets.shared.choice(id: id) }
            catch { mapSelectionError = error.localizedDescription; return }
            guard imported?.plan.mode == playMode, !ranked else {
                mapSelectionError = "这张地图暂时只能在对应的普通对战中使用。"; return
            }
        }
        if let sourceHero {
            guard sourceHero.canPlay, !ranked, ArenaMapSelection.supportsImportedHero(playMode) else {
                mapSelectionError = "请选择原版英雄支持的普通对战玩法。"; return
            }
            if imported == nil && selectedMap == nil {
                guard let entry = ArenaImportedMapAssets.shared.maps(for: playMode).first else {
                    mapSelectionError = "此玩法暂没有可用的原资源地图，请选择项目地图或其他玩法。"; return
                }
                do { imported = try ArenaImportedMapAssets.shared.choice(id: entry.id) }
                catch { mapSelectionError = error.localizedDescription; return }
            }
        }
        let level = progress.level(chosen)
        let botLevel = ranked ? max(ArenaRank.tiers[progress.rankTier].botLevel, level) : nil
        playing = ArenaEntry(setup: ArenaController.Setup(mode: playMode, brawler: chosen, name: name, level: level,
                                                          lineup: duelPartners, loadout: progress.loadout(for: chosen),
                                                          ranked: ranked, botLevel: botLevel, mapID: selectedMap?.id, importedMap: imported,
                                                          sourceHero: sourceHero,
                                                          mixProjectHeroes: UserDefaults.standard.object(forKey: "arena.mixProjectHeroes") as? Bool ?? true))
    }

    // MARK: 面板

    @ViewBuilder private func sheetContent(_ item: Sheet) -> some View {
        if threeHeroSample && item == .brawlers {
            ArenaHeroSelection(selected: chosen, onClose: { sheet = nil }, onSelect: { hero in
                resourcePack.selectCombatHero(id: nil)
                sampleHero = hero
                UserDefaults.standard.set(hero.rawValue, forKey: "arena.sample.brawler")
                sheet = nil
            }, onSourceHeroes: { sheet = .resources })
        } else if threeHeroSample && sourceHero == nil && item == .modes {
            ArenaSampleReview(onClose: { sheet = nil }, onPlay: {
                pendingBenchmark = ArenaEntry(setup: ArenaController.Setup(mode: .zone, brawler: chosen,
                    name: name, level: progress.level(chosen), loadout: progress.loadout(for: chosen),
                    mapID: ArenaMap.twinGates.id,
                    qualitySample: true, threeHeroSample: true))
                sheet = nil
            }, initialPage: 1, playHero: chosen)
        } else if item == .threeHeroes {
            ArenaHeroSelection(selected: sampleHero, startsMatch: true, onClose: { sheet = nil }, onSelect: { hero in
                resourcePack.selectCombatHero(id: nil)
                sampleHero = hero
                brawler = hero
                UserDefaults.standard.set(hero.rawValue, forKey: "arena.sample.brawler")
                UserDefaults.standard.set(hero.rawValue, forKey: "arena.brawler")
                pendingBenchmark = ArenaEntry(setup: ArenaController.Setup(mode: .zone, brawler: hero,
                    name: name, level: progress.level(hero), loadout: progress.loadout(for: hero),
                    mapID: ArenaMap.twinGates.id,
                    qualitySample: true, threeHeroSample: true))
                sheet = nil
            })
        } else if item == .sample {
            ArenaSampleReview(onClose: { sheet = nil }, onPlay: {
                pendingBenchmark = ArenaEntry(setup: ArenaController.Setup(
                    mode: .zone, brawler: chosen, name: name, level: progress.level(chosen),
                    loadout: sourceHero == nil ? progress.loadout(for: chosen) : ArenaLoadout(),
                        mapID: ArenaMap.twinGates.id, sourceHero: sourceHero))
                sheet = nil
            }, playHero: chosen)
        } else if item == .diagnostics {
            ArenaDiagnosticSuiteView()
        } else if item == .resources {
            ArenaResourcePackView(onClose: { sheet = nil }, onSelectHero: { _ in
                // Keep the selected mode and its map when either map family
                // can host this imported hero. The combat-hero change observer
                // validates the selection and supplies a fallback if required.
                ranked = false
                sheet = nil
            }, onProjectHeroes: { sheet = .brawlers })
        } else if item == .settings {
            ArenaMenuScreen(title: "设置", onClose: { sheet = nil }) { settingsPanel }
        } else {
        ArenaGamePanel(title: panelTitle(item), tint: panelTint(item), onClose: {
            inspected = nil
            sheet = nil
        }) {
            switch item {
            case .brawlers: brawlerGrid
            case .modes: modeList
            case .loadout: skillBoard
            case .road: ArenaTrophyRoad()
            case .together: socialPage { togetherList }
            case .friends: socialPage { friendsBoard }
            case .party: socialPage { partyBoard }
            case .shop: shopBoard
            case .season: ArenaSeasonSheet()
            case .settings: settingsPanel
            case .diagnostics, .sample, .threeHeroes, .resources: EmptyView()
            }
        }
        }
    }

    private func panelTitle(_ item: Sheet) -> String {
        switch item {
        case .brawlers: return "角色"
        case .modes: return "玩法"
        case .loadout: return "\(chosen.name) · 升级与技能"
        case .road: return "奖杯之路"
        case .together: return "和同事打"
        case .friends: return "好友"
        case .party: return "组队"
        case .shop: return "商店"
        case .season: return "赛季"
        case .settings: return "设置"
        case .diagnostics: return "持续性能诊断"
        case .sample: return "双闸交汇 · 作战指南"
        case .threeHeroes: return "三英雄对战"
        case .resources: return "原版资源"
        }
    }

    private func panelTint(_ item: Sheet) -> Color {
        switch item {
        case .brawlers: return Color(red: 0.25, green: 0.55, blue: 1)
        case .modes: return Color(red: 1, green: 0.76, blue: 0.12)
        case .loadout: return Color(red: 0.36, green: 0.82, blue: 0.24)
        case .road: return .orange
        case .together: return Color(red: 0.3, green: 0.78, blue: 0.4)
        case .friends: return Color(red: 0.25, green: 0.55, blue: 0.95)
        case .party: return Color(red: 0.2, green: 0.72, blue: 0.45)
        case .shop: return Color(red: 0.95, green: 0.62, blue: 0.15)
        case .season: return Color(red: 0.6, green: 0.4, blue: 0.95)
        case .settings: return Color(red: 0.45, green: 0.5, blue: 0.58)
        case .diagnostics: return .purple
        case .sample: return .cyan
        case .threeHeroes: return .cyan
        case .resources: return .cyan
        }
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArenaMenuCard {
                Label("本机存档", systemImage: "externaldrive").font(.headline)
                Text("奖杯 \(progress.totalTrophies)　·　对战 \(records.tally.played.values.reduce(0, +)) 局")
                    .font(.body.monospacedDigit())
                if let message = growth.saveNotice ?? records.saveNotice {
                    Text(message).foregroundStyle(.yellow)
                } else {
                    Text(AppStore.isDemo ? "演示进度不会覆盖你的战绩。" : "更换资源包不会重置战绩和成长进度。")
                        .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                }
            }
            ArenaMenuCard {
                Text(ArenaPerfRecorder.identity).font(.caption.monospaced()).textSelection(.enabled)
                Button("一键连续性能诊断 / 导出") { sheet = .diagnostics }
                    .padding(12).buttonStyle(ArenaMenuButtonStyle())
            }
            ArenaAudioSettingsView()
            settingsCard {
                Button("原版资源：英雄、地图、大厅和音乐") { sheet = .resources }
                    .padding(12).buttonStyle(ArenaMenuButtonStyle())
                Text("导入后可应用大厅背景和音乐，查看原始角色模型与地图布局。")
                    .font(.caption).foregroundStyle(.white.opacity(0.8))
            }
            settingsCard {
                ArenaMenuToggle(title: "显示对局性能", isOn: $performanceOverlay)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .tint(.green)
                    .foregroundStyle(.white)
                Text("单项性能对照").font(.headline)
                ForEach(ArenaDiagnostics.Variant.allCases, id: \.rawValue) { variant in
                    Button { diagnosticVariant = variant.rawValue } label: {
                        HStack {
                            Text(variant.title)
                            Spacer()
                            Image(systemName: diagnosticVariant == variant.rawValue ? "checkmark.circle.fill" : "circle")
                        }.padding(10).frame(minHeight: 44)
                    }.buttonStyle(ArenaMenuButtonStyle())
                }
                ArenaMenuToggle(title: "峡谷紫色视觉样板", isOn: $purpleSample)
                Button("运行固定混战样板（6角色 / 峡谷 / 种子170017）") {
                    pendingBenchmark = ArenaEntry(setup: ArenaController.Setup(mode: .zone, brawler: .ranger, name: "压测", level: 3,
                                                                       loadout: ArenaLoadout.basic(.ranger, level: 3), benchmark: true))
                    sheet = nil
                }.buttonStyle(ArenaMenuButtonStyle())

                Text("对照项一次只改一项，重启 App 生效。样板只换峡谷视觉；玩法与碰撞不变。对局左上角可复制性能报告。")
                    .font(.caption).foregroundStyle(.white.opacity(0.85))
                Text("下一局显示刷新回调间隔（非渲染帧率）。开启后重启 App 可记录冷加载及分项 CPU 峰值；GPU 耗时需真机工具测量。")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            settingsCard {
                Text("美术署名").font(.headline)
                Text("大厅图标：Lorc、Delapouite · Game-icons.net（CC BY 3.0）。已去除底色、缩放并重新配色。")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Link("Game-icons.net", destination: URL(string: "https://game-icons.net")!)
                Link("CC BY 3.0 许可", destination: URL(string: "https://creativecommons.org/licenses/by/3.0/")!)
                Text("角色武器与场景：Kay Lousberg / KayKit。自然场景、界面、图标、粒子及声音：Kenney。11 个素材包采用 CC0 1.0，完整来源与许可随 App 保存。")
                    .font(.caption).foregroundStyle(.secondary)
                Link("Kenney", destination: URL(string: "https://kenney.nl")!)
                Link("KayKit", destination: URL(string: "https://kaylousberg.com")!)
            }
            settingsCard {
                Text("怎么打")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                Text("左下摇杆走路。右下摇杆瞄准，松手开火；点一下自动打最近的人。黄圈满了放大招，绿钮是小道具。草丛里别人看不见你，你开火或者靠太近就会露出来。")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var volumeBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("音量 \(Int(volume * 100))")
                .font(.system(size: 13, weight: .black, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.black.opacity(0.45))
                    Capsule().fill(Color(red: 1, green: 0.76, blue: 0.12)).frame(width: max(12, width * volume))
                }
                .overlay(Capsule().strokeBorder(.black.opacity(0.7), lineWidth: 2))
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    volume = min(max(value.location.x / width, 0.05), 1)
                    ArenaSound.shared.volumeChanged()
                })
            }
            .frame(height: 22)
            .opacity(muted ? 0.4 : 1)
            .allowsHitTesting(!muted)
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ArenaMenuCard { content() }
    }

    private var brawlerGrid: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                Button("查看已导入的原版英雄资源") { sheet = .resources }
                    .padding(.bottom, 8).buttonStyle(ArenaMenuButtonStyle())
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) {
                    ForEach(Brawler.allCases, id: \.self) { item in
                        Button {
                            inspected = item
                        } label: {
                            brawlerCard(item)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, inspected == nil ? 8 : 150)
            }
            .task { await ArenaPortraits.shared.prepare() }
            if let inspected {
                brawlerDetail(inspected)
            }
        }
    }

    /// 第三层：这个角色怎么打，确认了才上场
    private func brawlerDetail(_ item: Brawler) -> some View {
        let unlocked = progress.isUnlocked(item)
        return HStack(alignment: .center, spacing: 12) {
            BrawlerBadge(brawler: item, size: 64, selected: chosen == item)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1.2)
                Text("\(item.role) · 血 \(Int((Double(item.health(level: progress.level(item))) * ArenaGame.playerEdge).rounded()))")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                Text(item.attackNote)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(item.superNote)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 1, green: 0.85, blue: 0.4))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                Button {
                    self.inspected = nil
                } label: {
                    Text("返回").frame(width: 96)
                }
                .buttonStyle(ArenaGameButton(face: Color(red: 0.45, green: 0.5, blue: 0.58), edge: Color(red: 0.22, green: 0.25, blue: 0.3), height: 36))
                Button {
                    guard unlocked else { return }
                    ArenaSound.shared.menu(.uiSelect)
                    resourcePack.selectCombatHero(id: nil)
                    brawler = item
                    UserDefaults.standard.set(item.rawValue, forKey: "arena.brawler")
                    self.inspected = nil
                    sheet = nil
                } label: {
                    Text(unlocked ? "上场" : "未解锁").frame(width: 96)
                }
                .buttonStyle(ArenaGameButton(face: unlocked ? ArenaGameButton.green.face : Color.gray, edge: unlocked ? ArenaGameButton.green.edge : Color(white: 0.25), height: 36))
                .disabled(!unlocked)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(red: 0.1, green: 0.16, blue: 0.28).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.black, lineWidth: 3))
    }

    private func brawlerCard(_ item: Brawler) -> some View {
        let unlocked = progress.isUnlocked(item)
        let level = progress.level(item)
        return VStack(spacing: 4) {
            BrawlerBadge(brawler: item, size: 70, selected: chosen == item)
                .overlay(alignment: .bottomTrailing) {
                    if !unlocked {
                        ArenaInterfaceIcon(.locked).frame(width: 14, height: 14).foregroundStyle(.white)
                            .padding(5).background(Circle().fill(.black.opacity(0.6)))
                    }
                }
                .opacity(unlocked ? 1 : 0.5)
            Text(item.name).font(.system(size: 16, weight: .black, design: .rounded)).foregroundStyle(.white).arenaOutline(1)
            Text(item.role).font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.8))
            if unlocked {
                HStack(spacing: 8) {
                    Label("\(progress.trophies(item))", systemImage: "trophy.fill").foregroundStyle(.orange)
                    Text("\(level) 级").foregroundStyle(Color(red: 0.75, green: 0.85, blue: 1))
                }
                .font(.system(size: 12, weight: .black, design: .rounded).monospacedDigit())
            } else {
                Text("总奖杯到 \(item.unlockAt) 解锁").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(chosen == item ? Color(red: 0.16, green: 0.28, blue: 0.5) : Color(red: 0.08, green: 0.12, blue: 0.22)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(chosen == item ? Color(red: 1, green: 0.86, blue: 0.2) : roleEdge(item), lineWidth: 4))
    }

    /// 角色墙的色边：近战红、远程蓝、肉盾金、法术紫、治疗绿。不是稀有度，只是一眼能分开
    private func roleEdge(_ item: Brawler) -> Color {
        switch item {
        case .knight, .barbarian, .swordsman: return Color(red: 0.86, green: 0.28, blue: 0.22)
        case .ranger, .assassin, .shade, .darter: return Color(red: 0.28, green: 0.55, blue: 1)
        case .guardian, .brewer: return Color(red: 0.95, green: 0.64, blue: 0.16)
        case .mage, .necromancer, .summoner: return Color(red: 0.62, green: 0.38, blue: 0.95)
        case .scholar: return Color(red: 0.28, green: 0.78, blue: 0.42)
        }
    }

    private var modeList: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack {
                    Text("对战类型").font(.system(size: 16, weight: .black))
                    Spacer()
                    rankedSwitch
                }.padding(.bottom, 6)

                mapPicker

                Button { sheet = .threeHeroes } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("三英雄对战 · 双闸交汇", systemImage: "person.3.fill")
                            .font(.system(size: 18, weight: .black, design: .rounded))
                        Text("游侠、蛮王、法师 · 本地 3 对 3 · 正常获得奖杯、金币与赛季经验")
                            .font(.system(size: 12, weight: .bold))
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .buttonStyle(ArenaGameButton(face: ArenaGameButton.blue.face,
                                            edge: ArenaGameButton.blue.edge, height: 76))
                .accessibilityIdentifier("arena.sample.threeHeroes")

                Button { withPlayableHero {
                    pendingBenchmark = ArenaEntry(setup: ArenaController.Setup(
                        mode: .zone, brawler: chosen, name: name, level: progress.level(chosen),
                        loadout: sourceHero == nil ? progress.loadout(for: chosen) : ArenaLoadout(),
                        mapID: ArenaMap.twinGates.id, sourceHero: sourceHero))
                    sheet = nil
                } } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("双闸交汇 · 抢占据点", systemImage: "map.fill")
                            .font(.system(size: 18, weight: .black, design: .rounded))
                        Text(sourceHero == nil ? "使用当前英雄 · 本地普通对战 · 正常结算奖励" : "使用当前原版英雄 · 本地普通对战 · 记录独立战绩")
                            .font(.system(size: 13, weight: .bold))
                        Text("中路抢点，两侧包抄；也可在常规地图选择中选用。")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .buttonStyle(ArenaGameButton(face: ArenaGameButton.blue.face,
                                            edge: ArenaGameButton.blue.edge, height: 104))
                .accessibilityIdentifier("arena.sample.twinGates")

                Button { sheet = .sample } label: {
                    Label("英雄与双闸地图指南", systemImage: "map")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("arena.sample.review")

                ForEach(ArenaGame.Mode.allCases.filter { sourceHero == nil || ArenaMapSelection.supportsImportedHero($0) }, id: \.self) { item in
                    Button {
                        mode = item
                        reconcileMapSelection()
                        sheet = nil
                    } label: {
                        modeRow(item)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("arena.mode.\(item.rawValue)")
                }
                if sourceHero == nil { Text("一对一带：" + ([chosen] + duelPartners).map(\.name).joined(separator: "、"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    private var mapPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(playMode.title) · 选择地图")
                .font(.system(size: 16, weight: .black, design: .rounded))
            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(spacing: 10) {
                    if sourceHero == nil { mapChoice(nil) }
                    ForEach(ArenaMap.selectionPool(for: playMode), id: \.id) { map in
                        mapChoice(map)
                    }
                    if !ranked {
                        ForEach(ArenaImportedMapAssets.shared.maps(for: playMode)) { entry in
                            importedMapChoice(entry)
                        }
                    }
                }.padding(.vertical, 4)
            }
            Text("左右滑动选择项目地图和已适配原资源地图；两类英雄都可使用对应玩法的地图。")
                .font(.caption).foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white).padding(12)
        .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
    }

    private func importedMapChoice(_ entry: ArenaImportedMapAssets.Entry) -> some View {
        Button {
            do {
                _ = try ArenaImportedMapAssets.shared.choice(id: entry.id)
                selectedMapID = entry.id
                UserDefaults.standard.set(entry.id, forKey: "arena.map")
                ArenaSound.shared.menu(.uiSelect)
                sheet = nil
            } catch { mapSelectionError = error.localizedDescription }
        } label: {
            VStack(spacing: 5) {
                ArenaImportedMapThumb(id: entry.id).frame(width: 82, height: 54)
                Text(entry.title).font(.system(size: 12, weight: .bold)).lineLimit(2).frame(height: 32)
            }.frame(width: 112).padding(8)
                .background(selectedMapID == entry.id ? Color.blue.opacity(0.55) : Color.black.opacity(0.25),
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
            .accessibilityLabel("原资源地图 \(entry.title)")
            .accessibilityValue(selectedMapID == entry.id ? "已选择" : "未选择")
            .accessibilityIdentifier("arena.map.\(entry.id)")
    }

    private func mapChoice(_ map: ArenaMap?) -> some View {
        let selected = selectedMapID == map?.id
        return Button {
            ArenaSound.shared.menu(.uiSelect)
            selectedMapID = map?.id
            if let id = map?.id { UserDefaults.standard.set(id, forKey: "arena.map") }
            else { UserDefaults.standard.removeObject(forKey: "arena.map") }
            sheet = nil
        } label: {
            VStack(spacing: 5) {
                if let map {
                    ArenaMapThumb(map: map).frame(width: 82, height: 54)
                } else {
                    Image(systemName: "shuffle").font(.title2).frame(width: 82, height: 54)
                }
                Text(map?.title ?? "随机轮换")
                    .font(.system(size: 12, weight: .bold)).lineLimit(2)
                    .frame(height: 32)
            }
            .frame(width: 112).padding(8)
            .background(selected ? Color.blue.opacity(0.5) : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Color.yellow : Color.white.opacity(0.25), lineWidth: selected ? 3 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(map?.title ?? "地图随机轮换")
        .accessibilityValue(selected ? "已选择" : "未选择")
        .accessibilityIdentifier("arena.map.\(map?.id ?? "random")")
    }

    private func modeRow(_ item: ArenaGame.Mode) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: item.icon)
                .font(.system(size: 16, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(item.tint))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(item.title)
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .arenaOutline(1)
                    if mode == item {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(red: 1, green: 0.86, blue: 0.2))
                    }
                    Spacer()
                    if let map = ArenaMap.pool(for: item).first {
                        ArenaMapThumb(map: map).frame(width: 52, height: 36)
                    }
                    if let played = records.tally.played[item.rawValue] {
                        Text("赢了 \(records.tally.won[item.rawValue] ?? 0)/\(played)")
                            .font(.system(size: 12, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                Text(item.rules)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(item.tint.opacity(mode == item ? 1 : 0.88)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(mode == item ? Color(red: 1, green: 0.86, blue: 0.2) : .black, lineWidth: mode == item ? 4 : 3))
    }

    private var loadoutList: some View {
        List {
            upgradeSection
            ArenaLoadoutSection(brawler: chosen)
            ArenaSkinSection(brawler: chosen)
        }
        .scrollContentBackground(.hidden)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var upgradeSection: some View {
        let level = progress.level(chosen)
        Section {
            if let cost = progress.upgradeCost(chosen) {
                Button {
                    ArenaSound.shared.menu(growth.upgrade(chosen) ? .uiUpgrade : .uiError)
                } label: {
                    HStack {
                        Label("\(chosen.name)升到 \(level + 1) 级", systemImage: "arrow.up.circle.fill")
                        Spacer()
                        Label("\(cost)", systemImage: "dollarsign.circle.fill")
                            .foregroundStyle(progress.coins >= cost ? Color.yellow : Color.secondary)
                    }
                }
                .disabled(progress.coins < cost)
            } else {
                Label("\(chosen.name)已经满级了", systemImage: "checkmark.seal.fill").foregroundStyle(.secondary)
            }
        } footer: {
            Text("现在有 \(progress.coins) 金币。升级后血 \(Int((Double(chosen.health(level: level)) * ArenaGame.playerEdge).rounded())) → \(Int((Double(chosen.health(level: min(level + 1, ArenaProgress.maxLevel))) * ArenaGame.playerEdge).rounded()))，伤害同样多 6%。")
        }
    }

    private var togetherList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("与同事连接后一起对战。单人对战可在大厅选择英雄、玩法和地图；双闸交汇已加入常规地图轮换。")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            roomActions(players: 2)
        }
    }

    /// 普攻、大招、小道具、星徽。选了就带上，没解锁的锁着
    private var heroUpgradeCard: some View {
        let level = progress.level(chosen)
        let cost = progress.upgradeCost(chosen)
        let unlocked = progress.isUnlocked(chosen)
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(chosen.name) · 等级 \(level)")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
            Text("拥有金币：\(progress.coins)")
                .font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.yellow)
            if let cost {
                Button {
                    guard progress.isUnlocked(chosen) else { return }
                    ArenaSound.shared.menu(growth.upgrade(chosen) ? .uiUpgrade : .uiError)
                } label: {
                    Text("升到 \(level + 1) 级 · \(cost) 金币")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ArenaGameButton(face: ArenaGameButton.green.face, edge: ArenaGameButton.green.edge, height: 44))
                .disabled(!unlocked || progress.coins < cost)
                .accessibilityIdentifier("arena.hero.upgrade")
                Text(!unlocked ? "角色尚未解锁" : (progress.coins < cost ? "还差 \(cost - progress.coins) 金币" : "升级后生命与伤害提升，金币立即扣除。"))
                    .font(.system(size: 12, weight: .medium))
            } else {
                Text("已满级").font(.headline).foregroundStyle(.yellow)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.08, green: 0.18, blue: 0.28), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("arena.hero.upgradeCard")
    }

    private var skillBoard: some View {
        let level = progress.level(chosen)
        let loadout = progress.loadout(for: chosen)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                heroUpgradeCard
                skillCard(title: "普攻", note: chosen.attackNote, tint: Color(red: 0.9, green: 0.28, blue: 0.24), mark: "打", chosen: true, locked: nil) {}
                skillCard(title: "大招", note: chosen.superNote, tint: Color(uiColor: ArenaPalette.gold), mark: "大", chosen: true, locked: nil) {}
                Text("小道具（一局 \(ArenaGame.gadgetUses) 次）")
                    .font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                ForEach(chosen.gadgets.indices, id: \.self) { k in
                    let gadget = chosen.gadgets[k]
                    let needs = ArenaProgress.gadgetLevels[k]
                    skillCard(title: gadget.name, note: gadget.note, tint: Color(uiColor: ArenaPalette.gadget), mark: "具",
                              chosen: loadout.gadget == gadget, locked: level < needs ? needs : nil) {
                        growth.choose(gadget, for: chosen)
                    }
                }
                Text("星徽（一直有效）")
                    .font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                ForEach(chosen.starPowers.indices, id: \.self) { k in
                    let star = chosen.starPowers[k]
                    let needs = ArenaProgress.starLevels[k]
                    skillCard(title: star.name, note: star.note, tint: Color(uiColor: ArenaPalette.gold), mark: "星",
                              chosen: loadout.starPower == star, locked: level < needs ? needs : nil) {
                        growth.choose(star, for: chosen)
                    }
                }
                skillCard(title: "超级充能", note: "攒满再放大招：" + chosen.hyperNote, tint: Color(uiColor: ArenaPalette.hyper), mark: "超",
                          chosen: loadout.hypercharge, locked: level < ArenaProgress.hyperLevel ? ArenaProgress.hyperLevel : nil) {}
            }
            .padding(.bottom, 12)
        }
    }

    private func skillCard(title: String, note: String, tint: Color, mark: String, chosen: Bool, locked: Int?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(mark)
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(locked == nil ? tint : Color.gray))
                    .overlay(Circle().strokeBorder(.black, lineWidth: 2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 18, weight: .black, design: .rounded)).foregroundStyle(.white).arenaOutline(1)
                    Text(note).font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if let locked {
                    Text("\(locked) 级").font(.system(size: 12, weight: .black, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                } else if chosen {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(red: 1, green: 0.86, blue: 0.2))
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(locked == nil ? 0.9 : 0.35)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.black, lineWidth: chosen && locked == nil ? 3 : 2))
        }
        .buttonStyle(.plain)
        .disabled(locked != nil)
    }

    private var socialLayout: AnyLayout {
        textSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                              : AnyLayout(HStackLayout(spacing: 10))
    }

    private func socialPage<Body: View>(@ViewBuilder content: () -> Body) -> some View {
        ScrollView {
            content().frame(maxWidth: 630, alignment: .leading)
                .frame(maxWidth: .infinity).padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") { socialInput = nil }
            }
        }
    }

    private func addFriend() {
        let trimmed = friendName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let next = friends + [ArenaFriend(id: UUID(), name: trimmed)]
        guard ArenaFriends.save(next) else { return }
        friends = next
        friendName = ""
        socialInput = nil
    }

    private var friendsBoard: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            Text("仅保存在本机，不会发送好友请求。")
                .font(.subheadline).foregroundStyle(.white.opacity(0.8))
            socialLayout {
                TextField("好友的名字", text: $friendName)
                    .font(.body).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: 46)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                    .focused($socialInput, equals: .friend)
                    .submitLabel(.done).onSubmit(addFriend)
                    .accessibilityIdentifier("arena.friend.name")
                Button("添加", action: addFriend)
                    .buttonStyle(ArenaMenuButtonStyle())
                    .disabled(friendName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if friends.isEmpty {
                Label("添加好友后，可以开双人房间分享房间号。", systemImage: "person.2")
                    .font(.body).foregroundStyle(.white.opacity(0.8)).padding(.vertical)
            }
            ForEach(friends) { friend in
                socialLayout {
                    Text(friend.name).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 12) {
                        Button("双人") { openRoom(players: 2) }.buttonStyle(ArenaMenuButtonStyle())
                        Button { removingFriend = friend } label: {
                            Image(systemName: "trash").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("移除" + friend.name)
                    }
                }
                .padding(12)
                .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .alert(item: $removingFriend) { friend in
            Alert(title: Text("从本机移除\(friend.name)？"),
                  primaryButton: .destructive(Text("移除")) {
                      let next = friends.filter { $0.id != friend.id }
                      if ArenaFriends.save(next) { friends = next }
                  }, secondaryButton: .cancel(Text("取消")))
        }
    }

    private var partyBoard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                partySizeButton("双人对战", size: 2)
                partySizeButton("多人对战", size: max(partySize, 3) == partySize && partySize > 2 ? partySize : 3)
            }
            if partySize > 2 {
                HStack(spacing: 8) {
                    Button {
                        partySize = max(3, partySize - 1)
                    } label: {
                        Text("−").frame(width: 52)
                    }
                    .buttonStyle(ArenaGameButton(face: ArenaGameButton.blue.face, edge: ArenaGameButton.blue.edge, height: 44))
                    Text("\(partySize) 个人")
                        .font(.system(size: 18, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .arenaOutline(1.2)
                        .frame(maxWidth: .infinity)
                    Button {
                        partySize = min(6, partySize + 1)
                    } label: {
                        Text("+").frame(width: 52)
                    }
                    .buttonStyle(ArenaGameButton(face: ArenaGameButton.green.face, edge: ArenaGameButton.green.edge, height: 44))
                }
            }
            roomActions(players: partySize)
        }
    }

    private func partySizeButton(_ title: String, size: Int) -> some View {
        let on = (size == 2 && partySize == 2) || (size > 2 && partySize > 2)
        return Button {
            partySize = size
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(ArenaGameButton(face: on ? ArenaGameButton.yellow.face : ArenaGameButton.blue.face,
                                     edge: on ? ArenaGameButton.yellow.edge : ArenaGameButton.blue.edge, height: 44))
    }

    private func openRoom(players: Int) {
        let nick = GameProfile.nickname.isEmpty ? name : GameProfile.nickname
        let code = RoomCode.make(players: players)
        pendingRoom = GameRoom(kind: .arena, mode: .remote(code: code), name: nick, capacity: players)
        sheet = nil
    }

    /// 组队、和同事打：厚色块，不用系统列表
    private func roomActions(players: Int) -> some View {
        let nick = GameProfile.nickname.isEmpty ? name : GameProfile.nickname
        return VStack(spacing: 12) {
            Button {
                pendingRoom = GameRoom(kind: .arena, mode: .nearbyHost, name: nick, capacity: players)
                sheet = nil
            } label: {
                Text("开房间").frame(maxWidth: .infinity)
            }
            .buttonStyle(ArenaGameButton(face: ArenaGameButton.green.face, edge: ArenaGameButton.green.edge, height: 48))
            Button {
                pendingRoom = GameRoom(kind: .arena, mode: .nearbyGuest, name: nick, capacity: players)
                sheet = nil
            } label: {
                Text("加入身边的人").frame(maxWidth: .infinity)
            }
            .buttonStyle(ArenaGameButton(face: ArenaGameButton.blue.face, edge: ArenaGameButton.blue.edge, height: 48))
            socialLayout {
                TextField("4 位房间号", text: $roomCode)
                    .keyboardType(.numberPad)
                    .focused($socialInput, equals: .room)
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(Color.black).tint(.blue).padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: roomCode) { _ in roomIssue = nil }
                    .onSubmit { joinRoom(nickname: nick) }
                    .accessibilityIdentifier("arena.room.code")
                Button("进房间") { joinRoom(nickname: nick) }
                    .buttonStyle(ArenaMenuButtonStyle())
            }
            if let roomIssue {
                Label(roomIssue, systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.yellow)
            }
        }
    }

    private func joinRoom(nickname: String) {
        guard let room = RoomCode.parse(roomCode.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            roomIssue = "请输入房主分享的 4 位房间号"
            socialInput = .room
            return
        }
        socialInput = nil
        pendingRoom = GameRoom(kind: .arena, mode: .remote(code: room), name: nickname, capacity: RoomCode.players(of: room))
        sheet = nil
    }

    /// 商店：金币、每天三件特惠、全部皮肤和表情。特惠到午夜换一批
    private var shopBoard: some View {
        let deals = ArenaShop.deals()
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("\(progress.coins)", systemImage: "dollarsign.circle.fill")
                        .font(.system(size: 22, weight: .black, design: .rounded).monospacedDigit())
                        .foregroundStyle(.yellow)
                        .arenaOutline(1)
                    Spacer()
                    Text("还有 \(ArenaShop.hoursLeft()) 小时换特惠")
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                }
                Text("今日特惠")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                ForEach(deals) { skin in
                    shopSkin(skin, price: ArenaShop.dealPrice(skin), was: skin.price)
                }
                Text("皮肤")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                ForEach(ArenaSkin.all) { skin in
                    shopSkin(skin, price: skin.price, was: nil)
                }
                Text("表情")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .arenaOutline(1)
                ForEach(ArenaEmote.all.filter { !$0.free }) { emote in
                    shopEmote(emote)
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func shopSkin(_ skin: ArenaSkin, price: Int, was: Int?) -> some View {
        let owned = progress.owns(skin: skin)
        let wearing = progress.skin(skin.brawler) == skin.index
        return HStack(spacing: 10) {
            BrawlerBadge(brawler: skin.brawler, size: 42)
                .overlay(Circle().strokeBorder(skin.color, lineWidth: 3))
            VStack(alignment: .leading, spacing: 2) {
                Text(skin.name).font(.system(size: 16, weight: .black, design: .rounded)).foregroundStyle(.white).arenaOutline(1)
                Text(skin.brawler.name).font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                if let was, was > price, !owned {
                    Text("\(was)").font(.system(size: 11, weight: .bold, design: .rounded)).strikethrough().foregroundStyle(.white.opacity(0.55))
                }
            }
            Spacer(minLength: 0)
            if wearing {
                Text("穿着").font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.white)
            } else if owned {
                Button("穿上") {
                    growth.wear(skin.index, for: skin.brawler)
                    brawler = skin.brawler
                }
                    .buttonStyle(ArenaGameButton(face: ArenaGameButton.blue.face, edge: ArenaGameButton.blue.edge, height: 36))
            } else {
                Button {
                    ArenaSound.shared.menu(growth.buy(skin, price: price) ? .uiReward : .uiError)
                } label: {
                    Label("\(price)", systemImage: "dollarsign.circle.fill")
                }
                .buttonStyle(ArenaGameButton(face: ArenaGameButton.yellow.face, edge: ArenaGameButton.yellow.edge, height: 36))
                .disabled(progress.coins < price)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(skin.color.opacity(owned ? 0.55 : 0.92)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.black, lineWidth: wearing ? 4 : 3))
    }

    private func shopEmote(_ emote: ArenaEmote) -> some View {
        let owned = progress.owns(emote: emote)
        return HStack(spacing: 10) {
            Text(emote.symbol).font(.system(size: 28)).frame(width: 42)
            Text(emote.name).font(.system(size: 16, weight: .black, design: .rounded)).foregroundStyle(.white).arenaOutline(1)
            Spacer()
            if owned {
                Text("有了").font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.white.opacity(0.8))
            } else if let price = emote.price {
                Button {
                    ArenaSound.shared.menu(growth.buy(emote) ? .uiReward : .uiError)
                } label: {
                    Label("\(price)", systemImage: "dollarsign.circle.fill")
                }
                .buttonStyle(ArenaGameButton(face: ArenaGameButton.yellow.face, edge: ArenaGameButton.yellow.edge, height: 36))
                .disabled(progress.coins < price)
            } else {
                Text("赛季奖励").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.28)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.black, lineWidth: 2))
    }
}

/// 二级菜单的框：横屏、游戏背景、大标题、叉，不用系统导航栏
struct ArenaGamePanel<Content: View>: View {
    let title: String
    let tint: Color
    var onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            ArenaLobbyBackground()
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Text(title)
                        .font(DS.Font.title)
                        .foregroundStyle(.white)
                        .padding(.horizontal, DS.Space.xs)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: DS.Radius.s))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .black))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(.black.opacity(0.65)))
                            .overlay(Circle().strokeBorder(tint.opacity(0.7)))
                    }
                    .accessibilityLabel("关上")
                }
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .modifier(ArenaLandscape())
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}

/// 左边方块按钮的样子：亮色的面，底下一道深色的边，按下去往下沉
struct ArenaTileButton: ButtonStyle {
    let face: Color
    let edge: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(face)
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.white.opacity(0.22))
                            .frame(height: 18).padding(.horizontal, 5).padding(.top, 4)
                    }
            )
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.black.opacity(0.85), lineWidth: 3))
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(edge)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.black.opacity(0.85), lineWidth: 3))
                    .offset(y: configuration.isPressed ? 1 : 5)
            )
            .offset(y: configuration.isPressed ? 4 : 0)
            .padding(.bottom, 5)
    }
}

extension ArenaGame.Mode {
    /// 大厅玩法卡片的图标
    var icon: String {
        switch self {
        case .teamFight: return "person.3.fill"
        case .stars: return "star.fill"
        case .ball: return "soccerball"
        case .heist: return "shippingbox.fill"
        case .bounty: return "scope"
        case .zone: return "target"
        case .knockout: return "3.circle.fill"
        case .showdown: return "flame.fill"
        case .duo: return "person.2.fill"
        case .duel: return "figure.fencing"
        case .boss: return "crown.fill"
        }
    }

    /// 大厅玩法卡片的颜色
    var tint: Color {
        switch self {
        case .teamFight: return Color(red: 0.86, green: 0.3, blue: 0.3)
        case .stars: return Color(red: 0.62, green: 0.32, blue: 0.95)
        case .ball: return Color(red: 0.36, green: 0.62, blue: 0.22)
        case .heist: return Color(red: 0.86, green: 0.36, blue: 0.58)
        case .bounty: return Color(red: 0.2, green: 0.62, blue: 0.86)
        case .zone: return Color(red: 0.95, green: 0.55, blue: 0.1)
        case .knockout: return Color(red: 0.95, green: 0.42, blue: 0.2)
        case .showdown: return Color(red: 0.36, green: 0.7, blue: 0.3)
        case .duo: return Color(red: 0.25, green: 0.6, blue: 0.5)
        case .duel: return Color(red: 0.5, green: 0.4, blue: 0.85)
        case .boss: return Color(red: 0.55, green: 0.2, blue: 0.25)
        }
    }
}

// MARK: - 背景

/// 大厅的底：蓝到紫的渐变，后面一圈光芒慢慢转，中间亮一点
private struct ArenaLobbyBackground: View {
    var live = true
    var body: some View {
        ZStack {
            ArenaLobbyBackdrop()
            ArenaImportedLobbyBackground(live: live)
        }.ignoresSafeArea()
    }
}

/// 从中间往外的一圈光芒（16 道）
private struct Rays: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = max(rect.width, rect.height)
        for k in 0..<16 {
            let a = CGFloat(k) / 16 * 2 * .pi
            let b = a + .pi / 16
            path.move(to: center)
            path.addLine(to: CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius))
            path.addLine(to: CGPoint(x: center.x + cos(b) * radius, y: center.y + sin(b) * radius))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - 中间的 3D 角色

/// 大厅中间的 3D 角色：站在台子上轻轻左右转，手指拖着能转，点一下出手（换了角色先欢呼一下）
struct ArenaShowcase: UIViewRepresentable {
    let brawler: Brawler
    /// 穿第几套皮肤
    var skin = 0
    /// 大厅被盖住（进对局、开房间、冒险、二级菜单）时停掉，避免两套 SceneKit 一起画
    var live = true
    var qualitySample = false

    func makeUIView(context: Context) -> ArenaShowcaseView {
        ArenaShowcaseView(brawler: brawler, skin: skin, qualitySample: qualitySample)
    }

    func updateUIView(_ view: ArenaShowcaseView, context: Context) {
        view.show(brawler, skin: skin, qualitySample: qualitySample)
        if live { view.start() } else { view.stop() }
    }

    static func dismantleUIView(_ view: ArenaShowcaseView, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class ArenaShowcaseView: SCNView {
    private(set) static var activeDisplayLinks = 0
    private let world = SCNScene()
    /// 角色站的地方（台子顶上）
    private let stage = SCNNode()
    private var avatar: ArenaAvatar?
    /// 给角色摆动作用的一个人（不在场上，只用来转身、放站着的动作）
    private var fighter: Fighter
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    private var clock = 0.0
    /// 手指拖着转的角度（松手后慢慢转回来）
    private var spin: Float = 0
    private var dragging = false
    private var cheerUntil = 0.0
    /// 站着的时候隔几秒挥一下，不靠点屏幕
    private var nextSwing = 4.0
    private var taps = 0
    /// 现在穿的第几套皮肤
    private var wearing = 0
    private(set) var qualitySample = false
    private var showcaseMaterials: [SCNMaterial] = []
    private var captureReadyWritten = false
    private var captureLayoutSize = CGSize.zero

    init(brawler: Brawler, skin: Int = 0, qualitySample: Bool = false) {
        fighter = Fighter(id: 0, name: "", team: 0, brawler: brawler, isBot: false, level: 1, pos: .zero, facing: V2(0, 1), health: 1)
        super.init(frame: .zero, options: nil)
        backgroundColor = .clear
        antialiasingMode = .multisampling2X
        preferredFramesPerSecond = 30
        rendersContinuously = false
        isPlaying = false
        world.background.contents = UIColor.clear
        scene = world
        build()
        show(brawler, skin: skin, qualitySample: qualitySample)
        addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityLabel = "选的角色，左右拖着转"
        NotificationCenter.default.addObserver(self, selector: #selector(suspendRendering), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resumeRendering), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("不从文件里读") }

    private func build() {
        let camera = SCNCamera()
        camera.fieldOfView = 32
        camera.projectionDirection = .vertical
        camera.zNear = 0.08
        camera.zFar = 40
        let eye = SCNNode()
        eye.camera = camera
        // 人站近一点，头和武器都在画面里，不要缩成台子上的一个小点
        eye.simdPosition = SIMD3(0.42, 1.62, 4.15)
        eye.simdEulerAngles = SIMD3(-0.2, 0.1, 0)
        world.rootNode.addChildNode(eye)
        pointOfView = eye

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 220
        ambient.light?.color = UIColor(red: 0.85, green: 0.88, blue: 1, alpha: 1)
        world.rootNode.addChildNode(ambient)
        // 主光：暖的，从左前上方打，脸上有明暗
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 980
        key.light?.color = UIColor(red: 1, green: 0.94, blue: 0.82, alpha: 1)
        key.simdOrientation = simd_quatf(from: SIMD3(0, 0, -1), to: simd_normalize(SIMD3(-0.55, -0.85, -1)))
        world.rootNode.addChildNode(key)
        // 补光：冷一点，从右前把阴影托起来，别发灰
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .omni
        fill.light?.intensity = 380
        fill.light?.color = UIColor(red: 0.7, green: 0.82, blue: 1, alpha: 1)
        fill.simdPosition = SIMD3(1.6, 1.5, 2.4)
        world.rootNode.addChildNode(fill)
        // 轮廓光：从背后勾边
        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 640
        rim.light?.color = UIColor(red: 0.55, green: 0.72, blue: 1, alpha: 1)
        rim.simdOrientation = simd_quatf(from: SIMD3(0, 0, -1), to: simd_normalize(SIMD3(0.25, -0.35, 1)))
        world.rootNode.addChildNode(rim)

        // The rooftop is in the environment artwork. Keep a single contact
        // surface instead of stacking a second pedestal under the hero.
        stage.simdPosition = .zero
        world.rootNode.addChildNode(stage)
        let shadow = SCNNode(geometry: SCNPlane(width: 1.3, height: 0.65))
        shadow.name = "lobby-contact-shadow"
        let shadowMaterial = SCNMaterial()
        shadowMaterial.lightingModel = .constant
        shadowMaterial.diffuse.contents = Self.contactShadow
        shadowMaterial.writesToDepthBuffer = false
        shadow.geometry?.firstMaterial = shadowMaterial
        shadow.eulerAngles.x = -Float.pi / 2
        shadow.position = SCNVector3(0, 0.008, 0)
        shadow.castsShadow = false
        stage.addChildNode(shadow)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if captureLayoutSize != bounds.size {
            captureLayoutSize = bounds.size
            captureReadyWritten = false
        }
        fitShowcaseCamera()
    }

    /// Fit a conservative model envelope; layout controls keep their own size.
    private func fitShowcaseCamera() {
        guard bounds.width > 0, bounds.height > 0, let eye = pointOfView, let camera = eye.camera else { return }
        // Aggregate only visible geometry. Node.boundingBox includes hidden shields,
        // weapons and malformed accessories, which shrank the hero in Build 389.
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        func include(_ node: SCNNode) {
            guard !node.isHidden, node.name != "lobby-contact-shadow" else { return }
            if let geometry = node.geometry {
                let (a, b) = geometry.boundingBox
                for x in [a.x, b.x] { for y in [a.y, b.y] { for z in [a.z, b.z] {
                    let p = node.simdConvertPosition(SIMD3(x, y, z), to: stage)
                    low = simd_min(low, p)
                    high = simd_max(high, p)
                } } }
            }
            node.childNodes.forEach(include)
        }
        include(stage)
        guard low.x.isFinite, high.x.isFinite, low.y < high.y else { return }
        let height: Float = max(high.y - min(low.y, 0), 1.2)
        let halfWidth: Float = max(abs(low.x), abs(high.x), 0.55) * 1.15
        let halfHeight = height * 0.57
        let aspect = Float(bounds.width / bounds.height)
        let tangent = tan(Float(camera.fieldOfView) * .pi / 360)
        let depth: Float = max(abs(low.z), abs(high.z), 0.2)
        let distance = max(halfHeight / tangent, halfWidth / (tangent * aspect)) + depth
        let target = stage.convertPosition(SCNVector3(0, height * 0.5, 0), to: nil)
        eye.position = SCNVector3(0.15, target.y + distance * 0.10, distance)
        eye.look(at: target)
        setNeedsDisplay()
        writeCaptureReadiness()
    }

    /// Only the demo capture process writes this marker. A fixed launch sleep can
    /// expire while iOS still shows the launch screen (observed in Build 398).
    private func writeCaptureReadiness() {
        guard !captureReadyWritten, let window,
              bounds.width > 0, bounds.height > 0,
              window.bounds.width > window.bounds.height,
              ProcessInfo.processInfo.arguments.contains("-demo"),
              UserDefaults.standard.bool(forKey: "arena.previewRanger") || UserDefaults.standard.string(forKey: "arena.previewBrawler") != nil else { return }
        let evidence: [String: Any] = ["scene": "rangerLobby", "asset": BrawlerLook.of(fighter.brawler, qualitySample: qualitySample).file, "qualitySample": qualitySample, "brawler": fighter.brawler.rawValue,
            "legacy": BrawlerLook.legacyRangerComparison, "still": comparisonStill,
            "viewWidth": bounds.width, "viewHeight": bounds.height,
            "windowWidth": window.bounds.width, "windowHeight": window.bounds.height,
            "cameraDistance": pointOfView?.position.z ?? 0, "framing": "visible-model-envelope"]
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let data = try? JSONSerialization.data(withJSONObject: evidence, options: .sortedKeys) else { return }
        do {
            try data.write(to: folder.appendingPathComponent("arena-capture-ready.json"), options: .atomic)
            captureReadyWritten = true
        } catch { return }
    }

    /// 换角色、换皮肤：换模型，先欢呼一下
    func show(_ brawler: Brawler, skin: Int = 0, qualitySample: Bool = false) {
        guard avatar?.brawler != brawler || skin != wearing || self.qualitySample != qualitySample else { return }
        self.qualitySample = qualitySample
        avatar?.node.removeFromParentNode()
        let made = ArenaAvatar(brawler: brawler, color: .clear, isMe: false, decorated: false, size: 0.86, skin: skin, stageLit: true, qualitySample: qualitySample)
        stage.addChildNode(made.node)
        avatar = made
        configureShowcaseMaterials(made.node)
        wearing = skin
        captureReadyWritten = false
        fighter.brawler = brawler
        cheerUntil = clock + 1.6
        made.update(fighter, visible: true, translucent: false, cheering: false, dt: 0, clock: clock)
        fitShowcaseCamera()
    }

    private static let contactShadow: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 96)).image { renderer in
            let cg = renderer.cgContext
            cg.scaleBy(x: 1, y: 0.375)
            let colors = [UIColor.black.withAlphaComponent(0.4).cgColor, UIColor.clear.cgColor]
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
            cg.drawRadialGradient(gradient, startCenter: CGPoint(x: 128, y: 128), startRadius: 0,
                                  endCenter: CGPoint(x: 128, y: 128), endRadius: 128, options: [])
        }
    }()

    /// Append gallery-only light to each owned material, after its existing
    /// atlas/toon surface shader. Combat instances never receive this modifier.
    private func configureShowcaseMaterials(_ root: SCNNode) {
        var seen = Set<ObjectIdentifier>()
        showcaseMaterials.removeAll(keepingCapacity: true)
        root.enumerateChildNodes { node, _ in
            for material in node.geometry?.materials ?? [] where material.cullMode != .front {
                guard seen.insert(ObjectIdentifier(material)).inserted else { continue }
                var modifiers = material.shaderModifiers ?? [:]
                let base = (modifiers[.surface] ?? "").replacingOccurrences(of: "#pragma body", with: "")
                modifiers[.surface] = Self.showcaseSurface(base: base)
                material.shaderModifiers = modifiers
                material.setValue(Float(0.5), forKey: "arenaLobbyPulse")
                showcaseMaterials.append(material)
            }
        }
    }

    static func showcaseSurface(base: String) -> String {
        """
        #pragma arguments
        float arenaLobbyPulse;
        #pragma body
        \(base)
        float3 arenaNormal = normalize(_surface.normal);
        float3 arenaView = normalize(_surface.view);
        float arenaEdge = pow(1.0 - saturate(abs(dot(arenaNormal, arenaView))), 3.0);
        float3 arenaTint = mix(float3(0.16, 0.42, 1.0), float3(1.0, 0.18, 0.48), saturate(arenaNormal.x * 0.5 + 0.5));
        _surface.emission.rgb += arenaTint * arenaEdge * (0.10 + arenaLobbyPulse * 0.035);
        """
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else {
            start()
            retryCaptureReadiness(remaining: 40)
        }
    }

    /// Fixed-size previews may not relayout when the enclosing window rotates.
    /// Recheck only demo capture readiness, on the main actor, without retaining a closed view.
    private func retryCaptureReadiness(remaining: Int) {
        guard window != nil, !captureReadyWritten, remaining > 0,
              ProcessInfo.processInfo.arguments.contains("-demo"),
              UserDefaults.standard.bool(forKey: "arena.previewRanger") || UserDefaults.standard.string(forKey: "arena.previewBrawler") != nil else { return }
        fitShowcaseCamera()
        guard !captureReadyWritten else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.retryCaptureReadiness(remaining: remaining - 1)
        }
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func suspendRendering() {
        let resume = wantsPlayback
        stop()
        wantsPlayback = resume
    }
    @objc private func resumeRendering() {
        // A sheet or match can intentionally stop this showcase while it remains in a window.
        if wantsPlayback { start() }
    }
    private var wantsPlayback = false
    private var comparisonStill: Bool {
        ProcessInfo.processInfo.arguments.contains("-demo") && UserDefaults.standard.bool(forKey: "arena.rangerStill")
    }

    func start() {
        wantsPlayback = true
        if comparisonStill { rendersContinuously = false; setNeedsDisplay(); return }
        guard window != nil, UIApplication.shared.applicationState == .active else { return }
        rendersContinuously = true
        isPlaying = false
        guard link == nil else { return }
        let target = ShowcaseTarget(view: self)
        let link = CADisplayLink(target: target, selector: #selector(ShowcaseTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
        Self.activeDisplayLinks += 1
    }

    func stop() {
        wantsPlayback = false
        if link != nil { Self.activeDisplayLinks -= 1 }
        link?.invalidate()
        link = nil
        lastTimestamp = nil
        rendersContinuously = false
        isPlaying = false
    }

    fileprivate func tick(_ timestamp: CFTimeInterval) {
        guard link != nil, window != nil, UIApplication.shared.applicationState == .active else { return }
        let dt = Float(min(max(timestamp - (lastTimestamp ?? timestamp), 0), 0.1))
        lastTimestamp = timestamp
        clock += Double(dt)
        if !UIAccessibility.isReduceMotionEnabled {
            let pulse = Float(0.5 + 0.5 * sin(clock * 0.75))
            showcaseMaterials.forEach { $0.setValue(pulse, forKey: "arenaLobbyPulse") }
        }
        if !dragging { spin *= max(0, 1 - dt * 1.5) }
        spin = min(1.6, max(-1.6, spin))
        let angle = -0.14 + (UIAccessibility.isReduceMotionEnabled ? 0 : 0.06 * Float(sin(clock * 0.6))) + spin
        fighter.facing = V2(Double(sin(angle)), Double(cos(angle)))
        avatar?.update(fighter, visible: true, translucent: false, cheering: clock < cheerUntil, dt: dt, clock: clock)
        if !dragging, clock > cheerUntil, clock > nextSwing {
            avatar?.showcaseSwing()
            nextSwing = clock + 4.8
        }
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            dragging = true
        case .changed:
            spin += Float(pan.translation(in: self).x) * 0.012
            pan.setTranslation(.zero, in: self)
        default:
            dragging = false
        }
    }

    /// 点一下出手，每第三下放个大招动作
    @objc private func tapped() {
        taps += 1
        if taps % 3 == 0 { avatar?.special() } else { avatar?.attack() }
    }
}

/// CADisplayLink 会一直拉着它的 target，用这个小东西隔开，大厅关了能正常释放
@MainActor
private final class ShowcaseTarget: NSObject {
    weak var view: ArenaShowcaseView?

    init(view: ArenaShowcaseView) {
        self.view = view
        super.init()
    }

    @objc func tick(_ link: CADisplayLink) {
        view?.tick(link.timestamp)
    }
}

/// 玩法卡上的小地图：格子自己画，不再开一套 3D
struct ArenaMapThumb: View {
    let map: ArenaMap

    var body: some View {
        Canvas { context, size in
            let columns = max(map.width, 1)
            let rows = max(map.height, 1)
            let cellW = size.width / CGFloat(columns)
            let cellH = size.height / CGFloat(rows)
            for y in 0..<rows {
                for x in 0..<columns {
                    let rect = CGRect(x: CGFloat(x) * cellW, y: CGFloat(rows - 1 - y) * cellH, width: cellW + 0.6, height: cellH + 0.6)
                    context.fill(Path(rect), with: .color(color(map.tile(x, y))))
                }
            }
        }
        .background(Color(red: 0.35, green: 0.62, blue: 0.22))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.black, lineWidth: 2))
    }

    private func color(_ tile: ArenaMap.Tile) -> Color {
        switch tile {
        case .floor: return Color(red: 0.48, green: 0.78, blue: 0.3)
        case .wall: return Color(red: 0.62, green: 0.42, blue: 0.24)
        case .bush: return Color(red: 0.12, green: 0.48, blue: 0.18)
        case .goal: return Color(red: 0.95, green: 0.82, blue: 0.2)
        }
    }
}

/// Draw a real imported layout's reviewed water, grass and collision terrain.
/// Defer JSON decoding until the tile scrolls onscreen: a map picker containing
/// 119 private entries must not synchronously parse every layout at sheet open.
@MainActor
private struct ArenaImportedMapThumb: View {
    let id: String
    @ObservedObject private var resources = ArenaResourcePackStore.shared
    @State private var choice: ArenaImportedMapChoice?

    private var requestKey: String {
        "\(id):\(resources.contentRevision)"
    }

    var body: some View {
        Group {
            if let choice {
                Canvas { context, size in
                    let map = choice.plan.map
                    let terrain = choice.plan.terrainState
                    let cellW = size.width / CGFloat(max(map.width, 1))
                    let cellH = size.height / CGFloat(max(map.height, 1))
                    for y in 0..<map.height {
                        for x in 0..<map.width {
                            guard let cell = terrain.cell(x, y), !cell.isOutOfBounds else { continue }
                            let color: Color
                            if !cell.isVisible || cell.isDestroyed { color = Color(red: 0.48, green: 0.65, blue: 0.4) }
                            else if map.tile(x, y) == .goal { color = .yellow }
                            else {
                                switch cell.visualKind {
                                case .floor: color = Color(red: 0.48, green: 0.65, blue: 0.4)
                                case .wall: color = Color(red: 0.6, green: 0.37, blue: 0.55)
                                case .bush: color = Color(red: 0.14, green: 0.54, blue: 0.23)
                                case .water: color = Color(red: 0.16, green: 0.55, blue: 0.86)
                                }
                            }
                            let rect = CGRect(x: CGFloat(x) * cellW,
                                              y: CGFloat(map.height - 1 - y) * cellH,
                                              width: cellW + 0.5, height: cellH + 0.5)
                            context.fill(Path(rect), with: .color(color))
                        }
                    }
                }
            } else {
                Image(systemName: "map.fill").resizable().scaledToFit()
                    .foregroundStyle(.white.opacity(0.8)).padding(12)
            }
        }
        .background(Color(red: 0.16, green: 0.21, blue: 0.3))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black, lineWidth: 2))
        .task(id: requestKey) {
            choice = nil
            let result = try? await ArenaImportedMapAssets.shared.previewChoice(id: id)
            guard !Task.isCancelled else { return }
            choice = result
        }
    }
}

/// 记在这台手机上的好友（名字）。约人时开一个双人房间，把房间号发给他
private struct ArenaFriend: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
}

@MainActor
private enum ArenaFriends {
    static let key = "arena.friends"

    static func load() -> [ArenaFriend] {
        LocalGameSave.read([ArenaFriend](), key: key, defaults: AppStore.isDemo ? nil : .standard).value
    }

    static func save(_ list: [ArenaFriend]) -> Bool {
        guard LocalGameSave.write(list, key: key, defaults: AppStore.isDemo ? nil : .standard) else {
            ToastCenter.shared.show("名单暂时无法保存，请检查设备空间。", style: .warning)
            return false
        }
        return true
    }
}

/// 每天三件特惠：同一天大家看到的一样，本地午夜换
private enum ArenaShop {
    static func dayNumber(_ date: Date = Date()) -> Int {
        Int(date.timeIntervalSince1970 / 86_400)
    }

    static func hoursLeft(_ date: Date = Date()) -> Int {
        let passed = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400)
        return max(1, Int((86_400 - passed) / 3600))
    }

    static func deals(_ date: Date = Date()) -> [ArenaSkin] {
        let all = ArenaSkin.all
        guard all.count >= 3 else { return all }
        var picks: [ArenaSkin] = []
        var n = dayNumber(date)
        while picks.count < 3 {
            n = n &* 1_103_515_245 &+ 12_345
            let index = Int(UInt(bitPattern: n) % UInt(all.count))
            let skin = all[index]
            if !picks.contains(where: { $0.id == skin.id }) { picks.append(skin) }
        }
        return picks
    }

    static func dealPrice(_ skin: ArenaSkin) -> Int { max(40, skin.price * 7 / 10) }
}

