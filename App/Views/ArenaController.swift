import Foundation

/// 联机时开一局要的：玩法、种子、每个座位是谁（房主定好发给大家，大家照着摆出一模一样的一局）
struct ArenaStart: Codable, Equatable {
    struct Seat: Codable, Equatable {
        /// 房间里的谁；nil 是电脑
        var member: String?
        var name: String
        var brawler: Brawler
        var team: Int
        /// 角色等级；老版本房主发来的没有，按 1 级
        var level: Int?
        /// 一对一带的角色（老版本没有）
        var lineup: [Brawler]?
        /// 带的小道具、星徽、超级充能（老版本没有：按等级带第一个）
        var loadout: ArenaLoadout?
        var sourceHeroID: String? = nil
    }

    var round: Int
    var mode: ArenaGame.Mode
    var seed: UInt64
    var seats: [Seat]
    /// 地图（ArenaMap.id）；老版本房主发来的没有，用这个玩法的第一张
    var map: String?
    var sourceCatalogSHA256: String? = nil

    @MainActor var entrants: [ArenaGame.Entrant] {
        seats.map {
            let level = $0.level ?? 1
            // 带的东西按等级再查一遍（每台手机都这么查，摆出来的一样）
            let loadout = ($0.loadout ?? ArenaLoadout.basic($0.brawler, level: level)).allowed($0.brawler, level: level)
            return ArenaGame.Entrant(name: $0.name, brawler: $0.brawler, isBot: $0.member == nil, team: $0.team, level: level,
                                     lineup: $0.lineup ?? [], loadout: loadout,
                                     sourceHero: $0.sourceHeroID.flatMap { ArenaImportedCombatAssets.shared.hero(id: $0) })
        }
    }
}

/// 乱斗的一局。三种：
/// - 自己和电脑打：这台手机按 1/60 秒一帧往前算；
/// - 联机的房主：一样往前算，别人的摇杆从网上来，每 3 帧把画面打成一小包发给大家；
/// - 联机的其他人：只发摇杆，收房主的画面照着摆；两包之间子弹、别人先接着刚才的速度走，自己走路不等房主（先走，房主的位置来了再把还没算到的那几步补上）。
/// 上面那排比分、血量这些每 0.1 秒更新一次（不用每帧刷 SwiftUI）
@MainActor
final class ArenaController: ObservableObject {
    enum Role { case solo, host, client }
    enum InputPause: Hashable { case dialog, renderer }

    struct HUD: Equatable {
        var timeLeft = 0
        /// 两队的分（团战：打倒几次；抢星星：几颗；占点：百分之几；足球：进了几球；宝箱攻防：宝箱剩百分之几；
        /// 悬赏：几颗星；三局两胜：赢了几局；一对一：打倒对方几个）
        var blue = 0
        var red = 0
        /// 三局两胜：第几局
        var round = 1
        /// 讨伐骷髅王：骷髅王的血
        var bossHealth = 0
        var bossMaxHealth = 1
        /// 双人大乱斗：还剩几队
        var teamsLeft = 0
        /// 抢星星：哪队在倒数、还剩几秒
        var countdownTeam: Int?
        var countdownLeft = 0
        /// 大乱斗：还剩几个人
        var alive = 0
        var poisonShrinking = false
        var health = 0
        var maxHealth = 1
        var superCharge = 0.0
        /// 小道具：带的哪个、还能用几次、还要等几秒
        var gadget: Gadget?
        var gadgetUses = 0
        var gadgetCooldown = 0
        /// 超级充能：解锁了没有、攒了多少、开着还剩几秒
        var hyperUnlocked = false
        var hyperCharge = 0.0
        var hyperTime = 0.0
        var dead = false
        var respawnIn = 0
        var result: ArenaGame.Result?
        /// Empty outside explicit simulator flow capture. Position changes must
        /// refresh the read-only feedback even between whole clock seconds.
        var flowControlState = ""
    }

    struct Setup: Equatable {
        var mode: ArenaGame.Mode
        var brawler: Brawler
        var name: String
        /// 自己这个角色的等级（电脑补位的也按这个等级）
        var level = 1
        /// 一对一带的另外两个角色
        var lineup: [Brawler] = []
        /// 带的小道具、星徽、超级充能
        var loadout = ArenaLoadout()
        /// 冒险的一关（玩法、地图、对手、队友都按这一关的）
        var story: ArenaStory.Level?
        /// 排位赛（只打 3v3，不加减奖杯，按段位加减排位分）；电脑补位的等级（nil：和自己一样）
        var ranked = false
        var botLevel: Int?
        /// A user-selected map; nil retains the normal random rotation.
        var mapID: String?
        var importedMap: ArenaImportedMapChoice?
        var sourceHero: ArenaSourceHero?
        /// In local source matches, retain the existing project heroes as bots.
        var mixProjectHeroes = true
        /// 截图用：停在开场对阵画面、直接到结算
        var demo: Demo?
        var benchmark = false
        var diagnosticScenario: ArenaDiagnosticScenario?
        var qualitySample = false
        var threeHeroSample = false
        /// Fixed Twin Gates visual capture; does not affect ordinary matches.
        var benchmarkTwinGates = false

        enum Demo { case versus, result }
    }

    static let step = 1.0 / 60
    private static let diagnosticPositions = [V2(4.5, 12.5), V2(6.5, 14.5), V2(8.5, 14.5), V2(10.5, 12.5), V2(8.5, 10.5), V2(6.5, 10.5)]

    private var benchmarkPositions: [V2] {
        if game.map.id == ArenaMap.twinGates.id {
            return [V2(8.5, 13.5), V2(10.5, 13.5), V2(12.5, 13.5),
                    V2(8.5, 15.5), V2(10.5, 15.5), V2(12.5, 15.5)]
        }
        return Self.diagnosticPositions
    }

    let role: Role
    private(set) var configurationError: String?
    private(set) var sourceEnvironmentThemeID: String?
    let me: Int
    private(set) var qualitySample = false
    private(set) var threeHeroSample = false
    private(set) var benchmark = false
    // Opt-in capture fixture only; normal trials and network games never use this route.
    private(set) var captureTraversal = false
    private var captureWaypoint = 0
    private(set) var captureTrace: [[String: Double]] = []
    private(set) var captureEvents: [[String: Any]] = []
    private var nextCaptureTrace = 0.0
    private static let captureRoute = [V2(6.5, 13.5), V2(6.5, 11.5), V2(2.5, 11.5),
        V2(2.5, 9.45), V2(8.5, 9.45), V2(8.5, 13.5)]
    var captureRouteComplete: Bool { captureTraversal && captureWaypoint == Self.captureRoute.count }
    private(set) var diagnosticScenario: ArenaDiagnosticScenario?
    /// Production matches, including the balanced three-hero entry, share progress.
    /// Explicit recording and performance fixtures never alter the player's save.
    var recordsProgress: Bool { !capturesFlow && !benchmark && diagnosticScenario == nil && !resultWasInjected }
    var benchmarkSnapshotTime: Double {
        benchmark && diagnosticScenario == nil ? UserDefaults.standard.double(forKey: "arena.snapshotTime") : 0
    }
    private(set) var game: ArenaGame
    private weak var room: GameRoom?
    private var bots: [ArenaBot]
    private var accumulator = 0.0
    private var hudTimer = 0.0
    @Published private(set) var hud = HUD()
    /// 打完这局得到的奖杯、金币（结果出来时记一次）
    @Published private(set) var reward: ArenaProgress.Reward?
    /// 冒险的一关：打的是哪一关、打完拿了几颗星和金币
    private(set) var story: ArenaStory.Level?
    @Published private(set) var storyReward: ArenaStory.Reward?
    /// 排位赛：打完给的金币（不加减奖杯）
    private(set) var ranked = false
    @Published private(set) var rankedCoins: Int?
    /// 这局给的赛季经验、做完的任务、排位分
    @Published private(set) var seasonGain: ArenaSeasonGain?
    /// 这局自己用了几次小道具、放了几次大招（任务要算）
    private var gadgetsUsed = 0
    private var supersUsed = 0
    /// 联机时房主走了
    @Published private(set) var disconnected = false
    /// 进球、一局打完、开新一局时屏幕中间写一行大字（两秒后消失）
    @Published private(set) var announcement: Announcement?

    struct Announcement: Equatable {
        let text: String
        /// 好事（自己这边进球、赢了这局）用蓝底，不然红底
        let good: Bool
        let at: Double
    }

    /// 开场对阵画面放多久（这段时间不开打）
    static let introLength = 2.8
    /// 正在放开场对阵画面
    @Published private(set) var showingIntro = true
    private var introLeft = ArenaController.introLength

    /// 右上角的击倒提示：谁打倒了谁（最多 3 条，4 秒后消失）
    struct KillNote: Identifiable, Equatable {
        let id: Int
        let killer: Int?
        let victim: Int
        let at: Double
    }
    @Published private(set) var feed: [KillNote] = []
    private var notes = 0
    /// 走的摇杆（长度 0–1）
    var move = V2.zero
    /// 正在拖的攻击 / 大招摇杆（画瞄准线用；长度 0–1，占射程的比例）
    var aiming: V2?
    var superAiming: V2?
    private var queuedAttack: V2?
    private var queuedSpecial: V2?
    private var queuedGadget = false
    private var queuedEmote: Int?
    private var inputPauses: Set<InputPause> = []
    private var acceptsLocalInput: Bool {
        inputPauses.isEmpty && !showingIntro && !disconnected && configurationError == nil
            && hud.result == nil && game.result == nil && mine.alive
    }
    private var sceneEvents: [ArenaGame.Event] = []
    private var snapshotDue = false
    private var recorded = false
    private var flowEvidenceWritten = false
    var flowEvidenceForUITest: String {
        #if DEBUG && targetEnvironment(simulator)
        guard capturesFlow, flowEvidenceWritten,
              let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return "" }
        return (try? String(contentsOf: folder.appendingPathComponent("arena-flow-hero-\(mine.brawler.rawValue).json"), encoding: .utf8)) ?? ""
        #else
        return ""
        #endif
    }
    /// Read-only feedback for real-touch UI tests. Never changes gameplay state.
    var flowControlStateForUITest: String {
        #if DEBUG && targetEnvironment(simulator)
        guard capturesFlow else { return "" }
        let fighter = mine
        let nearest = game.fighters.filter {
            $0.alive && $0.team != fighter.team && game.isVisible($0, to: fighter.team)
        }.min { $0.pos.distance(to: fighter.pos) < $1.pos.distance(to: fighter.pos) }
        // Read-only observation of a visible target. Tests still use real stick
        // gestures; no input, ammo, charge, AI or match outcome is injected.
        let targetReachable = nearest.map {
            $0.pos.distance(to: fighter.pos) <= fighter.brawler.attackRange - 0.25 &&
                (fighter.brawler == .mage || game.map.lineOfSight(fighter.pos, $0.pos))
        } ?? false
        let state: [String: Any] = ["x": fighter.pos.x, "y": fighter.pos.y,
            "time": game.time, "speed": fighter.brawler.speed, "alive": fighter.alive,
            "health": fighter.health, "charge": fighter.superCharge, "damage": fighter.damageDealt,
            "targetReachable": targetReachable]
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
        #else
        return ""
        #endif
    }
    private var resultWasInjected = false
    private var capturesFlow: Bool {
        threeHeroSample && ProcessInfo.processInfo.arguments.contains("-demo") &&
            UserDefaults.standard.bool(forKey: "arena.captureFlow")
    }

    // 房主
    private var seatOfMember: [String: Int] = [:]
    private var remoteMovement: [Int: ArenaRemoteMovement] = [:]
    private var remoteAcks: [Int: Int] = [:]
    private var remoteAttacks: [Int: V2] = [:]
    private var remoteSpecials: [Int: V2] = [:]
    private var remoteGadgets: Set<Int> = []
    private var remoteEmotes: [Int: Int] = [:]
    private var netEvents: [ArenaGame.Event] = []
    private var ticks = 0

    // 其他人
    private var inputCadence = ArenaInputCadence()
    private var sequence = 0
    private var history: [(sequence: Int, move: V2, dt: Double)] = []
    private var lastSnapshot = -1.0
    private var snapshotFragments = ArenaSnapshotFragments()
    private var snapshotSequence = 0

    /// 自己和电脑打（冒险的一关也是）
    convenience init(setup: Setup, seed: UInt64 = UInt64.random(in: 0..<UInt64.max)) {
        let seed: UInt64 = setup.benchmark ? 170017 : seed
        let mine = ArenaGame.Entrant(name: setup.name.isEmpty ? "我" : setup.name, brawler: setup.brawler, isBot: false, team: 0,
                                     level: setup.level, lineup: setup.lineup, loadout: setup.loadout.allowed(setup.brawler, level: setup.level), sourceHero: setup.sourceHero)
        let built: ArenaGame
        var configurationError: String?
        if let story = setup.story {
            built = ArenaGame(mode: story.mode, entrants: story.entrants(me: mine), seed: seed, map: ArenaMap.named(story.map),
                             bossLevel: story.bossLevel)
        } else {
            var random = SeededRandom(seed: seed)
            var others = Brawler.allCases.filter { $0 != setup.brawler }
            random.shuffle(&others)
            let maps = ArenaMap.playPool(for: setup.mode)
            let map: ArenaMap
            if setup.benchmark {
                map = setup.qualitySample && setup.benchmarkTwinGates && setup.mode == .zone ? ArenaMap.twinGates : ArenaMap.canyon
            } else if let selected = ArenaMap.selectionPool(for: setup.mode).first(where: { $0.id == setup.mapID }) {
                map = selected
            } else if setup.qualitySample && setup.mode == .zone {
                map = ArenaMap.twinGates
            } else {
                map = ArenaMap.selectionPool(for: setup.mode).first { $0.id == setup.mapID }
                    ?? maps[random.below(maps.count)]
            }
            let teams: [Int]
            if let imported = setup.importedMap {
                teams = (0..<imported.plan.modeBinding.teamCount).flatMap { team in
                    Array(repeating: team, count: imported.plan.modeBinding.teamSize)
                }
            } else { teams = setup.mode.seatTeams }
            var entrants = [mine]
            entrants[0].team = teams[0]
            for k in 1..<teams.count {
                let brawler = setup.threeHeroSample
                    ? ArenaQualitySample.lineup(selected: setup.brawler)[k % 6]
                    : others[(k - 1) % others.count]
                let boss = setup.mode == .boss && teams[k] == 1
                let level = setup.botLevel ?? setup.level
                entrants.append(ArenaGame.Entrant(name: boss ? "骷髅王" : "电脑\(brawler.name)", brawler: brawler, isBot: true, team: teams[k],
                                                  level: level, loadout: ArenaLoadout.basic(brawler, level: level)))
            }
            if setup.sourceHero != nil {
                var sourceRoster = ArenaImportedCombatAssets.shared.playable
                random.shuffle(&sourceRoster)
                if sourceRoster.isEmpty { configurationError = "原版英雄的技能资源暂时不可用。" }
                else {
                    for index in entrants.indices.dropFirst() {
                        if setup.mode == .boss && entrants[index].team == 1 { continue }
                        // The engine supports mixed source/classic fighters.
                        // Only source seats use the imported skill and model;
                        // other seats keep their established project hero.
                        guard ArenaSourceBotRoster.usesImportedHero(seat: index,
                                  mixProjectHeroes: setup.mixProjectHeroes) else {
                            // Imported heroes use their source baseline stats.
                            // Do not pit them against a level-11 project bot
                            // solely because another project hero was upgraded.
                            entrants[index].level = 1
                            entrants[index].loadout = ArenaLoadout.basic(entrants[index].brawler, level: 1)
                            continue
                        }
                        let hero = sourceRoster[(index - 1) % sourceRoster.count]
                        entrants[index].sourceHero = hero
                        entrants[index].name = "电脑" + hero.name
                        entrants[index].level = 1
                        entrants[index].loadout = ArenaLoadout()
                    }
                }
                for hero in entrants.compactMap(\.sourceHero) {
                    if !hero.canPlay || ArenaImportedHeroAssets.shared.asset(id: hero.id) == nil {
                        configurationError = "\(hero.name)的模型或技能资源暂时不可用。"
                    }
                }
            }
            if setup.benchmark {
                let roster: [Brawler] = setup.threeHeroSample ? ArenaQualitySample.lineup(selected: setup.brawler) : [.ranger, .knight, .mage, .ranger, .knight, .mage]
                for i in entrants.indices {
                    entrants[i].brawler = roster[i % roster.count]
                    entrants[i].name = i == 0 ? "我" : "电脑" + entrants[i].brawler.name
                    entrants[i].loadout = ArenaLoadout.basic(entrants[i].brawler, level: setup.level)
                }
            }
            if setup.diagnosticScenario == .empty || setup.diagnosticScenario == .soloWalk || setup.diagnosticScenario == .manualTraversal ||
                (setup.benchmark && setup.qualitySample && setup.benchmarkTwinGates && UserDefaults.standard.bool(forKey: "arena.captureTraversal")) {
                entrants = Array(entrants.prefix(1))
            }
            if let imported = setup.importedMap {
                do { built = try ArenaGame(importedPlan: imported.plan, entrants: entrants, seed: seed) }
                catch {
                    configurationError = "这张地图的对战配置暂时不可用，请重新选择地图。"
                    built = ArenaGame(mode: setup.mode, entrants: entrants, seed: seed, map: map)
                }
            } else if setup.sourceHero != nil {
                do { built = try ArenaGame(sourceMode: setup.mode, entrants: entrants, seed: seed, map: map) }
                catch {
                    configurationError = error.localizedDescription
                    built = ArenaGame(mode: setup.mode, entrants: entrants, seed: seed, map: map)
                }
            } else { built = ArenaGame(mode: setup.mode, entrants: entrants, seed: seed, map: map) }
        }
        self.init(role: .solo, game: built, me: 0, room: nil, seed: seed)
        self.configurationError = configurationError
        sourceEnvironmentThemeID = setup.importedMap?.environmentThemeID
        qualitySample = setup.qualitySample
        threeHeroSample = setup.threeHeroSample
        benchmark = setup.benchmark
        diagnosticScenario = setup.diagnosticScenario
        captureTraversal = setup.benchmark && setup.qualitySample && setup.benchmarkTwinGates &&
            UserDefaults.standard.bool(forKey: "arena.captureTraversal")
        if benchmark {
            let positions = benchmarkPositions
            for i in game.fighters.indices {
                game.adjust(i) { $0.pos = positions[i % positions.count] }
            }
            bots = game.fighters.map { ArenaBot(id: $0.id, seed: seed) }
        }
        story = setup.story
        ranked = setup.ranked && setup.story == nil
        switch setup.demo {
        case .versus?:
            introLeft = .infinity
        case .result?:
            resultWasInjected = true
            // 截图用：打完了，自己这队赢、自己是全场最佳
            introLeft = 0
            showingIntro = false
            game.adjust(0) { $0.kills = 6; $0.damageDealt = 14_200 }
            game.adjust(1) { $0.kills = 3; $0.damageDealt = 8_900 }
            game.result = .team(game.fighters[0].team)
            ArenaDiagnostics.shared.measure(.hud) { refreshHUD() }
        case nil:
            break
        }
    }

    /// 联机：房主开的这一局
    convenience init(start: ArenaStart, room: GameRoom) {
        let me = start.seats.firstIndex { $0.member == room.me.id } ?? 0
        self.init(role: room.isHost ? .host : .client,
                  game: ArenaGame(mode: start.mode, entrants: start.entrants, seed: start.seed, map: start.map.flatMap(ArenaMap.named)),
                  me: me, room: room, seed: start.seed)
        for (index, seat) in start.seats.enumerated() {
            if let member = seat.member { seatOfMember[member] = index }
        }
        room.onDirect = { [weak self] data, from in self?.receivedDirect(data, from: from) }
    }

    private init(role: Role, game: ArenaGame, me: Int, room: GameRoom?, seed: UInt64) {
        self.role = role
        self.game = game
        self.game.measuresCPU = ArenaDiagnostics.shared.enabled
        self.me = me
        startingSourceHero = game.fighters[me].sourceHero
        ArenaSound.shared.prepareSourceAudio(heroIDs: Set(game.fighters.compactMap { $0.sourceHero?.id }))
        ArenaImportedSkillAssets.shared.prepare(heroes: game.fighters.compactMap(\.sourceHero),
                                               unitsPerSourcePoint: ArenaSourceAreaArt.unitsPerSourcePoint)
        self.room = room
        bots = role == .client ? [] : game.fighters.filter(\.isBot).map { ArenaBot(id: $0.id, seed: seed) }
        refreshHUD()
    }

    private var startingSourceHero: ArenaSourceHero?

    var mine: Fighter { game.fighters[me] }

    /// 画面每帧调：按真实过去的时间往前算
    func advance(_ elapsed: Double) {
        if benchmarkSnapshotTime > 0 && game.time >= benchmarkSnapshotTime { return }
        // 开场对阵画面放着的时候不开打（联机时房主也一样等，别人收到的是开场那一帧）
        if introLeft > 0 {
            introLeft -= max(elapsed, 0)
            if introLeft <= 0 {
                showingIntro = false
                cancelLocalInput()
            }
            return
        }
        switch role {
        case .solo, .host:
            if game.result == nil {
                accumulator = min(accumulator + max(elapsed, 0), 0.25)
                while accumulator >= Self.step && game.result == nil {
                    accumulator -= Self.step
                    tick()
                    if benchmarkSnapshotTime > 0 && game.time >= benchmarkSnapshotTime { accumulator = 0; break }
                }
            }
        case .client:
            clientFrame(min(max(elapsed, 0), 0.1))
        }
        // A delayed frame may run several simulation steps. Send only its newest snapshot,
        // retaining every accumulated event instead of bursting obsolete packets.
        if role == .host, snapshotDue {
            snapshotDue = false
            broadcast()
        }
        hudTimer += elapsed
        if hudTimer >= 0.1 || game.result != nil {
            hudTimer = 0
            ArenaDiagnostics.shared.measure(.hud) { refreshHUD() }
        }
    }

    private func tick() {
        let local = acceptsLocalInput
            ? ArenaInput(move: move, attack: queuedAttack, special: queuedSpecial, gadget: queuedGadget, emote: queuedEmote)
            : ArenaInput()
        var inputs: [Int: ArenaInput] = [me: local]
        queuedAttack = nil
        queuedSpecial = nil
        queuedGadget = false
        queuedEmote = nil
        if role == .host {
            let now = ProcessInfo.processInfo.systemUptime
            for seat in Array(remoteMovement.keys) {
                let move = remoteMovement[seat]!.consume(at: now)
                remoteAcks[seat] = remoteMovement[seat]!.appliedSequence
                inputs[seat] = ArenaInput(move: move)
            }
            for (seat, aim) in remoteAttacks { inputs[seat, default: ArenaInput()].attack = aim }
            for (seat, aim) in remoteSpecials { inputs[seat, default: ArenaInput()].special = aim }
            for seat in remoteGadgets { inputs[seat, default: ArenaInput()].gadget = true }
            for (seat, emote) in remoteEmotes { inputs[seat, default: ArenaInput()].emote = emote }
            remoteAttacks = [:]
            remoteSpecials = [:]
            remoteGadgets = []
            remoteEmotes = [:]
        }
        ArenaDiagnostics.shared.measure(.ai) {
            if !captureTraversal && ArenaDiagnostics.shared.variant != .noAI && diagnosticScenario != .empty && diagnosticScenario != .soloWalk && diagnosticScenario != .manualTraversal {
                for k in bots.indices {
                    var input = bots[k].input(in: game, dt: Self.step)
                    if diagnosticScenario == .crowdWalk {
                        input.attack = nil; input.special = nil; input.gadget = false
                    }
                    inputs[bots[k].id] = input
                }
            }
            if diagnosticScenario == .soloWalk {
                // Deterministic back-and-forth along the clear center row; not bot AI.
                inputs[me] = ArenaInput(move: V2(Int(game.time / 2) % 2 == 0 ? 1 : -1, 0))
            } else if diagnosticScenario == .empty {
                inputs[me] = ArenaInput()
            }
        }
        if captureTraversal {
            if captureWaypoint < Self.captureRoute.count {
                let delta = Self.captureRoute[captureWaypoint] - mine.pos
                if delta.length < 0.09 { captureWaypoint += 1 }
                inputs[me] = ArenaInput(move: delta.length < 0.09 ? .zero : delta.normalized)
            } else { inputs[me] = ArenaInput() }
        }
        ArenaDiagnostics.shared.measure(.simulation) {
            game.step(Self.step, inputs: inputs)
        }
        if captureTraversal && game.time >= nextCaptureTrace {
            captureTrace.append(["time": game.time, "x": mine.pos.x, "y": mine.pos.y,
                                 "waypoint": Double(captureWaypoint)])
            nextCaptureTrace = game.time + 0.1
        }
        ArenaDiagnostics.shared.record(.collision, seconds: game.collisionCPUSeconds)
        if diagnosticScenario == .combat {
            // Stress-fixture respawns rejoin the center; normal matches keep their spawn rules.
            for event in game.events {
                if case .respawn(let id) = event {
                    let positions = benchmarkPositions
                    game.adjust(id) { $0.pos = positions[id % positions.count] }
                }
            }
        }
        let events = game.events
        if benchmarkSnapshotTime > 0 || capturesFlow {
            for event in events where captureEvents.count < (capturesFlow ? 4096 : 256) {
                var record: [String: Any] = ["simulationTime": game.time]
                switch event {
                case .attack(let fighter): record["kind"] = "attack"; record["fighter"] = fighter
                case .special(let fighter): record["kind"] = "super"; record["fighter"] = fighter
                case .hit(let target, let amount):
                    record["kind"] = "hit"; record["fighter"] = target; record["amount"] = amount
                case .knockout(let target, _): record["kind"] = "knockout"; record["fighter"] = target
                case .respawn(let fighter): record["kind"] = "respawn"; record["fighter"] = fighter
                default: continue
                }
                captureEvents.append(record)
            }
        }
        game.events.removeAll()
        sceneEvents += events
        announce(events)
        if role == .host {
            netEvents += events
            ticks += 1
            if ticks % 3 == 0 || game.result != nil { snapshotDue = true }
        }
    }

    /// Modal and renderer pauses are independent: foregrounding must not unlock
    /// controls behind an open dialog. Clear again on release so late callbacks
    /// cannot leave held movement waiting for the next simulation tick.
    func setInputPaused(_ paused: Bool, for reason: InputPause) {
        if paused {
            inputPauses.insert(reason)
            cancelLocalInput()
        } else if inputPauses.remove(reason) != nil {
            cancelLocalInput()
        }
    }

    /// Touch-up may never arrive after backgrounding or dismissing the view.
    func cancelLocalInput() {
        move = .zero
        aiming = nil
        superAiming = nil
        queuedAttack = nil
        queuedSpecial = nil
        queuedGadget = false
        queuedEmote = nil
        accumulator = 0
        if role == .client, game.result == nil {
            // A display link may stop immediately after this call. Do not wait
            // for another frame to tell the host that the joystick was released.
            sequence += 1
            _ = inputCadence.takeSend(at: ProcessInfo.processInfo.systemUptime, force: true)
            sendMovement(delivery: .reliable)
        }
    }

    /// 这一帧发生的事（画特效用），拿走就清掉
    func takeEvents() -> [ArenaGame.Event] {
        defer { sceneEvents.removeAll() }
        return sceneEvents
    }

    /// UI callbacks may outlive the stick that produced them.
    func setMovement(_ direction: V2) {
        move = acceptsLocalInput ? direction : .zero
    }

    func setAim(_ direction: V2?, special: Bool = false) {
        let accepted = acceptsLocalInput ? direction : nil
        if special { superAiming = accepted } else { aiming = accepted }
    }

    /// 松开攻击摇杆：拖得很短算点了一下，自动瞄射程里最近的敌人
    func fire(_ drag: V2) {
        guard acceptsLocalInput else { return }
        let aim = target(for: drag, range: mine.attackRange)
        if role == .client { sendFire(attack: aim, special: nil) } else { queuedAttack = aim }
    }

    func fireSpecial(_ drag: V2) {
        guard acceptsLocalInput, mine.superCharge >= 1 else { return }
        let aim = target(for: drag, range: mine.specialRange)
        if role == .client { sendFire(attack: nil, special: aim) } else { queuedSpecial = aim }
    }

    /// 头顶冒个表情
    func emote(_ id: Int) {
        guard acceptsLocalInput else { return }
        if role == .client { sendFire(attack: nil, special: nil, emote: id) } else { queuedEmote = id }
    }

    /// 点小道具按钮（往摇杆的方向用：翻滚、闪烁）
    func fireGadget() {
        guard acceptsLocalInput else { return }
        let fighter = mine
        guard fighter.alive, fighter.gadget != nil, fighter.gadgetUses > 0, fighter.gadgetCooldown <= 0 else { return }
        if role == .client { sendFire(attack: nil, special: nil, gadget: true) } else { queuedGadget = true }
    }

    private func target(for drag: V2, range: Double) -> V2 {
        if drag.length > 0.25 { return drag.normalized * (max(drag.length, 0.35) * range) }
        let fighter = mine
        let enemies = game.fighters.filter {
            $0.alive && $0.team != fighter.team && game.isVisible($0, to: fighter.team) && $0.pos.distance(to: fighter.pos) <= range + 1
        }
        if let enemy = enemies.min(by: { $0.pos.distance(to: fighter.pos) < $1.pos.distance(to: fighter.pos) }) {
            return enemy.pos - fighter.pos
        }
        return fighter.facing * range
    }

    // MARK: - 联机

    /// 房主：把现在的样子发给大家（打完了那一包一定要到）
    private func broadcast() {
        var packet = Data([Packet.snapshot])
        ArenaDiagnostics.shared.measure(.networkEncode) {
            packet.append(game.snapshot(events: netEvents, acks: remoteAcks).encoded())
        }
        netEvents.removeAll()
        if game.fighters.contains(where: { $0.sourceHero != nil }) || startingSourceHero != nil || !game.sourceAreas.isEmpty || game.projectiles.contains(where: { $0.sourceLaunch != nil }) {
            snapshotSequence += 1
            for fragment in ArenaSnapshotFragments.split(Data(packet.dropFirst()), sequence: snapshotSequence) {
                var part = Data([Packet.sourceSnapshot]); part.append(fragment)
                room?.sendDirect(part, delivery: game.result == nil ? .unreliable : .reliable)
            }
        } else {
            room?.sendDirect(packet, delivery: game.result == nil ? .unreliable : .reliable)
        }
    }

    /// 其他人：发摇杆、自己先走、子弹和别人先接着飞
    private func clientFrame(_ dt: Double) {
        guard game.result == nil else { return }
        sequence += 1
        let movement = acceptsLocalInput ? move : .zero
        history.append((sequence, movement, dt))
        if history.count > 180 { history.removeFirst(history.count - 180) }
        if inputCadence.takeSend(at: ProcessInfo.processInfo.systemUptime) {
            sendMovement(delivery: .unreliable)
        }
        let fighter = game.fighters[me]
        if fighter.alive, !fighter.busy, movement.length > 0.05 {
            game.fighters[me].pos = game.predictedWalkingPosition(for: fighter, from: fighter.pos, move: movement, dt: dt)
            if aiming == nil && superAiming == nil { game.fighters[me].facing = movement.normalized }
        }
        game.extrapolate(dt, except: me)
    }

    private func sendMovement(delivery: GameRoom.Delivery) {
        let direction = acceptsLocalInput ? move.clamped(to: 1) : .zero
        var writer = ByteWriter()
        writer.u8(Int(Packet.input))
        writer.u32(sequence)
        writer.i16(Int((direction.x * 1000).rounded()))
        writer.i16(Int((direction.y * 1000).rounded()))
        room?.sendDirect(writer.data, delivery: delivery)
    }

    /// 开火、放大招、用小道具、冒表情（小道具、表情是后加的，老版本的房主读不到就不管）
    private func sendFire(attack: V2?, special: V2?, gadget: Bool = false, emote: Int? = nil) {
        var writer = ByteWriter()
        writer.u8(Int(Packet.fire))
        for aim in [attack, special] {
            writer.u8(aim == nil ? 0 : 1)
            writer.v2(aim ?? .zero)
        }
        writer.u8(gadget ? 1 : 0)
        writer.u8(emote ?? 255)
        room?.sendDirect(writer.data, delivery: .reliable)
    }

    private enum Packet {
        static let input: UInt8 = 1
        static let snapshot: UInt8 = 2
        static let fire: UInt8 = 3
        static let sourceSnapshot: UInt8 = 4
    }

    private func receivedDirect(_ data: Data, from: String) {
        guard let kind = data.first else { return }
        let body = data.dropFirst()
        switch (role, kind) {
        case (.host, Packet.input):
            var reader = ByteReader(Data(body))
            guard let seat = seatOfMember[from], let sequence = reader.u32(), let x = reader.i16(), let y = reader.i16() else { return }
            remoteMovement[seat, default: ArenaRemoteMovement()].receive(
                sequence: sequence, move: V2(Double(x) / 1000, Double(y) / 1000),
                at: ProcessInfo.processInfo.systemUptime)
        case (.host, Packet.fire):
            var reader = ByteReader(Data(body))
            guard let seat = seatOfMember[from], let hasAttack = reader.u8(), let attack = reader.v2(),
                  let hasSpecial = reader.u8(), let special = reader.v2() else { return }
            if hasAttack == 1 { remoteAttacks[seat] = attack }
            if hasSpecial == 1 { remoteSpecials[seat] = special }
            if reader.u8() == 1 { remoteGadgets.insert(seat) }
            if let emote = reader.u8(), emote < 255 { remoteEmotes[seat] = emote }
        case (.client, Packet.sourceSnapshot):
            guard from == room?.hostID, let assembled = snapshotFragments.receive(Data(body)),
                  let snapshot = ArenaSnapshot(data: assembled), snapshot.time >= lastSnapshot else { return }
            lastSnapshot = snapshot.time
            ArenaDiagnostics.shared.measure(.networkApply) { apply(snapshot) }
        case (.client, Packet.snapshot):
            guard from == room?.hostID else { return }
            guard let snapshot = ArenaSnapshot(data: Data(body)), snapshot.time >= lastSnapshot else { return }
            lastSnapshot = snapshot.time
            ArenaDiagnostics.shared.measure(.networkApply) { apply(snapshot) }
        default:
            break
        }
    }

    /// 收到房主的一帧：照着摆；自己从房主算到的位置，把房主还没收到的那几步补上
    private func apply(_ snapshot: ArenaSnapshot) {
        game.apply(snapshot)
        announce(game.events)
        sceneEvents += game.events
        game.events.removeAll()
        guard snapshot.fighters.indices.contains(me) else { return }
        let ack = snapshot.fighters[me].ack
        history.removeAll { $0.sequence <= ack }
        let fighter = game.fighters[me]
        guard fighter.alive, !fighter.busy else { return }
        var position = fighter.pos
        for step in history where step.move.length > 0.05 {
            position = game.predictedWalkingPosition(for: fighter, from: position, move: step.move, dt: step.dt)
        }
        game.fighters[me].pos = position
    }

    /// 房间里有人走了：房主让电脑接着替他打；其他人发现房主走了就停
    func membersChanged() {
        guard let room else { return }
        let present = Set(room.members.map(\.id))
        switch role {
        case .host:
            for (member, seat) in seatOfMember where !present.contains(member) {
                seatOfMember[member] = nil
                remoteMovement[seat] = nil
                remoteAcks[seat] = nil
                bots.append(ArenaBot(id: seat, seed: UInt64(seat) &+ 99))
            }
        case .client:
            if let host = room.hostID, !present.contains(host) || room.phase != .ready { disconnected = true }
            if room.phase != .ready { disconnected = true }
        case .solo:
            break
        }
    }

    // MARK: - 上面那排

    private func refreshHUD() {
        var hud = HUD()
        hud.timeLeft = Int(game.timeLeft.rounded(.up))
        let mineTeam = min(mine.team, 1), theirs = 1 - min(mine.team, 1)
        switch game.mode {
        case .teamFight:
            hud.blue = game.teamKills[mineTeam]
            hud.red = game.teamKills[theirs]
        case .stars:
            hud.blue = game.teamStars(mineTeam)
            hud.red = game.teamStars(theirs)
            hud.countdownTeam = game.countdown?.team
            hud.countdownLeft = Int((game.countdown?.left ?? 0).rounded(.up))
        case .zone:
            hud.blue = Int(game.zoneProgress[mineTeam])
            hud.red = Int(game.zoneProgress[theirs])
        case .ball, .bounty, .knockout, .duel:
            hud.blue = game.score[mineTeam]
            hud.red = game.score[theirs]
            hud.round = game.round
        case .heist:
            hud.blue = Int((game.chestShare(mineTeam) * 100).rounded(.up))
            hud.red = Int((game.chestShare(theirs) * 100).rounded(.up))
        case .boss:
            if let boss = game.fighters.first(where: \.isBoss) {
                hud.bossHealth = max(boss.health, 0)
                hud.bossMaxHealth = max(boss.maxHealth, 1)
            }
        case .showdown:
            hud.alive = game.aliveCount
        case .duo:
            hud.teamsLeft = Set(game.fighters.filter(\.alive).map(\.team)).count
        }
        hud.poisonShrinking = game.poisonShrinking
        let fighter = mine
        hud.health = fighter.health
        hud.maxHealth = fighter.maxHealth
        hud.superCharge = fighter.superCharge
        hud.gadget = fighter.gadget
        hud.gadgetUses = fighter.gadgetUses
        hud.gadgetCooldown = Int(fighter.gadgetCooldown.rounded(.up))
        hud.hyperUnlocked = fighter.hyperUnlocked
        hud.hyperCharge = (fighter.hyperCharge * 50).rounded() / 50
        hud.hyperTime = (fighter.hyperTime * 10).rounded() / 10
        hud.dead = !fighter.alive
        hud.respawnIn = Int(fighter.respawnIn.rounded(.up))
        hud.flowControlState = flowControlStateForUITest
        // 大乱斗被打倒、双人大乱斗自己这队出局就算结束（不用看别人打完）
        if game.mode == .showdown, !fighter.alive, game.result == nil {
            hud.result = .survivor(-1)
        } else if game.mode == .duo, fighter.place != nil, game.result == nil {
            hud.result = .team(-1)
        } else {
            hud.result = game.result
        }
        if let current = announcement, game.time - current.at > 2.2 || game.time < current.at { announcement = nil }
        if hud.result != nil, self.hud.result == nil { cancelLocalInput() }
        if feed.contains(where: { game.time - $0.at > 4 || game.time < $0.at }) {
            feed.removeAll { game.time - $0.at > 4 || game.time < $0.at }
        }
        if hud.result != nil, capturesFlow, !flowEvidenceWritten {
            writeFlowEvidence()
        }
        // Three-hero matches are ordinary play and earn the same rewards.
        // Only explicitly launched recording/diagnostic fixtures stay outside progress.
        if hud.result != nil, !recorded, recordsProgress {
            recorded = true
            let store = ArenaProgressStore.shared
            if let story {
                storyReward = store.finish(story, stars: story.stars(in: game, me: me))
                if let hero = startingSourceHero {
                    ArenaSourceProgressStore.shared.record(id: hero.id, won: won(hud.result), kills: mine.kills, damage: mine.damageDealt)
                }
            } else if let hero = startingSourceHero {
                ArenaRecords.shared.add(mode: game.mode, won: won(hud.result))
                ArenaSourceProgressStore.shared.record(id: hero.id, won: won(hud.result), kills: mine.kills, damage: mine.damageDealt)
            } else if ranked {
                // 排位不加减奖杯：金币照给，排位分在赛季里算
                rankedCoins = store.recordRanked(outcome(hud.result))
            } else {
                ArenaRecords.shared.add(mode: game.mode, won: won(hud.result))
                reward = store.record(outcome(hud.result), brawler: mine.brawler)
            }
            if startingSourceHero == nil {
                let stats = ArenaMatchStats(mode: game.mode, brawler: mine.brawler, won: won(hud.result), kills: mine.kills,
                                        damage: mine.damageDealt, gadgets: gadgetsUsed, supers: supersUsed, ranked: ranked)
                seasonGain = store.recordSeason(stats, draw: hud.result == .draw)
            }
        }
        if hud != self.hud { self.hud = hud }
    }

    private func writeFlowEvidence() {
        guard let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        #if targetEnvironment(simulator)
        let physicalDevice = false
        #else
        let physicalDevice = true
        #endif
        let evidence: [String: Any] = [
            "kind": "three-hero-ui-flow", "map": game.map.id, "qualitySample": qualitySample,
            "playerHero": mine.brawler.rawValue, "simulationTime": game.time,
            "finishedNaturally": game.result != nil, "forcedResult": resultWasInjected,
            "renderFPSMeasured": false, "physicalDevice": physicalDevice,
            "fighters": game.fighters.map { ["id": $0.id, "hero": $0.brawler.rawValue,
                "team": $0.team, "asset": BrawlerLook.of($0.brawler, qualitySample: qualitySample).file] as [String: Any] },
            "events": captureEvents, "playerDamage": mine.damageDealt,
            "playerKills": mine.kills, "playerDeaths": mine.deaths
        ]
        if let data = try? JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]) {
            do {
                try data.write(to: folder.appendingPathComponent("arena-flow-hero-\(mine.brawler.rawValue).json"), options: .atomic)
                flowEvidenceWritten = true
            } catch { /* Missing evidence is rejected by the external capture gate. */ }
        }
    }

    /// 被打倒了还会回来（画面上显示「几秒后复活」）
    var willRespawn: Bool { game.canRespawn(me) }

    private func announce(_ events: [ArenaGame.Event]) {
        for event in events {
            switch event {
            case .goal(let team):
                announcement = Announcement(text: team == mine.team ? "进球了！" : "对方进球", good: team == mine.team, at: game.time)
            case .round(let winner):
                let text = winner == nil ? "这一局平了" : (winner == mine.team ? "这一局赢了！" : "这一局输了")
                announcement = Announcement(text: text, good: winner == mine.team, at: game.time)
            case .reset where game.mode == .knockout:
                announcement = Announcement(text: "第 \(game.round) 局", good: true, at: game.time)
            case .gadget(let fighter) where fighter == me:
                gadgetsUsed += 1
            case .special(let fighter) where fighter == me:
                supersUsed += 1
            case .knockout(let target, let by):
                notes += 1
                feed.append(KillNote(id: notes, killer: by, victim: target, at: game.time))
                if feed.count > 3 { feed.removeFirst(feed.count - 3) }
            default:
                break
            }
        }
    }

    /// 这局对自己来说算什么（大乱斗看名次）
    private func outcome(_ result: ArenaGame.Result?) -> ArenaProgress.Outcome {
        if game.mode == .showdown {
            return .place(mine.place ?? (won(result) ? 1 : game.fighters.count))
        }
        if game.mode == .duo {
            // 三队里第几：按六人大乱斗的第 1、3、5 名给
            let place = mine.place ?? (won(result) ? 1 : 3)
            return .place([1, 3, 5][min(max(place, 1), 3) - 1])
        }
        switch result {
        case .draw?: return .draw
        default: return won(result) ? .win : .loss
        }
    }

    func won(_ result: ArenaGame.Result?) -> Bool {
        switch result {
        case .team(let team)?: return team == mine.team
        case .survivor(let id)?: return id == me
        default: return false
        }
    }

    /// 大乱斗第几名
    var place: Int? { mine.place }

    /// 全场最佳：赢的那一队里（没分出输赢就全场）打倒的人多、伤害高的那个
    var starPlayer: Int? {
        let pool: [Fighter]
        switch hud.result {
        case .team(let team)? where team >= 0: pool = game.fighters.filter { $0.team == team && !$0.isBoss }
        case .survivor(let id)? where game.fighters.indices.contains(id): pool = [game.fighters[id]]
        default: pool = game.fighters.filter { !$0.isBoss }
        }
        return pool.max { ($0.kills, $0.damageDealt) < ($1.kills, $1.damageDealt) }?.id
    }
}

/// 乱斗战绩：每种玩法玩了几局、赢了几局（只存在这台手机上）
@MainActor
final class ArenaRecords: ObservableObject {
    private static let player = ArenaRecords(defaults: .standard)
    private static let demo = ArenaRecords(defaults: nil)
    static var shared: ArenaRecords { AppStore.isDemo ? demo : player }
    private let defaults: UserDefaults?
    @Published private(set) var saveNotice: String?
    private static let key = "arena.records"

    struct Tally: Codable, Equatable {
        var played: [String: Int] = [:]
        var won: [String: Int] = [:]
    }

    @Published private(set) var tally: Tally

    private init(defaults: UserDefaults?) {
        self.defaults = defaults
        let snapshot = LocalGameSave.read(Tally(), key: Self.key, defaults: defaults)
        tally = snapshot.value
        saveNotice = snapshot.notice
    }

    func add(mode: ArenaGame.Mode, won: Bool) {
        tally.played[mode.rawValue, default: 0] += 1
        if won { tally.won[mode.rawValue, default: 0] += 1 }
        if !LocalGameSave.write(tally, key: Self.key, defaults: defaults) {
            saveNotice = "最新战绩尚未保存，请检查设备空间。"
        }
    }
}

/// 乱斗的成长（奖杯、金币、角色等级），存在这台手机上
@MainActor
final class ArenaProgressStore: ObservableObject {
    private static let player = ArenaProgressStore(defaults: .standard)
    private static let demo = ArenaProgressStore(defaults: nil)
    static var shared: ArenaProgressStore { AppStore.isDemo ? demo : player }
    private let defaults: UserDefaults?
    @Published private(set) var saveNotice: String?
    private static let key = "arena.progress"

    @Published private(set) var progress: ArenaProgress

    private init(defaults: UserDefaults?) {
        self.defaults = defaults
        let snapshot = LocalGameSave.read(ArenaProgress(), key: Self.key, defaults: defaults)
        progress = snapshot.value
        saveNotice = snapshot.notice
    }

    func record(_ outcome: ArenaProgress.Outcome, brawler: Brawler) -> ArenaProgress.Reward {
        let reward = progress.record(outcome, brawler: brawler)
        save()
        return reward
    }

    @discardableResult
    func upgrade(_ brawler: Brawler) -> Bool {
        guard progress.upgrade(brawler) else { return false }
        save()
        return true
    }

    func choose(_ gadget: Gadget, for brawler: Brawler) {
        progress.choose(gadget, for: brawler)
        save()
    }

    /// 冒险最近打完的一关（冒险地图上看要不要放打完的对话）
    struct StoryResult: Equatable {
        let level: String
        let stars: Int
        /// 什么时候打完的（同一关打了几次也分得开）
        let at: Date
    }
    @Published private(set) var lastStory: StoryResult?

    /// 打完冒险的一关
    func finish(_ level: ArenaStory.Level, stars: Int) -> ArenaStory.Reward {
        let reward = progress.finish(level, stars: stars)
        lastStory = StoryResult(level: level.id, stars: stars, at: Date())
        save()
        return reward
    }

    // MARK: 赛季、任务、排位、商店

    /// 打完一局：赛季经验、任务，排位赛加减排位分
    func recordSeason(_ stats: ArenaMatchStats, draw: Bool) -> ArenaSeasonGain {
        let gain = progress.recordSeason(stats, draw: draw, now: Date(), calendar: .current)
        save()
        return gain
    }

    /// 排位赛给的金币
    func recordRanked(_ outcome: ArenaProgress.Outcome) -> Int {
        let coins = progress.recordRanked(outcome)
        save()
        return coins
    }

    /// 换天、换周、换季（打开大厅时看一下）
    func refreshSeason() {
        let before = progress
        progress.refreshSeason(Date(), calendar: .current)
        if progress != before { save() }
    }

    @discardableResult
    func claim(_ tier: Int) -> ArenaSeason.Prize? {
        let prize = progress.claim(tier)
        if prize != nil { save() }
        return prize
    }

    @discardableResult
    func buy(_ skin: ArenaSkin, price: Int) -> Bool {
        guard progress.buy(skin, for: price) else { return false }
        save()
        return true
    }

    @discardableResult
    func buy(_ skin: ArenaSkin) -> Bool {
        buy(skin, price: skin.price)
    }

    @discardableResult
    func buy(_ emote: ArenaEmote) -> Bool {
        guard progress.buy(emote) else { return false }
        save()
        return true
    }

    func wear(_ index: Int, for brawler: Brawler) {
        progress.wear(index, for: brawler)
        save()
    }

    func choose(_ starPower: StarPower, for brawler: Brawler) {
        progress.choose(starPower, for: brawler)
        save()
    }

    private func save() {
        if !LocalGameSave.write(progress, key: Self.key, defaults: defaults) {
            saveNotice = "最新成长进度尚未保存，请检查设备空间。"
        }
    }
}

// MARK: - 联机房间里：选角色、选玩法、开局

/// 乱斗的联机房间：大家各选各的角色，房主选玩法、点开始；人按进房间的先后分到两队（大乱斗各自为战），不够 3v3 / 6 个人电脑补
@MainActor
final class ArenaLobby: ObservableObject {
    enum Message: Codable {
        case pick(Brawler)
        case mode(ArenaGame.Mode)
        case start(ArenaStart)
        /// 选的角色几级（老版本收到不认识，当 1 级）
        case level(Int)
        /// 带的小道具、星徽、超级充能（老版本收到不认识：按等级带第一个）
        case loadout(ArenaLoadout)
        case arenaRevision(Int)
        case sourcePick(String?)
        case sourceCatalog(String?)
    }

    struct Playing: Identifiable {
        let id = UUID()
        let controller: ArenaController
    }

    let room: GameRoom
    @Published private(set) var mode: ArenaGame.Mode
    @Published private(set) var picks: [String: Brawler] = [:]
    @Published private(set) var levels: [String: Int] = [:]
    @Published private(set) var loadouts: [String: ArenaLoadout] = [:]
    @Published var playing: Playing?
    @Published private(set) var myPick: Brawler
    private var round = 0
    /// Revision 2 advertised expanded maps but its game initializer discarded
    /// those IDs. Only peers with the fixed initializer may share that pool.
    /// Revision 4 supports Twin Gates; revision 5 adds imported hero identities
    /// and v6 source snapshots. Imported rosters require matching revisions/catalogs.
    private static let mapRevision = 5
    @Published private(set) var mySourceHero: ArenaSourceHero?
    @Published private(set) var sourcePicks: [String: String] = [:]
    @Published private(set) var sourceCatalogs: [String: String] = [:]
    private var sourceSelectionsReceived: Set<String> = []
    var sourceHeroes: [ArenaSourceHero] { ArenaImportedCombatAssets.shared.playable }
    private var catalogID: String? {
        let pack = ArenaResourcePackStore.shared
        guard pack.enabled, let manifest = pack.manifest, let path = manifest.combatFile else { return nil }
        return manifest.files.first { $0.path == path }?.sha256
    }
    func sourceHero(of member: String) -> ArenaSourceHero? {
        if member == room.me.id { return mySourceHero }
        return sourcePicks[member].flatMap { ArenaImportedCombatAssets.shared.hero(id: $0) }
    }
    func chooseSource(_ hero: ArenaSourceHero) {
        guard hero.canPlay else { return }
        mySourceHero = hero
        membersChanged()
    }
    var compatibilityIssue: String? {
        let peers = room.members.filter { $0.id != room.me.id }
        if peers.contains(where: { arenaRevisions[$0.id] == Self.mapRevision && !sourceSelectionsReceived.contains($0.id) }) {
            return "正在同步队友选择的英雄。"
        }
        guard mySourceHero != nil || peers.contains(where: { sourcePicks[$0.id] != nil }) else { return nil }
        if peers.contains(where: { arenaRevisions[$0.id] != Self.mapRevision || !sourceSelectionsReceived.contains($0.id) }) {
            return "正在确认房间版本；所有队友需使用支持原版英雄联机的新版。"
        }
        if peers.contains(where: { sourcePicks[$0.id] != nil && sourceHero(of: $0.id)?.canPlay != true }) {
            return "队友选择的英雄资源不可用，请检查资源包。"
        }
        if catalogID == nil || peers.contains(where: { sourceCatalogs[$0.id] != catalogID }) {
            return "队友的英雄资源包不一致，请启用同一版本资源包。"
        }
        return nil
    }
    private var arenaRevisions: [String: Int] = [:]

    init(room: GameRoom, mode: ArenaGame.Mode, brawler: Brawler, sourceHero: ArenaSourceHero? = nil) {
        self.room = room
        self.mode = mode
        myPick = brawler
        mySourceHero = sourceHero
        room.onPayload = { [weak self] data, from in self?.received(data, from: from) }
        room.onMembersChanged = { [weak self] in self?.membersChanged() }
    }

    private func membersChanged() {
        objectWillChange.send()
        picks[room.me.id] = myPick
        send(.pick(myPick))
        send(.level(myLevel))
        send(.loadout(myLoadout))
        send(.arenaRevision(Self.mapRevision))
        send(.sourceCatalog(catalogID))
        send(.sourcePick(mySourceHero?.id))
        if room.isHost { send(.mode(mode)) }
        playing?.controller.membersChanged()
    }

    /// 谁选了什么（自己的以自己选的为准）
    func pick(of member: String) -> Brawler? {
        member == room.me.id ? myPick : picks[member]
    }

    func choose(_ brawler: Brawler) {
        myPick = brawler
        mySourceHero = nil
        send(.sourcePick(nil))
        picks[room.me.id] = brawler
        send(.pick(brawler))
        send(.level(myLevel))
        send(.loadout(myLoadout))
    }

    /// 改了带的小道具、星徽：告诉大家
    func loadoutChanged() {
        send(.loadout(myLoadout))
    }

    /// 自己带的
    var myLoadout: ArenaLoadout { mySourceHero == nil ? ArenaProgressStore.shared.progress.loadout(for: myPick) : ArenaLoadout() }

    /// 谁带的什么（没收到的按等级带第一个）
    func loadout(of member: String) -> ArenaLoadout {
        if sourceHero(of: member) != nil { return ArenaLoadout() }
        if member == room.me.id { return myLoadout }
        let brawler = pick(of: member) ?? .knight
        return loadouts[member] ?? ArenaLoadout.basic(brawler, level: level(of: member))
    }

    /// 自己选的角色几级
    var myLevel: Int { mySourceHero == nil ? ArenaProgressStore.shared.progress.level(myPick) : 1 }

    /// 谁的角色几级
    func level(of member: String) -> Int {
        sourceHero(of: member) != nil ? 1 : (member == room.me.id ? myLevel : (levels[member] ?? 1))
    }

    func choose(_ newMode: ArenaGame.Mode) {
        guard room.isHost else { return }
        mode = newMode
        send(.mode(newMode))
    }

    /// 房主开局
    func start() {
        guard room.isHost, fits, compatibilityIssue == nil else { return }
        round += 1
        let supportsExpanded = room.members.allSatisfy { $0.id == room.me.id || arenaRevisions[$0.id] == Self.mapRevision }
        let maps = supportsExpanded ? ArenaMap.playPool(for: mode) : ArenaMap.pool(for: mode)
        let start = ArenaStart(round: round, mode: mode, seed: UInt64.random(in: 0..<UInt64.max), seats: seats(),
                               map: maps.randomElement()?.id, sourceCatalogSHA256: catalogID)
        send(.start(start))
        playing = Playing(controller: ArenaController(start: start, room: room))
    }

    /// 这个玩法最多几个真人（一对一 2 个，讨伐骷髅王 3 个勇者，其余 6 个）
    static func humanSeats(_ mode: ArenaGame.Mode) -> Int {
        switch mode {
        case .duel: return 2
        case .boss: return 3
        default: return 6
        }
    }

    /// 人数合不合这个玩法
    var fits: Bool { room.members.count >= 2 && room.members.count <= Self.humanSeats(mode) }

    /// 座位：人按进房间的先后轮流分到各队（讨伐骷髅王的人都是勇者）；不够的电脑补（同一队不重复角色）
    private func seats() -> [ArenaStart.Seat] {
        let teams = mode.seatTeams
        // 真人坐哪几个座位：两队对打一边一个轮流坐，双人大乱斗先每队一个
        let order: [Int]
        switch mode {
        case .showdown, .duel, .boss: order = Array(teams.indices)
        case .duo: order = [0, 2, 4, 1, 3, 5]
        default: order = [0, 3, 1, 4, 2, 5]
        }
        let people = Array(room.members.prefix(min(Self.humanSeats(mode), order.count)))
        // 电脑补位的按大家的平均等级
        let botLevel = people.isEmpty ? 1 : Int((Double(people.map { level(of: $0.id) }.reduce(0, +)) / Double(people.count)).rounded())
        var seated: [Int: ArenaStart.Seat] = [:]
        for (k, member) in people.enumerated() {
            let seat = order[k]
            let pick = pick(of: member.id) ?? .knight
            seated[seat] = ArenaStart.Seat(member: member.id, name: member.name, brawler: pick, team: teams[seat], level: level(of: member.id),
                                           lineup: mode == .duel ? [pick] : nil, loadout: loadout(of: member.id),
                                           sourceHeroID: sourceHero(of: member.id)?.id)
        }
        var seats: [ArenaStart.Seat] = []
        for (seat, team) in teams.enumerated() {
            if let person = seated[seat] {
                seats.append(person)
                continue
            }
            let used = Set(seated.values.filter { $0.team == team }.map(\.brawler) + seats.filter { $0.team == team }.map(\.brawler))
            let brawler = Brawler.allCases.first { !used.contains($0) } ?? .knight
            let boss = mode == .boss && team == 1
            seats.append(ArenaStart.Seat(member: nil, name: boss ? "骷髅王" : "电脑\(brawler.name)", brawler: brawler, team: team, level: botLevel,
                                         loadout: ArenaLoadout.basic(brawler, level: botLevel)))
        }
        return seats
    }

    private func send(_ message: Message) {
        if let data = try? JSONEncoder().encode(message) { room.send(data) }
    }

    private func received(_ data: Data, from: String) {
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else { return }
        switch message {
        case .sourcePick(let id):
            sourcePicks[from] = id
            sourceSelectionsReceived.insert(from)
        case .sourceCatalog(let id):
            sourceCatalogs[from] = id
        case .arenaRevision(let revision):
            let first = arenaRevisions[from] == nil
            arenaRevisions[from] = revision
            if first {
                send(.arenaRevision(Self.mapRevision))
                send(.sourceCatalog(catalogID))
                send(.sourcePick(mySourceHero?.id))
            }
        case .pick(let brawler):
            picks[from] = brawler
        case .level(let level):
            levels[from] = min(max(level, 1), ArenaProgress.maxLevel)
        case .loadout(let loadout):
            loadouts[from] = loadout
        case .mode(let newMode):
            if from == room.hostID { mode = newMode }
        case .start(let start):
            guard from == room.hostID, compatibilityIssue == nil,
                  !start.seats.contains(where: { $0.sourceHeroID != nil }) || (catalogID != nil && start.sourceCatalogSHA256 == catalogID),
                  start.seats.allSatisfy({ $0.sourceHeroID == nil || ArenaImportedCombatAssets.shared.hero(id: $0.sourceHeroID!)?.canPlay == true }) else { return }
            round = start.round
            playing = Playing(controller: ArenaController(start: start, room: room))
        }
    }
}

