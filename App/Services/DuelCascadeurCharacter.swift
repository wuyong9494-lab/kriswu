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
    let bladeNodeIndex: Int?
    let leftFootNodeIndex: Int?
    let rightFootNodeIndex: Int?
    let spineNodeIndex: Int?
    let chestNodeIndex: Int?
    let neckNodeIndex: Int?
    let headNodeIndex: Int?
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
            let hasTipTracker = isKickClip
                ? (leftFootIndex != nil || rightFootIndex != nil)
                : (bladeBoneIndex != nil)

            if hasTipTracker {
                let sampleCount = max(4, min(150, Int((span / sampleDt).rounded(.up)) + 1))
                let stepSec = span / Float(sampleCount - 1)
                var speeds = [Float](repeating: 0, count: sampleCount)
                var strikeScore = [Float](repeating: 0, count: sampleCount)
                var prevBladeA: SIMD3<Float>? = nil
                var prevBladeB: SIMD3<Float>? = nil
                var prevFootL: SIMD3<Float>? = nil
                var prevFootR: SIMD3<Float>? = nil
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
                    } else if let bladeIdx = bladeBoneIndex {
                        let pA = loadedModel.worldPosition(ofLocalPoint: bladeTipLocal, onNode: bladeIdx, in: scratchPose)
                        fwdZ = max(fwdZ, pA.z - pelvisZ)
                        if let prev = prevBladeA {
                            v = max(v, simd_distance(pA, prev) / stepSec)
                            fwdVel = max(fwdVel, (pA.z - prev.z) / stepSec)
                        }
                        prevBladeA = pA
                        if let tipB = bladeSecondaryTipLocal, let secIdx = bladeSecondaryBoneIndex ?? bladeBoneIndex {
                            let pB = loadedModel.worldPosition(ofLocalPoint: tipB, onNode: secIdx, in: scratchPose)
                            fwdZ = max(fwdZ, pB.z - pelvisZ)
                            if let prev = prevBladeB {
                                v = max(v, simd_distance(pB, prev) / stepSec)
                                fwdVel = max(fwdVel, (pB.z - prev.z) / stepSec)
                            }
                            prevBladeB = pB
                        }
                    }
                    speeds[s] = v
                    // Reward genuine forward strike extension & forward velocity (rejects backward windup cock-backs!).
                    let reachGate: Float = fwdZ > 0.25 ? (0.45 + min(2.4, fwdZ)) : 0.15
                    let score = (v * 0.55 + max(0, fwdVel) * 0.90) * reachGate
                    strikeScore[s] = score
                    let offsetSec = Float(s) * stepSec
                    if offsetSec <= span * 0.78 {
                        if v > maxSpeed { maxSpeed = v }
                        if offsetSec >= min(0.16, span * 0.22) && score > maxScore {
                            maxScore = score
                        }
                    }
                }

                if maxSpeed > 1.0 && maxScore > 0.1 {
                    // Ignore early stance-entry / backswing frames (< 0.16s on normal clips) and anchor cleanly
                    // on the first decisive FORWARD strike cluster!
                    let minStartSec = min(0.16, span * 0.22)
                    let searchStart = max(1, Int((minStartSec / stepSec).rounded(.up)))
                    let searchEnd = min(sampleCount - 1, max(searchStart, Int((span * 0.76) / stepSec)))
                    let peakThreshold = maxScore * 0.62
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
        self.bladeNodeIndex = bNodeIdx
        self.leftFootNodeIndex = lFootIdx
        self.rightFootNodeIndex = rFootIdx
        self.pelvisNodeIndex = pelvisIdx
        self.spineNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.spineCandidates)
        self.chestNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.chestCandidates)
        self.neckNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.neckCandidates)
        self.headNodeIndex = Self.findBone(in: loadedModel, customName: nil, defaults: Self.headCandidates)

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
    private let defaultBodyMultiply: UIColor
    private let baseScale: Float
    private let alternateBaseScale: Float
    private let facingYawOffsetRad: Float
    private var hasAppliedMaterialTint = false
    private var lastTintAlternateForm = false
    private var lastTintFaceBrightState = false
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

    /// Restores authentic Shadow Fight 4 PBR material realism on Unity-ported armor, cloth, cloak,
    /// weapon, Shadow Beast, and Jingu Pillar meshes:
    ///   1. Binds dropped baked Ambient Occlusion from `MR.R` (`textureComponents = .red`).
    ///   2. Inverts Unity Smoothness (`MR.G`) -> physical GGX Roughness (matte 0.76..0.96 cloth/capes,
    ///      crisp 0.14..0.38 forged steel & gold armor/weapons — eliminating the PVC plastic sheen!).
    ///   3. Sharpens JPEG-ringed metallic masks, applies deep AO cavity grounding, subtle woven-fabric
    ///      grazing sheen, and double-sided normal hemisphere guarding for cloaks.
    static func applySF4PBRCalibration(to root: SCNNode) {
        let sf4Marker = "// duel.sf4-pbr-calibration"
        let publicClothMarker = "// duel.public-cloth-floor"
        root.enumerateHierarchy { node, _ in
            guard let geom = node.geometry else { return }
            for mat in geom.materials {
                guard mat.lightingModel == .physicallyBased else { continue }
                let mn = (mat.name ?? "").lowercased()
                let isSF4Packed = sf4UnityPackedPrefixes.contains { mn.hasPrefix($0) }
                if isSF4Packed {
                    let isWeapon = mn.contains("wpn") || mn.contains("staff") || mn.contains("pillar")
                    let isCloak = mn.contains("cloak") || mn.contains("tie")
                    let isBeast = mn.contains("beast")

                    // Restore dropped studio-baked Ambient Occlusion stored in packed MR.R!
                    if mat.ambientOcclusion.contents == nil, let packedMR = mat.roughness.contents {
                        mat.ambientOcclusion.contents = packedMR
                        mat.ambientOcclusion.textureComponents = .red
                        mat.ambientOcclusion.wrapS = mat.roughness.wrapS
                        mat.ambientOcclusion.wrapT = mat.roughness.wrapT
                        mat.ambientOcclusion.minificationFilter = mat.roughness.minificationFilter
                        mat.ambientOcclusion.magnificationFilter = mat.roughness.magnificationFilter
                        mat.ambientOcclusion.mipFilter = mat.roughness.mipFilter
                        mat.ambientOcclusion.intensity = 1.0
                    }

                    // Enhance engraved armor & weapon relief while keeping cloth folds natural.
                    if mat.normal.contents != nil {
                        let targetNormal: CGFloat = isWeapon ? 1.28 : (isCloak ? 1.06 : 1.22)
                        mat.normal.intensity = max(mat.normal.intensity, targetNormal)
                    }

                    let shaderSnippet: String
                    if isBeast {
                        mat.metalness.contents = NSNumber(value: Float(0.0))
                        mat.metalness.intensity = 0.0
                        shaderSnippet = """
                        \n\(sf4Marker)
                        {
                            if (dot(_surface.normal, _surface.view) < 0.0) { _surface.normal = -_surface.normal; }
                            float invRough = saturate(1.0 - _surface.roughness);
                            float ao = saturate(_surface.ambientOcclusion);
                            // Matte light-absorbing Shadow Matter obsidian (ZERO glossy black-latex plastic specular!).
                            _surface.metalness = 0.0;
                            float beastRough = clamp(mix(0.84, 0.95, invRough), 0.84, 0.96);
                            _surface.roughness = saturate(beastRough + (1.0 - ao) * 0.05);
                            float cavity = mix(0.36, 0.88, smoothstep(0.08, 0.86, ao));
                            float topSculpt = max(0.0, _surface.normal.y) * ao;
                            _surface.diffuse.rgb = max(_surface.diffuse.rgb * float3(0.56, 0.62, 0.88) * cavity, float3(0.028, 0.032, 0.064))
                                + float3(0.024, 0.026, 0.052) * topSculpt;

                            // Bold pulsing cyan-violet shadow vein fissures in seamless 3D position space (zero UV island seams!) + grazing Fresnel rim!
                            float ndv = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
                            float fres = pow(1.0 - ndv, 2.7);
                            float3 sp = _surface.position.xyz * 6.5;
                            float wave1 = abs(sin(sp.x + sin(sp.y * 1.4 + sp.z * 0.9 + scn_frame.time * 1.6) * 1.45));
                            float wave2 = abs(cos(sp.y * 1.6 - cos(sp.x * 1.2 - sp.z * 1.1 - scn_frame.time * 1.2) * 1.35));
                            float vein = smoothstep(0.11, 0.0, min(wave1, wave2)) * (0.55 + 0.45 * (1.0 - ao));
                            float pulse = 0.55 + 0.45 * sin(scn_frame.time * 3.2 + sp.y * 0.8);
                            float3 veinColor = mix(float3(0.48, 0.24, 1.0), float3(0.24, 0.88, 1.0), pulse);
                            float3 veinGlow = veinColor * vein * 1.55;
                            float3 rimGlow = mix(float3(0.42, 0.20, 0.92), float3(0.24, 0.86, 1.0), fres) * fres * 0.98;
                            _surface.emission.rgb += veinGlow + rimGlow;
                        }
                        """
                    } else {
                        let metalMin = isWeapon ? "0.12" : "0.16"
                        let metalMax = isWeapon ? "0.31" : "0.38"
                        let clothMin = isCloak ? "0.82" : "0.76"
                        let clothMax = isCloak ? "0.97" : "0.95"
                        let sheenAmt = isCloak ? "0.080" : "0.055"
                        shaderSnippet = """
                        \n\(sf4Marker)
                        {
                            if (dot(_surface.normal, _surface.view) < 0.0) { _surface.normal = -_surface.normal; }
                            float metal = smoothstep(0.22, 0.70, _surface.metalness);
                            _surface.metalness = metal;

                            float invRough = saturate(1.0 - _surface.roughness);
                            float clothRough = clamp(mix(\(clothMin), \(clothMax), smoothstep(0.38, 0.82, invRough)), \(clothMin), \(clothMax));
                            float metalRough = clamp(mix(\(metalMin), \(metalMax), smoothstep(0.26, 0.72, invRough)), \(metalMin), \(metalMax));
                            float finalRough = mix(clothRough, metalRough, metal);

                            float ao = saturate(_surface.ambientOcclusion);
                            float cavity = mix(0.56, 1.0, smoothstep(0.06, 0.88, ao));
                            _surface.roughness = saturate(finalRough + (1.0 - ao) * mix(0.08, 0.18, metal));

                            float3 c = _surface.diffuse.rgb;
                            float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
                            c = mix(float3(luma), c, mix(0.84, 0.88, metal));
                            float brightDamp = mix(0.90, 0.76, smoothstep(0.26, 0.76, luma));
                            float metalDamp = mix(0.95, 0.84, smoothstep(0.30, 0.82, luma));
                            c *= mix(brightDamp, metalDamp, metal) * cavity;

                            float ndv = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
                            float fres = 1.0 - ndv;
                            float fres2 = fres * fres;
                            float fres4 = fres2 * fres2;
                            // Estevez-Kulla Charlie Sheen velvet/linen grazing wrap (strictly matte non-metal cloth).
                            float sinTheta = sqrt(max(0.001, 1.0 - ndv * ndv));
                            float charlieSheen = pow(sinTheta, 2.8) * (1.0 - metal) * \(sheenAmt) * ao;
                            c += (c * 0.52 + float3(0.055, 0.052, 0.060)) * charlieSheen;
                            _surface.diffuse.rgb = max(c, float3(0.0));
                            // Anisotropic brushed-steel grain + forged-steel bevel catchlight (strictly metal-only, UV-locked).
                            float steelMask = smoothstep(0.65, 0.94, metal);
                            float brushedGrain = sin(dot(_surface.diffuseTexcoord, float2(185.0, 28.0))) * 0.042;
                            _surface.roughness = saturate(_surface.roughness + brushedGrain * steelMask);
                            float steelEdge = steelMask * fres4 * ao * (1.0 - finalRough);
                            _surface.emission.rgb += (c * 0.65 + float3(0.15, 0.14, 0.11)) * steelEdge * 0.26;
                        }
                        """
                    }
                    var mods = mat.shaderModifiers ?? [:]
                    let existing = mods[.surface] ?? ""
                    if !existing.contains(sf4Marker) {
                        mods[.surface] = existing.contains("#pragma body")
                            ? existing + shaderSnippet
                            : "#pragma body\n" + existing + shaderSnippet
                        mat.shaderModifiers = mods
                    }
                } else if mat.roughness.contents != nil && !(mat.roughness.contents is NSNumber) {
                    // Public fallback glTF models already store Roughness in G; enforce a matte cloth floor
                    // on dielectric surfaces + Charlie Sheen velvet grazing while metals keep brushed-steel sheen.
                    let clothFloorSnippet = """
                    \n\(publicClothMarker)
                    {
                        float metal = smoothstep(0.20, 0.60, _surface.metalness);
                        float dMask = 1.0 - metal;
                        _surface.roughness = mix(_surface.roughness, max(_surface.roughness, 0.76), dMask);
                        float ndvPub = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
                        float sinPub = sqrt(max(0.001, 1.0 - ndvPub * ndvPub));
                        float charliePub = pow(sinPub, 2.9) * dMask * 0.045;
                        _surface.diffuse.rgb += (_surface.diffuse.rgb * 0.45 + float3(0.04)) * charliePub;
                        float brushedPub = sin(dot(_surface.diffuseTexcoord, float2(175.0, 26.0))) * 0.032;
                        _surface.roughness = saturate(_surface.roughness + brushedPub * metal);
                    }
                    """
                    var mods = mat.shaderModifiers ?? [:]
                    let existing = mods[.surface] ?? ""
                    if !existing.contains(publicClothMarker) && !existing.contains("// duel.face-normal-guard") {
                        mods[.surface] = existing.contains("#pragma body")
                            ? existing + clothFloorSnippet
                            : "#pragma body\n" + existing + clothFloorSnippet
                        mat.shaderModifiers = mods
                    }
                }
            }
        }
    }

    /// Partitions head/face/neck meshes onto `DuelLightingCategory.characterHead` with `castsShadow = false`,
    /// and calibrates sculpted SF4 dielectric skin PBR (albedo highlight normalization, natural 0.44-0.60 specular
    /// roll-off, and energy-conserving hemoglobin terminator warmth).
    private static func configureHeadAndShadowIsolation(root: SCNNode) {
        let headKeywords = ["head", "face", "neck", "likeness", "donor"]
        let skinMatKeywords = ["skin", "likeness", "material.001", "head", "neck"]
        root.enumerateHierarchy { node, _ in
            let nodeName = (node.name ?? "").lowercased()
            guard let geom = node.geometry else {
                node.castsShadow = false
                return
            }
            let geomName = (geom.name ?? "").lowercased()
            let hasSkinMat = geom.materials.contains { mat in
                let mn = (mat.name ?? "").lowercased()
                return skinMatKeywords.contains { mn.contains($0) }
            }
            let isHeadMesh = headKeywords.contains { nodeName.contains($0) || geomName.contains($0) } || hasSkinMat
            if isHeadMesh {
                node.castsShadow = false
                node.categoryBitMask = DuelLightingCategory.characterHead
                let faceMarker = "// duel.face-normal-guard"
                let faceNormalFix = """
                \n\(faceMarker)
                {
                    // Smooth outward vertex normals + front-hemisphere guard eliminate any dark back-face blotches.
                    if (dot(_surface.normal, _surface.view) < 0.0) { _surface.normal = -_surface.normal; }
                    float ndvFace = saturate(dot(normalize(_surface.normal), normalize(_surface.view)));
                    float rimFace = 1.0 - ndvFace;
                    // Gentle warm hemoglobin subsurface wrap across cheek/jaw terminator (never darkens faces!).
                    float sssTerminator = pow(rimFace, 1.8) * (1.0 - rimFace * 0.72);
                    _surface.diffuse.rgb += _surface.diffuse.rgb * float3(0.14, 0.055, 0.030) * sssTerminator;
                    _surface.roughness = clamp(_surface.roughness, 0.64, 0.80);
                }
                """
                for mat in geom.materials {
                    mat.isDoubleSided = true
                    var mods = mat.shaderModifiers ?? [:]
                    let existing = mods[.surface] ?? ""
                    if !existing.contains(faceMarker) {
                        mods[.surface] = existing.contains("#pragma body")
                            ? existing + faceNormalFix
                            : "#pragma body\n" + existing + faceNormalFix
                        mat.shaderModifiers = mods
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
                        if roughNum.floatValue < 0.64 {
                            mat.roughness.contents = NSNumber(value: Float(0.68))
                        }
                    } else if mat.roughness.contents != nil {
                        mat.roughness.intensity = max(mat.roughness.intensity, 0.76)
                    }
                }
            } else {
                node.castsShadow = true
                node.categoryBitMask = DuelLightingCategory.world
            }
        }
        applySF4PBRCalibration(to: root)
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
        Self.configureHeadAndShadowIsolation(root: instance.root)

        // Discover non-mesh secondary joint bones (hair / cloak / sash / ribbon) for 60Hz Verlet cloth physics.
        let swayKeywords = ["hair", "ponytail", "ribbon", "sash", "cloak", "cape", "cloth", "tail"]
        self.secondarySwayNodes = instance.nodes.filter { node in
            guard node.geometry == nil else { return false }
            let nm = (node.name ?? "").lowercased()
            return swayKeywords.contains { nm.contains($0) } && !nm.contains("mesh")
        }
        self.verletCloth = self.secondarySwayNodes.isEmpty ? nil : DuelVerletClothSolver(nodes: self.secondarySwayNodes)

        // Auto-normalize height to ~1.82m (handles cm-exported FBX/GLB or arbitrary Meshy scale).
        let (minB, maxB) = instance.root.boundingBox
        let rawHeight = maxB.y - minB.y
        let targetHeight = asset.config.heightMeters ?? 1.82
        if rawHeight.isFinite && rawHeight > 0.01 && (rawHeight < 0.7 || rawHeight > 3.2 || asset.config.heightMeters != nil) {
            baseScale = targetHeight / rawHeight
        } else {
            baseScale = 1.0
        }
        instance.root.scale = SCNVector3(baseScale, baseScale, baseScale)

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
            altInst.root.scale = SCNVector3(altScale, altScale, altScale)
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

        // Mount right-hand weapon socket onto resolved hand bone.
        if let idx = asset.rightHandNodeIndex, instance.nodes.indices.contains(idx) {
            let socket = SCNNode()
            socket.name = "duel.weapon.socket.r"
            Self.applySocketTransform(asset.config.rightWeapon, to: socket)
            instance.nodes[idx].addChildNode(socket)
            self.weaponSocketR = socket
            if asset.config.embeddedWeapons != true, let weaponModel = asset.rightWeapon {
                let inst = weaponModel.instantiate()
                inst.root.name = "duel.weapon.mesh.r"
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

        // Compact inner-cranium shadow proxy: strictly inscribed inside the upper skull
        // (4.6cm radius = 9.2cm diameter vs >=14cm temple/cheek width across all 4 heroes) with color writes disabled,
        // guaranteeing zero black poke-through on cheeks/ears at any camera or hit-flash angle while grounding the shadow.
        func attachHeadShadowProxy(_ headBone: SCNNode, in container: SCNNode, scale: Float) {
            let r = CGFloat(0.046 / max(0.25, scale))
            let cranium = SCNSphere(radius: r)
            cranium.segmentCount = 10
            let mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = UIColor(white: 0.14, alpha: 1.0)
            mat.colorBufferWriteMask = []
            cranium.materials = [mat]
            let proxy = SCNNode(geometry: cranium)
            proxy.name = "duel.head.shadowProxy"
            // Convert world-space cranium center (+6.2cm up, +0.8cm forward from head pivot in modelContainer meters)
            // into headBone local space so pitched head bones (-20°/-56°) never push the sphere toward the cheek/ear!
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
        if let altInst = alternateInstance, let altHIdx = asset.alternateHeadNodeIndex,
           altInst.nodes.indices.contains(altHIdx) {
            attachHeadShadowProxy(altInst.nodes[altHIdx], in: modelContainer, scale: alternateBaseScale)
        }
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

    func applyShowroomIdle(progress: Float = 0, alternateForm: Bool = false) {
        let useAlt = alternateForm && alternateInstance != nil
        showingAlternateForm = useAlt
        instance.root.isHidden = useAlt
        alternateInstance?.root.isHidden = !useAlt
        if useAlt, let altModel = asset.alternateModel, let altInst = alternateInstance, var curAlt = alternatePose {
            sample(.idle, progress: progress, into: &curAlt, alternate: true)
            for nodeIndex in altModel.animated {
                altInst.nodes[nodeIndex].simdTransform = curAlt.transform(nodeIndex)
            }
            alternatePose = curAlt
        } else {
            sample(.idle, progress: progress, into: &pose, alternate: false)
            for nodeIndex in asset.model.animated {
                instance.nodes[nodeIndex].simdTransform = pose.transform(nodeIndex)
            }
            for material in instance.materials {
                material.multiply.contents = defaultBodyMultiply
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
        for nodeIndex in asset.model.animated {
            instance.nodes[nodeIndex].simdTransform = pose.transform(nodeIndex)
        }
        for material in instance.materials {
            material.multiply.contents = defaultBodyMultiply
        }
        modelContainer.opacity = 1
    }

    /// Ground-clamps the showroom rig's lowest boot sole cleanly ON TOP OF the pedestal stone (+4mm).
    func clampShowroomGround(targetY: Float = 0) {
        let activeSoles = showingAlternateForm ? alternateSoles : soles
        guard let low = activeSoles.map({ $0.worldPosition.y }).min(), low.isFinite else { return }
        let delta = max(-0.35, min(0.45, (targetY + 0.004) - low))
        modelContainer.position.y += delta
    }

    /// World position of the fighter's left hand (used by Legion King's 3D 28-Link Shadow Chain emitter!).
    func leftHandWorldPosition(fallback: SIMD3<Float>) -> SIMD3<Float> {
        if let idx = asset.leftHandNodeIndex, instance.nodes.indices.contains(idx) {
            let w = instance.nodes[idx].simdWorldPosition
            if w.x.isFinite && w.y.isFinite { return w }
        }
        return fallback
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

            if fighter.isImpaled {
                if !wasImpaled {
                    impaleStartTick = tick
                }
            }
            wasImpaled = fighter.isImpaled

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
            // Let the defender ease smoothly into hit/guard recoil during hit-stop instead of
            // staying 100% frozen in their pre-hit idle pose until hit-stop ends!
            blendElapsedTicks = min(Float(max(1, blendTicks)), blendElapsedTicks + wallDtSec * 60.0 * 0.65)
        } else if lastKey == key {
            blendElapsedTicks = max(blendElapsedTicks, simBlendElapsed)
        }

        let clampPelvisForward = fighter.attack != nil &&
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
                    curAltPose.translation[pIdx].z = restPos.z + max(-0.20, min(0.20, dz))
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
            if let pIdx = asset.pelvisNodeIndex,
               pIdx < pose.translation.count, pIdx < asset.model.restPose.translation.count {
                let restPos = asset.model.restPose.translation[pIdx]
                if clampPelvisForward {
                    let dz = pose.translation[pIdx].z - restPos.z
                    pose.translation[pIdx].z = restPos.z + max(-0.20, min(0.20, dz))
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
        let effectiveScale = baseScale * ((nonnaTrueShape || emperorFallbackBeastScale) ? 1.14 : 1.0)
        instance.root.scale = SCNVector3(effectiveScale, effectiveScale, effectiveScale)
        if let altInst = alternateInstance {
            altInst.root.scale = SCNVector3(alternateBaseScale, alternateBaseScale, alternateBaseScale)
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

        // C1-continuous second-order impulse-spring hit recoil: smoothly whips back during hit-stop
        // at 0.45x impact slow-mo and settles elastically at 1.0x after release (zero 0.72->0.26 snap!).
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
            let weightScale = isGuardingRecoil ? min(1.00, 0.62 + 0.28 * impactWeight) : min(1.18, 0.94 * impactWeight)
            recoilSpringPos = min(1.15, max(recoilSpringPos, 0.28 * weightScale))
            recoilSpringVel = max(recoilSpringVel, 0.40 * weightScale)
        } else if abs(recoilSpringPos) > 0.0001 || abs(recoilSpringVel) > 0.0001 {
            let dtTicks = wallDtSec * 60.0 * (hitStop > 0 ? 0.45 : 1.0)
            let k: Float = isGuardingRecoil ? 0.24 : 0.14
            let c: Float = isGuardingRecoil ? 0.52 : 0.38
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
                    Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.14 * hitReactStrength, worldAxis: pitchAxis)
                }
                if let idx = chestIdx, nodes.indices.contains(idx) {
                    Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.12 * hitReactStrength, worldAxis: pitchAxis)
                }
                // Forearm parry shock absorption (kicks back the forearm cleanly without twisting weapon inside the wrist!).
                if let idx = rForearmIdx, nodes.indices.contains(idx) {
                    Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.24 * hitReactStrength, worldAxis: pitchAxis)
                }
            } else {
                switch fighter.lastHitZone {
                case .high:
                    if let idx = spineIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.10 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = chestIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.16 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = neckIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.22 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = headIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.36 * hitReactStrength, worldAxis: pitchAxis)
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.16 * hitReactStrength, worldAxis: yawAxis)
                    }
                case .mid:
                    if let idx = spineIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.26 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = chestIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.18 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = headIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.14 * hitReactStrength, worldAxis: pitchAxis)
                    }
                case .low:
                    if let idx = spineIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: -backDir * 0.22 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = chestIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.14 * hitReactStrength, worldAxis: pitchAxis)
                    }
                    if let idx = headIdx, nodes.indices.contains(idx) {
                        Self.applyAdditiveWorldRotation(node: nodes[idx], angle: backDir * 0.12 * hitReactStrength, worldAxis: pitchAxis)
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
        let isLeapingGroundStrike = (fighter.hero == .ember && (role == .heavy || role == .weaponBack)) ||
            role == .kickUp || role == .emperorBeastShadowJump ||
            (useAlternateForm && (role == .kickForward || role == .weaponUp || role == .skill1 || role == .cross))
        if fighter.y == 0 && fighter.knockdown == 0 && !fighter.isImpaled && !isRolling && role != .throwMove &&
            !inquisitorSoaring && !isMonkeyPerched && !isMonkeyBakedElevation && !isLeapingGroundStrike,
           let low = activeSoles.map({ $0.worldPosition.y }).min() {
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
        } else if fighter.y == 0 && !fighter.isImpaled && !inquisitorSoaring && !isMonkeyPerched && !isMonkeyBakedElevation,
                  let low = activeSoles.map({ $0.worldPosition.y }).min(), low < 0.002 {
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
        let overrideEmission: UIColor?
        let weaponEmission: UIColor
        var bodyMultiply = useAlternateForm ? UIColor.white : defaultBodyMultiply
        if fighter.isImpaled {
            // Pierced on Wu Yong's Odachi: visceral crimson-steel impact flash!
            overrideEmission = UIColor(red: 0.48, green: 0.09, blue: 0.07, alpha: 1)
            weaponEmission = UIColor.black
        } else if fighter.frozenTicks > 0 {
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
                // Crisp metallic steel-blue parry glint below HDR bloom threshold (never turns fighters neon white-blue!).
                overrideEmission = UIColor(red: 0.06 * tier, green: 0.14 * tier, blue: 0.22 * tier, alpha: 1)
                weaponEmission = UIColor(red: 0.22 * tier, green: 0.42 * tier, blue: 0.62 * tier, alpha: 1)
            } else {
                // Crisp warm amber-steel armor impact glint (keeps sculpted armor crisp without HDR whiteout!).
                let weightTier: CGFloat = impactWeight >= 1.15 ? 1.12 : (impactWeight <= 0.85 ? 0.85 : 1.0)
                let scale: CGFloat = fighter.hero == .gale ? 0.82 : 1.0
                overrideEmission = UIColor(
                    red: min(0.28, 0.22 * tier * weightTier * scale),
                    green: min(0.15, 0.11 * tier * weightTier * scale),
                    blue: min(0.06, 0.04 * tier * weightTier * scale),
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

        let isBrightState = bodyMultiply == UIColor.white && fighter.frozenTicks == 0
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
                let mn = (material.name ?? "").lowercased()
                let isFaceSkin = mn.contains("skin") || mn.contains("likeness") || mn.contains("material.001") || mn.contains("head") || mn.contains("neck")
                if isFaceSkin {
                    // Always keep sculpted faces clean and natural — NEVER blow out faces pure white on hit, block, or hyper-armor!
                    if let flashCol = overrideEmission, fighter.frozenTicks > 0 {
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        flashCol.getRed(&r, green: &g, blue: &b, alpha: &a)
                        material.emission.contents = UIColor(red: r * 0.18, green: g * 0.18, blue: b * 0.18, alpha: 1)
                    } else {
                        material.emission.contents = originalEmission[i]
                    }
                } else {
                    material.emission.contents = overrideEmission ?? originalEmission[i]
                }
                material.multiply.contents = bodyMultiply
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

        guard let rawPeak = strikePeakSeconds(for: role, alternate: alternate),
              rawPeak > 0.04, rawPeak < naturalSec - 0.02 else {
            let rate = min(maxRate, max(0.88, targetEndSec / moveSec))
            return min(1.0, (elapsedSec * rate) / naturalSec)
        }
        let peakSec = rawPeak
        let maxWindupRate: Float = min(isBigSpecial ? 1.32 : 1.12, maxRate + (isBigSpecial ? 0.20 : 0.04))
        let minWindupRate: Float = 0.88
        let maxTrimFrac: Float = isBigSpecial ? 0.28 : (isKick ? 0.22 : 0.14)

        // Phase 1 — windup: preserve real martial anticipation while ensuring long shadow specials hit peak on active start!
        var leadInSec: Float = 0
        var windupRate = peakSec / targetApexSec
        if windupRate > maxWindupRate {
            leadInSec = min(peakSec * maxTrimFrac, peakSec - maxWindupRate * targetApexSec)
            windupRate = min(maxWindupRate, (peakSec - leadInSec) / targetApexSec)
        } else if windupRate < minWindupRate {
            windupRate = minWindupRate
            leadInSec = max(-0.02, peakSec - minWindupRate * targetApexSec)
        }
        if elapsedSec <= targetApexSec {
            let sample = leadInSec + elapsedSec * windupRate
            return min(1.0, max(0, sample / naturalSec))
        }

        // Phase 2 — active & follow-through: weighty natural steel follow-through!
        let apexSample = min(naturalSec, leadInSec + targetApexSec * windupRate)
        let tailClipSec = max(0.10, max(targetEndSec, apexSample + 0.18) - apexSample)
        let tailSimSec = max(0.18, moveSec - targetApexSec)
        let maxTailRate: Float = isBigSpecial ? 1.24 : (hitCount > 1 ? 1.14 : 1.10)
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
            let total = Float(max(1, DuelLegionKingState.darkIncarnationInvulnerableTicks))
            let elapsed = max(0, Float(DuelLegionKingState.darkIncarnationInvulnerableTicks - lk.reviveAnimTicks) + subframeOffset)
            let u = min(1.0, elapsed / total)
            let p = 0.10 + 0.80 * u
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
                return ("guard.\(stunStartTick)", .guardPose, guardP, 3)
            }
            if fighter.y > 0 {
                // Launched / juggled victim plays authentic mid-air tumble instead of standing stiffly upright!
                let velNorm = max(0.0, min(1.0, Float(170 - fighter.velocityY) / 340.0))
                return ("juggle.\(stunStartTick)", .knockdown, 0.16 + 0.28 * velNorm, 3)
            }
            let hitRole: DuelCascadeurCharacterAsset.ClipRole
            switch fighter.lastHitZone {
            case .high: hitRole = .hitHead
            case .low: hitRole = .hitLow
            case .mid: hitRole = .hit
            }
            let elapsed = max(0, Float(tick - stunStartTick) + subframeOffset)
            let p = realTimeProgress(for: hitRole, elapsedTicks: elapsed, totalTicks: max(16, stunTotalTicks + 1), alternate: alt, maxRate: 1.04)
            return ("hit.\(hitRole.rawValue).\(stunStartTick)", hitRole, p, 3)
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
