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
        // Phase-2 Ultimate slow-motion & dramatic entrance SFX.
        case phase2SlowMoBoom
        case shunGokuSlash
        case warhorseGallop
        case emperorVoidRoar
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
            return synthesizeImpact(duration: 0.15, bodyStart: 185, bodyEnd: 42, bodyGain: 0.72,
                                    snapGain: 0.52, ringFreqs: [960, 1820], ringGain: 0.14, seed: 404)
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
        case .phase2SlowMoBoom:
            return synthesizePhase2SlowMoBoom()
        case .shunGokuSlash:
            return synthesizeShunGokuSlash()
        case .warhorseGallop:
            return synthesizeWarhorseGallop()
        case .emperorVoidRoar:
            return synthesizeEmperorVoidRoar()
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

    /// Two-pole damped physical modal resonator (Damascus steel bar, iron chain link, or vocal tract formant).
    /// Exciting resonators with filtered impulse/scrape noise produces authentic metallic and acoustic body resonance
    /// with ZERO white-noise phase-FM aliasing.
    private struct ModalResonator {
        let a1: Double
        let a2: Double
        let gain: Double
        var y1: Double = 0
        var y2: Double = 0

        init(freq: Double, decayRate: Double, gain: Double, sampleRate: Double) {
            let clampedFreq = max(30.0, min(sampleRate * 0.44, freq))
            let r = exp(-max(1.0, decayRate) / sampleRate)
            self.a1 = -2.0 * r * cos(2.0 * .pi * clampedFreq / sampleRate)
            self.a2 = r * r
            self.gain = gain * (1.0 - r)
        }

        mutating func step(_ input: Double) -> Double {
            let y = gain * input - a1 * y1 - a2 * y2
            y2 = y1
            y1 = y
            return y
        }
    }

    /// Time-varying 2-pole resonant bandpass filter for Doppler blade whooshes & sweeping vocal formants.
    private struct SweptBandpass {
        var y1: Double = 0
        var y2: Double = 0
        var x1: Double = 0
        var x2: Double = 0

        mutating func step(_ x: Double, freq: Double, q: Double, sampleRate: Double) -> Double {
            let f = max(40.0, min(sampleRate * 0.44, freq))
            let w0 = 2.0 * .pi * f / sampleRate
            let alpha = sin(w0) / (2.0 * max(0.35, q))
            let invA0 = 1.0 / (1.0 + alpha)
            let b0 = alpha * invA0
            let a1 = (-2.0 * cos(w0)) * invA0
            let a2 = (1.0 - alpha) * invA0
            let y = b0 * (x - x2) - a1 * y1 - a2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            return y
        }
    }

    private static func synthesizeWhoosh(duration: Double, startFreq: Double, endFreq: Double,
                                         gain: Float, seed: UInt64) -> [Float] {
        let n = max(1600, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        let sr = Double(sampleRate)
        var mainAir = SweptBandpass()
        var bladeWhistle = SweptBandpass()
        var subAir = 0.0
        for i in 0..<n {
            let t = Double(i) / Double(n)
            // Skewed acceleration arc: rapid draw -> peak air shear at 38% -> trailing wake
            let env = pow(sin(t * .pi), 1.15) * (1.0 - 0.35 * t)
            let freq = startFreq * pow(max(0.08, endFreq / max(1.0, startFreq)), pow(t, 0.85))
            let nv = Double(rng.nextFloat())
            subAir += 0.07 * (nv - subAir)
            let air = mainAir.step(nv, freq: freq, q: 1.55, sampleRate: sr) * 1.85
            let edge = bladeWhistle.step(nv, freq: min(sr * 0.40, freq * 2.15), q: 3.6, sampleRate: sr) * 0.72
            let wake = subAir * 0.65 * sin(t * .pi)
            out[i] = Float(tanh((air + edge + wake) * 1.18) * env) * gain
        }
        return clampPeak(out, limit: 0.86)
    }

    private static func synthesizeImpact(duration: Double, bodyStart: Double, bodyEnd: Double,
                                         bodyGain: Float, snapGain: Float,
                                         ringFreqs: [Double], ringGain: Float, seed: UInt64) -> [Float] {
        let n = max(1800, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        let sr = Double(sampleRate)
        var phase: Double = 0
        var subPhase: Double = 0
        var lpLow: Double = 0
        var lpMid: Double = 0
        var hpPrev: Double = 0
        var armorModes: [ModalResonator] = ringFreqs.enumerated().map { idx, f in
            ModalResonator(freq: f * 0.92, decayRate: 54.0 + Double(idx) * 18.0,
                           gain: idx == 0 ? 1.65 : 1.15, sampleRate: sr)
        }
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = Double(i) / Double(n)
            // Deep damped leather/chest kinetic punch (phase-integrated pitch drop)
            let clampedStart = min(bodyStart, 122.0)
            let clampedEnd = min(bodyEnd, 36.0)
            let freq = clampedEnd + (clampedStart - clampedEnd) * exp(-sec * 42.0)
            phase += 2.0 * .pi * freq / sr
            let body = tanh(sin(phase) * 1.92) * exp(-sec * 17.5) * Double(bodyGain) * 0.92

            // Sub-chest air thump (36-64 Hz) for physical weight on iPhone speakers
            let subFreq = 35.0 + 30.0 * exp(-sec * 26.0)
            subPhase += 2.0 * .pi * subFreq / sr
            let subPunch = tanh(sin(subPhase) * 1.55) * exp(-sec * 13.5) * Double(bodyGain) * 0.50

            // Layered broadband flesh/leather slap + dry armor crunch (micro-reflection at 8.5ms)
            let nv = Double(rng.nextFloat())
            lpLow += 0.13 * (nv - lpLow)
            lpMid += 0.34 * (nv - lpMid)
            let midBand = lpMid - lpLow
            let highEdge = (nv - hpPrev * 0.78) * 0.58
            hpPrev = nv

            let slap1 = (midBand * 1.50 + highEdge * 0.68) * exp(-sec * 80.0) * Double(snapGain) * 1.15
            let slap2 = sec > 0.0085 ? (midBand * 0.96 + highEdge * 0.35) * exp(-(sec - 0.0085) * 50.0) * Double(snapGain) * 0.62 : 0.0
            let clothCrunch = lpLow * 1.65 * exp(-sec * 23.0) * Double(snapGain) * 0.45

            // Authentic 2-pole damped armor plate modes excited by the impact impulse (zero phase-FM static!)
            var armorRing = 0.0
            if !armorModes.isEmpty && ringGain > 0 {
                let exc = (highEdge + midBand * 0.6) * exp(-sec * 240.0)
                for idx in armorModes.indices {
                    armorRing += armorModes[idx].step(exc)
                }
                armorRing = (armorRing / Double(armorModes.count)) * Double(ringGain) * 1.25
            }
            let attack = min(1.0, Double(i) / 14.0)
            let fadeOut = t > 0.80 ? (1.0 - t) / 0.20 : 1.0
            let mixed = tanh((body + subPunch + slap1 + slap2 + clothCrunch + armorRing) * 1.25)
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
        // Forged-steel & bone-shatter 2-pole modal resonators (clean metallic snap, zero FM aliasing!)
        var modes: [ModalResonator] = [
            ModalResonator(freq: 760, decayRate: 28.0, gain: 1.5, sampleRate: sr),
            ModalResonator(freq: 1340, decayRate: 36.0, gain: 1.3, sampleRate: sr),
            ModalResonator(freq: 2240, decayRate: 46.0, gain: 1.1, sampleRate: sr),
            ModalResonator(freq: 3560, decayRate: 60.0, gain: 0.85, sampleRate: sr)
        ]
        for i in 0..<n {
            let sec = Double(i) / sr
            let freq = 26.0 + 98.0 * exp(-sec * 17.5)
            phase += 2.0 * .pi * freq / sr
            let sub = tanh(sin(phase) * 2.25) * exp(-sec * 7.6) * 0.90
            let nv = Double(rng.nextFloat())
            lp += 0.21 * (nv - lp)
            hp = 0.74 * (hp + nv - prevN)
            prevN = nv
            let boneCrack = (hp * 0.78 + lp * 0.68) * exp(-sec * 50.0) * 0.84
            let rumble = lp * exp(-sec * 13.5) * 0.56
            let exc = (hp * 0.95 + (sec < 0.002 ? 0.8 : 0.0)) * exp(-sec * 210.0)
            var metal = 0.0
            for idx in modes.indices {
                metal += modes[idx].step(exc)
            }
            let env = min(1.0, Double(i) / 14.0) * (sec > 0.28 ? max(0, (duration - sec) / 0.06) : 1.0)
            out[i] = Float(tanh((sub + boneCrack + rumble + metal * 0.42) * 1.24) * env)
        }
        return clampPeak(out, limit: 0.96)
    }

    private static func synthesizeBlockClang() -> [Float] {
        let duration = 0.24
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 8888)
        let sr = Double(sampleRate)
        // Damascus cold-steel guard parry: 6 inharmonic 2-pole tempered-steel modes + crisp dual edge strike + hilt thud
        var steelModes: [ModalResonator] = [
            ModalResonator(freq: 985,  decayRate: 24.0, gain: 1.55, sampleRate: sr),
            ModalResonator(freq: 1520, decayRate: 28.0, gain: 1.75, sampleRate: sr),
            ModalResonator(freq: 2245, decayRate: 34.0, gain: 1.50, sampleRate: sr),
            ModalResonator(freq: 3180, decayRate: 42.0, gain: 1.15, sampleRate: sr),
            ModalResonator(freq: 4460, decayRate: 54.0, gain: 0.85, sampleRate: sr),
            ModalResonator(freq: 6180, decayRate: 68.0, gain: 0.58, sampleRate: sr)
        ]
        var thudPhase = 0.0
        var hp = 0.0, lp = 0.0, prevNoise = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.83 * (hp + nv - prevNoise)
            lp += 0.26 * (nv - lp)
            prevNoise = nv
            // Primary steel-on-steel impact impulse + 14ms micro-chatter bounce
            let strike1 = (hp * 0.92 + (sec < 0.0014 ? 0.65 : 0.0)) * exp(-sec * 160.0)
            let strike2 = sec > 0.014 ? hp * 0.68 * exp(-(sec - 0.014) * 115.0) : 0.0
            let scrape = hp * exp(-sec * 82.0) * 0.52
            let exc = strike1 + strike2 * 0.72
            var modal = 0.0
            for idx in steelModes.indices {
                modal += steelModes[idx].step(exc)
            }
            let thudFreq = 48.0 + 96.0 * exp(-sec * 42.0)
            thudPhase += 2.0 * .pi * thudFreq / sr
            let hiltKnock = tanh(sin(thudPhase) * 1.9) * exp(-sec * 38.0) * 0.48
            let attack = min(1.0, Double(i) / 10.0)
            let tail = sec > 0.20 ? max(0.0, (duration - sec) / 0.04) : 1.0
            out[i] = Float(tanh((scrape + modal * 0.62 + hiltKnock) * 1.24) * attack * tail)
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
        var crackModes: [ModalResonator] = [
            ModalResonator(freq: 640, decayRate: 26.0, gain: 1.4, sampleRate: sr),
            ModalResonator(freq: 1480, decayRate: 38.0, gain: 1.2, sampleRate: sr),
            ModalResonator(freq: 2920, decayRate: 52.0, gain: 0.9, sampleRate: sr)
        ]
        for i in 0..<n {
            let sec = Double(i) / sr
            let f = 140.0 * exp(-sec * 13.0) + 34.0
            phase += 2.0 * .pi * f / sr
            let boom = tanh(sin(phase) * 2.15) * exp(-sec * 10.0) * 0.80
            let nv = Double(rng.nextFloat())
            lp += 0.20 * (nv - lp)
            hp = 0.78 * (hp + nv - prev)
            prev = nv
            let exc = hp * (exp(-sec * 130.0) + (sec > 0.024 ? 0.65 * exp(-(sec - 0.024) * 90.0) : 0.0))
            var shatter = 0.0
            for idx in crackModes.indices { shatter += crackModes[idx].step(exc) }
            let shieldCrack = (hp * 0.75 + lp * 0.75) * exp(-sec * 24.0) * 0.65
            let rubble = lp * exp(-sec * 12.0) * 0.46
            out[i] = Float(tanh((boom + shieldCrack + shatter * 0.45 + rubble) * 1.18) * min(1.0, Double(i) / 14.0))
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
            let bloom = 1.0 - exp(-sec * 9.0)
            let gong = sin(2.0 * .pi * 132.0 * sec) * 0.28 * exp(-sec * 3.0)
                + sin(2.0 * .pi * 209.0 * sec) * 0.18 * exp(-sec * 4.2) * (0.6 + 0.4 * bloom)
                + sin(2.0 * .pi * 348.0 * sec) * 0.11 * exp(-sec * 6.0) * bloom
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
            (293.66, 0.34, 3.2), (295.4, 0.16, 3.4), (589.5, 0.22, 4.4), (812.0, 0.14, 5.8), (1186.0, 0.08, 7.6)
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
        var silkBand = SweptBandpass()
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            let freq = 2600.0 * pow(0.32, t)
            let silk = silkBand.step(nv, freq: freq, q: 1.8, sampleRate: sr) * 2.1 * sin(t * .pi)
            let env = min(1.0, Double(i) / 20.0) * (1.0 - t * 0.2)
            out[i] = Float(tanh(silk * 1.2) * env)
        }
        return clampPeak(out, limit: 0.78)
    }

    /// Wu Yong Odachi: razor katana air-shear + 2-pole tempered folded-steel singing edge (zero FM aliasing!).
    private static func synthesizeOdachiSlice() -> [Float] {
        let duration = 0.22
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 11_011)
        let sr = Double(sampleRate)
        var hp: Double = 0, lp: Double = 0, prev: Double = 0
        var shearBand = SweptBandpass()
        var edgeModes: [ModalResonator] = [
            ModalResonator(freq: 2460, decayRate: 34.0, gain: 1.35, sampleRate: sr),
            ModalResonator(freq: 3890, decayRate: 44.0, gain: 1.05, sampleRate: sr),
            ModalResonator(freq: 5640, decayRate: 58.0, gain: 0.75, sampleRate: sr)
        ]
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let noise = Double(rng.nextFloat())
            hp = 0.80 * (hp + noise - prev)
            lp += 0.24 * (noise - lp)
            prev = noise
            let shear = shearBand.step(noise, freq: 3400.0 * pow(0.34, t), q: 1.7, sampleRate: sr) * 1.45 * exp(-sec * 24.0)
            let exc = hp * exp(-sec * 125.0)
            var edge = 0.0
            for idx in edgeModes.indices { edge += edgeModes[idx].step(exc) }
            let cutAir = (hp * 0.42 + lp * 0.34) * exp(-sec * 36.0)
            let attack = min(1.0, Double(i) / 14.0)
            out[i] = Float(tanh((shear + cutAir + edge * 0.52) * 1.25) * attack)
        }
        return clampPeak(out, limit: 0.84)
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

    /// Xu Xiao Legion Greatsword: heavy broadblade forged-iron resonance via 2-pole modal bank (zero phase-FM buzz).
    private static func synthesizeGreatswordChime() -> [Float] {
        let duration = 0.30
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 33_033)
        let sr = Double(sampleRate)
        var ironModes: [ModalResonator] = [
            ModalResonator(freq: 590,  decayRate: 18.0, gain: 1.55, sampleRate: sr),
            ModalResonator(freq: 1065, decayRate: 24.0, gain: 1.35, sampleRate: sr),
            ModalResonator(freq: 1840, decayRate: 34.0, gain: 1.05, sampleRate: sr),
            ModalResonator(freq: 2980, decayRate: 48.0, gain: 0.72, sampleRate: sr)
        ]
        var thudPhase = 0.0, lp = 0.0, hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            lp += 0.20 * (nv - lp)
            hp = 0.78 * (hp + nv - prev)
            prev = nv
            let clank = (hp * 0.62 + lp * 0.50) * exp(-sec * 44.0)
            let exc = (hp * 0.9 + (sec < 0.0018 ? 0.7 : 0.0)) * exp(-sec * 165.0)
            var iron = 0.0
            for idx in ironModes.indices { iron += ironModes[idx].step(exc) }
            thudPhase += 2.0 * .pi * (42.0 + 62.0 * exp(-sec * 30.0)) / sr
            let thud = tanh(sin(thudPhase) * 1.95) * exp(-sec * 17.5) * 0.64
            let attack = min(1.0, Double(i) / 14.0)
            let tail = sec > duration - 0.04 ? max(0, (duration - sec) / 0.04) : 1.0
            out[i] = Float(tanh((clank + iron * 0.56 + thud) * 1.2) * attack * tail)
        }
        return clampPeak(out, limit: 0.88)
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

    /// Unblockable warning: forged-steel katana unsheathing draw ("shiiing!") via 2-pole steel modes (ZERO laser or FM fizz!).
    private static func synthesizeUnblockableWarn() -> [Float] {
        let duration = 0.26
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 49_049)
        let sr = Double(sampleRate)
        var hp: Double = 0, prev: Double = 0
        var drawBand = SweptBandpass()
        var steelModes: [ModalResonator] = [
            ModalResonator(freq: 2580, decayRate: 16.0, gain: 1.45, sampleRate: sr),
            ModalResonator(freq: 3940, decayRate: 22.0, gain: 1.25, sampleRate: sr),
            ModalResonator(freq: 5720, decayRate: 30.0, gain: 0.90, sampleRate: sr),
            ModalResonator(freq: 7940, decayRate: 42.0, gain: 0.55, sampleRate: sr)
        ]
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            hp = 0.86 * (hp + nv - prev)
            prev = nv
            let drawEnv = sin(min(1.0, t * 1.35) * .pi)
            let scrape = drawBand.step(hp, freq: 2400.0 + 2600.0 * t, q: 2.2, sampleRate: sr) * drawEnv
            let exc = scrape * 0.95 + (sec < 0.002 ? 0.55 : 0.0)
            var steel = 0.0
            for idx in steelModes.indices { steel += steelModes[idx].step(exc) }
            let env = min(1.0, Double(i) / 36.0) * pow(max(0.0, 1.0 - t), 1.15)
            out[i] = Float(tanh((scrape * 0.55 + steel * 0.65) * 1.25) * env)
        }
        return clampPeak(out, limit: 0.78)
    }

    /// Grounded stone-courtyard footstep: crisp heel strike (0ms) + forefoot plant (24ms) + dry stone grit.
    private static func synthesizeFootstepStone() -> [Float] {
        let duration = 0.115
        let n = max(1800, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 51_051)
        let sr = Double(sampleRate)
        var lp = 0.0, bp = 0.0, heelPhase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            lp += 0.24 * (nv - lp)
            bp += 0.08 * (lp - bp)
            heelPhase += 2.0 * .pi * (72.0 + 54.0 * exp(-sec * 75.0)) / sr
            let heelThud = sin(heelPhase) * exp(-sec * 62.0) * 0.42
            let heelGrit = (nv - lp) * exp(-sec * 82.0) * 0.46 + (lp - bp) * exp(-sec * 54.0) * 0.64
            let toe = sec > 0.024 ? ((lp - bp) * 0.58 + (nv - lp) * 0.34) * exp(-(sec - 0.024) * 68.0) : 0.0
            let tail = sec > duration - 0.015 ? max(0.0, (duration - sec) / 0.015) : 1.0
            out[i] = Float(tanh((heelThud + heelGrit + toe) * 1.15) * min(1.0, Double(i) / 14.0) * tail)
        }
        return clampPeak(out, limit: 0.58)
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

    /// Deep cast-bronze Eastern martial gong with nonlinear high-mode bloom & beating partial pairs.
    private static func synthesizeRoundGong() -> [Float] {
        let duration = 0.96
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 53_053)
        let sr = Double(sampleRate)
        // (freq, gain, decay, bloomRate) — higher modes bloom in organically from nonlinear plate coupling!
        let partials: [(Double, Double, Double, Double)] = [
            (146.83, 0.42, 2.2, 60.0), (148.5, 0.22, 2.5, 40.0),
            (218.0,  0.26, 2.9, 18.0), (293.66, 0.22, 3.6, 12.0),
            (415.0,  0.17, 4.8,  8.5), (618.0,  0.13, 6.4,  6.5),
            (932.0,  0.09, 9.0,  5.0), (1410.0, 0.06, 12.5, 4.5)
        ]
        var phases = [Double](repeating: 0, count: partials.count)
        var lp = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / duration
            let nv = Double(rng.nextFloat())
            lp += 0.16 * (nv - lp)
            let mallet = lp * exp(-sec * 50.0) * 0.46
            let pitchBend = 1.0 + 0.025 * exp(-sec * 18.0)
            var bronze = 0.0
            for idx in partials.indices {
                let (f, g, dec, bloomRate) = partials[idx]
                phases[idx] += 2.0 * .pi * (f * pitchBend) / sr
                let bloom = 1.0 - exp(-sec * bloomRate)
                bronze += sin(phases[idx]) * g * exp(-sec * dec) * bloom
            }
            let env = min(1.0, Double(i) / 36.0) * (t > 0.88 ? (1.0 - t) / 0.12 : 1.0)
            out[i] = Float(tanh((mallet + bronze) * 1.18) * env)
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

    /// Natural martial-arts effort / hurt vocalization: Rosenberg glottal pulse with organic micro-jitter +
    /// aspirated breath turbulence routed through 3 sweeping vocal-tract formant resonators (F1, F2, F3).
    private static func synthesizeVocalFormant(duration: Double, pitchStart: Double, pitchEnd: Double,
                                               f1: Double, f2: Double, seed: UInt64) -> [Float] {
        let n = max(1800, Int(duration * Double(sampleRate)))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: seed)
        let sr = Double(sampleRate)

        var bp1 = SweptBandpass()
        var bp2 = SweptBandpass()
        var bp3 = SweptBandpass()
        var glottalPhase = 0.0
        var lpBreath = 0.0, hpBreath = 0.0
        var jitterLP = 0.0

        for i in 0..<n {
            let sec = Double(i) / sr
            let t = sec / max(0.05, duration)
            let nv = Double(rng.nextFloat())
            jitterLP += 0.03 * (nv - jitterLP)

            // Organic pitch fall with micro vocal-fold jitter (never sterile robot tone)
            let f0 = max(65.0, (pitchEnd + (pitchStart - pitchEnd) * exp(-sec * 13.0)) * (1.0 + 0.035 * jitterLP))
            glottalPhase += f0 / sr
            if glottalPhase >= 1.0 { glottalPhase -= 1.0 }

            // Rosenberg asymmetric glottal flow derivative (warm vocal chest harmonic roll-off)
            let oq = 0.52 // open quotient
            let cq = 0.14 // closing quotient
            let glottal: Double
            if glottalPhase < oq {
                glottal = 0.5 * .pi / oq * sin(.pi * glottalPhase / oq)
            } else if glottalPhase < oq + cq {
                let u = (glottalPhase - oq) / cq
                glottal = -1.65 * sin(.pi * u)
            } else {
                glottal = 0.0
            }

            lpBreath += 0.26 * (nv - lpBreath)
            hpBreath += 0.07 * (lpBreath - hpBreath)
            let aspiration = (lpBreath - hpBreath) * 2.1

            // Voiced core fades earlier into breathy exhalation tail
            let voiceWeight = exp(-t * 2.2) * 0.62
            let source = glottal * voiceWeight + aspiration * (0.48 + 0.35 * t)

            // Sweeping vocal tract formants (mouth opens slightly on onset then relaxes)
            let f1Now = f1 * (1.08 - 0.18 * t)
            let f2Now = f2 * (1.06 - 0.14 * t)
            let f3Now = 2480.0 * (1.02 - 0.08 * t)
            let o1 = bp1.step(source, freq: f1Now, q: 4.2, sampleRate: sr) * 1.10
            let o2 = bp2.step(source, freq: f2Now, q: 5.4, sampleRate: sr) * 0.72
            let o3 = bp3.step(source, freq: f3Now, q: 6.0, sampleRate: sr) * 0.32

            let env = min(1.0, t / 0.09) * pow(max(0.0, 1.0 - t), 1.35)
            out[i] = Float(tanh((o1 + o2 + o3 + aspiration * 0.16) * 1.35) * env)
        }
        return clampPeak(out, limit: 0.76)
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

    /// Xu Xiao (Legion King): heavy forged-iron chain-link clanks via 2-pole iron ring modes (zero phase-FM fizz).
    private static func synthesizeLegionChainRattle() -> [Float] {
        let duration = 0.28
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 56_056)
        let sr = Double(sampleRate)
        let clinkTimes: [Double] = [0.0, 0.044, 0.092, 0.140, 0.188]
        var linkModes: [ModalResonator] = [
            ModalResonator(freq: 1180, decayRate: 46.0, gain: 1.4, sampleRate: sr),
            ModalResonator(freq: 1620, decayRate: 54.0, gain: 1.2, sampleRate: sr),
            ModalResonator(freq: 2540, decayRate: 68.0, gain: 0.95, sampleRate: sr),
            ModalResonator(freq: 3820, decayRate: 84.0, gain: 0.65, sampleRate: sr)
        ]
        var hp = 0.0, prev = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.78 * (hp + nv - prev)
            prev = nv
            var exc = 0.0
            for start in clinkTimes where sec >= start {
                let dt = sec - start
                exc += (hp * 0.85 + (dt < 0.0012 ? 0.65 : 0.0)) * exp(-dt * 140.0)
            }
            var iron = 0.0
            for idx in linkModes.indices { iron += linkModes[idx].step(exc) }
            out[i] = Float(tanh((exc * 0.45 + iron * 0.68) * 1.30) * min(1.0, Double(i) / 12.0))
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

    /// Crisp Sekiro/SF4 Perfect Parry steel deflect: razor metallic transient + singing tempered-steel modes + phase-integrated punch.
    private static func synthesizePerfectParryRing() -> [Float] {
        let duration = 0.38
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 71_071)
        let sr = Double(sampleRate)
        let partials: [(Double, Double, Double)] = [
            (1840.0, 0.40, 9.5), (1848.0, 0.18, 10.2), (2960.0, 0.34, 12.2),
            (4410.0, 0.28, 14.5), (6320.0, 0.20, 19.0), (8940.0, 0.14, 25.0), (11420.0, 0.08, 33.0)
        ]
        var hp = 0.0, prev = 0.0, punchPhase = 0.0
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
            let punchFreq = 68.0 + 180.0 * exp(-sec * 42.0)
            punchPhase += 2.0 * .pi * punchFreq / sr
            let punch = tanh(sin(punchPhase) * 1.6) * 0.44 * exp(-sec * 34.0)
            let env = min(1.0, Double(i) / 14.0) * (sec > duration - 0.04 ? max(0.0, (duration - sec) / 0.04) : 1.0)
            out[i] = Float(tanh((sparkCrack + secondPing + ring + punch) * 1.25) * env)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Fierce Blade Clash metallic grind: 2-pole tempered-steel resonators excited by edge friction + phase-integrated thump.
    private static func synthesizeBladeClashGrind() -> [Float] {
        let duration = 0.34
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 72_072)
        let sr = Double(sampleRate)
        var steelModes: [ModalResonator] = [
            ModalResonator(freq: 1260.0, decayRate: 14.0, gain: 1.55, sampleRate: sr),
            ModalResonator(freq: 2180.0, decayRate: 17.5, gain: 1.40, sampleRate: sr),
            ModalResonator(freq: 3490.0, decayRate: 22.0, gain: 1.20, sampleRate: sr),
            ModalResonator(freq: 5180.0, decayRate: 28.0, gain: 0.95, sampleRate: sr),
            ModalResonator(freq: 7620.0, decayRate: 36.0, gain: 0.65, sampleRate: sr)
        ]
        var hp = 0.0, prev = 0.0, bp = 0.0, thumpPhase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            hp = 0.84 * (hp + nv - prev)
            prev = nv
            bp += 0.28 * (hp - bp)
            let impact1 = (hp * 1.05 + (sec < 0.0016 ? 0.75 : 0.0)) * exp(-sec * 135.0)
            let grindEnv = sec > 0.014 ? exp(-(sec - 0.014) * 13.0) * (0.58 + 0.42 * sin(2.0 * .pi * 54.0 * sec)) : 0.0
            let scrape = (hp - bp) * 0.78 * grindEnv
            let exc = impact1 + scrape * 0.65
            var steel = 0.0
            for idx in steelModes.indices { steel += steelModes[idx].step(exc) }
            let thumpFreq = 50.0 + 130.0 * exp(-sec * 30.0)
            thumpPhase += 2.0 * .pi * thumpFreq / sr
            let thump = tanh(sin(thumpPhase) * 1.8) * 0.52 * exp(-sec * 24.0)
            let env = min(1.0, Double(i) / 14.0) * (sec > duration - 0.04 ? max(0.0, (duration - sec) / 0.04) : 1.0)
            out[i] = Float(tanh((impact1 * 0.65 + scrape * 0.55 + steel * 0.58 + thump) * 1.26) * env)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Liu Quanwei Shadow Beast transformation roar: chaotic sub-harmonic glottal bifurcation + 3 sweeping guttural formants.
    private static func synthesizeBeastRoar() -> [Float] {
        let duration = 0.56
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 73_073)
        let sr = Double(sampleRate)
        var phase = 0.0
        var sub2Phase = 0.0
        var sub3Phase = 0.0
        var bp1 = SweptBandpass()
        var bp2 = SweptBandpass()
        var bp3 = SweptBandpass()
        var chaosLP = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let u = sec / duration
            let nv = Double(rng.nextFloat())
            chaosLP += 0.045 * (nv - chaosLP)
            // Chaotic vocal-fold pitch contour with nonlinear sub-harmonic roar (f0, f0/2, f0/3)
            let f0 = max(56.0, 126.0 - 54.0 * pow(u, 0.8) + 22.0 * chaosLP)
            phase += 2.0 * .pi * f0 / sr
            sub2Phase += 2.0 * .pi * (f0 * 0.5) / sr
            sub3Phase += 2.0 * .pi * (f0 * 0.333) / sr
            let glottal = tanh(sin(phase) * 2.4 + sin(phase * 2.0) * 1.1 + sin(sub2Phase) * 1.55 + sin(sub3Phase) * 0.95)
            let trachea = glottal * 0.85 + nv * (0.45 + 0.30 * sin(u * .pi))
            let y1 = bp1.step(trachea, freq: 310.0 - 105.0 * u, q: 3.4, sampleRate: sr) * 1.05
            let y2 = bp2.step(trachea, freq: 860.0 - 210.0 * u, q: 4.0, sampleRate: sr) * 0.78
            let y3 = bp3.step(trachea, freq: 1880.0 - 440.0 * u, q: 4.5, sampleRate: sr) * 0.42
            let attack = min(1.0, sec / 0.042)
            let release = sec > 0.34 ? max(0.0, (duration - sec) / 0.22) : 1.0
            let shockSub = sin(sub2Phase) * 0.56 * exp(-sec * 6.0)
            out[i] = Float(tanh((y1 + y2 + y3 + shockSub) * 1.38) * attack * release)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// SF4 cinematic slow-motion time-dilation sub-bass drop + crystalline katana resonance.
    private static func synthesizePhase2SlowMoBoom() -> [Float] {
        let duration = 0.62
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 81_101)
        let sr = Double(sampleRate)
        var subPhase = 0.0
        var chimePhase = 0.0
        var bp = SweptBandpass()
        for i in 0..<n {
            let sec = Double(i) / sr
            let u = sec / duration
            // Cinematic bass dive: 128 Hz -> 34 Hz
            let subFreq = 34.0 + 94.0 * exp(-sec * 6.5)
            subPhase += 2.0 * .pi * subFreq / sr
            let sub = tanh(sin(subPhase) * 2.2) * 0.78 * exp(-sec * 3.1)
            // High metallic time-freeze shimmer
            let chimeFreq = 1680.0 - 520.0 * u
            chimePhase += 2.0 * .pi * chimeFreq / sr
            let shimmer = sin(chimePhase) * 0.16 * exp(-sec * 5.2)
            let air = bp.step(Double(rng.nextFloat()), freq: 920.0 * (1.0 - 0.65 * u), q: 2.2, sampleRate: sr) * 0.34 * exp(-sec * 4.0)
            let attack = min(1.0, sec / 0.012)
            let release = sec > duration - 0.08 ? max(0.0, (duration - sec) / 0.08) : 1.0
            out[i] = Float(tanh((sub + shimmer + air) * 1.25) * attack * release)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Wu Yong "瞬狱杀" rapid criss-cross blade tear + Odachi sheath metallic click detonation.
    private static func synthesizeShunGokuSlash() -> [Float] {
        let duration = 0.44
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 82_202)
        let sr = Double(sampleRate)
        var steel1 = ModalResonator(freq: 2420, decayRate: 18, gain: 0.75, sampleRate: sr)
        var steel2 = ModalResonator(freq: 3860, decayRate: 24, gain: 0.55, sampleRate: sr)
        var bp = SweptBandpass()
        var subPhase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            // Three rapid phantom blade zips at 0.00s, 0.09s, 0.18s + final sheath-click burst at 0.28s
            var zipEnv = 0.0
            for t0 in [0.00, 0.09, 0.18] where sec >= t0 && sec < t0 + 0.075 {
                let dt = sec - t0
                zipEnv += sin((dt / 0.075) * .pi)
            }
            let slash = bp.step(nv, freq: 2900.0 - 1400.0 * (sec / duration), q: 3.0, sampleRate: sr) * zipEnv * 0.85
            let clickImpulse = (sec >= 0.275 && sec < 0.285) ? (nv * 0.9 + 0.8) : 0.0
            let ring = (steel1.step(clickImpulse + zipEnv * 0.12 * nv) + steel2.step(clickImpulse)) * 0.72
            let subBoom: Double
            if sec >= 0.275 {
                let dt = sec - 0.275
                subPhase += 2.0 * .pi * (46.0 + 110.0 * exp(-dt * 22.0)) / sr
                subBoom = tanh(sin(subPhase) * 2.0) * 0.72 * exp(-dt * 12.0)
            } else {
                subBoom = 0
            }
            let tail = sec > duration - 0.04 ? max(0.0, (duration - sec) / 0.04) : 1.0
            out[i] = Float(tanh((slash + ring + subBoom) * 1.24) * tail)
        }
        return clampPeak(out, limit: 0.94)
    }

    /// Xu Xiao entrance warhorse 4-beat armored hoof gallop on courtyard stone + heavy dismount thud.
    private static func synthesizeWarhorseGallop() -> [Float] {
        let duration = 0.72
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 83_303)
        let sr = Double(sampleRate)
        var stone1 = ModalResonator(freq: 290, decayRate: 28, gain: 0.85, sampleRate: sr)
        var armor = ModalResonator(freq: 1420, decayRate: 22, gain: 0.32, sampleRate: sr)
        let hoofTimes = [0.02, 0.15, 0.26, 0.42, 0.56]
        var subPhase = 0.0
        for i in 0..<n {
            let sec = Double(i) / sr
            let nv = Double(rng.nextFloat())
            var hoofExc = 0.0
            for (idx, t0) in hoofTimes.enumerated() where sec >= t0 && sec < t0 + 0.045 {
                let dt = sec - t0
                let weight = idx == hoofTimes.count - 1 ? 1.35 : 0.88
                hoofExc += exp(-dt * 65.0) * weight * (0.65 + 0.35 * nv)
            }
            let thud = stone1.step(hoofExc)
            let clink = armor.step(hoofExc * 0.42)
            subPhase += 2.0 * .pi * 68.0 / sr
            let ground = sin(subPhase) * hoofExc * 0.48
            let env = sec > duration - 0.05 ? max(0.0, (duration - sec) / 0.05) : 1.0
            out[i] = Float(tanh((thud + clink + ground) * 1.32) * env)
        }
        return clampPeak(out, limit: 0.92)
    }

    /// Liu Quanwei Phase-2 Ultimate (compliant dark-fantasy Shadow Beast): deep resonant abyssal roar + void lightning crackle.
    private static func synthesizeEmperorVoidRoar() -> [Float] {
        let duration = 0.58
        let n = Int(duration * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = PRNG(state: 84_404)
        let sr = Double(sampleRate)
        var phase = 0.0
        var subPhase = 0.0
        var bp1 = SweptBandpass()
        var bp2 = SweptBandpass()
        var sparkBP = SweptBandpass()
        for i in 0..<n {
            let sec = Double(i) / sr
            let u = sec / duration
            let nv = Double(rng.nextFloat())
            let f0 = max(52.0, 118.0 - 48.0 * u)
            phase += 2.0 * .pi * f0 / sr
            subPhase += 2.0 * .pi * (f0 * 0.5) / sr
            let glottal = tanh(sin(phase) * 2.3 + sin(subPhase) * 1.65)
            let roar1 = bp1.step(glottal + nv * 0.42, freq: 340.0 - 90.0 * u, q: 3.2, sampleRate: sr)
            let roar2 = bp2.step(glottal + nv * 0.36, freq: 940.0 - 220.0 * u, q: 3.8, sampleRate: sr) * 0.72
            let voidCrack = sparkBP.step(nv, freq: 2400.0 + 900.0 * sin(u * 18.0), q: 4.0, sampleRate: sr) * 0.38 * exp(-sec * 3.5)
            let attack = min(1.0, sec / 0.03)
            let release = sec > 0.38 ? max(0.0, (duration - sec) / 0.20) : 1.0
            out[i] = Float(tanh((roar1 + roar2 + voidCrack) * 1.35) * attack * release)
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
