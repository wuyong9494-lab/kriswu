import Foundation
import QuartzCore
import SceneKit
import UIKit
import simd

/// SceneKit lighting/shadow category masks so coarse directional shadow maps never paint
/// blocky self-shadow artifacts across sculpted character faces while bodies still cast full
/// courtyard shadows.
enum DuelLightingCategory {
    static let world: Int = 1 << 0
    static let characterHead: Int = 1 << 1
    static let all: Int = world | characterHead
}

/// Optional configuration file (`DuelChar_<key>.json`) placed next to a user-authored
/// Cascadeur/Meshy character `.glb` to fine-tune height, facing yaw, and weapon socket
/// offsets without re-exporting from Blender/Cascadeur.
struct DuelCascadeurCharacterConfig: Decodable, Sendable {
    struct SocketTransform: Decodable, Sendable {
        var boneName: String?
        var position: [Float]?
        var eulerDeg: [Float]?
        var scale: Float?
    }
    var heightMeters: Float?
    var facingYawOffsetDeg: Float?
    var embeddedWeapons: Bool?
    var alternateFormFile: String?
    var bladeBone: String?
    var bladeBaseOffset: [Float]?
    var bladeTipOffset: [Float]?
    var rightWeapon: SocketTransform?
    var leftWeapon: SocketTransform?
}

/// Universal original-character loader for Meshy + Cascadeur rigged `.glb` characters
/// with independent right/left-hand weapon Socket mounting.
/// Looks for optional local files under `DuelCharacters/` (or main bundle root):
///   - `DuelChar_<key>.glb` (rigged body + head + Cascadeur animation clips)
///   - `DuelWeapon_<key>.glb` (optional standalone right-hand weapon, e.g., Odachi)
///   - `DuelWeaponL_<key>.glb` (optional standalone left-hand weapon)
///   - `DuelChar_<key>.json` (optional socket/scale calibration)
@MainActor
final class DuelCascadeurCharacterAsset {
    enum ClipRole: String, CaseIterable {
        case idle, walk, backstep, guardPose, jump, hit, hitHead, hitLow, knockdown, getUp, victory
        case jab, cross, finisher, heavy, heavyCharge, skill1, skill2, ultimate
        case shogunFierce, shogunDespotism, inquisitorSpin, midnightRemoval
        case weaponForward, weaponUp, weaponDown, weaponBack
        case kick, kickForward, kickUp, kickDown, kickBack, throwMove
        case wakeupKick, rollForward, rollBack, dashForward, dashBack
        case inquisitorLightUp, inquisitorLightForward, inquisitorLightDown
        case emperorTransform, emperorBeastShadowJump
        case legionShadowChain, legionShadowForward, legionShadowDown, legionRevive
        case monkeyAscensionPerch, monkeyAscensionPlunge, monkeyHeavenlyPillar

        var aliases: [String] {
            switch self {
            case .idle: return ["idle", "stance", "combat_idle", "stand", "breath"]
            case .walk: return ["walk", "walk_forward", "run", "advance", "move"]
            case .backstep: return ["backstep", "walk_back", "walk_backward", "retreat", "walk"]
            case .guardPose: return ["guard", "block", "defend", "parry", "idle"]
            case .jump: return ["jump", "air", "leap", "idle"]
            case .hit: return ["hit", "hurt", "damage", "stagger", "hit_react"]
            case .hitHead: return ["hit_head", "head_hit", "hit", "hurt"]
            case .hitLow: return ["hit_low", "low_hit", "hit", "hurt"]
            case .knockdown: return ["knockdown", "fall", "down", "death", "ko", "hit"]
            case .getUp: return ["getup", "get_up", "rise", "standup", "wakeup", "idle"]
            case .victory: return ["victory", "win", "taunt", "celebrate", "idle"]
            case .jab: return ["light1", "jab", "light", "attack1", "basic1", "slash1", "attack"]
            case .cross: return ["light2", "cross", "light1", "attack2", "basic2", "slash2", "light"]
            case .finisher: return ["finisher", "heavy", "light3", "attack3", "combo_finish", "special", "light1"]
            case .heavy: return ["heavy", "heavy_attack", "overhead", "cleave", "strong", "slash_heavy", "light1"]
            case .heavyCharge: return ["heavy_charge", "charge", "windup", "stance_charge", "heavy", "idle"]
            case .weaponForward: return ["weapon_forward", "light1", "skill1", "heavy"]
            case .weaponUp: return ["weapon_up", "upper", "anti_air", "heavy", "light1"]
            case .weaponDown: return ["weapon_down", "low_sweep", "sweep", "light1"]
            case .weaponBack: return ["weapon_back", "spin_slash", "light1", "skill1"]
            case .kick: return ["kick", "front_kick", "skill1", "light1"]
            case .kickForward: return ["kick_forward", "ruthless_advance", "kick", "skill1"]
            case .kickUp: return ["kick_up", "high_kick", "kick", "skill1"]
            case .kickDown: return ["kick_down", "low_kick", "sweep_kick", "kick"]
            case .kickBack: return ["kick_back", "spin_kick", "kick", "skill1"]
            case .throwMove: return ["throw", "grapple", "toss", "heavy", "skill1"]
            case .wakeupKick: return ["wakeup_kick", "kick_down", "kick"]
            case .rollForward: return ["roll_forward", "roll", "walk"]
            case .rollBack: return ["roll_back", "roll", "backstep"]
            case .dashForward: return ["dash_forward", "roll_forward", "walk"]
            case .dashBack: return ["dash_back", "roll_back", "backstep"]
            case .skill1: return ["skill1", "ruthless_advance", "kick", "special_kick", "dash_attack", "heavy", "light1"]
            case .skill2: return ["skill2", "command", "summon", "upper", "special", "skill1", "heavy"]
            case .ultimate: return ["ultimate", "shadow", "super", "finisher", "heavy", "skill1"]
            case .shogunFierce: return ["shogun_fierce", "fierce_reprisal", "shadow_front", "dash_slash", "heavy", "skill1"]
            case .shogunDespotism: return ["shogun_despotism", "despotism", "shadow_back", "weapon_up", "heavy", "skill1"]
            case .inquisitorSpin: return ["inquisitor_spin", "towers_dogma", "spin", "skill1", "heavy"]
            case .inquisitorLightUp: return ["inquisitor_light_up", "weapon_up", "inquisitor_spin", "heavy"]
            case .inquisitorLightForward: return ["inquisitor_light_forward", "weapon_forward", "inquisitor_spin", "heavy"]
            case .inquisitorLightDown: return ["inquisitor_light_down", "weapon_down", "inquisitor_spin", "heavy"]
            case .midnightRemoval: return ["midnight_removal", "removal", "execute", "heavy", "skill1"]
            case .emperorTransform: return ["emperor_transition", "emperor_transform", "transform", "ultimate", "heavy"]
            case .emperorBeastShadowJump: return ["ultimate", "skill2", "heavy", "weapon_forward"]
            case .legionShadowChain: return ["shadow_ranged_chain", "legion_chain", "skill1", "weapon_forward"]
            case .legionShadowForward: return ["skill2", "weapon_forward", "heavy"]
            case .legionShadowDown: return ["ultimate", "weapon_down", "heavy"]
            case .legionRevive: return ["legion_revive", "getup", "victory", "idle"]
            case .monkeyAscensionPerch: return ["monkey_climb_stance", "monkey_climb_pillar", "jump", "idle"]
            case .monkeyAscensionPlunge: return ["monkey_climb_forward", "weapon_forward", "heavy"]
            case .monkeyHeavenlyPillar: return ["monkey_climb_pillar", "ultimate", "heavy"]
            }
        }
    }

    static func resourceKeys(for hero: DuelGame.Hero) -> [String] {
        switch hero {
        case .wuYong: return ["wuYong", "wuyong"]
        case .ember: return ["sunDeng", "sundeng"]
        case .liu: return ["liuQuanwei", "liuquanwei"]
        case .gale: return ["xuXiao", "xuxiao"]
        }
    }

    static func resourceKey(for hero: DuelGame.Hero) -> String {
        resourceKeys(for: hero)[0]
    }

    private static func findBundled(prefix: String, hero: DuelGame.Hero, ext: String, bundle: Bundle) -> URL? {
        for key in resourceKeys(for: hero) {
            let name = prefix + key
            // The native Wu model and its embedded-weapon metadata ship as one pair.
            // An older cached pack may still contain the separate-weapon rig after an update.
            if hero == .wuYong, prefix == "DuelChar_", bundle.bundleIdentifier == "com.kriswu.bladerift" {
                for folder: String? in ["DuelCharacters", nil] {
                    if let body = bundle.url(forResource: name, withExtension: "glb", subdirectory: folder),
                       let config = bundle.url(forResource: name, withExtension: "json", subdirectory: folder) {
                        if ext == "glb" { return body }
                        if ext == "json" { return config }
                    }
                }
            }
            if let url = DuelOnDemandAssetPackStore.resolveAssetURL(name: name, ext: ext, bundle: bundle) {
                return url
            }
        }
        return nil
    }

    static func bundledURL(for hero: DuelGame.Hero, bundle: Bundle = .main) -> URL? {
        findBundled(prefix: "DuelChar_", hero: hero, ext: "glb", bundle: bundle)
    }

    static func bundledWeaponURL(for hero: DuelGame.Hero, leftHand: Bool = false, bundle: Bundle = .main) -> URL? {
        findBundled(prefix: leftHand ? "DuelWeaponL_" : "DuelWeapon_", hero: hero, ext: "glb", bundle: bundle)
    }

    static func bundledConfigURL(for hero: DuelGame.Hero, bundle: Bundle = .main) -> URL? {
        findBundled(prefix: "DuelChar_", hero: hero, ext: "json", bundle: bundle)
    }

    static func bundledAlternateURL(named name: String, bundle: Bundle = .main) -> URL? {
        DuelOnDemandAssetPackStore.resolveAssetURL(name: name, ext: "glb", bundle: bundle)
    }

    let hero: DuelGame.Hero
    let model: GLTFModel
    let alternateModel: GLTFModel?
    let rightWeapon: GLTFModel?
    let leftWeapon: GLTFModel?
    let config: DuelCascadeurCharacterConfig
    let clipMap: [ClipRole: String]
    let clipStarts: [String: Float]
    let clipStrikePeaks: [String: Float]
    let clipFollowThroughEnds: [String: Float]
    let alternateClipMap: [ClipRole: String]
    let alternateClipStarts: [String: Float]
    let alternateClipStrikePeaks: [String: Float]
    let alternateClipFollowThroughEnds: [String: Float]
    let rightHandNodeIndex: Int?
    let leftHandNodeIndex: Int?
    let rightForearmNodeIndex: Int?
    let leftForearmNodeIndex: Int?
    let bladeNodeIndex: Int?
    let leftFootNodeIndex: Int?
    let rightFootNodeIndex: Int?
    let spineNodeIndex: Int?
    let chestNodeIndex: Int?
    let neckNodeIndex: Int?
    let headNodeIndex: Int?
    let scapularLNodeIndex: Int?
    let scapularRNodeIndex: Int?
    let clavicleLNodeIndex: Int?
    let clavicleRNodeIndex: Int?
    let bicepsTwistRNodeIndex: Int?
    let alternateLeftFootNodeIndex: Int?
    let alternateRightFootNodeIndex: Int?
    let alternateRightHandNodeIndex: Int?
    let alternateLeftHandNodeIndex: Int?
    let alternateRightForearmNodeIndex: Int?
    let pelvisNodeIndex: Int?
    let alternatePelvisNodeIndex: Int?
    let alternateSpineNodeIndex: Int?
    let alternateChestNodeIndex: Int?
    let alternateNeckNodeIndex: Int?
    let alternateHeadNodeIndex: Int?

    static let pelvisCandidates = [
        "pelvis", "Pelvis", "hips", "Hips", "mixamorig:Hips", "Bip001 Pelvis", "J_Bip_C_Hips"
    ]
    static let rightHandCandidates = [
        "weapon_socket_r", "weapon_r", "Weapon_R", "RightHand", "mixamorig:RightHand",
        "hand_r", "hand.R", "Hand_R", "R_Hand", "Bip001 R Hand", "J_Bip_R_Hand", "wrist_r", "Wrist_R"
    ]
    static let leftHandCandidates = [
        "hand_l", "hand.L", "Hand_L", "L_Hand", "LeftHand", "mixamorig:LeftHand",
        "Bip001 L Hand", "J_Bip_L_Hand", "wrist_l", "Wrist_L", "weapon_socket_l", "weapon_l", "Weapon_L"
    ]
    static let rightForearmCandidates = [
        "forearm_r", "Forearm_R", "forearm.R", "RightForeArm", "mixamorig:RightForeArm",
        "Bip001 R Forearm", "J_Bip_R_LowerArm", "hand_r", "Hand_R"
    ]
    static let leftForearmCandidates = [
        "forearm_l", "Forearm_L", "forearm.L", "LeftForeArm", "mixamorig:LeftForeArm",
        "Bip001 L Forearm", "J_Bip_L_LowerArm", "hand_l", "Hand_L"
    ]
    static let leftFootCandidates = [
        "LeftFoot", "mixamorig:LeftFoot", "foot_l", "foot.L", "Foot_L", "L_Foot", "Bip001 L Foot", "J_Bip_L_Foot"
    ]
    static let rightFootCandidates = [
        "RightFoot", "mixamorig:RightFoot", "foot_r", "foot.R", "Foot_R", "R_Foot", "Bip001 R Foot", "J_Bip_R_Foot"
    ]
    static let spineCandidates = [
        "spine_01", "spine1", "Spine1", "spine", "Spine", "stomach", "Stomach",
        "mixamorig:Spine", "Bip001 Spine", "waist"
    ]
    static let chestCandidates = [
        "spine_02", "spine2", "Spine2", "chest", "Chest", "mixamorig:Spine2", "Bip001 Spine2", "upper_chest"
    ]
    static let neckCandidates = [
        "neck_01", "neck", "Neck", "mixamorig:Neck", "Bip001 Neck"
    ]
    static let headCandidates = [
        "head", "Head", "mixamorig:Head", "Bip001 Head"
    ]

    private struct PreparedBundle: @unchecked Sendable {
        let bodyURL: URL
        let bodyContainer: GLTFModel.Container
        let alternateURL: URL?
        let alternateContainer: GLTFModel.Container?
        let rightWeaponURL: URL?
        let rightWeaponContainer: GLTFModel.Container?
        let leftWeaponURL: URL?
        let leftWeaponContainer: GLTFModel.Container?
        let config: DuelCascadeurCharacterConfig
    }

    private nonisolated static func unpackContainer(from url: URL) -> GLTFModel.Container? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.count >= 12, data.prefix(4) == Data("glTF".utf8) {
            var offset = 12
            var jsonData: Data?
            var binaryRange: Range<Data.Index>?
            while offset + 8 <= data.count {
                let b0 = UInt32(data[data.startIndex + offset])
                let b1 = UInt32(data[data.startIndex + offset + 1]) << 8
                let b2 = UInt32(data[data.startIndex + offset + 2]) << 16
                let b3 = UInt32(data[data.startIndex + offset + 3]) << 24
                let length = Int(b0 | b1 | b2 | b3)
                let t0 = UInt32(data[data.startIndex + offset + 4])
                let t1 = UInt32(data[data.startIndex + offset + 5]) << 8
                let t2 = UInt32(data[data.startIndex + offset + 6]) << 16
                let t3 = UInt32(data[data.startIndex + offset + 7]) << 24
                let type = t0 | t1 | t2 | t3
                let end = min(offset + 8 + length, data.count)
                let range = (data.startIndex + offset + 8)..<(data.startIndex + end)
                if type == 0x4E4F534A { jsonData = data.subdata(in: range) }
                else if type == 0x004E4942 { binaryRange = range }
                offset = end
            }
            guard let jsonData,
                  let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else { return nil }
            let images = GLTFModel.predecodeEmbeddedImages(
                data: data, json: json, binaryRange: binaryRange, maxTexture: 1024, physicallyBased: true
            )
            return GLTFModel.Container(data: data, json: json, binaryRange: binaryRange, predecodedImages: images)
        }
        guard let (json, _) = try? GLTFModel.unpack(data) else { return nil }
        return GLTFModel.Container(data: data, json: json, binaryRange: nil)
    }

    private nonisolated static func readPreparedBundle(
        bodyURL: URL,
        alternateURL: URL?,
        rightWeaponURL: URL?,
        leftWeaponURL: URL?,
        configURL: URL?
    ) -> PreparedBundle? {
        guard let bodyContainer = unpackContainer(from: bodyURL) else { return nil }
        let config: DuelCascadeurCharacterConfig
        if let configURL, let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode(DuelCascadeurCharacterConfig.self, from: data) {
            config = decoded
        } else {
            config = DuelCascadeurCharacterConfig()
        }
        let embedded = config.embeddedWeapons == true
        let rightContainer = embedded ? nil : rightWeaponURL.flatMap { unpackContainer(from: $0) }
        let leftContainer = embedded ? nil : leftWeaponURL.flatMap { unpackContainer(from: $0) }
        let altContainer = alternateURL.flatMap { unpackContainer(from: $0) }
        return PreparedBundle(
            bodyURL: bodyURL,
            bodyContainer: bodyContainer,
            alternateURL: altContainer != nil ? alternateURL : nil,
            alternateContainer: altContainer,
            rightWeaponURL: embedded ? nil : rightWeaponURL,
            rightWeaponContainer: rightContainer,
            leftWeaponURL: embedded ? nil : leftWeaponURL,
            leftWeaponContainer: leftContainer,
            config: config
        )
    }

    private static var assetCache: [DuelGame.Hero: DuelCascadeurCharacterAsset] = [:]
    private static var inflightTasks: [DuelGame.Hero: Task<DuelCascadeurCharacterAsset?, Never>] = [:]
    private static var prewarmChainTask: Task<Void, Never>?

    static func cached(for hero: DuelGame.Hero) -> DuelCascadeurCharacterAsset? {
        assetCache[hero]
    }

    private static func buildClipLookup(
        for loadedModel: GLTFModel,
        isAlternate: Bool = false,
        bladeBoneIndex: Int? = nil,
        bladeTipLocal: SIMD3<Float> = SIMD3<Float>(0, 0, 0.90),
        bladeSecondaryBoneIndex: Int? = nil,
        bladeSecondaryTipLocal: SIMD3<Float>? = nil,
        leftHandIndex: Int? = nil,
        pelvisNodeIndex: Int? = nil,
        leftFootIndex: Int? = nil,
        rightFootIndex: Int? = nil
    ) -> (map: [ClipRole: String], starts: [String: Float], strikePeaks: [String: Float], followThroughEnds: [String: Float]) {
        // Filter out empty placeholder clips (e.g. 0-channel / 0.0s Beast `ultimate` & `skill2`)
        // so lookup never binds a combat role to a frozen T-pose clip!
        let validClips = loadedModel.clips.filter { !$0.value.channels.isEmpty && $0.value.duration > 0.001 }
        let sourceClips = validClips.isEmpty ? loadedModel.clips : validClips
        let starts = sourceClips.mapValues { clip in
            clip.channels.compactMap { $0.times.first }.min() ?? 0
        }

        // Fallback angular-velocity strike node set EXCLUDING unused dummy bone `weapon_l`!
        let fallbackStrikeNodeSet: Set<Int> = Set(loadedModel.names.enumerated().compactMap { idx, rawName in
            let low = rawName.lowercased()
            if low == "weapon_l" || low.contains("weapon_m_l") { return nil }
            if low == "weapon_r" || low.contains("hand_r") || low.contains("righthand")
                || low.contains("foot_r") || low.contains("foot_l")
                || low.contains("rightfoot") || low.contains("leftfoot") {
                return idx
            }
            return nil
        })

        var strikePeaks: [String: Float] = [:]
        var followThroughEnds: [String: Float] = [:]
        strikePeaks.reserveCapacity(sourceClips.count)
        followThroughEnds.reserveCapacity(sourceClips.count)

        var scratchPose = loadedModel.restPose
        let sampleDt: Float = 1.0 / 30.0

        for (clipName, clip) in sourceClips {
            let start = starts[clipName] ?? 0
            let span = max(0.05, clip.duration - start)
            let lowClip = clipName.lowercased()
            let isNonCombatLoop = lowClip.contains("idle") || lowClip.contains("walk") || lowClip.contains("backstep")
                || lowClip.contains("guard") || lowClip.contains("victory") || lowClip.contains("knockdown")
                || lowClip.contains("get_up") || lowClip.contains("getup") || lowClip.contains("hit")
                || lowClip.contains("roll") || lowClip.contains("dash") || lowClip.contains("jump")
            if isNonCombatLoop { continue }

            let isKickClip = lowClip.contains("kick") || (lowClip.contains("sweep") && !lowClip.contains("weapon"))
            let isLeftHandChainClip = (lowClip.contains("chain") || lowClip.contains("ranged")) && leftHandIndex != nil
            let isVerticalPlungeClip = lowClip.contains("ultimate") || lowClip.contains("down") || lowClip.contains("pillar")
            let hasTipTracker = isKickClip
                ? (leftFootIndex != nil || rightFootIndex != nil)
                : (isLeftHandChainClip ? (leftHandIndex != nil) : (bladeBoneIndex != nil))

            if hasTipTracker {
                let sampleCount = max(4, min(150, Int((span / sampleDt).rounded(.up)) + 1))
                let stepSec = span / Float(sampleCount - 1)
                var speeds = [Float](repeating: 0, count: sampleCount)
                var strikeScore = [Float](repeating: 0, count: sampleCount)
                var prevBladeA: SIMD3<Float>? = nil
                var prevBladeB: SIMD3<Float>? = nil
                var prevFootL: SIMD3<Float>? = nil
                var prevFootR: SIMD3<Float>? = nil
                var prevHandL: SIMD3<Float>? = nil
                var maxSpeed: Float = 0
                var maxScore: Float = 0

                for s in 0..<sampleCount {
                    let t = start + Float(s) * stepSec
                    scratchPose.reset(from: loadedModel.restPose)
                    clip.sample(at: t, into: &scratchPose)
                    let pelvisZ: Float = pelvisNodeIndex.map {
                        loadedModel.worldPosition(ofLocalPoint: .zero, onNode: $0, in: scratchPose).z
                    } ?? 0
                    var v: Float = 0
                    var fwdZ: Float = -10
                    var fwdVel: Float = 0
                    var downVel: Float = 0
                    if isKickClip {
                        if let lf = leftFootIndex {
                            let p = loadedModel.worldPosition(ofLocalPoint: .zero, onNode: lf, in: scratchPose)
                            fwdZ = max(fwdZ, p.z - pelvisZ)
                            if let prev = prevFootL {
                                v = max(v, simd_distance(p, prev) / stepSec)
                                fwdVel = max(fwdVel, (p.z - prev.z) / stepSec)
                            }
                            prevFootL = p
                        }
                        if let rf = rightFootIndex {
                            let p = loadedModel.worldPosition(ofLocalPoint: .zero, onNode: rf, in: scratchPose)
                            fwdZ = max(fwdZ, p.z - pelvisZ)
                            if let prev = prevFootR {
                                v = max(v, simd_distance(p, prev) / stepSec)
                                fwdVel = max(fwdVel, (p.z - prev.z) / stepSec)
                            }
                            prevFootR = p
                        }
                    } else if isLeftHandChainClip, let lh = leftHandIndex {
                        // Track Xu Xiao's left hand on shadow_ranged_chain (true chain cast throw peak at f19=0.63s!).
                        let p = loadedModel.worldPosition(ofLocalPoint: .zero, onNode: lh, in: scratchPose)
                        fwdZ = max(fwdZ, p.z - pelvisZ)
                        if let prev = prevHandL {
                            v = max(v, simd_distance(p, prev) / stepSec)
                            fwdVel = max(fwdVel, (p.z - prev.z) / stepSec)
                        }
                        prevHandL = p
                    } else if let bladeIdx = bladeBoneIndex {
                        let pA = loadedModel.worldPosition(ofLocalPoint: bladeTipLocal, onNode: bladeIdx, in: scratchPose)
                        fwdZ = max(fwdZ, pA.z - pelvisZ)
                        if let prev = prevBladeA {
                            v = max(v, simd_distance(pA, prev) / stepSec)
                            fwdVel = max(fwdVel, (pA.z - prev.z) / stepSec)
                            downVel = max(downVel, (prev.y - pA.y) / stepSec)
                        }
                        prevBladeA = pA
                        if let tipB = bladeSecondaryTipLocal, let secIdx = bladeSecondaryBoneIndex ?? bladeBoneIndex {
                            let pB = loadedModel.worldPosition(ofLocalPoint: tipB, onNode: secIdx, in: scratchPose)
                            fwdZ = max(fwdZ, pB.z - pelvisZ)
                            if let prev = prevBladeB {
                                v = max(v, simd_distance(pB, prev) / stepSec)
                                fwdVel = max(fwdVel, (pB.z - prev.z) / stepSec)
                                downVel = max(downVel, (prev.y - pB.y) / stepSec)
                            }
                            prevBladeB = pB
                        }
                    }
                    speeds[s] = v
                    // Reward genuine forward strike extension & forward velocity, OR vertical downward plunge on ground-slam clips!
                    let reachGate: Float
                    let score: Float
                    if isVerticalPlungeClip {
                        reachGate = 0.55 + min(2.0, max(0, fwdZ))
                        score = (v * 0.45 + max(0, fwdVel) * 0.55 + max(0, downVel) * 0.95) * reachGate
                    } else {
                        reachGate = fwdZ > 0.25 ? (0.45 + min(2.4, fwdZ)) : 0.15
                        score = (v * 0.55 + max(0, fwdVel) * 0.90) * reachGate
                    }
                    strikeScore[s] = score
                    let offsetSec = Float(s) * stepSec
                    if offsetSec <= span * 0.86 {
                        if v > maxSpeed { maxSpeed = v }
                        if offsetSec >= min(0.14, span * 0.20) && score > maxScore {
                            maxScore = score
                        }
                    }
                }

                if maxSpeed > 1.0 && maxScore > 0.1 {
                    // Ignore early stance-entry / backswing frames and anchor cleanly on the decisive FORWARD strike cluster!
                    let minStartSec = min(0.14, span * 0.20)
                    let searchStart = max(1, Int((minStartSec / stepSec).rounded(.up)))
                    let searchEnd = min(sampleCount - 1, max(searchStart, Int((span * 0.85) / stepSec)))
                    let peakThreshold = maxScore * 0.56
                    var peakIdx = searchStart
                    var peakVal: Float = 0
                    var foundFirstCluster = false
                    for s in searchStart...searchEnd {
                        let sc = strikeScore[s]
                        if !foundFirstCluster {
                            if sc >= peakThreshold {
                                foundFirstCluster = true
                                peakVal = sc
                                peakIdx = s
                            }
                        } else {
                            if sc >= peakVal {
                                peakVal = sc
                                peakIdx = s
                            } else if sc < peakThreshold * 0.65 {
                                break
                            }
                        }
                    }
                    if !foundFirstCluster {
                        for s in searchStart...searchEnd where strikeScore[s] > peakVal {
                            peakVal = strikeScore[s]
                            peakIdx = s
                        }
                    }
                    let peakOffset = max(0.06, Float(peakIdx) * stepSec)
                    strikePeaks[clipName] = peakOffset

                    // Detect end of real follow-through motion so dead trailing idle holds don't steal playback budget!
                    let motionFloor = max(0.55, maxSpeed * 0.14)
                    var lastActiveIdx = peakIdx
                    for s in stride(from: sampleCount - 1, through: peakIdx, by: -1) {
                        if speeds[s] >= motionFloor {
                            lastActiveIdx = s
                            break
                        }
                    }
                    let endOffset = min(span, max(peakOffset + 0.22, Float(lastActiveIdx) * stepSec + 0.14))
                    followThroughEnds[clipName] = endOffset
                    continue
                }
            }

            // Angular velocity fallback when no tip tracker is available.
            let searchCutoff = start + span * 0.68
            var bestVel: Float = 0
            var bestOffset: Float? = nil
            for ch in clip.channels where ch.path == .rotation && fallbackStrikeNodeSet.contains(ch.node) {
                let times = ch.times
                let vals = ch.values
                guard times.count >= 3, vals.count >= times.count * 4 else { continue }
                for k in 0..<(times.count - 1) {
                    let t0 = times[k]
                    let t1 = times[k + 1]
                    guard t0 >= start + 0.08, t0 <= searchCutoff else { continue }
                    let dt = max(0.001, t1 - t0)
                    let i0 = k * 4, i1 = (k + 1) * 4
                    let dot = min(1.0, abs(
                        vals[i0] * vals[i1] +
                        vals[i0 + 1] * vals[i1 + 1] +
                        vals[i0 + 2] * vals[i1 + 2] +
                        vals[i0 + 3] * vals[i1 + 3]
                    ))
                    let vel = (2.0 * acos(dot)) / dt
                    if vel > bestVel {
                        bestVel = vel
                        bestOffset = max(0, t0 - start)
                    }
                }
            }
            if let peak = bestOffset, bestVel > 1.5 {
                strikePeaks[clipName] = peak
                followThroughEnds[clipName] = min(span, max(peak + 0.25, span * 0.88))
            }
        }

        let lowerToActual = Dictionary(sourceClips.keys.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let sortedKeys = sourceClips.keys.sorted()
        var resolved: [ClipRole: String] = [:]
        for role in ClipRole.allCases {
            let aliases = role.aliases
            var matched: String?
            for alias in aliases {
                if let exact = lowerToActual[alias] { matched = exact; break }
                if let partial = sortedKeys.first(where: {
                    let low = $0.lowercased()
                    guard low.contains(alias) else { return false }
                    if role == .hit && (low.contains("hit_head") || low.contains("hit_low")) { return false }
                    return true
                }) {
                    matched = partial; break
                }
            }
            if let matched { resolved[role] = matched }
            else if let fallback = sortedKeys.first { resolved[role] = fallback }
        }
        return (resolved, starts, strikePeaks, followThroughEnds)
    }

    private static func findExactBone(in loadedModel: GLTFModel, named exactName: String) -> Int? {
        if let exact = loadedModel.node(named: exactName) { return exact }
        let target = exactName.lowercased()
        return loadedModel.names.firstIndex { $0.lowercased() == target }
    }

    private static func findBone(in loadedModel: GLTFModel, customName: String?, defaults: [String]) -> Int? {
        let lowerNames = loadedModel.names.map { $0.lowercased() }
        let candidates = (customName.map { [$0] } ?? []) + defaults
        for candidate in candidates {
            if let exact = loadedModel.node(named: candidate) { return exact }
        }
        for candidate in candidates {
            let target = candidate.lowercased()
            if let idx = lowerNames.firstIndex(of: target) { return idx }
        }
        for candidate in candidates {
            let target = candidate.lowercased()
            if let idx = lowerNames.firstIndex(where: { $0.hasSuffix(target) || $0.contains(target) }) { return idx }
        }
        return nil
    }

    init(url: URL, hero: DuelGame.Hero, alternateURL: URL? = nil, rightWeaponURL: URL? = nil, leftWeaponURL: URL? = nil, configURL: URL? = nil,
         bodyContainer: GLTFModel.Container? = nil, alternateContainer: GLTFModel.Container? = nil,
         rightWeaponContainer: GLTFModel.Container? = nil, leftWeaponContainer: GLTFModel.Container? = nil,
         predecodedConfig: DuelCascadeurCharacterConfig? = nil) throws {
        self.hero = hero
        let resolvedConfig: DuelCascadeurCharacterConfig
        if let predecodedConfig {
            resolvedConfig = predecodedConfig
        } else if let configURL, let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode(DuelCascadeurCharacterConfig.self, from: data) {
            resolvedConfig = decoded
        } else {
            resolvedConfig = DuelCascadeurCharacterConfig()
        }
        self.config = resolvedConfig

        let loadedModel = try GLTFModel(url: url, validatedContainer: bodyContainer, maxTexture: 1024, physicallyBased: true)
        self.model = loadedModel

        let loadedAlt: GLTFModel? = alternateURL.flatMap {
            try? GLTFModel(url: $0, validatedContainer: alternateContainer, maxTexture: 1024, physicallyBased: true)
        }
        self.alternateModel = loadedAlt

        if resolvedConfig.embeddedWeapons == true {
            self.rightWeapon = nil
            self.leftWeapon = nil
        } else {
            self.rightWeapon = rightWeaponURL.flatMap {
                try? GLTFModel(url: $0, validatedContainer: rightWeaponContainer, maxTexture: 1024, physicallyBased: true)
            }
            self.leftWeapon = leftWeaponURL.flatMap {
                try? GLTFModel(url: $0, validatedContainer: leftWeaponContainer, maxTexture: 1024, physicallyBased: true)
            }
        }

        // Resolve bones FIRST so buildClipLookup can track true 3D blade-tip & foot-tip forward velocity!
        let rHandIdx = Self.findBone(in: loadedModel, customName: resolvedConfig.rightWeapon?.boneName, defaults: Self.rightHandCandidates)
        let lHandIdx = Self.findBone(in: loadedModel, customName: resolvedConfig.leftWeapon?.boneName, defaults: Self.leftHandCandidates)
        let bNodeIdx = Self.findBone(in: loadedModel, customName: resolvedConfig.bladeBone, defaults: Self.rightHandCandidates)
        let lFootIdx = Self.findBone(in: loadedModel, customName: nil, defaults: Self.leftFootCandidates)
        let rFootIdx = Self.findBone(in: loadedModel, customName: nil, defaults: Self.rightFootCandidates)
        let pelvisIdx = Self.findBone(in: loadedModel, customName: nil, defaults: Self.pelvisCandidates)
        self.rightHandNodeIndex = rHandIdx
        self.leftHandNodeIndex = lHandIdx
        self.rightForearmNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.rightForearmCandidates)
        self.leftForearmNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.leftForearmCandidates)
        self.bladeNodeIndex = bNodeIdx
        self.leftFootNodeIndex = lFootIdx
        self.rightFootNodeIndex = rFootIdx
        self.pelvisNodeIndex = pelvisIdx
        self.spineNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.spineCandidates)
        self.chestNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.chestCandidates)
        self.neckNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.neckCandidates)
        self.headNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.headCandidates)
        self.scapularLNodeIndex = Self.findExactBone(in: loadedModel, named: "scapular_l")
        self.scapularRNodeIndex = Self.findExactBone(in: loadedModel, named: "scapular_r")
        self.clavicleLNodeIndex = Self.findExactBone(in: loadedModel, named: "clavicle_l")
        self.clavicleRNodeIndex = Self.findExactBone(in: loadedModel, named: "clavicle_r")
        self.bicepsTwistRNodeIndex = Self.findExactBone(in: loadedModel, named: "biceps_twist_r")

        let tipLocal: SIMD3<Float> = {
            if let to = resolvedConfig.bladeTipOffset, to.count == 3 {
                return SIMD3<Float>(to[0], to[1], to[2])
            }
            return SIMD3<Float>(0, 0, 0.90)
        }()
        // For double-ended weapons like Sun Deng's Jingu Staff, track BOTH ends; for dual-handed Liu Quanwei, track BOTH hands!
        let secondaryBoneIdx: Int?
        let secondaryTipLocal: SIMD3<Float>?
        if hero == .liu, let lHandIdx {
            secondaryBoneIdx = lHandIdx
            secondaryTipLocal = SIMD3<Float>(0, 0.262, 0)
        } else if let bo = resolvedConfig.bladeBaseOffset, bo.count == 3 {
            let bv = SIMD3<Float>(bo[0], bo[1], bo[2])
            if simd_length(bv) > 0.45 {
                secondaryBoneIdx = bNodeIdx ?? rHandIdx
                secondaryTipLocal = bv
            } else {
                secondaryBoneIdx = nil
                secondaryTipLocal = nil
            }
        } else {
            secondaryBoneIdx = nil
            secondaryTipLocal = nil
        }

        let mainClips = Self.buildClipLookup(
            for: loadedModel,
            isAlternate: false,
            bladeBoneIndex: bNodeIdx ?? rHandIdx,
            bladeTipLocal: tipLocal,
            bladeSecondaryBoneIndex: secondaryBoneIdx,
            bladeSecondaryTipLocal: secondaryTipLocal,
            leftHandIndex: lHandIdx,
            pelvisNodeIndex: pelvisIdx,
            leftFootIndex: lFootIdx,
            rightFootIndex: rFootIdx
        )
        self.clipMap = mainClips.map
        self.clipStarts = mainClips.starts
        self.clipStrikePeaks = mainClips.strikePeaks
        self.clipFollowThroughEnds = mainClips.followThroughEnds

        if let loadedAlt {
            let altLFoot = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.leftFootCandidates)
            let altRFoot = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.rightFootCandidates)
            let altRHand = Self.findBone(in: loadedAlt, customName: "f_main4_m_r", defaults: Self.rightHandCandidates)
            let altLHand = Self.findBone(in: loadedAlt, customName: "f_main4_m_l", defaults: Self.leftHandCandidates)
            let altPelvis = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.pelvisCandidates)
            self.alternateLeftFootNodeIndex = altLFoot
            self.alternateRightFootNodeIndex = altRFoot
            self.alternateRightHandNodeIndex = altRHand
            self.alternateLeftHandNodeIndex = altLHand
            self.alternateRightForearmNodeIndex = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.rightForearmCandidates)
            self.alternatePelvisNodeIndex = altPelvis
            self.alternateSpineNodeIndex = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.spineCandidates)
            self.alternateChestNodeIndex = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.chestCandidates)
            self.alternateNeckNodeIndex = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.neckCandidates)
            self.alternateHeadNodeIndex = Self.findBone(in: loadedAlt, customName: nil, defaults: Self.headCandidates)
            let altClips = Self.buildClipLookup(
                for: loadedAlt,
                isAlternate: true,
                bladeBoneIndex: altRHand,
                bladeTipLocal: SIMD3<Float>(0, -0.35, 0),
                bladeSecondaryBoneIndex: altLHand,
                bladeSecondaryTipLocal: altLHand != nil ? SIMD3<Float>(0, 0.35, 0) : nil,
                leftHandIndex: altLHand,
                pelvisNodeIndex: altPelvis,
                leftFootIndex: altLFoot,
                rightFootIndex: altRFoot
            )
            self.alternateClipMap = altClips.map
            self.alternateClipStarts = altClips.starts
            self.alternateClipStrikePeaks = altClips.strikePeaks
            self.alternateClipFollowThroughEnds = altClips.followThroughEnds
        } else {
            self.alternateClipMap = [:]
            self.alternateClipStarts = [:]
            self.alternateClipStrikePeaks = [:]
            self.alternateClipFollowThroughEnds = [:]
            self.alternateLeftFootNodeIndex = nil
            self.alternateRightFootNodeIndex = nil
            self.alternateRightHandNodeIndex = nil
            self.alternateLeftHandNodeIndex = nil
            self.alternateRightForearmNodeIndex = nil
            self.alternatePelvisNodeIndex = nil
            self.alternateSpineNodeIndex = nil
            self.alternateChestNodeIndex = nil
            self.alternateNeckNodeIndex = nil
            self.alternateHeadNodeIndex = nil
        }
    }

    static func loadBundled(for hero: DuelGame.Hero, bundle: Bundle = .main) -> DuelCascadeurCharacterAsset? {
        if bundle == .main, let cached = assetCache[hero] {
            return cached
        }
        guard let bodyURL = bundledURL(for: hero, bundle: bundle) else { return nil }
        let configURL = bundledConfigURL(for: hero, bundle: bundle)
        let altURL: URL? = {
            guard let configURL, let data = try? Data(contentsOf: configURL),
                  let cfg = try? JSONDecoder().decode(DuelCascadeurCharacterConfig.self, from: data),
                  let altName = cfg.alternateFormFile else { return nil }
            return bundledAlternateURL(named: altName, bundle: bundle)
        }()
        guard let asset = try? DuelCascadeurCharacterAsset(
            url: bodyURL,
            hero: hero,
            alternateURL: altURL,
            rightWeaponURL: bundledWeaponURL(for: hero, leftHand: false, bundle: bundle),
            leftWeaponURL: bundledWeaponURL(for: hero, leftHand: true, bundle: bundle),
            configURL: configURL
        ) else { return nil }
        if bundle == .main {
            assetCache[hero] = asset
        }
        return asset
    }

    /// Reads and unpacks GLB binary/JSON containers off the main thread, then builds and caches
    /// the lightweight SceneKit template on MainActor so lobby & battle share one warm copy.
    static func loadBundledAsync(for hero: DuelGame.Hero, bundle: Bundle = .main) async -> DuelCascadeurCharacterAsset? {
        let isMainBundle = (bundle == .main)
        if isMainBundle, let cached = assetCache[hero] {
            return cached
        }
        if isMainBundle, let existing = inflightTasks[hero] {
            return await existing.value
        }
        guard let bodyURL = bundledURL(for: hero, bundle: bundle) else { return nil }
        let rightURL = bundledWeaponURL(for: hero, leftHand: false, bundle: bundle)
        let leftURL = bundledWeaponURL(for: hero, leftHand: true, bundle: bundle)
        let configURL = bundledConfigURL(for: hero, bundle: bundle)
        let altURL: URL? = {
            guard let configURL, let data = try? Data(contentsOf: configURL),
                  let cfg = try? JSONDecoder().decode(DuelCascadeurCharacterConfig.self, from: data),
                  let altName = cfg.alternateFormFile else { return nil }
            return bundledAlternateURL(named: altName, bundle: bundle)
        }()

        let task = Task<DuelCascadeurCharacterAsset?, Never> {
            let prepared = await Task.detached(priority: .userInitiated) {
                Self.readPreparedBundle(bodyURL: bodyURL, alternateURL: altURL, rightWeaponURL: rightURL,
                                        leftWeaponURL: leftURL, configURL: configURL)
            }.value
            guard let prepared else {
                if isMainBundle { inflightTasks.removeValue(forKey: hero) }
                return nil
            }
            if isMainBundle, let cached = assetCache[hero] {
                inflightTasks.removeValue(forKey: hero)
                return cached
            }
            let asset = try? DuelCascadeurCharacterAsset(
                url: prepared.bodyURL,
                hero: hero,
                alternateURL: prepared.alternateURL,
                rightWeaponURL: prepared.rightWeaponURL,
                leftWeaponURL: prepared.leftWeaponURL,
                configURL: configURL,
                bodyContainer: prepared.bodyContainer,
                alternateContainer: prepared.alternateContainer,
                rightWeaponContainer: prepared.rightWeaponContainer,
                leftWeaponContainer: prepared.leftWeaponContainer,
                predecodedConfig: prepared.config
            )
            if isMainBundle {
                if let asset { assetCache[hero] = asset }
                inflightTasks.removeValue(forKey: hero)
            }
            return asset
        }
        if isMainBundle {
            inflightTasks[hero] = task
        }
        return await task.value
    }

    static func prewarmBundledAsync(for hero: DuelGame.Hero) async {
        _ = await loadBundledAsync(for: hero)
    }

    /// Sequentially prewarms requested heroes and the 3D sanctuary environment in the background
    /// without spiking memory or blocking the active lobby/battle UI.
    static func prewarm(heroes: [DuelGame.Hero]) {
        DuelEnvironmentAssetCache.prewarmAll()
        let missing = heroes.filter { assetCache[$0] == nil }
        guard !missing.isEmpty else { return }
        prewarmChainTask?.cancel()
        prewarmChainTask = Task(priority: .medium) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            for hero in missing {
                if Task.isCancelled { return }
                _ = await loadBundledAsync(for: hero)
                await Task.yield()
            }
        }
    }

    /// Reclaims decoded 3D character meshes, textures, and background prewarm work on memory warnings
    /// so heavy WuMind creative studios (3D/Video/PPT) avoid Jetsam termination after leaving Duel.
    static func evictMemoryCaches() {
        prewarmChainTask?.cancel()
        prewarmChainTask = nil
        for task in inflightTasks.values {
            task.cancel()
        }
        inflightTasks.removeAll()
        assetCache.removeAll()
    }
}

/// Shared off-main-thread cache for the sculpted PBR 3D Sanctuary stage, Dark-Lacquer Samurai
/// Retainer prop, and Radiance HDR equirectangular IBL environment light maps.
@MainActor
enum DuelEnvironmentAssetCache {
    private static var stageModels: [DuelStageTheme: GLTFModel] = [:]
    private static var retainerModel: GLTFModel?
    private static var spiritWolfModel: GLTFModel?
    private static var spiritOwlModel: GLTFModel?
    private static var legionChainModel: GLTFModel?
    private static var monkeyPillarModel: GLTFModel?
    private static var stageTasks: [DuelStageTheme: Task<GLTFModel?, Never>] = [:]
    private static var retainerTask: Task<GLTFModel?, Never>?
    private static var spiritWolfTask: Task<GLTFModel?, Never>?
    private static var spiritOwlTask: Task<GLTFModel?, Never>?
    private static var legionChainTask: Task<GLTFModel?, Never>?
    private static var monkeyPillarTask: Task<GLTFModel?, Never>?

    private struct PreparedGLB: @unchecked Sendable {
        let url: URL
        let container: GLTFModel.Container
    }

    static func bundledResourceURL(name: String, ext: String, bundle: Bundle = .main) -> URL? {
        DuelOnDemandAssetPackStore.resolveAssetURL(name: name, ext: ext, bundle: bundle)
    }

    static func bundledHDRURL(named name: String, bundle: Bundle = .main) -> URL? {
        bundledResourceURL(name: name, ext: "hdr", bundle: bundle)
    }

    private nonisolated static func unpackGLB(from url: URL) -> PreparedGLB? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.count >= 12, data.prefix(4) == Data("glTF".utf8) {
            var offset = 12
            var jsonData: Data?
            var binaryRange: Range<Data.Index>?
            while offset + 8 <= data.count {
                let b0 = UInt32(data[data.startIndex + offset])
                let b1 = UInt32(data[data.startIndex + offset + 1]) << 8
                let b2 = UInt32(data[data.startIndex + offset + 2]) << 16
                let b3 = UInt32(data[data.startIndex + offset + 3]) << 24
                let length = Int(b0 | b1 | b2 | b3)
                let t0 = UInt32(data[data.startIndex + offset + 4])
                let t1 = UInt32(data[data.startIndex + offset + 5]) << 8
                let t2 = UInt32(data[data.startIndex + offset + 6]) << 16
                let t3 = UInt32(data[data.startIndex + offset + 7]) << 24
                let type = t0 | t1 | t2 | t3
                let end = min(offset + 8 + length, data.count)
                let range = (data.startIndex + offset + 8)..<(data.startIndex + end)
                if type == 0x4E4F534A { jsonData = data.subdata(in: range) }
                else if type == 0x004E4942 { binaryRange = range }
                offset = end
            }
            guard let jsonData,
                  let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else { return nil }
            let images = GLTFModel.predecodeEmbeddedImages(
                data: data, json: json, binaryRange: binaryRange, maxTexture: 1024, physicallyBased: true
            )
            return PreparedGLB(
                url: url,
                container: GLTFModel.Container(data: data, json: json, binaryRange: binaryRange, predecodedImages: images)
            )
        }
        return nil
    }

    static func loadStageAsync(theme: DuelStageTheme = .sanctuary) async -> GLTFModel? {
        if let existing = stageModels[theme] { return existing }
        if let task = stageTasks[theme] { return await task.value }
        let resName = theme.glbResourceName
        guard let url = bundledResourceURL(name: resName, ext: "glb")
            ?? (theme != .sanctuary ? bundledResourceURL(name: DuelStageTheme.sanctuary.glbResourceName, ext: "glb") : nil) else {
            return nil
        }
        let task = Task<GLTFModel?, Never> {
            let prepared = await Task.detached(priority: .userInitiated) {
                Self.unpackGLB(from: url)
            }.value
            guard let prepared else { stageTasks[theme] = nil; return nil }
            if let existing = stageModels[theme] { stageTasks[theme] = nil; return existing }
            let loaded = try? GLTFModel(url: prepared.url, validatedContainer: prepared.container,
                                        maxTexture: 1024, physicallyBased: true)
            if let loaded { stageModels[theme] = loaded }
            stageTasks[theme] = nil
            return loaded
        }
        stageTasks[theme] = task
        return await task.value
    }

    static var preloadedStage: GLTFModel? { stageModels[.sanctuary] }

    static func preloadedStage(theme: DuelStageTheme) -> GLTFModel? {
        stageModels[theme]
    }

    static func cachedStage(theme: DuelStageTheme = .sanctuary) -> GLTFModel? {
        if let existing = stageModels[theme] { return existing }
        let resName = theme.glbResourceName
        guard let url = bundledResourceURL(name: resName, ext: "glb")
            ?? (theme != .sanctuary ? bundledResourceURL(name: DuelStageTheme.sanctuary.glbResourceName, ext: "glb") : nil),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        stageModels[theme] = loaded
        return loaded
    }

    static func loadRetainerAsync() async -> GLTFModel? {
        if let retainerModel { return retainerModel }
        if let retainerTask { return await retainerTask.value }
        guard let url = bundledResourceURL(name: "DuelProp_ShogunRetainer", ext: "glb") else { return nil }
        let task = Task<GLTFModel?, Never> {
            let prepared = await Task.detached(priority: .utility) {
                Self.unpackGLB(from: url)
            }.value
            guard let prepared else { retainerTask = nil; return nil }
            if let existing = retainerModel { retainerTask = nil; return existing }
            let loaded = try? GLTFModel(url: prepared.url, validatedContainer: prepared.container,
                                        maxTexture: 1024, physicallyBased: true)
            retainerModel = loaded
            retainerTask = nil
            return loaded
        }
        retainerTask = task
        return await task.value
    }

    static func cachedRetainer() -> GLTFModel? {
        if let retainerModel { return retainerModel }
        guard let url = bundledResourceURL(name: "DuelProp_ShogunRetainer", ext: "glb"),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        retainerModel = loaded
        return loaded
    }

    private static var cc0PropModels: [String: GLTFModel] = [:]
    private static var cc0TextureCache: [String: UIImage] = [:]

    static func cachedCc0Prop(named resourceName: String) -> GLTFModel? {
        if let existing = cc0PropModels[resourceName] { return existing }
        guard let url = bundledResourceURL(name: resourceName, ext: "glb"),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        cc0PropModels[resourceName] = loaded
        return loaded
    }

    static func cachedZeroDollarImage(named resourceName: String) -> UIImage? {
        if let existing = cc0TextureCache[resourceName] { return existing }
        guard let url = bundledResourceURL(name: resourceName, ext: "jpg")
            ?? bundledResourceURL(name: resourceName, ext: "png"),
              let img = UIImage(contentsOfFile: url.path) else { return nil }
        cc0TextureCache[resourceName] = img
        return img
    }

    static func loadSpiritWolfAsync() async -> GLTFModel? {
        if let spiritWolfModel { return spiritWolfModel }
        if let spiritWolfTask { return await spiritWolfTask.value }
        guard let url = bundledResourceURL(name: "DuelProp_SpiritWolf", ext: "glb") else { return nil }
        let task = Task<GLTFModel?, Never> {
            let prepared = await Task.detached(priority: .utility) {
                Self.unpackGLB(from: url)
            }.value
            guard let prepared else { spiritWolfTask = nil; return nil }
            if let existing = spiritWolfModel { spiritWolfTask = nil; return existing }
            let loaded = try? GLTFModel(url: prepared.url, validatedContainer: prepared.container,
                                        maxTexture: 1024, physicallyBased: true)
            spiritWolfModel = loaded
            spiritWolfTask = nil
            return loaded
        }
        spiritWolfTask = task
        return await task.value
    }

    static func cachedSpiritWolf() -> GLTFModel? {
        if let spiritWolfModel { return spiritWolfModel }
        guard let url = bundledResourceURL(name: "DuelProp_SpiritWolf", ext: "glb"),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        spiritWolfModel = loaded
        return loaded
    }

    static func loadSpiritOwlAsync() async -> GLTFModel? {
        if let spiritOwlModel { return spiritOwlModel }
        if let spiritOwlTask { return await spiritOwlTask.value }
        guard let url = bundledResourceURL(name: "DuelProp_SpiritOwl", ext: "glb") else { return nil }
        let task = Task<GLTFModel?, Never> {
            let prepared = await Task.detached(priority: .utility) {
                Self.unpackGLB(from: url)
            }.value
            guard let prepared else { spiritOwlTask = nil; return nil }
            if let existing = spiritOwlModel { spiritOwlTask = nil; return existing }
            let loaded = try? GLTFModel(url: prepared.url, validatedContainer: prepared.container,
                                        maxTexture: 1024, physicallyBased: true)
            spiritOwlModel = loaded
            spiritOwlTask = nil
            return loaded
        }
        spiritOwlTask = task
        return await task.value
    }

    static func cachedSpiritOwl() -> GLTFModel? {
        if let spiritOwlModel { return spiritOwlModel }
        guard let url = bundledResourceURL(name: "DuelProp_SpiritOwl", ext: "glb"),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        spiritOwlModel = loaded
        return loaded
    }

    static func loadLegionChainAsync() async -> GLTFModel? {
        if let legionChainModel { return legionChainModel }
        if let legionChainTask { return await legionChainTask.value }
        guard let url = bundledResourceURL(name: "DuelProp_LegionChain", ext: "glb") else { return nil }
        let task = Task<GLTFModel?, Never> {
            let prepared = await Task.detached(priority: .utility) {
                Self.unpackGLB(from: url)
            }.value
            guard let prepared else { legionChainTask = nil; return nil }
            if let existing = legionChainModel { legionChainTask = nil; return existing }
            let loaded = try? GLTFModel(url: prepared.url, validatedContainer: prepared.container,
                                        maxTexture: 1024, physicallyBased: true)
            legionChainModel = loaded
            legionChainTask = nil
            return loaded
        }
        legionChainTask = task
        return await task.value
    }

    static func cachedLegionChain() -> GLTFModel? {
        if let legionChainModel { return legionChainModel }
        guard let url = bundledResourceURL(name: "DuelProp_LegionChain", ext: "glb"),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        legionChainModel = loaded
        return loaded
    }

    static func loadMonkeyPillarAsync() async -> GLTFModel? {
        if let monkeyPillarModel { return monkeyPillarModel }
        if let monkeyPillarTask { return await monkeyPillarTask.value }
        guard let url = bundledResourceURL(name: "DuelProp_MonkeyPillar", ext: "glb") else { return nil }
        let task = Task<GLTFModel?, Never> {
            let prepared = await Task.detached(priority: .utility) {
                Self.unpackGLB(from: url)
            }.value
            guard let prepared else { monkeyPillarTask = nil; return nil }
            if let existing = monkeyPillarModel { monkeyPillarTask = nil; return existing }
            let loaded = try? GLTFModel(url: prepared.url, validatedContainer: prepared.container,
                                        maxTexture: 1024, physicallyBased: true)
            monkeyPillarModel = loaded
            monkeyPillarTask = nil
            return loaded
        }
        monkeyPillarTask = task
        return await task.value
    }

    static func cachedMonkeyPillar() -> GLTFModel? {
        if let monkeyPillarModel { return monkeyPillarModel }
        guard let url = bundledResourceURL(name: "DuelProp_MonkeyPillar", ext: "glb"),
              let loaded = try? GLTFModel(url: url, maxTexture: 1024, physicallyBased: true) else { return nil }
        monkeyPillarModel = loaded
        return loaded
    }

    private static var prewarmAllTask: Task<Void, Never>?

    static func prewarmStageAsync(theme: DuelStageTheme = .sanctuary) async {
        _ = await loadStageAsync(theme: theme)
    }

    /// Calibrates PBR stage materials so weathered temple stone, courtyard flagstones, mossy earth,
    /// and wood remain truly matte dielectrics (`metalness = 0`, grounded roughness, full baked AO)
    /// while forged iron braziers & chains keep crisp metallic specular highlights.
    static func applyStagePBRCalibration(to root: SCNNode, theme: DuelStageTheme) {
        root.enumerateHierarchy { node, _ in
            guard let geom = node.geometry else { return }
            node.categoryBitMask = DuelLightingCategory.world
            for mat in geom.materials {
                let mn = (mat.name ?? "").lowercased()
                if mn.contains("sky") || mn.contains("ember") || mn.contains("lantern") || mn.contains("glow") {
                    continue
                }
                guard mat.lightingModel == .physicallyBased else { continue }
                if mn.contains("iron") || mn.contains("metal") || mn.contains("chain") {
                    mat.metalness.intensity = max(mat.metalness.intensity, 0.92)
                    if mat.roughness.contents is NSNumber {
                        mat.roughness.contents = NSNumber(value: Float(0.32))
                    } else {
                        mat.roughness.intensity = min(mat.roughness.intensity, 0.72)
                    }
                    if mat.normal.contents != nil {
                        mat.normal.intensity = max(mat.normal.intensity, 1.15)
                    }
                } else {
                    // Kill stray metallic channel values (e.g. B=65..80 on Sanctuary flagstones/earth/wood)
                    // that turn ancient stone courtyards into wet varnished plastic!
                    mat.metalness.contents = NSNumber(value: Float(0.0))
                    mat.metalness.intensity = 0.0
                    let targetFloor: Float
                    if mn.contains("lacquer") {
                        targetFloor = 0.48
                    } else if mn.contains("frost") || mn.contains("snow") || mn.contains("ice") {
                        targetFloor = 0.68
                    } else if mn.contains("bamboo") || mn.contains("torii") {
                        targetFloor = 0.72
                    } else {
                        targetFloor = 0.84
                    }
                    if let num = mat.roughness.contents as? NSNumber {
                        if num.floatValue < targetFloor {
                            mat.roughness.contents = NSNumber(value: targetFloor)
                        }
                    } else if mat.roughness.contents != nil {
                        mat.roughness.intensity = max(mat.roughness.intensity, 0.98)
                        let stageMarker = "// duel.stage-matte-stone"
                        let clampCode = """
                        \n\(stageMarker)
                        {
                            _surface.roughness = max(_surface.roughness, \(targetFloor));
                        }
                        """
                        var mods = mat.shaderModifiers ?? [:]
                        let existing = mods[.surface] ?? ""
                        if !existing.contains(stageMarker) {
                            mods[.surface] = existing.contains("#pragma body")
                                ? existing + clampCode
                                : "#pragma body\n" + existing + clampCode
                            mat.shaderModifiers = mods
                        }
                    }
                    if mat.ambientOcclusion.contents != nil {
                        mat.ambientOcclusion.intensity = 1.0
                    }
                    if mat.normal.contents != nil {
                        mat.normal.intensity = max(mat.normal.intensity, theme == .sanctuary ? 1.18 : 1.12)
                    }
                }
            }
        }
    }

    static func prewarmAll() {
        prewarmAllTask?.cancel()
        prewarmAllTask = Task(priority: .utility) {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if Task.isCancelled { return }
            _ = await loadStageAsync(theme: .sanctuary)
            if Task.isCancelled { return }
            _ = await loadRetainerAsync()
            if Task.isCancelled { return }
            _ = await loadLegionChainAsync()
            if Task.isCancelled { return }
            _ = await loadMonkeyPillarAsync()
        }
    }

    /// Reclaims cached 3D sanctuary stage and prop meshes/textures when iOS issues a memory warning.
    static func evictMemoryCaches() {
        prewarmAllTask?.cancel()
        prewarmAllTask = nil
        stageTasks.values.forEach { $0.cancel() }
        stageTasks.removeAll()
        retainerTask?.cancel()
        retainerTask = nil
        spiritWolfTask?.cancel()
        spiritWolfTask = nil
        spiritOwlTask?.cancel()
        spiritOwlTask = nil
        legionChainTask?.cancel()
        legionChainTask = nil
        monkeyPillarTask?.cancel()
        monkeyPillarTask = nil
        stageModels.removeAll()
        retainerModel = nil
        spiritWolfModel = nil
        spiritOwlModel = nil
        legionChainModel = nil
        monkeyPillarModel = nil
    }
}

/// Live SceneKit instance of a Cascadeur-rigged fighter with right/left-hand weapon sockets,
/// optional live alternate-form mesh swap (Emperor -> Shadow Beast), and smooth fixed-tick pose sampling.
@MainActor
final class DuelCascadeurCharacterInstance {
    let asset: DuelCascadeurCharacterAsset
    let instance: GLTFModel.Instance
    private let alternateInstance: GLTFModel.Instance?
    let weaponSocketR: SCNNode?
    let weaponSocketL: SCNNode?
    private let rightWeaponInstance: GLTFModel.Instance?
    private let leftWeaponInstance: GLTFModel.Instance?
    private let modelContainer = SCNNode()
    private var pose: GLTFModel.Pose
    private var transition: GLTFModel.Pose
    private var alternatePose: GLTFModel.Pose?
    private var alternateTransition: GLTFModel.Pose?
    private var showingAlternateForm = false
    private var lastKey: String?
    private var changedAt = 0
    private var blendElapsedTicks: Float = 0
    private var lastPoseWallTime: CFTimeInterval = 0
    private var lastTick = -1
    private var lastContinuousTick: Float = 0
    private var wasInHitStop = false
    private var prevSimX: Float = 0
    private var prevSimY: Float = 0
    private var currSimX: Float = 0
    private var currSimY: Float = 0
    private var hasSimPos = false
    private var lastStunValue = 0
    private var lastFlashValue = 0
    private var lastHealthValue = -1
    private var wasImpaled = false
    private var impaleStartTick = 0
    private var wasBeingThrown = false
    private var throwStartTick = 0
    private var wasChainCaptured = false
    private var chainCaptureStartTick = 0
    private var wasAirborne = false
    private var jumpStartTick = 0
    private var stunStartTick = 0
    private var stunTotalTicks = 22
    /// Hit weight captured at stun onset from the game's hit-stop (light ≈0.6 … finisher ≈1.35);
    /// scales additive bone recoil so jabs flick and heavies crunch.
    private var impactWeight: Float = 1.0
    /// Second-order underdamped impulse-spring state for organic SF4 head/torso snap-back & elastic rebound.
    private var recoilSpringPos: Float = 0
    private var recoilSpringVel: Float = 0
    private var lastRecoilTick: Int = -1
    private var lastRecoilImpulseStunTick: Int = -1
    /// Smoothed foot IK blend weight preventing single-frame knee/ankle pops on hitstun entry/exit.
    private var currentFootIKWeight: Float = 0.85
    /// Smoothed manual-crouch blend (0 = upright, 1 = tucked low ducking under projectiles/highs).
    private var crouchBlend: Float = 0
    /// Smoothed horizontal velocity (m/tick) driving subtle secondary cloth / hair sway on dashes & swings.
    private var smoothedVelocityX: Float = 0
    private var secondarySwayNodes: [SCNNode] = []
    private var footIKSolver: DuelFootIKSolver?
    private var alternateFootIKSolver: DuelFootIKSolver?
    private let headLookAt = DuelHeadLookAtController()
    private var verletCloth: DuelVerletClothSolver?
    private var lastKnockdownValue = 0
    private var knockdownStartTick = 0
    private var knockdownInitialTicks = 54
    private var soles: [SCNNode] = []
    private var alternateSoles: [SCNNode] = []
    private let originalEmission: [Any?]
    private let alternateOriginalEmission: [Any?]
    private let faceMaterialIndices: Set<Int>
    private let defaultBodyMultiply: UIColor
    private let baseScale: Float
    private let alternateBaseScale: Float
    private let facingYawOffsetRad: Float
    private var hasAppliedMaterialTint = false
    private var lastTintAlternateForm = false
    private var lastTintFaceBrightState = false
    private var headgearPivotNode: SCNNode?
    private var fittedWuHead: (helmet: SCNNode, portrait: SCNNode)?
    private var headgearBaseScale = SCNVector3(1, 1, 1)
    private var headgearIsVisible = true
    private var lastTintBodyMultiply: UIColor?
    private var lastTintOverrideEmission: UIColor?
    private var lastTintWeaponEmission: UIColor?

    var root: SCNNode { modelContainer }

    /// Material prefixes originating from Unity/SF4 packed mask maps where `MR = (R: Baked AO,
    /// G: Smoothness = 1 - Roughness, B: Metallic)` and `occlusionTexture` was omitted during glTF export.
    private static let sf4UnityPackedPrefixes = [
        "mat_shogun_",
        "mat_legion_king_",
        "mat_emperor_",
        "mat_monkey_king_",
        "mat_monkey_pillar"
    ]

    /// Safely merges `#pragma arguments` and body code into an existing SceneKit shader modifier
    /// while preserving `#pragma transparent` and keeping `#pragma arguments` strictly above `#pragma body`.
    static func mergeShaderModifier(existing: String?, arguments: String?, body: String, marker: String) -> String {
        if let ex = existing, ex.contains(marker) { return ex }
        let base = existing ?? ""
        let prefix: String
        let oldBody: String
        if let range = base.range(of: "#pragma body") {
            prefix = String(base[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            oldBody = String(base[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            prefix = ""
            oldBody = base.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var header = prefix
        if let args = arguments, !args.isEmpty {
            if let argRange = header.range(of: "#pragma arguments") {
                header.insert(contentsOf: "\n\(args)", at: argRange.upperBound)
            } else {
                header = header.isEmpty ? "#pragma arguments\n\(args)" : "\(header)\n#pragma arguments\n\(args)"
            }
        }
        let bodyJoined = oldBody.isEmpty ? "\(marker)\n\(body)" : "\(oldBody)\n\(marker)\n\(body)"
        return header.isEmpty ? "#pragma body\n\(bodyJoined)" : "\(header)\n#pragma body\n\(bodyJoined)"
    }

    /// DirectX -Y normal-map bitangent flip snippet — ONLY attached to materials that actually carry
    /// a `mat.normal.contents` texture (since SceneKit omits `_surface.bitangent` on non-normal-mapped shaders!).
    private static let dxNormalFlipMarker = "// duel.dx-normal-flip-v1"
    private static let dxNormalFlipBody = """
    {
        float btLen = length(_surface.bitangent);
        if (btLen > 0.001) {
            float3 bt = _surface.bitangent / btLen;
            _surface.normal = normalize(_surface.normal - 2.0 * dot(_surface.normal, bt) * bt);
        }
    }
    """

    /// Shared parameterized Metal `.surface` template for ALL SF4 armor, leather, woven cloth, and weapons.
    /// Eliminates per-material PSO duplication, kills PVC plastic shine, preserves forged-steel F0 reflectance,
    /// and removes double-AO crushing (never references `_surface.bitangent` so non-normal-mapped meshes stay safe).
    private static let sf4ArmorSurfaceArgs = """
    float uMetalMin;
    float uMetalMax;
    float uClothMin;
    float uClothMax;
    float uIsCloak;
    """

    private static let sf4ArmorSurfaceBody = """
    {
        float3 nSurf = normalize(_surface.normal);
        float3 vSurf = normalize(_surface.view);
        if (dot(nSurf, vSurf) < 0.0) {
            nSurf = -nSurf;
            _surface.normal = nSurf;
        }
        float metal = smoothstep(0.24, 0.68, _surface.metalness);
        _surface.metalness = metal;

        // 3-tier physical GGX roughness from Unity Smoothness (`1 - _surface.roughness`):
        // 1) Forged metal/gold (0.12..0.42), 2) Oiled leather & lacquer plates (0.44..0.60), 3) Matte woven cloth (0.78..0.95).
        float invRough = saturate(1.0 - _surface.roughness);
        float metalRough = clamp(mix(uMetalMin, uMetalMax, smoothstep(0.18, 0.84, invRough)), uMetalMin, uMetalMax);
        float leatherMask = (1.0 - smoothstep(0.45, 0.70, invRough)) * (1.0 - uIsCloak);
        float clothRough = clamp(mix(uClothMin, uClothMax, smoothstep(0.22, 0.78, invRough)), uClothMin, uClothMax);
        float leatherRough = mix(0.44, 0.60, saturate((invRough - 0.30) / 0.38));
        float dielectricRough = mix(clothRough, leatherRough, leatherMask);
        float ao = saturate(_surface.ambientOcclusion);
        _surface.roughness = saturate(mix(dielectricRough, metalRough, metal) + (1.0 - ao) * mix(0.05, 0.14, metal));

        // Preserve authentic metallic F0 reflectance (no double-AO crevice crush — native mat.ambientOcclusion handles cavities cleanly!).
        float3 c = _surface.diffuse.rgb;
        float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
        c = mix(float3(luma), c, mix(0.92, 0.96, metal));
        float albedoGain = mix(mix(0.96, 0.88, smoothstep(0.32, 0.82, luma)), 1.0, metal);
        _surface.diffuse.rgb = max(c * albedoGain, float3(0.0));
    }
    """

    /// Light-gated `.fragment` grazing wrap: adds subtle Estevez-Kulla Charlie velvet sheen on cloth
    /// and crisp forged-steel bevel catchlight ONLY where real directional/IBL lighting strikes (never glows in shadows!).
    private static let sf4ArmorFragmentArgs = """
    float uSheenAmt;
    """

    private static let sf4ArmorFragmentBody = """
    {
        float litLum = dot(_output.color.rgb, float3(0.2126, 0.7152, 0.0722));
        float lightGate = smoothstep(0.03, 0.24, litLum);
        if (lightGate > 0.001) {
            float ndv = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
            float fres = 1.0 - ndv;
            float fres2 = fres * fres;
            float fres4 = fres2 * fres2;
            float metal = saturate(_surface.metalness);
            float ao = saturate(_surface.ambientOcclusion);
            float sinTheta = sqrt(max(0.001, 1.0 - ndv * ndv));
            float charlieSheen = pow(sinTheta, 2.8) * (1.0 - metal) * uSheenAmt * ao * lightGate;
            float3 clothTint = _surface.diffuse.rgb * 0.45 + float3(0.045, 0.042, 0.050);
            float steelMask = smoothstep(0.58, 0.90, metal);
            float steelEdge = steelMask * fres4 * ao * (1.0 - saturate(_surface.roughness)) * lightGate;
            float3 steelTint = (_surface.diffuse.rgb * 0.76 + float3(0.20, 0.19, 0.17));
            _output.color.rgb += clothTint * charlieSheen + steelTint * steelEdge * 0.32;
        }
    }
    """

    /// Restores authentic Shadow Fight 4 PBR material realism on Unity-ported armor, cloth, cloak,
    /// weapon, Shadow Beast, and Jingu Pillar meshes (plus public fallback armor/weapons).
    static func applySF4PBRCalibration(to root: SCNNode) {
        let sf4Marker = "// duel.sf4-pbr-calibration-v2"
        let sf4FragMarker = "// duel.sf4-pbr-frag-v2"
        let publicClothMarker = "// duel.public-cloth-floor-v2"
        root.enumerateHierarchy { node, _ in
            guard let geom = node.geometry else { return }
            for mat in geom.materials {
                guard mat.lightingModel == .physicallyBased else { continue }
                if (mat.shaderModifiers?[.surface] ?? "").contains("// duel.face-normal-guard") { continue }
                let mn = (mat.name ?? "").lowercased()
                let isSF4Packed = sf4UnityPackedPrefixes.contains { mn.hasPrefix($0) }
                let isDirectXNormal = mat.normal.contents != nil &&
                    (mn.contains("monkey_king_staff") || mn.contains("legion_king_cloak") || mn.contains("tripo_mat_2d054047"))
                if isSF4Packed {
                    let isWeapon = mn.contains("wpn") || mn.contains("staff") || mn.contains("pillar")
                    let isCloak = mn.contains("cloak") || mn.contains("tie")
                    let isBeast = mn.contains("beast")
                    let isEmperorCloak = mn.contains("emperor_cloak")
                    let isLegionPlate = mn.contains("legion") && !isCloak

                    // Restore dropped studio-baked Ambient Occlusion stored in packed MR.R!
                    if mat.ambientOcclusion.contents == nil, let packedMR = mat.roughness.contents {
                        mat.ambientOcclusion.contents = packedMR
                        mat.ambientOcclusion.textureComponents = .red
                        mat.ambientOcclusion.wrapS = mat.roughness.wrapS
                        mat.ambientOcclusion.wrapT = mat.roughness.wrapT
                        mat.ambientOcclusion.minificationFilter = mat.roughness.minificationFilter
                        mat.ambientOcclusion.magnificationFilter = mat.roughness.magnificationFilter
                        mat.ambientOcclusion.mipFilter = mat.roughness.mipFilter
                        mat.ambientOcclusion.intensity = isEmperorCloak ? 0.38 : 0.80
                    } else if isEmperorCloak && mat.ambientOcclusion.contents != nil {
                        mat.ambientOcclusion.intensity = min(mat.ambientOcclusion.intensity, 0.38)
                    }

                    // Enhance engraved armor & weapon relief while keeping cloth folds natural.
                    if mat.normal.contents != nil {
                        let targetNormal: CGFloat = isWeapon ? 1.28 : (isCloak ? 1.06 : 1.22)
                        mat.normal.intensity = max(mat.normal.intensity, targetNormal)
                    }

                    var mods = mat.shaderModifiers ?? [:]
                    if isBeast {
                        mat.metalness.contents = NSNumber(value: Float(0.0))
                        mat.metalness.intensity = 0.0
                        let beastBody = """
                        {
                            if (dot(_surface.normal, _surface.view) < 0.0) { _surface.normal = -_surface.normal; }
                            float invRough = saturate(1.0 - _surface.roughness);
                            float ao = saturate(_surface.ambientOcclusion);
                            _surface.metalness = 0.0;
                            float beastRough = clamp(mix(0.82, 0.94, invRough), 0.82, 0.95);
                            _surface.roughness = saturate(beastRough + (1.0 - ao) * 0.05);
                            float cavity = mix(0.44, 0.92, smoothstep(0.08, 0.86, ao));
                            float topSculpt = max(0.0, _surface.normal.y) * ao;
                            _surface.diffuse.rgb = max(_surface.diffuse.rgb * float3(0.56, 0.62, 0.88) * cavity, float3(0.032, 0.036, 0.068))
                                + float3(0.024, 0.026, 0.052) * topSculpt;

                            float ndv = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
                            float fres = pow(1.0 - ndv, 2.7);
                            float3 sp = _surface.position.xyz * 6.5;
                            float wave1 = abs(sin(sp.x + sin(sp.y * 1.4 + sp.z * 0.9 + scn_frame.time * 1.6) * 1.45));
                            float wave2 = abs(cos(sp.y * 1.6 - cos(sp.x * 1.2 - sp.z * 1.1 - scn_frame.time * 1.2) * 1.35));
                            float vein = smoothstep(0.11, 0.0, min(wave1, wave2)) * (0.55 + 0.45 * (1.0 - ao));
                            float pulse = 0.55 + 0.45 * sin(scn_frame.time * 3.2 + sp.y * 0.8);
                            float3 veinColor = mix(float3(0.48, 0.24, 1.0), float3(0.24, 0.88, 1.0), pulse);
                            float3 veinGlow = veinColor * vein * 1.48;
                            float3 rimGlow = mix(float3(0.42, 0.20, 0.92), float3(0.24, 0.86, 1.0), fres) * fres * 0.92;
                            _surface.emission.rgb += veinGlow + rimGlow;
                        }
                        """
                        mods[.surface] = Self.mergeShaderModifier(existing: mods[.surface], arguments: nil, body: beastBody, marker: sf4Marker)
                        mat.shaderModifiers = mods
                    } else {
                        if isDirectXNormal {
                            mods[.surface] = Self.mergeShaderModifier(
                                existing: mods[.surface],
                                arguments: nil,
                                body: Self.dxNormalFlipBody,
                                marker: Self.dxNormalFlipMarker
                            )
                        }
                        mods[.surface] = Self.mergeShaderModifier(
                            existing: mods[.surface],
                            arguments: Self.sf4ArmorSurfaceArgs,
                            body: Self.sf4ArmorSurfaceBody,
                            marker: sf4Marker
                        )
                        mods[.fragment] = Self.mergeShaderModifier(
                            existing: mods[.fragment],
                            arguments: Self.sf4ArmorFragmentArgs,
                            body: Self.sf4ArmorFragmentBody,
                            marker: sf4FragMarker
                        )
                        mat.shaderModifiers = mods
                        mat.setValue(NSNumber(value: Float(isWeapon ? 0.12 : 0.14)), forKey: "uMetalMin")
                        mat.setValue(NSNumber(value: Float(isWeapon ? 0.30 : (isLegionPlate ? 0.32 : 0.38))), forKey: "uMetalMax")
                        mat.setValue(NSNumber(value: Float(isCloak ? 0.82 : 0.78)), forKey: "uClothMin")
                        mat.setValue(NSNumber(value: Float(isCloak ? 0.95 : 0.93)), forKey: "uClothMax")
                        mat.setValue(NSNumber(value: Float(isCloak ? 1.0 : 0.0)), forKey: "uIsCloak")
                        mat.setValue(NSNumber(value: Float(isCloak ? 0.085 : 0.055)), forKey: "uSheenAmt")
                    }
                } else if mat.roughness.contents != nil && !(mat.roughness.contents is NSNumber) {
                    // Bind dropped MR.R AO on public Tripo armor mesh too!
                    if mn.contains("tripo_mat_2d054047"), mat.ambientOcclusion.contents == nil, let packedMR = mat.roughness.contents {
                        mat.ambientOcclusion.contents = packedMR
                        mat.ambientOcclusion.textureComponents = .red
                        mat.ambientOcclusion.intensity = 0.82
                    }
                    var mods = mat.shaderModifiers ?? [:]
                    let existing = mods[.surface] ?? ""
                    if !existing.contains(publicClothMarker) {
                        if isDirectXNormal {
                            mods[.surface] = Self.mergeShaderModifier(
                                existing: mods[.surface],
                                arguments: nil,
                                body: Self.dxNormalFlipBody,
                                marker: Self.dxNormalFlipMarker
                            )
                        }
                        let publicSurfaceBody = """
                        {
                            float metal = smoothstep(0.22, 0.62, _surface.metalness);
                            float dMask = 1.0 - metal;
                            _surface.roughness = mix(clamp(_surface.roughness, 0.15, 0.36), max(_surface.roughness, 0.78), dMask);
                        }
                        """
                        mods[.surface] = Self.mergeShaderModifier(
                            existing: mods[.surface],
                            arguments: nil,
                            body: publicSurfaceBody,
                            marker: publicClothMarker
                        )
                        mods[.fragment] = Self.mergeShaderModifier(
                            existing: mods[.fragment],
                            arguments: Self.sf4ArmorFragmentArgs,
                            body: Self.sf4ArmorFragmentBody,
                            marker: sf4FragMarker
                        )
                        mat.shaderModifiers = mods
                        mat.setValue(NSNumber(value: Float(0.050)), forKey: "uSheenAmt")
                    }
                }
            }
        }
    }

    /// Partitions head/face/neck meshes onto `DuelLightingCategory.characterHead` with `castsShadow = false`,
    /// rescues only genuinely flipped backfacing triangles (preserving full 3D nose/cheek/jaw curvature!),
    /// separates skin vs hair via chroma/luma mask, and enables crisp linear mipmaps + 4x anisotropy.
    @discardableResult
    private static func configureHeadAndShadowIsolation(root: SCNNode) -> Set<ObjectIdentifier> {
        let headKeywords = ["head", "face", "neck", "likeness", "donor"]
        let strictSkinMatKeywords = ["skin", "likeness", "head", "neck"]
        let weaponMeshKeywords = ["weapon", "sword", "odachi", "staff", "blade", "axe", "kunai", "spear"]
        var faceMatIDs: Set<ObjectIdentifier> = []
        root.enumerateHierarchy { node, _ in
            let nodeName = (node.name ?? "").lowercased()
            guard let geom = node.geometry else {
                node.castsShadow = false
                return
            }
            let geomName = (geom.name ?? "").lowercased()
            // `GLTFModel.instantiate` mounts primitive geometry on an unnamed child `holder` under the named glTF node!
            // Always inspect parent & grandparent node names so `SunDeng_CleanHead` / `LiuQuanwei_CleanHead` never miss head isolation.
            let parentName = (node.parent?.name ?? "").lowercased()
            let grandParentName = (node.parent?.parent?.name ?? "").lowercased()
            let combinedNames = [nodeName, geomName, parentName, grandParentName]
            let nodeLooksHead = headKeywords.contains { kw in combinedNames.contains { $0.contains(kw) } }
            let hasSkinMat = geom.materials.contains { mat in
                let mn = (mat.name ?? "").lowercased()
                if strictSkinMatKeywords.contains(where: { mn.contains($0) }) { return true }
                // Restrict generic Blender `"material.001"` strictly to head/portrait nodes (NEVER armor bodies!).
                if mn.contains("material.001") && (nodeLooksHead || combinedNames.contains { $0.contains("portrait") }) {
                    return true
                }
                return false
            }
            // The closed helmet shares Flame_Top's metal material. The older
            // keyword heuristic also mistakes the gloves' "Calfskin" for skin.
            let isWuGear = combinedNames.contains { name in
                name == "wu_headgear" || name == "wu_helmet" || name == "reed_glove_l" || name == "reed_glove_r"
            }
            let isHeadMesh = !isWuGear && (nodeLooksHead || hasSkinMat)
            if isHeadMesh {
                node.castsShadow = false
                node.categoryBitMask = DuelLightingCategory.characterHead
                let faceMarker = "// duel.face-normal-guard-v2"
                let faceNormalFix = """
                {
                    // Rescue ONLY genuinely flipped backfacing triangles (`ndvRaw < 0.0`) at subtle 0.32 weight
                    // so 3/4 cheekbones, nose bridge, and brow ridges retain authentic 3D sculptural shading!
                    float3 nFace = normalize(_surface.normal);
                    float3 vFace = normalize(_surface.view);
                    float ndvRaw = dot(nFace, vFace);
                    if (ndvRaw < 0.0) {
                        float rescue = saturate((-ndvRaw) / 0.45);
                        nFace = normalize(mix(nFace, vFace, rescue * 0.32));
                        _surface.normal = nFace;
                    }
                    float ndvFace = saturate(dot(nFace, vFace));
                    float rimFace = 1.0 - ndvFace;

                    // Chroma/luma skin-vs-hair mask on shared photogrammetry head textures:
                    // Skin receives natural subsurface terminator warmth + light bounce floor; hair keeps crisp dark sheen!
                    float3 col = _surface.diffuse.rgb;
                    float maxC = max(col.r, max(col.g, col.b));
                    float minC = min(col.r, min(col.g, col.b));
                    float luma = dot(col, float3(0.2126, 0.7152, 0.0722));
                    float warmChroma = saturate((col.r - col.b) * 3.8);
                    float skinMask = smoothstep(0.07, 0.22, luma) * smoothstep(0.08, 0.30, warmChroma) * (1.0 - smoothstep(0.68, 0.90, maxC - minC));

                    float sssTerminator = pow(rimFace, 2.0) * (1.0 - rimFace * 0.68) * skinMask;
                    _surface.diffuse.rgb += col * float3(0.13, 0.052, 0.025) * sssTerminator;
                    // Restrained warm bounce floor keeps shadows clean without flattening facial 3D contrast!
                    _surface.emission.rgb += col * float3(0.032, 0.026, 0.022) * skinMask;
                    _surface.roughness = mix(0.42, clamp(_surface.roughness, 0.54, 0.68), skinMask);
                }
                """
                for mat in geom.materials {
                    faceMatIDs.insert(ObjectIdentifier(mat))
                    mat.isDoubleSided = true
                    var mods = mat.shaderModifiers ?? [:]
                    mods[.surface] = Self.mergeShaderModifier(existing: mods[.surface], arguments: nil, body: faceNormalFix, marker: faceMarker)
                    mat.shaderModifiers = mods
                    // Crisp linear mipmaps + 4x anisotropic filtering eliminate texture shimmer & pixelation on close-ups!
                    if mat.diffuse.contents != nil && !(mat.diffuse.contents is UIColor) {
                        mat.diffuse.mipFilter = .linear
                        mat.diffuse.minificationFilter = .linear
                        mat.diffuse.magnificationFilter = .linear
                        mat.diffuse.maxAnisotropy = 4
                    }
                    // Skin is strictly dielectric; kill stray metallic texture channels that crush faces to black.
                    mat.metalness.contents = NSNumber(value: Float(0.0))
                    mat.metalness.intensity = 0.0
                    // Disable normal maps & AO on donor heads so mixed-UV seams can NEVER create black triangles on faces!
                    mat.normal.contents = nil
                    mat.normal.intensity = 0.0
                    mat.ambientOcclusion.contents = nil
                    mat.ambientOcclusion.intensity = 0.0
                    if let roughNum = mat.roughness.contents as? NSNumber {
                        if roughNum.floatValue < 0.58 {
                            mat.roughness.contents = NSNumber(value: Float(0.64))
                        }
                    } else if mat.roughness.contents != nil {
                        mat.roughness.intensity = max(mat.roughness.intensity, 0.70)
                    }
                }
            } else {
                let isWeaponSubmesh = weaponMeshKeywords.contains { kw in combinedNames.contains { $0.contains(kw) } }
                node.castsShadow = !isWeaponSubmesh
                node.categoryBitMask = DuelLightingCategory.world
            }
        }
        applySF4PBRCalibration(to: root)
        return faceMatIDs
    }

    init(_ asset: DuelCascadeurCharacterAsset) {
        self.asset = asset
        self.instance = asset.model.instantiate(pruneUnusedSkinJoints: true)
        self.pose = asset.model.restPose
        self.transition = asset.model.restPose
        self.originalEmission = instance.materials.map { $0.emission.contents }
        self.facingYawOffsetRad = (asset.config.facingYawOffsetDeg ?? 0) * .pi / 180
        // Public Wu Yong GLB uses a high-albedo white coat that clips under sunlight + IBL;
        // subtly tame body multiply and cloth roughness floor while preserving metallic speculars.
        if asset.hero == .wuYong && asset.config.embeddedWeapons != true {
            self.defaultBodyMultiply = UIColor(red: 0.88, green: 0.89, blue: 0.92, alpha: 1)
            for material in instance.materials {
                let metalScalar = (material.metalness.contents as? NSNumber)?.floatValue ?? 0
                if metalScalar < 0.35, let roughScalar = (material.roughness.contents as? NSNumber)?.floatValue, roughScalar < 0.52 {
                    material.roughness.contents = NSNumber(value: Float(0.58))
                }
            }
        } else {
            self.defaultBodyMultiply = .white
        }

        modelContainer.name = "duel.\(asset.hero.rawValue).cascadeur"
        modelContainer.addChildNode(instance.root)
        // Bodies cast crisp directional sunlight shadows on the courtyard; heads use isolated clean face lighting.
        let faceIDs = Self.configureHeadAndShadowIsolation(root: instance.root)
        var resolvedFaceIndices: Set<Int> = []
        for (idx, mat) in instance.materials.enumerated() where faceIDs.contains(ObjectIdentifier(mat)) {
            resolvedFaceIndices.insert(idx)
        }
        self.faceMaterialIndices = resolvedFaceIndices

        // Discover non-mesh secondary joint bones (hair / cloak / sash / ribbon) for 60Hz Verlet cloth physics.
        // Exclude `"cape"` on Xu Xiao's fallback rig so heavy rear cloak bones never blow forward over his arms!
        let swayKeywords = asset.hero == .gale
            ? ["hair", "ponytail", "ribbon", "sash", "tail"]
            : ["hair", "ponytail", "ribbon", "sash", "cloak", "cape", "cloth", "tail"]
        self.secondarySwayNodes = instance.nodes.filter { node in
            guard node.geometry == nil else { return false }
            let nm = (node.name ?? "").lowercased()
            return swayKeywords.contains { nm.contains($0) } && !nm.contains("mesh")
        }
        self.verletCloth = self.secondarySwayNodes.isEmpty ? nil : DuelVerletClothSolver(nodes: self.secondarySwayNodes)

        // Normalize stature by true anatomical head-top height (ignoring tall rear collar spikes / horns
        // that previously shrunk Xu Xiao down to 0.932!), then apply subtle SF4 heroic martial-arts mass!
        let (minB, maxB) = instance.root.boundingBox
        let rawBoxHeight = maxB.y - minB.y
        var headCrownHeight: Float?
        if let hIdx = asset.headNodeIndex, instance.nodes.indices.contains(hIdx) {
            let headY = instance.nodes[hIdx].simdConvertPosition(.zero, to: instance.root).y
            let measured = (headY + 0.14) - minB.y
            if measured.isFinite, rawBoxHeight > 0.01, measured > rawBoxHeight * 0.72, measured <= rawBoxHeight * 1.05 {
                headCrownHeight = measured
            }
        }
        let rawHeight = headCrownHeight ?? rawBoxHeight
        let targetHeight = asset.config.heightMeters ?? 1.82
        if rawHeight.isFinite && rawHeight > 0.01 && (rawHeight < 0.7 || rawHeight > 3.2 || asset.config.heightMeters != nil) {
            baseScale = targetHeight / rawHeight
        } else {
            baseScale = 1.0
        }
        let initMassXZ: Float = (asset.hero == .gale) ? 1.12 : (asset.hero == .liu ? 1.07 : 1.08)
        let initMassY: Float = (asset.hero == .gale) ? 1.03 : (asset.hero == .wuYong ? 1.02 : 1.01)
        instance.root.scale = SCNVector3(baseScale * initMassXZ, baseScale * initMassY, baseScale * initMassXZ)

        // Pre-instantiate optional alternate form (Emperor -> Shadow Beast) hidden in container so
        // mid-round form swap is instantaneous with zero shader/buffer hitch!
        if let altModel = asset.alternateModel {
            let altInst = altModel.instantiate(pruneUnusedSkinJoints: true)
            altInst.root.name = "duel.\(asset.hero.rawValue).alternate"
            altInst.root.isHidden = true
            Self.configureHeadAndShadowIsolation(root: altInst.root)
            let (altMin, altMax) = altInst.root.boundingBox
            let altRawH = altMax.y - altMin.y
            let altTargetH = targetHeight * 1.08
            let altScale: Float = (altRawH.isFinite && altRawH > 0.01) ? (altTargetH / altRawH) : 1.0
            altInst.root.scale = SCNVector3(altScale * 1.10, altScale * 1.03, altScale * 1.10)
            modelContainer.addChildNode(altInst.root)
            self.alternateInstance = altInst
            self.alternatePose = altModel.restPose
            self.alternateTransition = altModel.restPose
            self.alternateOriginalEmission = altInst.materials.map { $0.emission.contents }
            self.alternateBaseScale = altScale
            var altSolePairs: [(foot: SCNNode, sole: SCNNode)] = []
            for idx in [asset.alternateLeftFootNodeIndex, asset.alternateRightFootNodeIndex].compactMap({ $0 })
                where altInst.nodes.indices.contains(idx) {
                let foot = altInst.nodes[idx]
                let marker = Self.makeSoleMarker(for: foot, in: modelContainer, scale: altScale, name: "duel.cascadeur.alt.sole")
                alternateSoles.append(marker)
                altSolePairs.append((foot: foot, sole: marker))
            }
            self.alternateFootIKSolver = altSolePairs.isEmpty ? nil : DuelFootIKSolver(footNodes: altSolePairs)
        } else {
            self.alternateInstance = nil
            self.alternatePose = nil
            self.alternateTransition = nil
            self.alternateOriginalEmission = []
            self.alternateBaseScale = 1.0
            self.alternateFootIKSolver = nil
        }

        // Mount right-hand weapon socket onto resolved hand bone (calibrated with SF4 PBR & castsShadow=false for GPU perf!).
        if let idx = asset.rightHandNodeIndex, instance.nodes.indices.contains(idx) {
            let socket = SCNNode()
            socket.name = "duel.weapon.socket.r"
            Self.applySocketTransform(asset.config.rightWeapon, to: socket)
            instance.nodes[idx].addChildNode(socket)
            self.weaponSocketR = socket
            if asset.config.embeddedWeapons != true, let weaponModel = asset.rightWeapon {
                let inst = weaponModel.instantiate()
                inst.root.name = "duel.weapon.mesh.r"
                Self.applySF4PBRCalibration(to: inst.root)
                inst.root.enumerateHierarchy { n, _ in
                    n.castsShadow = false
                    n.categoryBitMask = DuelLightingCategory.world
                }
                socket.addChildNode(inst.root)
                self.rightWeaponInstance = inst
            } else {
                self.rightWeaponInstance = nil
            }
        } else {
            self.weaponSocketR = nil
            self.rightWeaponInstance = nil
        }

        // Mount optional left-hand weapon socket.
        if let idx = asset.leftHandNodeIndex, instance.nodes.indices.contains(idx) {
            let socket = SCNNode()
            socket.name = "duel.weapon.socket.l"
            Self.applySocketTransform(asset.config.leftWeapon, to: socket)
            instance.nodes[idx].addChildNode(socket)
            self.weaponSocketL = socket
            if asset.config.embeddedWeapons != true, let weaponModel = asset.leftWeapon {
                let inst = weaponModel.instantiate()
                inst.root.name = "duel.weapon.mesh.l"
                Self.applySF4PBRCalibration(to: inst.root)
                inst.root.enumerateHierarchy { n, _ in
                    n.castsShadow = false
                    n.categoryBitMask = DuelLightingCategory.world
                }
                socket.addChildNode(inst.root)
                self.leftWeaponInstance = inst
            } else {
                self.leftWeaponInstance = nil
            }
        } else {
            self.weaponSocketL = nil
            self.leftWeaponInstance = nil
        }

        // Exact world-downward physical boot sole markers + 2-bone ground-lock IK chains
        // (automatically handles mirrored right-foot bones whose local +Y points downward).
        var primarySolePairs: [(foot: SCNNode, sole: SCNNode)] = []
        for idx in [asset.leftFootNodeIndex, asset.rightFootNodeIndex].compactMap({ $0 })
            where instance.nodes.indices.contains(idx) {
            let foot = instance.nodes[idx]
            let marker = Self.makeSoleMarker(for: foot, in: modelContainer, scale: baseScale, name: "duel.cascadeur.sole")
            soles.append(marker)
            primarySolePairs.append((foot: foot, sole: marker))
        }
        self.footIKSolver = primarySolePairs.isEmpty ? nil : DuelFootIKSolver(footNodes: primarySolePairs)

        // Compact inner-cranium shadow proxy: strictly inscribed inside the upper skull with color AND depth writes disabled
        // so it casts a grounded head shadow onto the floor without EVER occluding depth inside facial geometry!
        func attachHeadShadowProxy(_ headBone: SCNNode, in container: SCNNode, scale: Float) {
            let r = CGFloat(0.046 / max(0.25, scale))
            let cranium = SCNSphere(radius: r)
            cranium.segmentCount = 10
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = UIColor(white: 0.14, alpha: 1.0)
            mat.colorBufferWriteMask = []
            mat.writesToDepthBuffer = false
            cranium.materials = [mat]
            let proxy = SCNNode(geometry: cranium)
            proxy.name = "duel.head.shadowProxy"
            let headInContainer = headBone.simdConvertPosition(.zero, to: container)
            let centerInContainer = SIMD3<Float>(headInContainer.x, headInContainer.y + 0.062, headInContainer.z + 0.008)
            let localPos = headBone.simdConvertPosition(centerInContainer, from: container)
            proxy.simdPosition = (localPos.x.isFinite && localPos.y.isFinite && localPos.z.isFinite)
                ? localPos
                : SIMD3<Float>(0, Float(r) * 0.65, 0)
            proxy.castsShadow = true
            proxy.categoryBitMask = DuelLightingCategory.world
            headBone.addChildNode(proxy)
        }
        if let hIdx = asset.headNodeIndex, instance.nodes.indices.contains(hIdx) {
            attachHeadShadowProxy(instance.nodes[hIdx], in: modelContainer, scale: baseScale)
        }
        if asset.hero == .wuYong,
           let helmet = instance.nodes.first(where: { $0.name == "Wu_Headgear" }),
           let portrait = instance.nodes.first(where: { $0.name == "WuYong_HighResHead" }) {
            fittedWuHead = (helmet, portrait)
            setHeadgearVisible(headgearIsVisible, animated: false)
        } else if let hIdx = asset.headNodeIndex, instance.nodes.indices.contains(hIdx) {
            let pivot = Self.attachSculptedLobbyHeadgear(
                headBone: instance.nodes[hIdx],
                in: modelContainer,
                hero: asset.hero
            )
            self.headgearPivotNode = pivot
            self.headgearBaseScale = pivot.scale
        }
        Self.attachLobbyCc0SignatureWeapon(nodes: instance.nodes, in: modelContainer, hero: asset.hero, baseScale: baseScale)
        if let altInst = alternateInstance, let altHIdx = asset.alternateHeadNodeIndex,
           altInst.nodes.indices.contains(altHIdx) {
            attachHeadShadowProxy(altInst.nodes[altHIdx], in: modelContainer, scale: alternateBaseScale)
        }
    }

    private static func attachLobbyCc0SignatureWeapon(
        nodes: [SCNNode],
        in container: SCNNode,
        hero: DuelGame.Hero,
        baseScale: Float
    ) {
        let safeScale = max(0.25, baseScale)
        if hero == .gale {
            let forearmL = nodes.first { ($0.name ?? "").lowercased() == "forearm_l" }
            let handL = nodes.first { ($0.name ?? "").lowercased() == "hand_l" }
            let chest = nodes.first {
                let n = ($0.name ?? "").lowercased()
                return n == "chest" || n == "spine_02" || n == "spine2"
            }
            guard let anchor = forearmL ?? handL else { return }
            let anchorPos = anchor.simdConvertPosition(.zero, to: container)
            let handPos = handL?.simdConvertPosition(.zero, to: container)
            let rawArm = (forearmL != nil && handPos != nil) ? (handPos! - anchorPos) : SIMD3<Float>(0, 1, 0)
            let armDir = simd_length_squared(rawArm) > 0.002 ? simd_normalize(rawArm) : SIMD3<Float>(0, 1, 0)
            let torsoPos = chest?.simdConvertPosition(.zero, to: container) ?? SIMD3<Float>(0, 1.25, 0)
            let toArm = anchorPos - torsoPos
            var outward = toArm - armDir * simd_dot(toArm, armDir)
            if simd_length_squared(outward) < 0.002 { outward = SIMD3<Float>(-1, 0, 0) }
            outward = simd_normalize(outward)
            let rightAxis = simd_normalize(simd_cross(armDir, outward))
            let orthoUp = simd_normalize(simd_cross(outward, rightAxis))
            let outwardOffset: SIMD3<Float> = outward * Float(0.105)
            let mountPos: SIMD3<Float>
            if forearmL != nil, let handPos {
                let forearmSpan: SIMD3<Float> = (handPos - anchorPos) * Float(0.48)
                mountPos = anchorPos + forearmSpan + outwardOffset
            } else {
                mountPos = anchorPos + outwardOffset
            }

            let basisInContainer = simd_float4x4(
                SIMD4<Float>(rightAxis.x, rightAxis.y, rightAxis.z, 0),
                SIMD4<Float>(orthoUp.x, orthoUp.y, orthoUp.z, 0),
                SIMD4<Float>(outward.x, outward.y, outward.z, 0),
                SIMD4<Float>(mountPos.x, mountPos.y, mountPos.z, 1)
            )
            let localXf = anchor.simdConvertTransform(basisInContainer, from: container)
            let holder = SCNNode()
            holder.name = "duel.cc0.holder.XuXiaoShield"
            if localXf.columns.3.x.isFinite && localXf.columns.3.y.isFinite && localXf.columns.3.z.isFinite {
                holder.simdTransform = localXf
            }
            anchor.addChildNode(holder)
            let scale: Float = (0.62 / 1.904)
            _ = instantiateLobbyCc0Prop(
                named: "DuelProp_Weapon_XuXiao_Shield",
                parent: holder,
                position: .zero,
                eulerDeg: .zero,
                scale: scale,
                tint: UIColor(red: 0.58, green: 0.44, blue: 0.37, alpha: 1)
            )
        } else if hero == .liu {
            // Mount Liu Quanwei's Obsidian Double-Bladed Shadow Greataxe in his forward lead strike hand (hand_l) along +Z;
            // keep `mesh_emperor_wpn_base` visible since it contains his armored forearms & gloved fists!
            guard let handL = nodes.first(where: { ($0.name ?? "").lowercased() == "hand_l" })
                ?? nodes.first(where: { ($0.name ?? "").lowercased() == "hand_r" }) else { return }
            let scale: Float = (1.04 / 1.908) / safeScale
            _ = instantiateLobbyCc0Prop(
                named: "DuelProp_Weapon_Liu_Greataxe",
                parent: handL,
                position: SIMD3<Float>(0, 0.06 / safeScale, 0.14 / safeScale),
                eulerDeg: SIMD3<Float>(90, 0, 0),
                scale: scale,
                tint: UIColor(red: 0.28, green: 0.26, blue: 0.30, alpha: 1)
            )
        }
    }

    /// Manually equips or removes the warrior's sculpted Eastern headgear in the Lobby 3D showroom
    /// so players can inspect the full likeness head underneath at any time.
    func setHeadgearVisible(_ worn: Bool, animated: Bool = true) {
        headgearIsVisible = worn
        if let fitted = fittedWuHead {
            // Both meshes share the same skeleton. Leave the neck and bones visible.
            // Switch together, without scaling skinned vertices or queuing a delayed hide.
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            fitted.helmet.isHidden = !worn
            fitted.portrait.isHidden = worn
            SCNTransaction.commit()
            return
        }
        guard let pivot = headgearPivotNode else { return }
        let shouldShow = worn && !showingAlternateForm
        pivot.removeAction(forKey: "duel.headgear.toggle")
        let baseScale = headgearBaseScale
        if !animated {
            pivot.scale = baseScale
            pivot.isHidden = !shouldShow
            return
        }
        if shouldShow {
            pivot.isHidden = false
            pivot.scale = SCNVector3(baseScale.x * 0.78, baseScale.y * 0.78, baseScale.z * 0.78)
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.14
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            pivot.scale = baseScale
            SCNTransaction.commit()
        } else {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.12
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeIn)
            SCNTransaction.completionBlock = { [weak pivot] in
                guard let pivot else { return }
                pivot.isHidden = true
                pivot.scale = baseScale
            }
            pivot.scale = SCNVector3(baseScale.x * 0.78, baseScale.y * 0.78, baseScale.z * 0.78)
            SCNTransaction.commit()
        }
    }

    private static func attachSculptedLobbyHeadgear(
        headBone: SCNNode,
        in container: SCNNode,
        hero: DuelGame.Hero
    ) -> SCNNode {
        // Compute upright head-center transform in modelContainer meters matching exact measured skull center (1.77m).
        let headInContainer = headBone.simdConvertPosition(.zero, to: container)
        let centerInContainer = SIMD3<Float>(headInContainer.x, headInContainer.y + 0.045, headInContainer.z + 0.012)
        var uprightInContainer = matrix_identity_float4x4
        uprightInContainer.columns.3 = SIMD4<Float>(centerInContainer.x, centerInContainer.y, centerInContainer.z, 1.0)
        let localTransform = headBone.simdConvertTransform(uprightInContainer, from: container)

        let pivot = SCNNode()
        pivot.name = "duel.headgear.pivot.\(hero.rawValue)"
        if localTransform.columns.3.x.isFinite, localTransform.columns.3.y.isFinite, localTransform.columns.3.z.isFinite {
            pivot.simdTransform = localTransform
        } else {
            pivot.simdPosition = SIMD3<Float>(0, 0.045, 0.012)
        }

        let r: Float = 0.093
        let topH: Float = 0.130
        let chinH: Float = 0.128
        let noseZ: Float = 0.106

        switch hero {
        case .wuYong:
            buildWuYongLobbyHeadgear(parent: pivot, r: r, topH: topH, chinH: chinH, noseZ: noseZ)
        case .gale:
            buildXuXiaoLobbyHeadgear(parent: pivot, r: r, topH: topH, chinH: chinH, noseZ: noseZ)
        case .ember:
            buildSunDengLobbyHeadgear(parent: pivot, r: r, topH: topH, chinH: chinH, noseZ: noseZ)
        case .liu:
            buildLiuQuanweiLobbyHeadgear(parent: pivot, r: r, topH: topH, chinH: chinH, noseZ: noseZ)
        }

        headBone.addChildNode(pivot)
        return pivot
    }

    private static func makeHeadgearPBRMaterial(
        color: UIColor,
        metalness: Float,
        roughness: Float,
        emission: UIColor? = nil,
        doubleSided: Bool = true
    ) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = color
        mat.metalness.contents = NSNumber(value: metalness)
        mat.roughness.contents = NSNumber(value: roughness)
        if let emission {
            mat.emission.contents = emission
        }
        mat.isDoubleSided = doubleSided
        return mat
    }

    @discardableResult
    private static func addHeadgearPart(
        to parent: SCNNode,
        name: String,
        geometry: SCNGeometry,
        material: SCNMaterial
    ) -> SCNNode {
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = name
        node.castsShadow = true
        node.categoryBitMask = DuelLightingCategory.world
        parent.addChildNode(node)
        return node
    }

    private static func makeGeometryFromMesh(
        positions: [SIMD3<Float>],
        texcoords: [SIMD2<Float>],
        indices: [Int32]
    ) -> SCNGeometry {
        var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
        var i = 0
        while i + 2 < indices.count {
            let a = Int(indices[i])
            let b = Int(indices[i + 1])
            let c = Int(indices[i + 2])
            let n = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            normals[a] += n
            normals[b] += n
            normals[c] += n
            i += 3
        }
        for idx in 0..<normals.count {
            let len = simd_length(normals[idx])
            normals[idx] = len > 1e-6 ? (normals[idx] / len) : SIMD3<Float>(0, 1, 0)
        }
        let vData = positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let nData = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        let tData = texcoords.withUnsafeBufferPointer { Data(buffer: $0) }
        let iData = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let stride3 = MemoryLayout<SIMD3<Float>>.stride
        let stride2 = MemoryLayout<SIMD2<Float>>.stride
        let vSource = SCNGeometrySource(
            data: vData,
            semantic: .vertex,
            vectorCount: positions.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: stride3
        )
        let nSource = SCNGeometrySource(
            data: nData,
            semantic: .normal,
            vectorCount: normals.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: stride3
        )
        let tSource = SCNGeometrySource(
            data: tData,
            semantic: .texcoord,
            vectorCount: texcoords.count,
            usesFloatComponents: true,
            componentsPerVector: 2,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: stride2
        )
        let element = SCNGeometryElement(
            data: iData,
            primitiveType: .triangles,
            primitiveCount: indices.count / 3,
            bytesPerIndex: MemoryLayout<Int32>.size
        )
        return SCNGeometry(sources: [vSource, nSource, tSource], elements: [element])
    }

    private static func buildLatheGeometry(profile: [(r: Float, y: Float)], radialSegs: Int) -> SCNGeometry {
        let rings = profile.count
        let vertsPerRing = radialSegs + 1
        var positions: [SIMD3<Float>] = []
        var texcoords: [SIMD2<Float>] = []
        positions.reserveCapacity(rings * vertsPerRing)
        texcoords.reserveCapacity(rings * vertsPerRing)
        for (ri, ring) in profile.enumerated() {
            let v = Float(ri) / Float(max(1, rings - 1))
            for s in 0...radialSegs {
                let u = Float(s) / Float(radialSegs)
                let ang = u * Float.pi * 2.0
                positions.append(SIMD3<Float>(sin(ang) * ring.r, ring.y, cos(ang) * ring.r))
                texcoords.append(SIMD2<Float>(u, v))
            }
        }
        var indices: [Int32] = []
        indices.reserveCapacity((rings - 1) * radialSegs * 6)
        for r in 0..<(rings - 1) {
            let rowA = r * vertsPerRing
            let rowB = (r + 1) * vertsPerRing
            for s in 0..<radialSegs {
                let i0 = Int32(rowA + s)
                let i1 = Int32(rowA + s + 1)
                let i2 = Int32(rowB + s)
                let i3 = Int32(rowB + s + 1)
                indices.append(contentsOf: [i0, i2, i1, i1, i2, i3])
            }
        }
        return makeGeometryFromMesh(positions: positions, texcoords: texcoords, indices: indices)
    }

    private static func buildContouredMaskGeometry(
        radiusX: Float,
        radiusZ: Float,
        yBottom: Float,
        yTop: Float,
        arcHalfDeg: Float,
        noseRidgeOut: Float,
        chinPointOut: Float
    ) -> SCNGeometry {
        let segU = 18
        let segV = 8
        let arcRad = arcHalfDeg * Float.pi / 180.0
        var positions: [SIMD3<Float>] = []
        var texcoords: [SIMD2<Float>] = []
        positions.reserveCapacity((segU + 1) * (segV + 1))
        texcoords.reserveCapacity((segU + 1) * (segV + 1))
        for iv in 0...segV {
            let v = Float(iv) / Float(segV)
            let taper = 1.0 - 0.32 * pow(1.0 - v, 1.4) - 0.05 * pow(v, 2.2)
            let pleat = sin(v * Float.pi * 5.0) * (radiusX * 0.024)
            for iu in 0...segU {
                let u = Float(iu) / Float(segU)
                let ang = -arcRad + (2.0 * arcRad) * u
                let d = (u - 0.5) * 3.8
                let centerBell = exp(-(d * d))
                let topCurve = (centerBell - 0.45) * (radiusX * 0.14) * v
                let y = yBottom + (yTop - yBottom) * v + topCurve
                let ridge = noseRidgeOut * centerBell * sin(v * Float.pi)
                let chin = chinPointOut * centerBell * (1.0 - v)
                let x = sin(ang) * radiusX * taper
                let z = cos(ang) * radiusZ * taper + ridge + chin + pleat
                positions.append(SIMD3<Float>(x, y, z))
                texcoords.append(SIMD2<Float>(u, v))
            }
        }
        let stride = segU + 1
        var indices: [Int32] = []
        indices.reserveCapacity(segU * segV * 6)
        for iv in 0..<segV {
            for iu in 0..<segU {
                let i0 = Int32(iv * stride + iu)
                let i1 = i0 + 1
                let i2 = Int32((iv + 1) * stride + iu)
                let i3 = i2 + 1
                indices.append(contentsOf: [i0, i1, i2, i1, i3, i2])
            }
        }
        return makeGeometryFromMesh(positions: positions, texcoords: texcoords, indices: indices)
    }

    private static func buildTaperedStripGeometry(
        widthStart: Float,
        widthEnd: Float,
        lengthDown: Float,
        segs: Int
    ) -> SCNGeometry {
        var positions: [SIMD3<Float>] = []
        var texcoords: [SIMD2<Float>] = []
        positions.reserveCapacity((segs + 1) * 2)
        texcoords.reserveCapacity((segs + 1) * 2)
        for i in 0...segs {
            let t = Float(i) / Float(segs)
            let hw = (widthStart + (widthEnd - widthStart) * t) * 0.5
            let y = -lengthDown * t
            let z = -sin(t * Float.pi) * abs(lengthDown) * 0.08
            positions.append(SIMD3<Float>(-hw, y, z))
            positions.append(SIMD3<Float>(hw, y, z))
            texcoords.append(SIMD2<Float>(0, t))
            texcoords.append(SIMD2<Float>(1, t))
        }
        var indices: [Int32] = []
        indices.reserveCapacity(segs * 6)
        for i in 0..<segs {
            let i0 = Int32(i * 2)
            let i1 = i0 + 1
            let i2 = i0 + 2
            let i3 = i0 + 3
            indices.append(contentsOf: [i0, i2, i1, i1, i2, i3])
        }
        return makeGeometryFromMesh(positions: positions, texcoords: texcoords, indices: indices)
    }

    private static func addLobbySwayAction(to node: SCNNode, phaseOffset: Double) {
        let up = SCNAction.rotateBy(x: 0.09, y: 0, z: 0.05, duration: 1.15 + phaseOffset * 0.2)
        up.timingMode = .easeInEaseOut
        let down = SCNAction.rotateBy(x: -0.09, y: 0, z: -0.05, duration: 1.15 + phaseOffset * 0.2)
        down.timingMode = .easeInEaseOut
        node.runAction(.repeatForever(.sequence([up, down])))
    }

    private static func instantiateLobbyCc0Prop(
        named resourceName: String,
        parent: SCNNode,
        position: SIMD3<Float>,
        eulerDeg: SIMD3<Float>,
        scale: Float,
        tint: UIColor? = nil
    ) -> SCNNode? {
        guard let model = DuelEnvironmentAssetCache.cachedCc0Prop(named: resourceName) else { return nil }
        let inst = model.instantiate(pruneUnusedSkinJoints: true)
        inst.root.name = "duel.cc0.\(resourceName)"
        inst.root.simdPosition = position
        let k = Float.pi / 180.0
        inst.root.eulerAngles = SCNVector3(eulerDeg.x * k, eulerDeg.y * k, eulerDeg.z * k)
        inst.root.scale = SCNVector3(scale, scale, scale)
        inst.root.enumerateHierarchy { node, _ in
            if node.geometry != nil {
                node.castsShadow = true
                node.categoryBitMask = DuelLightingCategory.world
                for mat in node.geometry?.materials ?? [] {
                    mat.isDoubleSided = true
                    if let tint {
                        mat.multiply.contents = tint
                    }
                }
            }
        }
        parent.addChildNode(inst.root)
        return inst.root
    }

    private static func makeTexturedHeadgearMaterial(
        prefix: String,
        fallbackColor: UIColor,
        metalness: Float,
        roughness: Float,
        uvScale: (Float, Float)
    ) -> SCNMaterial {
        let mat = makeHeadgearPBRMaterial(color: fallbackColor, metalness: metalness, roughness: roughness)
        if let albedo = DuelEnvironmentAssetCache.cachedZeroDollarImage(named: "\(prefix)_albedo") {
            mat.diffuse.contents = albedo
            mat.diffuse.wrapS = .repeat
            mat.diffuse.wrapT = .repeat
            mat.diffuse.contentsTransform = SCNMatrix4MakeScale(uvScale.0, uvScale.1, 1)
            mat.multiply.contents = fallbackColor
        }
        if let normal = DuelEnvironmentAssetCache.cachedZeroDollarImage(named: "\(prefix)_normal") {
            mat.normal.contents = normal
            mat.normal.wrapS = .repeat
            mat.normal.wrapT = .repeat
            mat.normal.contentsTransform = SCNMatrix4MakeScale(uvScale.0, uvScale.1, 1)
            mat.normal.intensity = 1.65
        }
        if let roughImg = DuelEnvironmentAssetCache.cachedZeroDollarImage(named: "\(prefix)_roughness") {
            mat.roughness.contents = roughImg
            mat.roughness.wrapS = .repeat
            mat.roughness.wrapT = .repeat
            mat.roughness.contentsTransform = SCNMatrix4MakeScale(uvScale.0, uvScale.1, 1)
        }
        return mat
    }

    private static func buildWuYongLobbyHeadgear(parent: SCNNode, r: Float, topH: Float, chinH: Float, noseZ: Float) {
        let matBamboo = makeTexturedHeadgearMaterial(prefix: "kasa_bamboo", fallbackColor: UIColor(red: 0.54, green: 0.42, blue: 0.28, alpha: 1), metalness: 0.04, roughness: 0.78, uvScale: (4.0, 2.0))
        let matLacquer = makeHeadgearPBRMaterial(color: UIColor(red: 0.08, green: 0.085, blue: 0.10, alpha: 1), metalness: 0.58, roughness: 0.28)
        let matCrimson = makeHeadgearPBRMaterial(color: UIColor(red: 0.70, green: 0.12, blue: 0.09, alpha: 1), metalness: 0.08, roughness: 0.55)
        let matGold = makeHeadgearPBRMaterial(color: UIColor(red: 0.82, green: 0.64, blue: 0.28, alpha: 1), metalness: 0.90, roughness: 0.24)

        let hat = SCNNode()
        hat.name = "KasaHat"
        hat.simdPosition = SIMD3<Float>(0, topH * 0.36, -r * 0.02)
        hat.eulerAngles = SCNVector3(8.5 * Float.pi / 180.0, 0, 0)
        parent.addChildNode(hat)

        let kasaProfile: [(Float, Float)] = [
            (0.004, r * 1.56), (r * 0.36, r * 1.36), (r * 0.96, r * 1.04),
            (r * 1.78, r * 0.62), (r * 2.58, r * 0.24), (r * 3.18, -r * 0.04),
            (r * 3.34, -r * 0.12), (r * 3.24, -r * 0.18), (r * 2.48, r * 0.16),
            (r * 1.28, r * 0.68), (r * 0.95, r * 0.36)
        ]
        addHeadgearPart(to: hat, name: "KasaDome", geometry: buildLatheGeometry(profile: kasaProfile, radialSegs: 40), material: matBamboo)

        let rimProfile: [(Float, Float)] = [
            (r * 3.12, -r * 0.01), (r * 3.38, -r * 0.11), (r * 3.31, -r * 0.21),
            (r * 3.06, -r * 0.10), (r * 3.12, -r * 0.01)
        ]
        addHeadgearPart(to: hat, name: "KasaRim", geometry: buildLatheGeometry(profile: rimProfile, radialSegs: 40), material: matLacquer)

        let capProfile: [(Float, Float)] = [
            (0.002, r * 1.66), (r * 0.25, r * 1.58), (r * 0.40, r * 1.36), (r * 0.30, r * 1.32)
        ]
        addHeadgearPart(to: hat, name: "KasaFinial", geometry: buildLatheGeometry(profile: capProfile, radialSegs: 24), material: matGold)

        let tassel = SCNNode()
        tassel.simdPosition = SIMD3<Float>(-r * 1.32, r * 0.28, r * 0.18)
        hat.addChildNode(tassel)
        addHeadgearPart(to: tassel, name: "TasselCord", geometry: buildTaperedStripGeometry(widthStart: r * 0.14, widthEnd: r * 0.22, lengthDown: r * 1.55, segs: 6), material: matCrimson)
        addLobbySwayAction(to: tassel, phaseOffset: 0.0)

        if instantiateLobbyCc0Prop(
            named: "DuelProp_Headgear_WuYong_OniMask",
            parent: parent,
            position: SIMD3<Float>(0, -topH * 0.08, noseZ * 0.86),
            eulerDeg: SIMD3<Float>(3, 0, 0),
            scale: (r * 2.18) / 1.267
        ) == nil {
            let maskGeo = buildContouredMaskGeometry(radiusX: r * 1.07, radiusZ: noseZ * 1.08, yBottom: -chinH * 0.94, yTop: -r * 0.14, arcHalfDeg: 78, noseRidgeOut: r * 0.16, chinPointOut: r * 0.10)
            addHeadgearPart(to: parent, name: "OniHalfMaskFallback", geometry: maskGeo, material: matLacquer)
        }
    }

    private static func buildXuXiaoLobbyHeadgear(parent: SCNNode, r: Float, topH: Float, chinH: Float, noseZ: Float) {
        if instantiateLobbyCc0Prop(
            named: "DuelProp_Headgear_XuXiao_Kabuto",
            parent: parent,
            position: SIMD3<Float>(0, topH * 0.28, -r * 0.01),
            eulerDeg: SIMD3<Float>(-3, 0, 0),
            scale: (r * 3.25) / 1.523
        ) != nil {
            return
        }
        let matIron = makeHeadgearPBRMaterial(color: UIColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1), metalness: 0.86, roughness: 0.28)
        let matGold = makeHeadgearPBRMaterial(color: UIColor(red: 0.86, green: 0.68, blue: 0.30, alpha: 1), metalness: 0.92, roughness: 0.22)
        let domeProfile: [(Float, Float)] = [
            (0.004, topH * 1.18), (r * 0.44, topH * 1.12), (r * 0.92, topH * 0.88),
            (r * 1.18, topH * 0.45), (r * 1.24, topH * 0.22)
        ]
        addHeadgearPart(to: parent, name: "MingguangDomeFallback", geometry: buildLatheGeometry(profile: domeProfile, radialSegs: 32), material: matIron)
        let browProfile: [(Float, Float)] = [(r * 1.20, topH * 0.32), (r * 1.29, topH * 0.24), (r * 1.20, topH * 0.16)]
        addHeadgearPart(to: parent, name: "HelmBrowFallback", geometry: buildLatheGeometry(profile: browProfile, radialSegs: 32), material: matGold)
    }

    private static func buildSunDengLobbyHeadgear(parent: SCNNode, r: Float, topH: Float, chinH: Float, noseZ: Float) {
        let matCrimsonCloth = makeTexturedHeadgearMaterial(prefix: "cloth_veil", fallbackColor: UIColor(red: 0.76, green: 0.13, blue: 0.10, alpha: 1), metalness: 0.04, roughness: 0.72, uvScale: (5.0, 1.4))
        let matGold = makeHeadgearPBRMaterial(color: UIColor(red: 0.92, green: 0.72, blue: 0.26, alpha: 1), metalness: 0.94, roughness: 0.20)
        let matVeil = makeTexturedHeadgearMaterial(prefix: "cloth_veil", fallbackColor: UIColor(red: 0.15, green: 0.16, blue: 0.20, alpha: 1), metalness: 0.04, roughness: 0.86, uvScale: (2.6, 1.8))

        let bandProfile: [(Float, Float)] = [
            (r * 1.03, topH * 0.54), (r * 1.11, topH * 0.48), (r * 1.12, topH * 0.30), (r * 1.03, topH * 0.24)
        ]
        addHeadgearPart(to: parent, name: "MartialHeadband", geometry: buildLatheGeometry(profile: bandProfile, radialSegs: 36), material: matCrimsonCloth)

        let goldTrimProfile: [(Float, Float)] = [
            (r * 1.10, topH * 0.44), (r * 1.16, topH * 0.39), (r * 1.10, topH * 0.34)
        ]
        addHeadgearPart(to: parent, name: "SageGoldCircletRing", geometry: buildLatheGeometry(profile: goldTrimProfile, radialSegs: 36), material: matGold)

        let crestGeo = buildContouredMaskGeometry(radiusX: r * 1.16, radiusZ: noseZ * 1.12, yBottom: topH * 0.26, yTop: topH * 0.56, arcHalfDeg: 24, noseRidgeOut: r * 0.07, chinPointOut: 0)
        addHeadgearPart(to: parent, name: "SageGoldBrowCrest", geometry: crestGeo, material: matGold)

        for side in [-1.0 as Float, 1.0 as Float] {
            let fin = SCNNode()
            fin.simdPosition = SIMD3<Float>(side * r * 0.52, topH * 0.44, noseZ * 0.82)
            fin.eulerAngles = SCNVector3(-28 * Float.pi / 180, side * 34 * Float.pi / 180, side * -36 * Float.pi / 180)
            parent.addChildNode(fin)
            addHeadgearPart(to: fin, name: side < 0 ? "CircletWingL" : "CircletWingR", geometry: buildTaperedStripGeometry(widthStart: r * 0.16, widthEnd: r * 0.03, lengthDown: -r * 0.82, segs: 5), material: matGold)
        }

        for side in [-1.0 as Float, 1.0 as Float] {
            let tail = SCNNode()
            tail.simdPosition = SIMD3<Float>(side * r * 0.18, topH * 0.34, -r * 1.10)
            tail.eulerAngles = SCNVector3(24 * Float.pi / 180, side * 14 * Float.pi / 180, side * -12 * Float.pi / 180)
            parent.addChildNode(tail)
            addHeadgearPart(to: tail, name: side < 0 ? "HeadbandTailL" : "HeadbandTailR", geometry: buildTaperedStripGeometry(widthStart: r * 0.20, widthEnd: r * 0.34, lengthDown: r * (side < 0 ? 2.45 : 1.95), segs: 8), material: matCrimsonCloth)
            addLobbySwayAction(to: tail, phaseOffset: side < 0 ? 0.2 : 0.8)
        }

        // Tightly jaw-contoured strictly below-eyes cloth shinobi veil so Sun Deng's hair & fierce eyes stay 100% visible!
        let veilGeo = buildContouredMaskGeometry(radiusX: r * 1.04, radiusZ: noseZ * 1.02, yBottom: -chinH * 0.96, yTop: -r * 0.16, arcHalfDeg: 84, noseRidgeOut: r * 0.11, chinPointOut: r * 0.02)
        addHeadgearPart(to: parent, name: "MartialFaceVeil", geometry: veilGeo, material: matVeil)
    }

    private static func buildLiuQuanweiLobbyHeadgear(parent: SCNNode, r: Float, topH: Float, chinH: Float, noseZ: Float) {
        if instantiateLobbyCc0Prop(
            named: "DuelProp_Headgear_Liu_KitsuneMask",
            parent: parent,
            position: SIMD3<Float>(0, topH * 0.36, noseZ * 0.56),
            eulerDeg: SIMD3<Float>(4, 0, 0),
            scale: (r * 2.15) / 1.06
        ) != nil {
            return
        }
        let matMask = makeHeadgearPBRMaterial(color: UIColor(red: 0.12, green: 0.115, blue: 0.145, alpha: 1), metalness: 0.65, roughness: 0.25)
        let spiritGeo = buildContouredMaskGeometry(radiusX: r * 1.07, radiusZ: noseZ * 1.08, yBottom: -chinH * 0.92, yTop: -r * 0.12, arcHalfDeg: 78, noseRidgeOut: r * 0.18, chinPointOut: r * 0.12)
        addHeadgearPart(to: parent, name: "SpiritMaskFallback", geometry: spiritGeo, material: matMask)
    }

    /// Places a sole marker at the exact physical bottom of the boot beneath `foot` in bind pose,
    /// converting world-downward into `foot`'s local axes so mirrored upside-down `foot_r` bones never invert!
    private static func makeSoleMarker(for foot: SCNNode, in container: SCNNode, scale: Float, name: String) -> SCNNode {
        let footPos = foot.simdConvertPosition(.zero, to: container)
        let toeChild = foot.childNodes.first { ($0.name ?? "").lowercased().contains("toe") }
        let soleYInContainer: Float
        if let toeChild {
            let toePos = toeChild.simdConvertPosition(.zero, to: container)
            // Toe joint sits ~2.6cm above the physical boot sole bottom in standard 1.0-scale SF4 rigs.
            soleYInContainer = max(0.0, toePos.y - 0.026 * max(0.25, scale))
        } else {
            soleYInContainer = max(0.0, footPos.y - min(0.13, max(0.04, footPos.y)))
        }
        let drop = max(0.03, min(0.16, footPos.y - soleYInContainer))
        let soleInContainer = SIMD3<Float>(footPos.x, footPos.y - drop, footPos.z)
        let marker = SCNNode()
        marker.name = name
        marker.simdPosition = foot.simdConvertPosition(soleInContainer, from: container)
        foot.addChildNode(marker)
        return marker
    }

    private static func applySocketTransform(_ cfg: DuelCascadeurCharacterConfig.SocketTransform?, to node: SCNNode) {
        if let pos = cfg?.position, pos.count == 3 {
            node.position = SCNVector3(pos[0], pos[1], pos[2])
        }
        if let deg = cfg?.eulerDeg, deg.count == 3 {
            let k = Float.pi / 180
            node.eulerAngles = SCNVector3(deg[0] * k, deg[1] * k, deg[2] * k)
        }
        if let s = cfg?.scale, s > 0.001 {
            node.scale = SCNVector3(s, s, s)
        }
    }

    private func sample(_ role: DuelCascadeurCharacterAsset.ClipRole, progress: Float, into target: inout GLTFModel.Pose, alternate: Bool = false) {
        if alternate, let altModel = asset.alternateModel {
            target.reset(from: altModel.restPose)
            guard let name = asset.alternateClipMap[role], let clip = altModel.clips[name] else { return }
            let start = asset.alternateClipStarts[name] ?? 0
            let span = max(0, clip.duration - start)
            let clamped = min(1, max(0, progress))
            clip.sample(at: start + span * clamped, into: &target)
            return
        }
        target.reset(from: asset.model.restPose)
        guard let name = asset.clipMap[role], let clip = asset.model.clips[name] else { return }
        let start = asset.clipStarts[name] ?? 0
        let span = max(0, clip.duration - start)
        let clamped = min(1, max(0, progress))
        clip.sample(at: start + span * clamped, into: &target)
    }

    /// Runtime bone-space repair for SF4 Unity-exported `scapular_l`/`scapular_r` shoulder pauldrons
    /// (which carry a corrupted 95.4° / -29.88cm parent-space offset covering Xu Xiao's & Sun Deng's arms across all clips!)
    /// and damping of Xu Xiao's frozen +29° `biceps_twist_r` forearm pinch on neutral/chain clips.
    private func sanitizeRigPose(_ target: inout GLTFModel.Pose, role: DuelCascadeurCharacterAsset.ClipRole, model: GLTFModel) {
        let pairs: [(Int?, Int?)] = [
            (asset.scapularLNodeIndex, asset.clavicleLNodeIndex),
            (asset.scapularRNodeIndex, asset.clavicleRNodeIndex)
        ]
        for (scapOpt, clavOpt) in pairs {
            guard let sIdx = scapOpt,
                  sIdx < target.translation.count,
                  sIdx < model.restPose.translation.count else { continue }
            let restT = model.restPose.translation[sIdx]
            if simd_distance(target.translation[sIdx], restT) > 0.12 {
                target.translation[sIdx] = restT
                let restR = model.restPose.rotation[sIdx]
                if let cIdx = clavOpt,
                   cIdx < target.rotation.count,
                   cIdx < model.restPose.rotation.count {
                    let clavDelta = target.rotation[cIdx] * model.restPose.rotation[cIdx].inverse
                    let follow = simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), clavDelta, 0.35)
                    target.rotation[sIdx] = simd_normalize(follow * restR)
                } else {
                    target.rotation[sIdx] = restR
                }
            }
        }
        if asset.hero == .gale,
           let bIdx = asset.bicepsTwistRNodeIndex,
           bIdx < target.rotation.count,
           bIdx < model.restPose.rotation.count,
           (role == .idle || role == .walk || role == .backstep || role == .guardPose || role == .legionShadowChain) {
            target.rotation[bIdx] = simd_normalize(
                simd_slerp(target.rotation[bIdx], model.restPose.rotation[bIdx], 0.55)
            )
        }
    }

    /// Uniform orthonormal hero scale — zero non-uniform horizontal head/face stretching!
    private var heroMassXZ: Float {
        switch asset.hero {
        case .gale: return 1.05
        case .wuYong: return 1.03
        case .ember: return 1.02
        case .liu: return 1.02
        }
    }

    private var heroMassY: Float {
        heroMassXZ
    }

    /// Drives bespoke SF4-style 3.4s Round-1 entrance poses (including Xu Xiao seated astride his
    /// armored gothic warhorse, Wu Yong iaido blade draw, Sun Deng golden-cloud vault flourish,
    /// and Liu Quanwei imperial violet shadow stance).
    func applyIntroPose(
        clipRole: DuelCascadeurCharacterAsset.ClipRole,
        progress: Float,
        facing: Int,
        riderWeight: Float = 0,
        armRaiseRad: Float = 0,
        torsoLeanRad: Float = 0
    ) {
        let clampedP = max(0, min(1, progress))
        sample(clipRole, progress: clampedP, into: &pose, alternate: false)
        sanitizeRigPose(&pose, role: clipRole, model: asset.model)
        if let pIdx = asset.pelvisNodeIndex,
           pIdx < pose.translation.count, pIdx < asset.model.restPose.translation.count {
            let restPos = asset.model.restPose.translation[pIdx]
            let dz = pose.translation[pIdx].z - restPos.z
            pose.translation[pIdx].z = restPos.z + max(-0.08, min(0.08, dz))
            let dy = pose.translation[pIdx].y - restPos.y
            if dy > 0 && riderWeight > 0.01 {
                pose.translation[pIdx].y = restPos.y
            }
        }
        for nodeIndex in asset.model.animated {
            instance.nodes[nodeIndex].simdTransform = pose.transform(nodeIndex)
        }
        let fSign = Float(facing >= 0 ? 1 : -1)
        if riderWeight > 0.01 {
            footIKSolver?.applyMountedStraddlePose(weight: riderWeight, facingSign: fSign)
        }
        let pitchAxis = SIMD3<Float>(0, 0, fSign)
        if abs(torsoLeanRad) > 0.002, let sIdx = asset.spineNodeIndex, instance.nodes.indices.contains(sIdx) {
            Self.applyAdditiveWorldRotation(node: instance.nodes[sIdx], angle: torsoLeanRad, worldAxis: pitchAxis)
        }
        if abs(armRaiseRad) > 0.002, let rIdx = asset.rightForearmNodeIndex, instance.nodes.indices.contains(rIdx) {
            Self.applyAdditiveWorldRotation(node: instance.nodes[rIdx], angle: armRaiseRad * 0.45, worldAxis: pitchAxis)
            if let upperArm = instance.nodes[rIdx].parent {
                Self.applyAdditiveWorldRotation(node: upperArm, angle: armRaiseRad * 0.72, worldAxis: pitchAxis)
            }
        }
        let s = baseScale * heroMassXZ
        let curS = instance.root.scale
        if abs(curS.x - s) > 0.0005 || abs(curS.y - s) > 0.0005 || abs(curS.z - s) > 0.0005 {
            instance.root.scale = SCNVector3(s, s, s)
        }
    }

    private static func lowestSoleY(in soleNodes: [SCNNode]) -> Float? {
        var lowest: Float?
        for node in soleNodes {
            let y = node.worldPosition.y
            guard y.isFinite else { continue }
            if let cur = lowest {
                if y < cur { lowest = y }
            } else {
                lowest = y
            }
        }
        return lowest
    }

    func applyShowroomIdle(progress: Float = 0, alternateForm: Bool = false) {
        let useAlt = alternateForm && alternateInstance != nil
        showingAlternateForm = useAlt
        instance.root.isHidden = useAlt
        alternateInstance?.root.isHidden = !useAlt
        headgearPivotNode?.isHidden = useAlt || !headgearIsVisible
        if useAlt, let altModel = asset.alternateModel, let altInst = alternateInstance, var curAlt = alternatePose {
            sample(.idle, progress: progress, into: &curAlt, alternate: true)
            for nodeIndex in altModel.animated {
                altInst.nodes[nodeIndex].simdTransform = curAlt.transform(nodeIndex)
            }
            alternatePose = curAlt
        } else {
            sample(.idle, progress: progress, into: &pose, alternate: false)
            sanitizeRigPose(&pose, role: .idle, model: asset.model)
            for nodeIndex in asset.model.animated {
                instance.nodes[nodeIndex].simdTransform = pose.transform(nodeIndex)
            }
            for (i, material) in instance.materials.enumerated() {
                material.multiply.contents = faceMaterialIndices.contains(i) ? UIColor.white : defaultBodyMultiply
            }
        }
        modelContainer.opacity = 1
    }

    /// Plays a brief weapon salute / combat flourish when the user taps the 3D hero in the lobby courtyard.
    func applyShowroomFlourish(progress: Float) {
        let clamped = min(1.0, max(0.0, progress))
        sample(.weaponForward, progress: clamped, into: &pose, alternate: false)
        if clamped > 0.78 {
            let returnWeight = (clamped - 0.78) / 0.22
            sample(.idle, progress: 0, into: &transition, alternate: false)
            pose.blend(toward: transition, weight: returnWeight, nodes: asset.model.animated)
        }
        sanitizeRigPose(&pose, role: .weaponForward, model: asset.model)
        for nodeIndex in asset.model.animated {
            instance.nodes[nodeIndex].simdTransform = pose.transform(nodeIndex)
        }
        for (i, material) in instance.materials.enumerated() {
            material.multiply.contents = faceMaterialIndices.contains(i) ? UIColor.white : defaultBodyMultiply
        }
        modelContainer.opacity = 1
    }

    /// Ground-clamps the showroom rig's lowest boot sole cleanly ON TOP OF the pedestal stone (+4mm).
    func clampShowroomGround(targetY: Float = 0) {
        let activeSoles = showingAlternateForm ? alternateSoles : soles
        guard let low = Self.lowestSoleY(in: activeSoles) else { return }
        let delta = max(-0.35, min(0.45, (targetY + 0.004) - low))
        modelContainer.position.y += delta
    }

    /// World position of the fighter's left hand (used by Legion King's 3D 18-Link Shadow Chain emitter!).
    func leftHandWorldPosition(fallback: SIMD3<Float>) -> SIMD3<Float> {
        if let idx = asset.leftHandNodeIndex, instance.nodes.indices.contains(idx) {
            let w = instance.nodes[idx].simdWorldPosition
            if w.x.isFinite && w.y.isFinite { return w }
        }
        return fallback
    }

    /// World position of the fighter's chest/torso (used by Xu Xiao's Chain Snare & Torso Shackle Rings!).
    func chestWorldPosition(fallback: SIMD3<Float>) -> SIMD3<Float> {
        let activeNodes = showingAlternateForm ? (alternateInstance?.nodes ?? instance.nodes) : instance.nodes
        let idx = showingAlternateForm
            ? (asset.alternateChestNodeIndex ?? asset.alternateSpineNodeIndex)
            : (asset.chestNodeIndex ?? asset.spineNodeIndex)
        if let idx, activeNodes.indices.contains(idx) {
            let w = activeNodes[idx].simdWorldPosition
            if w.x.isFinite && w.y.isFinite { return w }
        }
        return fallback
    }

    /// World positions of the fighter's left & right boot sole markers for Dual-Foot Ground Contact Shadows.
    func footSoleWorldPositions() -> (left: SIMD3<Float>?, right: SIMD3<Float>?) {
        let activeSoles = showingAlternateForm ? alternateSoles : soles
        let l: SIMD3<Float>? = activeSoles.count > 0 ? activeSoles[0].simdWorldPosition : nil
        let r: SIMD3<Float>? = activeSoles.count > 1 ? activeSoles[1].simdWorldPosition : nil
        return (l, r)
    }

    /// Applies an additive world-space rotation delta onto a skeleton bone regardless of rig bind axes.
    private static func applyAdditiveWorldRotation(node: SCNNode, angle: Float, worldAxis: SIMD3<Float>) {
        guard abs(angle) > 0.0005, simd_length_squared(worldAxis) > 0.0001 else { return }
        let axis = simd_normalize(worldAxis)
        let qDeltaWorld = simd_quatf(angle: angle, axis: axis)
        let qParent = node.parent?.simdWorldOrientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let qLocal = node.simdOrientation
        node.simdOrientation = simd_normalize(qParent.inverse * qDeltaWorld * qParent * qLocal)
    }

    func pose(_ fighter: DuelGame.Fighter, tick: Int, grapple: DuelGame.Grapple?, index: Int,
              phase: DuelGame.Phase, shogun: DuelShogunState?, arenaKit: DuelArenaKitState? = nil,
              hitStopShiverX: Float = 0, subframeAlpha: Float = 1.0, hitStop: Int = 0,
              opponentWorldPos: SIMD3<Float>? = nil, maxHealth: Int = 5000,
              impaleBladeAnchor: (point: SIMD3<Float>, tangent: SIMD3<Float>, attackerFacing: Int)? = nil,
              root: SCNNode) {
        let nowWall = CACurrentMediaTime()
        let wallDtSec: Float = lastPoseWallTime > 0
            ? Float(min(0.033, max(0.0, nowWall - lastPoseWallTime)))
            : (1.0 / 60.0)
        lastPoseWallTime = nowWall

        if tick < lastTick {
            lastKey = nil
            hasSimPos = false
            lastContinuousTick = 0
            wasInHitStop = false
            blendElapsedTicks = 0
            lastRecoilImpulseStunTick = -1
            currentFootIKWeight = 0.85
            crouchBlend = 0
            lastStunValue = 0
            lastFlashValue = 0
            lastHealthValue = fighter.health
            wasImpaled = false
            impaleStartTick = 0
            wasBeingThrown = false
            throwStartTick = 0
            wasChainCaptured = false
            chainCaptureStartTick = 0
            wasAirborne = false
            jumpStartTick = 0
            lastKnockdownValue = 0
            knockdownInitialTicks = 54
            headLookAt.reset()
            verletCloth?.reset()
        }

        let targetX = Float(fighter.x) / 1000
        let targetY = Float(fighter.y) / 1000
        if tick != lastTick || !hasSimPos {
            if !hasSimPos || abs(targetX - currSimX) > 1.4 || abs(targetY - currSimY) > 1.2 {
                prevSimX = targetX
                prevSimY = targetY
            } else {
                prevSimX = currSimX
                prevSimY = currSimY
            }
            currSimX = targetX
            currSimY = targetY
            hasSimPos = true

            // Track stun onset accurately on EVERY fresh contact (including punishing a longer Guard Break,
            // Perfect Parry, Chain Snag, or Counter-Hit where new stun <= remaining stun!).
            let freshHitContact = fighter.flash > lastFlashValue ||
                (lastHealthValue >= 0 && fighter.health < lastHealthValue)
            if fighter.stun > 0 {
                if lastStunValue == 0 || fighter.stun > lastStunValue || freshHitContact {
                    stunStartTick = tick
                    stunTotalTicks = max(10, fighter.stun)
                    impactWeight = hitStop > 0
                        ? min(1.30, max(0.62, Float(hitStop) / 7.0))
                        : 0.78
                }
            }
            lastStunValue = fighter.stun
            lastFlashValue = fighter.flash
            lastHealthValue = fighter.health

            if fighter.isImpaled && !wasImpaled { impaleStartTick = tick }
            wasImpaled = fighter.isImpaled

            if fighter.isBeingThrown && !wasBeingThrown { throwStartTick = tick }
            wasBeingThrown = fighter.isBeingThrown

            if fighter.isChainCaptured && !wasChainCaptured { chainCaptureStartTick = tick }
            wasChainCaptured = fighter.isChainCaptured

            let isNowAirborne = fighter.y > 0 || fighter.velocityY > 0
            if isNowAirborne && !wasAirborne {
                jumpStartTick = tick
            }
            wasAirborne = isNowAirborne

            // Track knockdown slam onset & total duration for full clip playback and ground bounce physics.
            if fighter.knockdown > 28 {
                if lastKnockdownValue <= 28 || fighter.knockdown > lastKnockdownValue {
                    knockdownStartTick = tick
                    knockdownInitialTicks = max(40, fighter.knockdown)
                }
            }
            lastKnockdownValue = fighter.knockdown
        }

        let alpha = min(1.0, max(0.0, subframeAlpha))
        // Guarantee strictly monotonic continuous time across 120Hz subframes & hit-stop release
        // (eliminates the jarring 1-frame backwards rewind when hitStop drops from 1 -> 0!).
        let rawContinuousTick: Float
        if hitStop > 0 {
            wasInHitStop = true
            rawContinuousTick = Float(tick)
        } else if wasInHitStop && tick == lastTick {
            rawContinuousTick = Float(tick)
        } else {
            if tick != lastTick { wasInHitStop = false }
            rawContinuousTick = Float(tick) + (alpha - 1.0)
        }
        let continuousTick = max(lastContinuousTick, rawContinuousTick)
        lastContinuousTick = continuousTick
        let subframeOffset = continuousTick - Float(tick)

        // Emperor -> Shadow Beast live 3D mesh swap!
        let useAlternateForm: Bool
        if alternateInstance != nil, case .emperor(let emp) = arenaKit, emp.isBeastForm {
            useAlternateForm = true
        } else {
            useAlternateForm = false
        }
        if useAlternateForm != showingAlternateForm {
            showingAlternateForm = useAlternateForm
            instance.root.isHidden = useAlternateForm
            alternateInstance?.root.isHidden = !useAlternateForm
            headgearPivotNode?.isHidden = useAlternateForm || !headgearIsVisible
            lastKey = nil
        }

        let (key, role, progress, blendTicks) = selectClip(
            fighter: fighter,
            tick: tick,
            subframeOffset: subframeOffset,
            index: index,
            phase: phase,
            shogun: shogun,
            arenaKit: arenaKit
        )

        let hadPose = lastKey != nil
        let isReactiveHitBlend = fighter.stun > 0 || fighter.knockdown > 0
        if lastKey != key {
            blendElapsedTicks = 0
        }
        let simBlendElapsed = max(0, Float(tick - changedAt) + subframeOffset)
        if hitStop > 0 && isReactiveHitBlend {
            // Snap rapidly into impact recoil during hit-stop so freeze frames lock on a dramatic flinch pose!
            blendElapsedTicks = min(Float(max(1, blendTicks)), blendElapsedTicks + wallDtSec * 60.0 * 1.25)
        } else if lastKey == key {
            blendElapsedTicks = max(blendElapsedTicks, simBlendElapsed)
        }

        let oppDistMeters: Float = opponentWorldPos.map { abs($0.x - currSimX) } ?? 9.0
        let pelvisForwardCap: Float = oppDistMeters < 1.25 ? 0.08 : 0.10
        let clampPelvisForward = fighter.y == 0 &&
            !(fighter.attack?.move.isRoll == true || fighter.attack?.move.isDash == true) &&
            !(role == .monkeyAscensionPerch || role == .monkeyAscensionPlunge || role == .monkeyHeavenlyPillar)

        if useAlternateForm, let altModel = asset.alternateModel, let altInst = alternateInstance,
           var curAltPose = alternatePose, var curAltTrans = alternateTransition {
            if lastKey != key {
                curAltTrans.reset(from: curAltPose)
                changedAt = tick
            }
            sample(role, progress: progress, into: &curAltPose, alternate: true)
            if hadPose && blendTicks > 0 {
                let u = min(1.0, max(0.0, blendElapsedTicks / Float(blendTicks)))
                let smooth = u * u * (3.0 - 2.0 * u)
                let weight = 1.0 - smooth
                if weight > 0.001 {
                    curAltPose.blend(toward: curAltTrans, weight: weight, nodes: altModel.animated)
                }
            }
            if let pIdx = asset.alternatePelvisNodeIndex,
               pIdx < curAltPose.translation.count, pIdx < altModel.restPose.translation.count {
                let restPos = altModel.restPose.translation[pIdx]
                if clampPelvisForward {
                    let dz = curAltPose.translation[pIdx].z - restPos.z
                    curAltPose.translation[pIdx].z = restPos.z + max(-pelvisForwardCap, min(pelvisForwardCap, dz))
                }
                if role == .jump {
                    // Strip baked vertical jump lift so physics `interpY` is the SOLE altitude driver (fixes double-elevation!).
                    let dy = curAltPose.translation[pIdx].y - restPos.y
                    if dy > 0 { curAltPose.translation[pIdx].y = restPos.y }
                } else if role == .ultimate, let atk = fighter.attack, atk.age < 5 {
                    // Ease Beast ultimate frame-0 1.88m pelvis leap over 4 ticks so it never pops instantaneously.
                    let ease = min(1.0, max(0.0, (Float(atk.age) + subframeOffset) / 4.0))
                    let dy = curAltPose.translation[pIdx].y - restPos.y
                    curAltPose.translation[pIdx].y = restPos.y + dy * ease
                }
            }
            for nodeIndex in altModel.animated {
                altInst.nodes[nodeIndex].simdTransform = curAltPose.transform(nodeIndex)
            }
            alternatePose = curAltPose
            alternateTransition = curAltTrans
        } else {
            if lastKey != key {
                transition.reset(from: pose)
                changedAt = tick
            }
            sample(role, progress: progress, into: &pose, alternate: false)
            if hadPose && blendTicks > 0 {
                let u = min(1.0, max(0.0, blendElapsedTicks / Float(blendTicks)))
                let smooth = u * u * (3.0 - 2.0 * u)
                let weight = 1.0 - smooth
                if weight > 0.001 {
                    pose.blend(toward: transition, weight: weight, nodes: asset.model.animated)
                }
            }
            sanitizeRigPose(&pose, role: role, model: asset.model)
            if let pIdx = asset.pelvisNodeIndex,
               pIdx < pose.translation.count, pIdx < asset.model.restPose.translation.count {
                let restPos = asset.model.restPose.translation[pIdx]
                if clampPelvisForward {
                    let dz = pose.translation[pIdx].z - restPos.z
                    pose.translation[pIdx].z = restPos.z + max(-pelvisForwardCap, min(pelvisForwardCap, dz))
                }
                if role == .jump {
                    // Strip baked vertical jump lift so physics `interpY` is the SOLE altitude driver (fixes double-elevation!).
                    let dy = pose.translation[pIdx].y - restPos.y
                    if dy > 0 { pose.translation[pIdx].y = restPos.y }
                }
            }
            for nodeIndex in asset.model.animated {
                instance.nodes[nodeIndex].simdTransform = pose.transform(nodeIndex)
            }
        }
        lastKey = key
        lastTick = tick

        // Grand Inquisitor Form of Light: genuinely soar above the battlefield with subtle divine hover!
        let inquisitorSoaring: Bool
        if case .inquisitor(let inq) = arenaKit, inq.isInFormOfLight, fighter.knockdown == 0 {
            inquisitorSoaring = true
        } else {
            inquisitorSoaring = false
        }
        let soarOffsetY: Float = inquisitorSoaring ? (0.58 + sin(continuousTick * 0.14) * 0.05) : 0

        // Monkey King Ascension Perch/Plunge/Pillar: SF4 baked clips already carry true vertical pelvis elevation!
        let isMonkeyBakedElevation = asset.config.embeddedWeapons == true &&
            (role == .monkeyAscensionPerch || role == .monkeyAscensionPlunge || role == .monkeyHeavenlyPillar)
        let isMonkeyPerched: Bool = {
            if case .monkeyKing(let mk) = arenaKit { return mk.isPerchedOnPillar }
            return false
        }()

        // Nonna Flame Form (True Shape) OR Emperor Beast fallback (when beast GLB absent): grow to 1.14x stature!
        let nonnaTrueShape: Bool = {
            if case .nonna(let nonna) = arenaKit, nonna.isInFlameForm { return true }
            return false
        }()
        let emperorFallbackBeastScale: Bool = {
            if !useAlternateForm, case .emperor(let emp) = arenaKit, emp.isBeastForm { return true }
            return false
        }()
        let formBoost: Float = (nonnaTrueShape || emperorFallbackBeastScale) ? 1.14 : 1.0
        let sxz = baseScale * heroMassXZ * formBoost
        let sy = baseScale * heroMassY * formBoost
        let curScale = instance.root.scale
        if abs(curScale.x - sxz) > 0.0005 || abs(curScale.y - sy) > 0.0005 || abs(curScale.z - sxz) > 0.0005 {
            instance.root.scale = SCNVector3(sxz, sy, sxz)
        }
        if let altInst = alternateInstance {
            let altUniform = alternateBaseScale * 1.05
            let curAltS = altInst.root.scale
            if abs(curAltS.x - altUniform) > 0.0005 || abs(curAltS.y - altUniform) > 0.0005 {
                altInst.root.scale = SCNVector3(altUniform, altUniform, altUniform)
            }
        }

        // Smooth sub-frame X/Y interpolation for silky 120fps rendering without hit-stop snap-back.
        let interpX = (hitStop > 0 || wasInHitStop) ? currSimX : (prevSimX + (currSimX - prevSimX) * alpha)
        let interpY = (hitStop > 0 || wasInHitStop) ? currSimY : (prevSimY + (currSimY - prevSimY) * alpha)

        // Secondary damped ground bounce synced to actual floor touch (~16 ticks / p~0.65 into remapped knockdown clip).
        var kdBounceY: Float = 0
        if fighter.knockdown > 28 && fighter.y == 0 {
            let kdElapsed = max(0, Float(tick - knockdownStartTick) + subframeOffset)
            if kdElapsed >= 16 && kdElapsed < 24 {
                let u = (kdElapsed - 16) / 8.0
                kdBounceY = sin(u * .pi) * 0.088
            } else if kdElapsed >= 24 && kdElapsed < 29 {
                let u = (kdElapsed - 24) / 5.0
                kdBounceY = sin(u * .pi) * 0.026
            }
        }

        // C1-continuous second-order impulse-spring hit recoil: snaps immediately on Frame 1 of impact
        // so hit-stop frames freeze on a dramatic body-rocking recoil instead of stiff upright idle!
        let isGuardingRecoil = fighter.stun > 0 && fighter.guarding
        if tick < lastRecoilTick {
            recoilSpringPos = 0
            recoilSpringVel = 0
            smoothedVelocityX = 0
            lastRecoilImpulseStunTick = -1
        }
        if tick != lastRecoilTick {
            lastRecoilTick = tick
            let deltaX = currSimX - prevSimX
            smoothedVelocityX += (deltaX - smoothedVelocityX) * 0.28
        }
        let freshImpactOnset = fighter.flash > 0 && (
            (fighter.stun > 0 && stunStartTick != lastRecoilImpulseStunTick) ||
            (fighter.knockdown > 28 && knockdownStartTick != lastRecoilImpulseStunTick)
        )
        if freshImpactOnset {
            lastRecoilImpulseStunTick = fighter.stun > 0 ? stunStartTick : knockdownStartTick
            let weightScale = isGuardingRecoil ? min(1.05, 0.72 + 0.30 * impactWeight) : min(1.32, 1.08 * impactWeight)
            recoilSpringPos = min(1.35, max(recoilSpringPos, 0.52 * weightScale))
            recoilSpringVel = max(recoilSpringVel, 0.68 * weightScale)
        } else if abs(recoilSpringPos) > 0.0001 || abs(recoilSpringVel) > 0.0001 {
            let dtTicks = wallDtSec * 60.0 * (hitStop > 0 ? 0.55 : 1.0)
            let k: Float = isGuardingRecoil ? 0.24 : 0.14
            let c: Float = isGuardingRecoil ? 0.50 : 0.36
            let accel = -k * recoilSpringPos - c * recoilSpringVel
            recoilSpringVel += accel * dtTicks
            recoilSpringPos += recoilSpringVel * dtTicks
            if abs(recoilSpringPos) < 0.008 && abs(recoilSpringVel) < 0.008 {
                recoilSpringPos = 0
                recoilSpringVel = 0
            }
        }
        let hitReactStrength: Float = recoilSpringPos
        let lowHipDipY: Float = (!isGuardingRecoil && fighter.lastHitZone == .low && fighter.y == 0)
            ? (-0.075 * max(0, hitReactStrength))
            : 0

        let posY: Float = isMonkeyBakedElevation ? 0 : (interpY + soarOffsetY + kdBounceY + lowHipDipY)
        root.position = SCNVector3(interpX + hitStopShiverX, posY, 0)
        let baseYaw: Float = (fighter.facing > 0 ? .pi / 2 : -.pi / 2) + facingYawOffsetRad
        var roll: Float = 0
        let activeClipMap = useAlternateForm ? asset.alternateClipMap : asset.clipMap
        if fighter.isImpaled {
            // Victim curled on Odachi during Stage 1 skewer hold, then flipped cleanly overhead in Stage 2!
            let impaleElapsed = max(0, Float(tick - impaleStartTick) + subframeOffset)
            let fSign = Float(impaleBladeAnchor?.attackerFacing ?? -fighter.facing)
            if impaleElapsed < 10 {
                let u = min(1.0, impaleElapsed / 10.0)
                roll = -fSign * (0.28 + 0.34 * u)
            } else {
                let u = min(1.0, (impaleElapsed - 10.0) / 14.0)
                let ease = u * u * (3.0 - 2.0 * u)
                roll = -fSign * (0.62 + ease * (.pi * 0.92))
            }
        } else if fighter.isBeingThrown {
            // Victim gripped in Stage 1 clinch then flipped overhead across the shoulder into ground slam!
            let throwElapsed = max(0, Float(tick - throwStartTick) + subframeOffset)
            let fSign = Float(fighter.facing)
            if throwElapsed < 8 {
                let u = min(1.0, throwElapsed / 8.0)
                roll = -fSign * (0.14 + 0.20 * u)
            } else {
                let u = min(1.0, (throwElapsed - 8.0) / 10.0)
                let ease = u * u * (3.0 - 2.0 * u)
                roll = fSign * (0.34 + ease * (.pi * 0.85))
            }
        } else if fighter.isChainCaptured {
            // Victim cinched by Xu Xiao's iron chain -> hoisted upside-down overhead -> slammed face-first into stone!
            let chainElapsed = max(0, Float(tick - chainCaptureStartTick) + subframeOffset)
            let fSign = Float(fighter.facing)
            if chainElapsed < 4 {
                let u = min(1.0, chainElapsed / 4.0)
                roll = -fSign * (0.18 + 0.16 * u)
            } else {
                let u = min(1.0, (chainElapsed - 4.0) / 12.0)
                let ease = u * u * (3.0 - 2.0 * u)
                roll = fSign * (0.28 + ease * (.pi * 0.82))
            }
        } else if fighter.knockdown > 0 && activeClipMap[.knockdown] == activeClipMap[.idle] {
            // Fallback visual tip when knockdown clip has not been authored yet.
            roll = -Float(fighter.facing) * .pi / 2
            root.position.y = 0.25 + kdBounceY
            root.position.x -= Float(fighter.facing) * 0.85
        } else if fighter.y > 0 && fighter.stun > 0 && !isGuardingRecoil && fighter.knockdown == 0 {
            // SF4 airborne juggle pitch: launched victims visibly tumble back while rising and level out as they fall!
            let velRatio = max(-1.0, min(1.0, Float(fighter.velocityY) / 140.0))
            roll = Float(fighter.facing) * (0.42 + 0.34 * velRatio)
        }
        root.simdOrientation = simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1)) *
            simd_quatf(angle: baseYaw, axis: SIMD3<Float>(0, 1, 0))

        // Wu Yong Attacker Impale Choreography: additive spine/chest/arm hoist (Stage 1) -> overhead-to-behind-back whip (Stage 2)!
        if fighter.hero == .wuYong, let attack = fighter.attack, attack.spawned,
           (attack.move == .weaponForward || attack.move == .shogunFierceReprisal) {
            let impaleElapsed = max(0, Float(attack.age - attack.chargeTicks) + subframeOffset)
            let pitchAxis = SIMD3<Float>(0, 0, 1)
            let backDir = Float(fighter.facing) // +Z pitches upper body backward over head toward Wu Yong's rear.
            let spinePitch: Float
            let armPitch: Float
            if impaleElapsed < 10 {
                let u = min(1.0, impaleElapsed / 10.0)
                // Lift the skewered foe visibly upward off the courtyard stone!
                spinePitch = backDir * (0.10 + 0.16 * u)
                armPitch = backDir * (0.24 + 0.34 * u)
            } else {
                let u = min(1.0, (impaleElapsed - 10.0) / 14.0)
                let ease = u * u * (3.0 - 2.0 * u)
                // Violent overhead heave -> behind-the-back slam arc!
                spinePitch = backDir * (0.26 + 0.42 * ease)
                armPitch = backDir * (0.58 + 1.02 * ease)
            }
            if let idx = asset.spineNodeIndex, instance.nodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: instance.nodes[idx], angle: spinePitch * 0.55, worldAxis: pitchAxis)
            }
            if let idx = asset.chestNodeIndex, instance.nodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: instance.nodes[idx], angle: spinePitch * 0.45, worldAxis: pitchAxis)
            }
            if let idx = asset.rightForearmNodeIndex, instance.nodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: instance.nodes[idx], angle: armPitch * 0.55, worldAxis: pitchAxis)
                if let upperArm = instance.nodes[idx].parent {
                    Self.applyAdditiveWorldRotation(node: upperArm, angle: armPitch * 0.65, worldAxis: pitchAxis)
                }
            }
        }

        // Xu Xiao Attacker Chain-Slam Choreography: brace pull (Phase 1) -> violent overhead whip-to-ground slam (Phase 2)!
        if fighter.hero == .gale, let attack = fighter.attack, attack.spawned, attack.move == .legionShadowChain {
            let chainElapsed = max(0, Float(attack.age - attack.chargeTicks) + subframeOffset)
            let pitchAxis = SIMD3<Float>(0, 0, 1)
            let backDir = Float(fighter.facing)
            let spinePitch: Float
            let armPitch: Float
            if chainElapsed < 4 {
                let u = min(1.0, chainElapsed / 4.0)
                // Lean back taut as the chains lock around the opponent!
                spinePitch = backDir * (0.16 + 0.16 * u)
                armPitch = backDir * (0.28 + 0.28 * u)
            } else {
                let u = min(1.0, (chainElapsed - 4.0) / 12.0)
                // First half hoists high overhead; second half whips violently forward & downward into the ground slam!
                if u < 0.48 {
                    let h = u / 0.48
                    spinePitch = backDir * (0.32 + 0.16 * h)
                    armPitch = backDir * (0.56 + 0.54 * h)
                } else {
                    let s = (u - 0.48) / 0.52
                    let slamEase = s * s
                    spinePitch = backDir * (0.48 - 0.94 * slamEase)
                    armPitch = backDir * (1.10 - 2.15 * slamEase)
                }
            }
            if let idx = asset.spineNodeIndex, instance.nodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: instance.nodes[idx], angle: spinePitch * 0.52, worldAxis: pitchAxis)
            }
            if let idx = asset.chestNodeIndex, instance.nodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: instance.nodes[idx], angle: spinePitch * 0.48, worldAxis: pitchAxis)
            }
            if let idx = asset.leftForearmNodeIndex ?? asset.leftHandNodeIndex, instance.nodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: instance.nodes[idx], angle: armPitch * 0.45, worldAxis: pitchAxis)
                if let upperArm = instance.nodes[idx].parent {
                    Self.applyAdditiveWorldRotation(node: upperArm, angle: armPitch * 0.65, worldAxis: pitchAxis)
                }
            }
        }

        // Additive procedural directional bone recoil (head snap-back / stomach+chest crunch / forearm guard shock).
        if abs(hitReactStrength) > 0.01 && fighter.frozenTicks == 0 {
            let nodes = useAlternateForm ? (alternateInstance?.nodes ?? instance.nodes) : instance.nodes
            let spineIdx = useAlternateForm ? asset.alternateSpineNodeIndex : asset.spineNodeIndex
            let chestIdx = useAlternateForm ? asset.alternateChestNodeIndex : asset.chestNodeIndex
            let neckIdx = useAlternateForm ? asset.alternateNeckNodeIndex : asset.neckNodeIndex
            let headIdx = useAlternateForm ? asset.alternateHeadNodeIndex : asset.headNodeIndex
            let rForearmIdx = useAlternateForm ? asset.alternateRightForearmNodeIndex : asset.rightForearmNodeIndex
            let backDir = Float(fighter.facing) // +Z rotation pitches upright torso/head backward away from attacker.
            let pitchAxis = SIMD3<Float>(0, 0, 1)
            let yawAxis = SIMD3<Float>(0, 1, 0)

            if isGuardingRecoil {
                if let idx = spineIdx, nodes.indices.contains(idx) {
                    Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.22 * hitReactStrength, worldAxis: pitchAxis)
                }
                if let idx = chestIdx, nodes.indices.contains(idx) {
                    Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.18 * hitReactStrength, worldAxis: pitchAxis)
                }
                // Forearm parry shock absorption (kicks back the forearm cleanly without twisting weapon inside the wrist!).
                if let idx = rForearmIdx, nodes.indices.contains(idx) {
                    Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.34 * hitReactStrength, worldAxis: pitchAxis)
                }
            } else {
                switch fighter.lastHitZone {
                case .high:
                    if let idx = spineIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.22 * hitReactStrength, worldAxis: pitchAxis)
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.16 * hitReactStrength, worldAxis: yawAxis)
                    }
                    if let idx = chestIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.28 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = neckIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.34 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = headIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.52 * hitReactStrength, worldAxis: pitchAxis)
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.26 * hitReactStrength, worldAxis: yawAxis)
                    }
                case .mid:
                    if let idx = spineIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.38 * hitReactStrength, worldAxis: pitchAxis)
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.24 * hitReactStrength, worldAxis: yawAxis)
                    }
                    if let idx = chestIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.30 * hitReactStrength, worldAxis: pitchAxis)
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.18 * hitReactStrength, worldAxis: yawAxis)
                    }
                    if let idx = headIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.24 * hitReactStrength, worldAxis: pitchAxis)
                    }
                case .low:
                    if let idx = spineIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.34 * hitReactStrength, worldAxis: pitchAxis)
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.18 * hitReactStrength, worldAxis: yawAxis)
                    }
                    if let idx = chestIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.24 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = headIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.22 * hitReactStrength, worldAxis: pitchAxis)
                    }
                }
            }
        }

        let isRolling = fighter.attack?.move.isRoll == true
        // 60Hz Verlet inertial cloth/cape/sash/hair dynamics reacting to horizontal acceleration, jump landings, strikes & wind.
        if !useAlternateForm, let verletCloth, fighter.frozenTicks == 0 {
            let velY = Float(fighter.velocityY) / 1000.0
            let attackSurge: Float = fighter.attack != nil ? 1.0 : 0.0
            verletCloth.stepAndApply(
                tick: tick,
                continuousTick: continuousTick,
                velX: smoothedVelocityX,
                velY: velY,
                facingSign: Float(fighter.facing),
                attackSurge: attackSurge
            )
        }

        // Organic opponent gaze tracking during neutral/walking stances (disabled during attacks so
        // procedural gaze never fights authored martial-arts torso/head turns).
        let activeNodes = useAlternateForm ? (alternateInstance?.nodes ?? instance.nodes) : instance.nodes
        let headIdx = useAlternateForm ? asset.alternateHeadNodeIndex : asset.headNodeIndex
        let neckIdx = useAlternateForm ? asset.alternateNeckNodeIndex : asset.neckNodeIndex
        let chestIdx = useAlternateForm
            ? (asset.alternateChestNodeIndex ?? asset.alternateSpineNodeIndex)
            : (asset.chestNodeIndex ?? asset.spineNodeIndex)
        let headNode = headIdx.flatMap { activeNodes.indices.contains($0) ? activeNodes[$0] : nil }
        let neckNode = neckIdx.flatMap { activeNodes.indices.contains($0) ? activeNodes[$0] : nil }
        let chestNode = chestIdx.flatMap { activeNodes.indices.contains($0) ? activeNodes[$0] : nil }
        let canTrackGaze = phase == .fighting && fighter.attack == nil && fighter.stun == 0 && fighter.knockdown == 0 &&
            fighter.frozenTicks == 0 && grapple == nil && !isRolling
        headLookAt.apply(
            headNode: headNode,
            neckNode: neckNode,
            chestNode: chestNode,
            fighterWorldPos: SIMD3<Float>(interpX, posY, 0),
            opponentWorldPos: opponentWorldPos,
            facingSign: Float(fighter.facing),
            canTrackGaze: canTrackGaze,
            hpRatio: max(0, min(1, Float(fighter.health) / Float(max(1, maxHealth)))),
            continuousTick: continuousTick
        )

        // Chest-pivot Odachi impale attachment: physically pin victim's chest onto Wu Yong's live Odachi blade point
        // so the victim NEVER detaches 2.4m in a wild feet-pivot orbit or clips head underground!
        if fighter.isImpaled, let anchor = impaleBladeAnchor {
            let chestWorld = chestNode?.simdWorldPosition ?? (root.simdWorldPosition + SIMD3<Float>(0, 1.12, 0))
            if chestWorld.x.isFinite && chestWorld.y.isFinite && anchor.point.x.isFinite && anchor.point.y.isFinite {
                let targetPoint = SIMD3<Float>(anchor.point.x, max(0.42, anchor.point.y), 0)
                let delta = targetPoint - chestWorld
                root.simdPosition += SIMD3<Float>(delta.x, delta.y, -root.simdPosition.z)
                // Keep victim head cleanly above the stone floor during inverted overhead fling!
                if let headY = headNode?.simdWorldPosition.y, headY.isFinite, headY < 0.16 {
                    root.position.y += (0.16 - headY)
                }
            }
        }

        let activeSoles = useAlternateForm ? alternateSoles : soles
        let targetIKWeight: Float = (fighter.attack == nil && fighter.stun == 0) ? 0.85 : 0.35
        currentFootIKWeight += (targetIKWeight - currentFootIKWeight) * min(1.0, wallDtSec * 14.0)
        let targetCrouch: Float = fighter.isCrouching ? 1.0 : 0.0
        crouchBlend += (targetCrouch - crouchBlend) * min(1.0, wallDtSec * 20.0)
        if crouchBlend < 0.005 { crouchBlend = 0 }

        // Procedural manual-crouch upper-body tuck so ducking under projectiles/highs is unmistakable.
        if crouchBlend > 0.01 && fighter.frozenTicks == 0 {
            let spineIdx = useAlternateForm ? asset.alternateSpineNodeIndex : asset.spineNodeIndex
            let forwardDir = -Float(fighter.facing) // tilts upper torso forward toward opponent.
            let pitchAxis = SIMD3<Float>(0, 0, 1)
            if let idx = spineIdx, activeNodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: activeNodes[idx], angle: forwardDir * 0.42 * crouchBlend, worldAxis: pitchAxis)
            }
            if let idx = chestIdx, activeNodes.indices.contains(idx) {
                Self.applyAdditiveWorldRotation(node: activeNodes[idx], angle: forwardDir * 0.22 * crouchBlend, worldAxis: pitchAxis)
            }
            if let headNode {
                // Keep head eyes locked level forward on opponent while torso ducks low.
                Self.applyAdditiveWorldRotation(node: headNode, angle: -forwardDir * 0.34 * crouchBlend, worldAxis: pitchAxis)
            }
        }

        // Preserve authored leaping attack arcs (Sun Deng heavy/weaponBack, kickUp, Shadow Beast leaping strikes)
        // instead of slamming them downward by -25cm with full ground-clamp!
        let isCinematicCaptured = fighter.isImpaled || fighter.isBeingThrown || fighter.isChainCaptured
        let isLeapingGroundStrike = (fighter.hero == .ember && (role == .heavy || role == .weaponBack)) ||
            role == .kickUp || role == .emperorBeastShadowJump ||
            (useAlternateForm && (role == .kickForward || role == .weaponUp || role == .skill1 || role == .cross))
        if fighter.y == 0 && fighter.knockdown == 0 && !isCinematicCaptured && !isRolling && role != .throwMove &&
            !inquisitorSoaring && !isMonkeyPerched && !isMonkeyBakedElevation && !isLeapingGroundStrike,
           let low = Self.lowestSoleY(in: activeSoles) {
            // Keep physical boot soles flush ON TOP OF courtyard stone (+2mm) — never buried or visibly hovering!
            root.position.y += max(-0.25, min(0.5, 0.002 - low))
            if crouchBlend > 0.01 {
                root.position.y -= 0.16 * crouchBlend
            }
            let activeIK = useAlternateForm ? alternateFootIKSolver : footIKSolver
            activeIK?.solveGroundContact(
                groundY: 0.002 + lowHipDipY,
                facingSign: Float(fighter.facing),
                blendWeight: max(currentFootIKWeight, crouchBlend),
                crouchFlexionScale: 1.0 + crouchBlend * 0.95
            )
        } else if fighter.y == 0 && !isCinematicCaptured && !inquisitorSoaring && !isMonkeyPerched && !isMonkeyBakedElevation,
                  let low = Self.lowestSoleY(in: activeSoles), low < 0.002 {
            // Floor-penetration-only guard for knockdown, getUp, roll, throw, and leaping strikes:
            // lifts buried soles/limbs cleanly back onto y=0 without ever dragging airborne leaps downward!
            root.position.y += min(0.55, 0.002 - low)
        }

        // Midnight Shadow Shift: phase transparently out of this dimension!
        let isMidnightPhased: Bool
        if case .midnight(let mid) = arenaKit, mid.isPhasedOut {
            isMidnightPhased = true
        } else {
            isMidnightPhased = false
        }
        modelContainer.opacity = isMidnightPhased ? 0.24 : 1.0

        // Unbreakable Legion hyper-armor state takes visual priority over generic hit amber so absorbing a blow
        // visibly blazes bright SF4 steel-white!
        let isUnbreakableArmor: Bool = {
            guard let attack = fighter.attack else { return false }
            let isBeast: Bool = {
                if case .emperor(let emp) = arenaKit { return emp.isBeastForm }
                return false
            }()
            let data = DuelGame.data(attack.move, hero: fighter.hero, chargeTicks: attack.chargeTicks,
                                     ruleset: .shadowArena, isBeastForm: isBeast)
            return data.armorStart >= 0 && attack.age >= data.armorStart && attack.age < data.armorEnd
        }()

        // Dynamic combat feedback emission & SF4 dark-ink shadow silhouette multiply.
        let isPureFrostStasis = fighter.frozenTicks > 0 && !fighter.isImpaled && !fighter.isBeingThrown && !fighter.isChainCaptured
        let overrideEmission: UIColor?
        let weaponEmission: UIColor
        var bodyMultiply = useAlternateForm ? UIColor.white : defaultBodyMultiply
        if fighter.isImpaled {
            // Pierced on Wu Yong's Odachi: visceral crimson-steel impact flash!
            overrideEmission = UIColor(red: 0.48, green: 0.09, blue: 0.07, alpha: 1)
            weaponEmission = UIColor.black
        } else if fighter.isChainCaptured {
            // Snared in Xu Xiao's Spectral Iron Shackles: eerie legion-cyan chain tension gleam!
            overrideEmission = UIColor(red: 0.08, green: 0.30, blue: 0.44, alpha: 1)
            weaponEmission = UIColor.black
        } else if fighter.isBeingThrown {
            // Caught in close-range SF4 Throw: crisp warm impact flash without turning victim frost-blue!
            overrideEmission = fighter.flash > 0 ? UIColor(red: 0.22, green: 0.14, blue: 0.05, alpha: 1) : nil
            weaponEmission = UIColor.black
        } else if isPureFrostStasis {
            // Midnight Blink Counter Freeze: crystalline shadow-frost stasis glow!
            bodyMultiply = UIColor(red: 0.68, green: 0.90, blue: 1.0, alpha: 1)
            overrideEmission = UIColor(red: 0.14, green: 0.42, blue: 0.62, alpha: 1)
            weaponEmission = UIColor(red: 0.20, green: 0.56, blue: 0.82, alpha: 1)
        } else if isUnbreakableArmor {
            // Refined SF4 forged-steel hyper-armor gleam (preserves armor/muscle sculpting, never turns models flat white!).
            bodyMultiply = useAlternateForm ? UIColor.white : UIColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1)
            if fighter.flash > 0 {
                overrideEmission = UIColor(red: 0.34, green: 0.44, blue: 0.58, alpha: 1)
                weaponEmission = UIColor(red: 0.68, green: 0.84, blue: 1.0, alpha: 1)
            } else {
                overrideEmission = UIColor(red: 0.18, green: 0.24, blue: 0.36, alpha: 1)
                weaponEmission = UIColor(red: 0.48, green: 0.66, blue: 0.90, alpha: 1)
            }
        } else if fighter.flash > 0 {
            // Quantize hit-flash into 2 discrete steps (peak vs tail) so we avoid 8 consecutive full-material loops per hit!
            let tier: CGFloat = (fighter.flash >= 5 || hitStop > 0) ? 1.0 : 0.48
            if fighter.guarding {
                // Unmistakable metallic steel-cyan guard parry glint on armor & weapon when blocking!
                overrideEmission = UIColor(red: 0.10 * tier, green: 0.24 * tier, blue: 0.38 * tier, alpha: 1)
                weaponEmission = UIColor(red: 0.38 * tier, green: 0.72 * tier, blue: 1.0 * tier, alpha: 1)
            } else {
                // Crisp warm amber-gold armor impact glint (readable steel impact flash without HDR whiteout!).
                let weightTier: CGFloat = impactWeight >= 1.15 ? 1.24 : (impactWeight <= 0.85 ? 0.96 : 1.12)
                let scale: CGFloat = fighter.hero == .gale ? 0.88 : 1.0
                overrideEmission = UIColor(
                    red: min(0.50, 0.40 * tier * weightTier * scale),
                    green: min(0.30, 0.24 * tier * weightTier * scale),
                    blue: min(0.14, 0.11 * tier * weightTier * scale),
                    alpha: 1
                )
                weaponEmission = UIColor.black
            }
        } else if let shogun, shogun.isCataclysm {
            bodyMultiply = UIColor(red: 0.64, green: 0.44, blue: 0.46, alpha: 1)
            overrideEmission = UIColor(red: 0.24, green: 0.03, blue: 0.06, alpha: 1)
            weaponEmission = UIColor(red: 0.58, green: 0.08, blue: 0.14, alpha: 1)
        } else if let shogun, shogun.isInShadow {
            // Readable obsidian-steel Shadow Form silhouette with cool ice-cyan rim gleam (never a pitch-black smudge!).
            bodyMultiply = UIColor(red: 0.54, green: 0.60, blue: 0.70, alpha: 1)
            overrideEmission = UIColor(red: 0.06, green: 0.20, blue: 0.30, alpha: 1)
            weaponEmission = UIColor(red: 0.20, green: 0.66, blue: 0.92, alpha: 1)
        } else if let shogun, shogun.heavyChargeTicks > 0 {
            let step = min(4, (shogun.heavyChargeTicks * 4) / max(1, DuelShogunState.heavyFullChargeTicks))
            let ratio = CGFloat(step) * 0.25
            overrideEmission = UIColor(red: 0.24 * ratio, green: 0.16 * ratio, blue: 0.03, alpha: 1)
            weaponEmission = UIColor(red: 0.42 * max(0.35, ratio), green: 0.26 * max(0.35, ratio), blue: 0.05, alpha: 1)
        } else if case .emperor(let emp) = arenaKit, emp.transformBurstTicks > 0 {
            bodyMultiply = UIColor(red: 0.54, green: 0.34, blue: 0.78, alpha: 1)
            overrideEmission = UIColor(red: 0.24, green: 0.08, blue: 0.46, alpha: 1)
            weaponEmission = UIColor(red: 0.45, green: 0.18, blue: 0.82, alpha: 1)
        } else if case .emperor(let emp) = arenaKit, emp.isBeastForm {
            if !useAlternateForm {
                bodyMultiply = UIColor(red: 0.42, green: 0.38, blue: 0.54, alpha: 1)
            }
            overrideEmission = UIColor(red: 0.05, green: 0.14, blue: 0.24, alpha: 1)
            weaponEmission = UIColor(red: 0.18, green: 0.46, blue: 0.76, alpha: 1)
        } else if case .legionKing(let lk) = arenaKit, lk.reviveAnimTicks > 0 {
            bodyMultiply = UIColor(red: 0.36, green: 0.76, blue: 0.90, alpha: 1)
            overrideEmission = UIColor(red: 0.10, green: 0.34, blue: 0.46, alpha: 1)
            weaponEmission = UIColor(red: 0.22, green: 0.72, blue: 0.92, alpha: 1)
        } else if case .legionKing(let lk) = arenaKit, lk.isShadowEmpowered {
            overrideEmission = UIColor(red: 0.04, green: 0.15, blue: 0.22, alpha: 1)
            weaponEmission = UIColor(red: 0.16, green: 0.56, blue: 0.78, alpha: 1)
        } else if case .monkeyKing(let mk) = arenaKit, mk.hasHeavenlyAura || mk.isPerchedOnPillar {
            overrideEmission = UIColor(red: 0.20, green: 0.13, blue: 0.02, alpha: 1)
            weaponEmission = UIColor(red: 0.62, green: 0.44, blue: 0.08, alpha: 1)
        } else if case .inquisitor(let inq) = arenaKit, inq.isInFormOfLight {
            overrideEmission = UIColor(red: 0.18, green: 0.13, blue: 0.03, alpha: 1)
            weaponEmission = UIColor(red: 0.58, green: 0.42, blue: 0.09, alpha: 1)
        } else if case .nonna(let nonna) = arenaKit, nonna.isInFlameForm {
            overrideEmission = UIColor(red: 0.36, green: 0.11, blue: 0.02, alpha: 1)
            weaponEmission = UIColor(red: 0.68, green: 0.22, blue: 0.04, alpha: 1)
        } else if case .nonna(let nonna) = arenaKit, nonna.empoweredStrikeReady {
            overrideEmission = UIColor(red: 0.18, green: 0.07, blue: 0.02, alpha: 1)
            weaponEmission = UIColor(red: 0.48, green: 0.22, blue: 0.04, alpha: 1)
        } else if case .midnight(let mid) = arenaKit, mid.isPhasedOut {
            bodyMultiply = UIColor(red: 0.46, green: 0.56, blue: 0.68, alpha: 1)
            overrideEmission = UIColor(red: 0.08, green: 0.24, blue: 0.38, alpha: 1)
            weaponEmission = UIColor(red: 0.20, green: 0.56, blue: 0.78, alpha: 1)
        } else if case .midnight(let mid) = arenaKit, mid.isInBlinkStance {
            overrideEmission = UIColor(red: 0.08, green: 0.20, blue: 0.32, alpha: 1)
            weaponEmission = UIColor(red: 0.20, green: 0.52, blue: 0.74, alpha: 1)
        } else if case .midnight(let mid) = arenaKit, mid.isInShadowForm {
            bodyMultiply = UIColor(red: 0.52, green: 0.58, blue: 0.68, alpha: 1)
            overrideEmission = UIColor(red: 0.05, green: 0.20, blue: 0.32, alpha: 1)
            weaponEmission = UIColor(red: 0.22, green: 0.70, blue: 0.96, alpha: 1)
        } else if fighter.parryWindowTicks > 0 {
            // Crisp cold-silver Parry Window blade flash so active perfect-parry timing reads on-character.
            overrideEmission = UIColor(red: 0.07, green: 0.14, blue: 0.22, alpha: 1)
            weaponEmission = UIColor(red: 0.50, green: 0.80, blue: 1.0, alpha: 1)
        } else if fighter.guarding && fighter.guardMeter <= 320 {
            // On-character SF4 Guard-Break Stress Warning: pulsing amber-crimson posture rim!
            let pulseHi = (tick / 6) % 2 == 0
            overrideEmission = pulseHi
                ? UIColor(red: 0.24, green: 0.09, blue: 0.04, alpha: 1)
                : UIColor(red: 0.12, green: 0.04, blue: 0.02, alpha: 1)
            weaponEmission = pulseHi
                ? UIColor(red: 0.52, green: 0.18, blue: 0.06, alpha: 1)
                : UIColor(red: 0.26, green: 0.09, blue: 0.03, alpha: 1)
        } else {
            overrideEmission = nil
            weaponEmission = UIColor.black
        }

        let isBrightState = bodyMultiply == UIColor.white && !isPureFrostStasis
        let sameBody = (lastTintBodyMultiply == bodyMultiply)
        let sameOverride = (lastTintOverrideEmission == overrideEmission)
        let sameWeapon = (lastTintWeaponEmission == weaponEmission)
        if hasAppliedMaterialTint &&
            lastTintAlternateForm == useAlternateForm &&
            lastTintFaceBrightState == isBrightState &&
            sameBody && sameOverride && sameWeapon {
            return
        }
        hasAppliedMaterialTint = true
        lastTintAlternateForm = useAlternateForm
        lastTintFaceBrightState = isBrightState
        lastTintBodyMultiply = bodyMultiply
        lastTintOverrideEmission = overrideEmission
        lastTintWeaponEmission = weaponEmission

        if useAlternateForm, let altInst = alternateInstance {
            // Shadow Beast already renders animated 3D violet/cyan energy veins in its shader modifier;
            // attenuate combat override emission so impacts pulse crisply without blowing out to solid white!
            let beastEmission: UIColor? = overrideEmission.map { col in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                col.getRed(&r, green: &g, blue: &b, alpha: &a)
                return UIColor(red: r * 0.22, green: g * 0.16, blue: min(0.30, b * 0.32 + 0.06), alpha: 1)
            }
            for (i, material) in altInst.materials.enumerated() {
                material.emission.contents = beastEmission ?? (i < alternateOriginalEmission.count ? alternateOriginalEmission[i] : UIColor.black)
                material.multiply.contents = bodyMultiply
            }
        } else {
            for (i, material) in instance.materials.enumerated() {
                let isFaceSkin = faceMaterialIndices.contains(i)
                if isFaceSkin {
                    // Always keep sculpted faces bright & natural — NEVER darken faces with Shadow Form multiply
                    // or blow them pure white on hit/block/hyper-armor (only subtle frost tint on true stasis freeze!).
                    if let flashCol = overrideEmission, isPureFrostStasis {
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        flashCol.getRed(&r, green: &g, blue: &b, alpha: &a)
                        material.emission.contents = UIColor(red: r * 0.18, green: g * 0.18, blue: b * 0.18, alpha: 1)
                        material.multiply.contents = bodyMultiply
                    } else {
                        material.emission.contents = originalEmission[i]
                        material.multiply.contents = UIColor.white
                    }
                } else {
                    material.emission.contents = overrideEmission ?? originalEmission[i]
                    material.multiply.contents = bodyMultiply
                }
            }
            for weaponInst in [rightWeaponInstance, leftWeaponInstance].compactMap({ $0 }) {
                for material in weaponInst.materials {
                    material.emission.contents = weaponEmission
                }
            }
        }
    }

    /// Live world-space blade base & tip endpoints sampled directly from the animated weapon sockets
    /// or embedded SF4 weapon/claw bones. Used by `DuelOriginalVFX` to sweep 3D slash ribbons.
    func weaponBladeWorldSegments() -> [(base: SIMD3<Float>, tip: SIMD3<Float>)] {
        if showingAlternateForm, let altInst = alternateInstance {
            var beastClaws: [(base: SIMD3<Float>, tip: SIMD3<Float>)] = []
            let clawSpecs: [(idx: Int?, dirY: Float)] = [
                (asset.alternateRightHandNodeIndex, -0.36),
                (asset.alternateLeftHandNodeIndex, 0.36)
            ]
            for (handIdxOpt, dirY) in clawSpecs {
                guard let handIdx = handIdxOpt, altInst.nodes.indices.contains(handIdx) else { continue }
                let m = altInst.nodes[handIdx].simdWorldTransform
                let base4 = m * SIMD4<Float>(0, -dirY * 0.14, 0, 1)
                let tip4 = m * SIMD4<Float>(0, dirY, 0, 1)
                let base = SIMD3<Float>(base4.x, base4.y, base4.z)
                let tip = SIMD3<Float>(tip4.x, tip4.y, tip4.z)
                if base.x.isFinite && tip.x.isFinite && simd_distance(base, tip) > 0.08 {
                    beastClaws.append((base, tip))
                }
            }
            if !beastClaws.isEmpty { return beastClaws }
        }
        if asset.config.embeddedWeapons == true,
           let boneIdx = asset.bladeNodeIndex ?? asset.rightHandNodeIndex,
           instance.nodes.indices.contains(boneIdx) {
            let m = instance.nodes[boneIdx].simdWorldTransform
            let bo = asset.config.bladeBaseOffset ?? [0, 0, -0.10]
            let to = asset.config.bladeTipOffset ?? [0, 0, 0.90]
            if bo.count == 3 && to.count == 3 {
                var baseLocal = SIMD3<Float>(bo[0], bo[1], bo[2])
                var tipLocal = SIMD3<Float>(to[0], to[1], to[2])
                // Safety net: keep hilt closer to bone origin and outer sword tip as `tip` (never swap symmetric staves).
                if simd_length(baseLocal) > simd_length(tipLocal) + 0.15 {
                    swap(&baseLocal, &tipLocal)
                }
                let base4 = m * SIMD4<Float>(baseLocal.x, baseLocal.y, baseLocal.z, 1)
                let tip4 = m * SIMD4<Float>(tipLocal.x, tipLocal.y, tipLocal.z, 1)
                let base = SIMD3<Float>(base4.x, base4.y, base4.z)
                let tip = SIMD3<Float>(tip4.x, tip4.y, tip4.z)
                var segments: [(base: SIMD3<Float>, tip: SIMD3<Float>)] = []
                if base.x.isFinite && tip.x.isFinite && simd_distance(base, tip) > 0.08 {
                    segments.append((base, tip))
                }
                if asset.hero == .liu,
                   let lIdx = asset.leftHandNodeIndex,
                   instance.nodes.indices.contains(lIdx) {
                    let lm = instance.nodes[lIdx].simdWorldTransform
                    let lBase4 = lm * SIMD4<Float>(0, 0.04, 0, 1)
                    let lTip4 = lm * SIMD4<Float>(0, 0.262, 0, 1)
                    let lBase = SIMD3<Float>(lBase4.x, lBase4.y, lBase4.z)
                    let lTip = SIMD3<Float>(lTip4.x, lTip4.y, lTip4.z)
                    if lBase.x.isFinite && lTip.x.isFinite && simd_distance(lBase, lTip) > 0.08 {
                        segments.append((lBase, lTip))
                    }
                }
                if !segments.isEmpty {
                    return segments
                }
            }
        }
        let span: (baseY: Float, tipY: Float)
        switch asset.hero {
        case .wuYong: span = (0.10, 1.18) // Odachi blade
        case .liu: span = (0.10, 0.72)    // Emperor claws / Axe fallback
        case .gale: span = (0.12, 1.24)   // Legion King Greatsword blade
        case .ember: span = (0.06, 1.12)  // Jingu Staff
        }
        var out: [(base: SIMD3<Float>, tip: SIMD3<Float>)] = []
        if let r = weaponSocketR, rightWeaponInstance != nil {
            let m = r.simdWorldTransform
            let base4 = m * SIMD4<Float>(0, span.baseY, 0, 1)
            let tip4 = m * SIMD4<Float>(0, span.tipY, 0, 1)
            let base = SIMD3<Float>(base4.x, base4.y, base4.z)
            let tip = SIMD3<Float>(tip4.x, tip4.y, tip4.z)
            if base.x.isFinite && tip.x.isFinite && simd_distance(base, tip) > 0.08 {
                out.append((base, tip))
            }
        }
        if let l = weaponSocketL, leftWeaponInstance != nil {
            let m = l.simdWorldTransform
            let base4 = m * SIMD4<Float>(0, span.baseY, 0, 1)
            let tip4 = m * SIMD4<Float>(0, span.tipY, 0, 1)
            let base = SIMD3<Float>(base4.x, base4.y, base4.z)
            let tip = SIMD3<Float>(tip4.x, tip4.y, tip4.z)
            if base.x.isFinite && tip.x.isFinite && simd_distance(base, tip) > 0.08 {
                out.append((base, tip))
            }
        }
        return out
    }

    /// All 5 private hero GLBs are normalized to uniform 30.0fps native SF4 timeline in Wave 6A.
    private var sourceFPSCorrection: Float { 1.0 }

    private func naturalDurationSeconds(for role: DuelCascadeurCharacterAsset.ClipRole, alternate: Bool = false) -> Float {
        if alternate, let altModel = asset.alternateModel,
           let name = asset.alternateClipMap[role], let clip = altModel.clips[name] {
            let start = asset.alternateClipStarts[name] ?? 0
            return max(0.25, (clip.duration - start) / sourceFPSCorrection)
        }
        guard let name = asset.clipMap[role], let clip = asset.model.clips[name] else { return 1.5 }
        let start = asset.clipStarts[name] ?? 0
        return max(0.25, (clip.duration - start) / sourceFPSCorrection)
    }

    /// True 1.0x looping period (in 60Hz ticks) for showroom & combat idle breathing.
    var idlePeriodTicks: Int {
        max(60, Int((naturalDurationSeconds(for: .idle, alternate: showingAlternateForm) * 60.0).rounded()))
    }

    private func loopProgress(for role: DuelCascadeurCharacterAsset.ClipRole, continuousTick: Float, alternate: Bool, speedScale: Float = 1.0) -> Float {
        let naturalSec = naturalDurationSeconds(for: role, alternate: alternate)
        let periodTicks = max(20.0, (naturalSec * 60.0) / max(0.5, speedScale))
        let wrapped = max(0, continuousTick).truncatingRemainder(dividingBy: periodTicks)
        return wrapped / periodTicks
    }

    private func strikePeakSeconds(for role: DuelCascadeurCharacterAsset.ClipRole, alternate: Bool = false) -> Float? {
        if alternate, let name = asset.alternateClipMap[role],
           let rawPeak = asset.alternateClipStrikePeaks[name] {
            return rawPeak / sourceFPSCorrection
        }
        guard let name = asset.clipMap[role], let rawPeak = asset.clipStrikePeaks[name] else { return nil }
        return rawPeak / sourceFPSCorrection
    }

    private func followThroughEndSeconds(for role: DuelCascadeurCharacterAsset.ClipRole, alternate: Bool = false) -> Float? {
        if alternate, let name = asset.alternateClipMap[role],
           let rawEnd = asset.alternateClipFollowThroughEnds[name] {
            return rawEnd / sourceFPSCorrection
        }
        guard let name = asset.clipMap[role], let rawEnd = asset.clipFollowThroughEnds[name] else { return nil }
        return rawEnd / sourceFPSCorrection
    }

    /// Samples non-attack combat & reaction clips at authentic ~0.90x-1.08x Shadow Fight 4 speed.
    private func realTimeProgress(
        for role: DuelCascadeurCharacterAsset.ClipRole,
        elapsedTicks: Float,
        totalTicks: Int,
        alternate: Bool,
        maxRate: Float = 1.08
    ) -> Float {
        let naturalSec = naturalDurationSeconds(for: role, alternate: alternate)
        let moveSec = max(0.20, Float(max(1, totalTicks)) / 60.0)
        let desiredRate = naturalSec / moveSec
        let effectiveRate = min(maxRate, max(0.90, desiredRate))
        let elapsedSec = max(0, elapsedTicks) / 60.0
        return min(1.0, (elapsedSec * effectiveRate) / naturalSec)
    }

    /// Locks every attack clip onto its true 3D blade-tip / foot-tip impact apex inside the authentic
    /// 0.88x-1.10x SF4 1.0x martial-arts band (never 2x fast-forward!) preserving genuine windup anticipation,
    /// steel contact, and readable blade follow-through.
    private func attackProgress(
        for role: DuelCascadeurCharacterAsset.ClipRole,
        elapsedTicks: Float,
        startupTicks: Int,
        activeTicks: Int,
        totalTicks: Int,
        hitCount: Int,
        isKick: Bool = false,
        isBigSpecial: Bool = false,
        alternate: Bool,
        maxRate: Float = 1.08
    ) -> Float {
        let naturalSec = max(0.05, naturalDurationSeconds(for: role, alternate: alternate))
        let elapsedSec = max(0, elapsedTicks) / 60.0
        let moveSec = max(0.22, Float(max(1, totalTicks)) / 60.0)
        let targetEndSec = min(naturalSec, followThroughEndSeconds(for: role, alternate: alternate) ?? naturalSec)
        // Aim physical blade-tip / foot-tip impact apex cleanly inside the opening active hit slice!
        let firstSlice = max(1, activeTicks / max(1, hitCount))
        let targetApexSec = max(0.14, (Float(max(1, startupTicks)) + min(2.0, Float(firstSlice) * 0.45)) / 60.0)

        // Trim backwards-facing f0 turnaround frames on Xu Xiao's finisher / weaponBack / throw clips!
        let minLeadInFloor: Float = {
            if asset.hero == .gale && (role == .finisher || role == .weaponBack) { return 0.14 }
            if role == .throwMove { return 0.10 }
            return 0.0
        }()

        guard let rawPeak = strikePeakSeconds(for: role, alternate: alternate),
              rawPeak > 0.04, rawPeak < naturalSec - 0.02 else {
            let rate = min(maxRate, max(0.88, targetEndSec / moveSec))
            return min(1.0, (minLeadInFloor + elapsedSec * rate) / naturalSec)
        }
        let peakSec = rawPeak
        let maxWindupRate: Float = min(isBigSpecial ? 1.55 : 1.45, maxRate + (isBigSpecial ? 0.42 : 0.36))
        let minWindupRate: Float = 0.88
        let maxTrimFrac: Float = isBigSpecial ? 0.38 : (isKick ? 0.38 : 0.35)

        // Phase 1 — windup: synchronize physical blade/boot apex cleanly onto hitbox active start!
        var leadInSec: Float = minLeadInFloor
        var windupRate = max(0.1, peakSec - leadInSec) / targetApexSec
        if windupRate > maxWindupRate {
            leadInSec = max(minLeadInFloor, min(peakSec * maxTrimFrac, peakSec - maxWindupRate * targetApexSec))
            windupRate = min(maxWindupRate, max(0.1, peakSec - leadInSec) / targetApexSec)
        } else if windupRate < minWindupRate {
            windupRate = minWindupRate
            leadInSec = max(minLeadInFloor, max(-0.02, peakSec - minWindupRate * targetApexSec))
        }
        if elapsedSec <= targetApexSec {
            let sample = leadInSec + elapsedSec * windupRate
            return min(1.0, max(0, sample / naturalSec))
        }

        // Phase 2 — active & follow-through: weighty natural steel follow-through!
        let apexSample = min(naturalSec, leadInSec + targetApexSec * windupRate)
        let tailClipSec = max(0.10, max(targetEndSec, apexSample + 0.18) - apexSample)
        let tailSimSec = max(0.18, moveSec - targetApexSec)
        let maxTailRate: Float = isBigSpecial ? 1.28 : (hitCount > 1 ? 1.18 : 1.12)
        let tailRate = min(maxTailRate, max(0.88, tailClipSec / tailSimSec))
        let sample = apexSample + (elapsedSec - targetApexSec) * tailRate
        return min(1.0, max(0, sample / naturalSec))
    }

    private func selectClip(fighter: DuelGame.Fighter, tick: Int, subframeOffset: Float, index: Int,
                            phase: DuelGame.Phase, shogun: DuelShogunState?,
                            arenaKit: DuelArenaKitState? = nil)
        -> (key: String, role: DuelCascadeurCharacterAsset.ClipRole, progress: Float, blend: Int) {
        let alt = showingAlternateForm
        let continuousTick = Float(tick) + subframeOffset
        if fighter.isImpaled {
            // Victim skewered on Wu Yong's Odachi: doubled-over chest pierce -> airborne overhead tumble!
            let impaleElapsed = max(0, Float(tick - impaleStartTick) + subframeOffset)
            if impaleElapsed < 10 {
                let p = min(0.32, 0.22 + 0.008 * impaleElapsed)
                return ("impaled.hold.\(impaleStartTick)", .hit, p, 2)
            } else {
                let u = min(1.0, (impaleElapsed - 10.0) / 14.0)
                return ("impaled.arc.\(impaleStartTick)", .knockdown, 0.18 + 0.28 * u, 3)
            }
        }
        if fighter.isBeingThrown {
            // Victim caught in 3-stage Close Throw: collar clinch stagger -> airborne shoulder/suplex flip!
            let throwElapsed = max(0, Float(tick - throwStartTick) + subframeOffset)
            if throwElapsed < 8 {
                let p = min(0.32, 0.20 + 0.012 * throwElapsed)
                return ("thrown.clinch.\(throwStartTick)", .hit, p, 2)
            } else {
                let u = min(1.0, (throwElapsed - 8.0) / 10.0)
                return ("thrown.arc.\(throwStartTick)", .knockdown, 0.16 + 0.36 * u, 3)
            }
        }
        if fighter.isChainCaptured {
            // Victim snared by Xu Xiao's Shadow Chain: cinched upright -> hoisted airborne whip-tumble into slam!
            let chainElapsed = max(0, Float(tick - chainCaptureStartTick) + subframeOffset)
            if chainElapsed < 4 {
                let p = min(0.34, 0.22 + 0.025 * chainElapsed)
                return ("chainCap.snare.\(chainCaptureStartTick)", .hit, p, 2)
            } else {
                let u = min(1.0, (chainElapsed - 4.0) / 12.0)
                return ("chainCap.yank.\(chainCaptureStartTick)", .knockdown, 0.14 + 0.42 * u, 3)
            }
        }
        if fighter.knockdown > 0 {
            if fighter.knockdown <= 28 {
                let u = min(1.0, max(0.0, (Float(28 - fighter.knockdown) + subframeOffset) / 28.0))
                let p = u * 0.95
                return ("getUp", .getUp, p, 5)
            }
            let fallTicks = Float(max(18, knockdownInitialTicks - 28))
            let elapsed = max(0, Float(tick - knockdownStartTick) + subframeOffset)
            let p = min(0.92, (elapsed / fallTicks) * 0.92)
            return ("knockdown", .knockdown, p, 4)
        }
        if case .matchOver(let winner) = phase {
            let role: DuelCascadeurCharacterAsset.ClipRole = winner == index ? .victory : .knockdown
            let p: Float = winner == index ? loopProgress(for: .victory, continuousTick: continuousTick, alternate: alt) : 1.0
            return ("result", role, p, 6)
        }
        if case .legionKing(let lk) = arenaKit, lk.reviveAnimTicks > 0 {
            // Slice the 4.0s legion_revive clip cleanly to 0.50 -> 0.86 (rising eruption at weighty natural tempo instead of 4.57x blur!).
            let total = Float(max(1, DuelLegionKingState.darkIncarnationInvulnerableTicks))
            let elapsed = max(0, Float(DuelLegionKingState.darkIncarnationInvulnerableTicks - lk.reviveAnimTicks) + subframeOffset)
            let u = min(1.0, elapsed / total)
            let p = 0.50 + 0.36 * u
            return ("legionRevive", .legionRevive, p, 4)
        }
        if fighter.frozenTicks > 0 {
            return ("frozen", .hit, 0.24, 2)
        }
        if fighter.stun > 0 {
            if fighter.guarding {
                // Start cleanly at the real block-brace apex (0.04..0.24) with damped forward settle (never rewinding backwards!).
                let guardElapsed = max(0, Float(tick - stunStartTick) + subframeOffset)
                let ease = 1.0 - pow(1.0 - min(1.0, guardElapsed / 14.0), 2.0)
                let guardP = 0.04 + 0.20 * ease
                return ("guard.\(stunStartTick)", .guardPose, guardP, 2)
            }
            if fighter.y > 0 {
                // Launched / juggled victim plays authentic mid-air tumble instead of standing stiffly upright!
                let velNorm = max(0.0, min(1.0, Float(170 - fighter.velocityY) / 340.0))
                return ("juggle.\(stunStartTick)", .knockdown, 0.16 + 0.28 * velNorm, 2)
            }
            let hitRole: DuelCascadeurCharacterAsset.ClipRole
            switch fighter.lastHitZone {
            case .high: hitRole = .hitHead
            case .low: hitRole = .hitLow
            case .mid: hitRole = .hit
            }
            let elapsed = max(0, Float(tick - stunStartTick) + subframeOffset)
            let rawP = realTimeProgress(for: hitRole, elapsedTicks: elapsed, totalTicks: max(16, stunTotalTicks + 1), alternate: alt, maxRate: 1.08)
            // Skip upright t=0 lead-in frames and snap directly into the visceral impact flinch (p = 0.14+, blend = 1)!
            let p = min(1.0, 0.14 + rawP * 0.86)
            return ("hit.\(hitRole.rawValue).\(stunStartTick)", hitRole, p, 1)
        }
        if case .monkeyKing(let mk) = arenaKit, mk.isPerchedOnPillar, fighter.attack == nil {
            let elapsed = max(0, Float(DuelMonkeyKingState.ascensionMaxTicks - mk.ascensionTicks) + subframeOffset)
            // C1-continuous climb onto pillar over 16 ticks (0.0 -> 0.44), then seamless balanced sway around 0.44!
            let perchProgress: Float
            if elapsed < 16 {
                perchProgress = (elapsed / 16.0) * 0.44
            } else {
                perchProgress = 0.44 + 0.035 * sin((elapsed - 16.0) * 0.085)
            }
            return ("monkeyPerch", .monkeyAscensionPerch, perchProgress, 4)
        }
        if let attack = fighter.attack {
            // Wu Yong Odachi Impale -> Overhead Opposite-Side Fling -> Smooth Post-Fling Recovery!
            if fighter.hero == .wuYong &&
                (attack.move == .weaponForward || attack.move == .shogunFierceReprisal) {
                if attack.spawned {
                    let impaleElapsed = max(0, Float(attack.age - attack.chargeTicks) + subframeOffset)
                    if impaleElapsed < 10 {
                        // Hold exact forward skewer thrust apex (0.24 -> 0.28) while additive hoist lifts victim!
                        let p = min(0.28, 0.24 + 0.004 * impaleElapsed)
                        return ("impale.stab.\(tick - attack.age)", .weaponForward, p, 3)
                    } else {
                        // Sweep overhead into opposite-side fling arc (`shogunDespotism` 0.30 -> 0.46 + additive whip)!
                        let u = min(1.0, (impaleElapsed - 10.0) / 14.0)
                        let p = 0.30 + 0.16 * u
                        return ("impale.fling.\(tick - attack.age)", .shogunDespotism, p, 4)
                    }
                } else if attack.chargeTicks > 0 {
                    // Post-fling recovery (final 8 ticks): settle smoothly out of `shogunDespotism` instead of snapping back!
                    let isBeast = false
                    let d = DuelGame.data(attack.move, hero: fighter.hero, chargeTicks: attack.chargeTicks,
                                          ruleset: .shadowArena, isBeastForm: isBeast)
                    let rem = max(0, Float(d.duration - attack.age) - subframeOffset)
                    let u = min(1.0, max(0.0, (8.0 - rem) / 8.0))
                    let p = 0.46 + 0.18 * u
                    return ("impale.recover.\(tick - attack.age)", .shogunDespotism, p, 4)
                }
            }
            // 3-Stage Close Throw Attacker Choreography (Clinch -> Overhead Heave/Slam -> Follow-Through)!
            if attack.move == .throwForward || attack.move == .throwBack {
                if attack.spawned {
                    let throwElapsed = max(0, Float(attack.age - attack.chargeTicks) + subframeOffset)
                    if throwElapsed < 8 {
                        let u = min(1.0, throwElapsed / 8.0)
                        return ("throw.clinch.\(tick - attack.age)", .throwMove, 0.18 + 0.16 * u, 3)
                    } else {
                        let u = min(1.0, (throwElapsed - 8.0) / 10.0)
                        return ("throw.slam.\(tick - attack.age)", .throwMove, 0.34 + 0.44 * u, 3)
                    }
                } else if attack.chargeTicks > 0 {
                    let isBeast: Bool = {
                        if case .emperor(let emp) = arenaKit { return emp.isBeastForm }
                        return false
                    }()
                    let d = DuelGame.data(attack.move, hero: fighter.hero, chargeTicks: attack.chargeTicks,
                                          ruleset: .shadowArena, isBeastForm: isBeast)
                    let rem = max(0, Float(d.duration - attack.age) - subframeOffset)
                    let u = min(1.0, max(0.0, (7.0 - rem) / 7.0))
                    return ("throw.recover.\(tick - attack.age)", .throwMove, 0.78 + 0.18 * u, 4)
                }
            }
            // Xu Xiao 4-Phase Shadow Chain Grab -> Overhead Whip-Yank -> Violent Ground Slam Attacker Choreography!
            if fighter.hero == .gale && attack.move == .legionShadowChain {
                if attack.spawned {
                    let chainElapsed = max(0, Float(attack.age - attack.chargeTicks) + subframeOffset)
                    if chainElapsed < 4 {
                        let u = min(1.0, chainElapsed / 4.0)
                        return ("chain.snare.\(tick - attack.age)", .legionShadowChain, 0.42 + 0.06 * u, 3)
                    } else {
                        let u = min(1.0, (chainElapsed - 4.0) / 12.0)
                        return ("chain.whip.\(tick - attack.age)", .legionShadowChain, 0.48 + 0.32 * u, 3)
                    }
                } else if attack.chargeTicks > 0 {
                    let d = DuelGame.data(attack.move, hero: fighter.hero, chargeTicks: attack.chargeTicks,
                                          ruleset: .shadowArena, isBeastForm: false)
                    let rem = max(0, Float(d.duration - attack.age) - subframeOffset)
                    let u = min(1.0, max(0.0, (10.0 - rem) / 10.0))
                    return ("chain.recover.\(tick - attack.age)", .legionShadowChain, 0.80 + 0.18 * u, 4)
                }
            }
            let isBeast: Bool = {
                if case .emperor(let emp) = arenaKit { return emp.isBeastForm }
                return false
            }()
            let data = DuelGame.data(attack.move, hero: fighter.hero, chargeTicks: attack.chargeTicks,
                                     ruleset: .shadowArena, isBeastForm: isBeast)
            let role: DuelCascadeurCharacterAsset.ClipRole
            switch attack.move {
            case .jab: role = .jab
            case .cross: role = .cross
            case .finisher: role = .finisher
            case .heavy: role = .heavy
            case .skill1: role = .skill1
            case .skill2: role = .skill2
            case .ultimate: role = .ultimate
            case .shogunFierceReprisal: role = .shogunFierce
            case .shogunDespotism: role = .shogunDespotism
            case .inquisitorLightSpin: role = .inquisitorSpin
            case .inquisitorLightUp: role = .inquisitorLightUp
            case .inquisitorLightForward: role = .inquisitorLightForward
            case .inquisitorLightDown: role = .inquisitorLightDown
            case .midnightRemoval: role = .midnightRemoval
            case .emperorTransform: role = .emperorTransform
            case .emperorBeastShadowJump: role = .emperorBeastShadowJump
            case .legionShadowChain: role = .legionShadowChain
            case .legionShadowForward: role = .legionShadowForward
            case .legionShadowDown: role = .legionShadowDown
            case .monkeyAscensionPlunge: role = .monkeyAscensionPlunge
            case .monkeyHeavenlyPillar: role = .monkeyHeavenlyPillar
            case .shogunShunGokuSatsu: role = .shogunFierce
            case .legionAbyssJudgement: role = .legionShadowDown
            case .monkeySkyShatter: role = .monkeyHeavenlyPillar
            case .emperorVoidCataclysm: role = .emperorBeastShadowJump
            case .weaponForward: role = .weaponForward
            case .weaponUp: role = .weaponUp
            case .weaponDown: role = .weaponDown
            case .weaponBack: role = .weaponBack
            case .kick: role = .kick
            case .kickForward: role = .kickForward
            case .kickUp: role = .kickUp
            case .kickDown: role = .kickDown
            case .kickBack: role = .kickBack
            case .throwForward, .throwBack: role = .throwMove
            case .wakeupKick: role = .wakeupKick
            case .rollForward: role = .rollForward
            case .rollBack: role = .rollBack
            case .dashForward: role = .dashForward
            case .dashBack: role = .dashBack
            }
            let elapsedTicks = max(0, Float(attack.age) + subframeOffset)
            let totalDuration = Float(max(1, data.duration))
            let progress: Float
            if attack.move.isRoll {
                // Complete full acrobatic roll arc (0.08 -> 0.88) across roll duration!
                let u = min(1.0, elapsedTicks / totalDuration)
                progress = 0.08 + 0.80 * u
            } else if attack.move.isDash {
                // Crisp full dash stride (0.05 -> 0.75) across dash duration!
                let u = min(1.0, elapsedTicks / totalDuration)
                progress = 0.05 + 0.70 * u
            } else if alt && attack.move == .skill1 {
                // Beast ranged lunge-cast: clean fast slice (0.06 -> 0.24) instead of cutting off a 6.9s leap!
                let u = min(1.0, elapsedTicks / totalDuration)
                progress = 0.06 + 0.18 * u
            } else {
                let isBigSpecial = attack.move.isShadowSkill || attack.move == .ultimate || attack.move.isInquisitorLightMove ||
                    (alt && attack.move == .skill2)
                progress = attackProgress(
                    for: role,
                    elapsedTicks: elapsedTicks,
                    startupTicks: data.startup,
                    activeTicks: data.active,
                    totalTicks: max(1, data.duration),
                    hitCount: data.hitCount,
                    isKick: attack.move.isKick,
                    isBigSpecial: isBigSpecial,
                    alternate: alt,
                    maxRate: isBigSpecial ? 1.14 : 1.08
                )
            }
            let attackBlend = (attack.move == .jab || attack.move.isKick) ? 4 : 5
            return ("atk.\(attack.move.rawValue).\(tick - attack.age)", role, progress, attackBlend)
        }
        if let shogun, shogun.heavyChargeTicks > 0 {
            let p = realTimeProgress(for: .heavyCharge, elapsedTicks: max(0, Float(shogun.heavyChargeTicks) + subframeOffset),
                                     totalTicks: DuelShogunState.heavyFullChargeTicks, alternate: alt, maxRate: 1.06)
            return ("heavyCharge", .heavyCharge, p, 4)
        }
        if fighter.y > 0 || fighter.velocityY > 0 {
            // Velocity-mapped jump pose (ascend 0.08..0.38 -> apex tuck 0.38..0.54 -> descend 0.54..0.78) synced 1:1 to physics!
            let vy = Float(fighter.velocityY)
            let p: Float
            if vy > 30 {
                let u = max(0.0, min(1.0, (240.0 - vy) / 210.0))
                p = 0.08 + 0.30 * u
            } else if vy >= -30 {
                let u = (30.0 - vy) / 60.0
                p = 0.38 + 0.16 * u
            } else {
                let u = max(0.0, min(1.0, (-30.0 - vy) / 210.0))
                p = 0.54 + 0.24 * u
            }
            return ("jump.\(jumpStartTick)", .jump, p, 4)
        }
        if fighter.isCrouching {
            return ("crouch", .guardPose, 0.24, 4)
        }
        if fighter.walking {
            let forward = fighter.movementDirection * fighter.facing >= 0
            let role: DuelCascadeurCharacterAsset.ClipRole = forward ? .walk : .backstep
            let walkScale: Float = forward ? 0.96 : 1.00
            return (role.rawValue, role, loopProgress(for: role, continuousTick: continuousTick, alternate: alt, speedScale: walkScale), 5)
        }
        // In Shadow Fight 4, standing still auto-blocks from natural combat stance and blends into
        // the guard parry clip when actively blocking an incoming strike (stun > 0 && guarding).
        if fighter.guarding && fighter.stun > 0 {
            return ("guard", .guardPose, 0.14, 3)
        }
        return ("idle", .idle, loopProgress(for: .idle, continuousTick: continuousTick, alternate: alt), 7)
    }
}
