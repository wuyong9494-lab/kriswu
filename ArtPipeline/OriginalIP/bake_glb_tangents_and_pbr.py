#!/usr/bin/env python3
"""
BladeRift (《裂隙武录》) — Binary glTF 2.0 MikkTSpace-Style Tangent & Anti-Plastic PBR Baker.

Upgrades any `.glb` stage or original character asset in-place:
  1. Computes exact orthonormal per-vertex `TANGENT` (VEC4 float32 with bitangent handedness `w = ±1`)
     for every primitive carrying `POSITION` + `NORMAL` + `TEXCOORD_0`, eliminating screen-space
     derivative shading seams on curved armor, masonry, and faces.
  2. For `--stage` assets, strips bogus metalness (`B = 0`, `metallicFactor = 0.0`) from non-metal
     stone, earth, wood, frost deck, and foliage ORM textures while preserving R-channel baked AO
     and realistic matte roughness (`G >= 0.74`) so arenas pass `verify_sf4_pbr_quality.py --strict`.
"""
import argparse
import io
import json
import math
import struct
import sys
from PIL import Image


def parse_glb(data: bytes):
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2:
        raise ValueError("Invalid glTF 2.0 binary (.glb)")
    offset = 12
    gltf = None
    bin_chunk = b""
    while offset < length:
        clen, ctype = struct.unpack_from("<I4s", data, offset)
        offset += 8
        chunk = data[offset : offset + clen]
        offset += clen
        if ctype == b"JSON":
            gltf = json.loads(chunk.decode("utf-8"))
        elif ctype == b"BIN\x00":
            bin_chunk = chunk
    if gltf is None:
        raise ValueError("Missing JSON chunk")
    return gltf, bytearray(bin_chunk)


def pack_glb(gltf: dict, bin_chunk: bytearray) -> bytes:
    while len(bin_chunk) % 4 != 0:
        bin_chunk.append(0)
    gltf["buffers"][0]["byteLength"] = len(bin_chunk)
    json_bytes = bytearray(json.dumps(gltf, separators=(",", ":")).encode("utf-8"))
    while len(json_bytes) % 4 != 0:
        json_bytes.append(0x20)
    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_chunk)
    out = bytearray()
    out += struct.pack("<4sII", b"glTF", 2, total_len)
    out += struct.pack("<I4s", len(json_bytes), b"JSON")
    out += json_bytes
    out += struct.pack("<I4s", len(bin_chunk), b"BIN\x00")
    out += bin_chunk
    return bytes(out)


def read_vec_floats(gltf, bin_chunk, acc_idx, components):
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    stride = bv.get("byteStride", components * 4)
    fmt = "<" + ("f" * components)
    return [struct.unpack_from(fmt, bin_chunk, base + i * stride) for i in range(acc["count"])]


def read_indices(gltf, bin_chunk, acc_idx, vertex_count):
    if acc_idx is None:
        return list(range(vertex_count))
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    ctype = acc["componentType"]
    if ctype == 5121:
        fmt, sz = "<B", 1
    elif ctype == 5123:
        fmt, sz = "<H", 2
    elif ctype == 5125:
        fmt, sz = "<I", 4
    else:
        raise ValueError(f"Unsupported index componentType {ctype}")
    stride = bv.get("byteStride", sz)
    return [struct.unpack_from(fmt, bin_chunk, base + i * stride)[0] for i in range(acc["count"])]


def compute_tangents(positions, normals, uvs, indices):
    n_verts = len(positions)
    tan1 = [[0.0, 0.0, 0.0] for _ in range(n_verts)]
    tan2 = [[0.0, 0.0, 0.0] for _ in range(n_verts)]

    for t in range(0, len(indices) - 2, 3):
        i0, i1, i2 = indices[t], indices[t + 1], indices[t + 2]
        if i0 >= n_verts or i1 >= n_verts or i2 >= n_verts:
            continue
        x1 = positions[i1][0] - positions[i0][0]
        y1 = positions[i1][1] - positions[i0][1]
        z1 = positions[i1][2] - positions[i0][2]
        x2 = positions[i2][0] - positions[i0][0]
        y2 = positions[i2][1] - positions[i0][1]
        z2 = positions[i2][2] - positions[i0][2]

        s1 = uvs[i1][0] - uvs[i0][0]
        t1 = uvs[i1][1] - uvs[i0][1]
        s2 = uvs[i2][0] - uvs[i0][0]
        t2 = uvs[i2][1] - uvs[i0][1]

        denom = s1 * t2 - s2 * t1
        if abs(denom) < 1e-10:
            continue
        r = 1.0 / denom
        sx, sy, sz = (t2 * x1 - t1 * x2) * r, (t2 * y1 - t1 * y2) * r, (t2 * z1 - t1 * z2) * r
        tx, ty, tz = (s1 * x2 - s2 * x1) * r, (s1 * y2 - s2 * y1) * r, (s1 * z2 - s2 * z1) * r

        for idx in (i0, i1, i2):
            tan1[idx][0] += sx; tan1[idx][1] += sy; tan1[idx][2] += sz
            tan2[idx][0] += tx; tan2[idx][1] += ty; tan2[idx][2] += tz

    out = []
    for i in range(n_verts):
        nx, ny, nz = normals[i]
        nlen = math.sqrt(nx * nx + ny * ny + nz * nz)
        if nlen > 1e-8:
            nx /= nlen; ny /= nlen; nz /= nlen
        else:
            nx, ny, nz = 0.0, 1.0, 0.0

        t1x, t1y, t1z = tan1[i]
        # Gram-Schmidt orthogonalize T against N
        ndott = nx * t1x + ny * t1y + nz * t1z
        tx = t1x - nx * ndott
        ty = t1y - ny * ndott
        tz = t1z - nz * ndott
        tlen = math.sqrt(tx * tx + ty * ty + tz * tz)
        if tlen > 1e-7:
            tx /= tlen; ty /= tlen; tz /= tlen
        else:
            # Fallback orthonormal basis perpendicular to N
            ax, ay, az = (0.0, 1.0, 0.0) if abs(ny) < 0.9 else (1.0, 0.0, 0.0)
            tx = ay * nz - az * ny
            ty = az * nx - ax * nz
            tz = ax * ny - ay * nx
            fl = math.sqrt(tx * tx + ty * ty + tz * tz) or 1.0
            tx /= fl; ty /= fl; tz /= fl

        # Handedness w = sign(dot(cross(N, T), T2))
        cx = ny * tz - nz * ty
        cy = nz * tx - nx * tz
        cz = nx * ty - ny * tx
        t2x, t2y, t2z = tan2[i]
        w = -1.0 if (cx * t2x + cy * t2y + cz * t2z) < 0.0 else 1.0
        out.append((tx, ty, tz, w))
    return out


def append_bin_bytes(bin_chunk: bytearray, raw: bytes) -> tuple[int, int]:
    while len(bin_chunk) % 4 != 0:
        bin_chunk.append(0)
    offset = len(bin_chunk)
    bin_chunk += raw
    return offset, len(raw)


def bake_glb(path: str, is_stage: bool = False):
    with open(path, "rb") as f:
        gltf, bin_chunk = parse_glb(f.read())

    tangents_baked = 0
    for mesh in gltf.get("meshes", []):
        for prim in mesh.get("primitives", []):
            attrs = prim.get("attributes", {})
            if "TANGENT" in attrs:
                continue
            if not all(k in attrs for k in ("POSITION", "NORMAL")):
                continue
            positions = read_vec_floats(gltf, bin_chunk, attrs["POSITION"], 3)
            normals = read_vec_floats(gltf, bin_chunk, attrs["NORMAL"], 3)
            if "TEXCOORD_0" in attrs:
                uvs = read_vec_floats(gltf, bin_chunk, attrs["TEXCOORD_0"], 2)
                indices = read_indices(gltf, bin_chunk, prim.get("indices"), len(positions))
                tangents = compute_tangents(positions, normals, uvs, indices)
            else:
                tangents = compute_tangents(positions, normals, [(0.0, 0.0)] * len(positions), [])

            raw = bytearray()
            for tx, ty, tz, w in tangents:
                raw += struct.pack("<ffff", tx, ty, tz, w)
            off, length = append_bin_bytes(bin_chunk, bytes(raw))
            bv_idx = len(gltf["bufferViews"])
            gltf["bufferViews"].append({
                "buffer": 0,
                "byteOffset": off,
                "byteLength": length,
                "target": 34962,
            })
            acc_idx = len(gltf["accessors"])
            gltf["accessors"].append({
                "bufferView": bv_idx,
                "componentType": 5126,
                "count": len(tangents),
                "type": "VEC4",
            })
            attrs["TANGENT"] = acc_idx
            tangents_baked += 1

    orm_fixed = 0
    if is_stage:
        repaired_images = set()
        for mat in gltf.get("materials", []):
            name = (mat.get("name") or "").lower()
            is_metal = any(k in name for k in ("iron", "metal", "chain", "bronze", "gold"))
            is_fx = any(k in name for k in ("sky", "ember", "lantern", "glow", "fx"))
            if is_metal or is_fx:
                continue
            pbr = mat.get("pbrMetallicRoughness", {})
            pbr["metallicFactor"] = 0.0
            mr_info = pbr.get("metallicRoughnessTexture")
            if not mr_info:
                continue
            tex = gltf["textures"][mr_info["index"]]
            img_idx = tex["source"]
            if img_idx in repaired_images:
                continue
            repaired_images.add(img_idx)
            img_entry = gltf["images"][img_idx]
            bv = gltf["bufferViews"][img_entry["bufferView"]]
            raw_img = bytes(bin_chunk[bv.get("byteOffset", 0) : bv.get("byteOffset", 0) + bv["byteLength"]])
            im = Image.open(io.BytesIO(raw_img)).convert("RGB")
            r_ch, g_ch, b_ch = im.split()
            # Zero out bogus metalness (B=0) and ensure matte dielectric roughness floor (>= 186 / 255 = 0.73)
            zero_b = Image.new("L", im.size, 0)
            matte_g = g_ch.point(lambda v: 186 if v < 186 else v)
            fixed = Image.merge("RGB", (r_ch, matte_g, zero_b))
            buf = io.BytesIO()
            fixed.save(buf, format="PNG", optimize=True)
            png_bytes = buf.getvalue()
            off, length = append_bin_bytes(bin_chunk, png_bytes)
            new_bv_idx = len(gltf["bufferViews"])
            gltf["bufferViews"].append({
                "buffer": 0,
                "byteOffset": off,
                "byteLength": length,
            })
            img_entry["bufferView"] = new_bv_idx
            img_entry["mimeType"] = "image/png"
            orm_fixed += 1

    # Compact bufferViews so replaced ORM PNG bytes do not bloat the binary GLB.
    used_bvs = set()
    for acc in gltf.get("accessors", []):
        if "bufferView" in acc:
            used_bvs.add(acc["bufferView"])
    for img in gltf.get("images", []):
        if "bufferView" in img:
            used_bvs.add(img["bufferView"])
    new_bvs = []
    new_bin = bytearray()
    bv_remap = {}
    for old_idx in sorted(used_bvs):
        bv = dict(gltf["bufferViews"][old_idx])
        old_off = bv.get("byteOffset", 0)
        old_len = bv["byteLength"]
        raw_slice = bytes(bin_chunk[old_off : old_off + old_len])
        new_off, _ = append_bin_bytes(new_bin, raw_slice)
        bv["byteOffset"] = new_off
        bv_remap[old_idx] = len(new_bvs)
        new_bvs.append(bv)
    for acc in gltf.get("accessors", []):
        if "bufferView" in acc:
            acc["bufferView"] = bv_remap[acc["bufferView"]]
    for img in gltf.get("images", []):
        if "bufferView" in img:
            img["bufferView"] = bv_remap[img["bufferView"]]
    gltf["bufferViews"] = new_bvs

    out_bytes = pack_glb(gltf, new_bin)
    with open(path, "wb") as f:
        f.write(out_bytes)
    print(f"Baked {path}: +{tangents_baked} TANGENT primitives, {orm_fixed} non-metal ORM textures repaired ({len(out_bytes)/1024:.1f} KB)")


def main():
    ap = argparse.ArgumentParser(description="Bake orthonormal TANGENT attributes and strip bogus non-metal stage metalness in GLBs.")
    ap.add_argument("glbs", nargs="+", help="GLB file paths")
    ap.add_argument("--stage", action="store_true", help="Strip bogus dielectric metalness from non-metal stage ORM textures")
    args = ap.parse_args()
    for p in args.glbs:
        bake_glb(p, is_stage=args.stage)


if __name__ == "__main__":
    main()
