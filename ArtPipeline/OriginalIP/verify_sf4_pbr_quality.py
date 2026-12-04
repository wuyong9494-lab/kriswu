#!/usr/bin/env python3
"""
BladeRift (《裂隙武录》) — Automated Anti-Plastic SF4-Grade PBR Asset Quality Gate.

Validates any incoming original 3D character / weapon / stage `.glb` before it enters Xcode,
rejecting assets that would produce plastic sheen, missing crevice AO, inverted Unity Smoothness,
bogus metallic stone/cloth, or facial shadow blotches.

Usage:
    python3 ArtPipeline/OriginalIP/verify_sf4_pbr_quality.py path/to/hero.glb [--stage] [--strict]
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
        raise ValueError("Not a valid glTF 2.0 binary (.glb)")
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
        raise ValueError("Missing JSON chunk in GLB")
    return gltf, bin_chunk


def load_tex(gltf, bin_chunk, tex_idx):
    if tex_idx is None:
        return None
    src = gltf["textures"][tex_idx].get("source")
    if src is None:
        return None
    bv = gltf["bufferViews"][gltf["images"][src]["bufferView"]]
    raw = bin_chunk[bv.get("byteOffset", 0) : bv.get("byteOffset", 0) + bv["byteLength"]]
    return Image.open(io.BytesIO(raw)).convert("RGB")


def validate_glb(path: str, is_stage: bool = False, strict: bool = False) -> int:
    with open(path, "rb") as f:
        data = f.read()
    gltf, bin_chunk = parse_glb(data)

    errors = []
    warnings = []
    meshes = gltf.get("meshes", [])
    has_tangents = all(
        "TANGENT" in prim.get("attributes", {})
        for mesh in meshes
        for prim in mesh.get("primitives", [])
        if "NORMAL" in prim.get("attributes", {})
    )
    if not has_tangents:
        msg = "Missing explicit TANGENT vertex attributes (causes screen-space derivative artifacts on curved armor & faces)."
        (errors if strict else warnings).append(msg)

    for idx, mat in enumerate(gltf.get("materials", [])):
        name = mat.get("name", f"material_{idx}")
        low = name.lower()
        pbr = mat.get("pbrMetallicRoughness", {})
        bc_idx = pbr.get("baseColorTexture", {}).get("index")
        mr_idx = pbr.get("metallicRoughnessTexture", {}).get("index")
        occ_idx = mat.get("occlusionTexture", {}).get("index")
        nm_idx = mat.get("normalTexture", {}).get("index")
        is_skin = any(k in low for k in ("skin", "face", "head", "likeness"))
        is_sky_or_fx = any(k in low for k in ("sky", "ember", "lantern", "glow", "fx"))

        if is_sky_or_fx:
            continue

        if mr_idx is not None:
            im = load_tex(gltf, bin_chunk, mr_idx)
            im_s = im.resize((min(256, im.width), min(256, im.height)), Image.NEAREST)
            px = list(im_s.get_flattened_data() if hasattr(im_s, "get_flattened_data") else im_s.getdata())
            r_vals = [p[0] for p in px]
            r_mean = sum(r_vals) / len(r_vals)
            r_std = math.sqrt(sum((v - r_mean) ** 2 for v in r_vals) / len(r_vals))
            metal_g = [p[1] for p in px if p[2] > 180]
            diel_g = [p[1] for p in px if p[2] < 40]
            b_mean = sum(p[2] for p in px) / len(px)

            # 1. Catch inverted Unity Smoothness vs glTF Roughness (THE #1 plastic look bug!)
            if metal_g and diel_g:
                mg = sum(metal_g) / len(metal_g)
                dg = sum(diel_g) / len(diel_g)
                if mg > dg + 12.0:
                    errors.append(
                        f"[{name}] INVERTED ROUGHNESS DETECTED! metal_G={mg:.1f} > dielectric_G={dg:.1f}. "
                        "G channel appears to be Unity Smoothness instead of glTF Roughness (causes shiny plastic cloth & matte metal!)."
                    )
                if dg < 150.0:
                    warnings.append(
                        f"[{name}] Dielectric/cloth average roughness is {dg/255:.2f} (< 0.59) — risk of glossy PVC cloth look."
                    )

            # 2. Catch dropped occlusionTexture when R channel carries baked AO
            if not is_skin and occ_idx is None and r_std > 12.0:
                errors.append(
                    f"[{name}] DROPPED BAKED AO! MR.R has strong AO detail (std={r_std:.1f}) but `occlusionTexture` is unbound."
                )

            # 3. Catch metallic skin (black face blotches!) or metallic stone/wood/earth (plastic floor!)
            if is_skin and b_mean > 8.0:
                errors.append(f"[{name}] Skin material has non-zero metalness (B_mean={b_mean:.1f}) — faces will turn dark/metallic!")
            if is_stage and not any(k in low for k in ("iron", "metal", "chain", "bronze", "gold")) and b_mean > 15.0:
                errors.append(
                    f"[{name}] Non-metal stage surface has bogus metalness (B_mean={b_mean:.1f}/255 = {b_mean/255:.2f}) — causes wet plastic floor!"
                )

        # 4. Catch over-bright / over-saturated toy-plastic albedo
        if bc_idx is not None and not is_skin:
            im = load_tex(gltf, bin_chunk, bc_idx).resize((128, 128), Image.NEAREST)
            px = list(im.get_flattened_data() if hasattr(im, "get_flattened_data") else im.getdata())
            lums = sorted((0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0 for r, g, b in px)
            sats = [((max(r, g, b) - min(r, g, b)) / max(r, g, b)) if max(r, g, b) > 0 else 0.0 for r, g, b in px]
            p95_lum = lums[int(0.95 * len(lums))]
            mean_sat = sum(sats) / len(sats)
            if p95_lum > 0.86:
                warnings.append(f"[{name}] Albedo p95 luminance={p95_lum:.2f} (> 0.86) — risk of clipped flat plastic highlights.")
            if mean_sat > 0.62:
                warnings.append(f"[{name}] Albedo mean saturation={mean_sat:.2f} (> 0.62) — risk of cartoon toy palette.")

        # 5. Normal map OpenGL +Y polarity sanity check when AO is present
        if nm_idx is not None and mr_idx is not None and not is_skin:
            ao = load_tex(gltf, bin_chunk, mr_idx).resize((128, 128))
            nm = load_tex(gltf, bin_chunk, nm_idx).resize((128, 128))
            a, n = ao.load(), nm.load()
            cy = cnt = 0.0
            for y in range(2, 126):
                for x in range(2, 126):
                    dhy = float(a[x, y + 1][0]) - float(a[x, y - 1][0])
                    if abs(dhy) > 12:
                        cy += (float(n[x, y][1]) - 127.5) * dhy
                        cnt += 1
            if cnt > 200 and cy / cnt < -80.0:
                warnings.append(
                    f"[{name}] Normal map green channel looks like DirectX (-Y) instead of OpenGL (+Y) (corr={cy/cnt:+.1f})."
                )

    print(f"=== BladeRift SF4-Grade PBR Gate: {path} ===")
    print(f"  Meshes: {len(meshes)} | Explicit TANGENT: {has_tangents} | Materials: {len(gltf.get('materials', []))}")
    for w in warnings:
        print(f"  [WARN]  {w}")
    for e in errors:
        print(f"  [FAIL]  {e}")
    if not errors:
        print("  [PASS]  Asset cleared anti-plastic PBR quality gate.")
        return 0
    return 1


def main():
    ap = argparse.ArgumentParser(description="Validate GLB PBR fidelity against BladeRift SF4 anti-plastic standards.")
    ap.add_argument("glb", help="Path to .glb asset")
    ap.add_argument("--stage", action="store_true", help="Apply stage stone/wood dielectric metalness checks")
    ap.add_argument("--strict", action="store_true", help="Treat missing TANGENT as hard failure")
    args = ap.parse_args()
    sys.exit(validate_glb(args.glb, is_stage=args.stage, strict=args.strict))


if __name__ == "__main__":
    main()
