import Foundation
import SceneKit
import simd

/// Biological Character Life suite for《裂隙武录》(`BladeRift`):
///   1. `DuelFootIKSolver`: Analytical two-bone hip-knee-ankle ground-contact IK eliminating
///      foot hover & floor clipping on courtyard stone during grounded combat stances & walks.
///   2. `DuelHeadLookAtController`: Smooth damped head/neck opponent gaze tracking (±16° yaw / ±8° pitch)
///      + <25% HP fatigued chest breathing.
///   3. `DuelVerletClothSolver`: 60Hz inertial Verlet physics solver for capes, sashes, and hair ribbons
///      reacting to acceleration, landings, strike whips, and courtyard wind gusts.
@MainActor
final class DuelFootIKSolver {
    struct LegChain {
        let hip: SCNNode
        let knee: SCNNode
        let ankle: SCNNode
        let soleMarker: SCNNode
    }

    private var chains: [LegChain] = []

    init(footNodes: [(foot: SCNNode, sole: SCNNode)]) {
        self.chains = footNodes.compactMap { pair in
            guard let knee = pair.foot.parent, let hip = knee.parent else { return nil }
            return LegChain(hip: hip, knee: knee, ankle: pair.foot, soleMarker: pair.sole)
        }
    }

    /// Applies bounded analytical two-bone leg adjustment so grounded soles plant solidly on `groundY`
    /// without hyperextending knees or overriding airborne jumps / rolls / knockdowns.
    func solveGroundContact(groundY: Float = 0.002, facingSign: Float, blendWeight: Float = 1.0,
                            crouchFlexionScale: Float = 1.0) {
        guard blendWeight > 0.01, !chains.isEmpty else { return }
        let bendAxis = SIMD3<Float>(0, 0, facingSign >= 0 ? 1.0 : -1.0)
        let flex = max(1.0, min(2.0, crouchFlexionScale))

        for chain in chains {
            let soleY = chain.soleMarker.simdWorldPosition.y
            guard soleY.isFinite else { continue }
            let errorY = groundY - soleY
            // Only lock feet within the grounded contact band (never pull up mid-kick/high-step legs!).
            guard abs(errorY) > 0.004, soleY < groundY + 0.11, soleY > groundY - (0.14 * flex) else { continue }

            let hipPos = chain.hip.simdWorldPosition
            let kneePos = chain.knee.simdWorldPosition
            let anklePos = chain.ankle.simdWorldPosition
            let upperLen = simd_distance(hipPos, kneePos)
            let lowerLen = simd_distance(kneePos, anklePos)
            guard upperLen > 0.15, lowerLen > 0.15 else { continue }

            let curTarget = anklePos - hipPos
            let curDist = max(0.10, min(upperLen + lowerLen - 0.015, simd_length(curTarget)))
            let desiredAnkle = SIMD3<Float>(anklePos.x, anklePos.y + errorY, anklePos.z)
            let newDist = max(0.10, min(upperLen + lowerLen - 0.015, simd_distance(hipPos, desiredAnkle)))

            // Law of cosines for upper-leg & knee flexion delta
            let cosHipOld = max(-1.0, min(1.0, (upperLen * upperLen + curDist * curDist - lowerLen * lowerLen) / (2.0 * upperLen * curDist)))
            let cosHipNew = max(-1.0, min(1.0, (upperLen * upperLen + newDist * newDist - lowerLen * lowerLen) / (2.0 * upperLen * newDist)))
            let cosKneeOld = max(-1.0, min(1.0, (upperLen * upperLen + lowerLen * lowerLen - curDist * curDist) / (2.0 * upperLen * lowerLen)))
            let cosKneeNew = max(-1.0, min(1.0, (upperLen * upperLen + lowerLen * lowerLen - newDist * newDist) / (2.0 * upperLen * lowerLen)))

            let maxHip = 0.22 * flex
            let maxKnee = 0.26 * flex
            let hipDelta = max(-maxHip, min(maxHip, (acos(cosHipNew) - acos(cosHipOld)) * blendWeight))
            let kneeDelta = max(-maxKnee, min(maxKnee, (acos(cosKneeOld) - acos(cosKneeNew)) * blendWeight))

            Self.applyWorldDelta(node: chain.hip, angle: hipDelta, worldAxis: bendAxis)
            Self.applyWorldDelta(node: chain.knee, angle: -kneeDelta, worldAxis: bendAxis)
        }
    }

    /// Seats a fighter astride a warhorse saddle (thighs pitched forward, knees splayed around barrel, shins dropped into stirrups).
    func applyMountedStraddlePose(weight: Float, facingSign: Float) {
        let w = max(0, min(1, weight))
        guard w > 0.01, !chains.isEmpty else { return }
        let pitchAxis = SIMD3<Float>(0, 0, facingSign >= 0 ? 1.0 : -1.0)
        let splayAxis = SIMD3<Float>(facingSign >= 0 ? 1.0 : -1.0, 0, 0)
        // Determine left vs right leg from world Z relative to the average hip center.
        let avgZ = chains.reduce(Float(0)) { $0 + $1.hip.simdWorldPosition.z } / Float(chains.count)
        for (idx, chain) in chains.enumerated() {
            let dz = chain.hip.simdWorldPosition.z - avgZ
            let sideSign: Float = abs(dz) > 0.01 ? (dz >= 0 ? 1.0 : -1.0) : (idx == 0 ? 1.0 : -1.0)
            // Pitch thigh forward (-0.76 rad), splay outward around saddle barrel (±0.42 rad), drop knee down (+0.86 rad).
            Self.applyWorldDelta(node: chain.hip, angle: -0.76 * w, worldAxis: pitchAxis)
            Self.applyWorldDelta(node: chain.hip, angle: sideSign * 0.42 * w, worldAxis: splayAxis)
            Self.applyWorldDelta(node: chain.knee, angle: 0.86 * w, worldAxis: pitchAxis)
        }
    }

    private static func applyWorldDelta(node: SCNNode, angle: Float, worldAxis: SIMD3<Float>) {
        guard abs(angle) > 0.0005 else { return }
        let qDelta = simd_quatf(angle: angle, axis: simd_normalize(worldAxis))
        let qParent = node.parent?.simdWorldOrientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        node.simdOrientation = simd_normalize(qParent.inverse * qDelta * qParent * node.simdOrientation)
    }
}

@MainActor
final class DuelHeadLookAtController {
    private var smoothedPitch: Float = 0
    private var smoothedYaw: Float = 0
    private var activeWeight: Float = 0

    func reset() {
        smoothedPitch = 0
        smoothedYaw = 0
        activeWeight = 0
    }

    /// Smoothly tracks `opponentWorldPos` with bounded anatomical limits (±16° yaw, ±8° pitch)
    /// and layers subtle fatigued chest heave when the fighter is critically wounded (<25% HP).
    func apply(
        headNode: SCNNode?,
        neckNode: SCNNode?,
        chestNode: SCNNode?,
        fighterWorldPos: SIMD3<Float>,
        opponentWorldPos: SIMD3<Float>?,
        facingSign: Float,
        canTrackGaze: Bool,
        hpRatio: Float,
        continuousTick: Float
    ) {
        let targetWeight: Float = (canTrackGaze && opponentWorldPos != nil) ? 1.0 : 0.0
        activeWeight += (targetWeight - activeWeight) * 0.16

        if activeWeight > 0.01, let opp = opponentWorldPos {
            let headPos = headNode?.simdWorldPosition ?? SIMD3<Float>(fighterWorldPos.x, fighterWorldPos.y + 1.56, fighterWorldPos.z)
            let toOpp = opp - headPos
            let horizDist = max(0.45, abs(toOpp.x))
            let desiredPitch = max(-0.09, min(0.09, atan2(toOpp.y, horizDist))) * activeWeight
            let desiredYaw = max(-0.17, min(0.17, atan2(toOpp.z, horizDist) * facingSign)) * activeWeight
            smoothedPitch += (desiredPitch - smoothedPitch) * 0.14
            smoothedYaw += (desiredYaw - smoothedYaw) * 0.14

            let pitchAxis = SIMD3<Float>(0, 0, facingSign >= 0 ? 1.0 : -1.0)
            let yawAxis = SIMD3<Float>(0, 1, 0)
            if let neckNode {
                Self.applyWorldPair(node: neckNode, angleA: smoothedPitch * 0.35, axisA: pitchAxis,
                                    angleB: smoothedYaw * 0.35, axisB: yawAxis)
            }
            if let headNode {
                Self.applyWorldPair(node: headNode, angleA: smoothedPitch * 0.55, axisA: pitchAxis,
                                    angleB: smoothedYaw * 0.55, axisB: yawAxis)
            }
        }

        // Low-HP (<25%) heavy fatigued chest breathing during neutral stances
        if hpRatio < 0.25 && canTrackGaze, let chestNode {
            let fatigueIntensity = (0.25 - max(0, hpRatio)) / 0.25
            let breathWave = sin(continuousTick * 0.19) * 0.036 * fatigueIntensity
            let pitchAxis = SIMD3<Float>(0, 0, facingSign >= 0 ? 1.0 : -1.0)
            Self.applyWorldDelta(node: chestNode, angle: breathWave, worldAxis: pitchAxis)
        }
    }

    private static func applyWorldPair(node: SCNNode, angleA: Float, axisA: SIMD3<Float>, angleB: Float, axisB: SIMD3<Float>) {
        let useA = abs(angleA) > 0.0005
        let useB = abs(angleB) > 0.0005
        guard useA || useB else { return }
        var qDelta = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        if useB { qDelta = simd_quatf(angle: angleB, axis: simd_normalize(axisB)) * qDelta }
        if useA { qDelta = qDelta * simd_quatf(angle: angleA, axis: simd_normalize(axisA)) }
        let qParent = node.parent?.simdWorldOrientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        node.simdOrientation = simd_normalize(qParent.inverse * qDelta * qParent * node.simdOrientation)
    }

    private static func applyWorldDelta(node: SCNNode, angle: Float, worldAxis: SIMD3<Float>) {
        guard abs(angle) > 0.0005 else { return }
        let qDelta = simd_quatf(angle: angle, axis: simd_normalize(worldAxis))
        let qParent = node.parent?.simdWorldOrientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        node.simdOrientation = simd_normalize(qParent.inverse * qDelta * qParent * node.simdOrientation)
    }
}

@MainActor
final class DuelVerletClothSolver {
    private struct BoneState {
        var anglePitch: Float = 0
        var prevAnglePitch: Float = 0
        var angleRoll: Float = 0
        var prevAngleRoll: Float = 0
        let phaseOffset: Float
        let stiffness: Float
    }

    private let nodes: [SCNNode]
    private var states: [BoneState]
    private var lastSimTick: Int = -1
    private var prevVelX: Float = 0
    private var prevVelY: Float = 0

    init(nodes: [SCNNode]) {
        self.nodes = nodes
        self.states = nodes.enumerated().map { idx, _ in
            BoneState(
                phaseOffset: Float(idx) * 0.78,
                stiffness: 0.18 + Float(idx % 3) * 0.04
            )
        }
    }

    var isEmpty: Bool { nodes.isEmpty }

    func reset() {
        for i in states.indices {
            states[i].anglePitch = 0
            states[i].prevAnglePitch = 0
            states[i].angleRoll = 0
            states[i].prevAngleRoll = 0
        }
        lastSimTick = -1
        prevVelX = 0
        prevVelY = 0
    }

    /// Integrates 60Hz Verlet angular cloth/cape/hair momentum driven by fighter acceleration,
    /// jump/landing impulse, and multi-harmonic courtyard wind gusts, with an asymmetric torso/thigh
    /// anti-clip clamp preventing capes from swinging forward through the fighter's body.
    func stepAndApply(
        tick: Int,
        continuousTick: Float,
        velX: Float,
        velY: Float,
        facingSign: Float,
        attackSurge: Float
    ) {
        guard !nodes.isEmpty else { return }
        if tick < lastSimTick { reset() }
        let dirSign: Float = facingSign >= 0 ? 1.0 : -1.0
        // Trailing behind the spine is `-dirSign` (up to 0.36 rad); swinging forward toward thighs/torso is clamped to <= 0.06 rad!
        let minPitch: Float = dirSign > 0 ? -0.36 : -0.06
        let maxPitch: Float = dirSign > 0 ? 0.06 : 0.36
        if tick != lastSimTick {
            let dtSteps = max(1, min(3, lastSimTick < 0 ? 1 : (tick - lastSimTick)))
            let accelX = max(-0.45, min(0.45, (velX - prevVelX) * 6.0))
            let accelY = max(-0.35, min(0.35, (velY - prevVelY) * 4.5))
            prevVelX = velX
            prevVelY = velY
            lastSimTick = tick

            let damping: Float = 0.84
            for _ in 0..<dtSteps {
                for i in states.indices {
                    let phase = continuousTick * 0.085 + states[i].phaseOffset
                    let gustPitch = (sin(phase) * 0.042 + sin(phase * 2.31) * 0.018) * (-dirSign)
                    let gustRoll = cos(phase * 1.37) * 0.025
                    let rawTarget = -velX * 2.6 - accelX * 0.65 + gustPitch - attackSurge * 0.14 * dirSign
                    let targetPitch = max(minPitch, min(maxPitch, rawTarget))
                    let targetRoll = max(-0.16, min(0.16, accelY * 0.36 + gustRoll))

                    let curP = states[i].anglePitch
                    let nextP = curP + (curP - states[i].prevAnglePitch) * damping + (targetPitch - curP) * states[i].stiffness
                    states[i].prevAnglePitch = curP
                    states[i].anglePitch = max(minPitch, min(maxPitch, nextP))

                    let curR = states[i].angleRoll
                    let nextR = curR + (curR - states[i].prevAngleRoll) * damping + (targetRoll - curR) * states[i].stiffness
                    states[i].prevAngleRoll = curR
                    states[i].angleRoll = max(-0.18, min(0.18, nextR))
                }
            }
        }

        let pitchAxis = SIMD3<Float>(0, 0, 1)
        let rollAxis = SIMD3<Float>(1, 0, 0)
        for i in nodes.indices {
            let p = max(minPitch, min(maxPitch, states[i].anglePitch))
            let r = states[i].angleRoll
            let useP = abs(p) > 0.003
            let useR = abs(r) > 0.003
            guard useP || useR else { continue }
            var qDelta = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            if useR { qDelta = simd_quatf(angle: r, axis: rollAxis) * qDelta }
            if useP { qDelta = qDelta * simd_quatf(angle: p, axis: pitchAxis) }
            let node = nodes[i]
            let qParent = node.parent?.simdWorldOrientation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            node.simdOrientation = simd_normalize(qParent.inverse * qDelta * qParent * node.simdOrientation)
        }
    }
}
