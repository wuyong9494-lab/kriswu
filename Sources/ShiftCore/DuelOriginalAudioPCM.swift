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
        var lpLow: Double = 0
        var lpMid: Double = 0
        var lpCrack: Double = 0
        var hpPrev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = Double(i) / Double(n)
            // Deep damped leather/chest kinetic punch (no high sine pitch drop!)
            let clampedStart = min(bodyStart, 118.0)
            let clampedEnd = min(bodyEnd, 38.0)
            let freq = clampedEnd + (clampedStart - clampedEnd) * exp(-sec * 44.0)
            phase += 2.0 * .pi * freq / sr
            let body = tanh(sin(phase) * 1.85) * exp(-sec * 18.0) * Double(bodyGain) * 0.92

            // Sub-chest air thump (36-64 Hz) for physical weight on phone speakers
            let subFreq = 36.0 + 28.0 * exp(-sec * 26.0)
            subPhase += 2.0 * .pi * subFreq / sr
            let subPunch = tanh(sin(subPhase) * 1.5) * exp(-sec * 14.0) * Double(bodyGain) * 0.48

            // Layered broadband flesh/leather slap + dry armor crunch (double-tap micro-reflection at 9ms)
            let nv = Double(rng.nextFloat())
            lpLow += 0.14 * (nv - lpLow)
            lpMid += 0.34 * (nv - lpMid)
            lpCrack += 0.62 * (nv - lpCrack)
            let midBand = lpMid - lpLow
            let highEdge = (nv - hpPrev * 0.78) * 0.55
            hpPrev = nv

            let slap1 = (midBand * 1.45 + highEdge * 0.65) * exp(-sec * 82.0) * Double(snapGain) * 1.15
            let slap2 = sec > 0.009 ? (midBand * 0.95 + lpCrack * 0.45) * exp(-(sec - 0.009) * 52.0) * Double(snapGain) * 0.62 : 0.0
            let clothCrunch = lpLow * 1.6 * exp(-sec * 24.0) * Double(snapGain) * 0.44

            // Subtle gritty metallic texture (noise-modulated, ultra-fast decay — NEVER pure ringing sine tones!)
            var grit: Double = 0
            if !ringFreqs.isEmpty && ringGain > 0 {
                let gritEnv = exp(-sec * 64.0)
                let noiseMod = 0.55 + 0.95 * abs(nv)
                for (idx, f) in ringFreqs.enumerated() {
                    grit += sin(2.0 * .pi * (f * 0.82) * sec + nv * 1.6) * (idx == 0 ? 0.55 : 0.35)
                }
                grit = (grit / Double(ringFreqs.count)) * gritEnv * noiseMod * Double(ringGain) * 0.45
            }
            let attack = min(1.0, Double(i) / 14.0)
            let fadeOut = t > 0.80 ? (1.0 - t) / 0.20 : 1.0
            let mixed = tanh((body + subPunch + slap1 + slap2 + clothCrunch + grit) * 1.24)
            out[i] = Float(mixed * attack * fadeOut)
        }
        return clampPeak(out, limit: 0.95)
    }

    private static func synthesizeCritical() -> [Float] {
        let duration = 0.34
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 7777)
        let sr = Double(sampleRate)
        var phase: Double = 0
        var lp: Double = 0, hp: Double = 0, prevN: Double = 0
        // Fast-decaying chaotic steel/bone impact clusters (zero singing bell tone!)
        let modes: [(Double, Double, Double)] = [
            (740, 0.14, 34.0), (1290, 0.12, 42.0), (2180, 0.10, 54.0), (3410, 0.07, 68.0)
        ]
        for i in 0..<n {
            let sec = Double(i) / sr
            let freq = 26.0 + 96.0 * exp(-sec * 18.0)
            phase += 2.0 * .pi * freq / sr
            let sub = tanh(sin(phase) * 2.2) * exp(-sec * 7.8) * 0.88
            let nv = Double(rng.nextFloat())
            lp += 0.22 * (nv - lp)
            hp = 0.72 * (hp + nv - prevN)
            prevN = nv
            let boneCrack = (hp * 0.75 + lp * 0.65) * exp(-sec * 52.0) * 0.82
            let rumble = lp * exp(-sec * 14.0) * 0.56
            var metal = 0.0
            for (f, g, dec) in modes {
                metal += sin(2.0 * .pi * f * sec + nv * 1.2) * g * exp(-sec * dec)
            }
            let env = min(1.0, Double(i) / 14.0) * (sec > 0.28 ? max(0, (duration - sec) / 0.06) : 1.0)
            out[i] = Float(tanh((sub + boneCrack + rumble + metal) * 1.22) * env)
        }
        return clampPeak(out, limit: 0.96)
    }

    private static func synthesizeBlockClang() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 8888)
        let sr = Double(sampleRate)
        // Dry, gritty cold-steel edge clash: 75% chaotic metallic scrape + heavy hilt impact + ultra-fast damped iron modes (zero toy bell!)
        let modes: [(Double, Double, Double)] = [
            (945, 0.16, 36.0),
            (1430, 0.20, 42.0),
            (2075, 0.18, 48.0),
            (2890, 0.14, 58.0),
            (3910, 0.10, 68.0),
            (5340, 0.07, 82.0)
        ]
        var thudPhase = 0.0
        var hp = 0.0, lp = 0.0, prevNoise = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.82 * (hp + nv - prevNoise)
            lp += 0.28 * (nv - lp)
            prevNoise = nv
            // Razor steel-on-steel collision scrape + micro second-bounce at 16ms
            let scrape1 = hp * exp(-sec * 95.0) * 0.88
            let scrape2 = sec > 0.016 ? (hp * 0.72 + lp * 0.38) * exp(-(sec - 0.016) * 62.0) * 0.56 : 0.0
            var modal = 0.0
            for (f, g, decay) in modes {
                let jitter = nv * 0.95
                modal += sin(2.0 * .pi * f * sec + jitter) * g * exp(-sec * decay)
            }
            let thudFreq = 48.0 + 96.0 * exp(-sec * 42.0)
            thudPhase += 2.0 * .pi * thudFreq / sr
            let hiltKnock = tanh(sin(thudPhase) * 1.9) * exp(-sec * 40.0) * 0.46
            let attack = min(1.0, Double(i) / 10.0)
            let tail = sec > 0.18 ? max(0.0, (duration - sec) / 0.04) : 1.0
            out[i] = Float(tanh((scrape1 + scrape2 + modal + hiltKnock) * 1.20) * attack * tail)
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
        var lp = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let f = 140.0 * exp(-sec * 13.0) + 34.0
            phase += 2.0 * .pi * f / sr
            let boom = tanh(sin(phase) * 2.1) * exp(-sec * 10.5) * 0.78
            let nv = Double(rng.nextFloat())
            lp += 0.20 * (nv - lp)
            hp = 0.78 * (hp + nv - prev)
            prev = nv
            let shieldCrack = (hp * 0.85 + lp * 0.75) * exp(-sec * 24.0) * 0.68
            let rubble = lp * exp(-sec * 12.0) * 0.46
            out[i] = Float(tanh((boom + shieldCrack + rubble) * 1.18) * min(1.0, Double(i) / 14.0))
        }
        return clampPeak(out, limit: 0.94)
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

    /// Liu Quanwei (Emperor / Shadow Beast): triple staggered tearing leather/flesh claw rips + guttural sub-snarl (zero synth sweep).
    private static func synthesizeEmperorBeastClaw() -> [Float] {
        let duration = 0.24
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 55_055)
        let sr = Double(sampleRate)
        var lpLow = 0.0, lpMid = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            lpLow += 0.08 * (nv - lpLow)
            lpMid += 0.36 * (nv - lpMid)
            hp = 0.78 * (hp + nv - prev)
            prev = nv
            let tearBand = (lpMid - lpLow) * 1.45 + hp * 0.75
            let rip1 = tearBand * exp(-sec * 56.0) * 0.84
            let rip2 = sec > 0.028 ? tearBand * exp(-(sec - 0.028) * 62.0) * 0.72 : 0.0
            let rip3 = sec > 0.056 ? tearBand * exp(-(sec - 0.056) * 54.0) * 0.56 : 0.0
            let snarl = tanh(lpLow * 4.2) * exp(-sec * 14.0) * 0.52
            out[i] = Float(tanh((rip1 + rip2 + rip3 + snarl) * 1.24) * min(1.0, Double(i) / 12.0))
        }
        return clampPeak(out, limit: 0.90)
    }

    /// Xu Xiao (Legion King): heavy dry iron chain-link clanks + dull steel scrape (zero bright bells).
    private static func synthesizeLegionChainRattle() -> [Float] {
        let duration = 0.28
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 56_056)
        let sr = Double(sampleRate)
        let clinks: [(Double, Double)] = [(0.0, 1180), (0.044, 1520), (0.092, 1340), (0.140, 1680), (0.188, 1090)]
        var hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.76 * (hp + nv - prev)
            prev = nv
            var sum = 0.0
            for (start, freq) in clinks where sec >= start {
                let dt = sec - start
                let env = exp(-dt * 86.0)
                sum += (hp * 0.55 + sin(2.0 * .pi * freq * dt + nv * 1.4) * 0.20 + nv * 0.25) * env
            }
            out[i] = Float(tanh(sum * 1.35) * min(1.0, Double(i) / 12.0))
        }
        return clampPeak(out, limit: 0.86)
    }

    /// Sun Deng (Monkey King): dry heavy oak/iron-shod hardwood staff crack + ground thud (ZERO xylophone sine chimes!).
    private static func synthesizeMonkeyStaffCrack() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 57_057)
        let sr = Double(sampleRate)
        var thudPhase = 0.0
        var lpLow = 0.0, lpWood = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            lpLow += 0.10 * (nv - lpLow)
            lpWood += 0.26 * (nv - lpWood)
            hp = 0.72 * (hp + nv - prev)
            prev = nv
            // Dense hardwood impact crack (broadband woody band 220-680Hz + dry high-snap decaying in 18ms)
            let woodBody = (lpWood - lpLow) * 2.1 * exp(-sec * 42.0)
            let woodSnap = hp * 0.88 * exp(-sec * 95.0)
            let doubleTap = sec > 0.011 ? (lpWood - lpLow) * 1.15 * exp(-(sec - 0.011) * 58.0) : 0.0
            // Heavy iron-ferrule staff thump (50-108Hz)
            let thudFreq = 46.0 + 62.0 * exp(-sec * 38.0)
            thudPhase += 2.0 * .pi * thudFreq / sr
            let thud = tanh(sin(thudPhase) * 2.0) * exp(-sec * 22.0) * 0.68
            out[i] = Float(tanh((woodBody + woodSnap + doubleTap + thud) * 1.28) * min(1.0, Double(i) / 10.0))
        }
        return clampPeak(out, limit: 0.92)
    }

    private static func clampPeak(_ samples: [Float], limit: Float) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > limit, peak > 0 else { return samples }
        let scale = limit / peak
        return samples.map { $0 * scale }
    }
}
