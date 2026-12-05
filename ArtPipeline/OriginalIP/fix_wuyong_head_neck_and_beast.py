#!/usr/bin/env python3
"""
Surgical 3D GLB mesh, skinning, posture & skin-tone repair for `DuelChar_wuYong.glb` inside
`kriswu-duel-private-assets/duel-all4-new-heroes-pack.zip`:

1. Recedes the 277 leftover Shogun black cowl/hood vertices (`bone=neck`, Y=1.592..1.732) in
   `mesh[0]` (`skin_hero_Shogun_base_body`) cleanly down into a sleek samurai V/U collar opening
   (front Y<=1.592, back Y<=1.622), tucks interior stump cap vertices below the neckline, flares
   inner rim clearance around the neck cylinder, and transfers 65% of collar rim weight to `chest`
   so the armor collar stays anchored to the breastplate instead of swallowing Wu Yong's chin.
2. Anatomically seats `HeadDonorTop` (`mesh[7]`) at Liu Quanwei / Xu Xiao jaw height (scale 0.96,
   dY=-0.008m, dZ=+0.002m), tucks the 33 torn bottom neck-rim stragglers smoothly into the neck
   core, and cleans up neck/head boundary weights to eliminate 72-degree turn shear tears.
3. Rebuilds `WuYong_InnerNeckSeal` (`mesh[8]`) to match `LiuQuanwei_NeckBridge` anatomical rings
   (Y=1.500 -> 1.615 -> 1.728) with outward cylindrical normals and smooth chest -> neck -> head
   skinning weights so 7cm of natural human neck is cleanly visible above the samurai collar.
4. Straightens the Shogun helmet's baked +30.8° forward turtle-neck hunch on `node[2] neck` across
   all 36 animations to an upright heroic samurai posture (~+9°, matching Liu Quanwei's +5.4°) while
   applying exact inverse world-orientation compensation to `node[1] head` (`q_neck' * q_head' ==
   q_neck * q_head`) so Wu Yong's gaze angle is preserved identically while his head shifts ~5.2cm
   back squarely over his shoulders and spine.
5. Gently balances `WuYong_HighResSkinMat` (`WuYong_head_albedo_2k_warm`) from harsh orange-pumpkin
   toward natural warm East-Asian skin tone (matching Liu Quanwei & Xu Xiao while preserving dark
   hair/eyebrows/eyes untouched) and matches `WuYong_InnerNeckSealMat` to the corrected jaw albedo.
"""

import io
import json
import math
import struct
import zipfile
from pathlib import Path
from PIL import Image


# --- Quaternion helpers (glTF [x, y, z, w]) ---

def q_norm(q):
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w)
    if n < 1e-12:
        return (0.0, 0.0, 0.0, 1.0)
    return (x / n, y / n, z / n, w / n)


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


def q_rot_vec(q, v):
    qv = (v[0], v[1], v[2], 0.0)
    r = q_mul(q_mul(q, qv), q_conj(q))
    return (r[0], r[1], r[2])


def q_from_axis_angle(axis, rad):
    s = math.sin(rad * 0.5)
    c = math.cos(rad * 0.5)
    return q_norm((axis[0] * s, axis[1] * s, axis[2] * s, c))


def q_slerp(a, b, t):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    dot = ax * bx + ay * by + az * bz + aw * bw
    if dot < 0.0:
        bx, by, bz, bw = -bx, -by, -bz, -bw
        dot = -dot
    if dot > 0.9995:
        return q_norm((
            ax + (bx - ax) * t,
            ay + (by - ay) * t,
            az + (bz - az) * t,
            aw + (bw - aw) * t,
        ))
    theta0 = math.acos(max(-1.0, min(1.0, dot)))
    sin0 = math.sin(theta0)
    s0 = math.sin((1.0 - t) * theta0) / sin0
    s1 = math.sin(t * theta0) / sin0
    return q_norm((
        ax * s0 + bx * s1,
        ay * s0 + by * s1,
        az * s0 + bz * s1,
        aw * s0 + bw * s1,
    ))


def sample_quat_track(times, quats, t):
    if len(quats) == 1 or t <= times[0]:
        return quats[0]
    if t >= times[-1]:
        return quats[-1]
    lo, hi = 0, len(times) - 1
    while lo + 1 < hi:
        mid = (lo + hi) // 2
        if times[mid] <= t:
            lo = mid
        else:
            hi = mid
    span = times[hi] - times[lo]
    alpha = 0.0 if span <= 1e-9 else (t - times[lo]) / span
    return q_slerp(quats[lo], quats[hi], alpha)


def srgb_to_linear(c255: float) -> float:
    c = max(0.0, min(1.0, c255 / 255.0))
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def balance_wuyong_skin_jpeg(raw_jpeg: bytes):
    """Gently cool Wu Yong's over-saturated warm orange face albedo toward natural warm East-Asian skin."""
    im = Image.open(io.BytesIO(raw_jpeg)).convert("RGB")
    w_img, h_img = im.size
    src = im.tobytes()
    out = bytearray(len(src))

    skin_r = skin_g = skin_b = 0.0
    skin_n = 0

    for idx in range(0, len(src), 3):
        r = src[idx]
        g = src[idx + 1]
        b = src[idx + 2]

        # Smooth mask isolating warm orange skin pixels while leaving dark hair, brows & eyes untouched
        if r > 80 and r > g and g > b - 6:
            # Saturation / warmth mask
            warm = max(0.0, min(1.0, (r - b - 16.0) / 48.0))
            luma = max(0.0, min(1.0, (r - 78.0) / 65.0))
            orange_ratio = max(0.0, min(1.0, ((r - g) - 12.0) / 38.0))
            mask = warm * luma * (0.45 + 0.55 * orange_ratio)

            nr = r * (1.0 - 0.025 * mask) + 5.0 * mask
            ng = g * (1.0 + 0.175 * mask) + 5.0 * mask
            nb = b * (1.0 + 0.335 * mask) + 6.0 * mask

            ir = max(0, min(255, int(round(nr))))
            ig = max(0, min(255, int(round(ng))))
            ib = max(0, min(255, int(round(nb))))

            if mask > 0.65 and ir > 145:
                skin_r += ir
                skin_g += ig
                skin_b += ib
                skin_n += 1
        else:
            ir, ig, ib = r, g, b

        out[idx] = ir
        out[idx + 1] = ig
        out[idx + 2] = ib

    out_im = Image.frombytes("RGB", (w_img, h_img), bytes(out))
    buf = io.BytesIO()
    out_im.save(buf, format="JPEG", quality=92, subsampling=0)
    avg_skin = (
        (skin_r / skin_n, skin_g / skin_n, skin_b / skin_n)
        if skin_n > 0
        else (198.0, 160.0, 136.0)
    )
    return buf.getvalue(), avg_skin


def patch_wuyong_glb(raw: bytes) -> bytes:
    magic, version, _ = struct.unpack_from("<III", raw, 0)
    assert magic == 0x46546C67 and version == 2, "Invalid GLB header"
    c0_len, c0_type = struct.unpack_from("<II", raw, 12)
    assert c0_type == 0x4E4F534A, "Expected JSON chunk"
    gltf = json.loads(raw[20 : 20 + c0_len].decode("utf-8"))

    c1_off = 20 + c0_len
    c1_len, c1_type = struct.unpack_from("<II", raw, c1_off)
    assert c1_type == 0x004E4942, "Expected BIN chunk"
    bin_buf = bytearray(raw[c1_off + 8 : c1_off + 8 + c1_len])

    nodes = gltf["nodes"]
    joints = gltf["skins"][0]["joints"]
    joint_by_name = {nodes[ni].get("name", ""): ji for ji, ni in enumerate(joints)}
    ji_chest = joint_by_name["chest"]
    ji_neck = joint_by_name["neck"]
    ji_head = joint_by_name["head"]
    ni_neck = joints[ji_neck]
    ni_head = joints[ji_head]

    def acc_layout(acc_idx: int):
        acc = gltf["accessors"][acc_idx]
        bv = gltf["bufferViews"][acc["bufferView"]]
        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        fmt_map = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
        sz_map = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
        cnt_map = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
        c = fmt_map[acc["componentType"]]
        k = cnt_map[acc["type"]]
        stride = bv.get("byteStride", sz_map[acc["componentType"]] * k)
        return acc, off, f"<{k}{c}", stride, acc["count"]

    # ------------------------------------------------------------------
    # 1. Recede mesh[0] (`skin_hero_Shogun_base_body`) high black cowl
    # ------------------------------------------------------------------
    body_prim = gltf["meshes"][0]["primitives"][0]
    b_pos_acc, b_pos_off, b_pos_fmt, b_pos_stride, b_count = acc_layout(body_prim["attributes"]["POSITION"])
    _, b_jnt_off, b_jnt_fmt, b_jnt_stride, _ = acc_layout(body_prim["attributes"]["JOINTS_0"])
    _, b_wgt_off, b_wgt_fmt, b_wgt_stride, _ = acc_layout(body_prim["attributes"]["WEIGHTS_0"])

    b_min = [1e9, 1e9, 1e9]
    b_max = [-1e9, -1e9, -1e9]
    receded_verts = 0
    tucked_cap_verts = 0
    reweighted_collar_verts = 0

    for i in range(b_count):
        x, y, z = struct.unpack_from(b_pos_fmt, bin_buf, b_pos_off + i * b_pos_stride)
        j = list(struct.unpack_from(b_jnt_fmt, bin_buf, b_jnt_off + i * b_jnt_stride))
        w = list(struct.unpack_from(b_wgt_fmt, bin_buf, b_wgt_off + i * b_wgt_stride))

        nw = sum(ww for jj, ww in zip(j, w) if jj == ji_neck)
        nx, ny, nz = x, y, z

        if nw > 0.20 and y > 1.555:
            t = min(1.0, max(0.0, (nw - 0.20) / 0.45))
            dx = x
            dz = z - (-0.042)
            r = math.hypot(dx, dz)

            if r < 0.052 and nw > 0.45:
                # Interior closed stump cap inside the neck axis: tuck deep inside upper chest
                target_y = 1.525
                ny = y * (1.0 - t) + target_y * t
                tucked_cap_verts += 1
            else:
                # Outer Shogun cowl/hood wrapping Y=1.59..1.732 -> sculpt into crisp samurai collar
                back_factor = min(1.0, max(0.0, (-0.045 - z) / 0.060))
                max_collar_y = 1.592 + 0.030 * back_factor  # 1.592 front V-open, 1.622 rear rim
                base_y = 1.555 + 0.005 * back_factor
                compressed_y = min(max_collar_y, base_y + (y - base_y) * (0.20 + 0.04 * back_factor))
                ny = y * (1.0 - t) + compressed_y * t

                # Ensure clean clearance outside WuYong_InnerNeckSeal (r=0.050)
                if ny > 1.565 and 0.050 <= r < 0.064:
                    target_r = r + (0.064 - r) * t
                    scale_r = target_r / r
                    nx = dx * scale_r
                    nz = -0.042 + dz * scale_r
                receded_verts += 1

            # Transfer 65% of collar rim's `neck` weight onto `chest` so collar stays on torso
            if nw > 0.35:
                weights_by_joint = {}
                for jj, ww in zip(j, w):
                    if ww > 1e-6:
                        weights_by_joint[jj] = weights_by_joint.get(jj, 0.0) + ww
                neck_orig = weights_by_joint.get(ji_neck, 0.0)
                transfer = neck_orig * 0.65
                weights_by_joint[ji_neck] = neck_orig - transfer
                weights_by_joint[ji_chest] = weights_by_joint.get(ji_chest, 0.0) + transfer
                top4 = sorted(weights_by_joint.items(), key=lambda kv: -kv[1])[:4]
                tot = sum(ww for _, ww in top4) or 1.0
                nj = [jj for jj, _ in top4] + [0] * (4 - len(top4))
                nw_list = [ww / tot for _, ww in top4] + [0.0] * (4 - len(top4))
                struct.pack_into(b_jnt_fmt, bin_buf, b_jnt_off + i * b_jnt_stride, *nj)
                struct.pack_into(b_wgt_fmt, bin_buf, b_wgt_off + i * b_wgt_stride, *nw_list)
                reweighted_collar_verts += 1

            struct.pack_into(b_pos_fmt, bin_buf, b_pos_off + i * b_pos_stride, nx, ny, nz)

        for c_i, val in enumerate((nx, ny, nz)):
            if val < b_min[c_i]:
                b_min[c_i] = val
            if val > b_max[c_i]:
                b_max[c_i] = val
    b_pos_acc["min"] = b_min
    b_pos_acc["max"] = b_max

    # ------------------------------------------------------------------
    # 2. Repair mesh[7] (`HeadDonorTop`): anatomical jaw height + rim tuck
    # ------------------------------------------------------------------
    head_prim = gltf["meshes"][7]["primitives"][0]
    h_pos_acc, h_pos_off, h_pos_fmt, h_pos_stride, h_count = acc_layout(head_prim["attributes"]["POSITION"])
    _, h_jnt_off, h_jnt_fmt, h_jnt_stride, _ = acc_layout(head_prim["attributes"]["JOINTS_0"])
    _, h_wgt_off, h_wgt_fmt, h_wgt_stride, _ = acc_layout(head_prim["attributes"]["WEIGHTS_0"])

    px0, py0, pz0 = 0.0, 1.745, -0.032
    head_scale = 0.96
    dy_head = -0.008
    dz_head = 0.002

    h_min = [1e9, 1e9, 1e9]
    h_max = [-1e9, -1e9, -1e9]
    tucked = 0
    for i in range(h_count):
        x, y, z = struct.unpack_from(h_pos_fmt, bin_buf, h_pos_off + i * h_pos_stride)
        nx = px0 + (x - px0) * head_scale
        ny = py0 + (y - py0) * head_scale + dy_head
        nz = pz0 + (z - pz0) * head_scale + dz_head

        if y < 1.635:
            # Smoothly tuck the 33 torn bottom neck-rim stragglers cleanly inside the neck bridge
            tucked += 1
            ny = max(1.638, min(1.656, ny + 0.052))
            dx = nx
            dz = nz - (-0.036)
            r = math.hypot(dx, dz)
            if r > 0.042:
                s = 0.042 / r
                nx = dx * s
                nz = -0.036 + dz * s
            struct.pack_into(h_jnt_fmt, bin_buf, h_jnt_off + i * h_jnt_stride, ji_head, ji_neck, 0, 0)
            struct.pack_into(h_wgt_fmt, bin_buf, h_wgt_off + i * h_wgt_stride, 0.85, 0.15, 0.0, 0.0)
        else:
            struct.pack_into(h_jnt_fmt, bin_buf, h_jnt_off + i * h_jnt_stride, ji_head, 0, 0, 0)
            struct.pack_into(h_wgt_fmt, bin_buf, h_wgt_off + i * h_wgt_stride, 1.0, 0.0, 0.0, 0.0)

        struct.pack_into(h_pos_fmt, bin_buf, h_pos_off + i * h_pos_stride, nx, ny, nz)
        for c_i, val in enumerate((nx, ny, nz)):
            if val < h_min[c_i]:
                h_min[c_i] = val
            if val > h_max[c_i]:
                h_max[c_i] = val
    h_pos_acc["min"] = h_min
    h_pos_acc["max"] = h_max

    # ------------------------------------------------------------------
    # 3. Rebuild mesh[8] (`WuYong_InnerNeckSeal`) matching LiuQuanwei_NeckBridge
    # ------------------------------------------------------------------
    neck_prim = gltf["meshes"][8]["primitives"][0]
    n_pos_acc, n_pos_off, n_pos_fmt, n_pos_stride, n_count = acc_layout(neck_prim["attributes"]["POSITION"])
    n_nrm_acc, n_nrm_off, n_nrm_fmt, n_nrm_stride, _ = acc_layout(neck_prim["attributes"]["NORMAL"])
    _, n_jnt_off, n_jnt_fmt, n_jnt_stride, _ = acc_layout(neck_prim["attributes"]["JOINTS_0"])
    _, n_wgt_off, n_wgt_fmt, n_wgt_stride, _ = acc_layout(neck_prim["attributes"]["WEIGHTS_0"])

    orig_verts = [struct.unpack_from(n_pos_fmt, bin_buf, n_pos_off + i * n_pos_stride) for i in range(n_count)]
    distinct_ys = sorted({round(v[1], 3) for v in orig_verts})
    assert len(distinct_ys) == 3, f"Expected 3 neck seal rings, found {distinct_ys}"

    ring_specs = {
        distinct_ys[0]: (1.500, -0.028, 0.055, 0.054, (ji_chest, ji_neck, 0, 0), (0.80, 0.20, 0.0, 0.0)),
        distinct_ys[1]: (1.615, -0.041, 0.048, 0.048, (ji_neck, ji_head, ji_chest, 0), (0.65, 0.30, 0.05, 0.0)),
        distinct_ys[2]: (1.728, -0.036, 0.044, 0.045, (ji_head, ji_neck, 0, 0), (0.88, 0.12, 0.0, 0.0)),
    }

    orig_cz = {}
    for yk in distinct_ys:
        zs = [v[2] for v in orig_verts if round(v[1], 3) == yk]
        orig_cz[yk] = 0.5 * (min(zs) + max(zs))

    n_min = [1e9, 1e9, 1e9]
    n_max = [-1e9, -1e9, -1e9]
    for i, (x, y, z) in enumerate(orig_verts):
        yk = round(y, 3)
        ty, tcz, trx, trz, j_tuple, w_tuple = ring_specs[yk]
        ang = math.atan2(z - orig_cz[yk], x)
        nx = math.cos(ang) * trx
        ny = ty
        nz = tcz + math.sin(ang) * trz
        # Smooth outward cylindrical normal for realistic throat lighting
        nnx, nny, nnz = math.cos(ang), 0.06, math.sin(ang)
        nlen = math.sqrt(nnx * nnx + nny * nny + nnz * nnz)
        struct.pack_into(n_pos_fmt, bin_buf, n_pos_off + i * n_pos_stride, nx, ny, nz)
        struct.pack_into(n_nrm_fmt, bin_buf, n_nrm_off + i * n_nrm_stride, nnx / nlen, nny / nlen, nnz / nlen)
        struct.pack_into(n_jnt_fmt, bin_buf, n_jnt_off + i * n_jnt_stride, *j_tuple)
        struct.pack_into(n_wgt_fmt, bin_buf, n_wgt_off + i * n_wgt_stride, *w_tuple)
        for c_i, val in enumerate((nx, ny, nz)):
            if val < n_min[c_i]:
                n_min[c_i] = val
            if val > n_max[c_i]:
                n_max[c_i] = val
    n_pos_acc["min"] = n_min
    n_pos_acc["max"] = n_max

    # ------------------------------------------------------------------
    # 4. Straighten +30.8° forward turtle-neck hunch across all 36 clips
    #    with exact world-orientation compensation on `head`
    # ------------------------------------------------------------------
    patched_clips = 0
    patched_neck_accs = set()
    patched_head_accs = set()
    max_head_world_err = 0.0

    for anim in gltf.get("animations", []):
        neck_ch = head_ch = None
        for ch in anim["channels"]:
            if ch["target"]["path"] != "rotation":
                continue
            if ch["target"]["node"] == ni_neck:
                neck_ch = ch
            elif ch["target"]["node"] == ni_head:
                head_ch = ch
        if neck_ch is None or head_ch is None:
            continue

        nsamp = anim["samplers"][neck_ch["sampler"]]
        hsamp = anim["samplers"][head_ch["sampler"]]
        assert nsamp["output"] not in patched_neck_accs, f"Shared neck accessor in {anim['name']}"
        assert hsamp["output"] not in patched_head_accs, f"Shared head accessor in {anim['name']}"
        patched_neck_accs.add(nsamp["output"])
        patched_head_accs.add(hsamp["output"])

        _, nt_off, nt_fmt, nt_stride, nt_cnt = acc_layout(nsamp["input"])
        nq_acc, nq_off, nq_fmt, nq_stride, nq_cnt = acc_layout(nsamp["output"])
        _, ht_off, ht_fmt, ht_stride, ht_cnt = acc_layout(hsamp["input"])
        hq_acc, hq_off, hq_fmt, hq_stride, hq_cnt = acc_layout(hsamp["output"])

        n_times = [struct.unpack_from(nt_fmt, bin_buf, nt_off + k * nt_stride)[0] for k in range(nt_cnt)]
        n_orig = [q_norm(struct.unpack_from(nq_fmt, bin_buf, nq_off + k * nq_stride)) for k in range(nq_cnt)]
        h_times = [struct.unpack_from(ht_fmt, bin_buf, ht_off + k * ht_stride)[0] for k in range(ht_cnt)]
        h_orig = [q_norm(struct.unpack_from(hq_fmt, bin_buf, hq_off + k * hq_stride)) for k in range(hq_cnt)]

        n_new = []
        for k, qn in enumerate(n_orig):
            # Measure sagittal forward lean of neck +Y toward chest +Z (gimbal-lock-free!)
            vy = q_rot_vec(qn, (0.0, 1.0, 0.0))
            pitch_deg = math.degrees(math.atan2(vy[2], vy[1]))
            if pitch_deg > 5.0:
                corr_deg = -min(25.0, (pitch_deg - 5.0) * 0.84)
                qd = q_from_axis_angle((1.0, 0.0, 0.0), math.radians(corr_deg))
                qn_fixed = q_norm(q_mul(qd, qn))
            else:
                qn_fixed = qn
            if k > 0:
                prev = n_new[-1]
                if sum(a * b for a, b in zip(prev, qn_fixed)) < 0.0:
                    qn_fixed = tuple(-v for v in qn_fixed)
            n_new.append(qn_fixed)

        h_new = []
        for k, (th, qh) in enumerate(zip(h_times, h_orig)):
            qn_old_t = sample_quat_track(n_times, n_orig, th)
            qn_new_t = sample_quat_track(n_times, n_new, th)
            # Exact compensation: qn_new * qh_new == qn_old * qh_old
            qh_fixed = q_norm(q_mul(q_mul(q_conj(qn_new_t), qn_old_t), qh))
            # Verify world-orientation invariant
            prod_old = q_norm(q_mul(qn_old_t, qh))
            prod_new = q_norm(q_mul(qn_new_t, qh_fixed))
            dot_err = 1.0 - abs(sum(a * b for a, b in zip(prod_old, prod_new)))
            if dot_err > max_head_world_err:
                max_head_world_err = dot_err
            if k > 0:
                prev = h_new[-1]
                if sum(a * b for a, b in zip(prev, qh_fixed)) < 0.0:
                    qh_fixed = tuple(-v for v in qh_fixed)
            h_new.append(qh_fixed)

        # Write back updated quaternions and update accessor min/max if present
        for k, qv in enumerate(n_new):
            struct.pack_into(nq_fmt, bin_buf, nq_off + k * nq_stride, *qv)
        if "min" in nq_acc:
            nq_acc["min"] = [min(q[c] for q in n_new) for c in range(4)]
        if "max" in nq_acc:
            nq_acc["max"] = [max(q[c] for q in n_new) for c in range(4)]

        for k, qv in enumerate(h_new):
            struct.pack_into(hq_fmt, bin_buf, hq_off + k * hq_stride, *qv)
        if "min" in hq_acc:
            hq_acc["min"] = [min(q[c] for q in h_new) for c in range(4)]
        if "max" in hq_acc:
            hq_acc["max"] = [max(q[c] for q in h_new) for c in range(4)]

        patched_clips += 1

    # ------------------------------------------------------------------
    # 5. Balance WuYong_HighResSkinMat face texture + match InnerNeckSealMat
    # ------------------------------------------------------------------
    head_mat = gltf["materials"][head_prim["material"]]
    head_tex_idx = head_mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    head_img_idx = gltf["textures"][head_tex_idx]["source"]
    head_img = gltf["images"][head_img_idx]
    head_bv_idx = head_img["bufferView"]
    head_bv = gltf["bufferViews"][head_bv_idx]
    orig_off = head_bv.get("byteOffset", 0)
    orig_len = head_bv["byteLength"]
    orig_jpeg = bytes(bin_buf[orig_off : orig_off + orig_len])

    new_jpeg, avg_skin_srgb = balance_wuyong_skin_jpeg(orig_jpeg)
    if len(new_jpeg) <= orig_len:
        bin_buf[orig_off : orig_off + len(new_jpeg)] = new_jpeg
        head_bv["byteLength"] = len(new_jpeg)
    else:
        while len(bin_buf) % 4 != 0:
            bin_buf.append(0)
        new_off = len(bin_buf)
        bin_buf.extend(new_jpeg)
        head_bv["byteOffset"] = new_off
        head_bv["byteLength"] = len(new_jpeg)

    # Match WuYong_InnerNeckSealMat linear albedo to corrected jawline skin (subtle 0.86x chin shadow)
    neck_mat = gltf["materials"][neck_prim["material"]]
    neck_pbr = neck_mat.setdefault("pbrMetallicRoughness", {})
    neck_pbr["baseColorFactor"] = [
        round(srgb_to_linear(avg_skin_srgb[0]) * 0.86, 4),
        round(srgb_to_linear(avg_skin_srgb[1]) * 0.86, 4),
        round(srgb_to_linear(avg_skin_srgb[2]) * 0.86, 4),
        1.0,
    ]
    neck_pbr["metallicFactor"] = 0.0
    neck_pbr["roughnessFactor"] = 0.72

    # Re-pack valid 4-byte aligned GLB with exact buffer byteLength
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    gltf["buffers"][0]["byteLength"] = len(bin_buf)

    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "
    out_len = 12 + 8 + len(json_bytes) + 8 + len(bin_buf)
    header = struct.pack("<III", 0x46546C67, 2, out_len)
    c0_hdr = struct.pack("<II", len(json_bytes), 0x4E4F534A)
    c1_hdr = struct.pack("<II", len(bin_buf), 0x004E4942)
    print(
        f"Patched DuelChar_wuYong.glb:\n"
        f"  collar: receded={receded_verts}, tucked_cap={tucked_cap_verts}, reweighted={reweighted_collar_verts}\n"
        f"  head:   tucked_rim={tucked}, Y=[{h_min[1]:.3f},{h_max[1]:.3f}]\n"
        f"  neck:   Y=[{n_min[1]:.3f},{n_max[1]:.3f}]\n"
        f"  anims:  straightened={patched_clips} clips, max_head_world_err={max_head_world_err:.2e}\n"
        f"  skin:   avg_sRGB=({avg_skin_srgb[0]:.1f},{avg_skin_srgb[1]:.1f},{avg_skin_srgb[2]:.1f}), "
        f"neck_linear={neck_pbr['baseColorFactor'][:3]}, jpeg={len(orig_jpeg)}->{len(new_jpeg)}B"
    )
    return header + c0_hdr + json_bytes + c1_hdr + bytes(bin_buf)


def main() -> None:
    zpath = Path("/home/antigravity/wuyong9494-lab/kriswu-duel-private-assets/duel-all4-new-heroes-pack.zip")
    assert zpath.exists(), f"Missing {zpath}"
    tmp_zip = zpath.with_suffix(".zip.tmp")
    patched = False
    with zipfile.ZipFile(zpath, "r") as zin, zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED) as zout:
        for info in zin.infolist():
            data = zin.read(info.filename)
            if info.filename.endswith("DuelChar_wuYong.glb"):
                data = patch_wuyong_glb(data)
                patched = True
            zout.writestr(info, data)
    assert patched, "DuelChar_wuYong.glb not found in zip"
    tmp_zip.replace(zpath)
    print(f"Updated {zpath} ({zpath.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
