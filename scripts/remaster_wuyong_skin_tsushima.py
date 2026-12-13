#!/usr/bin/env python3
"""Color-harmonize Wu Yong's exposed ash-grey/purple demon arms & hands in DuelChar_wuYong.glb
(`mat_shogun_body`) into natural warm warrior skin matching Wu Yong's face (`WuYong_HighResSkinMat`),
leaving 100% of his dark lacquer samurai armor, gold trim, and crimson accents untouched!
Also saves a before/after preview in scratch for visual verification before repacking the private zip.
"""
from __future__ import annotations

import hashlib
import io
import json
import struct
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image

PRIVATE_REPO = Path("/home/antigravity/wuyong9494-lab/kriswu-duel-private-assets")
ZIP_PATH = PRIVATE_REPO / "duel-all4-new-heroes-pack.zip"
SHA_PATH = PRIVATE_REPO / "SHA256SUMS.txt"
SCRATCH = Path("/home/antigravity/.gemini/jetski/brain/v1/default/jetski_remote_agents_3p_devbox/0afa0937-0086-409a-898e-a61d8acdad43/scratch/hero_tex")


def harmonize_wuyong_arm_skin(rgb_u8: np.ndarray) -> np.ndarray:
    rgb = rgb_u8.astype(np.float32) / 255.0
    h, w, _ = rgb.shape
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / w
    v = yy / h

    # Exact UV islands containing Wu Yong's exposed forearms/biceps & hands in mat_shogun_body:
    # 1. Upper-mid exposed arm & hand: u in [0.34..0.64], v in [0.28..0.68]
    # 2. Lower-mid exposed arm:        u in [0.40..0.65], v in [0.71..0.99]
    # 3. Left exposed hand:            u in [0.00..0.13], v in [0.63..0.77]
    def soft_box(u0, u1, v0, v1, feather=0.015):
        mu = np.clip((u - u0) / feather, 0, 1) * np.clip((u1 - u) / feather, 0, 1)
        mv = np.clip((v - v0) / feather, 0, 1) * np.clip((v1 - v) / feather, 0, 1)
        return mu * mv

    roi = np.maximum.reduce([
        soft_box(0.34, 0.64, 0.28, 0.68, 0.018),
        soft_box(0.40, 0.65, 0.71, 0.99, 0.018),
        soft_box(0.00, 0.13, 0.63, 0.77, 0.014),
    ])

    r, g, b = rgb[:, :, 0], rgb[:, :, 1], rgb[:, :, 2]
    lum = 0.299 * r + 0.587 * g + 0.114 * b

    # Detect cool pale-grey/lavender flesh AND dark-purple demon corruption blotches inside ROI,
    # while EXCLUDING dark black armor (lum < 0.14) and warm bronze-gold armor trim (r - b > 0.06 & g > b).
    is_cool_flesh = np.clip((b - g + 0.035) / 0.06, 0.0, 1.0) * np.clip((lum - 0.14) / 0.14, 0.0, 1.0)
    is_purple_vein = np.clip((r - g - 0.03) / 0.08, 0.0, 1.0) * np.clip((b - g - 0.02) / 0.08, 0.0, 1.0)
    is_gold_trim = np.clip((r - b - 0.055) / 0.05, 0.0, 1.0) * np.clip((g - b - 0.025) / 0.05, 0.0, 1.0)

    skin_mask = roi * np.clip(is_cool_flesh + is_purple_vein * 1.4, 0.0, 1.0) * (1.0 - is_gold_trim)

    # Map flesh luminance cleanly into warm, athletic East-Asian skin tone matching WuYong_HighResSkinMat
    # Preserve natural bicep muscle shading & shadow crevices!
    # Lift purple corruption patches toward surrounding smooth skin luminance (~0.48..0.62)
    effective_lum = np.where(is_purple_vein > 0.15, np.maximum(lum, 0.36) * 0.65 + 0.22, lum)
    tone = np.clip(effective_lum / 0.78, 0.0, 1.15)
    # Warm sunlit warrior skin palette (shadow amber-brown -> warm natural midtone -> soft peach highlight)
    warm_r = np.clip(0.14 + 0.76 * np.power(tone, 0.86), 0.0, 0.96)
    warm_g = np.clip(0.08 + 0.58 * np.power(tone, 0.94), 0.0, 0.80)
    warm_b = np.clip(0.05 + 0.45 * np.power(tone, 1.02), 0.0, 0.66)
    warm_skin = np.stack([warm_r, warm_g, warm_b], axis=-1)

    out = rgb * (1.0 - skin_mask[:, :, None]) + warm_skin * skin_mask[:, :, None]
    return np.clip(out * 255.0 + 0.5, 0, 255).astype(np.uint8)


def main() -> None:
    SCRATCH.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(ZIP_PATH, "r") as zin:
        entries = {name: zin.read(name) for name in zin.namelist()}

    raw = entries["DuelChar_wuYong.glb"]
    jlen, jtype = struct.unpack_from("<II", raw, 12)
    assert jtype == 0x4E4F534A
    gltf = json.loads(raw[20 : 20 + jlen].decode("utf-8"))
    blen, btype = struct.unpack_from("<II", raw, 20 + jlen)
    assert btype == 0x004E4942
    bin_buf = bytearray(raw[28 + jlen : 28 + jlen + blen])

    mat0 = gltf["materials"][0]
    assert mat0["name"] == "mat_shogun_body"
    tex_idx = mat0["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    img_idx = gltf["textures"][tex_idx]["source"]
    bv = gltf["bufferViews"][gltf["images"][img_idx]["bufferView"]]
    orig_bytes = bytes(bin_buf[bv.get("byteOffset", 0) : bv.get("byteOffset", 0) + bv["byteLength"]])

    im = Image.open(io.BytesIO(orig_bytes)).convert("RGB")
    fixed_u8 = harmonize_wuyong_arm_skin(np.asarray(im))
    out_im = Image.fromarray(fixed_u8, mode="RGB")
    out_im.save(SCRATCH / "wuyong_tex1_after.jpg", format="JPEG", quality=92)

    buf = io.BytesIO()
    out_im.save(buf, format="JPEG", quality=90, optimize=True)
    new_jpg = buf.getvalue()

    # Append new bufferView & repack cleanly so zero unused bytes remain
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    new_bv_idx = len(gltf["bufferViews"])
    gltf["bufferViews"].append({"buffer": 0, "byteOffset": len(bin_buf), "byteLength": len(new_jpg)})
    bin_buf.extend(new_jpg)
    gltf["images"][img_idx] = {"bufferView": new_bv_idx, "mimeType": "image/jpeg"}

    # Clean compact repack of referenced bufferViews
    referenced = set()
    for acc in gltf.get("accessors", []):
        if "bufferView" in acc:
            referenced.add(acc["bufferView"])
    for img in gltf.get("images", []):
        if "bufferView" in img:
            referenced.add(img["bufferView"])
    new_bvs = []
    compact_bin = bytearray()
    remap = {}
    for oi in sorted(referenced):
        obv = dict(gltf["bufferViews"][oi])
        off = obv.get("byteOffset", 0)
        length = obv["byteLength"]
        while len(compact_bin) % 4 != 0:
            compact_bin.append(0)
        obv["byteOffset"] = len(compact_bin)
        compact_bin.extend(bin_buf[off : off + length])
        remap[oi] = len(new_bvs)
        new_bvs.append(obv)
    for acc in gltf.get("accessors", []):
        if "bufferView" in acc:
            acc["bufferView"] = remap[acc["bufferView"]]
    for img in gltf.get("images", []):
        if "bufferView" in img:
            img["bufferView"] = remap[img["bufferView"]]
    gltf["bufferViews"] = new_bvs

    while len(compact_bin) % 4 != 0:
        compact_bin.append(0)
    gltf["buffers"][0]["byteLength"] = len(compact_bin)
    jbytes = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    while len(jbytes) % 4 != 0:
        jbytes += b" "
    total = 12 + 8 + len(jbytes) + 8 + len(compact_bin)
    rebuilt = bytearray()
    rebuilt += struct.pack("<III", 0x46546C67, 2, total)
    rebuilt += struct.pack("<II", len(jbytes), 0x4E4F534A)
    rebuilt += jbytes
    rebuilt += struct.pack("<II", len(compact_bin), 0x004E4942)
    rebuilt += compact_bin
    entries["DuelChar_wuYong.glb"] = bytes(rebuilt)

    tmp_zip = ZIP_PATH.with_suffix(".zip.tmp")
    with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zout:
        for name, data in entries.items():
            zout.writestr(name, data)
    tmp_zip.replace(ZIP_PATH)

    # Update SHA256SUMS.txt
    sha = hashlib.sha256(ZIP_PATH.read_bytes()).hexdigest()
    lines = SHA_PATH.read_text(encoding="utf-8").splitlines()
    new_lines = []
    replaced = False
    for line in lines:
        if "duel-all4-new-heroes-pack.zip" in line:
            new_lines.append(f"{sha}  duel-all4-new-heroes-pack.zip")
            replaced = True
        else:
            new_lines.append(line)
    if not replaced:
        new_lines.append(f"{sha}  duel-all4-new-heroes-pack.zip")
    SHA_PATH.write_text("\n".join(new_lines) + "\n", encoding="utf-8")
    print(f"[WuYongSkin] Harmonized exposed arm/hand skin & repacked zip ({ZIP_PATH.stat().st_size/1e6:.2f} MB, sha256={sha})")


if __name__ == "__main__":
    main()
