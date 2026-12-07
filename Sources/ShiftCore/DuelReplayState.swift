import Foundation

/// Canonical diagnostic bytes, not a save format, network packet, or cryptographic
/// digest. See docs/fighter-replay-state-encoding.md before changing this schema.
/// Full equipped profiles are included: asset SHA strings alone do not verify
/// the roles, combo links and collision tracks used by the simulation.
public enum DuelReplayStateEncoding {
    public static let schemaVersion: UInt16 = 29
    /// Bump when simulation semantics/constants change, even without new fields.
    public static let rulesVersion: UInt16 = 35
    public static let maximumBytes = 64 * 1024 * 1024
    public static let maximumStringBytes = 4096
    public static let maximumCollectionCount = 16_384

    public enum Failure: Error, Equatable {
        case byteLimit, stringLimit, collectionLimit
    }

    public static func encode(_ game: DuelGame) throws -> Data {
        var writer = try DuelReplayStateWriter(kind: 1)
        try game.appendReplayState(to: &writer)
        return writer.data
    }

    public static func encode(_ fight: DuelWeaponFight) throws -> Data {
        var writer = try DuelReplayStateWriter(kind: 2)
        try fight.appendReplayState(to: &writer)
        return writer.data
    }

    /// Separate full catalog bytes for a caller that later uses a platform SHA.
    /// This does not assert resource authentication or replace catalog.validate().
    public static func encodeCatalog(_ catalog: DuelWeaponCatalog) throws -> Data {
        var writer = try DuelReplayStateWriter(kind: 3)
        try writer.int(catalog.schemaVersion)
        try writer.int(catalog.previewFramesPerSecond)
        try writer.optional(catalog.sourceFramesPerSecond) { try $0.double($1) }
        try writer.array(catalog.profiles, limit: 2) { try $0.profile($1) }
        return writer.data
    }
}

/// All integers have explicit widths and little-endian byte order. Floating
/// values retain their exact IEEE-754 bitPattern, including signed zero and NaN
/// payloads. No rounding/normalization, native memory layout, Hasher or reflection.
struct DuelReplayStateWriter {
    private(set) var data = Data()
    private let byteLimit: Int

    init(kind: UInt8, byteLimit: Int = DuelReplayStateEncoding.maximumBytes) throws {
        self.byteLimit = min(byteLimit, DuelReplayStateEncoding.maximumBytes)
        for byte in [UInt8(0x44), 0x55, 0x45, 0x4c, 0x53, 0x54, 0x41, 0x54] { try u8(byte) } // DUELSTAT
        try u16(DuelReplayStateEncoding.schemaVersion)
        try u16(DuelReplayStateEncoding.rulesVersion)
        try u8(kind)
    }

    private func require(_ count: Int) throws {
        guard count >= 0, count <= byteLimit, data.count <= byteLimit - count else {
            throw DuelReplayStateEncoding.Failure.byteLimit
        }
    }
    mutating func u8(_ value: UInt8) throws { try require(1); data.append(value) }
    mutating func u16(_ value: UInt16) throws {
        try require(2)
        for shift in stride(from: 0, to: 16, by: 8) { data.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
    mutating func u32(_ value: UInt32) throws {
        try require(4)
        for shift in stride(from: 0, to: 32, by: 8) { data.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
    mutating func u64(_ value: UInt64) throws {
        try require(8)
        for shift in stride(from: 0, to: 64, by: 8) { data.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
    mutating func int(_ value: Int) throws { try u64(UInt64(bitPattern: Int64(value))) }
    mutating func bool(_ value: Bool) throws { try u8(value ? 1 : 0) }
    mutating func double(_ value: Double) throws { try u64(value.bitPattern) }
    mutating func string(_ value: String) throws {
        let bytes = value.utf8
        guard bytes.count <= DuelReplayStateEncoding.maximumStringBytes else {
            throw DuelReplayStateEncoding.Failure.stringLimit
        }
        try u32(UInt32(bytes.count)); try require(bytes.count); data.append(contentsOf: bytes)
    }
    mutating func optional<T>(_ value: T?, _ encode: (inout Self, T) throws -> Void) throws {
        try bool(value != nil)
        if let value { try encode(&self, value) }
    }
    mutating func array<T>(_ values: [T], limit: Int = DuelReplayStateEncoding.maximumCollectionCount,
                           _ encode: (inout Self, T) throws -> Void) throws {
        guard values.count <= min(limit, DuelReplayStateEncoding.maximumCollectionCount) else {
            throw DuelReplayStateEncoding.Failure.collectionLimit
        }
        try u32(UInt32(values.count))
        for value in values { try encode(&self, value) }
    }

    mutating func hero(_ value: DuelGame.Hero) throws {
        switch value { case .ember: try u8(0); case .gale: try u8(1); case .liu: try u8(2); case .wuYong: try u8(3) }
    }
    mutating func difficulty(_ value: DuelGame.Difficulty) throws {
        switch value { case .learning: try u8(0); case .challenging: try u8(1); case .master: try u8(2) }
    }
    mutating func mode(_ value: DuelGame.Mode) throws {
        switch value { case .versus: try u8(0); case .practice: try u8(1); case .tutorial: try u8(2) }
    }
    mutating func move(_ value: DuelGame.Move) throws {
        switch value {
        case .jab: try u8(0); case .cross: try u8(1); case .finisher: try u8(2)
        case .heavy: try u8(3); case .skill1: try u8(4); case .skill2: try u8(5); case .ultimate: try u8(6)
        case .shogunFierceReprisal: try u8(7); case .shogunDespotism: try u8(8)
        case .inquisitorLightSpin: try u8(9); case .midnightRemoval: try u8(10)
        case .weaponForward: try u8(11); case .weaponUp: try u8(12); case .weaponDown: try u8(13); case .weaponBack: try u8(14)
        case .kick: try u8(15); case .kickForward: try u8(16); case .kickUp: try u8(17); case .kickDown: try u8(18); case .kickBack: try u8(19)
        case .throwForward: try u8(20); case .throwBack: try u8(21)
        case .wakeupKick: try u8(22); case .rollForward: try u8(23); case .rollBack: try u8(24)
        case .dashForward: try u8(25); case .dashBack: try u8(26)
        case .inquisitorLightUp: try u8(27); case .inquisitorLightForward: try u8(28); case .inquisitorLightDown: try u8(29)
        case .emperorTransform: try u8(30); case .emperorBeastShadowJump: try u8(31)
        case .legionShadowChain: try u8(32); case .legionShadowForward: try u8(33); case .legionShadowDown: try u8(34)
        case .monkeyAscensionPlunge: try u8(35); case .monkeyHeavenlyPillar: try u8(36)
        case .shogunShunGokuSatsu: try u8(37); case .legionAbyssJudgement: try u8(38)
        case .monkeySkyShatter: try u8(39); case .emperorVoidCataclysm: try u8(40)
        }
    }
    mutating func command(_ value: DuelWeaponCommand) throws {
        switch value {
        case .weapon: try u8(0); case .weaponForward: try u8(1); case .weaponUp: try u8(2)
        case .weaponDown: try u8(3); case .weaponBack: try u8(4); case .heavy: try u8(5)
        case .kick: try u8(6); case .kickForward: try u8(7); case .kickUp: try u8(8)
        case .kickDown: try u8(9); case .kickBack: try u8(10); case .shadow: try u8(11); case .ranged: try u8(12)
        }
    }
    mutating func phase(_ value: DuelGame.Phase) throws {
        switch value {
        case .fighting: try u8(0)
        case .roundBreak(let winner, let remaining):
            try u8(1); try optional(winner) { try $0.int($1) }; try int(remaining)
        case .matchOver(let winner): try u8(2); try int(winner)
        }
    }
    mutating func event(_ value: DuelGame.Event) throws {
        switch value {
        case .hit(let attacker, let damage): try u8(0); try int(attacker); try int(damage)
        case .blocked(let defender): try u8(1); try int(defender)
        case .guardBreak(let defender): try u8(2); try int(defender)
        case .whiff(let attacker): try u8(3); try int(attacker)
        case .jumped(let player): try u8(4); try int(player)
        case .roundEnded(let winner): try u8(5); try optional(winner) { try $0.int($1) }
        case .grappleStarted(let attacker): try u8(6); try int(attacker)
        case .grappleSlam(let attacker): try u8(7); try int(attacker)
        case .grappleReleased(let attacker): try u8(8); try int(attacker)
        case .grappleClash: try u8(9)
        case .shogunShadowForm(let fighter): try u8(10); try int(fighter)
        case .shogunCataclysm(let fighter): try u8(11); try int(fighter)
        case .shogunCataclysmStrike(let attacker, let damage): try u8(12); try int(attacker); try int(damage)
        case .shogunCompanionHit(let owner, let damage): try u8(13); try int(owner); try int(damage)
        case .shogunArmorAbsorbed(let defender): try u8(14); try int(defender)
        case .shogunRevived(let fighter): try u8(15); try int(fighter)
        case .shogunCritical(let attacker, let damage): try u8(16); try int(attacker); try int(damage)
        case .inquisitorStigmataApplied(let defender): try u8(17); try int(defender)
        case .inquisitorStigmataFlash(let attacker, let damage): try u8(18); try int(attacker); try int(damage)
        case .inquisitorFormOfLight(let fighter): try u8(19); try int(fighter)
        case .nonnaFlameForm(let fighter): try u8(20); try int(fighter)
        case .nonnaWolfHit(let owner, let damage): try u8(21); try int(owner); try int(damage)
        case .nonnaOwlHit(let owner, let damage, let returned): try u8(22); try int(owner); try int(damage); try bool(returned)
        case .nonnaTrueShapeExecute(let attacker, let damage): try u8(23); try int(attacker); try int(damage)
        case .midnightShadowShift(let fighter): try u8(24); try int(fighter)
        case .midnightBlinkCounter(let attacker, let damage): try u8(25); try int(attacker); try int(damage)
        case .midnightRemovalStrike(let attacker, let damage): try u8(26); try int(attacker); try int(damage)
        case .headHit(let attacker, let damage): try u8(27); try int(attacker); try int(damage)
        case .criticalHit(let attacker, let damage): try u8(28); try int(attacker); try int(damage)
        case .chipDamage(let attacker, let damage): try u8(29); try int(attacker); try int(damage)
        case .throwHit(let attacker, let damage, let backThrow): try u8(30); try int(attacker); try int(damage); try bool(backThrow)
        case .inquisitorSalvationEcho(let attacker, let x, let damage): try u8(31); try int(attacker); try int(x); try int(damage)
        case .counterHit(let attacker, let damage): try u8(32); try int(attacker); try int(damage)
        case .bladeClash(let x, let y): try u8(33); try int(x); try int(y)
        case .wallSplat(let defender): try u8(34); try int(defender)
        case .inquisitorSalvationStrike(let attacker, let x, let damage): try u8(35); try int(attacker); try int(x); try int(damage)
        case .inquisitorLightFormBroken(let defender): try u8(36); try int(defender)
        case .nonnaTrueShapeStrike(let attacker, let damage): try u8(37); try int(attacker); try int(damage)
        case .midnightNocturneBurst(let attacker, let damage): try u8(38); try int(attacker); try int(damage)
        case .emperorTransformed(let fighter, let damage): try u8(39); try int(fighter); try int(damage)
        case .emperorLifesteal(let fighter, let healed): try u8(40); try int(fighter); try int(healed)
        case .legionChainSnag(let attacker, let damage): try u8(41); try int(attacker); try int(damage)
        case .legionDarkIncarnation(let fighter): try u8(42); try int(fighter)
        case .monkeyAscensionPerch(let fighter): try u8(43); try int(fighter)
        case .monkeyPerchEvade(let fighter): try u8(44); try int(fighter)
        case .monkeyPillarSlam(let attacker, let damage): try u8(45); try int(attacker); try int(damage)
        case .squadTagIn(let side, let taggedHero): try u8(46); try int(side); try hero(taggedHero)
        case .perfectParry(let defender, let attacker): try u8(47); try int(defender); try int(attacker)
        case .perfectEvade(let defender, let attacker): try u8(48); try int(defender); try int(attacker)
        }
    }
    mutating func input(_ value: DuelGame.Input) throws {
        try int(value.move); try bool(value.guardHeld); try int(value.taps.rawValue); try int(value.vertical)
        try optional(value.weaponCommand) { try $0.command($1) }
        try bool(value.rangedHeld); try bool(value.heavyHeld); try int(value.dashDirection)
    }
    mutating func attack(_ value: DuelGame.Attack) throws {
        try move(value.move); try int(value.age); try bool(value.connected)
        try bool(value.spawned); try bool(value.comboQueued); try int(value.chargeTicks); try int(value.hitsLanded)
    }
    mutating func fighter(_ value: DuelGame.Fighter) throws {
        try hero(value.hero); try int(value.x); try int(value.y); try int(value.velocityY); try int(value.facing)
        try int(value.health); try int(value.guardMeter); try int(value.energy); try int(value.stun)
        try int(value.knockdown); try int(value.invulnerable); try bool(value.guarding)
        try optional(value.attack) { try $0.attack($1) }
        try int(value.flash); try bool(value.walking); try int(value.movementDirection)
        try optional(value.weaponPose) { try $0.pose($1) }
        try u8(value.lastHitZone.rawValue); try int(value.lastContactX); try int(value.lastContactY)
        try int(value.velocityX); try int(value.juggleHits); try int(value.frozenTicks)
        try int(value.parryWindowTicks); try int(value.parryCooldownTicks)
        try int(value.evadeWindowTicks); try int(value.evadeCooldownTicks)
        try int(value.parryEmpowerTicks)
    }
    mutating func projectile(_ value: DuelGame.Projectile) throws {
        try int(value.id); try int(value.owner); try int(value.x); try int(value.direction); try int(value.lifetime)
        try u8(value.kind.rawValue)
    }
    mutating func grapple(_ value: DuelGame.Grapple) throws {
        try int(value.attacker); try int(value.direction); try int(value.age)
    }
    mutating func pose(_ value: DuelWeaponPose) throws {
        try string(value.clip); try int(value.tick); try int(value.duration)
        try double(value.groundLift); try bool(value.reaction)
        try double(Double(value.pelvisScale))
        try int(value.pelvisSourceYOffset)
    }
    mutating func point(_ value: DuelWeaponPoint) throws {
        try double(value.x); try double(value.y); try double(value.z)
    }
    mutating func contact(_ value: DuelWeaponFight.Contact) throws {
        switch value.kind { case .hit: try u8(0); case .block: try u8(1) }
        try int(value.attacker); try point(value.position); try int(value.direction)
        try bool(value.heavy); try bool(value.usesWeapon)
        try bool(value.authoredAudio)
    }
    mutating func swing(_ value: DuelWeaponFight.Swing) throws {
        try int(value.attacker); try bool(value.heavy); try bool(value.usesWeapon)
    }
    mutating func profile(_ value: DuelWeaponProfile) throws {
        try string(value.id); try hero(value.hero); try string(value.faction); try string(value.resourceName)
        try int(value.bytes); try string(value.sha256); try string(value.bodyID); try string(value.weaponID)
        try array(value.activeWeaponSides, limit: 2) { try $0.string($1) }
        // Do not use dictionary iteration order, locale or Swift hash seeds.
        guard value.roles.count <= DuelReplayStateEncoding.maximumCollectionCount else {
            throw DuelReplayStateEncoding.Failure.collectionLimit
        }
        let keys = value.roles.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        try array(keys) { writer, key in
            try writer.string(key); try writer.string(value.roles[key]!)
        }
        try array(value.clips) { try $0.clip($1) }
        try optional(value.comboLinks) { writer, links in
            try writer.array(links) { try $0.combo($1) }
        }
        try optional(value.combatRules) { try $0.combatRules($1) }
        try optional(value.panguRules) { writer, rules in try rules.appendReplayState(to: &writer) }
        try optional(value.ordinaryThrows) { writer, rules in try rules.appendReplayState(to: &writer) }
        try optional(value.triadRules) { writer, rules in try rules.appendReplayState(to: &writer) }
        try optional(value.erlangRules) { writer, rules in try rules.appendReplayState(to: &writer) }
        try optional(value.serpentBinding) { writer, binding in try binding.appendReplayState(to: &writer) }
        try optional(value.summonTracks) { writer, tracks in
            try writer.array(tracks, limit: 32) { writer, track in try track.appendReplayState(to: &writer) }
        }
    }
    mutating func impactResponse(_ value: DuelImpactResponse) throws {
        try int(value.distanceMillimeters); try int(value.durationTicks)
        try int(value.launchVelocityMillimetersPerTick); try int(value.gravityMillimetersPerTickSquared)
    }
    mutating func combatStrike(_ value: DuelCombatStrike) throws {
        try int(value.id); try int(value.startTick); try int(value.endTick)
        try array(value.weaponSides, limit: 2) { try $0.string($1) }
        try int(value.damage); try int(value.blockedDamage); try bool(value.knocksDown)
        try int(value.hitStopTicks); try int(value.blockedHitStopTicks)
        try impactResponse(value.impact); try impactResponse(value.blockedImpact)
        try optional(value.collisionEdgeIDs) { writer, values in try writer.array(values, limit: 32) { try $0.string($1) } }
        try optional(value.damageKind) { try $0.string($1.rawValue) }
    }
    mutating func combatAttack(_ value: DuelCombatAttackRule) throws {
        try command(value.command); try string(value.clipName)
        try array(value.strikes, limit: 32) { try $0.combatStrike($1) }
    }
    mutating func combatRules(_ value: DuelCombatRuleProfile) throws {
        try string(value.id); try string(value.basis.rawValue); try string(value.sourceVersion)
        try optional(value.sourceSHA256) { try $0.string($1) }
        try array(value.evidence, limit: 16) { try $0.string($1) }
        try array(value.attacks, limit: 128) { try $0.combatAttack($1) }
    }
    mutating func clip(_ value: DuelWeaponClip) throws {
        try string(value.name); try int(value.frames); try string(value.sha256); try string(value.bundle)
        try tracks(value.tracks)
        try optional(value.playbackTicks) { try $0.int($1) }
        try optional(value.sourceEndEventTick) { try $0.int($1) }
    }
    mutating func tracks(_ value: DuelWeaponTracks) throws {
        try int(value.samplesPerSourceFrame)
        try array(value.root) { try $0.point($1) }; try array(value.handL) { try $0.point($1) }
        try array(value.handR) { try $0.point($1) }; try array(value.footL) { try $0.point($1) }
        try array(value.footR) { try $0.point($1) }; try array(value.weaponBaseL) { try $0.point($1) }
        try array(value.weaponTipL) { try $0.point($1) }; try array(value.weaponBaseR) { try $0.point($1) }
        try array(value.weaponTipR) { try $0.point($1) }; try array(value.groundLift) { try $0.double($1) }
        try optional(value.collisionEdges) { writer, values in
            try writer.array(values, limit: 8) { writer, edge in
                try writer.string(edge.id); try writer.string(edge.side); try writer.int(edge.radiusMillimeters)
                try writer.array(edge.base) { try $0.point($1) }; try writer.array(edge.tip) { try $0.point($1) }
            }
        }
        try optional(value.hurtCapsules) { writer, values in
            try writer.array(values, limit: 32) { writer, capsule in
                try writer.string(capsule.id); try writer.string(capsule.defense.rawValue)
                try writer.int(capsule.radiusMillimeters)
                try writer.array(capsule.base) { try $0.point($1) }; try writer.array(capsule.tip) { try $0.point($1) }
            }
        }
        try optional(value.centerOfMass) { writer, points in
            try writer.array(points) { try $0.point($1) }
        }
        try optional(value.pelvis) { writer, points in
            try writer.array(points) { try $0.point($1) }
        }
        try optional(value.toeL) { writer, points in
            try writer.array(points) { try $0.point($1) }
        }
        try optional(value.toeR) { writer, points in
            try writer.array(points) { try $0.point($1) }
        }
        try optional(value.head) { writer, points in
            try writer.array(points) { try $0.point($1) }
        }
    }
    mutating func combo(_ value: DuelWeaponComboLink) throws {
        try string(value.from); try string(value.to); try int(value.sourceFrame)
    }
}
