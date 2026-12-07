import Foundation

/// Golden 60-Second Playable 3-Beat Prologue (`裂隙序章`) for《裂隙武录》(`BladeRift`).
/// Pure deterministic state machine living in `ShiftCore` so FTUE progression, slow-motion
/// parry cues, and Mastery XP rewards are 100% unit-tested across Linux & iOS.
public struct DuelPrologueState: Equatable, Sendable {
    public enum Beat: Int, CaseIterable, Equatable, Sendable {
        case threeHitPressure = 0
        case slowMoParry = 1
        case shadowAwakening = 2
        case completed = 3

        public var stepNumber: Int { min(3, rawValue + 1) }

        public var title: String {
            switch self {
            case .threeHitPressure: return "序章 I · 三连压制"
            case .slowMoParry: return "序章 II · 慢镜完美弹反"
            case .shadowAwakening: return "序章 III · 暗影觉醒终结"
            case .completed: return "序章达成 · 裂隙初醒"
            }
        }

        public var instruction: String {
            switch self {
            case .threeHitPressure: return "连按右侧【武器】键命中 3 次，感受刃锋顿帧与连击压制"
            case .slowMoParry: return "对手挥刃瞬间轻点【后拉 / 格挡】，触发完美弹反或极限闪避"
            case .shadowAwakening: return "暗影已满！点击【暗影】释放绝技，一击制胜"
            case .completed: return "武道初成！已获得 +300 武者精通经验"
            }
        }
    }

    public static let completionXPReward = 300

    public private(set) var beat: Beat = .threeHitPressure
    public private(set) var hitCounter: Int = 0
    public private(set) var slowMoParryPromptActive: Bool = false
    public private(set) var skipped: Bool = false
    public private(set) var xpAwarded: Int = 0

    public init() {}

    public var isActive: Bool { !skipped && beat != .completed }

    public var progressFraction: Double {
        switch beat {
        case .threeHitPressure: return Double(min(3, hitCounter)) / 9.0
        case .slowMoParry: return 0.55
        case .shadowAwakening: return 0.85
        case .completed: return 1.0
        }
    }

    public mutating func skip() {
        skipped = true
        slowMoParryPromptActive = false
    }

    /// Consumes authoritative `DuelGame.Event`s and enemy attack telegraph state each simulation tick.
    /// Returns `true` when the prologue just transitioned to a new beat (for haptic/chime feedback).
    @discardableResult
    public mutating func observe(
        events: [DuelGame.Event],
        enemyAttackingWindup: Bool,
        playerShadowActive: Bool
    ) -> Bool {
        guard isActive else {
            slowMoParryPromptActive = false
            return false
        }
        let previousBeat = beat
        switch beat {
        case .threeHitPressure:
            slowMoParryPromptActive = false
            var landedThisTick = false
            for ev in events {
                switch ev {
                case .hit(let attacker, _) where attacker == 0,
                     .counterHit(let attacker, _) where attacker == 0,
                     .headHit(let attacker, _) where attacker == 0,
                     .criticalHit(let attacker, _) where attacker == 0:
                    landedThisTick = true
                default:
                    break
                }
            }
            if landedThisTick {
                hitCounter += 1
            }
            if hitCounter >= 3 {
                beat = .slowMoParry
            }

        case .slowMoParry:
            slowMoParryPromptActive = enemyAttackingWindup
            for ev in events {
                switch ev {
                case .perfectParry(let defender, _) where defender == 0,
                     .perfectEvade(let defender, _) where defender == 0,
                     .blocked(let defender) where defender == 0:
                    slowMoParryPromptActive = false
                    beat = .shadowAwakening
                default:
                    break
                }
            }

        case .shadowAwakening:
            slowMoParryPromptActive = false
            var landedShadow = playerShadowActive
            for ev in events {
                switch ev {
                case .shogunShadowForm(let side),
                     .shogunCataclysm(let side),
                     .shogunCataclysmStrike(let side, _),
                     .emperorTransformed(let side, _),
                     .legionDarkIncarnation(let side),
                     .monkeyPillarSlam(let side, _):
                    if side == 0 { landedShadow = true }
                default:
                    break
                }
            }
            if landedShadow {
                beat = .completed
                xpAwarded = Self.completionXPReward
            }

        case .completed:
            slowMoParryPromptActive = false
        }
        return beat != previousBeat
    }
}
