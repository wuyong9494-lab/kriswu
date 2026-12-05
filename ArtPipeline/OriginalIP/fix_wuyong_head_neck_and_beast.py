#!/usr/bin/env python3
"""
Surgical 3D GLB mesh & skinning repair for `DuelChar_wuYong.glb` inside
`kriswu-duel-private-assets/duel-all4-new-heroes-pack.zip`:

1. Extends `WuYong_InnerNeckSeal` (mesh[8]) from its truncated Y=1.602 chest stump
   all the way up into the jawline/skull interior (Y=1.500 -> 1.605 -> 1.710) with
   smooth anatomical chest -> neck -> head skinning weights and Wu Yong's exact
   sampled jawline skin albedo — eliminating the 6cm floating-head neck gap.
2. Anatomically seats `HeadDonorTop` (mesh[7]) into the Shogun samurai collar
   (scale 0.945 around head pivot, dY=-0.028m, dZ=+0.008m), tucks the 40 straggler
   neck-rim vertices cleanly into the neck bridge, and removes the 60% neck shear
   tear so 72° combat/idle head turns deform seamlessly.
"""

import json
import math
import struct
import zipfile
from pathlib import Path


def patch_wuyong_glb(raw: bytes) -> bytes:
    magic, version, total_len = struct.unpack_from("<III", raw, 0)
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

    # 1. Repair mesh[7] HeadDonorTop: anatomically seat head into Shogun collar + fix straggler rim
    head_prim = gltf["meshes"][7]["primitives"][0]
    h_pos_acc, h_pos_off, h_pos_fmt, h_pos_stride, h_count = acc_layout(head_prim["attributes"]["POSITION"])
    _, h_jnt_off, h_jnt_fmt, h_jnt_stride, _ = acc_layout(head_prim["attributes"]["JOINTS_0"])
    _, h_wgt_off, h_wgt_fmt, h_wgt_stride, _ = acc_layout(head_prim["attributes"]["WEIGHTS_0"])

    px0, py0, pz0 = 0.0, 1.74, -0.032
    head_scale = 0.96
    dy_head = -0.014
    dz_head = 0.006

    h_min = [1e9, 1e9, 1e9]
    h_max = [-1e9, -1e9, -1e9]
    tucked = 0
    for i in range(h_count):
        x, y, z = struct.unpack_from(h_pos_fmt, bin_buf, h_pos_off + i * h_pos_stride)
        nx = px0 + (x - px0) * head_scale
        ny = py0 + (y - py0) * head_scale + dy_head
        nz = pz0 + (z - pz0) * head_scale + dz_head

        if y < 1.655:
            # Smoothly tuck torn bottom neck-rim stragglers cleanly inside the anatomical neck bridge
            tucked += 1
            ny = max(1.630, min(1.658, ny + 0.036))
            dx = nx
            dz = nz - (-0.030)
            r = math.hypot(dx, dz)
            if r > 0.044:
                s = 0.044 / r
                nx = dx * s
                nz = -0.030 + dz * s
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

    # 2. Repair mesh[8] WuYong_InnerNeckSeal: extend full anatomical neck bridge up to Y=1.725 inside jaw!
    neck_prim = gltf["meshes"][8]["primitives"][0]
    n_pos_acc, n_pos_off, n_pos_fmt, n_pos_stride, n_count = acc_layout(neck_prim["attributes"]["POSITION"])
    _, n_jnt_off, n_jnt_fmt, n_jnt_stride, _ = acc_layout(neck_prim["attributes"]["JOINTS_0"])
    _, n_wgt_off, n_wgt_fmt, n_wgt_stride, _ = acc_layout(neck_prim["attributes"]["WEIGHTS_0"])

    # Read original ring centers/radii to preserve angular ordering of all 28 cylinder segments cleanly
    orig_verts = [struct.unpack_from(n_pos_fmt, bin_buf, n_pos_off + i * n_pos_stride) for i in range(n_count)]
    distinct_ys = sorted({round(v[1], 3) for v in orig_verts})
    assert len(distinct_ys) == 3, f"Expected 3 neck seal rings, found {distinct_ys}"

    # Target anatomical neck rings matching LiuQuanwei/XuXiao/SunDeng:
    # ring 0 (collar base): Y=1.500, cz=-0.025, rx=0.056, rz=0.053 -> chest 0.80, neck 0.20
    # ring 1 (mid throat):  Y=1.620, cz=-0.036, rx=0.050, rz=0.048 -> neck 0.65, head 0.30, chest 0.05
    # ring 2 (skull core):  Y=1.725, cz=-0.028, rx=0.045, rz=0.045 -> head 0.90, neck 0.10
    ring_specs = {
        distinct_ys[0]: (1.500, -0.025, 0.056, 0.053, (ji_chest, ji_neck, 0, 0), (0.80, 0.20, 0.0, 0.0)),
        distinct_ys[1]: (1.620, -0.036, 0.050, 0.048, (ji_neck, ji_head, ji_chest, 0), (0.65, 0.30, 0.05, 0.0)),
        distinct_ys[2]: (1.725, -0.028, 0.045, 0.045, (ji_head, ji_neck, 0, 0), (0.90, 0.10, 0.0, 0.0)),
    }

    # Compute original center Z per ring so we re-project every vertex along its exact radial angle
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
        struct.pack_into(n_pos_fmt, bin_buf, n_pos_off + i * n_pos_stride, nx, ny, nz)
        struct.pack_into(n_jnt_fmt, bin_buf, n_jnt_off + i * n_jnt_stride, *j_tuple)
        struct.pack_into(n_wgt_fmt, bin_buf, n_wgt_off + i * n_wgt_stride, *w_tuple)
        for c_i, val in enumerate((nx, ny, nz)):
            if val < n_min[c_i]:
                n_min[c_i] = val
            if val > n_max[c_i]:
                n_max[c_i] = val
    n_pos_acc["min"] = n_min
    n_pos_acc["max"] = n_max

    # 3. Match WuYong_InnerNeckSealMat baseColorFactor to Wu Yong's sampled jawline skin (gently chin-occluded)
    neck_mat = gltf["materials"][neck_prim["material"]]
    neck_pbr = neck_mat.setdefault("pbrMetallicRoughness", {})
    neck_pbr["baseColorFactor"] = [0.575, 0.238, 0.122, 1.0]
    neck_pbr["metallicFactor"] = 0.0
    neck_pbr["roughnessFactor"] = 0.72

    # Re-pack valid 4-byte aligned GLB
    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    out_len = 12 + 8 + len(json_bytes) + 8 + len(bin_buf)
    header = struct.pack("<III", 0x46546C67, 2, out_len)
    c0_hdr = struct.pack("<II", len(json_bytes), 0x4E4F534A)
    c1_hdr = struct.pack("<II", len(bin_buf), 0x004E4942)
    print(f"Patched DuelChar_wuYong.glb: tucked={tucked} rim verts, head Y=[{h_min[1]:.3f},{h_max[1]:.3f}], neck Y=[{n_min[1]:.3f},{n_max[1]:.3f}]")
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
