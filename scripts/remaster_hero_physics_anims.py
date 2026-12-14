#!/usr/bin/env python3
"""
Wave-1 True Physics & Anti-Stiffness GLB Animation Remaster (`Build 755`).

Fixes every remaining frozen/robotic animation clip directly inside all 5 hero GLBs
in `kriswu-duel-private-assets/duel-all4-new-heroes-pack.zip` while keeping all meshes,
skins, UVs, tangents, and textures bit-for-bit untouched:

1. `guard` (SunDeng & LiuQuanwei): removes the mismatched 77° leg-stagger graft from
   WuYong and replaces it with a grounded, planted athletic guard stance + living
   martial tension across pelvis, spine, arms, and forearms.
2. `idle` (all 5 GLBs): upgrades static 1-3° mannequin idle loops into authentic
   martial-arts weight-shift cadence (pelvis subtle front-back & vertical athletic
   spring, knee micro-absorption, ribcage breath, weapon poise & head focus, <0.02° seam).
3. `walk` & `backstep` (all 5 GLBs): infuses biomechanical hip-yaw & opposing chest/
   shoulder counter-rotation + arm momentum synchronized to the stride cycle.
4. `hit`, `hit_head`, `hit_low` (all 5 GLBs): unfreezes `pelvis`, `forearm_r`, and
   `arm_l/arm_r` (in `hit_low`) with real impact recoil, dip, and damped recovery.
5. `knockdown` (all 5 GLBs): eliminates the rigid bowling-pin fall (`thigh=0°, calf=0°,
   forearm=0°`) by authoring articulated knee flexion, asymmetric thigh collapse,
   forearm impact brace, and head settle (seamlessly paired with runtime 14-node XPBD
   Articulated Ragdoll Physics in Unity).
6. `victory` (all 5 GLBs): unfreezes lower body & off-arm with heroic stance settle.
"""

import math
import sys
import zipfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))

import remaster_glb_aaa as base


def blend_quat_additive_periodic(ch, dur, axis, amp_deg, phase_rad=0.0, harm2=0.12, cycles=1.0):
    """Add a C1-periodic sinusoidal delta rotation in local bone space (exact seam closure)."""
    times, vals = ch[3], ch[4]
    if not times or not vals:
        return
    # Ensure sufficient keyframe resolution for smooth 60fps spline
    if len(times) < 24:
        t0, t1 = times[0], max(times[-1], times[0] + max(0.35, dur))
        n = max(36, int(round((t1 - t0) * 60.0)) + 1)
        nt = [t0 + (t1 - t0) * i / (n - 1) for i in range(n)]
        nv = [base.sample_quat_catmull_rom(times, vals, t, periodic=True) for t in nt]
        times, vals = nt, nv
    t0 = times[0]
    span = max(1e-5, times[-1] - t0)
    out = []
    for t, q in zip(times, vals):
        u = (t - t0) / span
        w = 2.0 * math.pi * cycles * u + phase_rad
        # Subtract frame-0 value if we want exact 0 at u=0 & u=1? No, periodic w(0)==w(1) automatically closes seam!
        deg = amp_deg * (math.sin(w) + harm2 * math.sin(2.0 * w))
        dq = base.q_from_axis_angle(axis, deg)
        out.append(base.q_norm(base.q_mul(q, dq)))
    out[-1] = out[0]
    ch[3] = times
    ch[4] = base.align_hemisphere(out)


def blend_trans_additive_periodic(ch, dur, amp_xyz, phase_rad=0.0, cycles=1.0):
    """Add a C1-periodic sinusoidal translation offset (meters) with exact loop seam closure."""
    times, vals = ch[3], ch[4]
    if not times or not vals:
        return
    if len(times) < 24:
        t0, t1 = times[0], max(times[-1], times[0] + max(0.35, dur))
        n = max(36, int(round((t1 - t0) * 60.0)) + 1)
        nt = [t0 + (t1 - t0) * i / (n - 1) for i in range(n)]
        nv = [base.sample_vec3_catmull_rom(times, vals, t, periodic=True) for t in nt]
        times, vals = nt, nv
    t0 = times[0]
    span = max(1e-5, times[-1] - t0)
    ax, ay, az = amp_xyz
    out = []
    for t, p in zip(times, vals):
        u = (t - t0) / span
        w = 2.0 * math.pi * cycles * u + phase_rad
        s1 = math.sin(w)
        s2 = math.sin(2.0 * w)
        # Y bobs at 2x weight-transfer frequency (down on each foot shift), Z/X shift at 1x
        out.append((
            p[0] + ax * s1,
            p[1] + ay * s2,
            p[2] + az * s1,
        ))
    out[-1] = out[0]
    ch[3] = times
    ch[4] = out


def blend_quat_impulse(ch, dur, axis, peak_deg, peak_u=0.22, settle_deg=0.0, secondary_ring=-0.20):
    """Add a ballistic hit/collapse/victory curve: fast ramp to peak_u, damped overshoot/settle."""
    times, vals = ch[3], ch[4]
    if not times or not vals:
        return
    if len(times) < 20:
        t0, t1 = times[0], max(times[-1], times[0] + max(0.35, dur))
        n = max(32, int(round((t1 - t0) * 60.0)) + 1)
        nt = [t0 + (t1 - t0) * i / (n - 1) for i in range(n)]
        nv = [base.sample_quat_catmull_rom(times, vals, t, periodic=False) for t in nt]
        times, vals = nt, nv
    t0 = times[0]
    span = max(1e-5, times[-1] - t0)
    out = []
    for t, q in zip(times, vals):
        u = max(0.0, min(1.0, (t - t0) / span))
        if u <= peak_u:
            s = u / max(1e-4, peak_u)
            # Fast ballistic snap-in (ease-out cubic)
            env = 1.0 - (1.0 - s) ** 3
            deg = peak_deg * env
        else:
            s = (u - peak_u) / max(1e-4, 1.0 - peak_u)
            # Damped spring recovery from peak_deg to settle_deg with subtle counter-ring
            decay = math.exp(-3.4 * s)
            ring = math.cos(s * math.pi * 1.45)
            osc = decay * (ring if secondary_ring < 0 else abs(ring))
            deg = settle_deg + (peak_deg - settle_deg) * (osc * (1.0 - s) + (1.0 - s) ** 2 * 0.25)
            # Ensure clean arrival at settle_deg at u=1
            deg = deg * (1.0 - s ** 4) + settle_deg * (s ** 4)
        dq = base.q_from_axis_angle(axis, deg)
        out.append(base.q_norm(base.q_mul(q, dq)))
    ch[3] = times
    ch[4] = base.align_hemisphere(out)


def blend_trans_impulse(ch, dur, peak_xyz, peak_u=0.24, settle_xyz=(0.0, 0.0, 0.0)):
    times, vals = ch[3], ch[4]
    if not times or not vals:
        return
    if len(times) < 20:
        t0, t1 = times[0], max(times[-1], times[0] + max(0.35, dur))
        n = max(32, int(round((t1 - t0) * 60.0)) + 1)
        nt = [t0 + (t1 - t0) * i / (n - 1) for i in range(n)]
        nv = [base.sample_vec3_catmull_rom(times, vals, t, periodic=False) for t in nt]
        times, vals = nt, nv
    t0 = times[0]
    span = max(1e-5, times[-1] - t0)
    out = []
    for t, p in zip(times, vals):
        u = max(0.0, min(1.0, (t - t0) / span))
        if u <= peak_u:
            s = u / max(1e-4, peak_u)
            env = 1.0 - (1.0 - s) ** 3
            w = env
        else:
            s = (u - peak_u) / max(1e-4, 1.0 - peak_u)
            w = (1.0 - s) ** 2
        out.append((
            p[0] + settle_xyz[0] * (1.0 - w) + peak_xyz[0] * w if u > peak_u else p[0] + peak_xyz[0] * w,
            p[1] + settle_xyz[1] * (1.0 - w) + peak_xyz[1] * w if u > peak_u else p[1] + peak_xyz[1] * w,
            p[2] + settle_xyz[2] * (1.0 - w) + peak_xyz[2] * w if u > peak_u else p[2] + peak_xyz[2] * w,
        ))
    ch[3] = times
    ch[4] = out


def blend_quat_collapse(ch, dur, axis, impact_deg, settle_deg, impact_u=0.52):
    """Articulated knockdown/collapse curve: bends smoothly during fall, peaks on stone impact, relaxes into sprawled rest."""
    times, vals = ch[3], ch[4]
    if not times or not vals:
        return
    if len(times) < 24:
        t0, t1 = times[0], max(times[-1], times[0] + max(0.50, dur))
        n = max(42, int(round((t1 - t0) * 60.0)) + 1)
        nt = [t0 + (t1 - t0) * i / (n - 1) for i in range(n)]
        nv = [base.sample_quat_catmull_rom(times, vals, t, periodic=False) for t in nt]
        times, vals = nt, nv
    t0 = times[0]
    span = max(1e-5, times[-1] - t0)
    out = []
    for t, q in zip(times, vals):
        u = max(0.0, min(1.0, (t - t0) / span))
        if u <= impact_u:
            s = u / max(1e-4, impact_u)
            # Smooth gravity acceleration curve into stone impact
            env = s * s * (3.0 - 2.0 * s)
            deg = impact_deg * env
        else:
            s = (u - impact_u) / max(1e-4, 1.0 - impact_u)
            # Ground bounce rebound -> settle into relaxed articulated sprawl
            bounce = math.sin(s * math.pi) * math.exp(-2.8 * s) * (impact_deg - settle_deg) * 0.35
            smooth = s * s * (3.0 - 2.0 * s)
            deg = impact_deg + (settle_deg - impact_deg) * smooth + bounce
        dq = base.q_from_axis_angle(axis, deg)
        out.append(base.q_norm(base.q_mul(q, dq)))
    ch[3] = times
    ch[4] = base.align_hemisphere(out)


def remaster_hero_physics(hero_filename, glb_bytes):
    gltf, bin_chunk = base.parse_glb(glb_bytes)
    clips = base.extract_clips(gltf, bin_chunk)

    low_name = hero_filename.lower()
    is_wu = "wuyong" in low_name
    is_xu = "xuxiao" in low_name
    is_sun = "sundeng" in low_name
    is_liu = "liuquanwei" in low_name and "beast" not in low_name
    is_beast = "beast" in low_name

    by_norm = {c["norm"]: c for c in clips}
    idle_clip = by_norm.get("idle")
    idle_map = {(c[1], c[2]): c for c in idle_clip["channels"]} if idle_clip else {}

    stats = {
        "idle_upgraded": 0,
        "walk_torque": 0,
        "guard_fixed": 0,
        "hit_unfrozen": 0,
        "knockdown_articulated": 0,
        "victory_unfrozen": 0,
    }

    for clip in clips:
        cn = clip["norm"]
        chs = clip["channels"]
        ch_map = {(c[1], c[2]): c for c in chs}
        dur = 1.0
        for c in chs:
            if c[3]:
                dur = max(dur, c[3][-1] - c[3][0])

        # ---------------- 1. IDLE: Living Athletic Martial-Arts Weight-Transfer Cadence ----------------
        if cn == "idle":
            stats["idle_upgraded"] += 1
            # Hero-distinct martial rhythm
            amp_scale = 1.15 if is_sun else (1.10 if is_beast else (1.05 if is_liu else (0.95 if is_xu else 1.00)))
            pel_t = ch_map.get(("pelvis", "translation"))
            if pel_t is not None:
                # Subtle front-to-back weight shift (2.0cm) + athletic vertical knee bounce (2.2cm)
                blend_trans_additive_periodic(pel_t, dur, (0.008 * amp_scale, 0.022 * amp_scale, 0.020 * amp_scale), phase_rad=0.0, cycles=1.0)
            idle_rot_spec = {
                "pelvis":     ((0.15, 0.85, 0.50), 3.6 * amp_scale, 0.0,  0.10),
                "stomach":    ((0.10, -0.55, 0.83), 4.4 * amp_scale, 0.35, 0.12),
                "chest":      ((-0.35, -0.45, 0.82), 5.2 * amp_scale, 0.65, 0.10),
                "neck":       ((0.20, 0.40, 0.89), 2.4 * amp_scale, 0.85, 0.0),
                "head":       ((0.15, 0.65, -0.74), 3.2 * amp_scale, 0.95, 0.0),
                "clavicle_l": ((-0.15, 0.25, 0.96), 4.5 * amp_scale, 0.90, 0.0),
                "clavicle_r": ((-0.25, -0.25, 0.93), 4.8 * amp_scale, 1.05, 0.0),
                "arm_l":      ((0.35, 0.30, 0.89), 5.4 * amp_scale, 1.15, 0.08),
                "arm_r":      ((0.30, -0.25, 0.92), 5.8 * amp_scale, 1.30, 0.08),
                "forearm_l":  ((0.85, 0.15, 0.50), 5.2 * amp_scale, 1.55, 0.0),
                "forearm_r":  ((0.85, -0.15, 0.50), 6.2 * amp_scale, 1.70, 0.0),
                "thigh_l":    ((0.92, -0.10, 0.38), 4.2 * amp_scale, 0.0,  0.15),
                "calf_l":     ((1.00, 0.00, 0.00), 6.2 * amp_scale, 0.05, 0.15),
                "thigh_r":    ((0.92, 0.10, -0.38), 4.2 * amp_scale, 0.25, 0.15),
                "calf_r":     ((1.00, 0.00, 0.00), 6.2 * amp_scale, 0.30, 0.15),
            }
            for bname, (ax, amp, ph, h2) in idle_rot_spec.items():
                c = ch_map.get((bname, "rotation"))
                if c is not None:
                    blend_quat_additive_periodic(c, dur, ax, amp, ph, h2, cycles=1.0)

        # ---------------- 2. WALK & BACKSTEP: Biomechanical Hip-Shoulder Counter-Torque ----------------
        elif cn in ("walk", "backstep"):
            stats["walk_torque"] += 1
            cycles = 2.0 if cn == "backstep" else 1.0
            walk_spec = {
                "pelvis":     ((0.12, 0.96, 0.25), 7.5, 0.0,  0.08),
                "stomach":    ((0.08, -0.88, 0.46), 5.8, 0.20, 0.08),
                "chest":      ((-0.18, -0.92, 0.35), 7.2, 0.45, 0.06),
                "head":       ((0.10, 0.94, -0.32), 4.8, 0.65, 0.0),
                "clavicle_l": ((0.15, -0.60, 0.78), 5.5, 0.50, 0.0),
                "clavicle_r": ((0.15, 0.60, 0.78), 5.5, 0.50, 0.0),
                "arm_l":      ((0.45, -0.35, 0.82), 8.2, 0.70, 0.0),
                "arm_r":      ((0.40, 0.35, 0.84), 7.4, 0.85, 0.0),
                "forearm_l":  ((0.88, 0.10, 0.46), 7.5, 1.05, 0.0),
                "forearm_r":  ((0.88, -0.10, 0.46), 6.8, 1.15, 0.0),
            }
            for bname, (ax, amp, ph, h2) in walk_spec.items():
                c = ch_map.get((bname, "rotation"))
                if c is not None and base.rot_range_deg(c[4]) < 14.0:
                    blend_quat_additive_periodic(c, dur, ax, amp, ph, h2, cycles=cycles)

        # ---------------- 3. GUARD: Kill SunDeng/LiuQuanwei 77° Leg-Stagger Glitch & Unfreeze Upper Body ----------------
        elif cn == "guard" and (is_sun or is_liu):
            stats["guard_fixed"] += 1
            # Replace mismatched transplanted 77° legs with stable planted martial guard stance from idle[0] + tense knee brace!
            for leg_b in ("thigh_l", "calf_l", "foot_l", "toe_l", "thigh_r", "calf_r", "foot_r", "toe_r",
                          "thigh_l_root", "thigh_r_root", "thigh_twist_l", "thigh_twist_r", "butt_l", "butt_r"):
                tc = ch_map.get((leg_b, "rotation"))
                ic = idle_map.get((leg_b, "rotation"))
                if tc is None or ic is None or not ic[4]:
                    continue
                q_base = ic[4][0]
                # Athletic defensive crouch brace on thighs/calves
                if leg_b in ("thigh_l", "thigh_r"):
                    q_base = base.q_norm(base.q_mul(q_base, base.q_from_axis_angle((0.95, 0.0, 0.30 if leg_b.endswith("_l") else -0.30), -9.0)))
                elif leg_b in ("calf_l", "calf_r"):
                    q_base = base.q_norm(base.q_mul(q_base, base.q_from_axis_angle((1.0, 0.0, 0.0), 14.0)))
                n_kf = max(36, int(round(dur * 60.0)) + 1)
                tc[3] = [dur * i / (n_kf - 1) for i in range(n_kf)]
                tc[4] = [q_base] * n_kf

            # Add tense living martial-arts guard poise across whole body (zero frozen bones, 0.00° loop seam!)
            guard_living = {
                "pelvis":     ((0.10, 0.45, 0.89), 3.2, 0.0,  0.0),
                "stomach":    ((0.10, -0.25, 0.96), 4.2, 0.25, 0.0),
                "chest":      ((-0.35, -0.20, 0.91), 4.8, 0.50, 0.0),
                "head":       ((0.15, 0.30, -0.94), 2.8, 0.75, 0.0),
                "clavicle_l": ((0.00, 0.20, 0.98), 4.0, 0.60, 0.0),
                "clavicle_r": ((0.00, -0.20, 0.98), 4.2, 0.70, 0.0),
                "arm_l":      ((0.40, 0.25, 0.88), 5.2, 0.80, 0.0),
                "arm_r":      ((0.40, -0.25, 0.88), 5.8, 0.90, 0.0),
                "forearm_l":  ((0.88, 0.15, 0.45), 5.4, 1.05, 0.0),
                "forearm_r":  ((0.88, -0.15, 0.45), 6.0, 1.15, 0.0),
                "thigh_l":    ((0.95, 0.00, 0.30), 3.4, 0.05, 0.0),
                "calf_l":     ((1.00, 0.00, 0.00), 4.8, 0.10, 0.0),
                "thigh_r":    ((0.95, 0.00, -0.30), 3.4, 0.15, 0.0),
                "calf_r":     ((1.00, 0.00, 0.00), 4.8, 0.20, 0.0),
            }
            for bname, (ax, amp, ph, h2) in guard_living.items():
                c = ch_map.get((bname, "rotation"))
                if c is not None:
                    blend_quat_additive_periodic(c, dur, ax, amp, ph, h2, cycles=1.0)
            pel_t = ch_map.get(("pelvis", "translation"))
            if pel_t is not None:
                blend_trans_additive_periodic(pel_t, dur, (0.005, 0.016, 0.012), phase_rad=0.0, cycles=1.0)

        # ---------------- 4. HIT / HIT_HEAD / HIT_LOW: Unfreeze Pelvis, Arms & Forearms ----------------
        elif cn in ("hit", "hit_head", "hit_low"):
            stats["hit_unfrozen"] += 1
            is_head = (cn == "hit_head")
            is_low = (cn == "hit_low")
            pel_t = ch_map.get(("pelvis", "translation"))
            if pel_t is not None:
                # Physical pelvis knockback dip & rebound
                dip_y = -0.085 if is_low else (-0.045 if is_head else -0.062)
                back_z = -0.075 if is_low else -0.095
                blend_trans_impulse(pel_t, dur, (0.015, dip_y, back_z), peak_u=0.24)

            hit_impulses = {
                "pelvis":    ((0.20, 0.55, 0.81), 15.0 if is_low else (11.5 if is_head else 13.5), 0.20),
                "forearm_r": ((0.88, -0.20, 0.43), 26.0 if not is_low else 22.0, 0.28),
                "forearm_l": ((0.88, 0.20, 0.43), 24.0, 0.30),
                "thigh_l":   ((0.95, 0.00, 0.30), -18.0 if is_low else -9.0, 0.22),
                "calf_l":    ((1.00, 0.00, 0.00), 26.0 if is_low else 15.0, 0.25),
                "thigh_r":   ((0.95, 0.00, -0.30), -11.0 if is_low else -7.5, 0.26),
                "calf_r":    ((1.00, 0.00, 0.00), 18.0 if is_low else 13.0, 0.28),
            }
            if is_low:
                hit_impulses["arm_l"] = ((0.45, 0.35, 0.82), 26.0, 0.24)
                hit_impulses["arm_r"] = ((0.45, -0.35, 0.82), 24.0, 0.26)
            for bname, (ax, peak_deg, pu) in hit_impulses.items():
                c = ch_map.get((bname, "rotation"))
                if c is not None and (base.rot_range_deg(c[4]) < 12.0 or bname in ("pelvis", "forearm_r", "arm_l", "arm_r")):
                    blend_quat_impulse(c, dur, ax, peak_deg, peak_u=pu, settle_deg=0.0)

        # ---------------- 5. KNOCKDOWN: Kill Rigid Bowling-Pin Fall (Articulated Legs & Arms!) ----------------
        elif cn == "knockdown":
            stats["knockdown_articulated"] += 1
            kd_spec = {
                "thigh_l":    ((0.92, -0.18, 0.34), -34.0, -18.0, 0.48),
                "calf_l":     ((1.00, 0.00, 0.00),   56.0,  26.0, 0.56),
                "foot_l":     ((1.00, 0.00, 0.00),   24.0,  14.0, 0.62),
                "thigh_r":    ((0.92, 0.22, -0.32), -22.0, -10.0, 0.54),
                "calf_r":     ((1.00, 0.00, 0.00),   40.0,  18.0, 0.60),
                "foot_r":     ((1.00, 0.00, 0.00),   18.0,  10.0, 0.66),
                "forearm_r":  ((0.85, -0.25, 0.46),  38.0,  24.0, 0.52),
                "forearm_l":  ((0.85, 0.25, 0.46),   34.0,  20.0, 0.56),
                "arm_l":      ((0.40, 0.40, 0.82),   28.0,  16.0, 0.46),
                "neck":       ((0.20, 0.20, 0.96),  -16.0,  -6.0, 0.50),
                "head":       ((0.25, -0.30, 0.92), -22.0,  -8.0, 0.58),
            }
            for bname, (ax, imp_deg, set_deg, imp_u) in kd_spec.items():
                c = ch_map.get((bname, "rotation"))
                if c is not None and (base.rot_range_deg(c[4]) < 15.0 or bname in ("thigh_l", "calf_l", "thigh_r", "calf_r", "forearm_r", "forearm_l")):
                    blend_quat_collapse(c, dur, ax, imp_deg, set_deg, impact_u=imp_u)

        # ---------------- 6. VICTORY: Unfreeze Lower Body & Off-Arm Weight Shift ----------------
        elif cn == "victory":
            stats["victory_unfrozen"] += 1
            vic_spec = {
                "pelvis":  ((0.15, 0.85, 0.50), 9.5, 4.5, 0.36),
                "arm_l":   ((0.40, 0.35, 0.85), 16.0, 8.0, 0.40),
                "thigh_l": ((0.95, -0.10, 0.30), -7.5, -4.0, 0.34),
                "calf_l":  ((1.00, 0.00, 0.00), 11.0, 6.0, 0.36),
                "thigh_r": ((0.95, 0.10, -0.30), 6.5, 3.5, 0.38),
                "calf_r":  ((1.00, 0.00, 0.00), 8.5, 4.5, 0.40),
            }
            for bname, (ax, peak_deg, set_deg, pu) in vic_spec.items():
                c = ch_map.get((bname, "rotation"))
                if c is not None and base.rot_range_deg(c[4]) < 5.0:
                    blend_quat_impulse(c, dur, ax, peak_deg, peak_u=pu, settle_deg=set_deg)

        # Enforce exact periodic closure on looping clips
        is_loop = cn in base.LOOP_CLIPS
        if is_loop and (cn != "guard" or is_sun or is_liu):
            for c in chs:
                if c[2] == "rotation" and len(c[4]) >= 3 and base.q_angle_deg(c[4][0], c[4][-1]) > 0.25:
                    c[4] = base.close_cyclic_seam(c[3], c[4], "rotation")
                elif c[2] == "translation" and len(c[4]) >= 3:
                    p0, pn = c[4][0], c[4][-1]
                    if math.sqrt((p0[0] - pn[0]) ** 2 + (p0[1] - pn[1]) ** 2 + (p0[2] - pn[2]) ** 2) > 0.001:
                        c[4] = base.close_cyclic_seam(c[3], c[4], "translation")

        # Resample modified clips cleanly at 60 FPS with C1 Catmull-Rom
        if cn in ("idle", "walk", "backstep", "guard", "hit", "hit_head", "hit_low", "knockdown", "victory"):
            for c in chs:
                nt, nv = base.resample_channel_60fps(c[3], c[4], c[2], periodic=is_loop, target_fps=60.0)
                c[3] = nt
                c[4] = nv

    # ---------------- Rebuild Clean 4-Byte-Aligned GLB Buffer (Bit-Identical Non-Anim Data) ----------------
    non_anim_accessors = set()
    for m in gltf.get("meshes", []):
        for prim in m.get("primitives", []):
            if "indices" in prim:
                non_anim_accessors.add(prim["indices"])
            for v in prim.get("attributes", {}).values():
                non_anim_accessors.add(v)
            for t in prim.get("targets", []):
                for v in t.values():
                    non_anim_accessors.add(v)
    for sk in gltf.get("skins", []):
        if "inverseBindMatrices" in sk:
            non_anim_accessors.add(sk["inverseBindMatrices"])

    kept_bvs = set()
    for acc_idx in non_anim_accessors:
        bv_idx = gltf["accessors"][acc_idx].get("bufferView")
        if bv_idx is not None:
            kept_bvs.add(bv_idx)
    for img in gltf.get("images", []):
        if "bufferView" in img:
            kept_bvs.add(img["bufferView"])

    new_bin = bytearray()
    new_bvs = []
    old_to_new_bv = {}
    for old_idx in sorted(kept_bvs):
        bv = dict(gltf["bufferViews"][old_idx])
        old_off = bv.get("byteOffset", 0)
        old_len = bv["byteLength"]
        while len(new_bin) % 4 != 0:
            new_bin.append(0)
        bv["byteOffset"] = len(new_bin)
        new_bin.extend(bin_chunk[old_off:old_off + old_len])
        old_to_new_bv[old_idx] = len(new_bvs)
        new_bvs.append(bv)

    new_accs = []
    old_to_new_acc = {}
    for old_idx in sorted(non_anim_accessors):
        acc = dict(gltf["accessors"][old_idx])
        if "bufferView" in acc:
            acc["bufferView"] = old_to_new_bv[acc["bufferView"]]
        old_to_new_acc[old_idx] = len(new_accs)
        new_accs.append(acc)

    for m in gltf.get("meshes", []):
        for prim in m.get("primitives", []):
            if "indices" in prim:
                prim["indices"] = old_to_new_acc[prim["indices"]]
            for k in list(prim.get("attributes", {}).keys()):
                prim["attributes"][k] = old_to_new_acc[prim["attributes"][k]]
            for t in prim.get("targets", []):
                for k in list(t.keys()):
                    t[k] = old_to_new_acc[t[k]]
    for sk in gltf.get("skins", []):
        if "inverseBindMatrices" in sk:
            sk["inverseBindMatrices"] = old_to_new_acc[sk["inverseBindMatrices"]]
    for img in gltf.get("images", []):
        if "bufferView" in img:
            img["bufferView"] = old_to_new_bv[img["bufferView"]]

    import struct as st_mod

    def add_float_accessor(vals, acc_type):
        while len(new_bin) % 4 != 0:
            new_bin.append(0)
        start = len(new_bin)
        if acc_type == "SCALAR":
            for v in vals:
                new_bin.extend(st_mod.pack("<f", float(v)))
            mn = [float(min(vals))]
            mx = [float(max(vals))]
        elif acc_type == "VEC3":
            for v in vals:
                new_bin.extend(st_mod.pack("<fff", float(v[0]), float(v[1]), float(v[2])))
            mn = [float(min(v[k] for v in vals)) for k in range(3)]
            mx = [float(max(v[k] for v in vals)) for k in range(3)]
        elif acc_type == "VEC4":
            for v in vals:
                new_bin.extend(st_mod.pack("<ffff", float(v[0]), float(v[1]), float(v[2]), float(v[3])))
            mn = [float(min(v[k] for v in vals)) for k in range(4)]
            mx = [float(max(v[k] for v in vals)) for k in range(4)]
        else:
            raise ValueError(acc_type)
        bv_idx = len(new_bvs)
        new_bvs.append({"buffer": 0, "byteOffset": start, "byteLength": len(new_bin) - start})
        acc_idx = len(new_accs)
        new_accs.append({
            "bufferView": bv_idx,
            "componentType": 5126,
            "count": len(vals),
            "type": acc_type,
            "min": mn,
            "max": mx,
        })
        return acc_idx

    new_anims = []
    time_cache = {}
    for clip in clips:
        samplers = []
        channels = []
        for nidx, bname, path, times, vals in clip["channels"]:
            if not times or not vals:
                continue
            tkey = (len(times), round(times[0], 5), round(times[-1], 5))
            if tkey not in time_cache:
                time_cache[tkey] = add_float_accessor(times, "SCALAR")
            in_acc = time_cache[tkey]
            out_type = "VEC4" if path == "rotation" else "VEC3"
            out_acc = add_float_accessor(vals, out_type)
            s_idx = len(samplers)
            samplers.append({"input": in_acc, "interpolation": "LINEAR", "output": out_acc})
            channels.append({"sampler": s_idx, "target": {"node": nidx, "path": path}})
        new_anims.append({"name": clip["name"], "channels": channels, "samplers": samplers})

    gltf["bufferViews"] = new_bvs
    gltf["accessors"] = new_accs
    gltf["animations"] = new_anims
    out_bytes = base.pack_glb(gltf, bytes(new_bin))
    return out_bytes, stats


def main():
    in_zip = Path(sys.argv[1])
    out_zip = Path(sys.argv[2])
    out_zip.parent.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(in_zip, "r") as zf:
        entries = {name: zf.read(name) for name in zf.namelist()}

    hero_files = [
        "DuelChar_wuYong.glb",
        "DuelChar_xuXiao.glb",
        "DuelChar_sunDeng.glb",
        "DuelChar_liuQuanwei.glb",
        "DuelChar_liuQuanwei_beast.glb",
    ]
    for hf in hero_files:
        before_mb = len(entries[hf]) / 1024 / 1024
        remastered, stats = remaster_hero_physics(hf, entries[hf])
        after_mb = len(remastered) / 1024 / 1024
        entries[hf] = remastered
        print(f"[PhysicsRemaster] {hf:30s} {before_mb:5.2f}MB -> {after_mb:5.2f}MB | {stats}")

    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zout:
        for name in sorted(entries.keys()):
            zout.writestr(name, entries[name])

    print(f"\nWrote physics-remastered pack: {out_zip} ({out_zip.stat().st_size / 1024 / 1024:.2f} MB)")


if __name__ == "__main__":
    main()
