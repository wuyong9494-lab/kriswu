import Foundation

/// Deterministic 3D weapon-capsule sweep vs multi-zone (Head / Torso / Legs) hurt-capsule collision
/// for `.shadowArena` combat, powered by `DuelWeaponCapsule.swept(...)`.
/// Enables authentic Shadow Fight spatial mechanics:
/// - Jumping cleanly vaults OVER low sweeps (`weaponDown` / `kickDown` whiffs beneath airborne legs!)
/// - High slashes (`weaponUp` / `kickUp`) physically intersect the Head hurt capsule (including airborne targets!)
/// - Real hero weapon lengths govern reach (Wu Yong Odachi & Xu Xiao Greatsword > Liu GreatAxe > Sun Deng Dual Ninjato)
/// - Exact 3D world contact point `(x, y, z)` returned for crisp impact sparks & parries!
public enum DuelShadowArenaCollision {
    public struct Contact: Equatable, Sendable {
        public let zone: DuelGame.HitZone
        public let pointX: Int // world millimetres
        public let pointY: Int // world millimetres
        public let pointZ: Int // world millimetres
        public let time: Double
    }

    /// Physical blade / weapon reach in metres calibrated directly to the stripped-pelvis 3D hero GLBs
    /// (including arm extension + weapon length so every visible blade contact registers cleanly!).
    public static func weaponLengthMeters(for hero: DuelGame.Hero, isBeastForm: Bool = false) -> Double {
        switch hero {
        case .wuYong: return 1.78   // Shogun Odachi (1.545m blade + extended grip/arm reach)
        case .liu: return isBeastForm ? 1.34 : 1.04  // Emperor Gauntlets vs Shadow Beast Claws
        case .gale: return 1.86     // King of the Legion Two-Handed Greatsword (full 2H extension)
        case .ember: return 1.84    // Monkey King Extendable Jingu Staff (1.869m double-ended staff)
        }
    }

    /// Three anatomical hurt capsules (Head, Torso, Legs) in world metres for a fighter.
    /// Automatically ducks head/torso during low crouching sweeps and lifts vertically on jumps!
    static func hurtCapsules(for fighter: DuelGame.Fighter) -> [(zone: DuelGame.HitZone, capsule: DuelWeaponCapsule)] {
        let fx = Double(fighter.x) / 1000.0
        let fy = Double(fighter.y) / 1000.0
        let dir = Double(fighter.facing)

        let manualCrouch = fighter.isCrouching
        let lowActionCrouch = fighter.attack.map {
            $0.move == .weaponDown || $0.move == .kickDown || $0.move == .wakeupKick || $0.move.isRoll
        } ?? false
        let groundedDown = fighter.knockdown > 0 && fighter.y == 0
        let duckOffset = groundedDown ? -0.96 : (manualCrouch ? -0.58 : (lowActionCrouch ? -0.40 : 0.0))

        // Calibrated directly to all 5 rigged GLBs' real combat-stance posture (face ~1.40-1.46m, crown ~1.55-1.64m).
        let head = DuelWeaponCapsule(
            a: .init(x: fx + dir * 0.04, y: max(0.24, fy + 1.40 + duckOffset), z: 0),
            b: .init(x: fx + dir * 0.04, y: max(0.40, fy + 1.62 + duckOffset), z: 0),
            radius: 0.11
        )
        let torso = DuelWeaponCapsule(
            a: .init(x: fx, y: max(0.20, fy + 0.78 + duckOffset * 0.68), z: 0),
            b: .init(x: fx, y: max(0.38, fy + 1.32 + duckOffset * 0.86), z: 0),
            radius: 0.21
        )
        let legs = DuelWeaponCapsule(
            a: .init(x: fx - dir * 0.06, y: fy + 0.08, z: 0),
            b: .init(x: fx + dir * 0.08, y: max(0.28, fy + 0.74 + duckOffset * 0.42), z: 0),
            radius: 0.18
        )
        return [(.high, head), (.mid, torso), (.low, legs)]
    }

    /// Swept 3D weapon or kick capsule at normalized active-window progress `t ∈ [0, 1]`.
    static func attackCapsule(for attacker: DuelGame.Fighter, move: DuelGame.Move,
                              chargeTicks: Int, progress t: Double,
                              isBeastForm: Bool = false) -> DuelWeaponCapsule {
        let fx = Double(attacker.x) / 1000.0
        let fy = Double(attacker.y) / 1000.0
        let dir = Double(attacker.facing)
        let u = min(1.0, max(0.0, t))
        let baseLen = weaponLengthMeters(for: attacker.hero, isBeastForm: isBeastForm)
        let isAirborne = attacker.y > 0 ||
            ((move == .weaponDown || move == .kickUp) && attacker.attack?.spawned == true)

        // Determine shoulder/hip origin, reach length, arc elevation sweep (rad), and capsule thickness
        let originY: Double
        let originFwd: Double
        let length: Double
        let startAngle: Double
        let endAngle: Double
        let radius: Double

        switch move {
        case .weaponUp:
            if attacker.hero == .wuYong {
                // Wu Yong `weapon_up` rising anti-air & close uppercut launcher — calibrated to real blade/fist arc.
                originY = 1.04; originFwd = 0.20
                length = 1.42
                startAngle = -0.02; endAngle = 0.64
                radius = 0.16
            } else if attacker.hero == .liu && isBeastForm {
                // Shadow Beast rising feral rending claw sweep (starts chest-high and tears upward through head).
                originY = 0.96; originFwd = 0.20
                length = baseLen * 1.06
                startAngle = -0.08; endAngle = 0.56
                radius = 0.16
            } else if attacker.hero == .ember {
                // Sun Deng rising Jingu staff anti-air sweep (measured FK reach ~2.15m).
                originY = 1.10; originFwd = 0.22
                length = baseLen * 1.08
                startAngle = -0.02; endAngle = 0.62
                radius = 0.16
            } else if attacker.hero == .gale {
                // Xu Xiao rising diagonal greatsword uppercut — sweeps cleanly through crouching, standing HEAD & airborne targets!
                originY = 1.10; originFwd = 0.18
                length = baseLen * 1.06
                startAngle = 0.04; endAngle = 0.64
                radius = 0.17
            } else {
                // Rising diagonal uppercut slash — sweeps cleanly through crouching, standing HEAD, AND airborne targets!
                originY = 1.08; originFwd = 0.18
                length = baseLen * 1.02
                startAngle = -0.04; endAngle = 0.64
                radius = 0.16
            }

        case .weaponDown:
            if isAirborne {
                // Airborne diving overhead slash — arcs cleanly downward onto standing & crouching heads!
                originY = 0.94; originFwd = 0.20
                length = baseLen * 1.06
                startAngle = 0.10; endAngle = -0.82
                radius = 0.16
            } else {
                // Low sweeping crouch slash — calibrated to actual GLB blade reach while strictly jumpable!
                originY = 0.30; originFwd = 0.22
                if attacker.hero == .wuYong {
                    length = baseLen * 1.24
                } else if attacker.hero == .gale {
                    length = baseLen * 1.18
                } else if attacker.hero == .ember {
                    length = baseLen * 1.12
                } else {
                    length = baseLen * 1.06
                }
                startAngle = -0.12; endAngle = 0.05
                radius = 0.13
            }

        case .kickDown:
            // Low sweeping leg trip — strictly low height (y ~ 0.12..0.32m), jumpable & true boot reach!
            originY = 0.24; originFwd = 0.16
            length = isBeastForm ? 0.98 : 0.90
            startAngle = -0.10; endAngle = 0.04
            radius = 0.13

        case .kickUp:
            if isAirborne {
                // Jumping diving air-kick — angles downward into standing/crouching opponent instead of whiffing overhead!
                originY = 0.68; originFwd = 0.16
                length = isBeastForm ? 1.04 : 0.96
                startAngle = -0.22; endAngle = -0.64
                radius = 0.16
            } else {
                // Strict high roundhouse head kick — strikes standing heads while crouch cleanly ducks underneath!
                originY = 1.32; originFwd = 0.14
                length = isBeastForm ? 0.98 : 0.90
                startAngle = 0.08; endAngle = 0.54
                radius = 0.13
            }

        case .kick:
            originY = 0.96; originFwd = 0.16
            length = isBeastForm ? 0.96 : 0.88
            startAngle = -0.05; endAngle = 0.10
            radius = 0.14

        case .kickForward:
            originY = 1.00; originFwd = 0.18
            length = (attacker.hero == .wuYong || isBeastForm) ? 1.04 : 0.98
            startAngle = -0.06; endAngle = 0.12
            radius = 0.14

        case .kickBack:
            // High spinning disengage kick — crouchable when anticipated!
            originY = 1.30; originFwd = 0.14
            length = isBeastForm ? 0.98 : 0.90
            startAngle = 0.04; endAngle = 0.20
            radius = 0.13

        case .heavy:
            let chargedBonus: Double
            if attacker.hero == .wuYong {
                let chargeRatio = min(1.0, Double(max(0, chargeTicks)) / Double(DuelShogunState.heavyFullChargeTicks))
                chargedBonus = 0.34 + 0.48 * chargeRatio
            } else if attacker.hero == .ember {
                chargedBonus = 0.50   // Monkey King extendable Jingu Staff heavy slam
            } else if attacker.hero == .gale {
                chargedBonus = 0.56   // King of the Legion heavy greatsword thrust (exact FK reach!)
            } else {
                chargedBonus = 0.38
            }
            originY = 1.24; originFwd = 0.20
            length = baseLen + chargedBonus
            startAngle = 0.56; endAngle = -0.26
            radius = 0.17

        case .weaponForward:
            originY = 1.12; originFwd = 0.22
            if attacker.hero == .wuYong {
                length = baseLen + 0.42   // FK Odachi forward thrust
            } else if attacker.hero == .ember {
                length = baseLen + 0.54   // FK Jingu staff forward spin
            } else if attacker.hero == .gale {
                length = baseLen + 0.42   // FK Legion greatsword advancing cleave
            } else {
                length = baseLen + 0.30
            }
            startAngle = 0.05; endAngle = -0.10
            radius = 0.16

        case .weaponBack:
            originY = 1.10; originFwd = 0.20
            if attacker.hero == .gale {
                length = baseLen * 1.20
            } else if attacker.hero == .ember {
                length = baseLen * 1.18
            } else if attacker.hero == .wuYong {
                length = baseLen * 1.14
            } else {
                length = baseLen * 1.08
            }
            startAngle = 0.08; endAngle = -0.14
            radius = 0.16

        case .shogunFierceReprisal, .midnightRemoval:
            originY = 1.15; originFwd = 0.22
            length = baseLen + 0.36
            startAngle = 0.28; endAngle = -0.22
            radius = 0.16

        case .shogunDespotism:
            // Calibrated to actual Odachi tip reach (+2.09m) after telekinetic pull.
            originY = 1.18; originFwd = 0.22
            length = baseLen + 0.44
            startAngle = -0.18; endAngle = 0.44
            radius = 0.17

        case .inquisitorLightSpin:
            originY = 1.48; originFwd = 0.18
            length = baseLen + 0.24
            startAngle = 0.14; endAngle = -0.14
            radius = 0.15

        case .inquisitorLightUp:
            // Soaring upward/neutral fast anti-air holy cleave
            originY = 1.56; originFwd = 0.18
            length = baseLen + 0.12
            startAngle = -0.25; endAngle = 0.65
            radius = 0.13

        case .inquisitorLightForward:
            // Soaring full-arena holy lance thrust
            originY = 1.46; originFwd = 0.28
            length = baseLen + 0.36
            startAngle = 0.08; endAngle = -0.10
            radius = 0.14

        case .inquisitorLightDown:
            // Soaring downward Light slam — dives straight down to floor (hits grounded & knocked-down foes!)
            originY = 1.28; originFwd = 0.22
            length = baseLen + 0.26
            startAngle = -0.35; endAngle = -1.12
            radius = 0.16

        case .skill1:
            if attacker.hero == .wuYong {
                // Wu Yong Ruthless Kick (.skill1) matches .kickForward reach 1:1!
                originY = 1.00; originFwd = 0.18
                length = 1.18
                startAngle = -0.06; endAngle = 0.12
                radius = 0.14
            } else {
                originY = 1.12; originFwd = 0.18
                length = max(1.00, baseLen * 0.88)
                startAngle = 0.22; endAngle = -0.14
                radius = 0.14
            }

        case .skill2, .ultimate:
            originY = 1.10; originFwd = 0.20
            length = (attacker.hero == .liu && isBeastForm) ? (baseLen + 0.24) : (baseLen + 0.28)
            startAngle = 0.24; endAngle = -0.20
            radius = 0.17

        case .throwForward, .throwBack:
            // Close grapple grab reach
            originY = 1.08; originFwd = 0.14
            length = 0.88
            startAngle = 0.0; endAngle = 0.0
            radius = 0.16

        case .wakeupKick:
            // Low rising ankle sweep from knockdown recovery
            originY = 0.24; originFwd = 0.16
            length = 0.98
            startAngle = -0.18; endAngle = 0.14
            radius = 0.14

        case .rollForward, .rollBack, .dashForward, .dashBack:
            // Non-hitting evasive roll / footwork dash (active == 0)
            originY = 0.45; originFwd = 0.0
            length = 0.05
            startAngle = 0.0; endAngle = 0.0
            radius = 0.01

        case .emperorTransform:
            // Symmetric radial 2.66m Shadow Beast transformation shockwave centered on Emperor (±1.95m + 0.50m cap + 0.21m torso)
            originY = 1.05; originFwd = -1.95
            length = 3.90
            startAngle = 0.0; endAngle = 0.0
            radius = 0.50

        case .emperorBeastShadowJump:
            originY = 1.38; originFwd = 0.22
            length = 1.72
            startAngle = 0.25; endAngle = -0.75
            radius = 0.24

        case .legionShadowChain:
            // 18-link forged-iron 3D Shadow Chain extending in 1:1 lockstep with visual chain (4.35m cap; true crouch-duck height bottom 1.22m > 1.15m!).
            originY = 1.38; originFwd = 0.30
            let extendU = min(1.0, u / 0.55)
            length = 0.26 + 3.65 * extendU
            startAngle = 0.0; endAngle = 0.0
            radius = 0.16

        case .legionShadowForward:
            originY = 1.18; originFwd = 0.24
            length = baseLen + 0.40
            startAngle = 0.24; endAngle = -0.22
            radius = 0.17

        case .legionShadowDown:
            // Blade plunges vertically into stone, erupting a forward seismic shockwave (generous early cleave + ground wave!).
            if u < 0.35 {
                originY = 1.08; originFwd = 0.18
                length = 1.45
                startAngle = -0.38; endAngle = -1.18
                radius = 0.24
            } else {
                let waveU = min(1.0, (u - 0.35) / 0.55)
                originY = 0.34; originFwd = 0.12
                length = 0.65 + 1.55 * waveU
                startAngle = 0.0; endAngle = 0.0
                radius = 0.25
            }

        case .monkeyAscensionPlunge:
            // Descending Jingu staff plunge from Ascension perch — angles cleanly downward into standing/moving foes!
            originY = 0.95; originFwd = 0.16
            length = baseLen + 0.48
            startAngle = 0.05; endAngle = -0.82
            radius = 0.21

        case .monkeyHeavenlyPillar:
            // Giant Jingu Pillar overhead slam
            originY = 1.55; originFwd = 0.26
            length = baseLen + 0.64
            startAngle = 0.68; endAngle = -0.90
            radius = 0.24

        case .shogunShunGokuSatsu:
            // Wu Yong Phase-2 Ultimate: omni-directional criss-cross Odachi execution field after phantom pass-through behind foe
            originY = 1.08; originFwd = -0.26
            length = 2.95
            startAngle = 0.36; endAngle = -0.36
            radius = 0.38

        case .legionAbyssJudgement:
            // Xu Xiao Phase-2 Ultimate: colossal abyssal dark-lightning overhead greatsword execution cleave + fissure wave
            originY = 1.32; originFwd = 0.16
            length = baseLen + 1.05
            startAngle = 0.72; endAngle = -0.82
            radius = 0.34

        case .monkeySkyShatter:
            // Sun Deng Phase-2 Ultimate: colossal blazing Jingu Bang heaven-shattering slam + radial golden shockwave
            originY = 1.44; originFwd = 0.18
            length = baseLen + 1.12
            startAngle = 0.78; endAngle = -0.86
            radius = 0.36

        case .emperorVoidCataclysm:
            // Liu Quanwei Phase-2 Ultimate (compliant dark-fantasy Shadow Beast): dark-violet void rift barrage & detonation
            originY = 1.12; originFwd = 0.14
            length = 2.88
            startAngle = 0.26; endAngle = -0.34
            radius = 0.36

        case .jab, .cross, .finisher:
            originY = move == .finisher ? 1.04 : 1.02; originFwd = 0.20
            if attacker.hero == .wuYong {
                // Monotonic Odachi 3-hit combo progression (jab < cross < finisher) matching real 3D FK blade arc!
                length = baseLen * (move == .finisher ? 1.24 : move == .cross ? 1.18 : 1.14)
            } else if attacker.hero == .gale {
                // Legion King 2H Greatsword: matches full two-handed cleave reach without visual blade pass-through!
                length = baseLen * (move == .finisher ? 1.26 : move == .cross ? 1.20 : 1.16)
            } else if attacker.hero == .ember {
                // Monkey King extendable Jingu Staff combo reach (finisher swings full staff length!)
                length = baseLen * (move == .finisher ? 1.28 : move == .cross ? 1.18 : 1.12)
            } else {
                length = baseLen * (move == .finisher ? 1.16 : move == .cross ? 1.08 : 0.98)
            }
            startAngle = move == .finisher ? 0.08 : 0.02
            endAngle = move == .finisher ? -0.22 : -0.14
            radius = 0.16
        }

        let angle = startAngle + (endAngle - startAngle) * u
        let bx = fx + dir * originFwd
        let by = fy + originY
        let tx = bx + dir * cos(angle) * length
        let ty = max(0.06, by + sin(angle) * length)
        return DuelWeaponCapsule(
            a: .init(x: bx, y: by, z: 0),
            b: .init(x: tx, y: ty, z: 0),
            radius: radius
        )
    }

    /// Perform continuous swept 3D capsule intersection across the current simulation tick
    /// between `attacker`'s weapon/limb and `defender`'s anatomical hurt zones (Head, Torso, Legs).
    /// Returns the earliest / highest-priority zone hit (Head priority for high strikes!) and exact 3D point.
    public static func evaluateSweep(
        attacker: DuelGame.Fighter,
        defender: DuelGame.Fighter,
        move: DuelGame.Move,
        chargeTicks: Int,
        activeAge: Int,
        activeDuration: Int,
        isBeastForm: Bool = false
    ) -> Contact? {
        let span = Double(max(1, activeDuration))
        let t0 = Double(max(0, activeAge)) / span
        let t1 = Double(min(activeDuration, activeAge + 1)) / span

        // Reconstruct attacker's previous-tick position so fast lunges never tunnel past a moving opponent!
        var prevAttacker = attacker
        let fastLungingMove: Bool = {
            switch move {
            case .weaponForward, .heavy, .kickForward, .skill1, .skill2,
                 .legionShadowForward, .emperorBeastShadowJump, .monkeyAscensionPlunge,
                 .shogunFierceReprisal, .monkeyHeavenlyPillar,
                 .shogunShunGokuSatsu, .legionAbyssJudgement, .monkeySkyShatter, .emperorVoidCataclysm:
                return true
            default:
                return false
            }
        }()
        if attacker.velocityX != 0 || attacker.velocityY != 0 {
            prevAttacker.x = max(DuelGame.leftWall, min(DuelGame.rightWall, attacker.x - max(-220, min(220, attacker.velocityX))))
            prevAttacker.y = max(0, attacker.y - max(-220, min(220, attacker.velocityY)))
        } else if fastLungingMove && activeAge > 0 {
            prevAttacker.x = max(DuelGame.leftWall, min(DuelGame.rightWall, attacker.x - attacker.facing * 80))
        }

        let attackBefore = attackCapsule(for: prevAttacker, move: move, chargeTicks: chargeTicks, progress: t0, isBeastForm: isBeastForm)
        let attackAfter = attackCapsule(for: attacker, move: move, chargeTicks: chargeTicks, progress: t1, isBeastForm: isBeastForm)
        var prevDefender = defender
        if defender.velocityX != 0 || defender.velocityY != 0 {
            prevDefender.x = max(DuelGame.leftWall, min(DuelGame.rightWall, defender.x - max(-220, min(220, defender.velocityX))))
            prevDefender.y = max(0, defender.y - max(-220, min(220, defender.velocityY)))
        }
        let hurtZonesBefore = hurtCapsules(for: prevDefender)
        let hurtZonesAfter = hurtCapsules(for: defender)

        var best: Contact?
        for idx in hurtZonesAfter.indices {
            let (zone, hurt) = hurtZonesAfter[idx]
            let hurtPrev = hurtZonesBefore[idx].capsule
            guard let hit = DuelWeaponCapsule.swept(
                attackBefore: attackBefore, attackAfter: attackAfter,
                hurtBefore: hurtPrev, hurtAfter: hurt
            ) else { continue }
            // Anchor impact contact on the blade-facing armor surface instead of buried at defender's spine center.
            let surfaceShiftX = -Double(attacker.facing) * hurt.radius * 0.72
            let candidate = Contact(
                zone: zone,
                pointX: Int(((hit.point.x + surfaceShiftX) * 1000.0).rounded()),
                pointY: Int((hit.point.y * 1000.0).rounded()),
                pointZ: Int((hit.point.z * 1000.0).rounded()),
                time: hit.time
            )
            if let existing = best {
                // Prioritize Head hit when both head and torso overlap within the same swept tick,
                // otherwise pick the earliest physical contact along the blade sweep!
                if candidate.zone == .high && existing.zone != .high && candidate.time <= existing.time + 0.35 {
                    best = candidate
                } else if existing.zone != .high && candidate.time < existing.time {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best
    }

    /// Detect authentic SF4 weapon-vs-weapon blade clash when both fighters swing active melee weapons
    /// through the same 3D space on the same tick.
    public static func evaluateBladeClash(
        first: DuelGame.Fighter, firstMove: DuelGame.Move, firstCharge: Int, firstAge: Int, firstActive: Int, firstIsBeast: Bool = false,
        second: DuelGame.Fighter, secondMove: DuelGame.Move, secondCharge: Int, secondAge: Int, secondActive: Int, secondIsBeast: Bool = false
    ) -> (pointX: Int, pointY: Int)? {
        let s1 = Double(max(1, firstActive)), s2 = Double(max(1, secondActive))
        let a0 = attackCapsule(for: first, move: firstMove, chargeTicks: firstCharge, progress: Double(max(0, firstAge)) / s1, isBeastForm: firstIsBeast)
        let a1 = attackCapsule(for: first, move: firstMove, chargeTicks: firstCharge, progress: Double(min(firstActive, firstAge + 1)) / s1, isBeastForm: firstIsBeast)
        let b0 = attackCapsule(for: second, move: secondMove, chargeTicks: secondCharge, progress: Double(max(0, secondAge)) / s2, isBeastForm: secondIsBeast)
        let b1 = attackCapsule(for: second, move: secondMove, chargeTicks: secondCharge, progress: Double(min(secondActive, secondAge + 1)) / s2, isBeastForm: secondIsBeast)
        guard let hit = DuelWeaponCapsule.swept(attackBefore: a0, attackAfter: a1, hurtBefore: b0, hurtAfter: b1) else {
            return nil
        }
        return (Int((hit.point.x * 1000.0).rounded()), Int((hit.point.y * 1000.0).rounded()))
    }
}
