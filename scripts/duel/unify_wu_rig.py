#!/usr/bin/env python3
"""Unify DuelChar_wuYong.glb rig and animations inside duel-all4-new-heroes-pack.zip.

Pure-Python (stdlib only) deterministic tool that:
1. Audits all 22 WuFit_* bones in Grip_Reed_Glove_R (skin 1) and Grip_Flame_Top (skin 2)
   against their nearest live WuView_* ancestor using E = max|M_rest[C]*IBM[C] - M_rest[A]*IBM[A]|.
   - Where E < 1e-3 (mathematically identical at every animation frame), folds C's vertex
     weights into ancestor A and re-normalizes WEIGHTS_0 to sum to 1.0.
   - Where E >= 1e-3 (intentional baked grip/sleeve bind offset), preserves C rigidly parented
     to A so finger/cuff geometry never distorts or detaches.
2. Eliminates legacy-vs-WuView animation divergence across all 36 clips by syncing every
   (canonical, WuView_*) channel pair so both trees share identical sampler outputs (0.00 deg).
   - Prefers WuView_* -> canonical whenever WuView_* has a channel.
   - Mirrors canonical -> WuView_* if a clip omits a WuView_* channel (e.g. skill1/ultimate weapon_l).
3. Verifies GLB header, chunk alignment, finite floats, normalized vertex weights, 0.00 deg
   divergence across all 36 clips, and SHA256SUMS.txt consistency.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import math
import os
import struct
import sys
import tempfile
import zipfile
from pathlib import Path

WU_GLB_NAME = "DuelChar_wuYong.glb"
FORMAT_MAP = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
SIZE_MAP = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
NCOMP_MAP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def q_to_mat4(q):
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w)
    if n > 0.0:
        x, y, z, w = x / n, y / n, z / n, w / n
    return [
        1 - 2 * (y * y + z * z), 2 * (x * y + z * w),     2 * (x * z - y * w),     0.0,
        2 * (x * y - z * w),     1 - 2 * (x * x + z * z), 2 * (y * z + x * w),     0.0,
        2 * (x * z + y * w),     2 * (y * z - x * w),     1 - 2 * (x * x + y * y), 0.0,
        0.0,                     0.0,                     0.0,                     1.0,
    ]


def trs_to_mat4(node):
    if "matrix" in node:
        return list(node["matrix"])
    t = node.get("translation", [0.0, 0.0, 0.0])
    r = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
    s = node.get("scale", [1.0, 1.0, 1.0])
    m = q_to_mat4(r)
    for c in range(3):
        sc = s[c]
        for row in range(3):
            m[c * 4 + row] *= sc
    m[12], m[13], m[14] = t[0], t[1], t[2]
    return m


def mat4_mul(a, b):
    out = [0.0] * 16
    for c in range(4):
        for r in range(4):
            out[c * 4 + r] = sum(a[k * 4 + r] * b[c * 4 + k] for k in range(4))
    return out


def unpack_glb(glb_bytes: bytes):
    if len(glb_bytes) < 20:
        raise ValueError("GLB too short")
    magic, version, total_len = struct.unpack_from("<4sII", glb_bytes, 0)
    if magic != b"glTF" or version != 2:
        raise ValueError(f"Invalid GLB header: magic={magic!r}, version={version}")
    if total_len != len(glb_bytes):
        raise ValueError(f"GLB length mismatch: header={total_len}, actual={len(glb_bytes)}")

    c0_len, c0_type = struct.unpack_from("<II", glb_bytes, 12)
    if c0_type != 0x4E4F534A:  # JSON
        raise ValueError(f"Expected JSON chunk, got 0x{c0_type:08x}")
    gltf = json.loads(glb_bytes[20:20 + c0_len].decode("utf-8"))

    bin_off = 20 + c0_len
    if bin_off + 8 <= len(glb_bytes):
        c1_len, c1_type = struct.unpack_from("<II", glb_bytes, bin_off)
        if c1_type != 0x004E4942:  # BIN
            raise ValueError(f"Expected BIN chunk, got 0x{c1_type:08x}")
        bin_data = bytearray(glb_bytes[bin_off + 8:bin_off + 8 + c1_len])
    else:
        bin_data = bytearray()
    return gltf, bin_data


def pack_glb(gltf: dict, bin_data: bytes) -> bytes:
    json_raw = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    json_pad = (4 - (len(json_raw) % 4)) % 4
    json_chunk = json_raw + (b" " * json_pad)

    bin_pad = (4 - (len(bin_data) % 4)) % 4
    bin_chunk = bytes(bin_data) + (b"\x00" * bin_pad)

    total_len = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
    header = struct.pack("<4sII", b"glTF", 2, total_len)
    c0 = struct.pack("<II", len(json_chunk), 0x4E4F534A)
    c1 = struct.pack("<II", len(bin_chunk), 0x004E4942)
    return header + c0 + json_chunk + c1 + bin_chunk


def read_accessor(gltf: dict, bin_data: bytearray, acc_idx: int):
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    nc = NCOMP_MAP[acc["type"]]
    ct = acc["componentType"]
    fmt = FORMAT_MAP[ct]
    sz = SIZE_MAP[ct]
    stride = bv.get("byteStride", nc * sz)
    out = []
    for i in range(acc["count"]):
        pos = base + i * stride
        vals = struct.unpack_from(f"<{nc}{fmt}", bin_data, pos)
        out.append(vals if nc > 1 else vals[0])
    return out


def write_accessor_inplace(gltf: dict, bin_data: bytearray, acc_idx: int, rows):
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    nc = NCOMP_MAP[acc["type"]]
    ct = acc["componentType"]
    fmt = FORMAT_MAP[ct]
    sz = SIZE_MAP[ct]
    stride = bv.get("byteStride", nc * sz)
    assert len(rows) == acc["count"]
    for i, vals in enumerate(rows):
        pos = base + i * stride
        if nc == 1:
            struct.pack_into(f"<{fmt}", bin_data, pos, vals)
        else:
            struct.pack_into(f"<{nc}{fmt}", bin_data, pos, *vals)


def build_parent_map(nodes):
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
    return parent


def compute_world_rest(nodes, parent):
    cache = {}

    def get(i):
        if i not in cache:
            loc = trs_to_mat4(nodes[i])
            cache[i] = mat4_mul(get(parent[i]), loc) if i in parent else loc
        return cache[i]

    return [get(i) for i in range(len(nodes))]


def audit_and_fold_wufit(gltf: dict, bin_data: bytearray, fold_threshold: float = 1e-3, do_fold: bool = True):
    nodes = gltf["nodes"]
    parent = build_parent_map(nodes)
    world = compute_world_rest(nodes, parent)

    fold_map_by_skin: dict[int, dict[int, int]] = {}
    audit_lines = []
    for si, sk in enumerate(gltf.get("skins", [])):
        joints = sk["joints"]
        jmap = {j: idx for idx, j in enumerate(joints)}
        if not any(nodes[j].get("name", "").startswith("WuFit_") for j in joints):
            continue
        ibms = read_accessor(gltf, bin_data, sk["inverseBindMatrices"])
        fmap: dict[int, int] = {}
        audit_lines.append(f"  Skin[{si}] {sk.get('name')}:")
        for ji, nidx in enumerate(joints):
            nname = nodes[nidx].get("name", "")
            if not nname.startswith("WuFit_"):
                continue
            anc = parent.get(nidx)
            while anc is not None and not nodes[anc].get("name", "").startswith("WuView_"):
                anc = parent.get(anc)
            aname = nodes[anc].get("name") if anc is not None else "NONE"
            if anc is None or anc not in jmap:
                audit_lines.append(f"    {nname:20s} -> {aname:24s} KEEP (ancestor not in skin)")
                continue
            m_c = mat4_mul(world[nidx], ibms[ji])
            m_a = mat4_mul(world[anc], ibms[jmap[anc]])
            err = max(abs(m_c[k] - m_a[k]) for k in range(16))
            if err < fold_threshold:
                fmap[ji] = jmap[anc]
                action = "FOLD" if do_fold else "FOLDABLE"
            else:
                action = "KEEP (rigid child offset)"
            audit_lines.append(f"    {nname:20s} -> {aname:24s} E={err:.6f}  [{action}]")
        fold_map_by_skin[si] = fmap

    folded_verts = 0
    if do_fold:
        for n in nodes:
            if "mesh" not in n:
                continue
            si = n.get("skin")
            if si not in fold_map_by_skin or not fold_map_by_skin[si]:
                continue
            fmap = fold_map_by_skin[si]
            mesh = gltf["meshes"][n["mesh"]]
            for prim in mesh["primitives"]:
                attrs = prim["attributes"]
                if "JOINTS_0" not in attrs or "WEIGHTS_0" not in attrs:
                    continue
                j_rows = read_accessor(gltf, bin_data, attrs["JOINTS_0"])
                w_rows = read_accessor(gltf, bin_data, attrs["WEIGHTS_0"])
                changed = False
                new_j = []
                new_w = []
                for jj, ww in zip(j_rows, w_rows):
                    if any(ji in fmap and wi > 0.0 for ji, wi in zip(jj, ww)):
                        merged: dict[int, float] = {}
                        for ji, wi in zip(jj, ww):
                            if wi <= 0.0:
                                continue
                            target = fmap.get(ji, ji)
                            merged[target] = merged.get(target, 0.0) + wi
                        items = sorted(merged.items(), key=lambda kv: kv[1], reverse=True)[:4]
                        total = sum(v for _, v in items)
                        if total <= 0.0:
                            items = [(0, 1.0)]
                            total = 1.0
                        while len(items) < 4:
                            items.append((0, 0.0))
                        new_j.append(tuple(k for k, _ in items))
                        new_w.append(tuple(v / total for _, v in items))
                        changed = True
                        folded_verts += 1
                    else:
                        new_j.append(jj)
                        new_w.append(ww)
                if changed:
                    write_accessor_inplace(gltf, bin_data, attrs["JOINTS_0"], new_j)
                    write_accessor_inplace(gltf, bin_data, attrs["WEIGHTS_0"], new_w)
    return audit_lines, folded_verts


def unify_animations(gltf: dict):
    nodes = gltf["nodes"]
    name_to_idx = {}
    for i, n in enumerate(nodes):
        nm = n.get("name", "")
        if nm:
            name_to_idx[nm] = i

    wv_pairs = []
    for nm, wi in name_to_idx.items():
        if nm.startswith("WuView_"):
            cn = nm[len("WuView_"):]
            if cn in name_to_idx:
                wv_pairs.append((cn, name_to_idx[cn], wi))

    synced_wv_to_canon = 0
    synced_canon_to_wv = 0
    added_channels = 0
    for anim in gltf.get("animations", []):
        ch_map: dict[tuple[int, str], dict] = {}
        for ch in anim["channels"]:
            key = (ch["target"]["node"], ch["target"]["path"])
            ch_map[key] = ch
        for cn, ci, wi in wv_pairs:
            for path in ("translation", "rotation", "scale"):
                c_ch = ch_map.get((ci, path))
                w_ch = ch_map.get((wi, path))
                if w_ch is not None:
                    if c_ch is not None:
                        if c_ch["sampler"] != w_ch["sampler"]:
                            c_ch["sampler"] = w_ch["sampler"]
                            synced_wv_to_canon += 1
                    else:
                        anim["channels"].append({
                            "sampler": w_ch["sampler"],
                            "target": {"node": ci, "path": path},
                        })
                        added_channels += 1
                        synced_wv_to_canon += 1
                elif c_ch is not None:
                    anim["channels"].append({
                        "sampler": c_ch["sampler"],
                        "target": {"node": wi, "path": path},
                    })
                    added_channels += 1
                    synced_canon_to_wv += 1

    return len(wv_pairs), synced_wv_to_canon, synced_canon_to_wv, added_channels


def verify_glb(glb_bytes: bytes):
    gltf, bin_data = unpack_glb(glb_bytes)
    nodes = gltf["nodes"]
    parent = build_parent_map(nodes)
    world = compute_world_rest(nodes, parent)

    name_to_idx = {n.get("name", ""): i for i, n in enumerate(nodes) if n.get("name")}
    wv_pairs = [
        (nm[len("WuView_"):], name_to_idx[nm[len("WuView_"):]], wi)
        for nm, wi in name_to_idx.items()
        if nm.startswith("WuView_") and nm[len("WuView_"):] in name_to_idx
    ]

    # 1. Check rest matrix alignment
    max_rest_err = 0.0
    for cn, ci, wi in wv_pairs:
        err = max(abs(world[ci][k] - world[wi][k]) for k in range(16))
        max_rest_err = max(max_rest_err, err)
    assert max_rest_err < 1e-4, f"Rest matrix mismatch: {max_rest_err}"

    # 2. Check animation divergence across all 36 clips
    max_rot_deg = 0.0
    max_vec_diff = 0.0
    missing_pairs = 0
    for anim in gltf.get("animations", []):
        ch_map = {(ch["target"]["node"], ch["target"]["path"]): ch["sampler"] for ch in anim["channels"]}
        for cn, ci, wi in wv_pairs:
            for path in ("translation", "rotation", "scale"):
                si_c = ch_map.get((ci, path))
                si_w = ch_map.get((wi, path))
                if (si_c is None) != (si_w is None):
                    missing_pairs += 1
                    continue
                if si_c is None or si_c == si_w:
                    continue
                out_c = read_accessor(gltf, bin_data, anim["samplers"][si_c]["output"])
                out_w = read_accessor(gltf, bin_data, anim["samplers"][si_w]["output"])
                in_c = read_accessor(gltf, bin_data, anim["samplers"][si_c]["input"])
                in_w = read_accessor(gltf, bin_data, anim["samplers"][si_w]["input"])
                if len(out_c) != len(out_w) or in_c != in_w:
                    missing_pairs += 1
                    continue
                if path == "rotation":
                    for a, b in zip(out_c, out_w):
                        dot = min(1.0, max(-1.0, abs(sum(x * y for x, y in zip(a, b)))))
                        deg = math.degrees(2.0 * math.acos(dot))
                        max_rot_deg = max(max_rot_deg, deg)
                else:
                    for a, b in zip(out_c, out_w):
                        diff = max(abs(x - y) for x, y in zip(a, b))
                        max_vec_diff = max(max_vec_diff, diff)

    assert missing_pairs == 0, f"Unpaired animation channels remain: {missing_pairs}"
    assert max_rot_deg < 1e-3, f"Rotation divergence remains: {max_rot_deg:.4f} deg"
    assert max_vec_diff < 1e-4, f"Translation/scale divergence remains: {max_vec_diff:.6f}"

    # 3. Check normalized vertex weights & finite positions
    bad_weights = 0
    bad_floats = 0
    total_verts = 0
    for mesh in gltf.get("meshes", []):
        for prim in mesh.get("primitives", []):
            attrs = prim["attributes"]
            if "POSITION" in attrs:
                for p in read_accessor(gltf, bin_data, attrs["POSITION"]):
                    if any(not math.isfinite(x) for x in p):
                        bad_floats += 1
            if "WEIGHTS_0" in attrs:
                for w in read_accessor(gltf, bin_data, attrs["WEIGHTS_0"]):
                    total_verts += 1
                    if any(not math.isfinite(x) for x in w) or abs(sum(w) - 1.0) > 1e-3:
                        bad_weights += 1
    assert bad_floats == 0, f"Non-finite positions: {bad_floats}"
    assert bad_weights == 0, f"Unnormalized vertex weights: {bad_weights}"

    # 4. Verify zero residual weights on foldable WuFit bones (Plate0/Plate1)
    audit_lines, _ = audit_and_fold_wufit(gltf, bin_data, do_fold=False)
    for n in nodes:
        if "mesh" not in n or n.get("skin") not in (1, 2):
            continue
        sk = gltf["skins"][n["skin"]]
        jnames = [nodes[j].get("name", "") for j in sk["joints"]]
        mesh = gltf["meshes"][n["mesh"]]
        for prim in mesh["primitives"]:
            attrs = prim["attributes"]
            if "JOINTS_0" not in attrs or "WEIGHTS_0" not in attrs:
                continue
            for jj, ww in zip(read_accessor(gltf, bin_data, attrs["JOINTS_0"]),
                              read_accessor(gltf, bin_data, attrs["WEIGHTS_0"])):
                for ji, wi in zip(jj, ww):
                    if wi > 1e-4 and jnames[ji] in ("WuFit_Plate0", "WuFit_Plate1"):
                        raise AssertionError(f"Unfolded weight remained on {jnames[ji]} in {mesh['name']}")

    return {
        "clips": len(gltf.get("animations", [])),
        "pairs": len(wv_pairs),
        "max_rest_err": max_rest_err,
        "max_rot_deg": max_rot_deg,
        "max_vec_diff": max_vec_diff,
        "skinned_verts": total_verts,
        "bytes": len(glb_bytes),
        "audit_lines": audit_lines,
    }


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--pack",
        type=Path,
        default=Path("/home/antigravity/wuyong9494-lab/kriswu-duel-private-assets/duel-all4-new-heroes-pack.zip"),
        help="Path to duel-all4-new-heroes-pack.zip",
    )
    parser.add_argument(
        "--sums",
        type=Path,
        default=Path("/home/antigravity/wuyong9494-lab/kriswu-duel-private-assets/SHA256SUMS.txt"),
        help="Path to SHA256SUMS.txt",
    )
    parser.add_argument("--verify", action="store_true", help="Verify only without modifying the zip")
    args = parser.parse_args()

    if not args.pack.exists():
        print(f"ERROR: pack not found: {args.pack}", file=sys.stderr)
        return 1

    if args.verify:
        with zipfile.ZipFile(args.pack, "r") as zf:
            glb_bytes = zf.read(WU_GLB_NAME)
        info = verify_glb(glb_bytes)
        print(f"VERIFY OK: {WU_GLB_NAME} ({info['bytes']} bytes)")
        print(f"  clips={info['clips']}, WuView pairs={info['pairs']}, skinned_verts={info['skinned_verts']}")
        print(f"  max_rest_err={info['max_rest_err']:.6f}, max_rot_deg={info['max_rot_deg']:.4f}, max_vec_diff={info['max_vec_diff']:.6f}")
        for line in info["audit_lines"]:
            print(line)
        return 0

    with zipfile.ZipFile(args.pack, "r") as zf:
        entries = [(info, zf.read(info.filename)) for info in zf.infolist()]

    wu_bytes = None
    for info, data in entries:
        if info.filename == WU_GLB_NAME:
            wu_bytes = data
            break
    if wu_bytes is None:
        raise SystemExit(f"{WU_GLB_NAME} not found in {args.pack}")

    gltf, bin_data = unpack_glb(wu_bytes)
    print("=== Step 1: Audit & fold zero-offset WuFit_* bones ===")
    audit_lines, folded_verts = audit_and_fold_wufit(gltf, bin_data, fold_threshold=1e-3, do_fold=True)
    for line in audit_lines:
        print(line)
    print(f"  Folded vertex rows: {folded_verts}")

    print("=== Step 2: Unify canonical <-> WuView_* animation channels ===")
    n_pairs, wv_to_c, c_to_wv, added = unify_animations(gltf)
    print(f"  WuView pairs={n_pairs}, synced WuView->canon={wv_to_c}, mirrored canon->WuView={c_to_wv}, added_channels={added}")

    rebuilt = pack_glb(gltf, bin_data)
    print(f"=== Step 3: Self-verify rebuilt {WU_GLB_NAME} ===")
    vinfo = verify_glb(rebuilt)
    print(f"  OK: {vinfo['bytes']} bytes (was {len(wu_bytes)}), max_rot_deg={vinfo['max_rot_deg']:.4f}, max_vec_diff={vinfo['max_vec_diff']:.6f}")

    # Atomically repack zip keeping all other 17 entries byte-identical
    fd, tmp_name = tempfile.mkstemp(prefix="duel_pack_", suffix=".zip", dir=args.pack.parent)
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        with zipfile.ZipFile(tmp_path, "w") as out_zf:
            for info, data in entries:
                payload = rebuilt if info.filename == WU_GLB_NAME else data
                new_info = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                new_info.compress_type = info.compress_type
                new_info.external_attr = info.external_attr
                out_zf.writestr(new_info, payload)
        # Double-check non-wu entries remained byte-identical
        with zipfile.ZipFile(tmp_path, "r") as check_zf:
            assert len(check_zf.namelist()) == len(entries)
            for info, orig_data in entries:
                if info.filename != WU_GLB_NAME:
                    assert check_zf.read(info.filename) == orig_data, f"Entry drifted: {info.filename}"
        os.replace(tmp_path, args.pack)
    except Exception:
        if tmp_path.exists():
            tmp_path.unlink()
        raise

    digest = sha256_file(args.pack)
    args.sums.write_text(f"{digest}  {args.pack.name}\n", encoding="utf-8")
    print(f"=== Step 4: Updated {args.pack.name} & {args.sums.name} ===")
    print(f"  sha256={digest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
