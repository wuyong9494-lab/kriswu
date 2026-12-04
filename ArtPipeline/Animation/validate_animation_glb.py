#!/usr/bin/env python3
"""
BladeRift Animation & Rig Quality Gate Validator.

Automatically rejects hero GLB assets that cause puppet motion, stiff cardboard capes,
missing paired throw/hit animations, empty 0-key tracks (such as Beast's broken skill2/ultimate),
low-coverage dead joints, or legacy third-party naming.

Usage:
  python3 ArtPipeline/Animation/validate_animation_glb.py hero.glb --profile compat
  python3 ArtPipeline/Animation/validate_animation_glb.py hero.glb --profile flagship --original-ip
"""

import argparse
import json
import struct
import sys
from pathlib import Path

CORE_CLIPS = {
    "idle", "walk", "backstep", "guard", "jump",
    "dash_forward", "dash_back", "roll_forward", "roll_back",
    "light1", "light2", "finisher", "heavy",
    "kick", "kick_forward", "kick_up", "kick_down", "kick_back",
    "hit", "hit_head", "hit_low", "knockdown", "getup", "wakeup_kick",
    "throw", "skill1", "skill2", "ultimate",
}

FLAGSHIP_EXTRA_CLIPS = {
    "intro_salute",
    "weapon_forward", "weapon_up", "weapon_down", "weapon_back",
    "throw_front_atk", "throw_front_vic", "throw_back_atk", "throw_back_vic",
    "guard_block_recoil", "parry_deflect_recoil", "guard_break_stagger",
    "wall_splat_impact", "air_launch_juggle",
    "ground_roll_recovery", "ko_dramatic_fall", "victory", "showroom_flourish",
}

LEGACY_FORBIDDEN_SUBSTRINGS = (
    "w_odati_",
    "mat_shogun_",
    "mat_emperor_",
    "mat_monkey_king_",
    "mat_legion_king_",
    "_gsj",
)

CLOTH_KEYWORDS = ("cloak", "cape", "cloth", "sash", "skirt", "belt", "tie", "rope", "ribbon")


def load_glb_json(path: Path) -> dict:
    raw = path.read_bytes()
    if len(raw) < 20 or raw[:4] != b"glTF":
        raise ValueError(f"{path} is not a valid binary glTF (.glb) file")
    jlen, jtype = struct.unpack("<II", raw[12:20])
    if jtype != 0x4E4F534A:
        raise ValueError(f"{path} missing JSON chunk")
    return json.loads(raw[20 : 20 + jlen].decode("utf-8"))


def audit_glb(path: Path, profile: str, original_ip: bool) -> tuple[list[str], list[str], dict]:
    errors: list[str] = []
    warnings: list[str] = []
    gltf = load_glb_json(path)

    nodes = gltf.get("nodes", [])
    skins = gltf.get("skins", [])
    meshes = gltf.get("meshes", [])
    materials = gltf.get("materials", [])
    accessors = gltf.get("accessors", [])
    animations = gltf.get("animations", [])

    if not skins:
        errors.append("Missing glTF skin — hero mesh is not rigged.")
        joint_indices: list[int] = []
    else:
        joint_indices = skins[0].get("joints", [])
    joint_names = [nodes[i].get("name", f"node_{i}") for i in joint_indices if i < len(nodes)]
    joint_set = set(joint_indices)

    # 1. Explicit TANGENT check
    has_all_tangents = True
    for mi, mesh in enumerate(meshes):
        for pi, prim in enumerate(mesh.get("primitives", [])):
            attrs = prim.get("attributes", {})
            if "NORMAL" in attrs and "TEXCOORD_0" in attrs and "TANGENT" not in attrs:
                has_all_tangents = False
                msg = f"Mesh[{mi}].prim[{pi}] missing explicit TANGENT (MikkTSpace) attribute."
                if profile == "flagship":
                    errors.append(msg)
                else:
                    warnings.append(msg)

    # 2. Original IP naming hygiene
    if original_ip:
        mat_names = [m.get("name", "") for m in materials]
        for label, names in (("joint", joint_names), ("material", mat_names)):
            bad = [n for n in names if any(f in n.lower() for f in LEGACY_FORBIDDEN_SUBSTRINGS)]
            if bad:
                errors.append(f"Legacy third-party {label} naming detected ({len(bad)}): {bad[:5]}")
        br_joints = [n for n in joint_names if n.startswith("br_")]
        if len(br_joints) < 18:
            errors.append(
                f"Expected standardized BladeRift `br_*` humanoid rig (>=18 br_ joints), found only {len(br_joints)}."
            )

    # 3. Soft cape / cloth chain check (exclude weapon tassel bones like w_odati_rope*)
    cloth_joints = [
        n for n in joint_names
        if any(k in n.lower() for k in CLOTH_KEYWORDS) and not n.lower().startswith("w_")
    ]
    if len(cloth_joints) < 4:
        msg = (
            f"Only {len(cloth_joints)} cloth/cape/sash joints found ({cloth_joints}) — "
            "requires >=4 chained cloth joints so capes/sashes do not move like rigid cardboard."
        )
        if profile == "flagship":
            errors.append(msg)
        else:
            warnings.append(msg)

    # 4. Animation inventory & per-clip engineering audit
    anim_map = {}
    empty_clips = []
    low_fps_clips = []
    low_cov_clips = []

    for anim in animations:
        name = (anim.get("name") or "").strip()
        anim_map[name] = anim
        channels = anim.get("channels", [])
        samplers = anim.get("samplers", [])
        if not channels or not samplers:
            empty_clips.append(name)
            continue

        max_keys = 0
        max_dur = 0.0
        for s in samplers:
            acc = accessors[s["input"]]
            cnt = int(acc.get("count", 0))
            t_min = float(acc.get("min", [0.0])[0]) if acc.get("min") else 0.0
            t_max = float(acc.get("max", [0.0])[0]) if acc.get("max") else 0.0
            if cnt > max_keys:
                max_keys = cnt
            if (t_max - t_min) > max_dur:
                max_dur = t_max - t_min

        if max_keys < 6 or max_dur <= 0.01:
            empty_clips.append(f"{name}(keys={max_keys},dur={max_dur:.2f}s)")
            continue

        effective_fps = (max_keys - 1) / max_dur if max_dur > 0 else 0.0
        min_fps = 28.0 if profile == "flagship" else 22.0
        if effective_fps < min_fps:
            low_fps_clips.append(f"{name}({effective_fps:.1f}fps)")

        # Check percentage of rigged joints actually driven by this clip
        animated_nodes = {ch.get("target", {}).get("node") for ch in channels}
        driven_joints = len(animated_nodes & joint_set)
        cov = driven_joints / max(1, len(joint_set))
        if cov < 0.35:
            low_cov_clips.append(f"{name}({driven_joints}/{len(joint_set)}={cov*100:.0f}%)")

    if empty_clips:
        errors.append(f"Empty or degenerate animation tracks ({len(empty_clips)}): {empty_clips}")
    if low_fps_clips:
        msg = f"Low keyframe sampling rate clips ({len(low_fps_clips)}): {low_fps_clips[:8]}"
        (errors if profile == "flagship" else warnings).append(msg)
    if low_cov_clips:
        msg = (
            f"Under-animated skeleton clips (<35% joints driven — causes frozen limbs/claws) "
            f"({len(low_cov_clips)}): {low_cov_clips[:6]}"
        )
        (errors if profile == "flagship" else warnings).append(msg)

    # Required clip coverage
    required = set(CORE_CLIPS)
    if profile == "flagship":
        required |= FLAGSHIP_EXTRA_CLIPS
        required.discard("throw")  # Replaced by paired throw_front_atk/vic + throw_back_atk/vic
    missing = sorted(c for c in required if c not in anim_map)
    if missing:
        errors.append(f"Missing required {profile} clips ({len(missing)}): {missing[:14]}" + (" ..." if len(missing) > 14 else ""))

    summary = {
        "file": path.name,
        "joints": len(joint_names),
        "cloth_joints": len(cloth_joints),
        "animations": len(animations),
        "explicit_tangents": has_all_tangents,
        "errors": len(errors),
        "warnings": len(warnings),
    }
    return errors, warnings, summary


def main() -> int:
    parser = argparse.ArgumentParser(description="BladeRift Animation & Rig Quality Gate")
    parser.add_argument("glb", type=Path, help="Path to hero .glb file")
    parser.add_argument("--profile", choices=["compat", "flagship"], default="flagship")
    parser.add_argument("--original-ip", action="store_true", help="Enforce 100% original br_* rig & material naming")
    args = parser.parse_args()

    errors, warnings, summary = audit_glb(args.glb, args.profile, args.original_ip)
    print(f"=== BladeRift Animation Gate [{args.profile}] : {summary['file']} ===")
    print(
        f"  Joints: {summary['joints']} | Cloth joints: {summary['cloth_joints']} | "
        f"Clips: {summary['animations']} | Explicit TANGENT: {summary['explicit_tangents']}"
    )
    for w in warnings:
        print(f"  [WARN]  {w}")
    for e in errors:
        print(f"  [FAIL]  {e}")
    if not errors and not warnings:
        print("  [PASS]  Zero animation/rig errors and zero warnings!")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
