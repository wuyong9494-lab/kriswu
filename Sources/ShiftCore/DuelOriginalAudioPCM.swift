import Foundation

/// 100% original procedural martial-arts combat audio synthesizer (22.05 kHz mono Float32 PCM).
/// Generates crisp blade whooshes, metallic parry clangs, flesh/armor impacts, head-hit cracks,
/// critical thunder booms, judo throw slams, and hero Shadow/Light/Flame/Phase activation cues
/// with zero third-party or copyrighted audio files.
public enum DuelOriginalAudioPCM {
    public static let sampleRate: Int = 22_050

    public enum Cue: String, CaseIterable, Sendable {
        case bladeWhooshLight
        case bladeWhooshHeavy
        case kickWhoosh
        case hitLight
        case hitHeavy
        case headHit
        case criticalHit
        case blockClang
        case guardBreak
        case throwSlam
        case shadowActivate
        case lightForm
        case flameForm
        case midnightPhase
        // Per-hero weapon signatures layered over the generic impact body.
        case odachiSlice
        case axeCleave
        case greatswordChime
        case ninjatoTwinSlice
        // Bright rising "shing" played with the red unblockable startup glint.
        case unblockableWarn
        // Phase B stereo soundscape & authentic 4-hero Shadow Arena audio cues.
        case footstepStone
        case rollClothArmor
        case roundGong
        case koFinishBoom
        case shadowSubBass
        case vocalEffortLight
        case vocalHurt
        case emperorBeastClaw
        case legionChainRattle
        case monkeyStaffCrack
    }

    public static func samples(for cue: Cue) -> [Float] {
        switch cue {
        case .bladeWhooshLight:
            return synthesizeWhoosh(duration: 0.13, startFreq: 1900, endFreq: 680, gain: 0.34, seed: 101)
        case .bladeWhooshHeavy:
            return synthesizeWhoosh(duration: 0.23, startFreq: 1150, endFreq: 240, gain: 0.48, seed: 202)
        case .kickWhoosh:
            return synthesizeWhoosh(duration: 0.10, startFreq: 2500, endFreq: 860, gain: 0.30, seed: 303)
        case .hitLight:
            return synthesizeImpact(duration: 0.13, bodyStart: 165, bodyEnd: 46, bodyGain: 0.62,
                                    snapGain: 0.34, ringFreqs: [], ringGain: 0, seed: 404)
        case .hitHeavy:
            return synthesizeImpact(duration: 0.24, bodyStart: 128, bodyEnd: 32, bodyGain: 0.80,
                                    snapGain: 0.45, ringFreqs: [820, 1480], ringGain: 0.12, seed: 505)
        case .headHit:
            return synthesizeImpact(duration: 0.19, bodyStart: 190, bodyEnd: 54, bodyGain: 0.68,
                                    snapGain: 0.56, ringFreqs: [1180, 2140], ringGain: 0.22, seed: 606)
        case .criticalHit:
            return synthesizeCritical()
        case .blockClang:
            return synthesizeBlockClang()
        case .guardBreak:
            return synthesizeGuardBreak()
        case .throwSlam:
            return synthesizeThrowSlam()
        case .shadowActivate:
            return synthesizeShadowActivate()
        case .lightForm:
            return synthesizeLightForm()
        case .flameForm:
            return synthesizeFlameForm()
        case .midnightPhase:
            return synthesizeMidnightPhase()
        case .odachiSlice:
            return synthesizeOdachiSlice()
        case .axeCleave:
            return synthesizeAxeCleave()
        case .greatswordChime:
            return synthesizeGreatswordChime()
        case .ninjatoTwinSlice:
            return synthesizeNinjatoTwinSlice()
        case .unblockableWarn:
            return synthesizeUnblockableWarn()
        case .footstepStone:
            return synthesizeFootstepStone()
        case .rollClothArmor:
            return synthesizeRollClothArmor()
        case .roundGong:
            return synthesizeRoundGong()
        case .koFinishBoom:
            return synthesizeKoFinishBoom()
        case .shadowSubBass:
            return synthesizeShadowSubBass()
        case .vocalEffortLight:
            return synthesizeVocalFormant(duration: 0.14, pitchStart: 168, pitchEnd: 118, f1: 680, f2: 1240, seed: 61_001)
        case .vocalHurt:
            return synthesizeVocalFormant(duration: 0.19, pitchStart: 145, pitchEnd: 82, f1: 520, f2: 960, seed: 62_002)
        case .emperorBeastClaw:
            return synthesizeEmperorBeastClaw()
        case .legionChainRattle:
            return synthesizeLegionChainRattle()
        case .monkeyStaffCrack:
            return synthesizeMonkeyStaffCrack()
        }
    }

    private struct PRNG {
        var state: UInt64
        mutating func nextFloat() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let v = Int32(bitPattern: UInt32(truncatingIfNeeded: state >> 32))
            return Float(v) / Float(Int32.max)
        }
    }

    private static func synthesizeWhoosh(duration: Double, startFreq: Double, endFreq: Double,
                                         gain: Float, seed: UInt64) -> [Float] {
        let n = max(1, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        var lp: Double = 0
        var bp: Double = 0
        let sr = Double(sampleRate)
        for i in 0..<n {
            let t = Double(i) / Double(n)
            let env = sin(t * .pi) * pow(1.0 - t * 0.4, 1.4)
            let freq = startFreq + (endFreq - startFreq) * t
            let alpha = min(0.95, 2.0 * .pi * freq / sr)
            let noise = Double(rng.nextFloat())
            lp += alpha * (noise - lp)
            bp += (alpha * 0.55) * (lp - bp)
            let air = (lp - bp) * 2.2
            out[i] = Float(air * env) * gain
        }
        return clampPeak(out, limit: 0.85)
    }

    private static func synthesizeImpact(duration: Double, bodyStart: Double, bodyEnd: Double,
                                         bodyGain: Float, snapGain: Float,
                                         ringFreqs: [Double], ringGain: Float, seed: UInt64) -> [Float] {
        let n = max(1, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        let sr = Double(sampleRate)
        var phase: Double = 0
        var subPhase: Double = 0
        var lp: Double = 0
        var hpPrev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = Double(i) / Double(n)
            let freq = bodyEnd + (bodyStart - bodyEnd) * exp(-sec * 36.0)
            phase += 2.0 * .pi * freq / sr
            let bodyEnv = exp(-sec * 16.5)
            let body = tanh(sin(phase) * 1.45) * bodyEnv * Double(bodyGain)

            // Warm 52 Hz chest sub-thump layered beneath medium/heavy impacts for physical punch on phone speakers.
            let subFreq = 44.0 + 34.0 * exp(-sec * 24.0)
            subPhase += 2.0 * .pi * subFreq / sr
            let subPunch = sin(subPhase) * exp(-sec * 13.0) * Double(bodyGain) * 0.36

            let noise = Double(rng.nextFloat())
            lp += 0.32 * (noise - lp)
            let crispEdge = noise - hpPrev * 0.82
            hpPrev = noise
            let snapEnv = exp(-sec * 72.0)
            let armorCrunch = (crispEdge * 0.45 + lp * 0.55) * exp(-sec * 28.0) * Double(snapGain) * 0.42
            let snap = (noise * 0.55 + lp * 0.45) * snapEnv * Double(snapGain)

            var ring: Double = 0
            if !ringFreqs.isEmpty {
                let ringEnv = exp(-sec * 22.0)
                for (idx, f) in ringFreqs.enumerated() {
                    ring += sin(2.0 * .pi * f * sec) * (idx == 0 ? 1.0 : 0.72)
                }
                ring = (ring / Double(ringFreqs.count)) * ringEnv * Double(ringGain)
            }
            let attack = min(1.0, Double(i) / 30.0)
            let fadeOut = t > 0.84 ? (1.0 - t) / 0.16 : 1.0
            let mixed = tanh((body + subPunch + snap + armorCrunch + ring) * 1.15)
            out[i] = Float(mixed * attack * fadeOut)
        }
        return clampPeak(out, limit: 0.94)
    }

    private static func synthesizeCritical() -> [Float] {
        let duration = 0.36
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 7777)
        let sr = Double(sampleRate)
        var phase: Double = 0
        let modes: [(Double, Double)] = [(1640, 0.24), (2490, 0.18), (3710, 0.12), (5120, 0.08)]
        for i in 0..<n {
            let sec = Double(i) / sr
            let freq = 28.0 + 115.0 * exp(-sec * 16.0)
            phase += 2.0 * .pi * freq / sr
            let sub = tanh(sin(phase) * 2.0) * exp(-sec * 7.2) * 0.82
            let crack = Double(rng.nextFloat()) * exp(-sec * 44.0) * 0.58
            var metal = 0.0
            for (f, g) in modes {
                metal += sin(2.0 * .pi * f * sec) * g * exp(-sec * 12.5)
            }
            let env = min(1.0, Double(i) / 28.0) * (sec > 0.30 ? max(0, (duration - sec) / 0.06) : 1.0)
            out[i] = Float(tanh((sub + crack + metal) * 1.12) * env)
        }
        return clampPeak(out, limit: 0.96)
    }

    private static func synthesizeBlockClang() -> [Float] {
        let duration = 0.28
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 8888)
        let sr = Double(sampleRate)
        // 7-mode physical clamped-free Damascus steel bar resonance + initial edge-scrape transient + hilt thud.
        let modes: [(Double, Double, Double)] = [
            (1210, 0.24, 13.5),
            (1685, 0.32, 16.0),
            (2415, 0.28, 19.5),
            (3490, 0.22, 24.0),
            (4820, 0.16, 31.0),
            (6240, 0.10, 42.0),
            (7910, 0.06, 56.0)
        ]
        var thudPhase = 0.0
        var hp = 0.0, prevNoise = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.78 * (hp + nv - prevNoise)
            prevNoise = nv
            // Crisp metallic scrape transient on first 18ms
            let scrape = hp * exp(-sec * 130.0) * 0.56
            var modal = 0.0
            for (f, g, decay) in modes {
                let beat = 1.0 + 0.06 * sin(2.0 * .pi * 11.5 * sec)
                modal += sin(2.0 * .pi * f * sec) * g * exp(-sec * decay) * beat
            }
            let thudFreq = 52.0 + 118.0 * exp(-sec * 34.0)
            thudPhase += 2.0 * .pi * thudFreq / sr
            let thud = tanh(sin(thudPhase) * 1.65) * exp(-sec * 36.0) * 0.30
            let attack = min(1.0, Double(i) / 14.0)
            let tail = sec > 0.23 ? max(0.0, (duration - sec) / 0.05) : 1.0
            out[i] = Float(tanh((scrape + modal + thud) * 1.12) * attack * tail)
        }
        return clampPeak(out, limit: 0.92)
    }

    private static func synthesizeGuardBreak() -> [Float] {
        let duration = 0.30
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 9999)
        let sr = Double(sampleRate)
        var phase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let f = 420.0 * exp(-sec * 9.0) + 45.0
            phase += 2.0 * .pi * f / sr
            let boom = sin(phase) * exp(-sec * 10.0) * 0.65
            let shatter = (sin(2.0 * .pi * 2850.0 * sec) + sin(2.0 * .pi * 3920.0 * sec) * 0.7) * exp(-sec * 22.0) * 0.28
            let crunch = Double(rng.nextFloat()) * exp(-sec * 20.0) * 0.42
            out[i] = Float((boom + shatter + crunch) * min(1.0, Double(i) / 24.0))
        }
        return clampPeak(out, limit: 0.92)
    }

    private static func synthesizeThrowSlam() -> [Float] {
        let duration = 0.34
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 5511)
        let sr = Double(sampleRate)
        var phase = 0.0
        var lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let f = 26.0 + 78.0 * exp(-sec * 14.0)
            phase += 2.0 * .pi * f / sr
            let sub = tanh(sin(phase) * 2.2) * exp(-sec * 8.0) * 0.84
            let noise = Double(rng.nextFloat())
            lp += 0.16 * (noise - lp)
            let gravel = lp * exp(-sec * 16.0) * 0.65
            out[i] = Float((sub + gravel) * min(1.0, Double(i) / 40.0))
        }
        return clampPeak(out, limit: 0.95)
    }

    private static func synthesizeShadowActivate() -> [Float] {
        let duration = 0.52
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 1212)
        let sr = Double(sampleRate)
        var p1 = 0.0, p2 = 0.0, lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let f1 = 110.0 - 52.0 * t
            let f2 = 220.0 + 180.0 * sin(t * .pi)
            p1 += 2.0 * .pi * f1 / sr
            p2 += 2.0 * .pi * f2 / sr
            let bass = tanh(sin(p1) * 1.6) * 0.55
            let eerie = sin(p2) * 0.24 * sin(t * .pi)
            let nval = Double(rng.nextFloat())
            lp += 0.08 * (nval - lp)
            let env = sin(t * .pi) * pow(1.0 - t * 0.25, 1.2)
            out[i] = Float((bass + eerie + lp * 0.45) * env)
        }
        return clampPeak(out, limit: 0.90)
    }

    private static func synthesizeLightForm() -> [Float] {
        let duration = 0.48
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        let sr = Double(sampleRate)
        let chord: [(Double, Double)] = [(523.25, 0.28), (659.25, 0.24), (783.99, 0.24), (1046.5, 0.20)]
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            var s = 0.0
            for (f, g) in chord {
                s += sin(2.0 * .pi * f * sec) * g
            }
            let env = min(1.0, sec / 0.03) * exp(-sec * 5.2) * (t > 0.85 ? (1.0 - t) / 0.15 : 1.0)
            out[i] = Float(s * env)
        }
        return clampPeak(out, limit: 0.86)
    }

    private static func synthesizeFlameForm() -> [Float] {
        let duration = 0.44
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 4242)
        let sr = Double(sampleRate)
        var lp = 0.0
        var phase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let noise = Double(rng.nextFloat())
            let cutoff = 0.12 + 0.35 * sin(t * .pi)
            lp += cutoff * (noise - lp)
            phase += 2.0 * .pi * (95.0 - 45.0 * t) / sr
            let roar = lp * 1.45 + sin(phase) * 0.45
            let env = min(1.0, sec / 0.035) * exp(-sec * 4.5)
            out[i] = Float(roar * env)
        }
        return clampPeak(out, limit: 0.90)
    }

    private static func synthesizeMidnightPhase() -> [Float] {
        let duration = 0.26
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 9090)
        let sr = Double(sampleRate)
        var p = 0.0
        var lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let f = 920.0 - 540.0 * sin(t * .pi)
            p += 2.0 * .pi * f / sr
            let nv = Double(rng.nextFloat())
            lp += 0.22 * (nv - lp)
            let env = sin(t * .pi)
            out[i] = Float((sin(p) * 0.30 + (nv - lp) * 0.48) * env)
        }
        return clampPeak(out, limit: 0.82)
    }

    /// Wu Yong Odachi: long razor "shing" — bright steel partials with a fast hiss of a clean cut.
    private static func synthesizeOdachiSlice() -> [Float] {
        let duration = 0.26
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 11_011)
        let sr = Double(sampleRate)
        var hp: Double = 0, prev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let noise = Double(rng.nextFloat())
            hp = 0.82 * (hp + noise - prev)
            prev = noise
            let hiss = hp * exp(-sec * 30.0) * 0.42
            let s1 = sin(2.0 * .pi * 3150.0 * sec) * 0.20
            let s2 = sin(2.0 * .pi * 4720.0 * sec) * 0.13
            let s3 = sin(2.0 * .pi * 6380.0 * sec) * 0.08
            let steel = (s1 + s2 + s3) * exp(-sec * 11.0)
            let attack = min(1.0, Double(i) / 30.0)
            out[i] = Float((hiss + steel) * attack)
        }
        return clampPeak(out, limit: 0.80)
    }

    /// Liu Quanwei Great Axe: deep chopping thud with a woody crunch and low sub drop.
    private static func synthesizeAxeCleave() -> [Float] {
        let duration = 0.32
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 22_022)
        let sr = Double(sampleRate)
        var phase: Double = 0, lp: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let freq = 38.0 + 92.0 * exp(-sec * 22.0)
            phase += 2.0 * .pi * freq / sr
            let sub = tanh(sin(phase) * 2.4) * exp(-sec * 9.0) * 0.82
            let noise = Double(rng.nextFloat())
            lp += 0.18 * (noise - lp)
            let crunch = lp * exp(-sec * 26.0) * 1.1
            let wood = sin(2.0 * .pi * 310.0 * sec) * exp(-sec * 38.0) * 0.26
            let attack = min(1.0, Double(i) / 24.0)
            out[i] = Float((sub + crunch + wood) * attack)
        }
        return clampPeak(out, limit: 0.92)
    }

    /// Xu Xiao Crusader Greatsword: heavy metallic clang that blooms into a holy bell chime.
    private static func synthesizeGreatswordChime() -> [Float] {
        let duration = 0.48
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 33_033)
        let sr = Double(sampleRate)
        // Bell partials (inharmonic church-bell ratios over a 660 Hz strike tone).
        let bell: [(Double, Double, Double)] = [(660, 0.20, 5.5), (1320, 0.12, 7.0), (1584, 0.10, 8.0),
                                                (1980, 0.07, 10.0), (2640, 0.05, 13.0)]
        for i in 0..<n {
            let sec = Double(i) / sr
            let clank = Double(rng.nextFloat()) * exp(-sec * 70.0) * 0.40
            var chime = 0.0
            for (f, g, decay) in bell {
                chime += sin(2.0 * .pi * f * sec) * g * exp(-sec * decay)
            }
            let thud = sin(2.0 * .pi * 120.0 * sec) * exp(-sec * 30.0) * 0.30
            let attack = min(1.0, Double(i) / 26.0)
            let tail = sec > duration - 0.05 ? max(0, (duration - sec) / 0.05) : 1.0
            out[i] = Float((clank + chime + thud) * attack * tail)
        }
        return clampPeak(out, limit: 0.86)
    }

    /// Sun Deng Dual Ninjato: two rapid short slices ~55 ms apart (left then right blade).
    private static func synthesizeNinjatoTwinSlice() -> [Float] {
        let duration = 0.20
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 44_044)
        let sr = Double(sampleRate)
        let offsets: [(Double, Double, Double)] = [(0.0, 3900.0, 1.0), (0.055, 4400.0, 0.85)]
        var hp: Double = 0, prev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let noise = Double(rng.nextFloat())
            hp = 0.78 * (hp + noise - prev)
            prev = noise
            var sum = 0.0
            for (start, tone, gain) in offsets where sec >= start {
                let local = sec - start
                let env = exp(-local * 48.0) * min(1.0, local * sr / 18.0)
                sum += (hp * 0.40 + sin(2.0 * .pi * tone * local) * 0.16) * env * gain
            }
            out[i] = Float(sum)
        }
        return clampPeak(out, limit: 0.78)
    }

    /// Unblockable warning: a short rising glassy "shing" that cuts through combat noise.
    private static func synthesizeUnblockableWarn() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        let sr = Double(sampleRate)
        var phaseA: Double = 0, phaseB: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let fa = 1700.0 + 1500.0 * t
            let fb = fa * 1.5
            phaseA += 2.0 * .pi * fa / sr
            phaseB += 2.0 * .pi * fb / sr
            let env = min(1.0, Double(i) / 40.0) * (1.0 - t) * (1.0 - t)
            let tone = sin(phaseA) * 0.34 + sin(phaseB) * 0.18
            out[i] = Float(tone * env)
        }
        return clampPeak(out, limit: 0.70)
    }

    private static func synthesizeFootstepStone() -> [Float] {
        let duration = 0.095
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 51_051)
        let sr = Double(sampleRate)
        var lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            lp += 0.28 * (nv - lp)
            let grit = (nv - lp) * exp(-sec * 58.0) * 0.44
            let heel = sin(2.0 * .pi * (112.0 - 45.0 * sec / duration) * sec) * exp(-sec * 42.0) * 0.34
            out[i] = Float((grit + heel) * min(1.0, Double(i) / 14.0))
        }
        return clampPeak(out, limit: 0.55)
    }

    private static func synthesizeRollClothArmor() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 52_052)
        let sr = Double(sampleRate)
        var lp = 0.0, bp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            lp += 0.18 * (nv - lp)
            bp += 0.07 * (lp - bp)
            let rustle = (lp - bp) * 2.1 * sin(t * .pi) * 0.48
            let leather = sin(2.0 * .pi * 240.0 * sec) * exp(-abs(t - 0.45) * 16.0) * 0.18
            out[i] = Float(rustle + leather)
        }
        return clampPeak(out, limit: 0.62)
    }

    /// Deep bronze Eastern martial gong for Round Start & Fight announcement.
    private static func synthesizeRoundGong() -> [Float] {
        let duration = 0.92
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 53_053)
        let sr = Double(sampleRate)
        let partials: [(Double, Double, Double)] = [
            (146.83, 0.44, 2.4), (218.0, 0.28, 3.0), (293.66, 0.22, 3.8),
            (415.0, 0.16, 5.2), (612.0, 0.11, 7.5), (924.0, 0.07, 11.0)
        ]
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let mallet = Double(rng.nextFloat()) * exp(-sec * 65.0) * 0.34
            var bronze = 0.0
            for (f, g, dec) in partials {
                let shimmer = 1.0 + 0.08 * sin(2.0 * .pi * 4.5 * sec)
                bronze += sin(2.0 * .pi * f * sec) * g * exp(-sec * dec) * shimmer
            }
            let env = min(1.0, Double(i) / 40.0) * (t > 0.88 ? (1.0 - t) / 0.12 : 1.0)
            out[i] = Float((mallet + bronze) * env)
        }
        return clampPeak(out, limit: 0.90)
    }

    /// Dramatic KO finishing boom: deep sub-bass drop + resonant metallic gong tail.
    private static func synthesizeKoFinishBoom() -> [Float] {
        let duration = 0.78
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 54_054)
        let sr = Double(sampleRate)
        var phase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let f = 29.0 + 96.0 * exp(-sec * 10.0)
            phase += 2.0 * .pi * f / sr
            let sub = tanh(sin(phase) * 2.1) * exp(-sec * 4.2) * 0.76
            let crack = Double(rng.nextFloat()) * exp(-sec * 36.0) * 0.45
            let ring = (sin(2.0 * .pi * 196.0 * sec) * 0.20 + sin(2.0 * .pi * 311.0 * sec) * 0.14) * exp(-sec * 3.8)
            let tail = t > 0.88 ? (1.0 - t) / 0.12 : 1.0
            out[i] = Float((sub + crack + ring) * min(1.0, Double(i) / 28.0) * tail)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Deep Shadow World sub-bass pressure drop.
    private static func synthesizeShadowSubBass() -> [Float] {
        let duration = 0.62
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        let sr = Double(sampleRate)
        var p1 = 0.0, p2 = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let f1 = 68.0 - 30.0 * t
            let f2 = 136.0 - 44.0 * t
            p1 += 2.0 * .pi * f1 / sr
            p2 += 2.0 * .pi * f2 / sr
            let env = sin(t * .pi) * pow(1.0 - t * 0.2, 1.3)
            out[i] = Float((tanh(sin(p1) * 1.8) * 0.65 + sin(p2) * 0.22) * env)
        }
        return clampPeak(out, limit: 0.88)
    }

    /// Original synthesized martial-arts vocal formant effort / hurt exhale (zero recorded speech).
    /// Uses a bandlimited glottal pulse + aspirated breath noise routed through 3 parallel 2nd-order
    /// vocal-tract resonant formant filters (F1, F2, F3) for organic, non-robotic martial efforts.
    private static func synthesizeVocalFormant(duration: Double, pitchStart: Double, pitchEnd: Double,
                                               f1: Double, f2: Double, seed: UInt64) -> [Float] {
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        let sr = Double(sampleRate)
        let f3 = 2580.0

        func biquadCoeffs(freq: Double, bw: Double) -> (a1: Double, a2: Double, gain: Double) {
            let r = exp(-.pi * bw / sr)
            let cosW = cos(2.0 * .pi * freq / sr)
            return (-2.0 * r * cosW, r * r, (1.0 - r * r) * 0.5)
        }
        let c1 = biquadCoeffs(freq: f1, bw: 95.0)
        let c2 = biquadCoeffs(freq: f2, bw: 130.0)
        let c3 = biquadCoeffs(freq: f3, bw: 190.0)

        var y1a = 0.0, y1b = 0.0
        var y2a = 0.0, y2b = 0.0
        var y3a = 0.0, y3b = 0.0
        var glottalPhase = 0.0

        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let pitch = pitchStart + (pitchEnd - pitchStart) * pow(t, 0.75)
            glottalPhase += pitch / sr
            if glottalPhase >= 1.0 { glottalPhase -= 1.0 }
            // Rosenberg / LF-inspired asymmetric glottal wave (rich lower harmonics, natural rolloff)
            let g = glottalPhase < 0.42
                ? 0.5 * (1.0 - cos(.pi * glottalPhase / 0.42))
                : (glottalPhase < 0.58 ? cos(.pi * (glottalPhase - 0.42) / 0.32) : 0.0)
            let breath = Double(rng.nextFloat()) * (0.28 + 0.16 * (1.0 - t))
            let exc = (g - 0.32) * 1.15 + breath * 0.45

            let o1 = c1.gain * exc - c1.a1 * y1a - c1.a2 * y1b
            y1b = y1a; y1a = o1
            let o2 = c2.gain * exc - c2.a1 * y2a - c2.a2 * y2b
            y2b = y2a; y2a = o2
            let o3 = c3.gain * exc - c3.a1 * y3a - c3.a2 * y3b
            y3b = y3a; y3a = o3

            let vocal = o1 * 1.10 + o2 * 0.72 + o3 * 0.34
            let env = min(1.0, t / 0.10) * pow(max(0.0, 1.0 - t), 1.35)
            out[i] = Float(tanh(vocal * 1.65) * env)
        }
        return clampPeak(out, limit: 0.74)
    }

    /// Liu Quanwei (Emperor / Shadow Beast): feral shadow-claw rend with dual slash hiss & low growl.
    private static func synthesizeEmperorBeastClaw() -> [Float] {
        let duration = 0.24
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 55_055)
        let sr = Double(sampleRate)
        var phase = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.80 * (hp + nv - prev)
            prev = nv
            let rend1 = hp * exp(-sec * 34.0) * 0.58
            let rend2 = sec > 0.045 ? hp * exp(-(sec - 0.045) * 40.0) * 0.46 : 0.0
            let f = 130.0 - 65.0 * (sec / duration)
            phase += 2.0 * .pi * f / sr
            let growl = tanh(sin(phase) * 2.2) * exp(-sec * 11.0) * 0.48
            out[i] = Float((rend1 + rend2 + growl) * min(1.0, Double(i) / 18.0))
        }
        return clampPeak(out, limit: 0.88)
    }

    /// Xu Xiao (Legion King): rattling dark-iron chain links + taut metallic yank.
    private static func synthesizeLegionChainRattle() -> [Float] {
        let duration = 0.30
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 56_056)
        let sr = Double(sampleRate)
        let clinks: [(Double, Double)] = [(0.0, 2450), (0.048, 3120), (0.095, 2780), (0.145, 3490), (0.195, 2240)]
        for i in 0..<n {
            let sec = Double(i) / sr
            var sum = 0.0
            for (start, freq) in clinks where sec >= start {
                let dt = sec - start
                let env = exp(-dt * 54.0)
                sum += (sin(2.0 * .pi * freq * dt) * 0.30 + sin(2.0 * .pi * freq * 1.41 * dt) * 0.18 +
                        Double(rng.nextFloat()) * 0.24) * env
            }
            out[i] = Float(sum * min(1.0, Double(i) / 16.0))
        }
        return clampPeak(out, limit: 0.84)
    }

    /// Sun Deng (Monkey King): resonant hardwood Jingu Staff crack + imperial bronze ring.
    private static func synthesizeMonkeyStaffCrack() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 57_057)
        let sr = Double(sampleRate)
        for i in 0..<n {
            let sec = Double(i) / sr
            let wood = (sin(2.0 * .pi * 430.0 * sec) * 0.44 + sin(2.0 * .pi * 890.0 * sec) * 0.28) * exp(-sec * 32.0)
            let goldCap = (sin(2.0 * .pi * 1760.0 * sec) * 0.22 + sin(2.0 * .pi * 2640.0 * sec) * 0.14) * exp(-sec * 16.0)
            let snap = Double(rng.nextFloat()) * exp(-sec * 75.0) * 0.48
            out[i] = Float((wood + goldCap + snap) * min(1.0, Double(i) / 16.0))
        }
        return clampPeak(out, limit: 0.88)
    }

    private static func clampPeak(_ samples: [Float], limit: Float) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > limit, peak > 0 else { return samples }
        let scale = limit / peak
        return samples.map { $0 * scale }
    }
}
