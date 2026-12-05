import Foundation

/// 100% original procedural martial-arts combat audio synthesizer (44.1 kHz mono Float32 PCM).
/// Generates crisp blade whooshes, metallic parry clangs, Sekiro-grade perfect-parry steel rings,
/// blade-clash metallic grinds, predatory beast roars, flesh/armor impacts, head-hit cracks,
/// critical thunder booms, judo throw slams, and hero Shadow/Light/Flame/Phase activation cues
/// with zero third-party or copyrighted audio files.
public enum DuelOriginalAudioPCM {
    public static let sampleRate: Int = 44_100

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
        // SF4 signature combat acoustics (44.1 kHz studio crispness).
        case perfectParryRing
        case bladeClashGrind
        case beastRoar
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
        case .perfectParryRing:
            return synthesizePerfectParryRing()
        case .bladeClashGrind:
            return synthesizeBladeClashGrind()
        case .beastRoar:
            return synthesizeBeastRoar()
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

    /// Shadow World activation: deep dark bronze temple gong + O-Daiko sub-thump + wind pressure rush (zero sci-fi sweep).
    private static func synthesizeShadowActivate() -> [Float] {
        let duration = 0.62
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 1212)
        let sr = Double(sampleRate)
        var drumPhase = 0.0, lp = 0.0, bp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            lp += 0.09 * (nv - lp)
            bp += 0.03 * (lp - bp)
            let wind = (lp - bp) * 2.2 * sin(t * .pi) * 0.62
            let fDrum = 42.0 + 36.0 * exp(-sec * 18.0)
            drumPhase += 2.0 * .pi * fDrum / sr
            let drum = tanh(sin(drumPhase) * 1.9) * exp(-sec * 5.2) * 0.72
            let gong = sin(2.0 * .pi * 132.0 * sec) * 0.26 * exp(-sec * 3.2)
                + sin(2.0 * .pi * 209.0 * sec) * 0.17 * exp(-sec * 4.5)
                + sin(2.0 * .pi * 348.0 * sec) * 0.10 * exp(-sec * 6.5)
            let tail = sec > duration - 0.08 ? max(0.0, (duration - sec) / 0.08) : 1.0
            let env = min(1.0, Double(i) / 35.0) * tail
            out[i] = Float(tanh((drum + gong + wind) * 1.15) * env)
        }
        return clampPeak(out, limit: 0.88)
    }

    /// Light Form: resonant cast-bronze temple singing bowl + crisp wind shimmer (zero cheesy organ chord).
    private static func synthesizeLightForm() -> [Float] {
        let duration = 0.56
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 3131)
        let sr = Double(sampleRate)
        let partials: [(Double, Double, Double)] = [
            (293.66, 0.34, 3.2), (589.5, 0.22, 4.4), (812.0, 0.14, 5.8), (1186.0, 0.08, 7.6)
        ]
        var lp = 0.0, bp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            lp += 0.22 * (nv - lp)
            bp += 0.08 * (lp - bp)
            let mallet = lp * exp(-sec * 48.0) * 0.36
            let shimmer = (lp - bp) * 1.1 * sin(t * .pi) * 0.24
            var bowl = 0.0
            for (f, g, dec) in partials {
                bowl += sin(2.0 * .pi * f * sec) * g * exp(-sec * dec)
            }
            let env = min(1.0, Double(i) / 36.0) * (t > 0.85 ? (1.0 - t) / 0.15 : 1.0)
            out[i] = Float(tanh((bowl + mallet + shimmer) * 1.15) * env)
        }
        return clampPeak(out, limit: 0.84)
    }

    /// Flame Form: dry roaring fire ignition whoosh + low air blast (zero pitch-sweeping synth).
    private static func synthesizeFlameForm() -> [Float] {
        let duration = 0.44
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 4242)
        let sr = Double(sampleRate)
        var lpLow = 0.0, lpMid = 0.0, bp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let noise = Double(rng.nextFloat())
            lpLow += 0.07 * (noise - lpLow)
            let cutoff = 0.14 + 0.26 * sin(t * .pi)
            lpMid += cutoff * (noise - lpMid)
            bp += 0.04 * (lpMid - bp)
            let crackle = (noise - lpMid) * exp(-sec * 24.0) * 0.42
            let roar = (lpMid - bp) * 1.65 + lpLow * 1.95 + crackle
            let env = min(1.0, sec / 0.03) * exp(-sec * 4.4)
            out[i] = Float(tanh(roar * 1.1) * env)
        }
        return clampPeak(out, limit: 0.88)
    }

    /// Midnight Shadow Shift: pure crisp silk-cloak & air vanish whoosh (zero sci-fi whistle).
    private static func synthesizeMidnightPhase() -> [Float] {
        let duration = 0.24
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 9090)
        let sr = Double(sampleRate)
        var lp = 0.0, bp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            let alpha = 0.14 + 0.34 * (1.0 - t)
            lp += alpha * (nv - lp)
            bp += (alpha * 0.45) * (lp - bp)
            let silk = (lp - bp) * 2.4 * sin(t * .pi)
            let env = min(1.0, Double(i) / 20.0) * (1.0 - t * 0.2)
            out[i] = Float(tanh(silk * 1.2) * env)
        }
        return clampPeak(out, limit: 0.78)
    }

    /// Wu Yong Odachi: dry razor katana cut — heavy filtered steel air-shear + gritty damped iron edge.
    private static func synthesizeOdachiSlice() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 11_011)
        let sr = Double(sampleRate)
        var hp: Double = 0, lp: Double = 0, prev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let noise = Double(rng.nextFloat())
            hp = 0.80 * (hp + noise - prev)
            lp += 0.24 * (noise - lp)
            prev = noise
            let cutAir = (hp * 0.76 + lp * 0.42) * exp(-sec * 34.0)
            let edge = (sin(2.0 * .pi * 2380.0 * sec + noise * 1.8) * 0.14
                + sin(2.0 * .pi * 3720.0 * sec + noise * 2.1) * 0.09) * exp(-sec * 44.0)
            let attack = min(1.0, Double(i) / 16.0)
            out[i] = Float(tanh((cutAir + edge) * 1.25) * attack)
        }
        return clampPeak(out, limit: 0.80)
    }

    /// Liu Quanwei Great Axe / Cleave: deep chopping thud with dry crunch and low sub drop.
    private static func synthesizeAxeCleave() -> [Float] {
        let duration = 0.28
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 22_022)
        let sr = Double(sampleRate)
        var phase: Double = 0, lp: Double = 0, hp: Double = 0, prev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let freq = 36.0 + 72.0 * exp(-sec * 24.0)
            phase += 2.0 * .pi * freq / sr
            let sub = tanh(sin(phase) * 2.2) * exp(-sec * 11.0) * 0.82
            let noise = Double(rng.nextFloat())
            lp += 0.18 * (noise - lp)
            hp = 0.74 * (hp + noise - prev)
            prev = noise
            let crunch = (lp * 1.1 + hp * 0.52) * exp(-sec * 30.0)
            let attack = min(1.0, Double(i) / 18.0)
            out[i] = Float(tanh((sub + crunch) * 1.15) * attack)
        }
        return clampPeak(out, limit: 0.90)
    }

    /// Xu Xiao Legion Greatsword: heavy dry iron broadblade impact + gritty low steel resonance (zero church bell).
    private static func synthesizeGreatswordChime() -> [Float] {
        let duration = 0.30
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 33_033)
        let sr = Double(sampleRate)
        let ironModes: [(Double, Double, Double)] = [
            (610, 0.14, 24.0), (1040, 0.12, 32.0), (1790, 0.09, 44.0)
        ]
        var thudPhase = 0.0, lp = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            lp += 0.20 * (nv - lp)
            hp = 0.78 * (hp + nv - prev)
            prev = nv
            let clank = (hp * 0.74 + lp * 0.56) * exp(-sec * 42.0)
            var iron = 0.0
            for (f, g, decay) in ironModes {
                iron += sin(2.0 * .pi * f * sec + nv * 1.4) * g * exp(-sec * decay)
            }
            thudPhase += 2.0 * .pi * (44.0 + 58.0 * exp(-sec * 32.0)) / sr
            let thud = tanh(sin(thudPhase) * 1.9) * exp(-sec * 18.0) * 0.62
            let attack = min(1.0, Double(i) / 14.0)
            let tail = sec > duration - 0.04 ? max(0, (duration - sec) / 0.04) : 1.0
            out[i] = Float(tanh((clank + iron + thud) * 1.2) * attack * tail)
        }
        return clampPeak(out, limit: 0.86)
    }

    /// Dual blade twin cut: two dry sharp steel air-slices 55ms apart (zero pure high beep).
    private static func synthesizeNinjatoTwinSlice() -> [Float] {
        let duration = 0.20
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 44_044)
        let sr = Double(sampleRate)
        let offsets: [(Double, Double)] = [(0.0, 1.0), (0.055, 0.85)]
        var hp: Double = 0, lp: Double = 0, prev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let noise = Double(rng.nextFloat())
            hp = 0.78 * (hp + noise - prev)
            lp += 0.26 * (noise - lp)
            prev = noise
            var sum = 0.0
            for (start, gain) in offsets where sec >= start {
                let local = sec - start
                let env = exp(-local * 52.0) * min(1.0, local * sr / 14.0)
                sum += (hp * 0.72 + lp * 0.36) * env * gain
            }
            out[i] = Float(tanh(sum * 1.35))
        }
        return clampPeak(out, limit: 0.78)
    }

    /// Unblockable warning: dry forged-steel katana unsheathing scrape ("shiiing!") — ZERO rising cartoon laser!
    private static func synthesizeUnblockableWarn() -> [Float] {
        let duration = 0.24
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 49_049)
        let sr = Double(sampleRate)
        var hp: Double = 0, prev: Double = 0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            hp = 0.86 * (hp + nv - prev)
            prev = nv
            let mod = 0.55 + 0.90 * abs(hp)
            let steel = (sin(2.0 * .pi * 2640.0 * sec + nv * 1.5) * 0.22
                + sin(2.0 * .pi * 4120.0 * sec + nv * 1.8) * 0.16
                + sin(2.0 * .pi * 5890.0 * sec + nv * 2.0) * 0.10) * mod
            let scrape = hp * 0.72 * sin(t * .pi)
            let env = min(1.0, Double(i) / 45.0) * pow(max(0.0, 1.0 - t), 1.35)
            out[i] = Float(tanh((scrape + steel * env) * 1.2) * env)
        }
        return clampPeak(out, limit: 0.72)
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
            let heel = lp * exp(-sec * 42.0) * 0.72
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
            let rustle = (lp - bp) * 2.2 * sin(t * .pi) * 0.54
            let leather = lp * exp(-abs(t - 0.45) * 16.0) * 0.34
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
        var lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            lp += 0.18 * (nv - lp)
            let mallet = lp * exp(-sec * 52.0) * 0.42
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

    /// Dramatic KO finishing boom: deep O-Daiko sub-impact + resonant bronze gong tail.
    private static func synthesizeKoFinishBoom() -> [Float] {
        let duration = 0.78
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 54_054)
        let sr = Double(sampleRate)
        var phase = 0.0, lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let f = 29.0 + 82.0 * exp(-sec * 12.0)
            phase += 2.0 * .pi * f / sr
            let sub = tanh(sin(phase) * 2.1) * exp(-sec * 4.4) * 0.78
            let nv = Double(rng.nextFloat())
            lp += 0.22 * (nv - lp)
            let crack = (nv * 0.5 + lp * 0.7) * exp(-sec * 36.0) * 0.48
            let ring = (sin(2.0 * .pi * 146.83 * sec) * 0.22 + sin(2.0 * .pi * 224.0 * sec) * 0.14) * exp(-sec * 3.8)
            let tail = t > 0.88 ? (1.0 - t) / 0.12 : 1.0
            out[i] = Float((sub + crack + ring) * min(1.0, Double(i) / 28.0) * tail)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Deep O-Daiko sub-bass atmospheric drop (organic drum skin decay, zero electronic synth).
    private static func synthesizeShadowSubBass() -> [Float] {
        let duration = 0.56
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 58_058)
        let sr = Double(sampleRate)
        var p1 = 0.0, lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let f1 = 44.0 + 28.0 * exp(-sec * 18.0)
            p1 += 2.0 * .pi * f1 / sr
            let nv = Double(rng.nextFloat())
            lp += 0.08 * (nv - lp)
            let env = min(1.0, Double(i) / 36.0) * pow(max(0.0, 1.0 - t), 1.45)
            out[i] = Float(tanh((sin(p1) * 1.45 + lp * 1.4) * 1.15) * env)
        }
        return clampPeak(out, limit: 0.84)
    }

    /// Natural aspirated martial-arts breath exhalation (organic filtered breath + chest air resonance,
    /// replacing buzzy synthetic glottal oscillators so efforts and hurt impacts never sound robotic).
    private static func synthesizeVocalFormant(duration: Double, pitchStart: Double, pitchEnd: Double,
                                               f1: Double, f2: Double, seed: UInt64) -> [Float] {
        let n = max(1200, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        let sr = Double(sampleRate)

        let r1 = exp(-.pi * 220.0 / sr)
        let c1 = -2.0 * r1 * cos(2.0 * .pi * f1 / sr)
        let a21 = r1 * r1
        let r2 = exp(-.pi * 280.0 / sr)
        let c2 = -2.0 * r2 * cos(2.0 * .pi * f2 / sr)
        let a22 = r2 * r2

        var y1a = 0.0, y1b = 0.0
        var y2a = 0.0, y2b = 0.0
        var lp1 = 0.0, lp2 = 0.0
        var chestPhase = 0.0

        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / max(0.05, duration)
            let nv = Double(rng.nextFloat())
            lp1 += 0.24 * (nv - lp1)
            lp2 += 0.08 * (lp1 - lp2)
            let exhale = (lp1 - lp2) * 2.6

            let o1 = (1.0 - a21) * 0.45 * exhale - c1 * y1a - a21 * y1b
            y1b = y1a; y1a = o1
            let o2 = (1.0 - a22) * 0.35 * exhale - c2 * y2a - a22 * y2b
            y2b = y2a; y2a = o2

            // Ultra-subtle low chest air thump so hurt impacts carry human weight without oscillator buzz
            let chestFreq = max(62.0, pitchEnd + (pitchStart - pitchEnd) * exp(-sec * 16.0)) * 0.65
            chestPhase += 2.0 * .pi * chestFreq / sr
            let chest = sin(chestPhase) * exp(-sec * 24.0) * 0.14

            let env = min(1.0, t / 0.10) * pow(max(0.0, 1.0 - t), 1.55)
            out[i] = Float(tanh((o1 * 0.95 + o2 * 0.45 + exhale * 0.32 + chest) * 1.45) * env)
        }
        return clampPeak(out, limit: 0.60)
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

    /// Crisp Sekiro/SF4 Perfect Parry steel deflect: razor metallic transient + singing tempered-steel overtones (up to 11.4 kHz).
    private static func synthesizePerfectParryRing() -> [Float] {
        let duration = 0.36
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 71_071)
        let sr = Double(sampleRate)
        let partials: [(Double, Double, Double)] = [
            (1840.0, 0.42, 10.5), (2960.0, 0.34, 12.8), (4410.0, 0.28, 15.0),
            (6320.0, 0.20, 19.5), (8940.0, 0.14, 26.0), (11420.0, 0.08, 34.0)
        ]
        var hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.86 * (hp + nv - prev)
            prev = nv
            let sparkCrack = hp * 1.15 * exp(-sec * 165.0)
            let secondPing = sec > 0.022 ? hp * 0.62 * exp(-(sec - 0.022) * 140.0) : 0.0
            var ring = 0.0
            for (freq, amp, decay) in partials {
                ring += sin(2.0 * .pi * freq * sec) * amp * exp(-sec * decay)
            }
            let punch = sin(2.0 * .pi * (210.0 * exp(-sec * 42.0) + 68.0) * sec) * 0.42 * exp(-sec * 36.0)
            let env = min(1.0, Double(i) / 14.0)
            out[i] = Float(tanh((sparkCrack + secondPing + ring + punch) * 1.25) * env)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Fierce Blade Clash metallic grind: dual steel impact + scraping edge friction + bright steel shimmer.
    private static func synthesizeBladeClashGrind() -> [Float] {
        let duration = 0.34
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 72_072)
        let sr = Double(sampleRate)
        let modes: [(Double, Double, Double)] = [
            (1260.0, 0.36, 14.0), (2180.0, 0.30, 16.5), (3490.0, 0.26, 20.0),
            (5180.0, 0.22, 24.0), (7620.0, 0.16, 30.0)
        ]
        var hp = 0.0, prev = 0.0, bp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.84 * (hp + nv - prev)
            prev = nv
            bp += 0.28 * (hp - bp)
            let impact1 = hp * 1.10 * exp(-sec * 120.0)
            let grindEnv = sec > 0.015 ? exp(-(sec - 0.015) * 13.5) * (0.55 + 0.45 * sin(2.0 * .pi * 68.0 * sec)) : 0.0
            let scrape = (hp - bp) * 0.72 * grindEnv
            var steel = 0.0
            for (freq, amp, dec) in modes {
                steel += sin(2.0 * .pi * freq * sec + nv * 0.35 * grindEnv) * amp * exp(-sec * dec)
            }
            let thump = sin(2.0 * .pi * (145.0 * exp(-sec * 30.0) + 52.0) * sec) * 0.50 * exp(-sec * 26.0)
            let env = min(1.0, Double(i) / 16.0)
            out[i] = Float(tanh((impact1 + scrape + steel + thump) * 1.30) * env)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Liu Quanwei Shadow Beast transformation roar: primal guttural sub-harmonic growl + resonant vocal formants + shadow shock.
    private static func synthesizeBeastRoar() -> [Float] {
        let duration = 0.56
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 73_073)
        let sr = Double(sampleRate)
        var phase = 0.0
        var subPhase = 0.0
        var f1Y1 = 0.0, f1Y2 = 0.0
        var f2Y1 = 0.0, f2Y2 = 0.0
        let r1 = exp(-.pi * 110.0 / sr), r2 = exp(-.pi * 190.0 / sr)
        let c1 = -2.0 * r1 * cos(2.0 * .pi * 340.0 / sr)
        let c2 = -2.0 * r2 * cos(2.0 * .pi * 920.0 / sr)
        let a1 = r1 * r1, a2 = r2 * r2
        for i in 0..<n {
            let sec = Double(i) / sr
            let u = sec / duration
            let f0 = 118.0 - 52.0 * u + 14.0 * sin(2.0 * .pi * 24.0 * sec)
            phase += 2.0 * .pi * f0 / sr
            subPhase += 2.0 * .pi * (f0 * 0.5) / sr
            let nv = Double(rng.nextFloat())
            // Raspy glottal saw + sub-octave growl + breath turbulence
            let glottal = tanh(sin(phase) * 2.6 + sin(phase * 2.0) * 1.2 + sin(subPhase) * 1.4) + nv * 0.55
            let y1 = (1.0 - a1) * 0.45 * glottal - c1 * f1Y1 - a1 * f1Y2
            f1Y2 = f1Y1; f1Y1 = y1
            let y2 = (1.0 - a2) * 0.35 * glottal - c2 * f2Y1 - a2 * f2Y2
            f2Y2 = f2Y1; f2Y1 = y2
            let attack = min(1.0, sec / 0.045)
            let release = sec > 0.34 ? max(0.0, (duration - sec) / 0.22) : 1.0
            let shockSub = sin(subPhase) * 0.55 * exp(-sec * 6.5)
            out[i] = Float(tanh((y1 * 0.85 + y2 * 0.65 + shockSub) * 1.45) * attack * release)
        }
        return clampPeak(out, limit: 0.94)
    }

    private static func clampPeak(_ samples: [Float], limit: Float) -> [Float] {
        var peak: Float = 0
        for s in samples { peak = max(peak, abs(s)) }
        guard peak > limit, peak > 0 else { return samples }
        let scale = limit / peak
        return samples.map { $0 * scale }
    }
}
