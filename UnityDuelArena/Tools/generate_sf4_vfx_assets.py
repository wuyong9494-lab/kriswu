#!/usr/bin/env python3
"""Generates AAA non-plastic Shadow Fight 4 / dark-fantasy 3D VFX meshes (.obj) and
organic sumi-e / forged-steel textures (.png) for Unity URP 14 mobile Metal (zero mirror seams,
zero polka-dot outlines, crisp 512px mobile VRAM budgets).
"""
from __future__ import annotations

import math
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
TEX_DIR = ROOT / "Assets" / "Resources" / "VFX" / "Textures"
MESH_DIR = ROOT / "Assets" / "Resources" / "VFX" / "Meshes"
TEX_DIR.mkdir(parents=True, exist_ok=True)
MESH_DIR.mkdir(parents=True, exist_ok=True)


def periodic_value_noise(x: np.ndarray, y: np.ndarray, px: int, py: int, seed: int = 0) -> np.ndarray:
    """100% mathematically seamless tileable 2D value noise with period (px, py) and ZERO mirror symmetry."""
    xi = np.floor(x).astype(np.int64)
    yi = np.floor(y).astype(np.int64)
    xf = x - xi
    yf = y - yi
    u = xf * xf * xf * (xf * (xf * 6.0 - 15.0) + 10.0)  # C2 quintic smootherstep
    v = yf * yf * yf * (yf * (yf * 6.0 - 15.0) + 10.0)

    x0 = np.mod(xi, px)
    x1 = np.mod(xi + 1, px)
    y0 = np.mod(yi, py)
    y1 = np.mod(yi + 1, py)

    def h(ix: np.ndarray, iy: np.ndarray) -> np.ndarray:
        n = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
        n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
        return ((n ^ (n >> 16)) & 0xFFFFFF) / float(0x1000000)

    n00 = h(x0, y0)
    n10 = h(x1, y0)
    n01 = h(x0, y1)
    n11 = h(x1, y1)
    nx0 = n00 * (1.0 - u) + n10 * u
    nx1 = n01 * (1.0 - u) + n11 * u
    return nx0 * (1.0 - v) + nx1 * v


def periodic_fbm(gx: np.ndarray, gy: np.ndarray, base_px: int, base_py: int,
                 octaves: int = 5, seed: int = 1, gain: float = 0.52) -> np.ndarray:
    total = np.zeros_like(gx, dtype=np.float32)
    amp = 0.5
    norm = 0.0
    mult = 1
    for i in range(octaves):
        px = base_px * mult
        py = base_py * mult
        total += periodic_value_noise(gx * px, gy * py, px, py, seed + i * 47) * amp
        norm += amp
        amp *= gain
        mult *= 2
    return total / max(norm, 1e-6)


def value_noise_2d(x: np.ndarray, y: np.ndarray, seed: int = 0) -> np.ndarray:
    xi = np.floor(x).astype(np.int64)
    yi = np.floor(y).astype(np.int64)
    xf = x - xi
    yf = y - yi
    u = xf * xf * (3.0 - 2.0 * xf)
    v = yf * yf * (3.0 - 2.0 * yf)

    def h(ix: np.ndarray, iy: np.ndarray) -> np.ndarray:
        n = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
        n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
        return ((n ^ (n >> 16)) & 0xFFFFFF) / float(0x1000000)

    n00 = h(xi, yi)
    n10 = h(xi + 1, yi)
    n01 = h(xi, yi + 1)
    n11 = h(xi + 1, yi + 1)
    return (n00 * (1.0 - u) + n10 * u) * (1.0 - v) + (n01 * (1.0 - u) + n11 * u) * v


def fbm(x: np.ndarray, y: np.ndarray, octaves: int = 5, seed: int = 1, gain: float = 0.52) -> np.ndarray:
    total = np.zeros_like(x, dtype=np.float32)
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for i in range(octaves):
        total += value_noise_2d(x * freq, y * freq, seed + i * 37) * amp
        norm += amp
        amp *= gain
        freq *= 2.04
    return total / max(norm, 1e-6)


def smoothstep(e0: float, e1: float, x: np.ndarray) -> np.ndarray:
    denom = e1 - e0
    if abs(denom) < 1e-6:
        return np.zeros_like(x, dtype=np.float32)
    t = np.clip((x - e0) / denom, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def save_rgba(arr: np.ndarray, path: Path) -> None:
    arr = np.clip(arr * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(arr, mode="RGBA").save(path, optimize=True)
    print(f"  baked {path.relative_to(ROOT)} ({path.stat().st_size // 1024} KB)")


def bake_slash_noise_flow(size: int = 512) -> None:
    """Seamless directional sumi-e calligraphy brush streaks + domain-warped erosion noise (ZERO mirror seam!).
    R = sharp anisotropic blade brush filaments along U
    G = turbulent domain-warped smoke/plasma erosion mask
    B = high-frequency dry-brush bristle grain & ember spatter
    A = crisp ink-sweep density envelope
    """
    gy, gx = np.mgrid[0:size, 0:size].astype(np.float32) / size

    # Periodic warp shifts so brush streaks bend organically without mirroring
    warp_x = (periodic_fbm(gx, gy, 3, 4, octaves=4, seed=101) - 0.5) * 0.14
    warp_y = (periodic_fbm(gx, gy, 4, 3, octaves=4, seed=211) - 0.5) * 0.09
    wx = np.mod(gx + warp_x, 1.0)
    wy = np.mod(gy + warp_y, 1.0)

    # R: Crisp directional ink-brush bristle fibers stretched heavily along U (base_px=3, base_py=22!)
    bristle_lo = periodic_fbm(wx, wy, 2, 14, octaves=4, seed=13, gain=0.56)
    bristle_hi = periodic_fbm(wx, wy, 4, 32, octaves=3, seed=31, gain=0.50)
    streak = np.clip(np.power(np.clip(bristle_lo * 0.68 + bristle_hi * 0.45, 0.0, 1.0), 1.35) * 1.35 - 0.18, 0.0, 1.0)

    # G: Rich domain-warped turbulent erosion cloud (for crisp fiery/inky breakup on dissolve!)
    cw_x = np.mod(gx + (periodic_fbm(gx, gy, 4, 4, octaves=3, seed=59) - 0.5) * 0.22, 1.0)
    cw_y = np.mod(gy + (periodic_fbm(gx, gy, 4, 4, octaves=3, seed=83) - 0.5) * 0.22, 1.0)
    cloud = periodic_fbm(cw_x, cw_y, 5, 5, octaves=5, seed=97, gain=0.54)
    cloud = np.clip((cloud - 0.16) * 1.48, 0.0, 1.0)

    # B: Sharp dry-brush ember flecks & micro-scratches
    grain = periodic_fbm(gx, gy, 8, 24, octaves=4, seed=149, gain=0.58)
    flecks = np.power(np.clip(periodic_fbm(gx, gy, 16, 16, octaves=3, seed=193), 0.0, 1.0), 3.6) * 1.6
    spatter = np.clip(grain * 0.65 + flecks, 0.0, 1.0)

    # A: Full-bodied brush stroke density (used for dark ink wake backing!)
    alpha = np.clip(streak * 0.60 + cloud * 0.55, 0.0, 1.0)
    rgba = np.stack([streak, cloud, spatter, alpha], axis=-1)
    save_rgba(rgba, TEX_DIR / "T_VFX_SlashNoiseFlow.png")


def bake_wispy_smoke_particle(size: int = 256) -> None:
    """Organic multi-lobe billowing sumi-e smoke particle texture (replaces flat radial cotton-balls!).
    RGB = sculpted top-lit volumetric smoke shading (subtle warm/cool depth, tintable via _Tint!)
    A   = wispy turbulent smoke density with feathered torn tendrils (zero circular edge!)
    """
    gy, gx = np.mgrid[0:size, 0:size].astype(np.float32) / size
    cx = gx * 2.0 - 1.0
    cy = gy * 2.0 - 1.0

    # Domain warp to break any circular symmetry into curling tendrils
    qx = fbm(cx * 2.2 + 5.1, cy * 2.2 + 1.7, octaves=4, seed=301) - 0.5
    qy = fbm(cx * 2.2 + 9.4, cy * 2.2 + 6.3, octaves=4, seed=353) - 0.5
    wx = cx + qx * 0.58
    wy = cy + qy * 0.58

    # 6 offset organic billow lobes creating realistic cumulus silhouette
    lobes = [
        ( 0.00,  0.00, 0.64, 1.00),
        (-0.24,  0.14, 0.48, 0.82),
        ( 0.26,  0.10, 0.46, 0.78),
        (-0.18, -0.22, 0.44, 0.72),
        ( 0.22, -0.20, 0.42, 0.70),
        ( 0.04,  0.28, 0.40, 0.68),
    ]
    base_field = np.zeros_like(cx)
    for lx, ly, rad, wt in lobes:
        d = np.sqrt((wx - lx) ** 2 + (wy - ly) ** 2)
        base_field = np.maximum(base_field, np.clip(1.0 - d / rad, 0.0, 1.0) * wt)

    detail = fbm(wx * 3.8 + 12.0, wy * 3.8 + 7.5, octaves=5, seed=409, gain=0.55)
    fine = fbm(wx * 8.5 - 3.0, wy * 8.5 + 14.0, octaves=3, seed=461)

    # Hard edge guard so nothing ever clips quad border
    r_raw = np.sqrt(cx * cx + cy * cy)
    border_guard = smoothstep(0.98, 0.68, r_raw)
    density = np.clip((base_field * (0.52 + 0.78 * detail) - 0.16) * 1.95, 0.0, 1.0)
    density = np.power(density, 1.12) * border_guard

    # Top-lit directional shading (gives 3D billowing depth without flat uniform tint!)
    light_grad = np.clip(0.58 + (-cy * 0.26) + (detail - 0.5) * 0.42 + (fine - 0.5) * 0.18, 0.28, 1.0)
    rgba = np.stack([light_grad, light_grad, light_grad, density], axis=-1)
    save_rgba(rgba, TEX_DIR / "T_VFX_WispySmoke.png")


def bake_ink_shadow_flipbook(grid: int = 8, cell: int = 64) -> None:
    """512x512 8x8 violent sumi-e ink-smoke & shadow-ember explosion flipbook (ZERO polka-dots!)."""
    total = grid * cell
    atlas = np.zeros((total, total, 4), dtype=np.float32)
    cy, cx = np.mgrid[0:cell, 0:cell].astype(np.float32) / cell * 2.0 - 1.0
    r = np.sqrt(cx * cx + cy * cy) + 1e-5
    ang = np.arctan2(cy, cx)
    border_guard = smoothstep(0.98, 0.72, r)

    for idx in range(grid * grid):
        t = idx / float(grid * grid - 1)
        row, col = divmod(idx, grid)
        expand = 0.48 + 0.46 * (1.0 - (1.0 - t) ** 2.4)
        rot = ang + (1.35 + t * 1.9) * np.exp(-r * 1.1)
        ux = np.cos(rot) * (r / max(expand, 0.2))
        uy = np.sin(rot) * (r / max(expand, 0.2))

        qx = fbm(ux * 2.4 + 3.1 + t * 1.2, uy * 2.4 + 1.8 - t * 1.4, octaves=4, seed=503) - 0.5
        qy = fbm(ux * 2.4 + 8.3 - t * 1.1, uy * 2.4 + 6.7 + t * 1.3, octaves=4, seed=547) - 0.5
        n1 = fbm((ux + qx * 0.75) * 2.8 + 4.0, (uy + qy * 0.75) * 2.8 + 2.0, octaves=5, seed=601, gain=0.55)
        n2 = fbm((ux - qx * 0.5) * 5.6 - 2.0, (uy - qy * 0.5) * 5.6 + 5.0, octaves=3, seed=643)

        # Expanding radial tendrils tearing apart as t -> 1
        radial = np.clip(1.0 - (r / expand) ** 1.45, 0.0, 1.0)
        hollow = smoothstep(0.0, 0.52 * (t ** 1.3), r) if t > 0.25 else np.ones_like(r)
        erode_cut = 0.14 + 0.54 * (t ** 1.35)
        density = np.clip((radial * (0.42 + 0.98 * n1) * (0.45 + 0.55 * hollow) - erode_cut) * 2.1, 0.0, 1.0)
        fade = math.sin(min(1.0, t / 0.10) * math.pi * 0.5) * max(0.0, (1.0 - max(0.0, (t - 0.62) / 0.38)) ** 1.25)
        alpha = np.clip(density * border_guard * fade, 0.0, 1.0)

        # Rich sumi-e charcoal-obsidian core with subtle slate-smoke depth (NO neon cyan outline!)
        shade = np.clip(0.18 + 0.46 * n2 + (-cy) * 0.14, 0.08, 0.78)
        r_ch = shade * 0.74
        g_ch = shade * 0.80
        b_ch = shade * 0.92
        atlas[row * cell:(row + 1) * cell, col * cell:(col + 1) * cell] = np.stack([r_ch, g_ch, b_ch, alpha], axis=-1)

    save_rgba(atlas, TEX_DIR / "T_VFX_InkShadow_8x8.png")


def bake_golden_cloud_flipbook(grid: int = 8, cell: int = 64) -> None:
    """512x512 8x8 sculptural sunlit Monkey King auspicious cloud (筋斗云) flipbook (ZERO yellow biscuits!)."""
    total = grid * cell
    atlas = np.zeros((total, total, 4), dtype=np.float32)
    cy, cx = np.mgrid[0:cell, 0:cell].astype(np.float32) / cell * 2.0 - 1.0
    # Slightly wider horizontal cumulus proportions
    rx = cx * 0.88
    ry = cy * 1.10
    r = np.sqrt(rx * rx + ry * ry) + 1e-5
    border_guard = smoothstep(0.98, 0.70, np.sqrt(cx * cx + cy * cy))

    for idx in range(grid * grid):
        t = idx / float(grid * grid - 1)
        row, col = divmod(idx, grid)
        expand = 0.54 + 0.40 * (1.0 - (1.0 - t) ** 2.1)
        qx = fbm(rx * 2.3 + 2.0 + t * 0.9, ry * 2.3 + 4.1 - t * 0.6, octaves=4, seed=701) - 0.5
        qy = fbm(rx * 2.3 + 7.5 - t * 0.7, ry * 2.3 + 1.2 + t * 0.8, octaves=4, seed=743) - 0.5
        wx = rx + qx * 0.52
        wy = ry + qy * 0.42
        w_r = np.sqrt(wx * wx + wy * wy)

        billow = fbm(wx * 2.8 + 5.0, wy * 2.8 + 3.0 - t * 0.8, octaves=5, seed=787, gain=0.54)
        puffs = np.clip(1.0 - (w_r / (expand * 1.18)) ** 1.75, 0.0, 1.0)
        erode = 0.08 + 0.42 * (t ** 1.55)
        density = np.clip((puffs * (0.62 + 0.85 * billow) - erode) * 2.25, 0.0, 1.0)
        fade = math.sin(min(1.0, t / 0.12) * math.pi * 0.5) * max(0.0, (1.0 - max(0.0, (t - 0.62) / 0.38)) ** 1.2)
        alpha = np.clip(density * border_guard * fade, 0.0, 1.0)

        # Sculpted warm sunlit cloud ivory with golden-amber underside bounce
        top_lit = np.clip(0.58 - cy * 0.38 + (billow - 0.45) * 0.58, 0.0, 1.0)
        r_ch = 0.90 + 0.10 * top_lit
        g_ch = 0.72 + 0.25 * top_lit
        b_ch = 0.38 + 0.52 * top_lit
        atlas[row * cell:(row + 1) * cell, col * cell:(col + 1) * cell] = np.stack([r_ch, g_ch, b_ch, alpha], axis=-1)

    save_rgba(atlas, TEX_DIR / "T_VFX_GoldenCloud_8x8.png")


def bake_ground_crater_decal_tex(size: int = 512) -> None:
    """High-res radial shattered-stone crater decal (charred ash center + jagged sunlit radial crack fractures)."""
    gy, gx = np.mgrid[0:size, 0:size].astype(np.float32)
    nx = (gx + 0.5) / size * 2.0 - 1.0
    ny = (gy + 0.5) / size * 2.0 - 1.0
    r = np.sqrt(nx * nx + ny * ny)
    ang = np.arctan2(ny, nx)

    n1 = fbm(nx * 3.8 + 4.1, ny * 3.8 + 2.7, octaves=5, seed=511)
    n2 = fbm(nx * 9.5 + 1.3, ny * 9.5 + 7.9, octaves=4, seed=619)

    # 11 jagged radial fracture spokes with organic angular jitter
    spoke_phase = ang * 5.5 + (n1 - 0.5) * 1.9 + (n2 - 0.5) * 0.55
    spokes = np.abs(np.sin(spoke_phase))
    crack_mask = np.clip(1.0 - spokes / (0.14 + 0.10 * (1.0 - np.clip(r, 0.0, 1.0))), 0.0, 1.0)
    crack_mask = np.power(crack_mask, 2.2) * smoothstep(0.05, 0.16, r) * smoothstep(0.94, 0.24, r + (n1 - 0.5) * 0.24)

    # Secondary concentric fracture ring near r ~ 0.36
    ring_r = np.abs(r - (0.34 + (n1 - 0.5) * 0.12))
    ring_crack = np.power(np.clip(1.0 - ring_r / 0.048, 0.0, 1.0), 2.0) * smoothstep(0.32, 0.72, n2)

    # Charred central impact pit + scattered stone dust halo
    pit = smoothstep(0.56, 0.06, r + (n1 - 0.5) * 0.22) * (0.42 + 0.58 * n2)
    outer_dust = smoothstep(0.95, 0.30, r + (n1 - 0.5) * 0.18) * (0.35 + 0.65 * n1) * 0.38

    cracks = np.clip(crack_mask + ring_crack * 0.75, 0.0, 1.0)
    alpha = np.clip(pit * 0.68 + cracks * 0.94 + outer_dust, 0.0, 1.0) * smoothstep(0.98, 0.78, r)

    # Dark basalt crack troughs flanked by subtle warm sandstone fracture bevels (ZERO neon paint puddle!)
    bevel = np.clip(np.abs(cracks - 0.45) < 0.22, 0.0, 1.0).astype(np.float32) * smoothstep(0.25, 0.65, n2)
    r_ch = np.clip(0.11 + outer_dust * 0.46 + bevel * 0.28 - cracks * 0.09, 0.02, 0.68)
    g_ch = np.clip(0.10 + outer_dust * 0.41 + bevel * 0.24 - cracks * 0.08, 0.02, 0.62)
    b_ch = np.clip(0.09 + outer_dust * 0.34 + bevel * 0.18 - cracks * 0.07, 0.02, 0.54)
    rgba = np.stack([r_ch, g_ch, b_ch, alpha], axis=-1)
    save_rgba(rgba, TEX_DIR / "T_VFX_GroundCrater.png")


def bake_volumetric_beam_tex(size: int = 256) -> None:
    """Single-tap pre-baked feathered sunshaft / drifting mist texture (replaces expensive per-pixel SmoothNoise!)."""
    gy, gx = np.mgrid[0:size, 0:size].astype(np.float32) / size
    edge_x = smoothstep(0.0, 0.44, gx) * smoothstep(1.0, 0.56, gx)
    edge_y = smoothstep(0.0, 0.28, gy) * smoothstep(1.0, 0.52, gy)
    streaks = periodic_fbm(gx, gy, 4, 2, octaves=4, seed=907)
    fine = periodic_fbm(gx, gy, 8, 4, octaves=3, seed=941)
    val = np.power(edge_x, 1.45) * edge_y * (0.58 + 0.42 * (streaks * 0.68 + fine * 0.32))
    rgba = np.stack([np.ones_like(val), np.ones_like(val), np.ones_like(val), np.clip(val, 0.0, 1.0)], axis=-1)
    save_rgba(rgba, TEX_DIR / "T_VFX_GodRayShaft.png")


def write_obj(path: Path, verts: list[tuple[float, float, float]],
              uvs: list[tuple[float, float]], faces: list[tuple[int, int, int]]) -> None:
    lines = ["# SF4-parity 3D VFX Mesh (generated deterministically)"]
    for x, y, z in verts:
        lines.append(f"v {x:.5f} {y:.5f} {z:.5f}")
    for u, v in uvs:
        lines.append(f"vt {u:.5f} {v:.5f}")
    for a, b, c in faces:
        lines.append(f"f {a}/{a} {b}/{b} {c}/{c}")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"  baked {path.relative_to(ROOT)} ({len(verts)} verts, {len(faces)} tris)")


def bake_curved_slash_mesh(name: str, arc_deg: float, inner_r: float, outer_r: float,
                           thickness_z: float, twist_rad: float, segs: int = 36,
                           horizontal_xz: bool = False) -> None:
    """3D curved tapered crescent slash ribbon with polar UVs (U=along sweep, V=inner->outer edge)."""
    verts, uvs, faces = [], [], []
    half_arc = math.radians(arc_deg) * 0.5
    rings = 3
    for i in range(segs + 1):
        u = i / float(segs)
        ang = -half_arc + u * (2.0 * half_arc)
        taper = math.sin(u * math.pi) ** 0.68
        r_in = outer_r - (outer_r - inner_r) * taper
        r_mid = 0.5 * (r_in + outer_r)
        tw = (u - 0.5) * twist_rad
        for rad, v, camber in [
            (r_in, 0.0, -thickness_z * 0.25 * taper),
            (r_mid, 0.55, thickness_z * taper),
            (outer_r, 1.0, 0.0),
        ]:
            lx = math.cos(ang) * rad
            la = math.sin(ang) * rad
            lc = camber + math.sin(tw) * (rad - inner_r) * 0.22
            if horizontal_xz:
                # True horizontal cleave plane (XZ sweep with subtle upward dome camber in Y!)
                verts.append((lx, lc, la))
            else:
                verts.append((lx, la, lc))
            uvs.append((u, v))
    for i in range(segs):
        for j in range(rings - 1):
            a = i * rings + j + 1
            b = (i + 1) * rings + j + 1
            c = (i + 1) * rings + (j + 1) + 1
            d = i * rings + (j + 1) + 1
            faces.append((a, b, c))
            faces.append((a, c, d))
    write_obj(MESH_DIR / name, verts, uvs, faces)


def bake_shockwave_ring_mesh(name: str, inner_r: float = 0.52, outer_r: float = 1.0,
                             crest_h: float = 0.14, segs: int = 36) -> None:
    """3D sculpted radial shockwave crest ring (replaces blurry soap-bubble dome — ZERO CopyColor!)."""
    verts, uvs, faces = [], [], []
    rows = 3  # inner ground edge, raised compression crest, outer sharp blast edge
    for i in range(segs + 1):
        u = i / float(segs)
        th = u * 2.0 * math.pi
        ct, st = math.cos(th), math.sin(th)
        for rad, y, v in [
            (inner_r, 0.0, 0.0),
            (inner_r + (outer_r - inner_r) * 0.62, crest_h, 0.65),
            (outer_r, 0.02, 1.0),
        ]:
            verts.append((ct * rad, y, st * rad))
            uvs.append((u, v))
    for i in range(segs):
        for j in range(rows - 1):
            a = i * rows + j + 1
            b = (i + 1) * rows + j + 1
            c = (i + 1) * rows + (j + 1) + 1
            d = i * rows + (j + 1) + 1
            faces.append((a, b, c))
            faces.append((a, c, d))
    write_obj(MESH_DIR / name, verts, uvs, faces)


def bake_ground_fissure_mesh(name: str, length: float = 2.15, width: float = 0.74, segs: int = 20) -> None:
    """Ground-hugging jagged erupted ground-fissure crack trough (V=0.5, Y <= 0.032m — zero floating tent!)."""
    verts, uvs, faces = [], [], []
    rng = np.random.default_rng(4040)
    cols = 5
    for i in range(segs + 1):
        u = i / float(segs)
        x = u * length
        env = math.sin(u * math.pi) ** 0.62
        jag = float(rng.uniform(-0.075, 0.075)) * env
        w = width * 0.5 * (0.24 + 0.76 * env)
        row_pts = [
            (x, 0.004, -w + jag, 0.0),
            (x, 0.026 * env + float(rng.uniform(0.0, 0.008)) * env, -w * 0.34 + jag, 0.25),
            (x, 0.006, jag, 0.5),
            (x, 0.026 * env + float(rng.uniform(0.0, 0.008)) * env, w * 0.34 + jag, 0.75),
            (x, 0.004, w + jag, 1.0),
        ]
        for px, py, pz, vv in row_pts:
            verts.append((px, py, pz))
            uvs.append((u, vv))
    for i in range(segs):
        for j in range(cols - 1):
            a = i * cols + j + 1
            b = (i + 1) * cols + j + 1
            c = (i + 1) * cols + (j + 1) + 1
            d = i * cols + (j + 1) + 1
            faces.append((a, b, c))
            faces.append((a, c, d))
    write_obj(MESH_DIR / name, verts, uvs, faces)


def bake_sky_beam_mesh(name: str, radius_bot: float = 0.50, radius_top: float = 0.88,
                       height: float = 9.0, segs: int = 24) -> None:
    """Open-ended twisted volumetric plasma column for Phase-2 Ultimate sky beams."""
    verts, uvs, faces = [], [], []
    rows = 10
    for i in range(rows + 1):
        v = i / float(rows)
        y = v * height
        rad = radius_bot + (radius_top - radius_bot) * (v ** 1.25)
        twist = v * 0.75
        for j in range(segs + 1):
            u = j / float(segs)
            th = u * 2.0 * math.pi + twist
            verts.append((math.cos(th) * rad, y, math.sin(th) * rad))
            uvs.append((u, v))
    stride = segs + 1
    for i in range(rows):
        for j in range(segs):
            a = i * stride + j + 1
            b = (i + 1) * stride + j + 1
            c = (i + 1) * stride + (j + 1) + 1
            d = i * stride + (j + 1) + 1
            faces.append((a, b, c))
            faces.append((a, c, d))
    write_obj(MESH_DIR / name, verts, uvs, faces)


def bake_shadow_kunai_mesh(name: str) -> None:
    """Sculpted diamond-faceted Eastern Shadow Kunai throwing dagger aligned along +Z (replaces Cube!)."""
    verts = [
        # Tip (+Z)
        (0.0, 0.0, 0.36),        # 1
        # Wide diamond blade shoulder
        (0.068, 0.0, 0.06),      # 2 right
        (0.0, 0.028, 0.06),      # 3 top
        (-0.068, 0.0, 0.06),     # 4 left
        (0.0, -0.028, 0.06),     # 5 bottom
        # Guard collar
        (0.026, 0.0, -0.08),     # 6
        (0.0, 0.020, -0.08),     # 7
        (-0.026, 0.0, -0.08),    # 8
        (0.0, -0.020, -0.08),    # 9
        # Pommel ring tail
        (0.044, 0.0, -0.24),     # 10
        (0.0, 0.016, -0.24),     # 11
        (-0.044, 0.0, -0.24),    # 12
        (0.0, -0.016, -0.24),    # 13
        (0.0, 0.0, -0.30),       # 14
    ]
    uvs = [(0.5 + x * 4.0, (z + 0.30) / 0.66) for x, _, z in verts]
    faces = []
    # Tip to shoulder
    for i in range(4):
        a = 2 + i
        b = 2 + ((i + 1) % 4)
        faces.append((1, b, a))
    # Shoulder to guard
    for i in range(4):
        a = 2 + i
        b = 2 + ((i + 1) % 4)
        c = 6 + i
        d = 6 + ((i + 1) % 4)
        faces.append((a, b, d))
        faces.append((a, d, c))
    # Guard to pommel flare
    for i in range(4):
        a = 6 + i
        b = 6 + ((i + 1) % 4)
        c = 10 + i
        d = 10 + ((i + 1) % 4)
        faces.append((a, b, d))
        faces.append((a, d, c))
    # Pommel cap
    for i in range(4):
        a = 10 + i
        b = 10 + ((i + 1) % 4)
        faces.append((a, b, 14))
    write_obj(MESH_DIR / name, verts, uvs, faces)


def main() -> None:
    print("Baking AAA Non-Plastic SF4 3D VFX meshes & mobile-optimized organic textures...")
    bake_slash_noise_flow(512)
    bake_wispy_smoke_particle(256)
    bake_ink_shadow_flipbook(grid=8, cell=64)
    bake_golden_cloud_flipbook(grid=8, cell=64)
    bake_ground_crater_decal_tex(512)
    bake_volumetric_beam_tex(256)

    # Remove bloated unused 1024px textures that wasted iOS bundle & VRAM!
    for obsolete in ("T_VFX_SparkBurst_8x8.png", "T_VFX_Lightning_8x8.png", "T_VFX_ShockwaveNormal.png"):
        p = TEX_DIR / obsolete
        if p.exists():
            p.unlink()
            print(f"  removed obsolete {p.relative_to(ROOT)}")

    bake_curved_slash_mesh("M_VFX_CrescentSlash3D.obj", arc_deg=155, inner_r=0.52, outer_r=1.02,
                           thickness_z=0.09, twist_rad=0.28, horizontal_xz=False)
    bake_curved_slash_mesh("M_VFX_WideHorizontalArc3D.obj", arc_deg=210, inner_r=0.54, outer_r=1.18,
                           thickness_z=0.11, twist_rad=0.32, horizontal_xz=True)
    bake_shockwave_ring_mesh("M_VFX_ShockwaveDome3D.obj", inner_r=0.50, outer_r=1.0, crest_h=0.12, segs=36)
    bake_ground_fissure_mesh("M_VFX_GroundFissure3D.obj")
    bake_sky_beam_mesh("M_VFX_SkyBeamColumn3D.obj")
    bake_shadow_kunai_mesh("M_VFX_ShadowKunai3D.obj")
    print("DONE: All AAA non-plastic SF4 Unity URP VFX assets generated.")


if __name__ == "__main__":
    main()
