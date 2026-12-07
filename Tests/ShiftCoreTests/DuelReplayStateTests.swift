import XCTest
@testable import ShiftCore

final class DuelReplayStateTests: XCTestCase {
    private typealias Encoding = DuelReplayStateEncoding
    private typealias Fixture = DuelWeaponTestFixtures

    func testSameSeedAndInputReplayProducesIdenticalLaboratoryBytes() throws {
        for hero in DuelGame.Hero.allCases {
            let catalog = hero == .wuYong
                ? try DuelWeaponTestFixtures.withForwardWalk(DuelWeaponTestFixtures.erlangCatalog(opponent: .liu)) : nil
            for difficulty in DuelGame.Difficulty.allCases {
                var a = DuelGame(hero: hero, difficulty: difficulty, seed: 812, weaponCatalog: catalog)
                var b = DuelGame(hero: hero, difficulty: difficulty, seed: 812, weaponCatalog: catalog)
                for tick in 0..<600 {
                    let input = DuelGame.Input(move: tick % 110 < 65 ? 1 : -1, guardHeld: tick % 100 > 80,
                        taps: tick % 41 == 0 ? .skill1 : tick % 23 == 0 ? .light : [],
                        weaponCommand: tick % 23 == 0 ? .weapon : nil)
                    a.step(input); b.step(input)
                    XCTAssertEqual(try Encoding.encode(a), try Encoding.encode(b), "\(hero) tick \(tick)")
                }
                XCTAssertGreaterThan(a.frame, 0)
            }
        }
    }

    func testBothEquippedHeroOrdersReplayIdenticallyWithSeededAI() throws {
        for hero in [DuelGame.Hero.ember, .liu] {
            for difficulty in DuelGame.Difficulty.allCases {
                var a = DuelGame(hero: hero, difficulty: difficulty, seed: 812, weaponCatalog: Fixture.catalog())
                var b = DuelGame(hero: hero, difficulty: difficulty, seed: 812, weaponCatalog: Fixture.catalog())
                for tick in 0..<240 {
                    let input = DuelGame.Input(move: tick % 70 < 40 ? 1 : -1,
                        guardHeld: tick % 100 > 80, taps: tick % 83 == 0 ? .jump : [],
                        weaponCommand: tick % 37 == 0 ? .weapon : tick % 53 == 0 ? .kick : nil)
                    a.step(input); b.step(input)
                    XCTAssertEqual(try Encoding.encode(a), try Encoding.encode(b), "\(hero) tick \(tick)")
                }
                let fight = try XCTUnwrap(a.weaponFight)
                XCTAssertEqual(fight.profiles.map(\.hero), [hero, hero == .ember ? .liu : .ember])
                XCTAssertEqual(try Encoding.encode(fight), try Encoding.encode(XCTUnwrap(b.weaponFight)))
            }
        }
    }

    func testStateChangeAndInvisibleRNGChangeProduceDifferentBytes() throws {
        var game = DuelGame(seed: 7)
        let before = try Encoding.encode(game)
        game.step(.init(move: 1), opponent: .neutral)
        XCTAssertNotEqual(before, try Encoding.encode(game))
        let otherSeed = DuelGame(seed: 8)
        XCTAssertEqual(DuelGame(seed: 7).fighters, otherSeed.fighters)
        XCTAssertNotEqual(before, try Encoding.encode(otherSeed), "RNG matters before the next AI decision")

        let equipped = DuelGame(hero: .ember, seed: 7, weaponCatalog: Fixture.catalog())
        let different = DuelGame(hero: .ember, seed: 8, weaponCatalog: Fixture.catalog())
        XCTAssertEqual(equipped.fighters, different.fighters)
        XCTAssertNotEqual(try Encoding.encode(XCTUnwrap(equipped.weaponFight)),
                          try Encoding.encode(XCTUnwrap(different.weaponFight)))
        XCTAssertNotEqual(try Encoding.encode(equipped), try Encoding.encode(different))
    }

    func testPausedCancellationChangesInvisibleEquippedQueueInBothOrders() throws {
        for hero in [DuelGame.Hero.ember, .liu] {
            var queued = DuelGame(hero: hero, mode: .practice, weaponCatalog: Fixture.catalog())
            queued.step(.init(weaponCommand: .weapon), opponent: .neutral)
            queued.step(.init(weaponCommand: .kick), opponent: .neutral)
            var cancelled = queued
            cancelled.cancelBufferedInputs()
            XCTAssertEqual(queued.fighters, cancelled.fighters)
            XCTAssertEqual(queued.frame, cancelled.frame)
            XCTAssertEqual(queued.events, cancelled.events)
            XCTAssertNotEqual(try Encoding.encode(queued), try Encoding.encode(cancelled))
            XCTAssertNotEqual(try Encoding.encode(XCTUnwrap(queued.weaponFight)),
                              try Encoding.encode(XCTUnwrap(cancelled.weaponFight)))
            let fight = try XCTUnwrap(queued.weaponFight)
            let kick = try XCTUnwrap(fight.profiles[0].clip(command: .kick)?.name)
            var playedQueuedKick = false
            for _ in 0..<40 {
                queued.step(.neutral, opponent: .neutral); cancelled.step(.neutral, opponent: .neutral)
                playedQueuedKick = playedQueuedKick || queued.fighters[0].weaponPose?.clip == kick
                XCTAssertNotEqual(cancelled.fighters[0].weaponPose?.clip, kick)
            }
            XCTAssertTrue(playedQueuedKick, "The hidden queue must be real, not a no-op cancellation")
        }
    }

    func testPausedCancellationChangesLaboratoryHitStopMailboxBytes() throws {
        var queued = laboratoryContact()
        XCTAssertGreaterThan(queued.hitStop, 0)
        queued.step(.init(taps: .heavy), opponent: .neutral)
        var cancelled = queued
        cancelled.cancelBufferedInputs()
        XCTAssertEqual(queued.fighters, cancelled.fighters)
        XCTAssertEqual(queued.frame, cancelled.frame)
        XCTAssertEqual(queued.hitStop, cancelled.hitStop)
        XCTAssertEqual(queued.events, cancelled.events)
        XCTAssertNotEqual(try Encoding.encode(queued), try Encoding.encode(cancelled))
    }

    func testCancelledLaboratoryComboLinkIsEncodedWithoutUndoingCurrentMove() throws {
        var queued = laboratoryContact()
        for _ in 0..<10 where queued.hitStop > 0 { queued.step(.neutral, opponent: .neutral) }
        queued.step(.init(taps: .light), opponent: .neutral)
        XCTAssertEqual(queued.fighters[0].attack?.comboQueued, true)
        var cancelled = queued
        cancelled.cancelBufferedInputs()
        XCTAssertEqual(cancelled.fighters[0].attack?.comboQueued, false)
        XCTAssertEqual(queued.fighters[0].attack?.move, cancelled.fighters[0].attack?.move)
        XCTAssertEqual(queued.fighters[0].attack?.age, cancelled.fighters[0].attack?.age)
        XCTAssertNotEqual(try Encoding.encode(queued), try Encoding.encode(cancelled))
    }

    private func laboratoryContact() -> DuelGame {
        var game = DuelGame()
        for _ in 0..<24 { game.step(.init(move: 1), opponent: .init(move: -1)) }
        game.step(.init(taps: .light), opponent: .neutral)
        for _ in 0..<20 where game.hitStop == 0 { game.step(.neutral, opponent: .neutral) }
        return game
    }

    func testCatalogTracksRolesAndComboChangesCannotHideBehindUnchangedAssetSHA() throws {
        let original = Fixture.catalog()
        let trackChanged = try Fixture.changing(original) { profiles in
            var clips = profiles[0]["clips"] as! [[String: Any]]
            var tracks = clips[0]["tracks"] as! [String: Any]
            var root = tracks["root"] as! [[Double]]
            root[1][0] = 0.125
            tracks["root"] = root; clips[0]["tracks"] = tracks; profiles[0]["clips"] = clips
        }
        let rolesChanged = try Fixture.changing(original) { profiles in
            var roles = profiles[0]["roles"] as! [String: String]
            roles["weapon1"] = "katana_heavy"; profiles[0]["roles"] = roles
        }
        let combosChanged = try Fixture.changing(original) { profiles in
            profiles[0]["comboLinks"] = [["from": "katana_weapon", "to": "katana_weapon2", "sourceFrame": 4]]
        }
        let baseline = DuelGame(hero: .ember, weaponCatalog: original)
        for changed in [trackChanged, rolesChanged, combosChanged] {
            try changed.validate()
            XCTAssertEqual(original.profiles.map(\.sha256), changed.profiles.map(\.sha256))
            let game = DuelGame(hero: .ember, weaponCatalog: changed)
            XCTAssertEqual(baseline.fighters, game.fighters)
            XCTAssertNotEqual(try Encoding.encode(baseline), try Encoding.encode(game))
            XCTAssertNotEqual(try Encoding.encodeCatalog(original), try Encoding.encodeCatalog(changed))
        }
    }

    func testDictionaryInsertionOrderCannotChangeCanonicalCatalogBytes() throws {
        let catalog = Fixture.catalog()
        func reordered(_ reversed: Bool) -> DuelWeaponCatalog {
            let profiles = catalog.profiles.map { p -> DuelWeaponProfile in
                var roles: [String: String] = [:]
                let keys = p.roles.keys.sorted()
                for key in reversed ? Array(keys.reversed()) : keys { roles[key] = p.roles[key] }
                return .init(id: p.id, hero: p.hero, faction: p.faction, resourceName: p.resourceName,
                    bytes: p.bytes, sha256: p.sha256, bodyID: p.bodyID, weaponID: p.weaponID,
                    activeWeaponSides: p.activeWeaponSides, roles: roles, clips: p.clips, comboLinks: p.comboLinks)
            }
            return .init(schemaVersion: catalog.schemaVersion, previewFramesPerSecond: catalog.previewFramesPerSecond,
                         sourceFramesPerSecond: catalog.sourceFramesPerSecond, profiles: profiles)
        }
        let forward = reordered(false), backward = reordered(true)
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(try Encoding.encodeCatalog(forward), try Encoding.encodeCatalog(backward))
        XCTAssertEqual(try Encoding.encode(DuelGame(weaponCatalog: forward)),
                       try Encoding.encode(DuelGame(weaponCatalog: backward)))
    }


    func testInitialGameGoldenPinsTheCompleteFieldOrder() throws {
        // Independent signed-64/little-endian reference fixture, not JSON or a Swift hash.
        // Schema 29 / rules 33: adds Fighter.parryEmpowerTicks (+16 B) and mechanism-changing talents.
        let fighterTail = "01" + String(repeating: "00", count: 8) + "7e04000000000000" + String(repeating: "00", count: 64)
        let hex = [
            "4455454c535441541d00230001000000000200000000ac0d00000000000000000000000000000000000000000000010000",
            "0000000000e803000000000000e803000000000000640000000000000000000000000000000000000000000000000000",
            "00000000000000000000000000000000000000000000000000",
            fighterTail,
            "0164190000000000000000000000000000000000000000",
            "0000ffffffffffffffffe803000000000000e80300000000000064000000000000000000000000000000000000000000",
            "000000000000000000000000000000000000000000000000000000000000",
            fighterTail,
            "0000000000000000000000000000100e0000",
            "000000000200000000000000000000000000000000000000000000000000000000000000020000000000000000000000",
            "0000000000000000020000000000000000000000000000000000000000020000000000020000000103",
            String(repeating: "00", count: 57),
            "0101",
            String(repeating: "00", count: 97),
            "02000000", String(repeating: "00", count: 16), // guardRecoveryTicks: [0, 0]
            "02000000", String(repeating: "00", count: 16), // comboCount: [0, 0]
            "07000000000000000000000000",
            String(repeating: "00", count: 31),
            String(repeating: "00", count: 8), // botHeld.dashDirection: 0
            "0200000000000000000000000000000000",
            "000000",
            "020000000000", // bufferedCommands: [nil, nil]
            "02000000", String(repeating: "00", count: 16), // bufferedTicks: [0, 0]
            "02000000", String(repeating: "00", count: 16), // bufferedCommandTicks: [0, 0]
            "02000000", String(repeating: "00", count: 16), // bufferedCommandVerticals: [0, 0]
            "0100",
            "00", // matchFormat: .solo1v1
            "02000000", "0000", // talents: [.standard, .standard]
            "02000000", "00000000", "00000000", // squadRosters: [[], []]
            "02000000", String(repeating: "00", count: 16), // squadIndices: [0, 0]
            "00", // practiceDummyMode: .stand
            "06000000", String(repeating: "ff", count: 48), // playerMoveHistory: [-1 x 6]
            "02000000", String(repeating: "00", count: 16) // squadCarryoverHealth: [0, 0]
        ].joined()
        let chars = Array(hex)
        let expected = stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...($0 + 1)]), radix: 16)! }
        XCTAssertEqual(try Encoding.encode(DuelGame(seed: 7)), Data(expected))
    }

    func testSyntheticDiagnosticSizesStayExplicit() throws {
        let catalog = Fixture.catalog()
        let game = DuelGame(weaponCatalog: catalog)
        // Measured by an independent schema-size calculation, also pinned here.
        // Schema 27 adds Fighter parryWindowTicks/parryCooldownTicks (+32 B) = 892 B.
        // Schema 28 adds Fighter evadeWindowTicks/evadeCooldownTicks (+32 B) = 924 B.
        // Schema 29 adds Fighter parryEmpowerTicks (+16 B) = 940 B.
        XCTAssertEqual(try Encoding.encode(DuelGame()).count, 940)
        // Schema 4 added two nil Pangu-profile markers, the two optional
        // runtime states (6 bytes), and the 232-byte empty spatial state.
        // Schema 6 adds two nil throw-profile markers, a two-entry nil state
        // array (6 bytes), and two explicit knockdown clocks (20 bytes).
        // Schema 7 adds 18 x 3 nil clip/track markers + 2 nil Triad
        // profile markers (56 B); empty Triad states/space and round counter
        // (100 B), two previous source poses (87 B) and facings (20 B).
        // The same unpublished schema also adds 18 nil COM-track markers
        // (18 B), two nil source-throw states (6 B), and two 64-bit source
        // throw-ban clocks with their array length (20 B).
        // Authored pelvis adds one nil marker after COM in each of 18 clips.
        // The source stance clock (8 B) and two nil stance entries (6 B)
        // follow roundNumber; no new catalog or bare laboratory-game fields.
        // Schema 10 adds 18 x 4 nil end-event/toe/head markers and 2 nil
        // Erlang-rule markers (74 B) to this source-free catalog fixture.
        // Schema 13 adds two absent D13 binding markers (2 B).
        XCTAssertEqual(try Encoding.encodeCatalog(catalog).count, 65_564)
        // Schema 8 adds the two-entry nil root-victim state array (6 B).
        // Schema 9 adds two nil pending source-shard stun IDs (4 + 2 B).
        // Empty Erlang runtime adds two nil states (6 B), clocks/model array
        // (20 B), two nested contact/release arrays (24 B) and dog timers (20 B).
        // Schema 11 adds the absent optional Imperial heavy pair (one byte).
        // Schema 12 adds 16 bytes per source pose and two nil scale states (6 B).
        // Schema 13 also adds nil D13 state/start arrays (12 B) and two
        // fractional health remainders with their array length (20 B).
        // Schema 14 adds two fractional healing remainders and their length (20 B).
        // Schema 23 adds Fighter velocityX/juggleHits/frozenTicks (+48 B to weaponFight, +104 B to combined game).
        // Schema 25 adds bufferedTicks/bufferedCommandTicks/bufferedCommandVerticals (+60 B to combined game).
        // Schema 26 adds Phase C matchFormat/talents/squad/practice/habit fields (+112 B to combined game).
        // Schema 27 adds Fighter parryWindowTicks/parryCooldownTicks (+32 B to weaponFight, +64 B to combined game).
        // Schema 28 adds Fighter evadeWindowTicks/evadeCooldownTicks (+32 B to weaponFight, +64 B to combined game).
        // Schema 29 adds Fighter parryEmpowerTicks (+16 B to weaponFight, +32 B to combined game).
        XCTAssertEqual(try Encoding.encode(XCTUnwrap(game.weaponFight)).count, 66_953)
        XCTAssertEqual(try Encoding.encode(game).count, 67_837)
    }

    func testCanonicalScalarsHaveFixedGoldenByteOrderAndLengths() throws {
        var writer = try DuelReplayStateWriter(kind: 1)
        try writer.int(-2); try writer.u64(0x0123456789abcdef); try writer.double(0.25)
        try writer.string("é"); try writer.optional(nil as Int?) { try $0.int($1) }
        try writer.optional(7) { try $0.int($1) }
        XCTAssertEqual(Array(writer.data), [
            0x44, 0x55, 0x45, 0x4c, 0x53, 0x54, 0x41, 0x54, 29, 0, 35, 0, 1,
            0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff,
            0xef, 0xcd, 0xab, 0x89, 0x67, 0x45, 0x23, 0x01,
            0, 0, 0, 0, 0, 0, 0xd0, 0x3f,
            2, 0, 0, 0, 0xc3, 0xa9, 0, 1, 7, 0, 0, 0, 0, 0, 0, 0
        ])
    }

    func testFloatingBitPatternsAreNotRoundedOrNormalized() throws {
        for bits in [UInt64(0), 0x8000000000000000, 0x7ff8000000000001, 0x7ff8000000000002,
                            0x7ff0000000000000, 0x3ff0000000000001] {
            var writer = try DuelReplayStateWriter(kind: 2)
            try writer.double(Double(bitPattern: bits))
            let expected = (0..<8).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
            XCTAssertEqual(Array(writer.data.suffix(8)), expected)
        }
    }

    func testEncodingFailsClosedAtEachBoundWithoutTruncating() throws {
        var writer = try DuelReplayStateWriter(kind: 1, byteLimit: 13)
        XCTAssertThrowsError(try writer.u8(0)) { XCTAssertEqual($0 as? Encoding.Failure, .byteLimit) }
        writer = try DuelReplayStateWriter(kind: 1)
        XCTAssertThrowsError(try writer.string(String(repeating: "é", count: 2049))) {
            XCTAssertEqual($0 as? Encoding.Failure, .stringLimit)
        }
        XCTAssertThrowsError(try writer.array(Array(repeating: 0, count: Encoding.maximumCollectionCount + 1)) {
            try $0.int($1)
        }) { XCTAssertEqual($0 as? Encoding.Failure, .collectionLimit) }
        XCTAssertThrowsError(try writer.array([1, 2, 3], limit: 2) { try $0.int($1) }) {
            XCTAssertEqual($0 as? Encoding.Failure, .collectionLimit)
        }
        writer = try DuelReplayStateWriter(kind: 1, byteLimit: 13 + 4 + 3)
        try writer.string("abc")
        XCTAssertEqual(writer.data.count, 20)
        XCTAssertThrowsError(try writer.bool(false))
    }

    func testExplicitEnumTagsAndPayloadKindsArePinned() throws {
        var writer = try DuelReplayStateWriter(kind: 1)
        for hero in [DuelGame.Hero.ember, .gale, .liu, .wuYong] { try writer.hero(hero) }
        for difficulty in [DuelGame.Difficulty.learning, .challenging, .master] { try writer.difficulty(difficulty) }
        for mode in [DuelGame.Mode.versus, .practice, .tutorial] { try writer.mode(mode) }
        for move in [DuelGame.Move.jab, .cross, .finisher, .heavy, .skill1, .skill2, .ultimate,
                     .shogunFierceReprisal, .shogunDespotism, .inquisitorLightSpin, .midnightRemoval,
                     .weaponForward, .weaponUp, .weaponDown, .weaponBack,
                     .kick, .kickForward, .kickUp, .kickDown, .kickBack,
                     .throwForward, .throwBack, .wakeupKick, .rollForward, .rollBack,
                     .dashForward, .dashBack,
                     .inquisitorLightUp, .inquisitorLightForward, .inquisitorLightDown,
                     .emperorTransform, .emperorBeastShadowJump,
                     .legionShadowChain, .legionShadowForward, .legionShadowDown,
                     .monkeyAscensionPlunge, .monkeyHeavenlyPillar,
                     .shogunShunGokuSatsu, .legionAbyssJudgement,
                     .monkeySkyShatter, .emperorVoidCataclysm] { try writer.move(move) }
        for command in [DuelWeaponCommand.weapon, .weaponForward, .weaponUp, .weaponDown, .weaponBack,
                        .heavy, .kick, .kickForward, .kickUp, .kickDown, .kickBack, .shadow, .ranged] {
            try writer.command(command)
        }
        XCTAssertEqual(Array(writer.data.dropFirst(13)),
                       [0, 1, 2, 3, 0, 1, 2, 0, 1, 2,
                        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24,
                        25, 26, 27, 28, 29,
                        30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40,
                        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
        let events: [DuelGame.Event] = [.hit(attacker: 0, damage: 75), .blocked(defender: 1),
            .guardBreak(defender: 1), .whiff(attacker: 0), .jumped(player: 0), .roundEnded(winner: nil),
            .grappleStarted(attacker: 0), .grappleSlam(attacker: 0), .grappleReleased(attacker: 0), .grappleClash,
            .shogunShadowForm(fighter: 0), .shogunCataclysm(fighter: 0), .shogunCataclysmStrike(attacker: 0, damage: 400),
            .shogunCompanionHit(owner: 0, damage: 75), .shogunArmorAbsorbed(defender: 0),
            .shogunRevived(fighter: 0), .shogunCritical(attacker: 0, damage: 300),
            .inquisitorStigmataApplied(defender: 1), .inquisitorStigmataFlash(attacker: 0, damage: 135),
            .inquisitorFormOfLight(fighter: 0), .nonnaFlameForm(fighter: 0),
            .nonnaWolfHit(owner: 0, damage: 95), .nonnaOwlHit(owner: 0, damage: 70, returned: false),
            .nonnaTrueShapeExecute(attacker: 0, damage: 240), .midnightShadowShift(fighter: 0),
            .midnightBlinkCounter(attacker: 0, damage: 150), .midnightRemovalStrike(attacker: 0, damage: 230),
            .headHit(attacker: 0, damage: 280), .criticalHit(attacker: 0, damage: 360),
            .chipDamage(attacker: 0, damage: 30), .throwHit(attacker: 0, damage: 300, backThrow: true),
            .inquisitorSalvationEcho(attacker: 0, x: 5200, damage: 192),
            .counterHit(attacker: 0, damage: 180), .bladeClash(x: 5000, y: 1180),
            .wallSplat(defender: 1), .inquisitorSalvationStrike(attacker: 0, x: 5200, damage: 324),
            .inquisitorLightFormBroken(defender: 1), .nonnaTrueShapeStrike(attacker: 0, damage: 280),
            .midnightNocturneBurst(attacker: 0, damage: 310),
            .emperorTransformed(fighter: 0, damage: 210), .emperorLifesteal(fighter: 0, healed: 68),
            .legionChainSnag(attacker: 0, damage: 128), .legionDarkIncarnation(fighter: 0),
            .monkeyAscensionPerch(fighter: 0), .monkeyPerchEvade(fighter: 0),
            .monkeyPillarSlam(attacker: 0, damage: 244),
            .squadTagIn(side: 1, hero: .gale)]
        for (tag, event) in events.enumerated() {
            var eventWriter = try DuelReplayStateWriter(kind: 1)
            try eventWriter.event(event)
            XCTAssertEqual(eventWriter.data[13], UInt8(tag))
        }
        for (tag, phase) in [DuelGame.Phase.fighting, .roundBreak(winner: nil, remaining: 120),
                             .matchOver(winner: 0)].enumerated() {
            var phaseWriter = try DuelReplayStateWriter(kind: 1)
            try phaseWriter.phase(phase)
            XCTAssertEqual(phaseWriter.data[13], UInt8(tag))
        }
        for (tag, kind) in [DuelWeaponFight.Contact.Kind.hit, .block].enumerated() {
            var contactWriter = try DuelReplayStateWriter(kind: 2)
            try contactWriter.contact(.init(kind: kind, attacker: 0, position: .init(), direction: 1,
                                            heavy: false, usesWeapon: true))
            XCTAssertEqual(contactWriter.data[13], UInt8(tag))
        }
        let game = DuelGame(weaponCatalog: Fixture.catalog())
        XCTAssertEqual(try Encoding.encode(game)[12], 1)
        XCTAssertEqual(try Encoding.encode(XCTUnwrap(game.weaponFight))[12], 2)
        XCTAssertEqual(try Encoding.encodeCatalog(Fixture.catalog())[12], 3)
    }
}
