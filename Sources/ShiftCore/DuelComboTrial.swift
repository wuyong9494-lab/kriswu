import Foundation

/// Progressive 16-trial Master Combo Dojo (`宗师连段道场`: 4 heroes × 4 trials) designed to teach
/// cancel rhythms, Perfect Parry punishes, Guard Break pressure, and signature Hero Shadow finishers.
public struct DuelComboTrial: Equatable, Hashable, Identifiable, Sendable {
    public enum Objective: Equatable, Hashable, Sendable {
        /// Reach at least `hits` consecutive combo hits in one unbroken string.
        case reachCombo(hits: Int)
        /// Land at least `count` Perfect Parries.
        case perfectParry(count: Int)
        /// Trigger at least `count` Perfect Evades (roll/back-dash through an incoming attack).
        case perfectEvade(count: Int)
        /// Shatter the opponent's Guard Integrity bar or land a Guard-Breaking heavy/crit strike.
        case guardBreakOrCrit
        /// Deal at least `amount` damage in a single bout using signature Shadow / Hero Art.
        case shadowArtBurst(minDamage: Int)
    }

    public let id: String
    public let hero: DuelGame.Hero
    public let stageIndex: Int  // 1...4
    public let title: String
    public let instruction: String
    public let inputHint: String
    public let objective: Objective
    public let dummyMode: DuelPracticeDummyMode
    public let rewardXP: Int

    public static func trials(for hero: DuelGame.Hero) -> [DuelComboTrial] {
        switch hero {
        case .wuYong:
            return [
                DuelComboTrial(
                    id: "trial.wuyong.1",
                    hero: .wuYong,
                    stageIndex: 1,
                    title: "第一试 · 墨锋连斩",
                    instruction: "打出 3 连击以上的野太刀连续斩击，掌握起手取消节奏。",
                    inputHint: "点按武器 ×3 或 前+武器",
                    objective: .reachCombo(hits: 3),
                    dummyMode: .stand,
                    rewardXP: 120
                ),
                DuelComboTrial(
                    id: "trial.wuyong.2",
                    hero: .wuYong,
                    stageIndex: 2,
                    title: "第二试 · 瞬刃弹反",
                    instruction: "在木桩反击命中前的 6 帧内轻推后方触发「完美弹反」。",
                    inputHint: "受击瞬间后拉摇杆触发弹反",
                    objective: .perfectParry(count: 1),
                    dummyMode: .counterAttack,
                    rewardXP: 160
                ),
                DuelComboTrial(
                    id: "trial.wuyong.3",
                    hero: .wuYong,
                    stageIndex: 3,
                    title: "第三试 · 居合破势",
                    instruction: "击溃防反木桩的架势条，或以蓄满居合重斩打出破防/暴击。",
                    inputHint: "长按武器蓄满释放居合重斩",
                    objective: .guardBreakOrCrit,
                    dummyMode: .autoGuard,
                    rewardXP: 180
                ),
                DuelComboTrial(
                    id: "trial.wuyong.4",
                    hero: .wuYong,
                    stageIndex: 4,
                    title: "第四试 · 暗影灾变",
                    instruction: "蓄满暗影开启修罗灾变，一鼓作气打出 1,000+ 累计爆发伤害。",
                    inputHint: "暗影满槽点按暗影键 + 连斩",
                    objective: .shadowArtBurst(minDamage: 1000),
                    dummyMode: .stand,
                    rewardXP: 240
                ),
            ]
        case .liu:
            return [
                DuelComboTrial(
                    id: "trial.liu.1",
                    hero: .liu,
                    stageIndex: 1,
                    title: "第一试 · 皇拳急袭",
                    instruction: "以双爪/体术连击打出 3 连段以上连续压制。",
                    inputHint: "点按武器 ×3 或 武器→前+腿",
                    objective: .reachCombo(hits: 3),
                    dummyMode: .stand,
                    rewardXP: 120
                ),
                DuelComboTrial(
                    id: "trial.liu.2",
                    hero: .liu,
                    stageIndex: 2,
                    title: "第二试 · 影步弹反",
                    instruction: "看穿木桩反手攻击，精准触发 1 次「完美弹反」。",
                    inputHint: "受击瞬间后拉摇杆触发弹反",
                    objective: .perfectParry(count: 1),
                    dummyMode: .counterAttack,
                    rewardXP: 160
                ),
                DuelComboTrial(
                    id: "trial.liu.3",
                    hero: .liu,
                    stageIndex: 3,
                    title: "第三试 · 撕裂防线",
                    instruction: "持续施压击碎自动格挡木桩的架势条或打出致命暴击。",
                    inputHint: "前+武器 / 长按重击压崩防御条",
                    objective: .guardBreakOrCrit,
                    dummyMode: .autoGuard,
                    rewardXP: 180
                ),
                DuelComboTrial(
                    id: "trial.liu.4",
                    hero: .liu,
                    stageIndex: 4,
                    title: "第四试 · 暗影兽化",
                    instruction: "化身暗影兽并以狂爪连扑打出 1,000+ 爆发伤害。",
                    inputHint: "暗影满槽按暗影变身 → 暗影扑杀",
                    objective: .shadowArtBurst(minDamage: 1000),
                    dummyMode: .stand,
                    rewardXP: 240
                ),
            ]
        case .gale:
            return [
                DuelComboTrial(
                    id: "trial.gale.1",
                    hero: .gale,
                    stageIndex: 1,
                    title: "第一试 · 巨剑压阵",
                    instruction: "运用巨剑与贴身膝撞打出 3 连击以上连段。",
                    inputHint: "点按武器 ×3 或 远程锁链→上+武器",
                    objective: .reachCombo(hits: 3),
                    dummyMode: .stand,
                    rewardXP: 120
                ),
                DuelComboTrial(
                    id: "trial.gale.2",
                    hero: .gale,
                    stageIndex: 2,
                    title: "第二试 · 铁壁反震",
                    instruction: "在敌方挥刃瞬间完成 1 次「完美弹反」震开对手。",
                    inputHint: "受击瞬间后拉摇杆触发弹反",
                    objective: .perfectParry(count: 1),
                    dummyMode: .counterAttack,
                    rewardXP: 160
                ),
                DuelComboTrial(
                    id: "trial.gale.3",
                    hero: .gale,
                    stageIndex: 3,
                    title: "第三试 · 镇岳破甲",
                    instruction: "以重剑霸体横扫击碎防守架势条或轰出重击暴击。",
                    inputHint: "长按武器重劈击穿防御条",
                    objective: .guardBreakOrCrit,
                    dummyMode: .autoGuard,
                    rewardXP: 180
                ),
                DuelComboTrial(
                    id: "trial.gale.4",
                    hero: .gale,
                    stageIndex: 4,
                    title: "第四试 · 军团裁决",
                    instruction: "释放暗影震地/军团斩，打出 1,000+ 爆发压制伤害。",
                    inputHint: "前/下+暗影键释放终结暗影技",
                    objective: .shadowArtBurst(minDamage: 1000),
                    dummyMode: .stand,
                    rewardXP: 240
                ),
            ]
        case .ember:
            return [
                DuelComboTrial(
                    id: "trial.ember.1",
                    hero: .ember,
                    stageIndex: 1,
                    title: "第一试 · 灵棍追云",
                    instruction: "挥舞金箍长棍打出 3 连击以上行云流水连段。",
                    inputHint: "点按武器 ×3 或 前+武器",
                    objective: .reachCombo(hits: 3),
                    dummyMode: .stand,
                    rewardXP: 120
                ),
                DuelComboTrial(
                    id: "trial.ember.2",
                    hero: .ember,
                    stageIndex: 2,
                    title: "第二试 · 巧劲化招",
                    instruction: "在木桩反击瞬间完成 1 次「完美弹反」。",
                    inputHint: "受击瞬间后拉摇杆触发弹反",
                    objective: .perfectParry(count: 1),
                    dummyMode: .counterAttack,
                    rewardXP: 160
                ),
                DuelComboTrial(
                    id: "trial.ember.3",
                    hero: .ember,
                    stageIndex: 3,
                    title: "第三试 · 破防劈山",
                    instruction: "攀棍俯冲或重击连压，击碎自动防御架势条或触发必暴。",
                    inputHint: "远程攀棍 → 武器俯冲 / 长按重劈",
                    objective: .guardBreakOrCrit,
                    dummyMode: .autoGuard,
                    rewardXP: 180
                ),
                DuelComboTrial(
                    id: "trial.ember.4",
                    hero: .ember,
                    stageIndex: 4,
                    title: "第四试 · 定海倾天",
                    instruction: "施展腾云攀棍与定海神柱天降，打出 1,000+ 爆发伤害。",
                    inputHint: "远程攀棍 → 暗影键释放定海神柱",
                    objective: .shadowArtBurst(minDamage: 1000),
                    dummyMode: .stand,
                    rewardXP: 240
                ),
            ]
        }
    }

    public static var allTrials: [DuelComboTrial] {
        DuelGame.Hero.allCases.flatMap { trials(for: $0) }
    }
}

/// Deterministic real-time evaluator tracking progress toward the active `DuelComboTrial`.
public struct DuelComboTrialTracker: Equatable, Sendable {
    public let trial: DuelComboTrial
    public private(set) var maxComboObserved: Int = 0
    public private(set) var parryCount: Int = 0
    public private(set) var evadeCount: Int = 0
    public private(set) var guardBreakOrCritTriggered: Bool = false
    public private(set) var shadowUsed: Bool = false
    public private(set) var burstDamageAfterShadow: Int = 0
    public private(set) var completed: Bool = false

    public init(trial: DuelComboTrial) {
        self.trial = trial
    }

    /// Consumes a single simulation frame from `game` for `playerSide` (0 = left local player).
    /// Returns `true` on the exact frame the trial transitions from incomplete -> completed.
    @discardableResult
    public mutating func observe(game: DuelGame, playerSide: Int = 0) -> Bool {
        guard !completed else { return false }
        let combo = game.comboCount.indices.contains(playerSide) ? game.comboCount[playerSide] : 0
        if combo > maxComboObserved { maxComboObserved = combo }

        let opponent = 1 - playerSide
        for event in game.events {
            switch event {
            case .perfectParry(let defender, _) where defender == playerSide:
                parryCount += 1
            case .perfectEvade(let defender, _) where defender == playerSide:
                evadeCount += 1
            case .guardBreak(let defender) where defender == opponent:
                guardBreakOrCritTriggered = true
            case .criticalHit(let attacker, _), .shogunCritical(let attacker, _):
                if attacker == playerSide { guardBreakOrCritTriggered = true }
            case .shogunShadowForm(let f), .shogunCataclysm(let f),
                 .emperorTransformed(let f, _), .monkeyAscensionPerch(let f):
                if f == playerSide { shadowUsed = true }
            case .monkeyPillarSlam(let attacker, let dmg),
                 .shogunCataclysmStrike(let attacker, let dmg):
                if attacker == playerSide {
                    shadowUsed = true
                    burstDamageAfterShadow += dmg
                }
            case .hit(let attacker, let dmg) where attacker == playerSide:
                let activeIsShadow = game.fighters[playerSide].attack.map {
                    game.moveData(forFighter: playerSide, move: $0.move).isShadow
                } ?? false
                if shadowUsed || activeIsShadow {
                    shadowUsed = true
                    burstDamageAfterShadow += dmg
                }
            default:
                break
            }
        }

        let nowDone: Bool
        switch trial.objective {
        case .reachCombo(let hits):
            nowDone = maxComboObserved >= hits
        case .perfectParry(let count):
            nowDone = parryCount >= count
        case .perfectEvade(let count):
            nowDone = evadeCount >= count
        case .guardBreakOrCrit:
            nowDone = guardBreakOrCritTriggered
        case .shadowArtBurst(let minDamage):
            nowDone = shadowUsed && burstDamageAfterShadow >= minDamage
        }

        if nowDone {
            completed = true
            return true
        }
        return false
    }

    public var progressText: String {
        if completed { return "试炼达成" }
        switch trial.objective {
        case .reachCombo(let hits):
            return "连击 \(min(maxComboObserved, hits))/\(hits)"
        case .perfectParry(let count):
            return "完美弹反 \(min(parryCount, count))/\(count)"
        case .perfectEvade(let count):
            return "极限闪避 \(min(evadeCount, count))/\(count)"
        case .guardBreakOrCrit:
            return "等待破防或暴击"
        case .shadowArtBurst(let minDamage):
            return shadowUsed ? "暗影爆发 \(min(burstDamageAfterShadow, minDamage))/\(minDamage)" : "先释放暗影/神柱技"
        }
    }
}
