#!/usr/bin/env python3
"""Generates production 3D VFX meshes (.obj) and high-res 8x8 flipbook / noise / normal
refraction textures (.png) for the Unity URP SF4-parity combat engine (100% free & deterministic).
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
    nx0 = n00 * (1.0 - u) + n10 * u
    nx1 = n01 * (1.0 - u) + n11 * u
    return nx0 * (1.0 - v) + nx1 * v


def fbm(x: np.ndarray, y: np.ndarray, octaves: int = 4, seed: int = 1) -> np.ndarray:
    total = np.zeros_like(x, dtype=np.float32)
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for i in range(octaves):
        total += value_noise_2d(x * freq, y * freq, seed + i * 31) * amp
        norm += amp
        amp *= 0.5
        freq *= 2.03
    return total / max(norm, 1e-6)


def save_rgba(arr: np.ndarray, path: Path) -> None:
    arr = np.clip(arr * 255.0, 0, 255).astype(np.uint8)
    Image.fromarray(arr, mode="RGBA").save(path, optimize=True)
    print(f"  baked {path.relative_to(ROOT)} ({path.stat().st_size // 1024} KB)")


def bake_slash_noise_flow(size: int = 512) -> None:
    """Seamless directional FBM + fibrous blade-streak noise mask for 3D curved slash dissolve."""
    gy, gx = np.mgrid[0:size, 0:size].astype(np.float32) / size
    # Tileable via periodic domain warping
    ang_x = gx * 2.0 * np.pi
    ang_y = gy * 2.0 * np.pi
    # R: anisotropic streak flow along U (blade arc); G: turbulent smoke dissolve; B: sharp core filament
    streak = fbm(np.cos(ang_x) * 2.2 + 4.0, np.sin(ang_y) * 9.0 + gy * 12.0, octaves=4, seed=11)
    cloud = fbm(np.cos(ang_x) * 3.5 + 8.0, np.sin(ang_y) * 3.5 + np.cos(ang_y) * 3.5, octaves=5, seed=29)
    filament = np.power(np.clip(1.0 - np.abs(gy * 2.0 - 1.0), 0.0, 1.0), 1.6) * (0.45 + 0.55 * streak)
    alpha = np.clip(filament * 1.25, 0.0, 1.0)
    rgba = np.stack([streak, cloud, filament, alpha], axis=-1)
    save_rgba(rgba, TEX_DIR / "T_VFX_SlashNoiseFlow.png")


def bake_shockwave_normal(size: int = 512) -> None:
    """Radial ring distortion normal map for `_CameraOpaqueTexture` heat/shockwave refraction."""
    gy, gx = np.mgrid[0:size, 0:size].astype(np.float32) / size
    dx = gx * 2.0 - 1.0
    dy = gy * 2.0 - 1.0
    r = np.sqrt(dx * dx + dy * dy) + 1e-6
    # Dual concentric compression crest with subtle organic ripple
    ripple = fbm(dx * 5.0 + 3.0, dy * 5.0 + 7.0, octaves=3, seed=71) * 0.045
    rr = r + ripple
    ring1 = np.exp(-((rr - 0.68) / 0.14) ** 2)
    ring2 = np.exp(-((rr - 0.44) / 0.10) ** 2) * 0.45
    radial_slope = (rr - 0.68) * ring1 * -4.2 + (rr - 0.44) * ring2 * -2.8
    edge_mask = np.clip((1.0 - r) / 0.14, 0.0, 1.0) * np.clip(r / 0.08, 0.0, 1.0)
    nx = (dx / r) * radial_slope * edge_mask
    ny = (dy / r) * radial_slope * edge_mask
    nz = np.sqrt(np.clip(1.0 - nx * nx - ny * ny, 0.05, 1.0))
    rgba = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5, np.clip((ring1 + ring2) * edge_mask, 0.0, 1.0)], axis=-1)
    save_rgba(rgba, TEX_DIR / "T_VFX_ShockwaveNormal.png")


def bake_spark_burst_flipbook(grid: int = 8, cell: int = 128) -> None:
    """1024x1024 8x8 directional forged-steel impact spark & hot-core flare flipbook."""
    total = grid * cell
    atlas = np.zeros((total, total, 4), dtype=np.float32)
    rng = np.random.default_rng(20261208)
    n_sparks = 34
    angles = rng.uniform(0, 2 * np.pi, n_sparks)
    speeds = rng.uniform(0.38, 1.05, n_sparks)
    sizes = rng.uniform(0.012, 0.028, n_sparks)
    grav = 0.65

    cy, cx = np.mgrid[0:cell, 0:cell].astype(np.float32) / cell * 2.0 - 1.0
    r = np.sqrt(cx * cx + cy * cy)

    for idx in range(grid * grid):
        t = idx / float(grid * grid - 1)
        row, col = divmod(idx, grid)
        frame = np.zeros((cell, cell, 4), dtype=np.float32)
        # Hot central flash star that peaks at frame 2 and dissipates fast
        core_env = math.exp(-((t - 0.05) / 0.12) ** 2)
        core = np.exp(-(r / (0.14 + 0.22 * t)) ** 2) * core_env
        cross = (np.exp(-np.abs(cy) * 28.0) * np.exp(-np.abs(cx) * 3.5) +
                 np.exp(-np.abs(cx) * 28.0) * np.exp(-np.abs(cy) * 3.5)) * core_env * 0.9
        lum = core * 1.4 + cross

        for s in range(n_sparks):
            vx = math.cos(angles[s]) * speeds[s]
            vy = math.sin(angles[s]) * speeds[s]
            px = vx * t
            py = vy * t + 0.5 * grav * t * t
            # Velocity tangent for stretched glowing spark streak
            tvx = vx
            tvy = vy + grav * t
            vlen = math.hypot(tvx, tvy) + 1e-5
            ux, uy = tvx / vlen, tvy / vlen
            dx = cx - px
            dy = cy - py
            along = dx * ux + dy * uy
            perp = -dx * uy + dy * ux
            streak_len = 0.06 + 0.14 * min(1.0, vlen) * (1.0 - t * 0.5)
            d_along = np.maximum(0.0, np.abs(along + streak_len * 0.35) - streak_len * 0.5)
            d2 = (d_along / (sizes[s] * 1.1)) ** 2 + (perp / (sizes[s] * 0.65)) ** 2
            fade = max(0.0, (1.0 - t) ** 1.35)
            lum += np.exp(-d2 * 1.6) * fade * 1.25

        # White-hot core -> molten gold -> ember orange gradient (triggers real URP HDR Bloom!)
        frame[..., 0] = np.clip(lum * 1.35, 0.0, 1.0)
        frame[..., 1] = np.clip(np.power(np.clip(lum, 0.0, 1.0), 1.35) * 1.15, 0.0, 1.0)
        frame[..., 2] = np.clip(np.power(np.clip(lum, 0.0, 1.0), 2.4) * 0.95, 0.0, 1.0)
        frame[..., 3] = np.clip(lum, 0.0, 1.0)
        atlas[row * cell:(row + 1) * cell, col * cell:(col + 1) * cell] = frame

    save_rgba(atlas, TEX_DIR / "T_VFX_SparkBurst_8x8.png")


def bake_fluid_puff_flipbook(name: str, seed: int, tint_core: tuple[float, float, float],
                             tint_rim: tuple[float, float, float], swirl: float = 1.8,
                             grid: int = 8, cell: int = 128) -> None:
    """1024x1024 8x8 evolving turbulent smoke/ink/golden-cloud flipbook with curling dissipation."""
    total = grid * cell
    atlas = np.zeros((total, total, 4), dtype=np.float32)
    cy, cx = np.mgrid[0:cell, 0:cell].astype(np.float32) / cell * 2.0 - 1.0
    r = np.sqrt(cx * cx + cy * cy) + 1e-5
    ang = np.arctan2(cy, cx)

    for idx in range(grid * grid):
        t = idx / float(grid * grid - 1)
        row, col = divmod(idx, grid)
        # Expanding billow radius + curling vortex coordinates
        expand = 0.24 + 0.66 * (1.0 - (1.0 - t) ** 2.2)
        rot = ang + swirl * (0.35 + t * 0.85) * np.exp(-r * 1.2)
        wx = np.cos(rot) * (r / max(expand, 0.15)) * 2.3 + t * 1.1
        wy = np.sin(rot) * (r / max(expand, 0.15)) * 2.3 - t * 1.4
        n1 = fbm(wx + 4.0, wy + 2.0, octaves=4, seed=seed)
        n2 = fbm(wx * 2.1 - 3.0, wy * 2.1 + 5.0, octaves=3, seed=seed + 53)
        radial = np.clip(1.0 - (r / expand) ** 1.85, 0.0, 1.0)
        # Dissolve outward from center near end of lifecycle
        dissolve_cut = 0.18 + 0.56 * (t ** 1.45)
        density = np.clip((radial * (0.45 + 0.85 * n1) - dissolve_cut) * 2.6, 0.0, 1.0)
        rim = np.clip(density * (1.0 - density) * 3.8 + n2 * 0.35 * density, 0.0, 1.0)
        fade = math.sin(min(1.0, t / 0.12) * math.pi * 0.5) * max(0.0, (1.0 - max(0.0, (t - 0.55) / 0.45)) ** 1.2)
        alpha = np.clip(density * fade, 0.0, 1.0)
        r_ch = tint_core[0] * (1.0 - rim) + tint_rim[0] * rim
        g_ch = tint_core[1] * (1.0 - rim) + tint_rim[1] * rim
        b_ch = tint_core[2] * (1.0 - rim) + tint_rim[2] * rim
        frame = np.stack([np.clip(r_ch, 0, 1), np.clip(g_ch, 0, 1), np.clip(b_ch, 0, 1), alpha], axis=-1)
        atlas[row * cell:(row + 1) * cell, col * cell:(col + 1) * cell] = frame

    save_rgba(atlas, TEX_DIR / name)


def bake_lightning_flipbook(grid: int = 8, cell: int = 128) -> None:
    """1024x1024 8x8 branching jagged vertical dark-lightning flipbook for Xu Xiao & Liu Quanwei."""
    total = grid * cell
    atlas = np.zeros((total, total, 4), dtype=np.float32)
    cy, cx = np.mgrid[0:cell, 0:cell].astype(np.float32) / cell  # 0..1

    for idx in range(grid * grid):
        row, col = divmod(idx, grid)
        t = idx / float(grid * grid - 1)
        rng = np.random.default_rng(7700 + idx * 17)
        # Main bolt polyline + 2 jagged side forks
        segs = 14
        ys = np.linspace(0.04, 0.96, segs)
        xs = np.zeros(segs)
        xs[0] = 0.5 + rng.uniform(-0.08, 0.08)
        for k in range(1, segs):
            xs[k] = np.clip(xs[k - 1] + rng.uniform(-0.12, 0.12), 0.16, 0.84)
        xs[-1] = 0.5 + rng.uniform(-0.06, 0.06)

        dist = np.full((cell, cell), 10.0, dtype=np.float32)
        for k in range(segs - 1):
            ax, ay = xs[k], ys[k]
            bx, by = xs[k + 1], ys[k + 1]
            vx, vy = bx - ax, by - ay
            l2 = vx * vx + vy * vy + 1e-6
            proj = np.clip(((cx - ax) * vx + (cy - ay) * vy) / l2, 0.0, 1.0)
            qx = ax + vx * proj
            qy = ay + vy * proj
            d = np.sqrt((cx - qx) ** 2 + (cy - qy) ** 2)
            dist = np.minimum(dist, d)

        # Two crisp side forks
        for f in range(2):
            fk = int(rng.integers(3, segs - 4))
            fx0, fy0 = xs[fk], ys[fk]
            side = -1.0 if f == 0 else 1.0
            fx1, fy1 = np.clip(fx0 + side * rng.uniform(0.14, 0.28), 0.06, 0.94), min(0.95, fy0 + rng.uniform(0.12, 0.25))
            vx, vy = fx1 - fx0, fy1 - fy0
            l2 = vx * vx + vy * vy + 1e-6
            proj = np.clip(((cx - fx0) * vx + (cy - fy0) * vy) / l2, 0.0, 1.0)
            d = np.sqrt((cx - (fx0 + vx * proj)) ** 2 + (cy - (fy0 + vy * proj)) ** 2) * 1.45
            dist = np.minimum(dist, d)

        flicker = 0.72 + 0.28 * math.sin(idx * 2.4)
        env = max(0.0, 1.0 - max(0.0, (t - 0.65) / 0.35)) * flicker
        core = np.exp(-(dist / 0.014) ** 2) * 1.45
        halo = np.exp(-(dist / 0.065) ** 2) * 0.72
        v_fade = np.clip(cy / 0.08, 0.0, 1.0) * np.clip((1.0 - cy) / 0.08, 0.0, 1.0)
        lum = (core + halo) * v_fade * env
        frame = np.stack([
            np.clip(core * 0.92 + halo * 0.32, 0, 1),
            np.clip(core * 0.98 + halo * 0.86, 0, 1),
            np.clip(core * 1.00 + halo * 1.00, 0, 1),
            np.clip(lum, 0, 1),
        ], axis=-1)
        atlas[row * cell:(row + 1) * cell, col * cell:(col + 1) * cell] = frame

    save_rgba(atlas, TEX_DIR / "T_VFX_Lightning_8x8.png")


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
                           thickness_z: float, twist_rad: float, segs: int = 36) -> None:
    """3D curved tapered crescent slash ribbon with polar UVs (U=along sweep, V=inner->outer edge)."""
    verts, uvs, faces = [], [], []
    half_arc = math.radians(arc_deg) * 0.5
    rings = 3  # inner, spine-raised ridge, outer sharp blade edge
    for i in range(segs + 1):
        u = i / float(segs)
        ang = -half_arc + u * (2.0 * half_arc)
        # Taper width sharply at leading tip and trailing tail like a real SF4 sword wave!
        taper = math.sin(u * math.pi) ** 0.72
        r_in = outer_r - (outer_r - inner_r) * taper
        r_mid = 0.5 * (r_in + outer_r)
        tw = (u - 0.5) * twist_rad
        for j, (rad, v, z_off) in enumerate([
            (r_in, 0.0, -thickness_z * 0.25 * taper),
            (r_mid, 0.55, thickness_z * taper),
            (outer_r, 1.0, 0.0),
        ]):
            lx = math.cos(ang) * rad
            ly = math.sin(ang) * rad
            # Subtle helical pitch twist for 3D volumetric readability from side camera
            lz = z_off + math.sin(tw) * (rad - inner_r) * 0.28
            verts.append((lx, ly, lz))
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


def bake_shockwave_dome_mesh(name: str, radius: float = 1.0, rings: int = 12, segs: int = 32) -> None:
    """Hemispherical shockwave refraction dome for `_CameraOpaqueTexture` screen-space distortion."""
    verts, uvs, faces = [], [], []
    for i in range(rings + 1):
        v = i / float(rings)
        phi = v * (math.pi * 0.5)
        y = math.cos(phi) * radius
        rr = math.sin(phi) * radius
        for j in range(segs + 1):
            u = j / float(segs)
            theta = u * 2.0 * math.pi
            verts.append((math.cos(theta) * rr, y, math.sin(theta) * rr))
            uvs.append((0.5 + 0.5 * math.sin(phi) * math.cos(theta), 0.5 + 0.5 * math.sin(phi) * math.sin(theta)))
    stride = segs + 1
    for i in range(rings):
        for j in range(segs):
            a = i * stride + j + 1
            b = (i + 1) * stride + j + 1
            c = (i + 1) * stride + (j + 1) + 1
            d = i * stride + (j + 1) + 1
            faces.append((a, b, c))
            faces.append((a, c, d))
    write_obj(MESH_DIR / name, verts, uvs, faces)


def bake_ground_fissure_mesh(name: str, length: float = 2.6, width: float = 0.85, segs: int = 20) -> None:
    """3D jagged radial erupted ground-fissure shards & glowing crack trough for heavy/ultimate slams."""
    verts, uvs, faces = [], [], []
    rng = np.random.default_rng(4040)
    cols = 5  # left outer, left ridge, center glowing trough, right ridge, right outer
    for i in range(segs + 1):
        u = i / float(segs)
        x = u * length
        env = math.sin(u * math.pi) ** 0.65
        jag = float(rng.uniform(-0.08, 0.08)) * env
        w = width * 0.5 * (0.28 + 0.72 * env)
        row_pts = [
            (x, 0.01, -w + jag, 0.0),
            (x, 0.16 * env + float(rng.uniform(0.0, 0.07)) * env, -w * 0.34 + jag, 0.25),
            (x, 0.02, jag, 0.5),
            (x, 0.16 * env + float(rng.uniform(0.0, 0.07)) * env, w * 0.34 + jag, 0.75),
            (x, 0.01, w + jag, 1.0),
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


def bake_sky_beam_mesh(name: str, radius_bot: float = 0.55, radius_top: float = 0.92,
                       height: float = 9.5, segs: int = 28) -> None:
    """Open-ended twisted volumetric cylinder column for Phase-2 Ultimate super-flash sky beams."""
    verts, uvs, faces = [], [], []
    rows = 12
    for i in range(rows + 1):
        v = i / float(rows)
        y = v * height
        rad = radius_bot + (radius_top - radius_bot) * (v ** 1.3)
        twist = v * 0.85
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


def main() -> None:
    print("Baking Unity URP SF4 3D VFX meshes & 8x8 flipbook textures...")
    bake_slash_noise_flow()
    bake_shockwave_normal()
    bake_spark_burst_flipbook()
    bake_fluid_puff_flipbook("T_VFX_InkShadow_8x8.png", seed=101,
                             tint_core=(0.04, 0.09, 0.18), tint_rim=(0.24, 0.90, 1.00), swirl=2.2)
    bake_fluid_puff_flipbook("T_VFX_GoldenCloud_8x8.png", seed=307,
                             tint_core=(1.00, 0.96, 0.82), tint_rim=(1.00, 0.78, 0.22), swirl=1.4)
    bake_lightning_flipbook()

    bake_curved_slash_mesh("M_VFX_CrescentSlash3D.obj", arc_deg=175, inner_r=0.82, outer_r=1.68,
                           thickness_z=0.14, twist_rad=0.42)
    bake_curved_slash_mesh("M_VFX_WideHorizontalArc3D.obj", arc_deg=235, inner_r=0.95, outer_r=2.15,
                           thickness_z=0.18, twist_rad=0.65)
    bake_shockwave_dome_mesh("M_VFX_ShockwaveDome3D.obj")
    bake_ground_fissure_mesh("M_VFX_GroundFissure3D.obj")
    bake_sky_beam_mesh("M_VFX_SkyBeamColumn3D.obj")
    print("DONE: All SF4 Unity URP VFX assets generated.")


if __name__ == "__main__":
    main()
