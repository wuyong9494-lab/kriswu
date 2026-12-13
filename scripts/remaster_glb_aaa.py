#!/usr/bin/env python3
"""
Layer-B 3A GLB Animation Remaster Pipeline for BladeRift / ShiftReminder.

Fixes root-cause asset stiffness directly inside all 5 hero GLBs:
1. Transplants intact full-body martial-arts leg curves (thigh/calf/foot/toe) from
   DuelChar_wuYong.glb into 56 paralyzed-leg clips across SunDeng, LiuQuanwei,
   LiuQuanwei_beast, and XuXiao (exact identical rest-pose skeleton).
2. Revives frozen mannequin idle/guard clips (LiuQuanwei, SunDeng) and eliminates
   45..168 deg guard & 18..40 deg walk/backstep loop-seam teleport pops via C1
   periodic cyclic closure.
3. Infuses grounded knee-buckle & shoulder recoil absorption into paralyzed hit*
   and victory clips.
4. Enforces quaternion double-cover hemisphere continuity and upsamples all dynamic
   combat/locomotion curves from choppy 30 FPS LINEAR to 60 FPS C1 Catmull-Rom
   cubic quaternion/translation splines while compacting static channels & sharing
   timestamp accessors (keeps pack size compact and Unity load fast).
"""

import json
import math
import os
import struct
import sys
import zipfile
from pathlib import Path


# ---------------- Quaternion & Spline Math ----------------

def q_norm(q):
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w)
    if n < 1e-12:
        return (0.0, 0.0, 0.0, 1.0)
    return (x / n, y / n, z / n, w / n)


def q_dot(a, b):
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]


def q_conj(q):
    return (-q[0], -q[1], -q[2], q[3])


def q_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def q_from_axis_angle(axis, deg):
    rad = math.radians(deg) * 0.5
    s = math.sin(rad)
    c = math.cos(rad)
    ax, ay, az = axis
    ln = math.sqrt(ax * ax + ay * ay + az * az)
    if ln < 1e-12:
        return (0.0, 0.0, 0.0, 1.0)
    return (ax / ln * s, ay / ln * s, az / ln * s, c)


def q_angle_deg(a, b):
    d = min(1.0, max(0.0, abs(q_dot(a, b))))
    return 2.0 * math.degrees(math.acos(d))


def q_slerp(a, b, t):
    d = q_dot(a, b)
    if d < 0.0:
        b = (-b[0], -b[1], -b[2], -b[3])
        d = -d
    if d > 0.9995:
        return q_norm((
            a[0] + t * (b[0] - a[0]),
            a[1] + t * (b[1] - a[1]),
            a[2] + t * (b[2] - a[2]),
            a[3] + t * (b[3] - a[3]),
        ))
    theta = math.acos(min(1.0, d))
    s = math.sin(theta)
    w0 = math.sin((1.0 - t) * theta) / s
    w1 = math.sin(t * theta) / s
    return q_norm((
        w0 * a[0] + w1 * b[0],
        w0 * a[1] + w1 * b[1],
        w0 * a[2] + w1 * b[2],
        w0 * a[3] + w1 * b[3],
    ))


def q_log(q):
    """Logarithm of unit quaternion -> pure imaginary 3-vector (axis * half_angle)."""
    q = q_norm(q)
    if q[3] < 0.0:
        q = (-q[0], -q[1], -q[2], -q[3])
    vlen = math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2])
    if vlen < 1e-8:
        return (0.0, 0.0, 0.0)
    ang = math.atan2(vlen, q[3])
    s = ang / vlen
    return (q[0] * s, q[1] * s, q[2] * s)


def q_exp(v):
    """Exponential of pure imaginary 3-vector -> unit quaternion."""
    vx, vy, vz = v
    theta = math.sqrt(vx * vx + vy * vy + vz * vz)
    if theta < 1e-8:
        return q_norm((vx, vy, vz, 1.0))
    s = math.sin(theta) / theta
    return (vx * s, vy * s, vz * s, math.cos(theta))


def align_hemisphere(quats):
    if not quats:
        return []
    out = [q_norm(quats[0])]
    for i in range(1, len(quats)):
        q = q_norm(quats[i])
        if q_dot(out[-1], q) < 0.0:
            q = (-q[0], -q[1], -q[2], -q[3])
        out.append(q)
    return out


def sample_quat_catmull_rom(times, quats, t, periodic=False):
    """C1-continuous Catmull-Rom quaternion spline in local tangent space."""
    n = len(times)
    if n == 0:
        return (0.0, 0.0, 0.0, 1.0)
    if n == 1 or t <= times[0]:
        return quats[0]
    if t >= times[-1]:
        return quats[-1]

    # Binary search segment i where times[i] <= t <= times[i+1]
    lo, hi = 0, n - 2
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if times[mid] <= t:
            lo = mid
        else:
            hi = mid - 1
    i = lo
    dt = times[i + 1] - times[i]
    if dt < 1e-7:
        return quats[i]
    u = max(0.0, min(1.0, (t - times[i]) / dt))

    q1 = quats[i]
    q2 = quats[i + 1]
    if q_dot(q1, q2) < 0.0:
        q2 = (-q2[0], -q2[1], -q2[2], -q2[3])

    if periodic and n >= 3:
        q0 = quats[i - 1] if i > 0 else quats[n - 2]
        q3 = quats[i + 2] if i + 2 < n else quats[1]
    else:
        q0 = quats[i - 1] if i > 0 else q1
        q3 = quats[i + 2] if i + 2 < n else q2

    if q_dot(q0, q1) < 0.0:
        q0 = (-q0[0], -q0[1], -q0[2], -q0[3])
    if q_dot(q2, q3) < 0.0:
        q3 = (-q3[0], -q3[1], -q3[2], -q3[3])

    # Local tangent-space cubic Hermite anchored at q1 (exact pass-through at u=0 and u=1, zero overshoot oscillation!)
    inv_q1 = q_conj(q1)
    v0 = q_log(q_mul(inv_q1, q0))
    v2 = q_log(q_mul(inv_q1, q2))
    v3 = q_log(q_mul(inv_q1, q3))

    # Centripetal-damped Catmull-Rom tangents (0.45 tension avoids ringing on sharp combat peaks!)
    m1 = tuple(0.45 * (v2[k] - v0[k]) for k in range(3))
    m2 = tuple(0.45 * (v3[k] - 0.0) for k in range(3))

    u2 = u * u
    u3 = u2 * u
    h10 = u3 - 2.0 * u2 + u
    h01 = -2.0 * u3 + 3.0 * u2
    h11 = u3 - u2
    v = tuple(h10 * m1[k] + h01 * v2[k] + h11 * m2[k] for k in range(3))
    return q_norm(q_mul(q1, q_exp(v)))


def sample_vec3_catmull_rom(times, vecs, t, periodic=False):
    n = len(times)
    if n == 0:
        return (0.0, 0.0, 0.0)
    if n == 1 or t <= times[0]:
        return vecs[0]
    if t >= times[-1]:
        return vecs[-1]
    lo, hi = 0, n - 2
    while lo < hi:
        mid = (lo + hi + 1) // 2
        if times[mid] <= t:
            lo = mid
        else:
            hi = mid - 1
    i = lo
    dt = times[i + 1] - times[i]
    if dt < 1e-7:
        return vecs[i]
    u = max(0.0, min(1.0, (t - times[i]) / dt))

    p1 = vecs[i]
    p2 = vecs[i + 1]
    if periodic and n >= 3:
        p0 = vecs[i - 1] if i > 0 else vecs[n - 2]
        p3 = vecs[i + 2] if i + 2 < n else vecs[1]
    else:
        p0 = vecs[i - 1] if i > 0 else p1
        p3 = vecs[i + 2] if i + 2 < n else p2

    m1 = tuple(0.45 * (p2[k] - p0[k]) for k in range(3))
    m2 = tuple(0.45 * (p3[k] - p1[k]) for k in range(3))
    u2 = u * u
    u3 = u2 * u
    h00 = 2.0 * u3 - 3.0 * u2 + 1.0
    h10 = u3 - 2.0 * u2 + u
    h01 = -2.0 * u3 + 3.0 * u2
    h11 = u3 - u2
    return tuple(h00 * p1[k] + h10 * m1[k] + h01 * p2[k] + h11 * m2[k] for k in range(3))


# ---------------- GLB I/O ----------------

def parse_glb(data):
    magic, version, length = struct.unpack_from("<III", data, 0)
    assert magic == 0x46546C67 and version == 2, "Invalid GLB header"
    jlen, jtype = struct.unpack_from("<II", data, 12)
    assert jtype == 0x4E4F534A
    gltf = json.loads(data[20:20 + jlen].decode("utf-8"))
    b_off = 20 + jlen
    blen, btype = struct.unpack_from("<II", data, b_off)
    assert btype == 0x004E4942
    bin_chunk = data[b_off + 8:b_off + 8 + blen]
    return gltf, bin_chunk


def read_accessor_floats(gltf, bin_chunk, acc_idx):
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    cnt = acc["count"]
    comps = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    stride = bv.get("byteStride", comps * 4)
    fmt = "<" + ("f" * comps)
    out = []
    for i in range(cnt):
        vals = struct.unpack_from(fmt, bin_chunk, off + i * stride)
        out.append(vals[0] if comps == 1 else vals)
    return out


def pack_glb(gltf, bin_bytes):
    # Ensure 4-byte padding on both JSON and BIN chunks
    gltf["buffers"][0]["byteLength"] = len(bin_bytes)
    jbytes = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    jpad = (4 - (len(jbytes) % 4)) % 4
    jbytes += b" " * jpad

    bpad = (4 - (len(bin_bytes) % 4)) % 4
    bin_padded = bin_bytes + (b"\x00" * bpad)

    total_len = 12 + 8 + len(jbytes) + 8 + len(bin_padded)
    header = struct.pack("<III", 0x46546C67, 2, total_len)
    jhdr = struct.pack("<II", len(jbytes), 0x4E4F534A)
    bhdr = struct.pack("<II", len(bin_padded), 0x004E4942)
    return header + jhdr + jbytes + bhdr + bin_padded


def norm_clip_name(raw):
    s = raw.strip().lower()
    for suf in (
        "_liuquanwei_beast_rig", "_beast_rig",
        "_wuyong_rig", "_xuxiao_rig", "_sundeng_rig", "_liuquanwei_rig",
        "_rig", "_armature",
    ):
        if s.endswith(suf):
            s = s[:-len(suf)]
            break
    return s


# ---------------- Animation Extraction & Remastering ----------------

LEG_DONOR_BONES = {
    "thigh_l", "thigh_twist_l", "calf_l", "foot_l", "toe_l",
    "thigh_r", "thigh_twist_r", "calf_r", "foot_r", "toe_r",
}
CORE_LEG_CHECK = ("calf_l", "foot_l", "thigh_r", "calf_r", "foot_r")
LOOP_CLIPS = {"idle", "walk", "backstep", "guard", "monkey_climb_stance"}


def extract_clips(gltf, bin_chunk):
    """Returns dict[anim_index] -> {'name', 'norm', 'channels': [(node_idx, bone_name, path, times, vals)]}."""
    nodes = gltf.get("nodes", [])
    clips = []
    for a in gltf.get("animations", []):
        chs = []
        for ch in a.get("channels", []):
            tgt = ch.get("target", {})
            if "node" not in tgt or "path" not in tgt:
                continue
            nidx = tgt["node"]
            path = tgt["path"]
            bname = nodes[nidx].get("name", "")
            samp = a["samplers"][ch["sampler"]]
            times = read_accessor_floats(gltf, bin_chunk, samp["input"])
            vals = read_accessor_floats(gltf, bin_chunk, samp["output"])
            if path == "rotation":
                vals = align_hemisphere(vals)
            chs.append([nidx, bname, path, list(times), list(vals)])
        clips.append({
            "name": a.get("name", "clip"),
            "norm": norm_clip_name(a.get("name", "")),
            "channels": chs,
        })
    return clips


def rot_range_deg(vals):
    if len(vals) <= 1:
        return 0.0
    q0 = vals[0]
    return max(q_angle_deg(q0, v) for v in vals)


def vec3_range(vals):
    if len(vals) <= 1:
        return 0.0
    p0 = vals[0]
    return max(math.sqrt((v[0] - p0[0]) ** 2 + (v[1] - p0[1]) ** 2 + (v[2] - p0[2]) ** 2) for v in vals)


def resample_channel_60fps(times, vals, path, periodic=False, target_fps=60.0):
    if not times or len(times) <= 1:
        return times, vals
    t0 = times[0]
    t1 = times[-1]
    dur = t1 - t0
    if dur < 0.01:
        return times, vals

    if path == "rotation":
        if rot_range_deg(vals) < 0.12:
            q0 = q_norm(vals[0])
            return [t0, t1], [q0, q0]
        vals = align_hemisphere(vals)
        steps = max(len(times), int(round(dur * target_fps)) + 1)
        steps = min(steps, 360)
        new_t = [t0 + dur * i / (steps - 1) for i in range(steps)]
        new_v = [sample_quat_catmull_rom(times, vals, tk, periodic=periodic) for tk in new_t]
        if periodic:
            new_v[-1] = new_v[0]
        return new_t, align_hemisphere(new_v)

    if path in ("translation", "scale"):
        eps = 0.0006 if path == "translation" else 0.0005
        if vec3_range(vals) < eps:
            return [t0, t1], [vals[0], vals[0]]
        steps = max(len(times), int(round(dur * target_fps)) + 1)
        steps = min(steps, 360)
        new_t = [t0 + dur * i / (steps - 1) for i in range(steps)]
        new_v = [sample_vec3_catmull_rom(times, vals, tk, periodic=periodic) for tk in new_t]
        if periodic:
            new_v[-1] = new_v[0]
        return new_t, new_v

    return times, vals


def close_cyclic_seam(times, vals, path):
    """Distribute wrap discrepancy smoothly across [0..1] via 0.5*(1-cos(pi*u)) so frame 0 == frame N-1."""
    n = len(vals)
    if n < 3:
        return vals
    if path == "rotation":
        vals = align_hemisphere(vals)
        q0 = vals[0]
        qn = vals[-1]
        if q_angle_deg(q0, qn) < 0.05:
            vals[-1] = q0
            return vals
        dq = q_mul(q_conj(qn), q0)
        if dq[3] < 0.0:
            dq = (-dq[0], -dq[1], -dq[2], -dq[3])
        out = []
        for i, q in enumerate(vals):
            u = i / (n - 1)
            w = 0.5 * (1.0 - math.cos(math.pi * u))
            corr = q_slerp((0.0, 0.0, 0.0, 1.0), dq, w)
            out.append(q_norm(q_mul(q, corr)))
        out[-1] = out[0]
        return align_hemisphere(out)
    elif path == "translation":
        p0 = vals[0]
        pn = vals[-1]
        dp = (p0[0] - pn[0], p0[1] - pn[1], p0[2] - pn[2])
        if math.sqrt(dp[0] ** 2 + dp[1] ** 2 + dp[2] ** 2) < 1e-5:
            vals[-1] = p0
            return vals
        out = []
        for i, p in enumerate(vals):
            u = i / (n - 1)
            w = 0.5 * (1.0 - math.cos(math.pi * u))
            out.append((p[0] + dp[0] * w, p[1] + dp[1] * w, p[2] + dp[2] * w))
        out[-1] = out[0]
        return out
    return vals


def smooth_tail_to_start(times, vals, path, tail_start_frac=0.52):
    """Used for guard clips: preserve [0..tail_start_frac] blockstun range, then smoothly return to frame 0."""
    n = len(vals)
    if n < 4:
        return vals
    t0, t1 = times[0], times[-1]
    dur = max(1e-5, t1 - t0)
    if path == "rotation":
        vals = align_hemisphere(vals)
        q0 = vals[0]
        out = []
        for i, q in enumerate(vals):
            u = (times[i] - t0) / dur
            if u <= tail_start_frac:
                out.append(q)
            else:
                v = (u - tail_start_frac) / (1.0 - tail_start_frac)
                s = v * v * (3.0 - 2.0 * v)
                out.append(q_slerp(q, q0, s))
        out[-1] = out[0]
        return align_hemisphere(out)
    elif path == "translation":
        p0 = vals[0]
        out = []
        for i, p in enumerate(vals):
            u = (times[i] - t0) / dur
            if u <= tail_start_frac:
                out.append(p)
            else:
                v = (u - tail_start_frac) / (1.0 - tail_start_frac)
                s = v * v * (3.0 - 2.0 * v)
                out.append((
                    p[0] + (p0[0] - p[0]) * s,
                    p[1] + (p0[1] - p[1]) * s,
                    p[2] + (p0[2] - p[2]) * s,
                ))
        out[-1] = out[0]
        return out
    return vals


def apply_periodic_living_layer(ch, dur, axis, amp_deg, phase_rad=0.0, harmonics2=0.0):
    """Layers C-infinity periodic sin(2*pi*u) delta rotation preserving frame 0 == frame N-1 exactly."""
    nidx, bname, path, times, vals = ch
    if path != "rotation":
        return
    steps = max(len(times), int(round(dur * 60.0)) + 1)
    steps = max(32, min(steps, 180))
    t0 = times[0] if times else 0.0
    new_t = [t0 + dur * i / (steps - 1) for i in range(steps)]
    base_vals = [sample_quat_catmull_rom(times, vals, tk, periodic=True) for tk in new_t] if len(times) > 1 else [vals[0]] * steps
    s0 = math.sin(phase_rad) + harmonics2 * math.sin(2.0 * phase_rad)
    new_v = []
    for i in range(steps):
        u = i / (steps - 1)
        w = (math.sin(2.0 * math.pi * u + phase_rad) + harmonics2 * math.sin(4.0 * math.pi * u + 2.0 * phase_rad)) - s0
        dq = q_from_axis_angle(axis, amp_deg * w)
        new_v.append(q_norm(q_mul(base_vals[i], dq)))
    new_v[-1] = new_v[0]
    ch[3] = new_t
    ch[4] = align_hemisphere(new_v)


def apply_hit_shock_layer(ch, axis, peak_deg):
    """Adds grounded impact shock absorption peaking at u=0.32 and easing cleanly to 0 at u=0 and u=1."""
    nidx, bname, path, times, vals = ch
    if path != "rotation" or len(times) < 2:
        return
    t0, t1 = times[0], times[-1]
    dur = max(0.25, t1 - t0)
    steps = max(len(times), int(round(dur * 60.0)) + 1)
    new_t = [t0 + dur * i / (steps - 1) for i in range(steps)]
    base_vals = [sample_quat_catmull_rom(times, vals, tk, periodic=False) for tk in new_t]
    new_v = []
    for i in range(steps):
        u = i / (steps - 1)
        # Fast shock intake (peaks at u~0.28), smooth athletic recovery to 0
        env = math.pow(math.sin(math.pi * u), 1.25) * math.exp(-1.1 * u) / 0.68
        dq = q_from_axis_angle(axis, peak_deg * env)
        new_v.append(q_norm(q_mul(base_vals[i], dq)))
    ch[3] = new_t
    ch[4] = align_hemisphere(new_v)


def remaster_hero_glb(hero_name, raw_bytes, donor_clips_by_norm):
    gltf, bin_chunk = parse_glb(raw_bytes)
    clips = extract_clips(gltf, bin_chunk)
    is_wu = "wuyong" in hero_name.lower()
    is_sun = "sundeng" in hero_name.lower()
    is_liu = "liuquanwei" in hero_name.lower() and "beast" not in hero_name.lower()

    stats = {
        "transplanted_clips": 0,
        "transplanted_channels": 0,
        "seams_closed": 0,
        "revived_clips": 0,
        "hit_legs_infused": 0,
        "upsampled_channels": 0,
        "compacted_static": 0,
    }

    for clip in clips:
        cn = clip["norm"]
        chs = clip["channels"]
        ch_by_bone_path = {(c[1], c[2]): c for c in chs}

        # Determine clip duration
        dur = 1.0
        for c in chs:
            if c[3]:
                dur = max(dur, c[3][-1] - c[3][0])

        # 1. Donor Leg Transplant (Fixes 56 paralyzed-leg clips across XuXiao/SunDeng/Liu/Beast!)
        if not is_wu and cn in donor_clips_by_norm:
            donor = donor_clips_by_norm[cn]
            donor_map = {(c[1], c[2]): c for c in donor["channels"]}
            dead_core = 0
            donor_live_core = 0
            for b in CORE_LEG_CHECK:
                tc = ch_by_bone_path.get((b, "rotation"))
                dc = donor_map.get((b, "rotation"))
                if tc is None or rot_range_deg(tc[4]) < 0.5:
                    dead_core += 1
                if dc is not None and rot_range_deg(dc[4]) > 4.0:
                    donor_live_core += 1

            if dead_core >= 4 and donor_live_core >= 4:
                did_clip = False
                for b in LEG_DONOR_BONES:
                    tc = ch_by_bone_path.get((b, "rotation"))
                    dc = donor_map.get((b, "rotation"))
                    if tc is None or dc is None:
                        continue
                    if rot_range_deg(tc[4]) < 0.5 and rot_range_deg(dc[4]) > 1.5:
                        d_times, d_vals = dc[3], dc[4]
                        d_dur = max(1e-5, d_times[-1] - d_times[0])
                        t0 = tc[3][0] if tc[3] else 0.0
                        t_dur = dur
                        # Remap donor timestamps proportionally to target clip duration
                        mapped_t = [t0 + (tk - d_times[0]) * (t_dur / d_dur) for tk in d_times]
                        tc[3] = mapped_t
                        tc[4] = list(d_vals)
                        stats["transplanted_channels"] += 1
                        did_clip = True
                if did_clip:
                    stats["transplanted_clips"] += 1

        # 2. Revive Frozen Mannequin `idle` (SunDeng & LiuQuanwei) & `guard` (all heroes)
        if cn == "idle" and (is_liu or is_sun):
            chest_ch = ch_by_bone_path.get(("chest", "rotation"))
            if chest_ch is None or rot_range_deg(chest_ch[4]) < 2.2:
                stats["revived_clips"] += 1
                spec = {
                    "pelvis": ((0.0, 0.25, 0.96), 1.5 if is_liu else 1.8, 0.0, 0.15),
                    "stomach": ((0.0, -0.10, 0.99), 2.2 if is_liu else 2.0, 0.25, 0.10),
                    "chest": ((-0.45, 0.05, 0.89), 2.7 if is_liu else 2.4, 0.55, 0.10),
                    "clavicle_l": ((-0.15, 0.10, 0.98), 2.6 if is_liu else 3.0, 0.85, 0.0),
                    "clavicle_r": ((-0.30, -0.10, 0.95), 2.6 if is_liu else 3.0, 0.95, 0.0),
                    "arm_l": ((0.35, 0.25, 0.90), 3.4 if is_liu else 3.8, 1.15, 0.0),
                    "arm_r": ((0.30, -0.20, 0.93), 3.8 if is_liu else 4.2, 1.25, 0.0),
                    "forearm_l": ((0.85, 0.10, 0.50), 4.0 if is_liu else 3.6, 1.55, 0.0),
                    "forearm_r": ((0.85, -0.10, 0.50), 4.2 if is_liu else 4.0, 1.65, 0.0),
                    "thigh_l": ((0.90, -0.10, 0.40), 1.8 if is_liu else 2.2, 0.0, 0.0),
                    "calf_l": ((1.0, 0.0, 0.0), 2.5 if is_liu else 3.2, 0.0, 0.0),
                    "thigh_r": ((0.90, 0.10, -0.40), 1.8 if is_liu else 2.2, 0.15, 0.0),
                    "calf_r": ((1.0, 0.0, 0.0), 2.5 if is_liu else 3.2, 0.15, 0.0),
                }
                for bname, (ax, amp, ph, h2) in spec.items():
                    c = ch_by_bone_path.get((bname, "rotation"))
                    if c is not None and rot_range_deg(c[4]) < 2.2:
                        apply_periodic_living_layer(c, dur, ax, amp, ph, h2)

        if cn == "guard":
            # If guard is frozen (SunDeng / LiuQuanwei), add tense living martial guard breath
            pel_ch = ch_by_bone_path.get(("pelvis", "rotation"))
            if pel_ch is not None and rot_range_deg(pel_ch[4]) < 1.0:
                stats["revived_clips"] += 1
                guard_spec = {
                    "stomach": ((0.0, 0.0, 1.0), 1.8, 0.0, 0.0),
                    "chest": ((-0.4, 0.0, 0.91), 2.2, 0.4, 0.0),
                    "clavicle_l": ((0.0, 0.0, 1.0), 2.1, 0.7, 0.0),
                    "clavicle_r": ((0.0, 0.0, 1.0), 2.1, 0.7, 0.0),
                    "forearm_l": ((0.9, 0.0, 0.4), 2.5, 1.0, 0.0),
                    "forearm_r": ((0.9, 0.0, -0.4), 2.5, 1.0, 0.0),
                    "calf_l": ((1.0, 0.0, 0.0), 1.9, 0.0, 0.0),
                    "calf_r": ((1.0, 0.0, 0.0), 1.9, 0.0, 0.0),
                }
                for bname, (ax, amp, ph, h2) in guard_spec.items():
                    c = ch_by_bone_path.get((bname, "rotation"))
                    if c is not None and rot_range_deg(c[4]) < 2.0:
                        apply_periodic_living_layer(c, dur, ax, amp, ph, h2)
            else:
                # Non-looping guard clip (WuYong / XuXiao / Beast): preserve 0..38% blockstun range, ease tail to frame 0!
                for c in chs:
                    if c[2] in ("rotation", "translation"):
                        c[4] = smooth_tail_to_start(c[3], c[4], c[2], tail_start_frac=0.45)
                stats["seams_closed"] += 1

        # 3. Infuse Grounded Knee-Buckle & Clavicle Recoil into Paralyzed `hit`, `hit_head`, `hit_low`, `victory`
        if cn in ("hit", "hit_head", "hit_low"):
            calf_l = ch_by_bone_path.get(("calf_l", "rotation"))
            if calf_l is not None and rot_range_deg(calf_l[4]) < 0.5:
                stats["hit_legs_infused"] += 1
                is_low = (cn == "hit_low")
                hit_spec = {
                    "calf_l": ((1.0, 0.0, 0.0), 14.0 if is_low else 10.5),
                    "calf_r": ((1.0, 0.0, 0.0), 12.0 if is_low else 9.0),
                    "thigh_l": ((0.95, 0.0, 0.30), -8.5 if is_low else -5.5),
                    "thigh_r": ((0.95, 0.0, -0.30), -6.5 if is_low else -4.5),
                    "clavicle_l": ((0.0, 0.2, 0.98), 7.5),
                    "clavicle_r": ((0.0, -0.2, 0.98), 7.5),
                }
                for bname, (ax, peak) in hit_spec.items():
                    c = ch_by_bone_path.get((bname, "rotation"))
                    if c is not None and rot_range_deg(c[4]) < 0.5:
                        apply_hit_shock_layer(c, ax, peak)

        if cn == "victory":
            clav_l = ch_by_bone_path.get(("clavicle_l", "rotation"))
            if clav_l is not None and rot_range_deg(clav_l[4]) < 0.8:
                for bname, ax, amp, ph in (
                    ("clavicle_l", (0.0, 0.1, 0.99), 2.5, 0.4),
                    ("clavicle_r", (0.0, -0.1, 0.99), 2.5, 0.5),
                    ("calf_l", (1.0, 0.0, 0.0), 2.0, 0.0),
                    ("calf_r", (1.0, 0.0, 0.0), 2.0, 0.1),
                ):
                    c = ch_by_bone_path.get((bname, "rotation"))
                    if c is not None and rot_range_deg(c[4]) < 0.8:
                        apply_periodic_living_layer(c, dur, ax, amp, ph, 0.0)

        # 4. Seamless C1 Cyclic Loop Closure on looping clips (eliminates 18..40 deg walk/backstep seam pops!)
        is_loop = cn in LOOP_CLIPS
        if is_loop and cn != "guard":
            seam_fixed_here = False
            for c in chs:
                if c[2] == "rotation" and len(c[4]) >= 3 and q_angle_deg(c[4][0], c[4][-1]) > 0.25:
                    c[4] = close_cyclic_seam(c[3], c[4], "rotation")
                    seam_fixed_here = True
                elif c[2] == "translation" and len(c[4]) >= 3:
                    p0, pn = c[4][0], c[4][-1]
                    if math.sqrt((p0[0] - pn[0]) ** 2 + (p0[1] - pn[1]) ** 2 + (p0[2] - pn[2]) ** 2) > 0.001:
                        c[4] = close_cyclic_seam(c[3], c[4], "translation")
                        seam_fixed_here = True
            if seam_fixed_here:
                stats["seams_closed"] += 1

        # 5. Upsample Dynamic Channels to 60 FPS C1 Catmull-Rom Cubic Splines & Compact Static Channels
        for c in chs:
            orig_len = len(c[3])
            nt, nv = resample_channel_60fps(c[3], c[4], c[2], periodic=is_loop, target_fps=60.0)
            c[3] = nt
            c[4] = nv
            if len(nt) > orig_len:
                stats["upsampled_channels"] += 1
            elif len(nt) == 2 and orig_len > 2:
                stats["compacted_static"] += 1

    # ---------------- Rebuild Clean 4-Byte-Aligned GLB Buffer ----------------
    # Identify all bufferViews & accessors used by NON-animation sections (meshes, skins, images)
    anim_accessors = set()
    for a in gltf.get("animations", []):
        for s in a.get("samplers", []):
            anim_accessors.add(s["input"])
            anim_accessors.add(s["output"])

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

    # Keep ALL non-animation bufferViews bit-for-bit verbatim, re-indexing cleanly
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

    # Keep ALL non-animation accessors with remapped bufferView indices
    new_accs = []
    old_to_new_acc = {}
    for old_idx in sorted(non_anim_accessors):
        acc = dict(gltf["accessors"][old_idx])
        if "bufferView" in acc:
            acc["bufferView"] = old_to_new_bv[acc["bufferView"]]
        old_to_new_acc[old_idx] = len(new_accs)
        new_accs.append(acc)

    # Remap mesh, skin, and image references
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

    # Helper to append a float array accessor (with deduplication for shared time grids)
    def add_float_accessor(vals, acc_type):
        while len(new_bin) % 4 != 0:
            new_bin.append(0)
        start = len(new_bin)
        if acc_type == "SCALAR":
            for v in vals:
                new_bin.extend(struct.pack("<f", float(v)))
            mn = [float(min(vals))]
            mx = [float(max(vals))]
        elif acc_type == "VEC3":
            for v in vals:
                new_bin.extend(struct.pack("<fff", float(v[0]), float(v[1]), float(v[2])))
            mn = [float(min(v[k] for v in vals)) for k in range(3)]
            mx = [float(max(v[k] for v in vals)) for k in range(3)]
        elif acc_type == "VEC4":
            for v in vals:
                new_bin.extend(struct.pack("<ffff", float(v[0]), float(v[1]), float(v[2]), float(v[3])))
            mn = [float(min(v[k] for v in vals)) for k in range(4)]
            mx = [float(max(v[k] for v in vals)) for k in range(4)]
        else:
            raise ValueError(acc_type)
        bv_idx = len(new_bvs)
        new_bvs.append({
            "buffer": 0,
            "byteOffset": start,
            "byteLength": len(new_bin) - start,
        })
        acc_idx = len(new_accs)
        new_accs.append({
            "bufferView": bv_idx,
            "componentType": 5126,  # FLOAT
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
            samplers.append({
                "input": in_acc,
                "interpolation": "LINEAR",
                "output": out_acc,
            })
            channels.append({
                "sampler": s_idx,
                "target": {"node": nidx, "path": path},
            })
        new_anims.append({
            "name": clip["name"],
            "channels": channels,
            "samplers": samplers,
        })

    gltf["bufferViews"] = new_bvs
    gltf["accessors"] = new_accs
    gltf["animations"] = new_anims
    out_bytes = pack_glb(gltf, bytes(new_bin))
    return out_bytes, stats


def main():
    in_zip = Path(sys.argv[1])
    out_zip = Path(sys.argv[2])
    out_zip.parent.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(in_zip, "r") as zf:
        entries = {name: zf.read(name) for name in zf.namelist()}

    # Extract WuYong intact donor clips first
    wu_gltf, wu_bin = parse_glb(entries["DuelChar_wuYong.glb"])
    wu_clips = extract_clips(wu_gltf, wu_bin)
    donor_by_norm = {c["norm"]: c for c in wu_clips}

    hero_files = [
        "DuelChar_wuYong.glb",
        "DuelChar_xuXiao.glb",
        "DuelChar_sunDeng.glb",
        "DuelChar_liuQuanwei.glb",
        "DuelChar_liuQuanwei_beast.glb",
    ]

    for hf in hero_files:
        before_mb = len(entries[hf]) / 1024 / 1024
        remastered, stats = remaster_hero_glb(hf, entries[hf], donor_by_norm)
        after_mb = len(remastered) / 1024 / 1024
        entries[hf] = remastered
        print(f"[Remastered] {hf:30s} {before_mb:5.2f}MB -> {after_mb:5.2f}MB | {stats}")

    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zout:
        for name in sorted(entries.keys()):
            zout.writestr(name, entries[name])

    print(f"\nWrote remastered pack: {out_zip} ({out_zip.stat().st_size / 1024 / 1024:.2f} MB)")


if __name__ == "__main__":
    main()
