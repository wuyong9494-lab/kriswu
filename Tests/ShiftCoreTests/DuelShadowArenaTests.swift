import XCTest
@testable import ShiftCore

final class DuelShadowArenaTests: XCTestCase {
    private func closeArena(_ hero: DuelGame.Hero = .wuYong, opponent: DuelGame.Hero = .ember,
                            seed: UInt64 = 20261121) -> DuelGame {
        var game = DuelGame(hero: hero, seed: seed, opponentHero: opponent, ruleset: .shadowArena)
        for _ in 0..<24 {
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        return game
    }

    func testShadowArenaHeroHealthPoolsAreDifferentiated() {
        let emperorVsMonkey = DuelGame(hero: .liu, opponentHero: .ember, ruleset: .shadowArena)
        XCTAssertEqual(emperorVsMonkey.fighters[0].health, 5000)
        XCTAssertEqual(emperorVsMonkey.maximumHealth(0), 5000)
        XCTAssertEqual(emperorVsMonkey.fighters[1].health, 5100)
        XCTAssertEqual(emperorVsMonkey.maximumHealth(1), 5100)

        let shogunVsLegion = DuelGame(hero: .wuYong, opponentHero: .gale, ruleset: .shadowArena)
        XCTAssertEqual(shogunVsLegion.fighters[0].health, 5400)
        XCTAssertEqual(shogunVsLegion.fighters[1].health, 5800)
        XCTAssertEqual(shogunVsLegion.remainingTicks, 99 * 60)
    }

    func testNeutralStandingAutomaticallyBlocksFrontalStrikesWithChipDamage() {
        var game = closeArena(.wuYong, opponent: .ember)
        let startHP = game.fighters[1].health
        // Opponent sends .neutral (standing completely still — NO manual guard button!)
        game.step(.init(weaponCommand: .weapon), opponent: .neutral)
        var sawBlock = false
        var chipDealt = 0
        for _ in 0..<40 {
            game.step(.neutral, opponent: .neutral)
            if game.events.contains(.blocked(defender: 1)) { sawBlock = true }
            for e in game.events {
                if case .chipDamage(attacker: 0, let dmg) = e { chipDealt += dmg }
            }
        }
        XCTAssertTrue(sawBlock, "Standing still (.neutral) must automatically block frontal attacks in Shadow Arena")
        XCTAssertGreaterThan(chipDealt, 0, "Blocked attacks in Shadow Arena must deal authentic chip damage")
        XCTAssertEqual(game.fighters[1].health, startHP - chipDealt)
        XCTAssertEqual(game.landedHits[0], 0, "Blocked strike counts as chip, not clean unblocked hit")
    }

    func testBackWalkMaintainsAutoBlockWhileMovingBackwardAndForwardWalkOpensGuard() {
        var game = closeArena(.wuYong, opponent: .ember)
        let xBeforeBack = game.fighters[1].x
        // Opponent walks backward (+1 since facing == -1) while taking attack
        game.step(.init(weaponCommand: .weapon), opponent: .init(move: 1))
        var blocked = false
        for _ in 0..<25 {
            game.step(.neutral, opponent: .init(move: 1))
            if game.events.contains(.blocked(defender: 1)) { blocked = true }
        }
        XCTAssertTrue(blocked, "Walking backward must preserve auto-block")
        XCTAssertGreaterThan(game.fighters[1].x, xBeforeBack, "Defensive back-walk must still move backward")

        // Walking forward drops auto-block and takes full unblocked hit!
        var openGame = closeArena(.wuYong, opponent: .ember)
        let openStartHP = openGame.fighters[1].health
        openGame.step(.init(weaponCommand: .weapon), opponent: .init(move: -1))
        var fullHit = 0
        for _ in 0..<30 {
            openGame.step(.neutral, opponent: .init(move: -1))
            for e in openGame.events {
                if case .hit(attacker: 0, let dmg) = e { fullHit += dmg }
            }
        }
        XCTAssertGreaterThan(fullHit, 100, "Walking forward must drop auto-block and take full unblocked damage")
        XCTAssertEqual(openGame.fighters[1].health, openStartHP - fullHit)
    }

    func testCloseRangeForwardAndBackThrowBypassAutoBlockAndBackThrowSwitchesSides() {
        // Bring fighters into close throw range (<= 860mm)
        var fwd = DuelGame(hero: .liu, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<35 { fwd.step(.init(move: 1), opponent: .init(move: -1)) }
        XCTAssertLessThanOrEqual(abs(fwd.fighters[1].x - fwd.fighters[0].x), DuelGame.throwMaxDistance)
        let hpBefore = fwd.fighters[1].health
        // Opponent stands completely still (auto-blocking!) — forward + weapon executes Throw!
        fwd.step(.init(move: 1, weaponCommand: .weaponForward), opponent: .neutral)
        var sawForwardThrow = false
        for _ in 0..<35 {
            fwd.step(.neutral, opponent: .neutral)
            if fwd.events.contains(where: { if case .throwHit(attacker: 0, _, backThrow: false) = $0 { return true }; return false }) {
                sawForwardThrow = true
            }
        }
        XCTAssertTrue(sawForwardThrow, "Close forward+weapon must execute throw bypassing passive auto-block")
        XCTAssertLessThan(fwd.fighters[1].health, hpBefore - 200)
        XCTAssertGreaterThan(fwd.fighters[1].knockdown, 0)

        // Back throw switches sides!
        var back = DuelGame(hero: .wuYong, opponentHero: .gale, ruleset: .shadowArena)
        for _ in 0..<35 { back.step(.init(move: 1), opponent: .init(move: -1)) }
        let attXBefore = back.fighters[0].x
        back.step(.init(move: -1, weaponCommand: .weaponBack), opponent: .neutral)
        var sawBackThrow = false
        for _ in 0..<35 {
            back.step(.neutral, opponent: .neutral)
            if back.events.contains(where: { if case .throwHit(attacker: 0, _, backThrow: true) = $0 { return true }; return false }) {
                sawBackThrow = true
            }
        }
        XCTAssertTrue(sawBackThrow, "Close back+weapon must execute over-the-shoulder back throw")
        XCTAssertLessThan(back.fighters[1].x, attXBefore, "Back throw must toss opponent behind the attacker")
    }

    func testHighWeaponUpTriggersHeadHitBonusAndLaunch() {
        var game = closeArena(.gale, opponent: .ember)
        // Opponent walks forward so hit lands clean (not auto-blocked)
        game.step(.init(weaponCommand: .weaponUp), opponent: .init(move: -1))
        var sawHeadHit = false
        var launched = false
        for _ in 0..<35 {
            game.step(.neutral, opponent: .init(move: -1))
            if game.events.contains(where: { if case .headHit(attacker: 0, _) = $0 { return true }; return false }) {
                sawHeadHit = true
            }
            if game.fighters[1].y > 0 { launched = true }
        }
        XCTAssertTrue(sawHeadHit, "weaponUp striking standing opponent must trigger Head Hit (+25%)")
        XCTAssertTrue(launched, "weaponUp should lift target cleanly")
    }

    func testDuelWeaponInputDrivesAllFourHeroesIncludingAutoBlockAndDirectionalSkills() {
        // 1. Wu Yong (Shogun): forward + kick -> Ruthless Advance; ranged -> Retinue strike
        var input = DuelWeaponInput()
        var game = closeArena(.wuYong, opponent: .ember)

        input.direction(x: 1, y: 0)
        input.press(.kick)
        let kickStep = input.consume(facing: game.fighters[0].facing, airborne: false)
        XCTAssertEqual(kickStep.weaponCommand, .kickForward)
        game.step(kickStep, opponent: .init(move: -1))
        XCTAssertEqual(game.fighters[0].attack?.move, .kickForward)
        input.release(.kick)
        input.direction(x: 0, y: 0)

        input.press(.ranged)
        let rangedStep = input.consume(facing: game.fighters[0].facing, airborne: false)
        XCTAssertEqual(rangedStep.weaponCommand, .ranged)
        game.step(rangedStep, opponent: .init(move: -1))
        XCTAssertEqual(game.shogunState(0)?.companionPhase, .windup)
        input.release(.ranged)

        // 2. Liu Quanwei (Emperor): .ranged throws Shadow Dart
        var empGame = DuelGame(hero: .liu, opponentHero: .ember, ruleset: .shadowArena)
        empGame.step(.init(weaponCommand: .ranged), opponent: .init(move: -1))
        XCTAssertEqual(empGame.fighters[0].attack?.move, .skill1)

        // 3. Xu Xiao (King of the Legion): .ranged casts 3D Shadow Chain
        var lkGame = DuelGame(hero: .gale, opponentHero: .ember, ruleset: .shadowArena)
        lkGame.step(.init(weaponCommand: .ranged), opponent: .init(move: -1))
        XCTAssertEqual(lkGame.fighters[0].attack?.move, .legionShadowChain)

        // 4. Sun Deng (Monkey King): .ranged climbs onto Ascension Pillar
        var mkGame = DuelGame(hero: .ember, opponentHero: .liu, ruleset: .shadowArena)
        mkGame.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertTrue(mkGame.monkeyKingState(0)?.isPerchedOnPillar == true)
        XCTAssertEqual(mkGame.fighters[0].y, DuelMonkeyKingState.ascensionPerchHeightMM)
    }

    func testShadowArenaSeededReplayIsBitwiseDeterministic() throws {
        for hero in DuelGame.Hero.allCases {
            var a = DuelGame(hero: hero, difficulty: .challenging, seed: 4242, ruleset: .shadowArena)
            var b = a
            let commands: [DuelWeaponCommand?] = [nil, .weapon, .weaponForward, .weaponUp, .weaponDown, .kick, .ranged, .shadow]
            for tick in 0..<400 {
                let cmd = tick % 19 == 0 ? commands[(tick / 19) % commands.count] : nil
                let inp = DuelGame.Input(move: tick % 80 < 45 ? 1 : (tick % 80 < 65 ? 0 : -1), weaponCommand: cmd)
                a.step(inp); b.step(inp)
                XCTAssertEqual(try DuelReplayStateEncoding.encode(a), try DuelReplayStateEncoding.encode(b))
            }
        }
    }

    func testWeaponCapsuleSweepAllowsJumpingOverLowSweepsAndRecordsLowHitZone() {
        // 1. Grounded opponent gets swept in the Legs zone (.low) by weaponDown
        var grounded = DuelGame(hero: .wuYong, seed: 11, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<26 { grounded.step(.init(move: 1), opponent: .init(move: -1)) }
        grounded.step(.init(weaponCommand: .weaponDown), opponent: .init(move: -1))
        var lowConnected = false
        for _ in 0..<24 {
            grounded.step(.neutral, opponent: .init(move: -1))
            if grounded.landedHits[0] > 0 { lowConnected = true; break }
        }
        XCTAssertTrue(lowConnected, "Low sweep should hit grounded opponent's Legs hurt capsule")
        XCTAssertEqual(grounded.fighters[1].lastHitZone, .low, "Low sweep must record .low hitZone for knee-buckle reaction")
        XCTAssertLessThan(grounded.fighters[1].lastContactY, 650, "Low sweep contact point should be near leg height")

        // 2. Jumping opponent cleanly vaults OVER kickDown capsule sweep!
        var jumping = DuelGame(hero: .liu, seed: 12, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<26 { jumping.step(.init(move: 1), opponent: .init(move: -1)) }
        jumping.step(.init(weaponCommand: .kickDown), opponent: .init(taps: .jump))
        for _ in 0..<18 {
            jumping.step(.neutral, opponent: .neutral)
        }
        XCTAssertEqual(jumping.landedHits[0], 0, "Jumping opponent must cleanly clear low kickDown capsule sweep!")
    }

    func testWeaponCapsuleSweepHeroReachMatchesPhysicalBladeLength() {
        // Xu Xiao's Legion Greatsword (1.26m) cleanly reaches from ~1.58m away, whereas Liu's shorter gauntlets (0.96m) whiff!
        var xu = DuelGame(hero: .gale, seed: 21, opponentHero: .wuYong, ruleset: .shadowArena)
        var liu = DuelGame(hero: .liu, seed: 21, opponentHero: .wuYong, ruleset: .shadowArena)
        while abs(xu.fighters[1].x - xu.fighters[0].x) > 1620 {
            xu.step(.init(move: 1), opponent: .neutral)
        }
        while abs(liu.fighters[1].x - liu.fighters[0].x) > 1620 {
            liu.step(.init(move: 1), opponent: .neutral)
        }
        let xuDist = abs(xu.fighters[1].x - xu.fighters[0].x)
        let liuDist = abs(liu.fighters[1].x - liu.fighters[0].x)
        XCTAssertLessThanOrEqual(abs(xuDist - liuDist), 120)

        xu.step(.init(weaponCommand: .weapon), opponent: .neutral)
        liu.step(.init(weaponCommand: .weapon), opponent: .neutral)
        for _ in 0..<24 {
            xu.step(.neutral, opponent: .neutral)
            liu.step(.neutral, opponent: .neutral)
        }
        XCTAssertLessThan(xu.fighters[1].health, xu.maximumHealth(1), "Xu Xiao's 1.26m Greatsword capsule must reach at ~1.6m range")
        XCTAssertEqual(liu.fighters[1].health, liu.maximumHealth(1), "Liu's shorter 0.96m gauntlets must whiff at Greatsword max range")
        XCTAssertEqual(liu.landedHits[0], 0)
    }

    func testOriginalAudioPCMSynthesizesAllCombatAndHeroWeaponCuesDeterministically() {
        XCTAssertEqual(DuelOriginalAudioPCM.Cue.allCases.count, 36)
        for cue in DuelOriginalAudioPCM.Cue.allCases {
            let a = DuelOriginalAudioPCM.samples(for: cue)
            let b = DuelOriginalAudioPCM.samples(for: cue)
            XCTAssertGreaterThan(a.count, 1500, "Cue \(cue) should have audible duration")
            XCTAssertEqual(a, b, "Procedural PCM for \(cue) must be deterministic")
            XCTAssertTrue(a.allSatisfy { $0.isFinite && abs($0) <= 0.96 }, "Cue \(cue) must stay finite and non-clipping")
            let rms = sqrt(a.reduce(0.0) { $0 + Double($1 * $1) } / Double(a.count))
            XCTAssertGreaterThan(rms, 0.01, "Cue \(cue) must not be silent")
        }
    }

    func testDedicatedRangedCooldownsAndSignatureAbilitiesWorkWithoutEnergyGate() {
        // 1. Emperor Shadow Dart: fires .emperorShadowDart projectile, connects, enters rangedCooldown
        var emp = DuelGame(hero: .liu, seed: 31, opponentHero: .wuYong, ruleset: .shadowArena)
        XCTAssertTrue(emp.emperorState(0)?.canCastRanged == true)
        emp.step(.init(weaponCommand: .ranged), opponent: .init(move: -1))
        var sawDart = false
        var dartHit = false
        for _ in 0..<60 {
            emp.step(.neutral, opponent: .init(move: -1))
            if emp.projectiles.contains(where: { $0.kind == .emperorShadowDart }) { sawDart = true }
            if emp.landedHits[0] > 0 { dartHit = true }
        }
        XCTAssertTrue(sawDart, "Emperor .ranged must spawn .emperorShadowDart projectile")
        XCTAssertTrue(dartHit, "Emperor Shadow Dart must connect against advancing opponent")
        XCTAssertGreaterThan(emp.emperorState(0)?.rangedCooldown ?? 0, 100)

        // 2. King of the Legion 3D Shadow Chain: snags within 4.35m, pulls closer (-1.066m), lifts (velocityY=175)!
        var lk = DuelGame(hero: .gale, seed: 32, opponentHero: .wuYong, ruleset: .shadowArena)
        XCTAssertTrue(lk.legionKingState(0)?.canCastChain == true)
        let foeXBefore = lk.fighters[1].x
        lk.step(.init(weaponCommand: .ranged), opponent: .init(move: -1))
        XCTAssertEqual(lk.fighters[0].attack?.move, .legionShadowChain)
        var sawSnag = false
        var lifted = false
        for _ in 0..<45 {
            lk.step(.neutral, opponent: .init(move: -1))
            if lk.events.contains(where: { if case .legionChainSnag(attacker: 0, _) = $0 { return true }; return false }) {
                sawSnag = true
            }
            if lk.fighters[1].y > 0 || lk.fighters[1].velocityY > 0 { lifted = true }
        }
        XCTAssertTrue(sawSnag, "Legion King Shadow Chain must snag opponent within 4.35m")
        XCTAssertTrue(lifted, "Legion King Shadow Chain snag must lift victim vertically")
        XCTAssertLessThan(lk.fighters[1].x, foeXBefore - 600, "Legion King Shadow Chain must yank opponent toward Xu Xiao")
        XCTAssertGreaterThan(lk.legionKingState(0)?.chainCooldown ?? 0, 120)

        // 3. Monkey King Ascension Perch: climbs onto 3D pillar at Y=2120mm without energy gate
        var mk = DuelGame(hero: .ember, seed: 33, opponentHero: .liu, ruleset: .shadowArena)
        XCTAssertTrue(mk.monkeyKingState(0)?.canEnterAscension == true)
        mk.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertTrue(mk.events.contains(.monkeyAscensionPerch(fighter: 0)))
        XCTAssertTrue(mk.monkeyKingState(0)?.isPerchedOnPillar == true)
        XCTAssertEqual(mk.fighters[0].y, DuelMonkeyKingState.ascensionPerchHeightMM)
        XCTAssertGreaterThan(mk.monkeyKingState(0)?.pillarShowTicks ?? 0, 100)
    }

    func testShogunCalibratedOrdinaryHeavyVsChargedHeavyAndDirectionalShadow() {
        // 1. NO AFK passive shadow charging in shadowArena
        var idleShogun = DuelGame(hero: .wuYong, seed: 41, opponentHero: .gale, ruleset: .shadowArena)
        for _ in 0..<60 { idleShogun.step(.neutral, opponent: .neutral) }
        XCTAssertEqual(idleShogun.shogunState(0)?.shadowEnergy, 0, "Shogun must NOT passively charge shadow while AFK")

        // 2. Phase 1 calibration: uncharged ordinary .heavy is BLOCKED by standing auto-block (does NOT guard-break!)
        var uncharged = closeArena(.wuYong, opponent: .gale, seed: 42)
        uncharged.step(.init(weaponCommand: .heavy), opponent: .neutral)
        var sawBlocked = false
        var sawGuardBreak = false
        for _ in 0..<40 {
            uncharged.step(.neutral, opponent: .neutral)
            if uncharged.events.contains(.blocked(defender: 1)) { sawBlocked = true }
            if uncharged.events.contains(.guardBreak(defender: 1)) { sawGuardBreak = true }
        }
        XCTAssertTrue(sawBlocked, "Calibrated ordinary Shogun heavy must be blockable by standing guard")
        XCTAssertFalse(sawGuardBreak, "Uncharged Shogun heavy must NOT guard-break standing auto-block")

        // 3. Build Shogun Shadow Form via Odachi combos -> test directional Shadow (Back=Despotism, Forward=Fierce Reprisal)
        var shogun = closeArena(.wuYong, opponent: .gale, seed: 43)
        var sawShadowForm = false
        for _ in 0..<480 {
            let gap = abs(shogun.fighters[1].x - shogun.fighters[0].x)
            let cmd: DuelWeaponCommand? = (gap < 1300 && shogun.fighters[0].attack == nil &&
                shogun.fighters[1].knockdown == 0 && shogun.fighters[1].invulnerable == 0) ? .weapon : nil
            shogun.step(.init(move: 1, weaponCommand: cmd), opponent: .init(move: -1))
            if shogun.events.contains(.shogunShadowForm(fighter: 0)) {
                sawShadowForm = true
                break
            }
        }
        XCTAssertTrue(sawShadowForm, "Shogun must reach Shadow Form through combat hits")

        var backBranch = shogun
        while backBranch.fighters[0].attack != nil || backBranch.fighters[0].stun > 0 {
            backBranch.step(.neutral, opponent: .neutral)
        }
        backBranch.step(.init(move: -backBranch.fighters[0].facing, weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(backBranch.fighters[0].attack?.move, .shogunDespotism, "Back + Shadow must trigger Despotism")

        var fwdBranch = shogun
        while fwdBranch.fighters[0].attack != nil || fwdBranch.fighters[0].stun > 0 {
            fwdBranch.step(.neutral, opponent: .neutral)
        }
        fwdBranch.step(.init(move: fwdBranch.fighters[0].facing, weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(fwdBranch.fighters[0].attack?.move, .shogunFierceReprisal, "Forward + Shadow must trigger Fierce Reprisal")
    }

    func testTakingDamageChargesAllNonShogunHeroesAndAirborneAttacks() {
        for defenderHero in [DuelGame.Hero.gale, .liu, .ember] {
            var g = closeArena(.wuYong, opponent: defenderHero, seed: 51)
            g.step(.init(weaponCommand: .weapon), opponent: .init(move: -1))
            for _ in 0..<30 { g.step(.neutral, opponent: .init(move: -1)) }
            XCTAssertGreaterThan(g.landedHits[0], 0)
            switch defenderHero {
            case .gale: XCTAssertGreaterThan(g.legionKingState(1)?.shadowEnergy ?? 0, 0)
            case .liu: XCTAssertGreaterThan(g.emperorState(1)?.shadowEnergy ?? 0, 0)
            case .ember: XCTAssertGreaterThan(g.monkeyKingState(1)?.shadowEnergy ?? 0, 0)
            case .wuYong: break
            }
        }

        // Airborne jump-kick executes .kickUp mid-air
        var air = DuelGame(hero: .wuYong, seed: 53, opponentHero: .ember, ruleset: .shadowArena)
        air.step(.init(taps: .jump), opponent: .neutral)
        for _ in 0..<4 { air.step(.neutral, opponent: .neutral) }
        XCTAssertGreaterThan(air.fighters[0].y, 0)
        air.step(.init(weaponCommand: .kick), opponent: .neutral)
        XCTAssertEqual(air.fighters[0].attack?.move, .kickUp, "Airborne kick in shadowArena must execute jump-kick (.kickUp)")
    }

    func testWakeupLowKickAndCombatRecoveryRollFollowSF4Rules() {
        // 1. Standing forward roll crosses through close opponent with startup invulnerability
        var rollGame = closeArena(.ember, opponent: .wuYong, seed: 61)
        let startX = rollGame.fighters[0].x
        let foeX = rollGame.fighters[1].x
        rollGame.step(.init(move: 1, vertical: -1), opponent: .neutral)
        XCTAssertEqual(rollGame.fighters[0].attack?.move, .rollForward, "Down+Forward must trigger SF4 forward combat roll")
        XCTAssertGreaterThan(rollGame.fighters[0].invulnerable, 0, "Combat roll must grant early invulnerability frames")
        var sawWhiff = false
        for _ in 0..<24 {
            rollGame.step(.neutral, opponent: .neutral)
            if rollGame.events.contains(where: { if case .whiff(attacker: 0) = $0 { return true }; return false }) {
                sawWhiff = true
            }
        }
        XCTAssertFalse(sawWhiff, "Combat roll must never emit a missed-attack whiff event")
        XCTAssertGreaterThan(rollGame.fighters[0].x, foeX, "Forward roll in close range must cross up past the opponent")
        XCTAssertGreaterThan(rollGame.fighters[0].x - startX, 1200, "Forward roll must travel cleanly across the floor")

        // 2. Wake-up Low Kick from knockdown cancels knockdown, grants startup invulnerability, and hits low!
        var wk = closeArena(.wuYong, opponent: .liu, seed: 62)
        wk.step(.init(move: 1), opponent: .init(weaponCommand: .kickDown))
        var knockedDown = false
        for _ in 0..<62 {
            wk.step(.init(move: 1), opponent: .neutral)
            if wk.fighters[0].knockdown > 0 && wk.fighters[0].knockdown <= 22 {
                knockedDown = true
                break
            }
        }
        XCTAssertTrue(knockedDown, "Liu's kickDown should knock Wu Yong down into the wakeup window")
        wk.step(.init(weaponCommand: .kick), opponent: .init(move: -1))
        XCTAssertEqual(wk.fighters[0].knockdown, 0, "Wake-up Kick must cancel remaining knockdown")
        XCTAssertEqual(wk.fighters[0].attack?.move, .wakeupKick, "Kick during knockdown wakeup window must start .wakeupKick")
        XCTAssertGreaterThanOrEqual(wk.fighters[0].invulnerable, 7, "Wake-up Kick must grant startup invulnerability")
        let foeHPBefore = wk.fighters[1].health
        for _ in 0..<30 {
            wk.step(.neutral, opponent: .init(move: -1))
        }
        XCTAssertLessThan(wk.fighters[1].health, foeHPBefore, "Wake-up Low Kick must connect against an advancing opponent")
        XCTAssertEqual(wk.fighters[1].lastHitZone, .low, "Wake-up Low Kick must register as a low sweep hit")
    }

    func testVelocitySlidingKnockbackAndCornerWallSplatBounceIntoJuggle() {
        var slide = closeArena(.wuYong, opponent: .ember, seed: 71)
        slide.step(.init(weaponCommand: .heavy), opponent: .init(move: -1))
        var hitTickX = 0
        var velocityAtHit = 0
        var sawHit = false
        for _ in 0..<40 {
            slide.step(.neutral, opponent: .init(move: -1))
            if slide.landedHits[0] > 0 && !sawHit {
                sawHit = true
                hitTickX = slide.fighters[1].x
                velocityAtHit = slide.fighters[1].velocityX
                XCTAssertGreaterThan(slide.hitStop, 0, "Heavy hit must trigger hit-stop freeze frames")
                XCTAssertGreaterThan(velocityAtHit, 40, "Shadow Arena hit must impart positive sliding velocityX")
                break
            }
        }
        XCTAssertTrue(sawHit)
        while slide.hitStop > 0 {
            slide.step(.neutral, opponent: .neutral)
            XCTAssertEqual(slide.fighters[1].x, hitTickX, "Victim must not slide before hitStop releases")
        }
        var slidePositions: [Int] = [hitTickX]
        for _ in 0..<14 {
            slide.step(.neutral, opponent: .neutral)
            slidePositions.append(slide.fighters[1].x)
        }
        XCTAssertGreaterThan(slidePositions.last ?? 0, hitTickX + 180, "Victim must smoothly slide backward across floor after hitStop")
        XCTAssertGreaterThan(slidePositions[2], hitTickX, "Slide begins immediately after hitStop ends")
        XCTAssertLessThan(slidePositions[2], slidePositions.last ?? 0, "Slide must span multiple ticks, not teleport in 1 tick")

        // Corner Wall-Splat
        var wall = DuelGame(hero: .wuYong, seed: 72, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<85 {
            wall.step(.init(move: 1), opponent: .init(move: 1))
        }
        XCTAssertGreaterThan(wall.fighters[1].x, DuelGame.rightWall - 500)
        for _ in 0..<30 where abs(wall.fighters[1].x - wall.fighters[0].x) > 1250 {
            wall.step(.init(move: 1), opponent: .neutral)
        }
        wall.step(.init(weaponCommand: .heavy), opponent: .init(move: -1))
        var sawWallSplat = false
        var bouncedInward = false
        var launchedOnSplat = false
        for _ in 0..<60 {
            wall.step(.neutral, opponent: .init(move: -1))
            if wall.events.contains(.wallSplat(defender: 1)) {
                sawWallSplat = true
                bouncedInward = wall.fighters[1].velocityX < 0
                launchedOnSplat = wall.fighters[1].y > 0 && wall.fighters[1].velocityY >= 100
                break
            }
        }
        XCTAssertTrue(sawWallSplat, "High-velocity corner knockback must trigger SF4 Wall-Splat")
        XCTAssertTrue(bouncedInward, "Wall-Splat must bounce defender inward off the wall")
        XCTAssertTrue(launchedOnSplat, "Wall-Splat must launch defender into juggle window")
    }

    func testShogunChargedHeavyAndDoubleTapDashThroughDuelWeaponInput() {
        var input = DuelWeaponInput()
        var game = DuelGame(hero: .wuYong, seed: 81, opponentHero: .liu, ruleset: .shadowArena)
        let xStart = game.fighters[0].x
        input.direction(x: 1, y: 0)
        _ = input.consume(facing: 1, airborne: false)
        input.direction(x: 0, y: 0)
        _ = input.consume(facing: 1, airborne: false)
        input.direction(x: 1, y: 0)
        let dashStep = input.consume(facing: 1, airborne: false)
        XCTAssertEqual(dashStep.dashDirection, 1, "Double-tap forward must emit dashDirection = +1")
        game.step(dashStep, opponent: .neutral)
        XCTAssertEqual(game.fighters[0].attack?.move, .dashForward)
        for _ in 0..<8 { game.step(.neutral, opponent: .neutral) }
        XCTAssertGreaterThan(game.fighters[0].x - xStart, 700, "Forward dash must cover burst distance")
        game.step(.init(weaponCommand: .weapon), opponent: .neutral)
        XCTAssertEqual(game.fighters[0].attack?.move, .jab, "dashForward must be attack-cancelable after age 4")
        while game.fighters[0].attack != nil { game.step(.neutral, opponent: .neutral) }

        input.cancelAll()
        input.direction(x: -1, y: 0)
        _ = input.consume(facing: 1, airborne: false)
        input.direction(x: 0, y: 0)
        _ = input.consume(facing: 1, airborne: false)
        input.direction(x: -1, y: 0)
        let backDashStep = input.consume(facing: 1, airborne: false)
        XCTAssertEqual(backDashStep.dashDirection, -1, "Double-tap back must emit dashDirection = -1")
        game.step(backDashStep, opponent: .neutral)
        XCTAssertEqual(game.fighters[0].attack?.move, .dashBack)
        XCTAssertGreaterThan(game.fighters[0].invulnerable, 0, "Back-hop must grant startup invulnerability frames")

        // Shogun Charged Heavy through DuelWeaponInput.heavyHeld pass-through shatters guard!
        var chargeInput = DuelWeaponInput()
        var chargeGame = closeArena(.wuYong, opponent: .ember, seed: 82)
        chargeInput.press(.weapon)
        var enteredCharge = false
        var peakChargeTicks = 0
        for _ in 0..<(DuelShogunState.heavyFullChargeTicks + 4) {
            let stepInput = chargeInput.consume(facing: chargeGame.fighters[0].facing, airborne: false)
            XCTAssertTrue(stepInput.heavyHeld, "Holding weapon button must keep heavyHeld == true")
            chargeGame.step(stepInput, opponent: .neutral)
            let ticks = chargeGame.shogunState(0)?.heavyChargeTicks ?? 0
            if ticks > 0 { enteredCharge = true; peakChargeTicks = max(peakChargeTicks, ticks) }
        }
        XCTAssertTrue(enteredCharge, "Holding weapon past longPressTicks must enter Shogun heavy charge stance")
        XCTAssertGreaterThanOrEqual(peakChargeTicks, DuelShogunState.heavyFullChargeTicks)
        chargeInput.release(.weapon)
        let releaseStep = chargeInput.consume(facing: chargeGame.fighters[0].facing, airborne: false)
        XCTAssertFalse(releaseStep.heavyHeld)
        chargeGame.step(releaseStep, opponent: .neutral)
        XCTAssertEqual(chargeGame.fighters[0].attack?.move, .heavy)
        XCTAssertGreaterThan(chargeGame.fighters[0].attack?.chargeTicks ?? 0, DuelWeaponInput.longPressTicks)
        var brokeGuard = false
        for _ in 0..<35 {
            chargeGame.step(.neutral, opponent: .neutral)
            if chargeGame.events.contains(.guardBreak(defender: 1)) { brokeGuard = true }
        }
        XCTAssertTrue(brokeGuard, "Fully charged Shogun Iaido Heavy must shatter standing auto-block")
    }

    func testCounterHitBladeClashJuggleAndMultiHitWeaponStrings() {
        // 1. Counter-Hit
        var chGame = closeArena(.ember, opponent: .wuYong, seed: 91)
        chGame.step(.init(weaponCommand: .weapon), opponent: .init(weaponCommand: .heavy))
        var sawCounterHit = false
        for _ in 0..<25 {
            chGame.step(.neutral, opponent: .neutral)
            if chGame.events.contains(where: { if case .counterHit(attacker: 0, _) = $0 { return true }; return false }) {
                sawCounterHit = true
                break
            }
        }
        XCTAssertTrue(sawCounterHit, "Fast jab interrupting slow heavy startup must trigger .counterHit")

        // 2. Blade Clash
        var clashGame = closeArena(.wuYong, opponent: .wuYong, seed: 92)
        clashGame.step(.init(weaponCommand: .weapon), opponent: .init(weaponCommand: .weapon))
        var sawClash = false
        for _ in 0..<20 {
            clashGame.step(.neutral, opponent: .neutral)
            if clashGame.events.contains(where: { if case .bladeClash = $0 { return true }; return false }) {
                sawClash = true
                XCTAssertNil(clashGame.fighters[0].attack)
                XCTAssertNil(clashGame.fighters[1].attack)
                XCTAssertGreaterThanOrEqual(clashGame.hitStop, 10)
                XCTAssertLessThan(clashGame.fighters[0].velocityX, 0)
                XCTAssertGreaterThan(clashGame.fighters[1].velocityX, 0)
                break
            }
        }
        XCTAssertTrue(sawClash, "Simultaneous overlapping weapon swings must trigger .bladeClash")

        // 3. Multi-Hit Weapon String
        var multiGame = closeArena(.ember, opponent: .liu, seed: 93)
        for _ in 0..<14 { multiGame.step(.init(move: -1), opponent: .neutral) }
        XCTAssertGreaterThan(abs(multiGame.fighters[1].x - multiGame.fighters[0].x), DuelGame.throwMaxDistance)
        multiGame.step(.init(weaponCommand: .weaponForward), opponent: .init(move: -1))
        XCTAssertEqual(multiGame.fighters[0].attack?.move, .weaponForward)
        var maxHitsInOneMove = 0
        for _ in 0..<50 {
            multiGame.step(.neutral, opponent: .init(move: -1))
            maxHitsInOneMove = max(maxHitsInOneMove, multiGame.fighters[0].attack?.hitsLanded ?? 0)
        }
        XCTAssertGreaterThanOrEqual(maxHitsInOneMove, 2, "weaponForward multi-hit string must connect 2+ times within one clip")

        // 4. Airborne Juggle
        var jugGame = closeArena(.wuYong, opponent: .ember, seed: 94)
        jugGame.step(.init(weaponCommand: .weaponUp), opponent: .init(move: -1))
        var launched = false
        for _ in 0..<30 {
            jugGame.step(.neutral, opponent: .init(move: -1))
            if jugGame.fighters[1].y > 0 && jugGame.fighters[1].knockdown == 0 {
                launched = true
                break
            }
        }
        XCTAssertTrue(launched, "weaponUp must launch opponent cleanly with knockdown == 0 for juggle")
        var maxJuggle = 0
        for _ in 0..<40 {
            let cmd: DuelWeaponCommand? = (jugGame.fighters[0].attack == nil && jugGame.fighters[1].y > 0) ? .weapon : nil
            jugGame.step(.init(move: 1, weaponCommand: cmd), opponent: .neutral)
            maxJuggle = max(maxJuggle, jugGame.fighters[1].juggleHits)
        }
        XCTAssertGreaterThanOrEqual(maxJuggle, 1, "Follow-up attack on launched airborne opponent must register a mid-air juggle")
    }

    func testEmperorTransformToShadowBeastAndBeastLifestealHitGuardWhiffRules() {
        var game = closeArena(.liu, opponent: .wuYong, seed: 101)
        // Take one clean hit so Liu has missing HP to measure Beast lifesteal, then build 100 Shadow Energy!
        game.step(.init(move: 1), opponent: .init(weaponCommand: .heavy))
        for _ in 0..<70 { game.step(.init(move: 1), opponent: .neutral) }
        XCTAssertLessThan(game.fighters[0].health, game.maximumHealth(0))

        for _ in 0..<520 {
            if game.emperorState(0)?.canTransformToBeast == true &&
                game.fighters[0].attack == nil && game.fighters[0].stun == 0 && game.fighters[0].knockdown == 0 {
                break
            }
            let gap = abs(game.fighters[1].x - game.fighters[0].x)
            let cmd: DuelWeaponCommand? = (gap < 1150 && game.fighters[0].attack == nil &&
                game.fighters[1].knockdown == 0 && game.fighters[1].invulnerable == 0) ? .weapon : nil
            game.step(.init(move: 1, weaponCommand: cmd), opponent: .init(move: -1))
        }
        XCTAssertTrue(game.emperorState(0)?.canTransformToBeast == true, "Emperor must build 100 Shadow Energy to transform")
        XCTAssertFalse(game.emperorState(0)?.isBeastForm == true)

        // Trigger permanent Shadow Beast transformation via .shadow!
        let foeHPBeforeTransform = game.fighters[1].health
        game.step(.init(weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(game.fighters[0].attack?.move, .emperorTransform)
        var sawTransformEvent = false
        for _ in 0..<45 {
            game.step(.neutral, opponent: .neutral)
            if game.events.contains(where: { if case .emperorTransformed(fighter: 0, _) = $0 { return true }; return false }) {
                sawTransformEvent = true
            }
        }
        XCTAssertTrue(sawTransformEvent, "Emperor transformation must emit .emperorTransformed shockwave")
        XCTAssertTrue(game.emperorState(0)?.isBeastForm == true, "Emperor must permanently swap to Shadow Beast for the round")
        XCTAssertLessThan(game.fighters[1].health, foeHPBeforeTransform, "2.65m transform shockwave must damage nearby opponent")

        // Ensure Beast is damaged enough to measure exact +68 (hit), +18 (guard), 0 (whiff) lifesteal
        if game.fighters[0].health > game.maximumHealth(0) - 120 {
            game.step(.init(move: 1), opponent: .init(weaponCommand: .heavy))
            for _ in 0..<60 { game.step(.init(move: 1), opponent: .neutral) }
        }

        // Branch A: Beast Whiff at long range heals 0 HP!
        var whiffBranch = game
        for _ in 0..<30 { whiffBranch.step(.init(move: -1), opponent: .init(move: 1)) }
        let hpBeforeWhiff = whiffBranch.fighters[0].health
        whiffBranch.step(.init(weaponCommand: .weapon), opponent: .neutral)
        for _ in 0..<30 { whiffBranch.step(.neutral, opponent: .neutral) }
        XCTAssertEqual(whiffBranch.fighters[0].health, hpBeforeWhiff, "Shadow Beast whiff must heal 0 HP")

        // Branch B: Beast Blocked strike heals +18 HP!
        var guardBranch = game
        for _ in 0..<80 {
            let dir = guardBranch.fighters[0].facing
            let gap = abs(guardBranch.fighters[1].x - guardBranch.fighters[0].x)
            if gap <= 980 && guardBranch.fighters[1].knockdown == 0 && guardBranch.fighters[1].invulnerable == 0 &&
                guardBranch.fighters[0].attack == nil { break }
            guardBranch.step(.init(move: gap > 980 ? dir : 0), opponent: .neutral)
        }
        let hpBeforeGuard = guardBranch.fighters[0].health
        guardBranch.step(.init(weaponCommand: .weapon), opponent: .neutral)
        var guardHeal = 0
        for _ in 0..<30 {
            guardBranch.step(.neutral, opponent: .neutral)
            for e in guardBranch.events {
                if case .emperorLifesteal(fighter: 0, let h) = e { guardHeal += h }
            }
        }
        XCTAssertEqual(guardHeal, DuelEmperorState.beastGuardLifestealHP, "Shadow Beast blocked claw must heal exactly +18 HP")
        XCTAssertEqual(guardBranch.fighters[0].health, min(guardBranch.maximumHealth(0), hpBeforeGuard + guardHeal))

        // Branch C: Beast Clean Hit heals +68 HP!
        var hitBranch = game
        for _ in 0..<80 {
            let dir = hitBranch.fighters[0].facing
            let gap = abs(hitBranch.fighters[1].x - hitBranch.fighters[0].x)
            if gap <= 980 && hitBranch.fighters[1].knockdown == 0 && hitBranch.fighters[1].invulnerable == 0 &&
                hitBranch.fighters[0].attack == nil { break }
            hitBranch.step(.init(move: gap > 980 ? dir : 0), opponent: .init(move: -dir))
        }
        let foeDir = hitBranch.fighters[1].facing
        let hpBeforeHit = hitBranch.fighters[0].health
        hitBranch.step(.init(weaponCommand: .weapon), opponent: .init(move: foeDir))
        var hitHeal = 0
        for _ in 0..<30 {
            hitBranch.step(.neutral, opponent: .init(move: foeDir))
            for e in hitBranch.events {
                if case .emperorLifesteal(fighter: 0, let h) = e { hitHeal += h }
            }
        }
        XCTAssertEqual(hitHeal, DuelEmperorState.beastHitLifestealHP, "Shadow Beast clean claw hit must heal exactly +68 HP")
        XCTAssertEqual(hitBranch.fighters[0].health, min(hitBranch.maximumHealth(0), hpBeforeHit + hitHeal))
    }

    func testLegionKingDarkIncarnationSingleTriggerReviveAndShadowSkills() {
        // 1. Dark Incarnation revives Xu Xiao with 520 HP on first lethal blow, and NEVER triggers a second time!
        var game = closeArena(.gale, opponent: .wuYong, seed: 111)
        var reviveCount = 0
        var hpAtRevive = 0
        var sawRoundOver = false

        for _ in 0..<1800 {
            let gap = abs(game.fighters[1].x - game.fighters[0].x)
            let foeCmd: DuelWeaponCommand? = (gap < 1300 && game.fighters[1].attack == nil &&
                game.fighters[0].knockdown == 0 && game.fighters[0].invulnerable == 0) ? .heavy : nil
            // Xu Xiao walks forward (guard open) to take clean lethal strikes
            game.step(.init(move: 1), opponent: .init(move: -1, weaponCommand: foeCmd))
            if game.events.contains(.legionDarkIncarnation(fighter: 0)) {
                reviveCount += 1
                hpAtRevive = game.fighters[0].health
            }
            if game.fighters[0].health == 0 || game.phase != .fighting {
                sawRoundOver = true
                break
            }
        }
        XCTAssertEqual(reviveCount, 1, "Dark Incarnation must trigger ONCE per round on first lethal blow")
        XCTAssertEqual(hpAtRevive, DuelLegionKingState.darkIncarnationReviveHP, "Dark Incarnation must revive with 520 HP")
        XCTAssertTrue(sawRoundOver, "Second lethal hit after Dark Incarnation must cleanly finish the round")

        // 2. Shadow Skills: Forward+Shadow -> .legionShadowForward (Sorrowful Prayer), Down+Shadow -> .legionShadowDown (Earthsplitter)
        var shadowGame = closeArena(.gale, opponent: .wuYong, seed: 112)
        for _ in 0..<520 {
            if shadowGame.legionKingState(0)?.canCastShadowAbility == true &&
                shadowGame.fighters[0].attack == nil && shadowGame.fighters[0].stun == 0 && shadowGame.fighters[0].knockdown == 0 {
                break
            }
            let gap = abs(shadowGame.fighters[1].x - shadowGame.fighters[0].x)
            let cmd: DuelWeaponCommand? = (gap < 1400 && shadowGame.fighters[0].attack == nil &&
                shadowGame.fighters[1].knockdown == 0 && shadowGame.fighters[1].invulnerable == 0) ? .weapon : nil
            shadowGame.step(.init(move: 1, weaponCommand: cmd), opponent: .init(move: -1))
        }
        XCTAssertTrue(shadowGame.legionKingState(0)?.canCastShadowAbility == true)

        var prayerBranch = shadowGame
        prayerBranch.step(.init(move: 1, weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(prayerBranch.fighters[0].attack?.move, .legionShadowForward)

        var splitBranch = shadowGame
        splitBranch.step(.init(vertical: -1, weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(splitBranch.fighters[0].attack?.move, .legionShadowDown)
    }

    func testMonkeyKingAscensionPerchLowEvadeAntiAirKnockoffPlungeAndHeavenlyPillar() {
        // 1. Perch atop 3D Ascension Pillar -> grounded low/mid strike is cleanly evaded!
        var evadeGame = closeArena(.ember, opponent: .wuYong, seed: 121)
        evadeGame.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertTrue(evadeGame.monkeyKingState(0)?.isPerchedOnPillar == true)
        let hpBeforeEvade = evadeGame.fighters[0].health
        let shadowBeforeEvade = evadeGame.monkeyKingState(0)?.shadowEnergy ?? 0
        evadeGame.step(.neutral, opponent: .init(weaponCommand: .weaponDown))
        var sawEvade = false
        for _ in 0..<30 {
            evadeGame.step(.neutral, opponent: .neutral)
            if evadeGame.events.contains(.monkeyPerchEvade(fighter: 0)) { sawEvade = true }
        }
        XCTAssertTrue(sawEvade, "Perched Monkey King must evade grounded low/mid attacks atop Ascension Pillar")
        XCTAssertEqual(evadeGame.fighters[0].health, hpBeforeEvade, "Evaded grounded attack must deal 0 damage")
        XCTAssertGreaterThan(evadeGame.monkeyKingState(0)?.shadowEnergy ?? 0, shadowBeforeEvade)
        XCTAssertTrue(evadeGame.monkeyKingState(0)?.isPerchedOnPillar == true)

        // 2. Anti-air high slash (.weaponUp) knocks Monkey King off the pillar!
        var antiAir = closeArena(.ember, opponent: .wuYong, seed: 122)
        antiAir.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertTrue(antiAir.monkeyKingState(0)?.isPerchedOnPillar == true)
        antiAir.step(.neutral, opponent: .init(weaponCommand: .weaponUp))
        for _ in 0..<30 { antiAir.step(.neutral, opponent: .neutral) }
        XCTAssertFalse(antiAir.monkeyKingState(0)?.isPerchedOnPillar == true, "High anti-air slash must knock Monkey King off pillar")
        XCTAssertLessThan(antiAir.fighters[0].health, antiAir.maximumHealth(0))

        // 3. Perched Forward+Weapon -> .monkeyAscensionPlunge!
        var plunge = closeArena(.ember, opponent: .liu, seed: 123)
        plunge.step(.init(weaponCommand: .ranged), opponent: .neutral)
        plunge.step(.init(move: 1, weaponCommand: .weaponForward), opponent: .init(move: -1))
        XCTAssertEqual(plunge.fighters[0].attack?.move, .monkeyAscensionPlunge)
        XCTAssertFalse(plunge.monkeyKingState(0)?.isPerchedOnPillar == true)
        for _ in 0..<35 { plunge.step(.neutral, opponent: .init(move: -1)) }
        XCTAssertLessThan(plunge.fighters[1].health, plunge.maximumHealth(1))

        // 4. Perched Shadow -> .monkeyHeavenlyPillar shatters standing auto-block & activates Heavenly Aura!
        var slam = closeArena(.ember, opponent: .liu, seed: 124)
        slam.step(.init(weaponCommand: .ranged), opponent: .neutral)
        slam.step(.init(weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(slam.fighters[0].attack?.move, .monkeyHeavenlyPillar)
        var sawSlam = false
        var brokeGuard = false
        for _ in 0..<45 {
            slam.step(.neutral, opponent: .neutral)
            if slam.events.contains(where: { if case .monkeyPillarSlam(attacker: 0, _) = $0 { return true }; return false }) {
                sawSlam = true
            }
            if slam.events.contains(.guardBreak(defender: 1)) { brokeGuard = true }
        }
        XCTAssertTrue(sawSlam, "Heavenly Pillar must emit .monkeyPillarSlam")
        XCTAssertTrue(brokeGuard, "Heavenly Pillar slam must shatter standing auto-block")
        XCTAssertTrue(slam.monkeyKingState(0)?.hasHeavenlyAura == true, "Heavenly Pillar must ignite Heavenly Aura")
    }

    func testEightFrameInputBufferExecutesOnFirstActionableFrameAfterRecoveryAndExpiresAfterEightTicks() {
        var game = DuelGame(hero: .wuYong, seed: 201, opponentHero: .liu, ruleset: .shadowArena)
        let jabData = game.moveData(forFighter: 0, move: .jab)
        // Start a whiffed jab at long range
        game.step(.init(weaponCommand: .weapon), opponent: .neutral)
        XCTAssertEqual(game.fighters[0].attack?.move, .jab)

        // Advance until exactly 5 ticks before recovery ends, then press .kick once!
        while let atk = game.fighters[0].attack, (jabData.duration - atk.age) > 5 {
            game.step(.neutral, opponent: .neutral)
        }
        game.step(.init(weaponCommand: .kick), opponent: .neutral)
        XCTAssertEqual(game.fighters[0].attack?.move, .jab, "Kick must wait until jab finishes")

        var firedKick = false
        for _ in 0..<8 {
            game.step(.neutral, opponent: .neutral)
            if game.fighters[0].attack?.move == .kick {
                firedKick = true
                break
            }
        }
        XCTAssertTrue(firedKick, "Command pressed 5 frames before recovery end must auto-fire via 8-frame input buffer")

        // Pressing a command > 8 frames before recovery ends must expire cleanly instead of firing late!
        var expired = DuelGame(hero: .wuYong, seed: 202, opponentHero: .liu, ruleset: .shadowArena)
        expired.step(.init(weaponCommand: .heavy), opponent: .neutral)
        expired.step(.init(weaponCommand: .kick), opponent: .neutral) // pressed ~60 ticks early!
        var sawStaleKick = false
        for _ in 0..<85 {
            expired.step(.neutral, opponent: .neutral)
            if expired.fighters[0].attack?.move == .kick { sawStaleKick = true }
        }
        XCTAssertFalse(sawStaleKick, "Input buffered more than 8 frames early must expire cleanly")
    }

    func testWuYongRuthlessKickCooldownCannotBeBypassedAndBeastRangedFiresShadowSpike() {
        // 1. Wu Yong kickForward goes on cooldown and falls back to normal .kick while on cooldown
        var wu = DuelGame(hero: .wuYong, seed: 203, opponentHero: .ember, ruleset: .shadowArena)
        wu.step(.init(move: 1, weaponCommand: .kickForward), opponent: .neutral)
        XCTAssertEqual(wu.fighters[0].attack?.move, .kickForward)
        XCTAssertGreaterThan(wu.shogunState(0)?.ruthlessKickCooldown ?? 0, 80)
        // Wait for recovery to complete while cooldown is still active
        while wu.fighters[0].attack != nil { wu.step(.neutral, opponent: .neutral) }
        XCTAssertGreaterThan(wu.shogunState(0)?.ruthlessKickCooldown ?? 0, 10)
        wu.step(.init(move: 1, weaponCommand: .kickForward), opponent: .neutral)
        XCTAssertEqual(wu.fighters[0].attack?.move, .kick, "While Ruthless Advance is on cooldown, kickForward must execute standard kick without hyper-armor")

        // 2. Shadow Beast has distinct 3-hit claw weaponForward and fires ranged shadow dart on .ranged
        let humanFwd = DuelGame.data(.weaponForward, hero: .liu, ruleset: .shadowArena, isBeastForm: false)
        let beastFwd = DuelGame.data(.weaponForward, hero: .liu, ruleset: .shadowArena, isBeastForm: true)
        XCTAssertEqual(humanFwd.hitCount, 2)
        XCTAssertEqual(beastFwd.hitCount, 3, "Shadow Beast weaponForward must upgrade to a 3-hit feral claw flurry")

        var liu = closeArena(.liu, opponent: .ember, seed: 204)
        for _ in 0..<520 {
            if liu.emperorState(0)?.canTransformToBeast == true &&
                liu.fighters[0].attack == nil && liu.fighters[0].stun == 0 && liu.fighters[0].knockdown == 0 {
                break
            }
            let gap = abs(liu.fighters[1].x - liu.fighters[0].x)
            let cmd: DuelWeaponCommand? = (gap < 1150 && liu.fighters[0].attack == nil &&
                liu.fighters[1].knockdown == 0 && liu.fighters[1].invulnerable == 0) ? .weapon : nil
            liu.step(.init(move: 1, weaponCommand: cmd), opponent: .init(move: -1))
        }
        XCTAssertTrue(liu.emperorState(0)?.canTransformToBeast == true)
        liu.step(.init(weaponCommand: .shadow), opponent: .neutral)
        for _ in 0..<45 { liu.step(.neutral, opponent: .neutral) }
        XCTAssertTrue(liu.emperorState(0)?.isBeastForm ?? false)
        while liu.fighters[0].attack != nil || liu.fighters[0].stun > 0 { liu.step(.neutral, opponent: .neutral) }
        liu.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertEqual(liu.fighters[0].attack?.move, .skill1)
        var spawnedDart = false
        for _ in 0..<35 {
            liu.step(.neutral, opponent: .neutral)
            if liu.projectiles.contains(where: { $0.owner == 0 && $0.kind == .emperorShadowDart }) {
                spawnedDart = true
                break
            }
        }
        XCTAssertTrue(spawnedDart, "Shadow Beast .ranged must launch an .emperorShadowDart shadow spike bolt")
    }

    func testFourHeroTalentLoadoutsModifyGameplayDeterministically() {
        // 1. Wu Yong: T1 left (+25% heavy charge speed) + T2 right (-30% ruthless kick CD)
        let wuBase = DuelGame(hero: .wuYong, seed: 301, opponentHero: .ember, ruleset: .shadowArena)
        let wuTalented = DuelGame(
            hero: .wuYong, seed: 301, opponentHero: .ember, ruleset: .shadowArena,
            talents: [DuelHeroTalentLoadout(tier1: .left, tier2: .right, tier3: .right), .standard]
        )
        var wuBaseRun = wuBase
        var wuTalRun = wuTalented
        wuBaseRun.step(.init(move: 1, weaponCommand: .kickForward), opponent: .neutral)
        wuTalRun.step(.init(move: 1, weaponCommand: .kickForward), opponent: .neutral)
        XCTAssertLessThan(wuTalRun.shogunState(0)?.ruthlessKickCooldown ?? 999,
                          wuBaseRun.shogunState(0)?.ruthlessKickCooldown ?? 0,
                          "Wu Yong T2 right must shorten Ruthless Kick cooldown by 30%")

        // 2. Liu Quanwei: T1 right (-25% ranged CD) & T2 left (+35% Beast lifesteal)
        var liuBase = DuelGame(hero: .liu, seed: 302, opponentHero: .wuYong, ruleset: .shadowArena)
        var liuTal = DuelGame(
            hero: .liu, seed: 302, opponentHero: .wuYong, ruleset: .shadowArena,
            talents: [DuelHeroTalentLoadout(tier1: .right, tier2: .left, tier3: .none), .standard]
        )
        liuBase.step(.init(weaponCommand: .ranged), opponent: .neutral)
        liuTal.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertLessThan(liuTal.emperorState(0)?.rangedCooldown ?? 999,
                          liuBase.emperorState(0)?.rangedCooldown ?? 0,
                          "Liu Quanwei T1 right must shorten ranged shadow dart cooldown by 25%")

        // 3. Xu Xiao: T3 right (+300 Max HP) + T1 left (-25% chain CD) + T2 left (+220 revive HP)
        var xuBase = DuelGame(hero: .gale, seed: 303, opponentHero: .wuYong, ruleset: .shadowArena)
        var xuTal = DuelGame(
            hero: .gale, seed: 303, opponentHero: .wuYong, ruleset: .shadowArena,
            talents: [DuelHeroTalentLoadout(tier1: .left, tier2: .left, tier3: .right), .standard]
        )
        XCTAssertEqual(xuTal.maximumHealth(0), xuBase.maximumHealth(0) + 300, "Xu Xiao T3 right must grant +300 Max HP")
        xuBase.step(.init(weaponCommand: .ranged), opponent: .neutral)
        xuTal.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertLessThan(xuTal.legionKingState(0)?.chainCooldown ?? 999,
                          xuBase.legionKingState(0)?.chainCooldown ?? 0,
                          "Xu Xiao T1 left must shorten Shadow Chain cooldown by 25%")

        // 4. Sun Deng: T3 right (+300 Max HP) + T1 right (+8 shadow on perch evade) + T2 left (plunge guaranteed crit)
        var sunBase = closeArena(.ember, opponent: .wuYong, seed: 304)
        var sunTal = DuelGame(
            hero: .ember, seed: 304, opponentHero: .wuYong, ruleset: .shadowArena,
            talents: [DuelHeroTalentLoadout(tier1: .right, tier2: .left, tier3: .right), .standard]
        )
        for _ in 0..<45 where abs(sunTal.fighters[1].x - sunTal.fighters[0].x) > 1050 {
            sunTal.step(.init(move: 1), opponent: .init(move: -1))
        }
        XCTAssertEqual(sunTal.maximumHealth(0), sunBase.maximumHealth(0) + 300, "Sun Deng T3 right must grant +300 Max HP")
        sunBase.step(.init(weaponCommand: .ranged), opponent: .neutral)
        sunTal.step(.init(weaponCommand: .ranged), opponent: .neutral)
        sunBase.step(.neutral, opponent: .init(weaponCommand: .weaponDown))
        sunTal.step(.neutral, opponent: .init(weaponCommand: .weaponDown))
        for _ in 0..<30 {
            sunBase.step(.neutral, opponent: .neutral)
            sunTal.step(.neutral, opponent: .neutral)
        }
        XCTAssertGreaterThan(sunTal.monkeyKingState(0)?.shadowEnergy ?? 0,
                             sunBase.monkeyKingState(0)?.shadowEnergy ?? 0,
                             "Sun Deng T1 right must award extra shadow energy on perch evade")

        // Plunge guaranteed crit with T2 left
        sunTal.step(.init(move: 1, weaponCommand: .weaponForward), opponent: .init(move: -1))
        var sawPlungeCrit = false
        for _ in 0..<35 {
            sunTal.step(.neutral, opponent: .init(move: -1))
            if sunTal.events.contains(where: { if case .criticalHit(attacker: 0, _) = $0 { return true }; return false }) {
                sawPlungeCrit = true
            }
        }
        XCTAssertTrue(sawPlungeCrit, "Sun Deng T2 left must guarantee a critical hit on Ascension Plunge")
    }

    func testSquad3v3CarryoverHealthTagInAndThreeKOVictory() {
        var game = DuelGame(
            hero: .wuYong,
            difficulty: .learning,
            mode: .versus,
            seed: 401,
            opponentHero: .ember,
            ruleset: .shadowArena,
            matchFormat: .squad3v3,
            squadRosters: [[.wuYong, .liu, .gale], [.ember, .liu, .wuYong]]
        )
        XCTAssertEqual(game.squadRosters[0], [.wuYong, .liu, .gale])
        XCTAssertEqual(game.squadRosters[1], [.ember, .liu, .wuYong])
        XCTAssertEqual(game.fighters[0].hero, .wuYong)
        XCTAssertEqual(game.fighters[1].hero, .ember)

        // Let P0 take one clean hit first so we can verify carry-over HP + 20% recovery after Round 1!
        for _ in 0..<60 where abs(game.fighters[1].x - game.fighters[0].x) > 1050 {
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        game.step(.init(move: 1), opponent: .init(weaponCommand: .heavy))
        for _ in 0..<45 { game.step(.init(move: 1), opponent: .neutral) }
        let p0DamagedHP = game.fighters[0].health
        XCTAssertLessThan(p0DamagedHP, game.maximumHealth(0))

        // Drive P0 to KO all 3 heroes on P1!
        var taggedHeroesP1: [DuelGame.Hero] = []
        var sawCarryoverOnRound2 = false
        var round2Checked = false
        for _ in 0..<9000 {
            if case .matchOver = game.phase { break }
            let gap = abs(game.fighters[1].x - game.fighters[0].x)
            let p0Cmd: DuelWeaponCommand? = (gap < 1300 && game.fighters[0].attack == nil &&
                game.fighters[1].knockdown == 0 && game.fighters[1].invulnerable == 0) ? .heavy : nil
            game.step(.init(move: gap > 1050 ? 1 : 0, weaponCommand: p0Cmd), opponent: .init(move: -1))
            for ev in game.events {
                if case .squadTagIn(side: 1, let nextHero) = ev {
                    taggedHeroesP1.append(nextHero)
                    if !round2Checked {
                        round2Checked = true
                        // P0 survived Round 1 with damaged HP and received +20% recovery (never dropping back to full unless healed to cap)
                        sawCarryoverOnRound2 = game.fighters[0].health >= p0DamagedHP && game.fighters[0].health <= game.maximumHealth(0)
                    }
                }
            }
        }
        XCTAssertEqual(taggedHeroesP1, [.liu, .wuYong], "P1 must sequentially tag in squad members #2 (Liu) and #3 (Wu Yong)")
        XCTAssertTrue(sawCarryoverOnRound2, "Round winner must carry over health with +20% recovery into the next 3v3 round")
        XCTAssertEqual(game.phase, .matchOver(winner: 0), "KOing all 3 enemy squad heroes must end the 3v3 match")
        XCTAssertEqual(game.wins[0], 3)
    }

    func testMasterAIEvadesUnblockablesAndRemainsBitExactDeterministic() throws {
        // 1. Determinism check across 300 ticks of Master AI combat
        var a = DuelGame(hero: .wuYong, difficulty: .master, seed: 501, opponentHero: .gale, ruleset: .shadowArena)
        var b = DuelGame(hero: .wuYong, difficulty: .master, seed: 501, opponentHero: .gale, ruleset: .shadowArena)
        for tick in 0..<300 {
            let input = DuelGame.Input(
                move: tick % 50 < 30 ? 1 : -1,
                weaponCommand: tick % 29 == 0 ? .weaponDown : (tick % 43 == 0 ? .heavy : nil)
            )
            a.step(input)
            b.step(input)
        }
        XCTAssertEqual(try DuelReplayStateEncoding.encode(a), try DuelReplayStateEncoding.encode(b),
                       "Master AI must remain 100% bit-exact deterministic")

        // 2. Unblockable evasion check: close Master AI facing a heavy / shadow threat rolls or jumps
        var evadeTest = DuelGame(hero: .wuYong, difficulty: .master, seed: 502, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<48 where abs(evadeTest.fighters[1].x - evadeTest.fighters[0].x) > 1100 {
            evadeTest.step(.init(move: 1), opponent: .init(move: -1))
        }
        // Align frame just before a Master AI decision boundary (interval = 9)
        while (evadeTest.frame + 2) % 9 != 0 {
            evadeTest.step(.neutral, opponent: .neutral)
        }
        evadeTest.step(.init(weaponCommand: .heavy))
        var aiEvaded = false
        for _ in 0..<32 {
            evadeTest.step(.neutral)
            let aiMove = evadeTest.fighters[1].attack?.move
            if aiMove == .rollForward || aiMove == .rollBack || evadeTest.fighters[1].y > 0 {
                aiEvaded = true
                break
            }
        }
        XCTAssertTrue(aiEvaded, "Master AI must actively roll or jump to evade close heavy/unblockable threats")
    }

    func testProTrainingDummyModesAndFrameAdvantageTelemetry() {
        // 1. Auto-Guard dummy blocks player strike cleanly
        var guardLab = DuelGame(hero: .wuYong, mode: .practice, seed: 601, opponentHero: .liu,
                                ruleset: .shadowArena, practiceDummyMode: .autoGuard)
        for _ in 0..<45 where abs(guardLab.fighters[1].x - guardLab.fighters[0].x) > 1100 {
            guardLab.step(.init(move: 1))
        }
        guardLab.step(.init(weaponCommand: .weapon))
        var blocked = false
        var sawFrameAdv = false
        for _ in 0..<30 {
            guardLab.step(.neutral)
            if guardLab.events.contains(.blocked(defender: 1)) { blocked = true }
            if guardLab.frameAdvantage(attacker: 0) != nil { sawFrameAdv = true }
        }
        XCTAssertTrue(blocked, "Auto-Guard dummy must block incoming weapon attacks")
        XCTAssertTrue(sawFrameAdv, "frameAdvantage(attacker:) must report signed frame advantage during recovery")

        // 2. Counter-Attack dummy blocks and retaliates
        var counterLab = DuelGame(hero: .wuYong, mode: .practice, seed: 602, opponentHero: .liu,
                                  ruleset: .shadowArena, practiceDummyMode: .counterAttack)
        for _ in 0..<45 where abs(counterLab.fighters[1].x - counterLab.fighters[0].x) > 1050 {
            counterLab.step(.init(move: 1))
        }
        counterLab.step(.init(weaponCommand: .heavy))
        var dummyRetaliated = false
        for _ in 0..<105 {
            counterLab.step(.neutral)
            if counterLab.fighters[1].attack != nil {
                dummyRetaliated = true
                break
            }
        }
        XCTAssertTrue(dummyRetaliated, "Counter-Attack dummy must retaliate during player recovery")

        // 3. Anti-Air Jump dummy jumps on incoming close attack
        var jumpLab = DuelGame(hero: .wuYong, mode: .practice, seed: 603, opponentHero: .liu,
                               ruleset: .shadowArena, practiceDummyMode: .antiAirJump)
        for _ in 0..<45 where abs(jumpLab.fighters[1].x - jumpLab.fighters[0].x) > 1200 {
            jumpLab.step(.init(move: 1))
        }
        jumpLab.step(.init(weaponCommand: .weaponDown))
        var dummyJumped = false
        for _ in 0..<20 {
            jumpLab.step(.neutral)
            if jumpLab.fighters[1].y > 0 {
                dummyJumped = true
                break
            }
        }
        XCTAssertTrue(dummyJumped, "Anti-Air Jump dummy must jump to evade incoming close ground attacks")
    }

    func testSF4CombatFeelWeightTiersFrameAdvantageAndCornerPushback() {
        // 1. Weighted hit-stop tiers: heavy clearly freezes longer than light jab.
        let jab = DuelGame.data(.jab, hero: .wuYong, ruleset: .shadowArena)
        let heavy = DuelGame.data(.heavy, hero: .wuYong, ruleset: .shadowArena)
        XCTAssertGreaterThanOrEqual(heavy.hitStop, jab.hitStop + 4,
                                    "Heavy strikes must deliver substantially heavier hit-stop than light jabs")
        // Jab must stay safe-ish on block (never -8 punishable after Shadow Arena timing stretch).
        let jabRecovery = jab.recovery
        XCTAssertGreaterThanOrEqual(jab.blockStunTicks, jabRecovery - 3,
                                    "Calibrated light jab must preserve safe block advantage")
        XCTAssertGreaterThan(jab.stunTicks, jabRecovery,
                             "Calibrated light jab must remain plus on hit for SF4 pressure")

        // 2. Attacker corner pushback: hitting a defender pinned at rightWall pushes the attacker back.
        var corner = DuelGame(hero: .wuYong, seed: 701, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<95 {
            corner.step(.init(move: 1), opponent: .init(move: 1))
        }
        XCTAssertGreaterThanOrEqual(corner.fighters[1].x, DuelGame.rightWall - 260)
        for _ in 0..<25 where abs(corner.fighters[1].x - corner.fighters[0].x) > 1050 {
            corner.step(.init(move: 1), opponent: .neutral)
        }
        corner.step(.init(weaponCommand: .weapon), opponent: .neutral) // guarded corner jab
        var sawAttackerRecoil = false
        for _ in 0..<30 {
            corner.step(.neutral, opponent: .neutral)
            if corner.fighters[0].velocityX < 0 {
                sawAttackerRecoil = true
                break
            }
        }
        XCTAssertTrue(sawAttackerRecoil, "Blocking or landing a strike against a cornered defender must push the attacker back")

        // 3. Early combo buffer & immediate active-end cancel: pressing weapon 3 ticks before jab active queues cross.
        var combo = closeArena(.wuYong, opponent: .ember, seed: 702)
        combo.step(.init(weaponCommand: .weapon), opponent: .init(move: -1))
        XCTAssertEqual(combo.fighters[0].attack?.move, .jab)
        while let atk = combo.fighters[0].attack, atk.age < max(2, jab.startup - 3) {
            combo.step(.neutral, opponent: .init(move: -1))
        }
        combo.step(.init(weaponCommand: .weapon), opponent: .init(move: -1))
        var chainedToCross = false
        for _ in 0..<35 {
            combo.step(.neutral, opponent: .init(move: -1))
            if combo.fighters[0].attack?.move == .cross {
                chainedToCross = true
                break
            }
        }
        XCTAssertTrue(chainedToCross, "Pressing weapon shortly before active frames must buffer and chain jab -> cross on hit")

        // 4. SF4 Hit-Confirm Cancel Tree: clean hit jab can immediately cancel into kickForward / directional weapon
        // right at active-end, while whiffed jab NEVER cancels early.
        var hc = closeArena(.wuYong, opponent: .ember, seed: 703)
        hc.step(.init(weaponCommand: .weapon), opponent: .init(move: -1))
        var sawHit = false
        for _ in 0..<25 {
            hc.step(.neutral, opponent: .init(move: -1))
            if hc.fighters[0].attack?.connected == true {
                sawHit = true
                break
            }
        }
        XCTAssertTrue(sawHit)
        while hc.hitStop > 0 { hc.step(.neutral, opponent: .neutral) }
        while let atk = hc.fighters[0].attack, atk.age < jab.startup + jab.active {
            hc.step(.neutral, opponent: .neutral)
        }
        let ageBeforeCancel = hc.fighters[0].attack?.age ?? 0
        XCTAssertLessThan(ageBeforeCancel, jab.duration - 4)
        hc.step(.init(weaponCommand: .weaponForward), opponent: .neutral)
        XCTAssertEqual(hc.fighters[0].attack?.move, .weaponForward,
                       "Hit-confirmed jab must cancel directly into directional weapon follow-up")

        // 5. SF4 Throw Tech (拆投): simultaneous close throws bounce both fighters apart cleanly with zero damage.
        var tech = DuelGame(hero: .wuYong, seed: 704, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<90 where abs(tech.fighters[1].x - tech.fighters[0].x) > DuelGame.throwMaxDistance - 80 {
            tech.step(.init(move: 1), opponent: .init(move: -1))
        }
        let hp0 = tech.fighters[0].health, hp1 = tech.fighters[1].health
        tech.step(.init(weaponCommand: .weaponForward), opponent: .init(weaponCommand: .weaponForward))
        var sawTechClash = false
        for _ in 0..<18 {
            tech.step(.neutral, opponent: .neutral)
            if tech.events.contains(where: { if case .bladeClash = $0 { return true }; return false }) {
                sawTechClash = true
                break
            }
        }
        XCTAssertTrue(sawTechClash, "Simultaneous close throws must trigger SF4 Throw Tech clash")
        XCTAssertEqual(tech.fighters[0].health, hp0)
        XCTAssertEqual(tech.fighters[1].health, hp1)
    }

    func testPerfectParryWindowAndThunderParryCounter() {
        var game = DuelGame(hero: .wuYong, seed: 801, opponentHero: .ember,
                            ruleset: .shadowArena, playerRelics: [.thunderParry])
        for _ in 0..<50 where abs(game.fighters[1].x - game.fighters[0].x) > 1050 {
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        // Let P0 release back-hold so next defend edge is fresh, then have P1 swing jab.
        let jabStartup = DuelGame.data(.jab, hero: .ember, ruleset: .shadowArena).startup
        let parryEdgeTick = max(1, jabStartup - 3)
        game.step(.neutral, opponent: .init(weaponCommand: .weapon))
        let hpBefore = game.fighters[0].health
        let oppHpBefore = game.fighters[1].health
        var sawParry = false
        for tick in 0..<(jabStartup + 8) {
            // Press crisp fresh Guard 3 ticks before impact so parryWindowTicks (6) is live at contact!
            let p0Input: DuelGame.Input = tick >= parryEdgeTick ? .init(guardHeld: true) : .neutral
            game.step(p0Input, opponent: .neutral)
            if game.events.contains(.perfectParry(defender: 0, attacker: 1)) {
                sawParry = true
                break
            }
        }
        XCTAssertTrue(sawParry, "Fresh defend edge within 6 ticks of contact must trigger Perfect Parry")
        XCTAssertEqual(game.fighters[0].health, hpBefore, "Perfect Parry must take zero chip damage")
        XCTAssertEqual(game.fighters[1].health, oppHpBefore - 220, "Thunder Parry relic must strike back for 220 lightning damage")
        XCTAssertGreaterThanOrEqual(game.fighters[1].stun, 30, "Thunder Parry must heavily stagger attacker")
        XCTAssertGreaterThan(game.shogunState(0)?.shadowEnergy ?? 0, 0, "Perfect Parry must award Shadow energy")
    }

    func testActiveShadowArenaGuardIntegrityDrainAndCrimsonEdgeBreak() {
        var game = DuelGame(hero: .gale, seed: 802, opponentHero: .liu,
                            ruleset: .shadowArena, playerRelics: [.crimsonEdge])
        for _ in 0..<55 where abs(game.fighters[1].x - game.fighters[0].x) > 1100 {
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        var sawGuardBreak = false
        var minGuard = 1000
        for _ in 0..<450 {
            let gap = abs(game.fighters[1].x - game.fighters[0].x)
            let p0: DuelGame.Input = gap > 1250
                ? .init(move: 1)
                : (game.fighters[0].attack == nil ? .init(weaponCommand: .heavy) : .neutral)
            // Opponent holds constant guard (not fresh edge) to test sustained Guard Integrity pressure.
            game.step(p0, opponent: .init(guardHeld: true))
            minGuard = min(minGuard, game.fighters[1].guardMeter)
            if game.events.contains(.guardBreak(defender: 1)) {
                sawGuardBreak = true
                break
            }
        }
        XCTAssertLessThan(minGuard, 1000, "Blocking strikes in Shadow Arena must actively drain Guard Integrity")
        XCTAssertTrue(sawGuardBreak, "Sustained Crimson Edge heavy pressure must shatter Guard Integrity")
    }

    func testRiftTowerNineFloorsRelicDraftAndPhoenixAshSurvival() {
        var run = DuelRiftRunState(hero: .wuYong, seed: 9001)
        for expectedFloor in 1...DuelRiftTower.totalFloors {
            XCTAssertEqual(run.currentFloor, expectedFloor)
            let spec = run.activeFloorSpec
            XCTAssertEqual(spec.isBoss, expectedFloor % 3 == 0)
            DuelRiftTower.completeCurrentFloor(run: &run, remainingHealth: 1800, maxHealth: 2600, parries: 1, guardBreaks: 1, damage: 2600)
            if expectedFloor < DuelRiftTower.totalFloors {
                XCTAssertEqual(run.pendingDraftChoices.count, 3, "Each non-final floor must offer 3 distinct relics")
                XCTAssertEqual(Set(run.pendingDraftChoices).count, 3)
                DuelRiftTower.chooseRelic(run.pendingDraftChoices[0], in: &run)
            } else {
                XCTAssertTrue(run.isCompleted)
                XCTAssertTrue(run.pendingDraftChoices.isEmpty)
            }
        }
        XCTAssertEqual(run.relics.count, 8)

        // Verify Steel Bastion (+450 max HP) and Phoenix Ash single-trigger lethal survival!
        let bastionGame = DuelGame(hero: .ember, seed: 803, opponentHero: .gale,
                                   ruleset: .shadowArena, playerRelics: [.steelBastion])
        let baseGame = DuelGame(hero: .ember, seed: 803, opponentHero: .gale, ruleset: .shadowArena)
        XCTAssertEqual(bastionGame.maximumHealth(0), baseGame.maximumHealth(0) + 450)

        var phoenix = DuelGame(hero: .ember, seed: 804, opponentHero: .gale,
                               ruleset: .shadowArena, playerRelics: [.phoenixAsh],
                               enemyDamageBps: 25000,
                               initialPlayerHealthRatioBps: 1000, roundsToWin: 1)
        XCTAssertEqual(phoenix.fighters[0].health, (phoenix.maximumHealth(0) * 1000) / 10000)
        for _ in 0..<50 where abs(phoenix.fighters[1].x - phoenix.fighters[0].x) > 1050 {
            phoenix.step(.init(move: 1), opponent: .init(move: -1))
        }
        phoenix.step(.init(move: 1), opponent: .init(weaponCommand: .heavy))
        var revived = false
        for _ in 0..<45 {
            phoenix.step(.init(move: 1), opponent: .neutral)
            if phoenix.events.contains(.shogunRevived(fighter: 0)) {
                revived = true
                break
            }
        }
        XCTAssertTrue(revived, "Phoenix Ash must prevent lethal death once per floor")
        XCTAssertGreaterThanOrEqual(phoenix.fighters[0].health, (phoenix.maximumHealth(0) * 20) / 100)
    }

    func testSF4TacticalDepthCrouchDuckForwardHopBypassWallJumpAndFrameAdvantage() throws {
        // 1. Directional strikes must be POSITIVE on hit across all 4 heroes; heavy must stay clearly punishable on block.
        XCTAssertEqual(DuelWeaponInput.longPressTicks, 12, "Heavy long-press threshold must be crisp 200ms (12 ticks)")
        let directionalMoves: [DuelGame.Move] = [.weaponForward, .weaponUp, .weaponDown, .weaponBack, .kickForward, .kickBack]
        for hero in DuelGame.Hero.allCases {
            for move in directionalMoves {
                let d = DuelGame.data(move, hero: hero, ruleset: .shadowArena)
                XCTAssertGreaterThan(d.stunTicks, d.recovery,
                                     "\(hero).\(move) must be plus on hit (stun=\(d.stunTicks), rec=\(d.recovery))")
            }
            let heavy = DuelGame.data(.heavy, hero: hero, ruleset: .shadowArena)
            XCTAssertLessThanOrEqual(heavy.blockStunTicks, heavy.recovery - 12,
                                     "\(hero).heavy must remain strongly punishable on block")
        }
        // Faction kick differentiation & Xu Xiao weaponBack hyper-armor
        XCTAssertGreaterThan(DuelGame.data(.kickForward, hero: .gale, ruleset: .shadowArena).armorEnd, 0,
                             "Legion Xu Xiao kickForward must have Unbreakable hyper-armor")
        XCTAssertGreaterThan(DuelGame.data(.weaponBack, hero: .gale, ruleset: .shadowArena).armorEnd, 0,
                             "Legion Xu Xiao weaponBack must have Unbreakable hyper-armor")
        XCTAssertEqual(DuelGame.data(.kick, hero: .liu, ruleset: .shadowArena).hitCount, 2,
                       "Dynasty Emperor neutral kick must be a 2-hit martial combo")

        // 2. Manual crouch ducks cleanly under Emperor Shadow Dart, awards Perfect Evade, and round-trips replay state!
        var duckGame = DuelGame(hero: .wuYong, seed: 901, opponentHero: .liu, ruleset: .shadowArena)
        duckGame.step(.init(move: 0, vertical: -1), opponent: .init(weaponCommand: .ranged))
        XCTAssertTrue(duckGame.fighters[0].isCrouching, "Neutral down must enter manual crouch")
        var standCompare = DuelGame(hero: .wuYong, seed: 901, opponentHero: .liu, ruleset: .shadowArena)
        standCompare.step(.neutral, opponent: .init(weaponCommand: .ranged))
        XCTAssertFalse(standCompare.fighters[0].isCrouching)
        XCTAssertNotEqual(try DuelReplayStateEncoding.encode(duckGame),
                          try DuelReplayStateEncoding.encode(standCompare),
                          "Manual crouch state must be captured deterministically in replay encoding without schema change")
        let hpBeforeDart = duckGame.fighters[0].health
        var sawDartEvade = false
        for _ in 0..<55 {
            duckGame.step(.init(move: 0, vertical: -1), opponent: .neutral)
            if duckGame.events.contains(where: { if case .perfectEvade(defender: 0, _) = $0 { return true }; return false }) {
                sawDartEvade = true
            }
        }
        XCTAssertEqual(duckGame.fighters[0].health, hpBeforeDart, "Crouching fighter must take zero damage from ducked Shadow Dart")
        XCTAssertTrue(sawDartEvade, "Ducking an incoming ranged dart must award Perfect Evade")

        // 3. Crouch-blocking a low sweep takes 0 chip & 0 posture drain; standing auto-block takes heavy posture drain!
        var crouchBlock = closeArena(.gale, opponent: .wuYong, seed: 902)
        var standBlock = closeArena(.gale, opponent: .wuYong, seed: 902)
        let hpC0 = crouchBlock.fighters[0].health
        crouchBlock.step(.init(move: 0, vertical: -1), opponent: .init(weaponCommand: .weaponDown))
        standBlock.step(.neutral, opponent: .init(weaponCommand: .weaponDown))
        var crouchSawBlock = false
        var standSawBlock = false
        for _ in 0..<35 {
            crouchBlock.step(.init(move: 0, vertical: -1), opponent: .neutral)
            standBlock.step(.neutral, opponent: .neutral)
            if crouchBlock.events.contains(.blocked(defender: 0)) { crouchSawBlock = true }
            if standBlock.events.contains(.blocked(defender: 0)) { standSawBlock = true }
        }
        XCTAssertTrue(crouchSawBlock && standSawBlock)
        XCTAssertEqual(crouchBlock.fighters[0].health, hpC0, "Crouch-blocking a low sweep must take 0 chip")
        XCTAssertEqual(crouchBlock.fighters[0].guardMeter, 1000, "Crouch-blocking a low sweep must drain 0 guard posture")
        XCTAssertLessThan(standBlock.fighters[0].guardMeter, 850, "Standing auto-guard against a low sweep must take heavy posture drain")

        // 4. Close Forward-Hop Bypass crosses cleanly behind the opponent!
        var hopGame = closeArena(.wuYong, opponent: .gale, seed: 903)
        XCTAssertLessThan(hopGame.fighters[0].x, hopGame.fighters[1].x)
        hopGame.step(.init(move: 1, dashDirection: 1), opponent: .neutral)
        XCTAssertEqual(hopGame.fighters[0].attack?.move, .dashForward)
        XCTAssertGreaterThan(hopGame.fighters[0].invulnerable, 0, "Close forward-hop must grant bypass invulnerability")
        for _ in 0..<24 { hopGame.step(.neutral, opponent: .neutral) }
        XCTAssertGreaterThan(hopGame.fighters[0].x, hopGame.fighters[1].x,
                             "Close forward-hop bypass must cross behind the opponent cleanly")

        // 5. Close weaponForward against an attacking opponent must NOT be hijacked into a throw!
        var noHijack = DuelGame(hero: .wuYong, seed: 904, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<90 where abs(noHijack.fighters[1].x - noHijack.fighters[0].x) > DuelGame.throwMaxDistance - 90 {
            noHijack.step(.init(move: 1), opponent: .init(move: -1))
        }
        noHijack.step(.neutral, opponent: .init(weaponCommand: .heavy))
        XCTAssertEqual(noHijack.fighters[1].attack?.move, .heavy)
        noHijack.step(.init(weaponCommand: .weaponForward), opponent: .neutral)
        XCTAssertEqual(noHijack.fighters[0].attack?.move, .weaponForward,
                       "Close weaponForward against an actively attacking opponent must execute weaponForward instead of throw")

        // 6. Agile corner Wall-Jump: Wu Yong leaps off leftWall; Legion Xu Xiao does not.
        var agileCorner = DuelGame(hero: .wuYong, seed: 905, opponentHero: .gale, ruleset: .shadowArena)
        for _ in 0..<110 { agileCorner.step(.init(move: -1), opponent: .neutral) }
        let startCornerX = agileCorner.fighters[0].x
        XCTAssertLessThanOrEqual(startCornerX, DuelGame.leftWall + 360)
        agileCorner.step(.init(move: -1, taps: .jump), opponent: .neutral)
        agileCorner.step(.neutral, opponent: .neutral)
        XCTAssertGreaterThan(agileCorner.fighters[0].y, 0)
        XCTAssertGreaterThan(agileCorner.fighters[0].x, startCornerX + 100,
                             "Cornered agile hero jumping toward wall must spring forward off the wall")

        var legionCorner = DuelGame(hero: .gale, seed: 906, opponentHero: .wuYong, ruleset: .shadowArena)
        for _ in 0..<110 { legionCorner.step(.init(move: -1), opponent: .neutral) }
        legionCorner.step(.init(move: -1, taps: .jump), opponent: .neutral)
        legionCorner.step(.neutral, opponent: .neutral)
        XCTAssertLessThanOrEqual(legionCorner.fighters[0].velocityX, 0,
                                 "Legion hero must stay grounded in identity and not acrobatically wall-jump")
    }

    func testWave2SF4CombatParityUpgrades() {
        // 1. True SF4 Okizeme: standup invulnerability is 2f (not 20f god-mode), and Down+Dir/Double-Tap rolls out of knockdown!
        var oki = closeArena(.wuYong, opponent: .liu, seed: 951)
        oki.step(.init(move: 1), opponent: .init(weaponCommand: .kickDown))
        var sawKnockdown = false
        for _ in 0..<60 {
            oki.step(.init(move: 1), opponent: .neutral)
            if oki.fighters[0].knockdown > 0 { sawKnockdown = true; break }
        }
        XCTAssertTrue(sawKnockdown, "Low sweep must knock Wu Yong down")
        var rollBranch = oki
        while rollBranch.fighters[0].knockdown > 24 {
            rollBranch.step(.neutral, opponent: .neutral)
        }
        rollBranch.step(.init(move: 1, vertical: -1), opponent: .neutral)
        XCTAssertEqual(rollBranch.fighters[0].attack?.move, .rollForward, "Down+Forward during knockdown window must trigger wake-up roll")
        XCTAssertEqual(rollBranch.fighters[0].knockdown, 0)

        var standBranch = oki
        while standBranch.fighters[0].knockdown > 0 {
            standBranch.step(.neutral, opponent: .neutral)
        }
        XCTAssertLessThanOrEqual(standBranch.fighters[0].invulnerable, 2,
                                 "Natural SF4 standup must grant only 2f transition invulnerability, never 20f god-mode")
        XCTAssertTrue(DuelGame.data(.wakeupKick, hero: .wuYong, ruleset: .shadowArena).knockdown,
                      "Wake-up low kick must reward knockdown on clean counter")

        // 2. Blockstun Perfect Parry: pressing Guard during active blockstun opens the parry window and staggers attacker 32f!
        var parryGame = closeArena(.wuYong, opponent: .ember, seed: 952)
        // Ember attacks with multi-hit weaponForward while Wu Yong blocks Hit 1, then taps Guard during blockstun for Hit 2!
        for _ in 0..<12 { parryGame.step(.init(move: -1), opponent: .neutral) }
        parryGame.step(.neutral, opponent: .init(weaponCommand: .weaponForward))
        var sawBlockStunParryWindow = false
        for _ in 0..<35 {
            let inBlockStun = parryGame.fighters[0].guarding && parryGame.fighters[0].stun > 0
            parryGame.step(.init(guardHeld: inBlockStun), opponent: .neutral)
            if inBlockStun && parryGame.fighters[0].parryWindowTicks > 0 {
                sawBlockStunParryWindow = true
                break
            }
        }
        XCTAssertTrue(sawBlockStunParryWindow, "Fresh Guard tap during active blockstun must open the Perfect Parry window")

        // 3. Xu Xiao Shadow Chain grabs, yanks airborne, and slams victim into the ground at Greatsword sweet spot (~1.16m)
        var chainGame = DuelGame(hero: .gale, seed: 953, opponentHero: .wuYong, ruleset: .shadowArena)
        for _ in 0..<35 where abs(chainGame.fighters[1].x - chainGame.fighters[0].x) > 2200 {
            chainGame.step(.init(move: 1), opponent: .init(move: -1))
        }
        let startGap = abs(chainGame.fighters[1].x - chainGame.fighters[0].x)
        chainGame.step(.init(weaponCommand: .ranged), opponent: .init(move: -1))
        var snagged = false
        for _ in 0..<45 {
            chainGame.step(.neutral, opponent: .init(move: -1))
            if chainGame.events.contains(where: { if case .legionChainSnag(attacker: 0, _) = $0 { return true }; return false }) {
                snagged = true
                break
            }
        }
        XCTAssertTrue(snagged, "Xu Xiao ranged chain must snag advancing opponent")
        let endGap = abs(chainGame.fighters[1].x - chainGame.fighters[0].x)
        XCTAssertLessThan(endGap, startGap, "Chain snag must pull opponent closer")
        XCTAssertLessThanOrEqual(endGap, DuelLegionKingState.chainPullDistance + 220,
                                 "Chain snag must pull victim right into Greatsword juggle sweet spot")

        // 4. Shadow Beast Forward + Shadow executes 2-hit advancing Shadow Rift-Claw Lunge (.skill2)
        let beastSkill2 = DuelGame.data(.skill2, hero: .liu, ruleset: .shadowArena, isBeastForm: true)
        XCTAssertTrue(beastSkill2.isShadow && beastSkill2.breaksBlock && beastSkill2.hitCount == 2,
                      "Shadow Beast .skill2 must be a 2-hit unblockable Shadow Rift-Claw Lunge")

        // 5. Airborne diving .weaponDown resolves as overhead (.high) and breaks crouching block!
        var overheadGame = closeArena(.wuYong, opponent: .gale, seed: 954)
        overheadGame.step(.init(move: 1, taps: .jump), opponent: .init(move: 0, vertical: -1))
        for _ in 0..<5 { overheadGame.step(.neutral, opponent: .init(move: 0, vertical: -1)) }
        overheadGame.step(.init(weaponCommand: .weaponDown), opponent: .init(move: 0, vertical: -1))
        var landedCleanOnCrouch = false
        let hpBefore = overheadGame.fighters[1].health
        for _ in 0..<24 {
            overheadGame.step(.neutral, opponent: .init(move: 0, vertical: -1))
            if overheadGame.fighters[1].health < hpBefore && !overheadGame.events.contains(.blocked(defender: 1)) {
                landedCleanOnCrouch = true
                break
            }
        }
        XCTAssertTrue(landedCleanOnCrouch, "Airborne diving .weaponDown must act as an overhead and open up crouching guard")
    }

    func testWave10XuXiaoChainSlamReactiveThrowTechAndHitboxPrecision() {
        // 1. Xu Xiao Chain Grab -> Overhead Airborne Yank (peak >= 1200mm) -> Ground Slam (knockdown + bounce + guard break)
        var chain = DuelGame(hero: .gale, seed: 1001, opponentHero: .wuYong, ruleset: .shadowArena)
        let guardBeforeChain = chain.fighters[1].guardMeter
        chain.step(.init(weaponCommand: .ranged), opponent: .init(move: -1))
        var sawCapture = false
        var peakAirY = 0
        var sawSlam = false
        for _ in 0..<48 {
            chain.step(.neutral, opponent: .init(move: -1))
            if chain.activeLegionChainSlam() != nil { sawCapture = true }
            peakAirY = max(peakAirY, chain.fighters[1].y)
            if chain.events.contains(where: { if case .legionChainSnag(attacker: 0, _) = $0 { return true }; return false }) {
                sawSlam = true
                break
            }
        }
        XCTAssertTrue(sawCapture, "Xu Xiao chain must enter multi-phase isChainCaptured grab before slamming")
        XCTAssertGreaterThanOrEqual(peakAirY, 1200, "Chain yank must hoist opponent visibly airborne before ground slam")
        XCTAssertTrue(sawSlam, "Chain grab must culminate in ground slam event")
        XCTAssertGreaterThan(chain.fighters[1].knockdown, 30, "Chain slam must hard-knockdown victim on impact")
        XCTAssertLessThan(chain.fighters[1].guardMeter, guardBeforeChain - 180, "Chain slam must shatter victim guard posture")

        // 2. Reactive Stage-1 Throw Tech ("拆投!"): late defender press during clinch cancels throw with 0 damage!
        var tech = DuelGame(hero: .wuYong, seed: 1002, opponentHero: .ember, ruleset: .shadowArena)
        for _ in 0..<60 where !tech.canExecuteCloseThrow(side: 0) {
            tech.step(.init(move: 1), opponent: .init(move: -1))
        }
        XCTAssertTrue(tech.canExecuteCloseThrow(side: 0))
        let hp0 = tech.fighters[0].health, hp1 = tech.fighters[1].health
        tech.step(.init(move: 1, weaponCommand: .weaponForward), opponent: .neutral)
        var sawReactiveTech = false
        for _ in 0..<25 {
            let inClinch = tech.activeShadowArenaThrow().map { $0.attacker == 0 && $0.elapsed >= 2 } ?? false
            tech.step(.neutral, opponent: inClinch ? .init(weaponCommand: .weaponForward) : .neutral)
            if tech.events.contains(where: { if case .bladeClash = $0 { return true }; return false }) {
                sawReactiveTech = true
                break
            }
        }
        XCTAssertTrue(sawReactiveTech, "Pressing weapon/throw during Stage-1 clinch must trigger reactive Throw Tech")
        XCTAssertEqual(tech.fighters[0].health, hp0)
        XCTAssertEqual(tech.fighters[1].health, hp1)

        // 3. Sun Deng Back-Ascension Counter-Plunge connects instead of retreating out of range!
        var mk = closeArena(.ember, opponent: .gale, seed: 1003)
        mk.step(.init(weaponCommand: .ranged), opponent: .neutral)
        XCTAssertTrue(mk.monkeyKingState(0)?.isPerchedOnPillar == true)
        mk.step(.init(weaponCommand: .weaponBack), opponent: .init(move: -1))
        var backPlungeConnected = false
        for _ in 0..<38 {
            mk.step(.neutral, opponent: .init(move: -1))
            if mk.landedHits[0] > 0 { backPlungeConnected = true; break }
        }
        XCTAssertTrue(backPlungeConnected, "Sun Deng Back-Ascension counter-plunge must connect cleanly against advancing foe")

        // 4. Xu Xiao .weaponUp hits a crouching opponent cleanly without whiffing overhead!
        var crouchUp = closeArena(.gale, opponent: .wuYong, seed: 1004)
        let crouchHP = crouchUp.fighters[1].health
        crouchUp.step(.init(weaponCommand: .weaponUp), opponent: .init(move: 0, vertical: -1))
        var hitCrouching = false
        for _ in 0..<30 {
            crouchUp.step(.neutral, opponent: .init(move: 0, vertical: -1))
            if crouchUp.fighters[1].health < crouchHP || crouchUp.events.contains(.blocked(defender: 1)) {
                hitCrouching = true
                break
            }
        }
        XCTAssertTrue(hitCrouching, "Xu Xiao .weaponUp must make contact against crouching opponents instead of whiffing")

        // 5. Liu Quanwei Emperor Transformation burst hits at 2.35m (2350mm, matching 2.65m visual shockwave)!
        let emp = DuelGame(hero: .liu, seed: 1005, opponentHero: .ember, ruleset: .shadowArena)
        // Build energy to 100 via rapid close strikes or verify capsule sweep directly at 2350mm gap.
        let p0 = DuelGame.Fighter(hero: .liu, x: 3500, facing: 1)
        let p1 = DuelGame.Fighter(hero: .ember, x: 5850, facing: -1)
        let burstContact = DuelShadowArenaCollision.evaluateSweep(
            attacker: p0, defender: p1, move: .emperorTransform,
            chargeTicks: 0, activeAge: 1, activeDuration: 8, isBeastForm: false
        )
        XCTAssertNotNil(burstContact, "Emperor transformation shockwave must hit opponent at 2.35m matching 2.65m visual radius")
        XCTAssertEqual(emp.fighters[0].hero, .liu)
    }

    func testFourHeroPhase2UltimatesAndWuYongShunGokuSatsuPassThrough() {
        // 1. Wu Yong "瞬狱杀 · 极影穿身": charges into Shadow Form, triggers Up+Shadow -> .shogunShunGokuSatsu,
        // genuinely dashes straight THROUGH opponent's X to emerge behind their back, flips facing, and lands multi-hit!
        var wu = closeArena(.wuYong, opponent: .gale, seed: 43)
        for _ in 0..<480 {
            let gap = abs(wu.fighters[1].x - wu.fighters[0].x)
            let cmd: DuelWeaponCommand? = (gap < 1300 && wu.fighters[0].attack == nil &&
                wu.fighters[1].knockdown == 0 && wu.fighters[1].invulnerable == 0) ? .weapon : nil
            wu.step(.init(move: 1, weaponCommand: cmd), opponent: .init(move: -1))
            if wu.events.contains(.shogunShadowForm(fighter: 0)) {
                break
            }
        }
        while wu.fighters[0].attack != nil || wu.fighters[0].stun > 0 || wu.fighters[1].knockdown > 0 {
            wu.step(.neutral, opponent: .neutral)
        }
        XCTAssertTrue(wu.canCastPhase2Ultimate(side: 0), "Wu Yong must be eligible for Phase-2 Shun Goku Satsu in Shadow Form")
        let initialDir = wu.fighters[0].facing
        let hpBefore = wu.fighters[1].health
        let hitsBefore = wu.landedHits[0]
        wu.step(.init(vertical: 1, weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(wu.fighters[0].attack?.move, .shogunShunGokuSatsu)

        var passedBehindOpponent = false
        for _ in 0..<60 {
            wu.step(.neutral, opponent: .neutral)
            if (wu.fighters[0].x - wu.fighters[1].x) * initialDir > 250 {
                passedBehindOpponent = true
            }
            if wu.fighters[0].attack == nil { break }
        }
        XCTAssertTrue(passedBehindOpponent, "Wu Yong Shun Goku Satsu must dash straight THROUGH opponent to emerge behind their back")
        XCTAssertGreaterThan(wu.landedHits[0] - hitsBefore, 1, "Shun Goku Satsu must land multi-hit criss-cross slashes")
        XCTAssertLessThan(wu.fighters[1].health, hpBefore, "Shun Goku Satsu must deal damage after passing through opponent")

        // 2. Verify all 4 Phase-2 Ultimate collision capsules cleanly contact an opponent at combat spacing!
        for (hero, move, isBeast) in [
            (DuelGame.Hero.wuYong, DuelGame.Move.shogunShunGokuSatsu, false),
            (DuelGame.Hero.gale, DuelGame.Move.legionAbyssJudgement, false),
            (DuelGame.Hero.ember, DuelGame.Move.monkeySkyShatter, false),
            (DuelGame.Hero.liu, DuelGame.Move.emperorVoidCataclysm, true),
        ] {
            XCTAssertTrue(move.isPhase2Ultimate)
            XCTAssertTrue(move.isShadowSkill)
            let a = DuelGame.Fighter(hero: hero, x: 4000, facing: 1)
            let d = DuelGame.Fighter(hero: .wuYong, x: 5200, facing: -1)
            let data = DuelGame.data(move, hero: hero, chargeTicks: 0, ruleset: .shadowArena, isBeastForm: isBeast)
            XCTAssertTrue(data.breaksBlock, "\(move) must break guard")
            XCTAssertGreaterThanOrEqual(data.hitCount, 3, "\(move) must be a multi-hit SF4 finisher")
            let contact = DuelShadowArenaCollision.evaluateSweep(
                attacker: a, defender: d, move: move,
                chargeTicks: 0, activeAge: 2, activeDuration: data.active, isBeastForm: isBeast
            )
            XCTAssertNotNil(contact, "\(move) sweep capsule must hit at 1.2m range")
        }

        // 3. Neutral Shadow (no awkward Up-hold!) triggers Phase-2 Ultimate directly, and isPhase2UltimateCharged stays stable during attacks.
        var wuNeutral = closeArena(.wuYong, opponent: .gale, seed: 44)
        for _ in 0..<480 {
            let gap = abs(wuNeutral.fighters[1].x - wuNeutral.fighters[0].x)
            let cmd: DuelWeaponCommand? = (gap < 1300 && wuNeutral.fighters[0].attack == nil &&
                wuNeutral.fighters[1].knockdown == 0 && wuNeutral.fighters[1].invulnerable == 0) ? .weapon : nil
            wuNeutral.step(.init(move: 1, weaponCommand: cmd), opponent: .init(move: -1))
            if wuNeutral.events.contains(.shogunShadowForm(fighter: 0)) { break }
        }
        while wuNeutral.fighters[0].attack != nil || wuNeutral.fighters[0].stun > 0 || wuNeutral.fighters[1].knockdown > 0 {
            wuNeutral.step(.neutral, opponent: .neutral)
        }
        XCTAssertTrue(wuNeutral.isPhase2UltimateCharged(side: 0))
        wuNeutral.step(.init(weaponCommand: .shadow), opponent: .neutral)
        XCTAssertEqual(wuNeutral.fighters[0].attack?.move, .shogunShunGokuSatsu,
                       "Neutral Shadow must directly unleash Phase-2 Ultimate without awkward Up-hold")

        // 4. Whiffed jab in open air must NOT chain into cross (kills mindless button-mashing).
        var whiffMash = DuelGame(hero: .wuYong, seed: 91, opponentHero: .gale, ruleset: .shadowArena)
        whiffMash.step(.init(weaponCommand: .weapon), opponent: .neutral)
        XCTAssertEqual(whiffMash.fighters[0].attack?.move, .jab)
        var chainedOnWhiff = false
        for _ in 0..<45 {
            whiffMash.step(.init(weaponCommand: .weapon), opponent: .neutral)
            if whiffMash.fighters[0].attack?.move == .cross { chainedOnWhiff = true }
        }
        XCTAssertFalse(chainedOnWhiff, "Whiffed jab must not free-chain into cross")
    }

    func testRiftTowerSchoolSynergiesDailyChallengeRerollAndDojoMetaUpgrades() throws {
        // 1. All 4 Build School 2-piece synergies & exact Unity bitflags (1, 2, 4, 8)
        XCTAssertTrue(DuelRiftTower.activeSynergies(for: [.thunderParry]).isEmpty)
        XCTAssertEqual(DuelRiftTower.synergyBitmask(for: [.thunderParry]), 0)

        let thunderRelics: [DuelRiftRelic] = [.thunderParry, .lightningCombo]
        XCTAssertEqual(DuelRiftTower.activeSynergies(for: thunderRelics), [.thunder])
        XCTAssertEqual(DuelRiftTower.synergyBitmask(for: thunderRelics), 1 << 0)

        let allFourRelics: [DuelRiftRelic] = [
            .thunderParry, .executionBlade,
            .crimsonEdge, .titanImpact,
            .bloodMoon, .phoenixAsh,
            .shadowSurge, .windStep
        ]
        XCTAssertEqual(DuelRiftTower.activeSynergies(for: allFourRelics), DuelRiftBuildSchool.allCases)
        XCTAssertEqual(DuelRiftTower.synergyBitmask(for: allFourRelics), 0b1111)

        // 2. Global Daily Seeded Challenge determinism
        let d1 = Date(timeIntervalSince1970: 1_797_300_000)
        let d2 = Date(timeIntervalSince1970: 1_797_300_000 + 86_400)
        let c1a = DuelRiftTower.dailyChallenge(for: d1)
        let c1b = DuelRiftTower.dailyChallenge(for: d1)
        let c2 = DuelRiftTower.dailyChallenge(for: d2)
        XCTAssertEqual(c1a, c1b)
        XCTAssertNotEqual(c1a.dateKey, c2.dateKey)
        XCTAssertNotEqual(c1a.seed, c2.seed)
        XCTAssertGreaterThan(c1a.bonusHonor, 0)

        // 3. Relic Draft Reroll exhaustion & uniqueness
        var run = DuelRiftRunState(hero: .wuYong, seed: 4242, rerollsRemaining: 1)
        DuelRiftTower.completeCurrentFloor(
            run: &run,
            remainingHealth: 7000,
            maxHealth: 8100,
            parries: 2,
            guardBreaks: 1,
            damage: 8100
        )
        XCTAssertEqual(run.pendingDraftChoices.count, 3)
        let initialChoices = run.pendingDraftChoices
        XCTAssertTrue(DuelRiftTower.rerollDraft(in: &run))
        XCTAssertEqual(run.rerollsRemaining, 0)
        XCTAssertEqual(run.pendingDraftChoices.count, 3)
        XCTAssertEqual(Set(run.pendingDraftChoices).count, 3)
        XCTAssertNotEqual(run.pendingDraftChoices, initialChoices)
        XCTAssertFalse(DuelRiftTower.rerollDraft(in: &run), "Reroll must fail once rerollsRemaining hits 0")

        // 4. Persistent Dojo Meta-Upgrades purchase, caps & clear-heal bonus
        var progress = DuelRiftTowerProgress()
        progress.honorTokens = 2000
        XCTAssertEqual(progress.metaUpgrades.playerMetaDamageBps, 10000)
        XCTAssertEqual(progress.metaUpgrades.initialRerollsPerRun, 1)
        XCTAssertTrue(progress.purchaseMetaUpgrade(.bladeTemper))
        XCTAssertEqual(progress.metaUpgrades.bladeTemperLevel, 1)
        XCTAssertEqual(progress.metaUpgrades.playerMetaDamageBps, 10400)
        XCTAssertLessThan(progress.honorTokens, 2000)

        for _ in 0..<3 {
            XCTAssertTrue(progress.purchaseMetaUpgrade(.relicReroll))
        }
        XCTAssertEqual(progress.metaUpgrades.initialRerollsPerRun, 4)
        XCTAssertFalse(progress.purchaseMetaUpgrade(.relicReroll), "Must respect maxLevel cap")

        // 5. Backward-compatible JSON decoding for legacy saves without ABD fields
        let legacyProgressJSON = """
        {
          "highestFloorCleared": 4,
          "totalTowerClears": 0,
          "totalMatchesWon": 12,
          "totalParries": 19,
          "honorTokens": 320,
          "heroMasteryXP": {"wuYong": 450}
        }
        """
        let decoded = try JSONDecoder().decode(DuelRiftTowerProgress.self, from: Data(legacyProgressJSON.utf8))
        XCTAssertEqual(decoded.highestFloorCleared, 4)
        XCTAssertEqual(decoded.honorTokens, 320)
        XCTAssertEqual(decoded.metaUpgrades, DuelDojoMetaUpgrades())
        XCTAssertTrue(decoded.clearedDailyDateKeys.isEmpty)
    }
}

