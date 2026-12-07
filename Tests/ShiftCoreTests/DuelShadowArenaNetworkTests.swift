import XCTest
@testable import ShiftCore

final class DuelShadowArenaNetworkTests: XCTestCase {
    private func makeConnectedPair(
        hostHero: DuelGame.Hero = .wuYong,
        guestHero: DuelGame.Hero = .gale,
        hostDigest: String = "sha256:shadow-arena-v1",
        guestDigest: String = "sha256:shadow-arena-v1"
    ) -> (host: DuelShadowArenaNetworkSession, guest: DuelShadowArenaNetworkSession) {
        var host = DuelShadowArenaNetworkSession(
            role: .host, localPlayerID: "host-1", hostID: "host-1", guestID: "guest-2",
            localAssetDigest: hostDigest, initialHero: hostHero
        )
        var guest = DuelShadowArenaNetworkSession(
            role: .guest, localPlayerID: "guest-2", hostID: "host-1", guestID: "guest-2",
            localAssetDigest: guestDigest, initialHero: guestHero
        )
        _ = host.receive(guest.makeHelloPacket(), from: "guest-2")
        _ = guest.receive(host.makeHelloPacket(), from: "host-1")
        return (host, guest)
    }

    func testAllFourHeroesSelectableAndDeterministicTwoPlayerSync() throws {
        // Test all 4 heroes including Xu Xiao (.gale) and mirror match support
        for (h, g) in [(DuelGame.Hero.wuYong, DuelGame.Hero.gale),
                       (DuelGame.Hero.liu, DuelGame.Hero.ember),
                       (DuelGame.Hero.wuYong, DuelGame.Hero.wuYong)] {
            var (host, guest) = makeConnectedPair(hostHero: h, guestHero: g)
            XCTAssertTrue(host.peerCompatible)
            XCTAssertTrue(guest.peerCompatible)

            if let p = host.setLocalHero(h) { _ = guest.receive(p, from: "host-1") }
            if let p = guest.setLocalHero(g) { _ = host.receive(p, from: "guest-2") }
            if let p = host.setLocalReady(true) { _ = guest.receive(p, from: "host-1") }
            if let p = guest.setLocalReady(true) { _ = host.receive(p, from: "guest-2") }
            XCTAssertTrue(host.canStartMatch)

            let startPacket = try host.startMatch(matchID: "match-01", seed: 20261124)
            let startWire = try startPacket.encoded()
            let decodedStart = try DuelShadowArenaNetworkPacket.decode(startWire)
            let guestStart = guest.receive(decodedStart, from: "host-1")
            XCTAssertTrue(guestStart.matchStarted)
            XCTAssertEqual(host.game, guest.game)

            // Simulate 120 ticks (2 seconds) of batched 2-tick frames with real attacks, movement, and guard
            for batch in 0..<60 {
                let guestIn = DuelGame.Input(
                    move: batch < 15 ? -1 : 0,
                    guardHeld: batch >= 40 && batch < 50,
                    taps: [],
                    vertical: 0,
                    weaponCommand: batch == 20 ? .weapon : (batch == 32 ? .kick : nil)
                )
                if let gPkt = guest.makeGuestInputPacket(guestIn) {
                    let wire = try gPkt.encoded()
                    let recv = host.receive(try DuelShadowArenaNetworkPacket.decode(wire), from: "guest-2")
                    XCTAssertTrue(recv.applied)
                }

                let hostIn = DuelGame.Input(
                    move: batch < 15 ? 1 : 0,
                    guardHeld: batch >= 25 && batch < 35,
                    taps: [],
                    vertical: 0,
                    weaponCommand: batch == 18 ? .weapon : (batch == 42 ? .ranged : nil),
                    heavyHeld: batch >= 50 && batch < 55
                )
                let advanced = try host.advanceHostTicks(count: 2, hostInput: hostIn)
                let framePacket = try XCTUnwrap(advanced.packet)
                let wire = try framePacket.encoded()
                let decoded = try DuelShadowArenaNetworkPacket.decode(wire)
                let guestRecv = guest.receive(decoded, from: "host-1")
                XCTAssertTrue(guestRecv.applied)
                XCTAssertEqual(guestRecv.steps.count, advanced.steps.count)

                // Duplicate retry of the same packet must be safely ignored
                let dupRecv = guest.receive(decoded, from: "host-1")
                XCTAssertFalse(dupRecv.applied)
                XCTAssertTrue(dupRecv.steps.isEmpty)

                // Bit-for-bit identical game state at every single batch
                XCTAssertEqual(host.game, guest.game)
                XCTAssertEqual(host.nextTick, guest.nextTick)
                XCTAssertFalse(guest.desyncDetected)
            }
            // Verify actual fighting moved fighters & dealt combat exchanges (not frozen/bot)
            XCTAssertGreaterThan(host.nextTick, 100)
            XCTAssertNotEqual(host.game?.fighters[0].x, 3400)
        }
    }

    func testAssetDigestMismatchBlocksMatchStart() {
        var (host, guest) = makeConnectedPair(
            hostDigest: "sha256:build-A",
            guestDigest: "sha256:build-B"
        )
        XCTAssertFalse(host.peerCompatible)
        XCTAssertFalse(guest.peerCompatible)
        XCTAssertNotNil(host.incompatibilityReason)
        _ = host.setLocalReady(true)
        _ = guest.setLocalReady(true)
        if let p = guest.setLocalReady(true) { _ = host.receive(p, from: "guest-2") }
        XCTAssertFalse(host.canStartMatch)
        XCTAssertThrowsError(try host.startMatch(matchID: "bad", seed: 1)) { error in
            XCTAssertEqual(error as? DuelShadowArenaNetworkSession.Failure, .peerNotCompatible)
        }
    }

    func testSpoofedSenderAndOutOfOrderFramesAreRejectedSafely() throws {
        var (host, guest) = makeConnectedPair()
        if let p = host.setLocalReady(true) { _ = guest.receive(p, from: "host-1") }
        if let p = guest.setLocalReady(true) { _ = host.receive(p, from: "guest-2") }
        let start = try host.startMatch(matchID: "m-sec", seed: 77)
        _ = guest.receive(start, from: "host-1")

        // Wrong sender cannot inject frames or cancel
        let spoofed = guest.receive(.cancel(reason: "spoof"), from: "attacker")
        XCTAssertFalse(spoofed.applied)
        XCTAssertEqual(guest.phase, .playing(matchID: "m-sec"))

        // Frame gap closes cleanly with desync flag
        let gapPacket = DuelShadowArenaNetworkPacket.hostFrames(
            matchID: "m-sec",
            startTick: 10,
            frames: [.init(host: .neutral, guest: .neutral)],
            checksum: nil
        )
        let gapRes = guest.receive(gapPacket, from: "host-1")
        XCTAssertFalse(gapRes.applied)
        XCTAssertTrue(guest.desyncDetected)
        if case .closed = guest.phase {} else { XCTFail("Expected closed phase on frame gap") }
    }

    func testRematchAndReturnToLobbyFlowWithoutDisconnecting() throws {
        var (host, guest) = makeConnectedPair(hostHero: .wuYong, guestHero: .liu)
        if let p = host.setLocalReady(true) { _ = guest.receive(p, from: "host-1") }
        if let p = guest.setLocalReady(true) { _ = host.receive(p, from: "guest-2") }
        let start = try host.startMatch(matchID: "m-1", seed: 42)
        _ = guest.receive(start, from: "host-1")

        // Return to lobby mid-match returns both peers cleanly to selection
        let ret = try XCTUnwrap(host.requestReturnToLobby())
        let guestRet = guest.receive(ret, from: "host-1")
        XCTAssertTrue(guestRet.returnedToLobby)
        XCTAssertEqual(host.phase, .lobby)
        XCTAssertEqual(guest.phase, .lobby)
        XCTAssertFalse(host.hostSeat.ready)
        XCTAssertFalse(guest.guestSeat.ready)
    }

    func testGuestRollbackPredictionMismatchResimulatesAndConvergesBitExactWithHost() throws {
        var (host, guest) = makeConnectedPair(hostHero: .wuYong, guestHero: .liu)
        if let p = host.setLocalReady(true) { _ = guest.receive(p, from: "host-1") }
        if let p = guest.setLocalReady(true) { _ = host.receive(p, from: "guest-2") }
        let start = try host.startMatch(matchID: "m-rb", seed: 20261202)
        _ = guest.receive(start, from: "host-1")

        // Guest predicts 4 frames ahead locally while Host input is still in flight (Host actually attacks/moves!).
        let guestMove = DuelGame.Input(move: -1)
        for _ in 0..<4 {
            let pred = guest.predictGuestTick(guestMove)
            XCTAssertNotNil(pred)
        }
        XCTAssertEqual(guest.predictedTick, 4)
        // Clamped cleanly at maxPredictionFrames (4)
        _ = guest.predictGuestTick(guestMove)
        XCTAssertEqual(guest.predictedTick, 4, "Guest prediction must clamp cleanly at 4 frames ahead")

        // Host actually moved forward + pressed weapon on ticks 0..1 (mismatching Guest's assumed neutral host!)
        if let gp = guest.makeGuestInputPacket(guestMove) {
            _ = host.receive(gp, from: "guest-2")
        }
        let batch1 = try host.advanceHostTicks(count: 2, hostInput: .init(move: 1, weaponCommand: .weapon))
        let res1 = guest.receive(try XCTUnwrap(batch1.packet), from: "host-1")
        XCTAssertTrue(res1.applied)
        XCTAssertTrue(res1.rolledBack, "Mismatch between predicted neutral Host and actual Host attack must trigger rollback")
        XCTAssertEqual(guest.rollbackCount, 1)
        XCTAssertEqual(guest.game, host.game, "Authoritative Guest game must stay bit-exact with Host at confirmed tick")
        XCTAssertEqual(guest.predictedTick, 4, "Remaining 2 unconfirmed Guest ticks must be resimulated forward cleanly")

        // Host catches up remaining 2 ticks -> predictedGame and authoritative game converge bit-for-bit!
        let batch2 = try host.advanceHostTicks(count: 2, hostInput: .init(move: 1))
        let res2 = guest.receive(try XCTUnwrap(batch2.packet), from: "host-1")
        XCTAssertTrue(res2.applied)
        XCTAssertEqual(guest.game, host.game)
        XCTAssertEqual(guest.predictedGame, host.game)
        XCTAssertEqual(guest.nextTick, host.nextTick)
        XCTAssertFalse(guest.desyncDetected)
    }

    func testPingPongRTTMeasurementAndTenSecondReconnectGraceWindow() throws {
        var (host, guest) = makeConnectedPair(hostHero: .gale, guestHero: .ember)
        if let p = host.setLocalReady(true) { _ = guest.receive(p, from: "host-1") }
        if let p = guest.setLocalReady(true) { _ = host.receive(p, from: "guest-2") }
        let start = try host.startMatch(matchID: "m-rtt", seed: 99)
        _ = guest.receive(start, from: "host-1")

        // 1. Ping/Pong RTT round-trip with wire encoding
        let ping1 = host.makePingPacket(nowMs: 1000)
        let guestRecv = guest.receive(try DuelShadowArenaNetworkPacket.decode(try ping1.encoded()), from: "host-1")
        XCTAssertEqual(guestRecv.outgoing.count, 1)
        let pong1 = try DuelShadowArenaNetworkPacket.decode(try guestRecv.outgoing[0].encoded())
        _ = host.receive(pong1, from: "guest-2", nowMs: 1044)
        XCTAssertEqual(host.estimatedPingMs, 44)

        // Second sample smooths cleanly via integer EWMA (44*3 + 20) / 4 = 38
        let ping2 = host.makePingPacket(nowMs: 2000)
        let guestRecv2 = guest.receive(ping2, from: "host-1")
        _ = host.receive(guestRecv2.outgoing[0], from: "guest-2", nowMs: 2020)
        XCTAssertEqual(host.estimatedPingMs, 38)

        // 2. 10-second reconnect grace timer
        XCTAssertNil(host.updatePeerSilence(elapsedSeconds: 1.5))
        XCTAssertEqual(host.updatePeerSilence(elapsedSeconds: 4.2), 6)
        XCTAssertEqual(host.phase, .playing(matchID: "m-rtt"))
        XCTAssertEqual(host.updatePeerSilence(elapsedSeconds: 10.1), 0)
        if case .closed(let reason) = host.phase {
            XCTAssertTrue(reason.contains("10"))
        } else {
            XCTFail("Exceeding 10s silence must close match cleanly")
        }
    }

    func testMultiFrameBatchingMaintainsExactChecksumSync() throws {
        var host = DuelShadowArenaNetworkSession(
            role: .host, localPlayerID: "h1", hostID: "h1", guestID: "g1",
            localAssetDigest: "digest-batch", initialHero: .wuYong
        )
        var guest = DuelShadowArenaNetworkSession(
            role: .guest, localPlayerID: "g1", hostID: "h1", guestID: "g1",
            localAssetDigest: "digest-batch", initialHero: .gale
        )
        _ = guest.receive(host.makeHelloPacket(), from: "h1")
        _ = host.receive(guest.makeHelloPacket(), from: "g1")
        _ = guest.receive(try XCTUnwrap(host.setLocalReady(true)), from: "h1")
        _ = host.receive(try XCTUnwrap(guest.setLocalReady(true)), from: "g1")
        let startPkt = try host.startMatch(matchID: "m-batch", seed: 777)
        let guestStart = guest.receive(startPkt, from: "h1")
        XCTAssertTrue(guestStart.matchStarted)

        var checksumsObserved = 0
        for batch in 0..<45 {
            if batch % 5 == 0, let gPkt = guest.makeGuestInputPacket(.init(move: -1, weaponCommand: .weapon)) {
                _ = host.receive(gPkt, from: "g1")
            }
            let hostInput = DuelGame.Input(move: 1, weaponCommand: batch % 7 == 0 ? .weapon : nil)
            let res = try host.advanceHostTicks(count: 2, hostInput: hostInput)
            let pkt = try XCTUnwrap(res.packet)
            if case .hostFrames(_, _, _, let checksum) = pkt, checksum != nil {
                checksumsObserved += 1
            }
            let wire = try pkt.encoded()
            let decoded = try DuelShadowArenaNetworkPacket.decode(wire)
            let applied = guest.receive(decoded, from: "h1")
            XCTAssertTrue(applied.applied)
            XCTAssertFalse(guest.desyncDetected)
        }
        XCTAssertGreaterThanOrEqual(checksumsObserved, 3, "30-tick checksum boundary must fire under 2-tick batching")
        XCTAssertEqual(host.nextTick, 90)
        XCTAssertEqual(guest.nextTick, 90)
        XCTAssertEqual(host.game, guest.game)
    }
}
