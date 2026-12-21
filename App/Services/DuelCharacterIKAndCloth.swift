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

    /// Leave enough room for both knees even in a wide or already low stance.
    /// Measure on the freshly sampled pose before lowering the common root.
    func supportedDrop(requested: Float, groundY: Float) -> Float {
        guard chains.count == 2, requested > 0 else { return 0 }
        var drop = requested
        for chain in chains {
            let hip = chain.hip.simdWorldPosition
            let knee = chain.knee.simdWorldPosition
            let ankle = chain.ankle.simdWorldPosition
            let length = simd_distance(hip, knee) + simd_distance(knee, ankle)
            let correction = groundY - chain.soleMarker.simdWorldPosition.y
            guard length.isFinite, length > 0.3, correction.isFinite, abs(correction) < 0.11 else { return 0 }
            drop = min(drop, hip.y - ankle.y - correction - 0.48 * length)
        }
        return max(0, drop)
    }

    /// Transport each leg's authored bend plane to the new hip-to-ankle axis.
    /// The two boots can point in different directions even when facing right.
    func solveGroundContact(groundY: Float = 0.002, facingSign: Float, blendWeight: Float = 1.0,
                            crouchDrop: Float = 0) {
        guard blendWeight > 0.01 else { return }
        for chain in chains {
            let soleY = chain.soleMarker.simdWorldPosition.y
            let error = groundY - soleY
            guard error.isFinite, abs(error) > 0.0005,
                  error > -0.11, error < 0.14 + crouchDrop else { continue }

            let hip = chain.hip.simdWorldPosition
            let knee = chain.knee.simdWorldPosition
            let ankle = chain.ankle.simdWorldPosition
            let upper = knee - hip
            let lower = ankle - knee
            let a = simd_length(upper)
            let b = simd_length(lower)
            let current = ankle - hip
            guard a > 0.15, b > 0.15, simd_length_squared(current) > 0.04 else { continue }

            var target = current
            target.y += error * min(1, blendWeight)
            let distance = simd_length(target)
            guard distance.isFinite, distance > 0.10 else { continue }
            let axis = target / distance
            let originalAxis = simd_normalize(current)
            let transport = simd_quatf(from: originalAxis, to: axis)
            var pole = transport.act(upper - originalAxis * simd_dot(upper, originalAxis))
            if simd_length_squared(pole) < 0.000025 {
                // Only a straight leg has no measurable knee pole.
                let forward = SIMD3<Float>(facingSign >= 0 ? 1 : -1, 0, 0)
                pole = forward - axis * simd_dot(forward, axis)
            }
            guard simd_length_squared(pole) > 0.000001 else { continue }

            let reach = min((a + b) * 0.9998, max(abs(a - b) + 0.01, (a + b) * 0.43, distance))
            let along = (a * a - b * b + reach * reach) / (2 * reach)
            let out = sqrt(max(0, a * a - along * along))
            let newUpper = axis * along + simd_normalize(pole) * out
            let newLower = axis * reach - newUpper
            let hipSwing = simd_quatf(from: upper / a, to: simd_normalize(newUpper))
            let kneeSwing = simd_quatf(from: hipSwing.act(lower / b), to: simd_normalize(newLower))
            guard hipSwing.angle < 0.90, kneeSwing.angle < 1.45 else { continue }
            let originalFoot = chain.ankle.simdWorldOrientation
            Self.setWorldOrientation(hipSwing * chain.hip.simdWorldOrientation, on: chain.hip)
            Self.setWorldOrientation(kneeSwing * chain.knee.simdWorldOrientation, on: chain.knee)
            Self.setWorldOrientation(originalFoot, on: chain.ankle)
        }
    }

    private static func setWorldOrientation(_ value: simd_quatf, on node: SCNNode) {
        guard let parent = node.parent else { return }
        node.simdOrientation = simd_normalize(parent.simdWorldOrientation.inverse * value)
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
