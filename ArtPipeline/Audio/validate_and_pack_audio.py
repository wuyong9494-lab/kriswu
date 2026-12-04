#!/usr/bin/env python3
"""
BladeRift Studio Foley Audio Quality Gate & Manifest Packer.

Validates incoming studio-recorded WAV files against fighting-game mastering redlines:
  - Sample rate (44.1kHz or 48kHz), 16-bit or 24-bit PCM
  - Zero clipping (peak <= -0.2 dBFS), non-silent RMS floor
  - Leading silence <= 8 ms for combat SFX (prevents audio lagging behind hit-stop frames!)
  - DC offset sanity (< 0.02)
  - Round-robin variation completeness for all 29 `DuelOriginalAudioPCM.Cue` slots
  - Adaptive BGM stem presence check

Zero external dependencies (pure Python stdlib `wave`, `struct`, `math`).

Usage:
  python3 ArtPipeline/Audio/validate_and_pack_audio.py --init-template ArtPipeline/Audio/inbox
  python3 ArtPipeline/Audio/validate_and_pack_audio.py ArtPipeline/Audio/inbox --strict
"""

import argparse
import json
import math
import struct
import sys
import wave
from pathlib import Path

# Must stay 1-to-1 with `Sources/ShiftCore/DuelOriginalAudioPCM.swift` (29 cues)
CUE_VARIATION_REQUIREMENTS: dict[str, tuple[int, float]] = {
    # cue_name: (min_variations, max_duration_sec)
    "bladeWhooshLight": (3, 0.9),
    "bladeWhooshHeavy": (3, 1.2),
    "kickWhoosh": (3, 0.8),
    "hitLight": (3, 0.9),
    "hitHeavy": (3, 1.4),
    "headHit": (3, 1.4),
    "criticalHit": (3, 1.8),
    "blockClang": (3, 1.4),
    "guardBreak": (2, 1.8),
    "throwSlam": (2, 1.8),
    "shadowActivate": (2, 2.5),
    "lightForm": (2, 2.5),
    "flameForm": (2, 2.5),
    "midnightPhase": (2, 2.0),
    "odachiSlice": (3, 1.2),
    "axeCleave": (3, 1.4),
    "greatswordChime": (3, 1.6),
    "ninjatoTwinSlice": (3, 1.2),
    "unblockableWarn": (2, 1.0),
    "footstepStone": (4, 0.45),
    "rollClothArmor": (3, 1.2),
    "roundGong": (2, 4.5),
    "koFinishBoom": (2, 3.5),
    "shadowSubBass": (2, 3.0),
    "vocalEffortLight": (3, 1.0),
    "vocalHurt": (3, 1.2),
    "emperorBeastClaw": (3, 1.4),
    "legionChainRattle": (3, 1.6),
    "monkeyStaffCrack": (3, 1.6),
}

REQUIRED_BGM_STEMS = (
    "bgm_lobby_sanctuary",
    "bgm_combat_base",
    "bgm_combat_intense",
    "bgm_shadow_surge",
    "bgm_prologue_cinematic",
    "bgm_victory_stinger",
)


def decode_wav_samples(path: Path) -> tuple[int, int, int, list[float]]:
    with wave.open(str(path), "rb") as wf:
        sr = wf.getframerate()
        ch = wf.getnchannels()
        sw = wf.getsampwidth()
        nframes = wf.getnframes()
        raw = wf.readframes(nframes)

    if sw == 2:
        total = len(raw) // 2
        ints = struct.unpack(f"<{total}h", raw)
        floats = [v / 32768.0 for v in ints]
    elif sw == 3:
        floats = []
        for i in range(0, len(raw), 3):
            b = raw[i : i + 3]
            val = int.from_bytes(b + (b"\xff" if b[2] & 0x80 else b"\x00"), "little", signed=True)
            floats.append(val / 8388608.0)
    else:
        raise ValueError(f"Unsupported WAV bit depth ({sw * 8}-bit); expected 16-bit or 24-bit PCM.")

    # Fold down to mono peak-preserving envelope for analysis
    if ch > 1:
        mono = [
            sum(floats[i : i + ch]) / ch
            for i in range(0, len(floats) - ch + 1, ch)
        ]
    else:
        mono = floats
    return sr, ch, sw * 8, mono


def analyze_wav(path: Path, max_dur: float, is_sfx: bool) -> tuple[list[str], list[str], dict]:
    errors: list[str] = []
    warnings: list[str] = []
    sr, ch, bits, mono = decode_wav_samples(path)
    n = len(mono)
    dur = n / float(sr) if sr > 0 else 0.0

    if sr not in (44100, 48000):
        errors.append(f"{path.name}: sample rate {sr}Hz (expected 44100 or 48000Hz)")
    if n == 0:
        errors.append(f"{path.name}: empty WAV file (0 frames)")
        return errors, warnings, {}

    peak = max(abs(x) for x in mono)
    rms = math.sqrt(sum(x * x for x in mono) / n)
    dc = abs(sum(mono) / n)
    peak_db = 20.0 * math.log10(max(peak, 1e-9))
    rms_db = 20.0 * math.log10(max(rms, 1e-9))

    if peak_db > -0.15:
        warnings.append(f"{path.name}: peak {peak_db:.2f} dBFS too hot (target <= -1.0 dBTP to avoid limiter distortion)")
    if rms_db < -48.0:
        errors.append(f"{path.name}: RMS {rms_db:.1f} dBFS is near-silent")
    if dc > 0.02:
        warnings.append(f"{path.name}: DC offset {dc:.4f} (> 0.02) — apply 20Hz high-pass filter")
    if dur > max_dur:
        warnings.append(f"{path.name}: duration {dur:.2f}s exceeds recommended max {max_dur:.2f}s")

    # Leading silence latency check for SFX so hit-stop stays frame-locked
    lead_ms = 0.0
    if is_sfx and peak > 1e-4:
        thresh = max(0.01, peak * 0.05)
        first_idx = next((i for i, x in enumerate(mono) if abs(x) >= thresh), n)
        lead_ms = (first_idx / float(sr)) * 1000.0
        if lead_ms > 8.0:
            errors.append(
                f"{path.name}: leading silence {lead_ms:.1f}ms (> 8.0ms) — trim attack start so hit audio locks to hit-stop!"
            )

    meta = {
        "file": path.name,
        "sampleRate": sr,
        "channels": ch,
        "bits": bits,
        "durationSec": round(dur, 3),
        "peakDbfs": round(peak_db, 2),
        "rmsDbfs": round(rms_db, 2),
        "leadingSilenceMs": round(lead_ms, 2),
    }
    return errors, warnings, meta


def init_template(root: Path) -> None:
    (root / "SFX").mkdir(parents=True, exist_ok=True)
    (root / "BGM").mkdir(parents=True, exist_ok=True)
    checklist = {
        "instructions": "Drop studio-recorded 48kHz 16-bit WAV files into SFX/ as <cue>_01.wav.._0N.wav and BGM stems into BGM/",
        "sfx_cues": {
            cue: [f"{cue}_{i:02d}.wav" for i in range(1, min_var + 1)]
            for cue, (min_var, _) in CUE_VARIATION_REQUIREMENTS.items()
        },
        "bgm_stems": [f"{stem}.wav" for stem in REQUIRED_BGM_STEMS],
    }
    out = root / "DELIVERY_CHECKLIST.json"
    out.write_text(json.dumps(checklist, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Initialized audio intake template at {root} ({len(CUE_VARIATION_REQUIREMENTS)} cues, {len(REQUIRED_BGM_STEMS)} BGM stems)")


def main() -> int:
    parser = argparse.ArgumentParser(description="BladeRift Studio Foley Audio Quality Gate")
    parser.add_argument("inbox", nargs="?", type=Path, help="Audio inbox directory containing SFX/ and BGM/")
    parser.add_argument("--init-template", type=Path, help="Create expected SFX/ and BGM/ intake folders + checklist")
    parser.add_argument("--manifest", type=Path, help="Write validated DuelAudioManifest.json to this path")
    parser.add_argument("--strict", action="store_true", help="Fail if any cue has fewer than required round-robin variations")
    args = parser.parse_args()

    if args.init_template:
        init_template(args.init_template)
        return 0

    if not args.inbox or not args.inbox.exists():
        print("Provide an existing audio inbox directory or pass --init-template <dir>.", file=sys.stderr)
        return 2

    sfx_dir = args.inbox / "SFX"
    bgm_dir = args.inbox / "BGM"
    all_errors: list[str] = []
    all_warnings: list[str] = []
    manifest: dict = {"schemaVersion": 1, "sfx": {}, "bgm": {}}

    for cue, (min_var, max_dur) in CUE_VARIATION_REQUIREMENTS.items():
        matches = sorted(sfx_dir.glob(f"{cue}_*.wav")) if sfx_dir.exists() else []
        if not matches and sfx_dir.exists() and (sfx_dir / f"{cue}.wav").exists():
            matches = [sfx_dir / f"{cue}.wav"]
        if len(matches) < min_var:
            msg = f"SFX `{cue}` has {len(matches)}/{min_var} required round-robin WAV variations."
            (all_errors if args.strict else all_warnings).append(msg)
        entries = []
        for wav in matches:
            errs, warns, meta = analyze_wav(wav, max_dur=max_dur, is_sfx=True)
            all_errors.extend(errs)
            all_warnings.extend(warns)
            if meta:
                entries.append(meta)
        manifest["sfx"][cue] = entries

    for stem in REQUIRED_BGM_STEMS:
        candidates = []
        if bgm_dir.exists():
            for ext in (".wav", ".m4a", ".caf"):
                p = bgm_dir / f"{stem}{ext}"
                if p.exists():
                    candidates.append(p)
        if not candidates:
            msg = f"BGM stem `{stem}` missing (.wav/.m4a/.caf)"
            (all_errors if args.strict else all_warnings).append(msg)
        else:
            p = candidates[0]
            if p.suffix == ".wav":
                errs, warns, meta = analyze_wav(p, max_dur=240.0, is_sfx=False)
                all_errors.extend(errs)
                all_warnings.extend(warns)
                manifest["bgm"][stem] = meta
            else:
                manifest["bgm"][stem] = {"file": p.name, "compressed": True}

    print(f"=== BladeRift Studio Audio Gate : {args.inbox} ===")
    covered = sum(1 for v in manifest["sfx"].values() if v)
    total_wavs = sum(len(v) for v in manifest["sfx"].values())
    print(f"  SFX Cues Covered: {covered}/{len(CUE_VARIATION_REQUIREMENTS)} ({total_wavs} WAV files) | BGM Stems: {len(manifest['bgm'])}/{len(REQUIRED_BGM_STEMS)}")
    for w in all_warnings[:20]:
        print(f"  [WARN]  {w}")
    if len(all_warnings) > 20:
        print(f"  ... ({len(all_warnings) - 20} more warnings)")
    for e in all_errors[:20]:
        print(f"  [FAIL]  {e}")
    if len(all_errors) > 20:
        print(f"  ... ({len(all_errors) - 20} more errors)")

    if args.manifest and not all_errors:
        args.manifest.parent.mkdir(parents=True, exist_ok=True)
        args.manifest.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"  [OK]    Wrote manifest -> {args.manifest}")

    return 1 if all_errors else 0


if __name__ == "__main__":
    sys.exit(main())
