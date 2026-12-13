#!/usr/bin/env python3
"""Remaster all 4 DuelStage GLBs & Unity VFX textures to Ghost of Tsushima photorealistic quality:
1. DuelStage_BambooShrine.glb: Replace 360 solid rectangular wood-plank leaf boxes with angled curved
   frond cards + crisp ALPHA=MASK cutout Japanese bamboo foliage texture; warm lantern glow & aged Torii.
2. DuelStage_CrimsonCliff.glb: Replace 4 rigid 5-box banner stacks with subdivided wind-billowing
   samurai nobori cloth meshes + tattered ALPHA=MASK clan-mon banner texture.
3. DuelStage_FrostBridge.glb: Replace riveted industrial metal deck with weathered snow-dusted
   Japanese cedar bridge planks (Albedo + multi-scale Sobel Normal + Frost ORM).
4. DuelStage_Sanctuary.glb: Recess & refine oversized yellow lantern eggs into warm deep-amber embers.
5. UnityDuelArena/Assets/Resources/VFX/Textures/: Upgrade vfx_hit_flare.png (Sekiro/Tsushima molten spark
   burst), vfx_shockwave_ring.png (fractured wind-shear ring), and add T_VFX_MapleLeaf.png + T_VFX_InkCleave.png.
"""
from __future__ import annotations

import io
import json
import math
import os
import struct
from pathlib import Path

import numpy as np
from PIL import Image

REPO = Path("/home/antigravity/wuyong9494-lab/kriswu")
ART = Path("/home/antigravity/.gemini/jetski/brain/v1/default/jetski_remote_agents_3p_devbox/0afa0937-0086-409a-898e-a61d8acdad43")
STAGES_DIR = REPO / "App/Resources/DuelCharacters"
VFX_DIR = REPO / "UnityDuelArena/Assets/Resources/VFX/Textures"


def find_art(prefix: str) -> Path:
    matches = sorted(ART.glob(f"{prefix}_*.jpg")) + sorted(ART.glob(f"{prefix}_*.png"))
    if not matches:
        raise FileNotFoundError(f"Missing art {prefix} in {ART}")
    return matches[-1]


def load_glb(path: Path) -> tuple[dict, bytearray]:
    raw = path.read_bytes()
    magic, ver, length = struct.unpack_from("<III", raw, 0)
    assert magic == 0x46546C67 and ver == 2, f"Not a GLB v2: {path}"
    jlen, jtype = struct.unpack_from("<II", raw, 12)
    assert jtype == 0x4E4F534A
    gltf = json.loads(raw[20 : 20 + jlen].decode("utf-8"))
    blen, btype = struct.unpack_from("<II", raw, 20 + jlen)
    assert btype == 0x004E4942
    bin_buf = bytearray(raw[28 + jlen : 28 + jlen + blen])
    return gltf, bin_buf


def save_glb(path: Path, gltf: dict, bin_buf: bytearray) -> None:
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    gltf["buffers"][0]["byteLength"] = len(bin_buf)
    jbytes = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    while len(jbytes) % 4 != 0:
        jbytes += b" "
    total = 12 + 8 + len(jbytes) + 8 + len(bin_buf)
    out = bytearray()
    out += struct.pack("<III", 0x46546C67, 2, total)
    out += struct.pack("<II", len(jbytes), 0x4E4F534A)
    out += jbytes
    out += struct.pack("<II", len(bin_buf), 0x004E4942)
    out += bin_buf
    path.write_bytes(bytes(out))


def append_bv(gltf: dict, bin_buf: bytearray, data: bytes, target: int | None = None) -> int:
    while len(bin_buf) % 4 != 0:
        bin_buf.append(0)
    offset = len(bin_buf)
    bin_buf.extend(data)
    bv = {"buffer": 0, "byteOffset": offset, "byteLength": len(data)}
    if target is not None:
        bv["target"] = target
    gltf["bufferViews"].append(bv)
    return len(gltf["bufferViews"]) - 1


def append_accessor(gltf: dict, bin_buf: bytearray, arr: np.ndarray, comp_type: int, acc_type: str, target: int | None = None, calc_minmax: bool = False) -> int:
    raw = np.ascontiguousarray(arr).tobytes()
    bv_idx = append_bv(gltf, bin_buf, raw, target=target)
    acc: dict = {
        "bufferView": bv_idx,
        "byteOffset": 0,
        "componentType": comp_type,
        "count": int(arr.shape[0]),
        "type": acc_type,
    }
    if calc_minmax:
        acc["min"] = [float(x) for x in arr.min(axis=0)]
        acc["max"] = [float(x) for x in arr.max(axis=0)]
    gltf["accessors"].append(acc)
    return len(gltf["accessors"]) - 1


def read_accessor(gltf: dict, bin_buf: bytearray, idx: int) -> np.ndarray:
    acc = gltf["accessors"][idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    dtype = {5126: np.float32, 5123: np.uint16, 5125: np.uint32}[acc["componentType"]]
    comps = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
    arr = np.frombuffer(bin_buf, dtype=dtype, count=acc["count"] * comps, offset=off).copy()
    return arr.reshape(-1, comps) if comps > 1 else arr


def replace_image(gltf: dict, bin_buf: bytearray, img_idx: int, img_bytes: bytes, mime: str) -> None:
    bv_idx = append_bv(gltf, bin_buf, img_bytes)
    gltf["images"][img_idx] = {"bufferView": bv_idx, "mimeType": mime}


def add_image_and_texture(gltf: dict, bin_buf: bytearray, img_bytes: bytes, mime: str) -> int:
    bv_idx = append_bv(gltf, bin_buf, img_bytes)
    gltf["images"].append({"bufferView": bv_idx, "mimeType": mime})
    img_idx = len(gltf["images"]) - 1
    sampler = 0 if gltf.get("samplers") else None
    tex: dict = {"source": img_idx}
    if sampler is not None:
        tex["sampler"] = sampler
    gltf["textures"].append(tex)
    return len(gltf["textures"]) - 1


def encode_png_rgba(rgba_u8: np.ndarray) -> bytes:
    buf = io.BytesIO()
    Image.fromarray(rgba_u8, mode="RGBA").save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def encode_png_rgb(rgb_u8: np.ndarray) -> bytes:
    buf = io.BytesIO()
    Image.fromarray(rgb_u8, mode="RGB").save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def encode_jpg_rgb(rgb_u8: np.ndarray, quality: int = 88) -> bytes:
    buf = io.BytesIO()
    Image.fromarray(rgb_u8, mode="RGB").save(buf, format="JPEG", quality=quality, optimize=True)
    return buf.getvalue()


def box_blur_wrap(x: np.ndarray, radius: int) -> np.ndarray:
    out = x.copy()
    for _ in range(2):
        acc = np.zeros_like(out)
        for d in range(-radius, radius + 1):
            acc += np.roll(out, d, axis=1)
        out = acc / (2 * radius + 1)
        acc = np.zeros_like(out)
        for d in range(-radius, radius + 1):
            acc += np.roll(out, d, axis=0)
        out = acc / (2 * radius + 1)
    return out


def height_to_normal(height: np.ndarray, strength_fine: float = 2.8, strength_broad: float = 1.9) -> np.ndarray:
    h_med = box_blur_wrap(height, 3)

    def sobel(h: np.ndarray):
        dx = (
            -np.roll(np.roll(h, 1, 0), 1, 1) + np.roll(np.roll(h, 1, 0), -1, 1)
            - 2.0 * np.roll(h, 1, 1) + 2.0 * np.roll(h, -1, 1)
            - np.roll(np.roll(h, -1, 0), 1, 1) + np.roll(np.roll(h, -1, 0), -1, 1)
        ) * 0.25
        dy = (
            -np.roll(np.roll(h, 1, 0), 1, 1) - 2.0 * np.roll(h, 1, 0) - np.roll(np.roll(h, 1, 0), -1, 1)
            + np.roll(np.roll(h, -1, 0), 1, 1) + 2.0 * np.roll(h, -1, 0) + np.roll(np.roll(h, -1, 0), -1, 1)
        ) * 0.25
        return dx, dy

    dx1, dy1 = sobel(height)
    dx2, dy2 = sobel(h_med)
    nx = -(dx1 * strength_fine + dx2 * strength_broad)
    ny = dy1 * strength_fine + dy2 * strength_broad
    nz = np.ones_like(nx)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    n = np.stack([nx * inv_len * 0.5 + 0.5, ny * inv_len * 0.5 + 0.5, nz * inv_len * 0.5 + 0.5], axis=-1)
    return np.clip(n * 255.0 + 0.5, 0, 255).astype(np.uint8)


def extract_alpha_from_black(path: Path, size: tuple[int, int], threshold_low: float = 0.04, threshold_high: float = 0.14, crop_pad: int = 0, border_fade: float = 0.0) -> np.ndarray:
    im = Image.open(path).convert("RGB")
    if crop_pad > 0:
        # Tightly crop to non-black foreground before resizing so UV fills [0..1] cleanly!
        arr0 = np.asarray(im, dtype=np.float32) / 255.0
        mx0 = arr0.max(axis=2)
        ys, xs = np.where(mx0 > threshold_low * 1.4)
        if len(xs) > 10 and len(ys) > 10:
            x0 = max(0, int(xs.min()) - crop_pad)
            x1 = min(im.width, int(xs.max()) + crop_pad)
            y0 = max(0, int(ys.min()) - crop_pad)
            y1 = min(im.height, int(ys.max()) + crop_pad)
            im = im.crop((x0, y0, x1, y1))
    im = im.resize(size, Image.Resampling.LANCZOS)
    rgb = np.asarray(im, dtype=np.float32) / 255.0
    mx = rgb.max(axis=2)
    alpha = np.clip((mx - threshold_low) / max(1e-4, threshold_high - threshold_low), 0.0, 1.0)
    alpha = alpha * alpha * (3.0 - 2.0 * alpha)
    if border_fade > 0.0:
        h, w = alpha.shape
        yy = np.linspace(0, 1, h)[:, None]
        xx = np.linspace(0, 1, w)[None, :]
        edge = np.minimum(np.minimum(xx, 1.0 - xx), np.minimum(yy, 1.0 - yy))
        alpha *= np.clip(edge / border_fade, 0.0, 1.0)
    # Un-premultiply RGB slightly on semi-transparent borders to prevent black fringing
    safe_a = np.maximum(alpha, 0.12)[:, :, None]
    clean_rgb = np.where(alpha[:, :, None] > 0.02, np.clip(rgb / np.maximum(safe_a, 0.65), 0.0, 1.0), rgb)
    rgba = np.concatenate([clean_rgb, alpha[:, :, None]], axis=2)
    return np.clip(rgba * 255.0 + 0.5, 0, 255).astype(np.uint8)


def pack_clean_glb(gltf: dict, old_bin: bytearray) -> tuple[dict, bytearray]:
    """Repack only referenced bufferViews so replaced meshes/textures don't bloat GLB size."""
    referenced: set[int] = set()
    for acc in gltf.get("accessors", []):
        if "bufferView" in acc:
            referenced.add(acc["bufferView"])
    for img in gltf.get("images", []):
        if "bufferView" in img:
            referenced.add(img["bufferView"])

    new_bvs = []
    new_bin = bytearray()
    bv_remap: dict[int, int] = {}
    for old_idx in sorted(referenced):
        bv = dict(gltf["bufferViews"][old_idx])
        off = bv.get("byteOffset", 0)
        length = bv["byteLength"]
        while len(new_bin) % 4 != 0:
            new_bin.append(0)
        bv["byteOffset"] = len(new_bin)
        new_bin.extend(old_bin[off : off + length])
        bv_remap[old_idx] = len(new_bvs)
        new_bvs.append(bv)

    for acc in gltf.get("accessors", []):
        if "bufferView" in acc:
            acc["bufferView"] = bv_remap[acc["bufferView"]]
    for img in gltf.get("images", []):
        if "bufferView" in img:
            img["bufferView"] = bv_remap[img["bufferView"]]
    gltf["bufferViews"] = new_bvs
    return gltf, new_bin


def remaster_bamboo_shrine() -> None:
    path = STAGES_DIR / "DuelStage_BambooShrine.glb"
    gltf, bin_buf = load_glb(path)

    # 1. Extract crisp transparent cutout Japanese bamboo frond texture (512x384 RGBA PNG)
    frond_rgba = extract_alpha_from_black(
        find_art("tsushima_bamboo_frond"),
        size=(512, 384),
        threshold_low=0.045,
        threshold_high=0.13,
        crop_pad=8,
    )
    # Slight deep moonlit emerald color boost for night harmony
    frond_f = frond_rgba.astype(np.float32)
    frond_f[:, :, 0] *= 0.86
    frond_f[:, :, 1] *= 1.06
    frond_f[:, :, 2] *= 0.96
    frond_png = encode_png_rgba(np.clip(frond_f, 0, 255).astype(np.uint8))

    # Build matching fine leaf-vein normal map
    lum = (frond_f[:, :, 0] * 0.299 + frond_f[:, :, 1] * 0.587 + frond_f[:, :, 2] * 0.114) / 255.0
    frond_norm_png = encode_png_rgb(height_to_normal(lum, strength_fine=2.0, strength_broad=1.0))

    mat = gltf["materials"][5]
    assert mat["name"] == "Mat_BambooLeaves"
    btex = mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    ntex = mat["normalTexture"]["index"]
    replace_image(gltf, bin_buf, gltf["textures"][btex]["source"], frond_png, "image/png")
    replace_image(gltf, bin_buf, gltf["textures"][ntex]["source"], frond_norm_png, "image/png")
    mat["alphaMode"] = "MASK"
    mat["alphaCutoff"] = 0.34
    mat["doubleSided"] = True
    mat["pbrMetallicRoughness"]["baseColorFactor"] = [0.95, 1.0, 0.96, 1.0]
    mat["pbrMetallicRoughness"]["roughnessFactor"] = 0.68
    mat["pbrMetallicRoughness"]["metallicFactor"] = 0.0

    # Warm amber Japanese paper lantern glow (not flat white rectangle)
    lantern_mat = gltf["materials"][6]
    lantern_mat["pbrMetallicRoughness"]["baseColorFactor"] = [1.0, 0.72, 0.34, 1.0]
    lantern_mat["emissiveFactor"] = [0.95, 0.50, 0.14]

    # Richer weathered lacquer Torii vermilion
    torii_mat = gltf["materials"][2]
    torii_mat["pbrMetallicRoughness"]["baseColorFactor"] = [0.84, 0.76, 0.72, 1.0]

    # 2. Rebuild BambooShrine_Foliage mesh: convert each of the 360 flat rectangular boxes into
    #    two gracefully crossed, gently drooping arched frond cards with clean [0..1] UVs!
    foliage_mesh = gltf["meshes"][6]
    assert foliage_mesh["name"] == "BambooShrine_Foliage"
    old_pos = read_accessor(gltf, bin_buf, foliage_mesh["primitives"][0]["attributes"]["POSITION"])
    num_boxes = len(old_pos) // 24

    new_pos = []
    new_norm = []
    new_tan = []
    new_uv = []
    new_idx = []
    rng = np.random.default_rng(75401)

    for b in range(num_boxes):
        g = old_pos[b * 24 : (b + 1) * 24]
        center = g.mean(axis=0)
        # Skip low stray clutter below 2.55m if any, keep natural canopy
        # Build 2 crossed arched cards per cluster (drooping softly outward from the stem)
        base_yaw = rng.uniform(0, math.pi * 2.0)
        for card_k in range(2):
            yaw = base_yaw + card_k * rng.uniform(1.1, 2.0)
            pitch = rng.uniform(-0.28, -0.06)  # natural graceful droop
            roll = rng.uniform(-0.35, 0.35)
            length = rng.uniform(1.15, 1.65)
            width = rng.uniform(0.75, 1.10)
            droop = rng.uniform(0.14, 0.28)
            cy, sy = math.cos(yaw), math.sin(yaw)
            cp, sp = math.cos(pitch), math.sin(pitch)
            cr, sr = math.cos(roll), math.sin(roll)

            # Local card basis: u along frond [0..length], v across width [-w/2..w/2]
            fwd = np.array([cy * cp, sp, sy * cp], dtype=np.float32)
            right_flat = np.array([-sy, 0.0, cy], dtype=np.float32)
            up_flat = np.cross(right_flat, fwd)
            right = right_flat * cr + up_flat * sr
            up = -right_flat * sr + up_flat * cr

            # 3x2 bent quad strip (6 verts, 4 tris) so frond curves naturally under gravity!
            v_base = len(new_pos)
            origin = center - fwd * (length * 0.22) + np.array([0.0, rng.uniform(-0.08, 0.14), 0.0], dtype=np.float32)
            for ui, u in enumerate((0.0, 0.5, 1.0)):
                for vi, v in enumerate((-0.5, 0.5)):
                    p = origin + fwd * (u * length) + right * (v * width) - np.array([0.0, droop * (u * u), 0.0], dtype=np.float32)
                    n = up + np.array([0.0, 0.35, 0.0], dtype=np.float32)
                    n /= max(1e-6, float(np.linalg.norm(n)))
                    t = -fwd - n * float(np.dot(-fwd, n))
                    tl = float(np.linalg.norm(t))
                    t = t / tl if tl > 1e-6 else np.array([1.0, 0.0, 0.0], dtype=np.float32)
                    new_pos.append(p)
                    new_norm.append(n)
                    new_tan.append([float(t[0]), float(t[1]), float(t[2]), 1.0])
                    # Stem is at right side of generated image (u=0 -> uv.x=1.0, tip u=1 -> uv.x=0.0)
                    new_uv.append([1.0 - u, 0.0 if vi == 0 else 1.0])
            for seg in range(2):
                i0 = v_base + seg * 2
                i1 = i0 + 1
                i2 = i0 + 2
                i3 = i0 + 3
                new_idx.extend([i0, i2, i1, i1, i2, i3])

    pos_arr = np.asarray(new_pos, dtype=np.float32)
    norm_arr = np.asarray(new_norm, dtype=np.float32)
    tan_arr = np.asarray(new_tan, dtype=np.float32)
    uv_arr = np.asarray(new_uv, dtype=np.float32)
    idx_arr = np.asarray(new_idx, dtype=np.uint32)

    pr = foliage_mesh["primitives"][0]
    pr["attributes"] = {
        "POSITION": append_accessor(gltf, bin_buf, pos_arr, 5126, "VEC3", target=34962, calc_minmax=True),
        "NORMAL": append_accessor(gltf, bin_buf, norm_arr, 5126, "VEC3", target=34962),
        "TANGENT": append_accessor(gltf, bin_buf, tan_arr, 5126, "VEC4", target=34962),
        "TEXCOORD_0": append_accessor(gltf, bin_buf, uv_arr, 5126, "VEC2", target=34962),
    }
    pr["indices"] = append_accessor(gltf, bin_buf, idx_arr, 5125, "SCALAR", target=34963)

    gltf, bin_buf = pack_clean_glb(gltf, bin_buf)
    save_glb(path, gltf, bin_buf)
    print(f"[BambooShrine] Remastered {num_boxes} box planks -> {len(pos_arr)} verts arched cutout fronds ({path.stat().st_size/1e6:.2f} MB)")


def remaster_crimson_cliff() -> None:
    path = STAGES_DIR / "DuelStage_CrimsonCliff.glb"
    gltf, bin_buf = load_glb(path)

    # 1. Extract tattered crimson samurai banner RGBA (512x680 PNG) with genuine alpha-cutout frayed bottom
    banner_rgba = extract_alpha_from_black(
        find_art("tsushima_war_banner"),
        size=(512, 680),
        threshold_low=0.05,
        threshold_high=0.14,
        crop_pad=6,
    )
    banner_png = encode_png_rgba(banner_rgba)
    lum = (banner_rgba[:, :, 0].astype(np.float32) * 0.3 + banner_rgba[:, :, 1].astype(np.float32) * 0.59 + banner_rgba[:, :, 2].astype(np.float32) * 0.11) / 255.0
    banner_norm_png = encode_png_rgb(height_to_normal(lum, strength_fine=2.4, strength_broad=1.4))

    mat = gltf["materials"][3]
    assert mat["name"] == "Mat_WarBanner"
    btex = mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]
    ntex = mat["normalTexture"]["index"]
    replace_image(gltf, bin_buf, gltf["textures"][btex]["source"], banner_png, "image/png")
    replace_image(gltf, bin_buf, gltf["textures"][ntex]["source"], banner_norm_png, "image/png")
    mat["alphaMode"] = "MASK"
    mat["alphaCutoff"] = 0.38
    mat["doubleSided"] = True
    mat["pbrMetallicRoughness"]["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
    mat["pbrMetallicRoughness"]["roughnessFactor"] = 0.86
    mat["pbrMetallicRoughness"]["metallicFactor"] = 0.04

    # 2. Rebuild CrimsonCliff_WarBanners: replace 4 rigid 5-box stacks with gracefully billowing 6x14 cloth meshes!
    bmesh = gltf["meshes"][4]
    assert bmesh["name"] == "CrimsonCliff_WarBanners"
    old_pos = read_accessor(gltf, bin_buf, bmesh["primitives"][0]["attributes"]["POSITION"])

    new_pos = []
    new_norm = []
    new_tan = []
    new_uv = []
    new_idx = []
    nx, ny = 7, 15
    for b in range(4):
        g = old_pos[b * 120 : (b + 1) * 120]
        cx = float((g[:, 0].min() + g[:, 0].max()) * 0.5)
        cz = float((g[:, 2].min() + g[:, 2].max()) * 0.5)
        y_top = float(g[:, 1].max()) + 0.04
        y_bot = float(g[:, 1].min()) - 0.14
        width = 0.88
        height = y_top - y_bot
        v_base = len(new_pos)
        phase = b * 1.45
        wind_dir = 1.0 if b % 2 == 0 else -1.0

        grid_p = np.zeros((ny, nx, 3), dtype=np.float32)
        for iy in range(ny):
            v = iy / (ny - 1)  # 0 at top rod, 1 at tattered hem
            y = y_top - v * height
            billow = (v ** 1.35)
            for ix in range(nx):
                u = ix / (nx - 1)  # 0..1 across width
                x = cx + (u - 0.5) * width + wind_dir * billow * (0.14 + 0.05 * math.sin(v * 5.2 + phase))
                z = cz + billow * (0.11 * math.sin(u * math.pi * 1.5 + v * 4.4 + phase) + 0.05 * math.cos(v * 3.1 - phase))
                grid_p[iy, ix] = [x, y, z]

        for iy in range(ny):
            v = iy / (ny - 1)
            for ix in range(nx):
                u = ix / (nx - 1)
                p = grid_p[iy, ix]
                dx = grid_p[iy, min(nx - 1, ix + 1)] - grid_p[iy, max(0, ix - 1)]
                dy = grid_p[max(0, iy - 1), ix] - grid_p[min(ny - 1, iy + 1), ix]
                n = np.cross(dx, dy)
                nl = float(np.linalg.norm(n))
                n = n / nl if nl > 1e-6 else np.array([0.0, 0.0, 1.0], dtype=np.float32)
                if n[2] < 0:
                    n = -n
                t = dx - n * float(np.dot(dx, n))
                tl = float(np.linalg.norm(t))
                t = t / tl if tl > 1e-6 else np.array([1.0, 0.0, 0.0], dtype=np.float32)
                new_pos.append(p)
                new_norm.append(n)
                new_tan.append([float(t[0]), float(t[1]), float(t[2]), 1.0])
                new_uv.append([u, v])

        for iy in range(ny - 1):
            for ix in range(nx - 1):
                i0 = v_base + iy * nx + ix
                i1 = i0 + 1
                i2 = i0 + nx
                i3 = i2 + 1
                new_idx.extend([i0, i2, i1, i1, i2, i3])

    pos_arr = np.asarray(new_pos, dtype=np.float32)
    norm_arr = np.asarray(new_norm, dtype=np.float32)
    tan_arr = np.asarray(new_tan, dtype=np.float32)
    uv_arr = np.asarray(new_uv, dtype=np.float32)
    idx_arr = np.asarray(new_idx, dtype=np.uint32)

    pr = bmesh["primitives"][0]
    pr["attributes"] = {
        "POSITION": append_accessor(gltf, bin_buf, pos_arr, 5126, "VEC3", target=34962, calc_minmax=True),
        "NORMAL": append_accessor(gltf, bin_buf, norm_arr, 5126, "VEC3", target=34962),
        "TANGENT": append_accessor(gltf, bin_buf, tan_arr, 5126, "VEC4", target=34962),
        "TEXCOORD_0": append_accessor(gltf, bin_buf, uv_arr, 5126, "VEC2", target=34962),
    }
    pr["indices"] = append_accessor(gltf, bin_buf, idx_arr, 5125, "SCALAR", target=34963)

    gltf, bin_buf = pack_clean_glb(gltf, bin_buf)
    save_glb(path, gltf, bin_buf)
    print(f"[CrimsonCliff] Remastered 4 rigid box stacks -> {len(pos_arr)} verts billowing tattered nobori banners ({path.stat().st_size/1e6:.2f} MB)")


def remaster_frost_bridge() -> None:
    path = STAGES_DIR / "DuelStage_FrostBridge.glb"
    gltf, bin_buf = load_glb(path)

    # Load our Ghost of Tsushima weathered frosted cedar plank texture (1024x1024)
    im = Image.open(find_art("tsushima_frost_bridge_deck")).convert("RGB").resize((1024, 1024), Image.Resampling.LANCZOS)
    rgb = np.asarray(im, dtype=np.float32) / 255.0
    # Slight moody cool twilight harmony
    rgb[:, :, 0] *= 0.88
    rgb[:, :, 1] *= 0.92
    rgb[:, :, 2] *= 1.00
    rgb = np.clip(rgb, 0.0, 1.0)
    lum = rgb[:, :, 0] * 0.299 + rgb[:, :, 1] * 0.587 + rgb[:, :, 2] * 0.114

    # Normal map from wood grain + plank seams
    norm_u8 = height_to_normal(lum, strength_fine=3.4, strength_broad=2.2)

    # ORM map: R=AO (dark crevices in plank gaps), G=Roughness (snow frost glints smoother ~0.38, dark wood matte ~0.78), B=Metallic (0.04)
    ao = np.clip(0.32 + 0.68 * np.power(np.clip(lum / 0.55, 0.0, 1.0), 0.7), 0.25, 1.0)
    snow_mask = np.clip((lum - 0.50) / 0.28, 0.0, 1.0)
    rough = 0.80 * (1.0 - snow_mask) + 0.34 * snow_mask
    metal = np.full_like(lum, 0.03)
    orm_u8 = np.clip(np.stack([ao, rough, metal], axis=-1) * 255.0 + 0.5, 0, 255).astype(np.uint8)

    alb_jpg = encode_jpg_rgb(np.clip(rgb * 255.0 + 0.5, 0, 255).astype(np.uint8), quality=89)
    norm_png = encode_png_rgb(norm_u8)
    orm_png = encode_png_rgb(orm_u8)

    mat = gltf["materials"][0]
    assert mat["name"] == "Mat_FrostDeck"
    pbr = mat["pbrMetallicRoughness"]
    replace_image(gltf, bin_buf, gltf["textures"][pbr["baseColorTexture"]["index"]]["source"], alb_jpg, "image/jpeg")
    if "normalTexture" in mat:
        replace_image(gltf, bin_buf, gltf["textures"][mat["normalTexture"]["index"]]["source"], norm_png, "image/png")
    if "metallicRoughnessTexture" in pbr:
        replace_image(gltf, bin_buf, gltf["textures"][pbr["metallicRoughnessTexture"]["index"]]["source"], orm_png, "image/png")
    if "occlusionTexture" in mat and mat["occlusionTexture"]["index"] != pbr.get("metallicRoughnessTexture", {}).get("index"):
        replace_image(gltf, bin_buf, gltf["textures"][mat["occlusionTexture"]["index"]]["source"], orm_png, "image/png")
    pbr["metallicFactor"] = 0.12
    pbr["roughnessFactor"] = 0.88

    # Soften frost lantern cube harshness
    lantern = gltf["materials"][5]
    lantern["pbrMetallicRoughness"]["baseColorFactor"] = [0.60, 0.86, 1.0, 1.0]
    lantern["emissiveFactor"] = [0.28, 0.62, 0.88]

    # Scale FrostBridge_Floor UVs so planks look richly proportioned across 26m bridge
    fmesh = gltf["meshes"][0]
    pr = fmesh["primitives"][0]
    uvs = read_accessor(gltf, bin_buf, pr["attributes"]["TEXCOORD_0"]) * np.array([1.25, 1.35], dtype=np.float32)
    pr["attributes"]["TEXCOORD_0"] = append_accessor(gltf, bin_buf, uvs, 5126, "VEC2", target=34962)

    gltf, bin_buf = pack_clean_glb(gltf, bin_buf)
    save_glb(path, gltf, bin_buf)
    print(f"[FrostBridge] Replaced riveted metal deck with Tsushima frosted cedar planks ({path.stat().st_size/1e6:.2f} MB)")


def remaster_sanctuary() -> None:
    path = STAGES_DIR / "DuelStage_Sanctuary.glb"
    gltf, bin_buf = load_glb(path)

    # Compact & recess Sanctuary_BrazierEmbers cleanly inside the lantern grates (eliminates floating yellow egg!)
    emesh = gltf["meshes"][4]
    assert emesh["name"] == "Sanctuary_BrazierEmbers"
    pr = emesh["primitives"][0]
    pos = read_accessor(gltf, bin_buf, pr["attributes"]["POSITION"])
    for mask in (pos[:, 0] < 5.0, pos[:, 0] >= 5.0):
        pts = pos[mask]
        c = pts.mean(axis=0)
        pts = (pts - c) * np.array([0.74, 0.48, 0.74], dtype=np.float32) + c + np.array([0.0, -0.042, 0.0], dtype=np.float32)
        pos[mask] = pts
    pr["attributes"]["POSITION"] = append_accessor(gltf, bin_buf, pos, 5126, "VEC3", target=34962, calc_minmax=True)

    # Deep warm Japanese brazier charcoal glow (instead of blinding bright yellow egg)
    emat = gltf["materials"][4]
    assert emat["name"] == "Mat_BrazierEmber"
    emat["pbrMetallicRoughness"]["baseColorFactor"] = [0.48, 0.14, 0.02, 1.0]
    emat["emissiveFactor"] = [0.78, 0.22, 0.03]

    gltf, bin_buf = pack_clean_glb(gltf, bin_buf)
    save_glb(path, gltf, bin_buf)
    print(f"[Sanctuary] Recessed & deepened stone lantern embers ({path.stat().st_size/1e6:.2f} MB)")


def remaster_vfx_textures() -> None:
    VFX_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Replace blurry vfx_hit_flare.png with razor-crisp Sekiro/Tsushima molten spark & anamorphic steel glint (512x512)
    im_sp = Image.open(find_art("tsushima_hit_spark")).convert("RGB").resize((512, 512), Image.Resampling.LANCZOS)
    sp = np.asarray(im_sp, dtype=np.float32) / 255.0
    # Crisp circular edge vignette so zero square quad edges can ever show
    yy, xx = np.mgrid[-1:1:512j, -1:1:512j]
    rad = np.sqrt(xx * xx + yy * yy)
    radial_fade = np.clip((0.98 - rad) / 0.18, 0.0, 1.0)
    sp *= radial_fade[:, :, None]
    # Pure additive sprite: alpha = crisp max-channel luminance
    sp_a = np.clip((sp.max(axis=2) - 0.025) / 0.65, 0.0, 1.0)
    sp_rgba = np.concatenate([np.clip(sp * 1.15, 0.0, 1.0), sp_a[:, :, None]], axis=2)
    (VFX_DIR / "vfx_hit_flare.png").write_bytes(encode_png_rgba(np.clip(sp_rgba * 255.0 + 0.5, 0, 255).astype(np.uint8)))

    # 2. Add T_VFX_MapleLeaf.png (256x256 RGBA autumn crimson maple leaf cutout for Sanctuary wind particles!)
    maple_rgba = extract_alpha_from_black(
        find_art("tsushima_maple_leaf"),
        size=(256, 256),
        threshold_low=0.055,
        threshold_high=0.14,
        crop_pad=8,
    )
    (VFX_DIR / "T_VFX_MapleLeaf.png").write_bytes(encode_png_rgba(maple_rgba))

    # 3. Add T_VFX_InkCleave.png (1024x512 RGBA Kurosawa sumi-e black brush slash on transparent!)
    im_ink = Image.open(find_art("tsushima_ink_slash")).convert("RGB").resize((1024, 512), Image.Resampling.LANCZOS)
    ink_rgb = np.asarray(im_ink, dtype=np.float32) / 255.0
    ink_lum = ink_rgb[:, :, 0] * 0.299 + ink_rgb[:, :, 1] * 0.587 + ink_rgb[:, :, 2] * 0.114
    ink_a = np.clip((0.92 - ink_lum) / 0.58, 0.0, 1.0)
    ink_a = np.power(ink_a, 0.85)
    # White RGB so Unity Material tinting can tint it pitch-black sumi-e OR glowing silver/crimson cleanly!
    ink_rgba = np.concatenate([np.ones((512, 1024, 3), dtype=np.float32), ink_a[:, :, None]], axis=2)
    (VFX_DIR / "T_VFX_InkCleave.png").write_bytes(encode_png_rgba(np.clip(ink_rgba * 255.0 + 0.5, 0, 255).astype(np.uint8)))

    # 4. Upgrade vfx_shockwave_ring.png from blurry solid donut -> razor-sharp fractured air-pressure wind-shear ring
    sz = 512
    yy, xx = np.mgrid[-1:1:complex(0, sz), -1:1:complex(0, sz)]
    r = np.sqrt(xx * xx + yy * yy)
    ang = np.arctan2(yy, xx)
    # Multi-harmonic wind-shear angular breakup so it looks like torn air pressure streaks, NEVER a soap bubble!
    streak = (
        0.55
        + 0.28 * np.sin(ang * 7.0 + 0.4)
        + 0.22 * np.cos(ang * 13.0 - 1.1)
        + 0.18 * np.sin(ang * 23.0 + 2.3)
        + 0.12 * np.cos(ang * 37.0 - 0.7)
    )
    streak = np.clip(streak, 0.0, 1.0)
    ring_outer = np.exp(-np.power((r - (0.80 + 0.03 * np.sin(ang * 5.0))) / 0.042, 2.0))
    ring_inner = np.exp(-np.power((r - 0.68) / 0.075, 2.0)) * 0.35
    val = np.clip((ring_outer * (0.45 + 0.85 * streak) + ring_inner * streak * streak), 0.0, 1.0)
    val *= np.clip((0.97 - r) / 0.06, 0.0, 1.0)
    ring_rgba = np.concatenate([np.ones((sz, sz, 3), dtype=np.float32), val[:, :, None]], axis=2)
    (VFX_DIR / "vfx_shockwave_ring.png").write_bytes(encode_png_rgba(np.clip(ring_rgba * 255.0 + 0.5, 0, 255).astype(np.uint8)))

    print("[VFX] Upgraded vfx_hit_flare.png, vfx_shockwave_ring.png, and created T_VFX_MapleLeaf.png + T_VFX_InkCleave.png")


if __name__ == "__main__":
    remaster_bamboo_shrine()
    remaster_crimson_cliff()
    remaster_frost_bridge()
    remaster_sanctuary()
    remaster_vfx_textures()
