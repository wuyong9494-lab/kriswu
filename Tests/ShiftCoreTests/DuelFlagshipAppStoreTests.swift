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
        var attackIn = DuelGame.Input.neutral
        attackIn.taps = .light
        game.step(.neutral, opponent: attackIn)

        var sawPerfectEvade = false
        for tick in 1..<28 {
            var p1In = DuelGame.Input.neutral
            if tick == 4 {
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
        var atk = DuelGame.Input.neutral
        atk.taps = .light
        game.step(.init(move: 1), opponent: atk)
        XCTAssertFalse(tracker.observe(game: game))

        var triggeredCompletion = false
        for tick in 1..<26 {
            var def = DuelGame.Input.neutral
            if tick >= 6 { def.guardHeld = true } else { def.move = 1 }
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
}
