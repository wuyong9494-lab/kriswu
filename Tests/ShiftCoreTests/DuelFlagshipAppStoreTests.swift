import XCTest
@testable import ShiftCore

final class DuelFlagshipAppStoreTests: XCTestCase {
    func testRollbackEngineBitwiseIdenticalUnderSixFrameJitterAndOutOfOrderDelivery() {
        let seed: UInt64 = 0xB1AD_E81F_0042
        let base = DuelGame(hero: .wuYong, difficulty: .challenging, mode: .versus, seed: seed, opponentHero: .gale, ruleset: .shadowArena)

        // Generate 220 ticks of varied two-player combat inputs (advances, strikes, rolls, parries, jumps).
        var p0Inputs: [DuelGame.Input] = []
        var p1Inputs: [DuelGame.Input] = []
        for t in 0..<220 {
            var a = DuelGame.Input.neutral
            var b = DuelGame.Input.neutral
            if t < 40 {
                a.move = 1; b.move = -1
            } else if t % 19 == 0 {
                a.taps = .light; a.move = 1
            } else if t % 23 == 0 {
                b.taps = .heavy
            } else if t % 31 == 0 {
                a.move = 1; a.vertical = -1 // roll forward
            } else if t % 29 == 0 {
                b.guardHeld = true
            } else if t % 17 == 0 {
                b.taps = .skill1
            } else {
                a.move = (t / 25).isMultiple(of: 2) ? 1 : -1
                b.move = (t / 20).isMultiple(of: 2) ? -1 : 1
            }
            p0Inputs.append(a)
            p1Inputs.append(b)
        }

        // Reference zero-latency lockstep simulation (1-frame input delay on both sides to match engine config).
        let delay = 1
        var ref = base
        for t in 0..<220 {
            let in0 = t >= delay ? p0Inputs[t - delay] : .neutral
            let in1 = t >= delay ? p1Inputs[t - delay] : .neutral
            ref.step(in0, opponent: in1)
        }

        // Rollback client for P0 receiving P1's packets delayed by 2..6 frames and occasionally out of order.
        var engine = DuelRollbackEngine(
            initialGame: base,
            seed: seed,
            configuration: .init(localSide: 0, inputDelayFrames: delay, maxRollbackFrames: 12, hashCheckIntervalFrames: 30)
        )
        var pendingPackets: [(deliverAt: Int, packet: DuelRollbackEngine.FramePacket)] = []

        for t in 0..<220 {
            let latency = 2 + ((t * 7) % 5) // 2..6 frames variable jitter
            pendingPackets.append((
                deliverAt: t + latency,
                packet: .init(frame: t + delay, input: p1Inputs[t])
            ))

            // Deliver all due packets (intentionally reversed order to exercise out-of-order arrival).
            let due = pendingPackets.filter { $0.deliverAt <= t }.reversed()
            pendingPackets.removeAll { $0.deliverAt <= t }
            for item in due {
                engine.receiveRemotePacket(item.packet)
            }

            _ = engine.advanceFrame(localInput: p0Inputs[t])
        }

        // Flush any remaining in-flight packets within rollback window so final frame settles authoritatively.
        for item in pendingPackets where item.packet.frame < 220 {
            engine.receiveRemotePacket(item.packet)
        }

        XCTAssertGreaterThan(engine.telemetry.rollbackCount, 0, "Jittered combat must exercise rollback resimulation")
        XCTAssertEqual(engine.telemetry.desyncCount, 0)
        XCTAssertEqual(DuelRollbackEngine.stateHash(for: engine.currentGame), DuelRollbackEngine.stateHash(for: ref))
        XCTAssertEqual(engine.currentGame.fighters[0].x, ref.fighters[0].x)
        XCTAssertEqual(engine.currentGame.fighters[1].x, ref.fighters[1].x)
        XCTAssertEqual(engine.currentGame.fighters[0].health, ref.fighters[0].health)
        XCTAssertEqual(engine.currentGame.fighters[1].health, ref.fighters[1].health)

        // Server-authoritative replay verification from exported transcript.
        let transcript = engine.exportTranscript()
        let verified = DuelRollbackEngine.verifyTranscript(transcript, initialGame: base)
        XCTAssertEqual(verified.stateHash, DuelRollbackEngine.stateHash(for: ref))
    }

    func testRollbackEngineDetectsDesyncHashMismatch() {
        let seed: UInt64 = 777
        let base = DuelGame(hero: .wuYong, difficulty: .challenging, mode: .versus, seed: seed, opponentHero: .ember, ruleset: .shadowArena)
        var engine = DuelRollbackEngine(
            initialGame: base,
            seed: seed,
            configuration: .init(localSide: 0, inputDelayFrames: 0, maxRollbackFrames: 8, hashCheckIntervalFrames: 1)
        )
        _ = engine.advanceFrame(localInput: .neutral)
        // Deliver frame 0 packet with bogus state hash -> must record desync!
        engine.receiveRemotePacket(.init(frame: 0, input: .init(move: 1), stateHash: 0xDEAD_BEEF_CAFE_BABE))
        XCTAssertGreaterThan(engine.telemetry.desyncCount, 0)
    }

    func testPerfectEvadeTriggersOnTimedRollThroughIncomingStrike() {
        var game = DuelGame(hero: .wuYong, difficulty: .challenging, mode: .versus, seed: 42, opponentHero: .gale, ruleset: .shadowArena)
        // Walk both fighters into clean melee strike range (~1.15m apart).
        for _ in 0..<80 {
            if abs(game.fighters[1].x - game.fighters[0].x) <= 1150 { break }
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        // Let guard settle briefly.
        for _ in 0..<5 { game.step(.neutral, opponent: .neutral) }

        let startHP = game.fighters[0].health
        let startEnergy = game.fighters[0].energy

        // Enemy starts a light slash; player rolls forward right as the blade sweeps through!
        let galeJabStartup = DuelGame.data(.jab, hero: .gale, ruleset: .shadowArena).startup
        let rollTriggerTick = max(1, galeJabStartup - 4)
        var attackIn = DuelGame.Input.neutral
        attackIn.taps = .light
        game.step(.neutral, opponent: attackIn)

        var sawPerfectEvade = false
        for tick in 1..<(galeJabStartup + 14) {
            var p1In = DuelGame.Input.neutral
            if tick == rollTriggerTick {
                p1In.move = 1
                p1In.vertical = -1
            }
            game.step(p1In, opponent: .neutral)
            if game.events.contains(where: {
                if case .perfectEvade(let def, let atk) = $0 { return def == 0 && atk == 1 }
                return false
            }) {
                sawPerfectEvade = true
                break
            }
        }

        XCTAssertTrue(sawPerfectEvade, "Rolling through an enemy active strike within the opening evade window must trigger .perfectEvade")
        XCTAssertEqual(game.fighters[0].health, startHP, "Perfect Evade must prevent all incoming damage")
        XCTAssertGreaterThan(game.fighters[0].energy, startEnergy, "Perfect Evade must reward shadow energy")
    }

    func testComboTrialCatalogAndTrackerCompletion() {
        let all = DuelComboTrial.allTrials
        XCTAssertEqual(all.count, 16, "4 heroes x 4 progressive trials = 16 trials")
        XCTAssertEqual(Set(all.map(\.id)).count, 16, "All trial IDs must be unique")

        // Verify Perfect Parry trial completes through a real live combat Perfect Parry!
        let parryTrial = DuelComboTrial.trials(for: .wuYong)[1]
        var tracker = DuelComboTrialTracker(trial: parryTrial)
        var game = DuelGame(hero: .wuYong, difficulty: .challenging, mode: .versus, seed: 9, opponentHero: .gale, ruleset: .shadowArena)
        for _ in 0..<80 {
            if abs(game.fighters[1].x - game.fighters[0].x) <= 1150 { break }
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        let galeJabStartup = DuelGame.data(.jab, hero: .gale, ruleset: .shadowArena).startup
        let parryTriggerTick = max(1, galeJabStartup - 3)
        var atk = DuelGame.Input.neutral
        atk.taps = .light
        game.step(.init(move: 1), opponent: atk)
        XCTAssertFalse(tracker.observe(game: game))

        var triggeredCompletion = false
        for tick in 1..<(galeJabStartup + 12) {
            var def = DuelGame.Input.neutral
            if tick >= parryTriggerTick { def.guardHeld = true } else { def.move = 1 }
            game.step(def, opponent: .neutral)
            if tracker.observe(game: game) {
                triggeredCompletion = true
                break
            }
        }
        XCTAssertTrue(triggeredCompletion, "Live Perfect Parry must complete the Perfect Parry Combo Trial")
        XCTAssertTrue(tracker.completed)
        XCTAssertEqual(tracker.progressText, "试炼达成")
    }

    func testWuYongParryEmpowersNextWeaponIntoUnblockableCrimsonFlash() {
        let wuTalent = DuelHeroTalentLoadout(tier1: .left, tier2: .left, tier3: .none)
        var game = DuelGame(
            hero: .wuYong, difficulty: .challenging, mode: .versus, seed: 101,
            opponentHero: .gale, ruleset: .shadowArena, talents: [wuTalent, .standard]
        )
        for _ in 0..<80 {
            if abs(game.fighters[1].x - game.fighters[0].x) <= 1150 { break }
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        let galeJabStartup = DuelGame.data(.jab, hero: .gale, ruleset: .shadowArena).startup
        let parryTriggerTick = max(1, galeJabStartup - 3)
        var atk = DuelGame.Input.neutral
        atk.taps = .light
        game.step(.init(move: 1), opponent: atk)

        var parried = false
        for tick in 1..<(galeJabStartup + 12) {
            var def = DuelGame.Input.neutral
            if tick >= parryTriggerTick { def.guardHeld = true } else { def.move = 1 }
            game.step(def, opponent: .neutral)
            if game.fighters[0].parryEmpowerTicks > 0 {
                parried = true
                break
            }
        }
        XCTAssertTrue(parried, "Wu Yong Tier 1 Left Perfect Parry must grant parryEmpowerTicks")

        // Let opponent recover from 8f hitStop + 32f Perfect Parry stagger into active guard, then swing Wu Yong's light weapon: it must SHATTER guard!
        for _ in 0..<44 { game.step(.neutral, opponent: .init(guardHeld: true)) }
        XCTAssertGreaterThan(game.fighters[0].parryEmpowerTicks, 0)
        var counterSlash = DuelGame.Input.neutral
        counterSlash.taps = .light
        game.step(counterSlash, opponent: .init(guardHeld: true))
        var brokeGuard = false
        for _ in 0..<28 {
            game.step(.neutral, opponent: .init(guardHeld: true))
            if game.events.contains(where: { if case .guardBreak(let d) = $0 { return d == 1 }; return false }) {
                brokeGuard = true
                break
            }
        }
        XCTAssertTrue(brokeGuard, "Parry-empowered Wu Yong weapon strike must shatter enemy guard into Unblockable Crimson Flash")
        XCTAssertEqual(game.fighters[0].parryEmpowerTicks, 0, "Parry empower buff must be consumed on hit")
    }

    func testLiuQuanweiTwinRapidShadowDartVolley() {
        let liuTalent = DuelHeroTalentLoadout(tier1: .right, tier2: .none, tier3: .none)
        var game = DuelGame(
            hero: .liu, difficulty: .challenging, mode: .versus, seed: 202,
            opponentHero: .wuYong, ruleset: .shadowArena, talents: [liuTalent, .standard]
        )
        var ranged = DuelGame.Input.neutral
        ranged.taps = .skill1
        game.step(ranged, opponent: .neutral)
        var maxDarts = 0
        for _ in 0..<30 {
            game.step(.neutral, opponent: .neutral)
            let darts = game.projectiles.filter { $0.owner == 0 && $0.kind == .emperorShadowDart }.count
            maxDarts = max(maxDarts, darts)
        }
        XCTAssertEqual(maxDarts, 2, "Liu Quanwei Tier 1 Right (疾影双镖) must fire Twin Rapid Shadow Dart Volley")
    }

    func testSunDengStaffSpinReflectsIncomingEnemyProjectile() {
        let monkeyTalent = DuelHeroTalentLoadout(tier1: .right, tier2: .none, tier3: .none)
        var game = DuelGame(
            hero: .ember, difficulty: .challenging, mode: .versus, seed: 303,
            opponentHero: .liu, ruleset: .shadowArena, talents: [monkeyTalent, .standard]
        )
        // Opponent (Liu, index 1) fires a shadow dart toward Sun Deng (index 0).
        var dartInput = DuelGame.Input.neutral
        dartInput.taps = .skill1
        game.step(.neutral, opponent: dartInput)

        var reflected = false
        var spinStarted = false
        for _ in 0..<45 {
            var p0 = DuelGame.Input.neutral
            if !spinStarted, let incoming = game.projectiles.first(where: { $0.owner == 1 }),
               abs(incoming.x - game.fighters[0].x) <= 1350 {
                // Back + Weapon directional chord triggers .weaponBack staff spin!
                p0.weaponCommand = .weaponBack
                spinStarted = true
            }
            game.step(p0, opponent: .neutral)
            if game.projectiles.contains(where: { $0.owner == 0 && $0.direction == 1 }) {
                reflected = true
                break
            }
        }
        XCTAssertTrue(reflected, "Sun Deng Tier 1 Right (如意反震) Back+Weapon Staff Spin must reflect enemy projectiles back at caster")
    }

    func testXuXiaoEarlyHeavySuperArmorAbsorbsHitFromFrameFive() {
        let galeTalent = DuelHeroTalentLoadout(tier1: .right, tier2: .none, tier3: .left)
        var game = DuelGame(
            hero: .gale, difficulty: .challenging, mode: .versus, seed: 404,
            opponentHero: .wuYong, ruleset: .shadowArena, talents: [galeTalent, .standard]
        )
        for _ in 0..<80 {
            if abs(game.fighters[1].x - game.fighters[0].x) <= 1100 { break }
            game.step(.init(move: 1), opponent: .init(move: -1))
        }
        // Start Xu Xiao's Heavy Greatsword; opponent swings a quick jab 1 tick later so impact lands during early frames (5..12).
        var heavyIn = DuelGame.Input.neutral
        heavyIn.taps = .heavy
        game.step(heavyIn, opponent: .neutral)

        var jabIn = DuelGame.Input.neutral
        jabIn.taps = .light
        game.step(.neutral, opponent: jabIn)

        var absorbedWithArmor = false
        for _ in 0..<24 {
            game.step(.neutral, opponent: .neutral)
            if game.events.contains(where: { if case .shogunArmorAbsorbed(let d) = $0 { return d == 0 }; return false }) {
                absorbedWithArmor = true
                break
            }
        }
        XCTAssertTrue(absorbedWithArmor, "Xu Xiao Tier 1 Right (铁壁霸体) must grant early Heavy Super-Armor from frame 5")
    }

    func testGoldenSixtySecondPrologueFullProgressionAndSkip() {
        var prologue = DuelPrologueState()
        XCTAssertTrue(prologue.isActive)
        XCTAssertEqual(prologue.beat, .threeHitPressure)

        // Beat 1: land 3 hits
        XCTAssertFalse(prologue.observe(events: [.hit(attacker: 0, damage: 120)], enemyAttackingWindup: false, playerShadowActive: false))
        XCTAssertFalse(prologue.observe(events: [.hit(attacker: 0, damage: 120)], enemyAttackingWindup: false, playerShadowActive: false))
        XCTAssertTrue(prologue.observe(events: [.hit(attacker: 0, damage: 140)], enemyAttackingWindup: false, playerShadowActive: false))
        XCTAssertEqual(prologue.beat, .slowMoParry)

        // Beat 2: enemy attack windup activates slow-mo parry cue; Perfect Parry advances to Beat 3
        XCTAssertFalse(prologue.observe(events: [], enemyAttackingWindup: true, playerShadowActive: false))
        XCTAssertTrue(prologue.slowMoParryPromptActive)
        XCTAssertTrue(prologue.observe(events: [.perfectParry(defender: 0, attacker: 1)], enemyAttackingWindup: true, playerShadowActive: false))
        XCTAssertFalse(prologue.slowMoParryPromptActive)
        XCTAssertEqual(prologue.beat, .shadowAwakening)

        // Beat 3: Shadow Awakening completes Prologue and grants +300 Mastery XP
        XCTAssertTrue(prologue.observe(events: [.shogunShadowForm(fighter: 0)], enemyAttackingWindup: false, playerShadowActive: true))
        XCTAssertEqual(prologue.beat, .completed)
        XCTAssertFalse(prologue.isActive)
        XCTAssertEqual(prologue.xpAwarded, DuelPrologueState.completionXPReward)

        // Verify 1-tap skip works cleanly from Beat 1
        var skippable = DuelPrologueState()
        skippable.skip()
        XCTAssertTrue(skippable.skipped)
        XCTAssertFalse(skippable.isActive)
    }

    func testDamascusModalAndFormantAudioSynthesisPreservesContract() {
        XCTAssertEqual(DuelOriginalAudioPCM.Cue.allCases.count, 36, "Audio PCM cue contract must stay pinned at 36 cues")
        for cue: DuelOriginalAudioPCM.Cue in [.blockClang, .vocalEffortLight, .vocalHurt, .hitHeavy, .criticalHit] {
            let pcm = DuelOriginalAudioPCM.samples(for: cue)
            XCTAssertGreaterThan(pcm.count, 1000)
            XCTAssertTrue(pcm.allSatisfy { $0.isFinite && abs($0) <= 1.0 })
            let peak = pcm.map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.25, "Synthesized cue \(cue.rawValue) must produce crisp audible peak")
        }
    }

    func testOpeningFloorOneRelicDraftAndRestoredHeroNames() {
        XCTAssertEqual(DuelGame.Hero.wuYong.name, "吴庸")
        XCTAssertEqual(DuelGame.Hero.gale.name, "徐骁")
        XCTAssertEqual(DuelGame.Hero.ember.name, "孙登")
        XCTAssertEqual(DuelGame.Hero.liu.name, "刘泉纬")

        var run = DuelRiftRunState(hero: .wuYong, seed: 0x2026_0002, rerollsRemaining: 1)
        XCTAssertEqual(run.currentFloor, 1)
        XCTAssertTrue(run.relics.isEmpty)

        DuelRiftTower.prepareOpeningDraft(in: &run)
        XCTAssertEqual(run.pendingDraftChoices.count, 3)
        let firstDraft = run.pendingDraftChoices

        XCTAssertTrue(DuelRiftTower.rerollDraft(in: &run))
        XCTAssertEqual(run.rerollsRemaining, 0)
        XCTAssertEqual(run.pendingDraftChoices.count, 3)
        XCTAssertNotEqual(run.pendingDraftChoices, firstDraft)

        let picked = run.pendingDraftChoices[0]
        DuelRiftTower.chooseOpeningRelic(picked, in: &run)
        XCTAssertEqual(run.currentFloor, 1, "Opening relic draft must keep player on Floor 1")
        XCTAssertEqual(run.relics, [picked])
        XCTAssertTrue(run.pendingDraftChoices.isEmpty)
        XCTAssertFalse(picked.school.shortTag.isEmpty)
    }

    func testToggleableHeadgearBitmaskAndLabelsForAllFourHeroes() {
        var mask = 0
        for hero in DuelGame.Hero.allCases {
            XCTAssertTrue(DuelHeroHeadgear.isWorn(for: hero, hiddenMask: mask), "All heroes should wear headgear by default")
            XCTAssertFalse(DuelHeroHeadgear.title(for: hero).isEmpty)
            XCTAssertTrue(DuelHeroHeadgear.shortActionLabel(for: hero, worn: true).contains("已戴"))
            XCTAssertTrue(DuelHeroHeadgear.shortActionLabel(for: hero, worn: false).contains("已摘"))
            XCTAssertTrue(DuelHeroHeadgear.pauseButtonLabel(for: hero, worn: true).hasPrefix("摘下"))
            XCTAssertTrue(DuelHeroHeadgear.pauseButtonLabel(for: hero, worn: false).hasPrefix("戴上"))
        }

        // Removing Wu Yong's Kasa + Oni mask must not hide any other hero's headgear.
        mask = DuelHeroHeadgear.toggling(for: .wuYong, in: mask)
        XCTAssertFalse(DuelHeroHeadgear.isWorn(for: .wuYong, hiddenMask: mask))
        XCTAssertTrue(DuelHeroHeadgear.isWorn(for: .gale, hiddenMask: mask))
        XCTAssertTrue(DuelHeroHeadgear.isWorn(for: .ember, hiddenMask: mask))
        XCTAssertTrue(DuelHeroHeadgear.isWorn(for: .liu, hiddenMask: mask))

        // Removing Xu Xiao's War Helm keeps Wu Yong hidden and leaves Sun Deng & Liu worn.
        mask = DuelHeroHeadgear.setting(worn: false, for: .gale, in: mask)
        XCTAssertFalse(DuelHeroHeadgear.isWorn(for: .wuYong, hiddenMask: mask))
        XCTAssertFalse(DuelHeroHeadgear.isWorn(for: .gale, hiddenMask: mask))
        XCTAssertTrue(DuelHeroHeadgear.isWorn(for: .ember, hiddenMask: mask))
        XCTAssertTrue(DuelHeroHeadgear.isWorn(for: .liu, hiddenMask: mask))

        // Putting Wu Yong's headgear back on clears only Wu Yong's bit.
        mask = DuelHeroHeadgear.setting(worn: true, for: .wuYong, in: mask)
        XCTAssertTrue(DuelHeroHeadgear.isWorn(for: .wuYong, hiddenMask: mask))
        XCTAssertFalse(DuelHeroHeadgear.isWorn(for: .gale, hiddenMask: mask))
    }
}


