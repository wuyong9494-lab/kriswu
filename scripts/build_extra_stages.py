#!/usr/bin/env python3
"""Build 3 original sculpted PBR 3D Shadow Arena dynamic stages (.glb) + Radiance RGBE (.hdr) IBLs:
  1. DuelStage_BambooShrine.glb + DuelEnv_MoonBamboo.hdr   (月夜竹林神社)
  2. DuelStage_CrimsonCliff.glb + DuelEnv_CrimsonDusk.hdr  (赤焰断壁古战场)
  3. DuelStage_FrostBridge.glb  + DuelEnv_FrostMist.hdr    (霜雪悬桥)

Pure Python (numpy + Pillow) glTF 2.0 binary exporter with multi-scale Sobel Normal maps,
Cavity AO + Roughness + Metallic ORM maps, unlit curved sky cycloramas (`KHR_materials_unlit`),
and exact SceneKit Y-up arena framing (X in [0..10], Y = 0 combat floor, Z = 0 combat plane).
"""
from __future__ import annotations

import io
import json
import math
import os
import random
import struct
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

OUT_RES = Path("App/Resources/DuelCharacters")
ART_DIR = Path(os.environ.get("DUEL_STAGE_ART_DIR", "art/duel_stages"))


def find_art(prefix: str) -> Path:
    matches = sorted(ART_DIR.glob(f"{prefix}_*.jpg")) + sorted(ART_DIR.glob(f"{prefix}_*.png"))
    if not matches:
        raise FileNotFoundError(
            f"Missing generated source artwork: {prefix} in {ART_DIR} (set DUEL_STAGE_ART_DIR to source artwork folder)"
        )
    return matches[-1]


# ---------------------------------------------------------------------------
# PBR texture + Radiance RGBE (.hdr) IBL synthesis
# ---------------------------------------------------------------------------
def load_rgb(path: Path, target_w: int, target_h: int) -> np.ndarray:
    im = Image.open(path).convert("RGB").resize((target_w, target_h), Image.Resampling.LANCZOS)
    return np.asarray(im, dtype=np.float32) / 255.0


def encode_jpeg(arr: np.ndarray, quality: int = 86) -> bytes:
    u8 = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    buf = io.BytesIO()
    Image.fromarray(u8, mode="RGB").save(buf, format="JPEG", quality=quality, optimize=True)
    return buf.getvalue()


def encode_png(arr: np.ndarray) -> bytes:
    u8 = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    buf = io.BytesIO()
    Image.fromarray(u8, mode="RGB").save(buf, format="PNG", compress_level=8)
    return buf.getvalue()


def box_blur_wrap(x: np.ndarray, radius: int) -> np.ndarray:
    if radius <= 0:
        return x.copy()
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


def height_to_normal(height: np.ndarray, strength_fine: float = 2.6, strength_broad: float = 1.8) -> np.ndarray:
    h_fine = height
    h_med = box_blur_wrap(height, 3)

    def sobel(h: np.ndarray):
        dx = (
            -np.roll(np.roll(h, 1, 0), 1, 1)
            + np.roll(np.roll(h, 1, 0), -1, 1)
            - 2.0 * np.roll(h, 1, 1)
            + 2.0 * np.roll(h, -1, 1)
            - np.roll(np.roll(h, -1, 0), 1, 1)
            + np.roll(np.roll(h, -1, 0), -1, 1)
        ) * 0.25
        dy = (
            -np.roll(np.roll(h, 1, 0), 1, 1)
            - 2.0 * np.roll(h, 1, 0)
            - np.roll(np.roll(h, 1, 0), -1, 1)
            + np.roll(np.roll(h, -1, 0), 1, 1)
            + 2.0 * np.roll(h, -1, 0)
            + np.roll(np.roll(h, -1, 0), -1, 1)
        ) * 0.25
        return dx, dy

    dx1, dy1 = sobel(h_fine)
    dx2, dy2 = sobel(h_med)
    nx = -(dx1 * strength_fine + dx2 * strength_broad)
    ny = dy1 * strength_fine + dy2 * strength_broad
    nz = np.ones_like(nx)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    n = np.stack([nx * inv_len * 0.5 + 0.5, ny * inv_len * 0.5 + 0.5, nz * inv_len * 0.5 + 0.5], axis=-1)
    return np.clip(n, 0.0, 1.0)


def make_pbr_maps(
    src_path: Path,
    *,
    albedo_size: int = 1024,
    rough_range: tuple[float, float] = (0.55, 0.92),
    metal_range: tuple[float, float] = (0.0, 0.04),
    normal_fine: float = 3.0,
    normal_broad: float = 2.0,
    ao_strength: float = 0.62,
    albedo_tint: tuple[float, float, float] = (1.0, 1.0, 1.0),
) -> tuple[bytes, bytes, bytes]:
    rgb = load_rgb(src_path, albedo_size, albedo_size)
    rgb = np.clip(rgb * np.array(albedo_tint, dtype=np.float32)[None, None, :], 0.0, 1.0)
    lum = 0.299 * rgb[:, :, 0] + 0.587 * rgb[:, :, 1] + 0.114 * rgb[:, :, 2]
    broad = box_blur_wrap(lum, 10)
    height = np.clip(0.65 * lum + 0.35 * np.clip(lum - broad + 0.5, 0.0, 1.0), 0.0, 1.0)
    normal = height_to_normal(height, strength_fine=normal_fine, strength_broad=normal_broad)
    cavity = np.clip((lum - broad) * 2.4 + 0.82, 0.0, 1.0)
    ao = np.clip(1.0 - ao_strength * (1.0 - np.minimum(cavity, np.clip(lum * 1.45, 0.0, 1.0))), 0.30, 1.0)
    r_lo, r_hi = rough_range
    rough = r_hi - (r_hi - r_lo) * np.clip((lum - 0.12) / 0.65, 0.0, 1.0)
    m_lo, m_hi = metal_range
    metal = m_lo + (m_hi - m_lo) * np.clip((lum - 0.15) / 0.60, 0.0, 1.0)
    orm = np.stack([ao, np.clip(rough, 0.06, 0.99), np.clip(metal, 0.0, 1.0)], axis=-1)

    if albedo_size >= 1024:
        normal_small = normal.reshape(albedo_size // 2, 2, albedo_size // 2, 2, 3).mean(axis=(1, 3))
        nv = normal_small * 2.0 - 1.0
        nlen = np.sqrt(np.sum(nv * nv, axis=-1, keepdims=True) + 1e-8)
        normal_small = np.clip((nv / nlen) * 0.5 + 0.5, 0.0, 1.0)
        orm_small = orm.reshape(albedo_size // 2, 2, albedo_size // 2, 2, 3).mean(axis=(1, 3))
    else:
        normal_small = normal
        orm_small = orm

    return encode_jpeg(rgb, quality=86), encode_png(normal_small), encode_png(orm_small)


def write_radiance_hdr(rgb: np.ndarray, path: Path) -> None:
    h, w, _ = rgb.shape
    rgb = np.maximum(rgb.astype(np.float32), 0.0)
    mx = np.max(rgb, axis=-1)
    rgbe = np.zeros((h, w, 4), dtype=np.uint8)
    nz = mx > 1e-32
    mant, exp = np.frexp(mx[nz])
    scale = (mant * 256.0) / mx[nz]
    rgbe[nz, 0] = np.clip(rgb[nz, 0] * scale, 0, 255).astype(np.uint8)
    rgbe[nz, 1] = np.clip(rgb[nz, 1] * scale, 0, 255).astype(np.uint8)
    rgbe[nz, 2] = np.clip(rgb[nz, 2] * scale, 0, 255).astype(np.uint8)
    rgbe[nz, 3] = np.clip(exp + 128, 0, 255).astype(np.uint8)
    header = f"#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y {h} +X {w}\n".encode("ascii")
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as f:
        f.write(header)
        f.write(rgbe.tobytes())
    print(f"[ibl] wrote {path.name} ({w}x{h}, {path.stat().st_size // 1024} KB)")


def build_stage_hdr(
    sky_path: Path,
    out_path: Path,
    *,
    sky_gain: float,
    ground_col: tuple[float, float, float],
    key_dir: tuple[float, float, float],
    key_col: tuple[float, float, float],
    key_gain: float,
    rim_dir: tuple[float, float, float],
    rim_col: tuple[float, float, float],
    rim_gain: float,
) -> None:
    W, H = 512, 256
    sky_small = load_rgb(sky_path, W, H // 2)
    sky_lin = np.power(np.clip(sky_small, 0.0, 1.0), 2.2)

    u = np.linspace(0.0, 1.0, W, endpoint=False)[None, :]
    v = np.linspace(0.0, 1.0, H, endpoint=False)[:, None]
    theta = v * math.pi
    phi = (u - 0.5) * 2.0 * math.pi
    dx = np.sin(theta) * np.sin(phi)
    dy = np.cos(theta)
    dz = -np.sin(theta) * np.cos(phi)

    env = np.zeros((H, W, 3), dtype=np.float32)
    env[: H // 2, :, :] = sky_lin * sky_gain
    ground_t = np.clip((v[H // 2 :, :] - 0.5) * 2.0, 0.0, 1.0)
    horizon_row = sky_lin[-1:, :, :] * 0.72
    earth = np.array(ground_col, dtype=np.float32)[None, None, :]
    env[H // 2 :, :, :] = horizon_row * (1.0 - ground_t[:, :, None]) + earth * ground_t[:, :, None]

    kd = np.array(key_dir, dtype=np.float32)
    kd /= np.linalg.norm(kd)
    kdot = np.clip(dx * kd[0] + dy * kd[1] + dz * kd[2], 0.0, 1.0)
    kdisk = np.power(kdot, 72.0) * key_gain + np.power(kdot, 10.0) * (key_gain * 0.16)
    env += kdisk[:, :, None] * np.array(key_col, dtype=np.float32)[None, None, :]

    rd = np.array(rim_dir, dtype=np.float32)
    rd /= np.linalg.norm(rd)
    rdot = np.clip(dx * rd[0] + dy * rd[1] + dz * rd[2], 0.0, 1.0)
    rlobe = np.power(rdot, 20.0) * rim_gain
    env += rlobe[:, :, None] * np.array(rim_col, dtype=np.float32)[None, None, :]

    write_radiance_hdr(env, out_path)


# ---------------------------------------------------------------------------
# Sculpted 3D Geometry Builder + Clean glTF 2.0 Binary (.glb) Packer
# ---------------------------------------------------------------------------
class MeshBuilder:
    def __init__(self, name: str, material_index: int, uv_scale: float = 0.50):
        self.name = name
        self.material_index = material_index
        self.uv_scale = uv_scale
        self.positions: list[tuple[float, float, float]] = []
        self.normals: list[tuple[float, float, float]] = []
        self.uvs: list[tuple[float, float]] = []
        self.indices: list[int] = []

    def add_quad(
        self,
        p0: tuple[float, float, float],
        p1: tuple[float, float, float],
        p2: tuple[float, float, float],
        p3: tuple[float, float, float],
        uvs: list[tuple[float, float]] | None = None,
        normal: tuple[float, float, float] | None = None,
    ) -> None:
        if normal is None:
            v0, v1, v2 = np.array(p0), np.array(p1), np.array(p2)
            n = np.cross(v1 - v0, v2 - v0)
            nl = float(np.linalg.norm(n))
            normal = tuple((n / nl).tolist()) if nl > 1e-8 else (0.0, 1.0, 0.0)
        if uvs is None:
            nx, ny, nz = abs(normal[0]), abs(normal[1]), abs(normal[2])
            s = self.uv_scale
            pts = [p0, p1, p2, p3]
            if ny >= nx and ny >= nz:
                uvs = [(p[0] * s, p[2] * s) for p in pts]
            elif nx >= nz:
                uvs = [(p[2] * s, p[1] * s) for p in pts]
            else:
                uvs = [(p[0] * s, p[1] * s) for p in pts]
        base = len(self.positions)
        for p, uv in zip((p0, p1, p2, p3), uvs):
            self.positions.append(p)
            self.normals.append(normal)
            self.uvs.append(uv)
        self.indices.extend([base, base + 1, base + 2, base, base + 2, base + 3])

    def add_box(
        self,
        center: tuple[float, float, float],
        size: tuple[float, float, float],
        rot_y: float = 0.0,
        rot_z: float = 0.0,
        rot_x: float = 0.0,
        taper_top: float = 1.0,
    ) -> None:
        cx, cy, cz = center
        hx, hy, hz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
        tx, tz = hx * taper_top, hz * taper_top
        local = [
            (-hx, -hy, -hz),
            (hx, -hy, -hz),
            (hx, -hy, hz),
            (-hx, -hy, hz),
            (-tx, hy, -tz),
            (tx, hy, -tz),
            (tx, hy, tz),
            (-tx, hy, tz),
        ]
        cy_, sy_ = math.cos(rot_y), math.sin(rot_y)
        cz_, sz_ = math.cos(rot_z), math.sin(rot_z)
        cx_, sx_ = math.cos(rot_x), math.sin(rot_x)

        def xform(pt: tuple[float, float, float]) -> tuple[float, float, float]:
            x, y, z = pt
            # X rot
            y, z = y * cx_ - z * sx_, y * sx_ + z * cx_
            # Z rot
            x, y = x * cz_ - y * sz_, x * sz_ + y * cz_
            # Y rot
            x, z = x * cy_ + z * sy_, -x * sy_ + z * cy_
            return (x + cx, y + cy, z + cz)

        v = [xform(p) for p in local]
        # 6 outward faces (CCW)
        self.add_quad(v[3], v[2], v[6], v[7])  # +Z front
        self.add_quad(v[1], v[0], v[4], v[5])  # -Z back
        self.add_quad(v[0], v[3], v[7], v[4])  # -X left
        self.add_quad(v[2], v[1], v[5], v[6])  # +X right
        self.add_quad(v[7], v[6], v[5], v[4])  # +Y top
        self.add_quad(v[0], v[1], v[2], v[3])  # -Y bottom

    def add_cylinder(
        self,
        base_pos: tuple[float, float, float],
        height: float,
        r_bottom: float,
        r_top: float,
        sides: int = 10,
        lean_x: float = 0.0,
        lean_z: float = 0.0,
        cap_top: bool = True,
    ) -> None:
        bx, by, bz = base_pos
        bot = []
        top = []
        for i in range(sides):
            ang = 2.0 * math.pi * i / sides
            ca, sa = math.cos(ang), math.sin(ang)
            bot.append((bx + ca * r_bottom, by, bz + sa * r_bottom))
            top.append((bx + lean_x + ca * r_top, by + height, bz + lean_z + sa * r_top))
        for i in range(sides):
            j = (i + 1) % sides
            u0, u1 = i / sides, (i + 1) / sides
            # Outward radial normal for smooth cylinders
            ang0 = 2.0 * math.pi * i / sides
            ang1 = 2.0 * math.pi * j / sides
            nmid = (math.cos(0.5 * (ang0 + ang1)), 0.0, math.sin(0.5 * (ang0 + ang1)))
            self.add_quad(
                bot[j],
                bot[i],
                top[i],
                top[j],
                uvs=[(u1, 0.0), (u0, 0.0), (u0, height * self.uv_scale), (u1, height * self.uv_scale)],
                normal=nmid,
            )
        if cap_top and sides >= 3:
            c = (bx + lean_x, by + height, bz + lean_z)
            base_idx = len(self.positions)
            self.positions.append(c)
            self.normals.append((0.0, 1.0, 0.0))
            self.uvs.append((0.5, 0.5))
            for i in range(sides):
                self.positions.append(top[i])
                self.normals.append((0.0, 1.0, 0.0))
                ang = 2.0 * math.pi * i / sides
                self.uvs.append((0.5 + 0.5 * math.cos(ang), 0.5 + 0.5 * math.sin(ang)))
            for i in range(sides):
                j = (i + 1) % sides
                self.indices.extend([base_idx, base_idx + 1 + j, base_idx + 1 + i])

    def add_tube_along_curve(
        self,
        points: list[tuple[float, float, float]],
        radius: float,
        sides: int = 8,
    ) -> None:
        rings: list[list[tuple[float, float, float]]] = []
        up_ref = np.array([0.0, 1.0, 0.0])
        for idx, pt in enumerate(points):
            p = np.array(pt, dtype=np.float64)
            if idx == 0:
                t = np.array(points[1]) - p
            elif idx == len(points) - 1:
                t = p - np.array(points[-2])
            else:
                t = np.array(points[idx + 1]) - np.array(points[idx - 1])
            tl = float(np.linalg.norm(t))
            t = t / tl if tl > 1e-8 else np.array([1.0, 0.0, 0.0])
            ref = up_ref if abs(float(np.dot(t, up_ref))) < 0.92 else np.array([0.0, 0.0, 1.0])
            b1 = np.cross(t, ref)
            b1 /= max(1e-8, float(np.linalg.norm(b1)))
            b2 = np.cross(t, b1)
            ring = []
            for s in range(sides):
                ang = 2.0 * math.pi * s / sides
                offset = (math.cos(ang) * b1 + math.sin(ang) * b2) * radius
                ring.append(tuple((p + offset).tolist()))
            rings.append(ring)
        for k in range(len(rings) - 1):
            r0, r1 = rings[k], rings[k + 1]
            for s in range(sides):
                sn = (s + 1) % sides
                self.add_quad(r0[s], r0[sn], r1[sn], r1[s])

    def add_curved_sky_dome(
        self,
        center_x: float = 5.0,
        radius: float = 22.5,
        y_bot: float = -2.2,
        y_top: float = 12.0,
        arc_segs: int = 32,
        v_segs: int = 6,
    ) -> None:
        ang_min, ang_max = math.radians(-68.0), math.radians(68.0)
        grid = []
        for j in range(v_segs + 1):
            tv = j / v_segs
            y = y_bot + (y_top - y_bot) * tv
            row = []
            for i in range(arc_segs + 1):
                tu = i / arc_segs
                ang = ang_min + (ang_max - ang_min) * tu
                x = center_x + math.sin(ang) * radius
                z = -math.cos(ang) * radius  # -Z behind fighters, facing +Z camera!
                # glTF UV V=0 is top of image, V=1 is bottom
                row.append(((x, y, z), (tu, 1.0 - tv), (-math.sin(ang), 0.0, math.cos(ang))))
            grid.append(row)
        for j in range(v_segs):
            for i in range(arc_segs):
                p00, uv00, n00 = grid[j][i]
                p10, uv10, _ = grid[j][i + 1]
                p11, uv11, _ = grid[j + 1][i + 1]
                p01, uv01, _ = grid[j + 1][i]
                # Winding facing +Z (camera)
                self.add_quad(p00, p10, p11, p01, uvs=[uv00, uv10, uv11, uv01], normal=n00)


class GLBPacker:
    def __init__(self) -> None:
        self.bin_chunks: bytearray = bytearray()
        self.buffer_views: list[dict[str, Any]] = []
        self.accessors: list[dict[str, Any]] = []
        self.images: list[dict[str, Any]] = []
        self.textures: list[dict[str, Any]] = []
        self.samplers: list[dict[str, Any]] = [
            {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497},  # repeat
            {"magFilter": 9729, "minFilter": 9729, "wrapS": 33071, "wrapT": 33071},  # clamp (sky)
        ]
        self.materials: list[dict[str, Any]] = []
        self.meshes: list[dict[str, Any]] = []
        self.nodes: list[dict[str, Any]] = []
        self.used_unlit = False

    def _append_bytes(self, raw: bytes, target: int | None = None) -> int:
        while len(self.bin_chunks) % 4 != 0:
            self.bin_chunks.append(0)
        offset = len(self.bin_chunks)
        self.bin_chunks.extend(raw)
        bv: dict[str, Any] = {"buffer": 0, "byteOffset": offset, "byteLength": len(raw)}
        if target is not None:
            bv["target"] = target
        idx = len(self.buffer_views)
        self.buffer_views.append(bv)
        return idx

    def add_texture(self, raw: bytes, mime: str, clamp: bool = False) -> int:
        bv = self._append_bytes(raw)
        img_idx = len(self.images)
        self.images.append({"bufferView": bv, "mimeType": mime})
        tex_idx = len(self.textures)
        self.textures.append({"sampler": 1 if clamp else 0, "source": img_idx})
        return tex_idx

    def add_pbr_material(
        self,
        name: str,
        *,
        base_color: tuple[float, float, float, float] = (1.0, 1.0, 1.0, 1.0),
        roughness: float = 0.80,
        metallic: float = 0.0,
        albedo_tex: int | None = None,
        normal_tex: int | None = None,
        orm_tex: int | None = None,
        normal_scale: float = 1.0,
        emissive: tuple[float, float, float] | None = None,
        double_sided: bool = False,
        unlit: bool = False,
    ) -> int:
        pbr: dict[str, Any] = {
            "baseColorFactor": list(base_color),
            "roughnessFactor": roughness,
            "metallicFactor": metallic,
        }
        if albedo_tex is not None:
            pbr["baseColorTexture"] = {"index": albedo_tex}
        if orm_tex is not None:
            pbr["metallicRoughnessTexture"] = {"index": orm_tex}
        mat: dict[str, Any] = {
            "name": name,
            "pbrMetallicRoughness": pbr,
            "doubleSided": double_sided,
        }
        if normal_tex is not None:
            mat["normalTexture"] = {"index": normal_tex, "scale": normal_scale}
        if orm_tex is not None:
            mat["occlusionTexture"] = {"index": orm_tex, "strength": 1.0}
        if emissive is not None:
            mat["emissiveFactor"] = list(emissive)
        if unlit:
            self.used_unlit = True
            mat["extensions"] = {"KHR_materials_unlit": {}}
        idx = len(self.materials)
        self.materials.append(mat)
        return idx

    def add_mesh(self, mb: MeshBuilder) -> None:
        if not mb.indices:
            return
        pos_arr = np.asarray(mb.positions, dtype=np.float32)
        norm_arr = np.asarray(mb.normals, dtype=np.float32)
        uv_arr = np.asarray(mb.uvs, dtype=np.float32)
        idx_arr = np.asarray(mb.indices, dtype=np.uint32)

        bv_pos = self._append_bytes(pos_arr.tobytes(), target=34962)
        bv_norm = self._append_bytes(norm_arr.tobytes(), target=34962)
        bv_uv = self._append_bytes(uv_arr.tobytes(), target=34962)
        bv_idx = self._append_bytes(idx_arr.tobytes(), target=34963)

        acc_pos = len(self.accessors)
        self.accessors.append(
            {
                "bufferView": bv_pos,
                "componentType": 5126,
                "count": len(pos_arr),
                "type": "VEC3",
                "min": pos_arr.min(axis=0).tolist(),
                "max": pos_arr.max(axis=0).tolist(),
            }
        )
        acc_norm = len(self.accessors)
        self.accessors.append(
            {"bufferView": bv_norm, "componentType": 5126, "count": len(norm_arr), "type": "VEC3"}
        )
        acc_uv = len(self.accessors)
        self.accessors.append(
            {"bufferView": bv_uv, "componentType": 5126, "count": len(uv_arr), "type": "VEC2"}
        )
        acc_idx = len(self.accessors)
        self.accessors.append(
            {"bufferView": bv_idx, "componentType": 5125, "count": len(idx_arr), "type": "SCALAR"}
        )

        mesh_idx = len(self.meshes)
        self.meshes.append(
            {
                "name": mb.name,
                "primitives": [
                    {
                        "attributes": {"POSITION": acc_pos, "NORMAL": acc_norm, "TEXCOORD_0": acc_uv},
                        "indices": acc_idx,
                        "material": mb.material_index,
                    }
                ],
            }
        )
        self.nodes.append({"name": mb.name, "mesh": mesh_idx})

    def write(self, path: Path) -> tuple[float, int]:
        while len(self.bin_chunks) % 4 != 0:
            self.bin_chunks.append(0)
        gltf: dict[str, Any] = {
            "asset": {"version": "2.0", "generator": "ShiftReminder-StageBuilder-1.0"},
            "scene": 0,
            "scenes": [{"nodes": list(range(len(self.nodes)))}],
            "nodes": self.nodes,
            "meshes": self.meshes,
            "materials": self.materials,
            "textures": self.textures,
            "images": self.images,
            "samplers": self.samplers,
            "accessors": self.accessors,
            "bufferViews": self.buffer_views,
            "buffers": [{"byteLength": len(self.bin_chunks)}],
        }
        if self.used_unlit:
            gltf["extensionsUsed"] = ["KHR_materials_unlit"]

        json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
        while len(json_bytes) % 4 != 0:
            json_bytes += b" "

        total_len = 12 + 8 + len(json_bytes) + 8 + len(self.bin_chunks)
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("wb") as f:
            f.write(struct.pack("<4sII", b"glTF", 2, total_len))
            f.write(struct.pack("<I4s", len(json_bytes), b"JSON"))
            f.write(json_bytes)
            f.write(struct.pack("<I4s", len(self.bin_chunks), b"BIN\x00"))
            f.write(self.bin_chunks)

        tris = sum(self.accessors[m["primitives"][0]["indices"]]["count"] // 3 for m in self.meshes)
        mb = path.stat().st_size / (1024 * 1024)
        print(f"[stage] wrote {path.name} ({mb:.2f} MB, {tris:,} tris, {len(self.meshes)} meshes)")
        return mb, tris


# ---------------------------------------------------------------------------
# Stage 1: 月夜竹林神社 (DuelStage_BambooShrine.glb + DuelEnv_MoonBamboo.hdr)
# ---------------------------------------------------------------------------
def build_bamboo_shrine() -> None:
    rng = random.Random(202601)
    sky_src = find_art("stage_bamboo_shrine_sky")
    stone_src = find_art("pbr_bamboo_shrine_stone")

    build_stage_hdr(
        sky_src,
        OUT_RES / "DuelEnv_MoonBamboo.hdr",
        sky_gain=1.35,
        ground_col=(0.06, 0.11, 0.10),
        key_dir=(0.14, 0.72, -0.68),
        key_col=(0.74, 0.88, 1.0),
        key_gain=11.0,
        rim_dir=(-0.45, 0.42, 0.78),
        rim_col=(0.56, 0.92, 0.86),
        rim_gain=3.8,
    )

    glb = GLBPacker()
    alb, nrm, orm = make_pbr_maps(
        stone_src, albedo_size=1024, rough_range=(0.44, 0.88), metal_range=(0.0, 0.04), albedo_tint=(0.86, 0.92, 0.98)
    )
    t_alb = glb.add_texture(alb, "image/jpeg")
    t_nrm = glb.add_texture(nrm, "image/png")
    t_orm = glb.add_texture(orm, "image/png")
    t_sky = glb.add_texture(encode_jpeg(load_rgb(sky_src, 1536, 864), quality=88), "image/jpeg", clamp=True)

    m_floor = glb.add_pbr_material("Mat_ShrineSlate", albedo_tex=t_alb, normal_tex=t_nrm, orm_tex=t_orm, roughness=1.0, metallic=1.0)
    m_stone = glb.add_pbr_material("Mat_ShrineCarvedStone", base_color=(0.72, 0.78, 0.84, 1.0), albedo_tex=t_alb, normal_tex=t_nrm, orm_tex=t_orm, roughness=1.0, metallic=1.0)
    m_torii = glb.add_pbr_material("Mat_ToriiVermilion", base_color=(0.62, 0.12, 0.09, 1.0), roughness=0.46, metallic=0.05)
    m_dark_wood = glb.add_pbr_material("Mat_DarkLacquer", base_color=(0.09, 0.08, 0.09, 1.0), roughness=0.52, metallic=0.12)
    m_bamboo = glb.add_pbr_material("Mat_EmeraldBamboo", base_color=(0.13, 0.34, 0.21, 1.0), roughness=0.42, metallic=0.04)
    m_foliage = glb.add_pbr_material("Mat_BambooLeaves", base_color=(0.08, 0.24, 0.16, 1.0), roughness=0.72, double_sided=True)
    m_lantern = glb.add_pbr_material("Mat_LanternGlow", base_color=(1.0, 0.82, 0.42, 1.0), roughness=0.35, emissive=(1.0, 0.64, 0.22))
    m_sky = glb.add_pbr_material("Mat_MoonBambooSky", albedo_tex=t_sky, double_sided=True, unlit=True)

    # 1. Courtyard Slate Floor + Raised Rear Shrine Terrace & Steps
    floor = MeshBuilder("BambooShrine_Floor", m_floor, uv_scale=0.38)
    floor.add_box((5.0, -0.22, -1.0), (24.0, 0.44, 13.0))
    # Rear terrace
    floor.add_box((5.0, 0.21, -5.8), (22.0, 0.42, 5.2))
    # Front curb edge & 3 centered temple steps
    for step_i, (sy, sz, sw) in enumerate([(0.07, -2.75, 4.4), (0.21, -3.02, 4.2), (0.35, -3.28, 4.0)]):
        floor.add_box((5.0, sy, sz), (sw, 0.14, 0.32))
    glb.add_mesh(floor)

    # 2. Grand Vermilion Torii Gate centered at X = 5.0, Z = -4.25
    torii = MeshBuilder("BambooShrine_ToriiGate", m_torii, uv_scale=0.6)
    dark = MeshBuilder("BambooShrine_DarkTrim", m_dark_wood, uv_scale=0.8)
    stone = MeshBuilder("BambooShrine_RuinsStone", m_stone, uv_scale=0.55)
    lantern = MeshBuilder("BambooShrine_LanternGlow", m_lantern)

    for px in [2.65, 7.35]:
        # Stone plinth + black collar base
        stone.add_cylinder((px, 0.42, -4.25), 0.32, 0.36, 0.30, sides=10)
        dark.add_cylinder((px, 0.72, -4.25), 0.45, 0.27, 0.25, sides=12)
        # Tapered vermilion pillar leaning slightly inward
        lean = 0.12 if px < 5.0 else -0.12
        torii.add_cylinder((px, 1.15, -4.25), 3.35, 0.22, 0.18, sides=14, lean_x=lean)
    # Lower nuki tie-beam + wedges
    torii.add_box((5.0, 3.68, -4.25), (6.35, 0.24, 0.24))
    dark.add_box((5.0, 4.10, -4.25), (0.38, 0.64, 0.16))  # central tablet
    # Upper curved kasagi lintel (segmented subtle arch with upturned eaves!)
    kasagi_segs = 9
    for s in range(kasagi_segs):
        t0 = -1.0 + 2.0 * s / kasagi_segs
        t1 = -1.0 + 2.0 * (s + 1) / kasagi_segs
        tm = 0.5 * (t0 + t1)
        seg_x = 5.0 + tm * 3.65
        seg_y = 4.46 + (tm * tm) * 0.32
        tilt = tm * 0.14
        torii.add_box((seg_x, seg_y, -4.25), (0.86, 0.22, 0.34), rot_z=tilt)
        dark.add_box((seg_x, seg_y + 0.14, -4.25), (0.90, 0.11, 0.44), rot_z=tilt)

    # 3. Four Sculpted Stone Toro Lanterns flanking the shrine walkway
    for lx, lz in [(2.10, -3.10), (7.90, -3.10), (-1.50, -3.75), (11.50, -3.75)]:
        ly = 0.42 if lz < -3.2 else 0.0
        stone.add_cylinder((lx, ly, lz), 0.20, 0.36, 0.30, sides=6)
        stone.add_cylinder((lx, ly + 0.20, lz), 0.85, 0.16, 0.14, sides=6)
        stone.add_cylinder((lx, ly + 1.05, lz), 0.14, 0.28, 0.32, sides=6)
        # Warm glowing firebox core + 4 stone corner posts
        lantern.add_box((lx, ly + 1.38, lz), (0.28, 0.34, 0.28))
        for ox in (-0.16, 0.16):
            for oz in (-0.16, 0.16):
                stone.add_box((lx + ox, ly + 1.38, lz + oz), (0.07, 0.36, 0.07))
        # Curved pagoda stone cap roof + finial
        stone.add_cylinder((lx, ly + 1.56, lz), 0.26, 0.48, 0.12, sides=6)
        stone.add_cylinder((lx, ly + 1.82, lz), 0.14, 0.09, 0.02, sides=6)

    # Low stone shrine balustrade along left/right back edges
    for bx in [-4.5, -2.5, -0.5, 10.5, 12.5, 14.5]:
        stone.add_box((bx, 0.66, -3.28), (1.85, 0.48, 0.28))
        stone.add_box((bx, 0.94, -3.28), (1.94, 0.10, 0.34))

    glb.add_mesh(torii)
    glb.add_mesh(dark)
    glb.add_mesh(stone)
    glb.add_mesh(lantern)

    # 4. Lush 3D Sculpted Bamboo Grove (left/right flanks + deep parallax rows)
    bamboo = MeshBuilder("BambooShrine_BambooStalks", m_bamboo, uv_scale=1.2)
    leaves = MeshBuilder("BambooShrine_Foliage", m_foliage, uv_scale=1.0)
    stalk_zones = [
        (-5.8, 1.9, -3.6, -11.2, 24),
        (8.1, 15.8, -3.6, -11.2, 24),
        (2.4, 7.6, -7.2, -12.2, 12),
    ]
    for x0, x1, z0, z1, count in stalk_zones:
        for _ in range(count):
            bx = rng.uniform(x0, x1)
            bz = rng.uniform(z0, z1)
            r = rng.uniform(0.055, 0.095)
            h_tot = rng.uniform(5.2, 8.8)
            lean_x = rng.uniform(-0.35, 0.35)
            lean_z = rng.uniform(-0.22, 0.22)
            segs = 4
            cx, cy, cz = bx, 0.35, bz
            for seg in range(segs):
                sh = h_tot / segs
                sx = lean_x / segs * (seg + 0.6)
                sz = lean_z / segs * (seg + 0.6)
                r0 = r * (1.0 - seg * 0.11)
                r1 = r * (1.0 - (seg + 1) * 0.11)
                bamboo.add_cylinder((cx, cy, cz), sh, r0, r1, sides=7, lean_x=sx, lean_z=sz, cap_top=(seg == segs - 1))
                # Bamboo joint ring
                bamboo.add_cylinder((cx + sx, cy + sh - 0.03, cz + sz), 0.05, r1 * 1.18, r1 * 1.18, sides=7, cap_top=False)
                # Layered angled leaf sprays on upper half
                if seg >= 1:
                    for _ in range(2):
                        yaw = rng.uniform(0, math.pi * 2)
                        leaves.add_box(
                            (cx + sx + math.cos(yaw) * 0.36, cy + sh * 0.72, cz + sz + math.sin(yaw) * 0.36),
                            (0.82, 0.03, 0.24),
                            rot_y=yaw,
                            rot_z=rng.uniform(-0.28, 0.28),
                        )
                cx += sx
                cy += sh
                cz += sz
    glb.add_mesh(bamboo)
    glb.add_mesh(leaves)

    # 5. Curved Moonlit Bamboo Valley Sky Cyclorama
    sky = MeshBuilder("BambooShrine_SkyCyclorama", m_sky)
    sky.add_curved_sky_dome()
    glb.add_mesh(sky)

    glb.write(OUT_RES / "DuelStage_BambooShrine.glb")


# ---------------------------------------------------------------------------
# Stage 2: 赤焰断壁古战场 (DuelStage_CrimsonCliff.glb + DuelEnv_CrimsonDusk.hdr)
# ---------------------------------------------------------------------------
def build_crimson_cliff() -> None:
    rng = random.Random(202602)
    sky_src = find_art("stage_crimson_cliff_sky")
    basalt_src = find_art("pbr_crimson_basalt_floor")

    build_stage_hdr(
        sky_src,
        OUT_RES / "DuelEnv_CrimsonDusk.hdr",
        sky_gain=1.42,
        ground_col=(0.14, 0.07, 0.05),
        key_dir=(0.0, 0.38, -0.92),
        key_col=(1.0, 0.42, 0.16),
        key_gain=14.0,
        rim_dir=(-0.55, 0.56, 0.62),
        rim_col=(1.0, 0.72, 0.42),
        rim_gain=4.6,
    )

    glb = GLBPacker()
    alb, nrm, orm = make_pbr_maps(
        basalt_src, albedo_size=1024, rough_range=(0.56, 0.94), metal_range=(0.0, 0.06), albedo_tint=(1.04, 0.92, 0.86)
    )
    t_alb = glb.add_texture(alb, "image/jpeg")
    t_nrm = glb.add_texture(nrm, "image/png")
    t_orm = glb.add_texture(orm, "image/png")
    t_sky = glb.add_texture(encode_jpeg(load_rgb(sky_src, 1536, 864), quality=88), "image/jpeg", clamp=True)

    m_floor = glb.add_pbr_material("Mat_CliffBasalt", albedo_tex=t_alb, normal_tex=t_nrm, orm_tex=t_orm, roughness=1.0, metallic=1.0)
    m_spire = glb.add_pbr_material("Mat_VolcanicSpire", base_color=(0.76, 0.68, 0.64, 1.0), albedo_tex=t_alb, normal_tex=t_nrm, orm_tex=t_orm, roughness=1.0, metallic=1.0)
    m_iron = glb.add_pbr_material("Mat_ForgedWarIron", base_color=(0.24, 0.22, 0.24, 1.0), roughness=0.38, metallic=0.88)
    m_banner = glb.add_pbr_material("Mat_WarBanner", base_color=(0.56, 0.10, 0.07, 1.0), roughness=0.82, double_sided=True)
    m_ember = glb.add_pbr_material("Mat_EmberCore", base_color=(1.0, 0.34, 0.06, 1.0), roughness=0.45, emissive=(1.0, 0.38, 0.06))
    m_sky = glb.add_pbr_material("Mat_CrimsonDuskSky", albedo_tex=t_sky, double_sided=True, unlit=True)

    # 1. Battle-Scarred Basalt Cliff Plateau + Jagged Rear Precipice Edge
    floor = MeshBuilder("CrimsonCliff_Floor", m_floor, uv_scale=0.36)
    floor.add_box((5.0, -0.35, -0.2), (24.0, 0.70, 9.6))
    # Sculpted jagged cliff rim boulders along Z = -4.6..-5.2
    for bx in np.linspace(-6.0, 16.0, 19):
        w = rng.uniform(1.1, 1.8)
        h = rng.uniform(0.55, 1.15)
        d = rng.uniform(0.9, 1.5)
        floor.add_box((float(bx), -0.30 + h * 0.25, -4.85 + rng.uniform(-0.35, 0.35)), (w, h, d), rot_y=rng.uniform(-0.35, 0.35), taper_top=0.82)
    glb.add_mesh(floor)

    # 2. Towering Hexagonal Basalt Spires & Shattered Fortress Battlements
    spire = MeshBuilder("CrimsonCliff_RuinsStone", m_spire, uv_scale=0.45)
    # Flanking fortress ruin pillars
    for px, pz, h, r in [
        (-2.6, -4.4, 4.6, 0.78),
        (-0.8, -5.2, 3.2, 0.65),
        (10.8, -5.2, 3.4, 0.68),
        (12.6, -4.4, 4.8, 0.80),
        (-5.2, -6.8, 6.4, 1.15),
        (15.2, -6.8, 6.2, 1.10),
        (1.6, -8.8, 4.2, 0.95),
        (8.4, -8.8, 4.5, 0.98),
    ]:
        spire.add_cylinder((px, -0.4, pz), h, r, r * 0.72, sides=6, lean_x=rng.uniform(-0.18, 0.18))
    # Broken fortress stone merlons on left & right wings
    for wx in [-3.4, -1.8, 11.8, 13.4]:
        spire.add_box((wx, 0.72, -4.15), (1.45, 1.44, 0.65), rot_y=rng.uniform(-0.08, 0.08), taper_top=0.90)
        spire.add_box((wx, 1.68, -4.15), (0.62, 0.54, 0.56), taper_top=0.88)
    glb.add_mesh(spire)

    # 3. Iron War Braziers + Torn Crimson War Banners + Embedded Battlefield Spears
    iron = MeshBuilder("CrimsonCliff_BrazierIron", m_iron, uv_scale=1.0)
    ember = MeshBuilder("CrimsonCliff_BrazierEmbers", m_ember)
    banner = MeshBuilder("CrimsonCliff_WarBanners", m_banner)

    for bx in [2.15, 7.85]:
        # Heavy tripod fire bowl
        iron.add_cylinder((bx, 0.0, -3.55), 0.22, 0.48, 0.40, sides=8)
        iron.add_cylinder((bx, 0.22, -3.55), 0.82, 0.20, 0.26, sides=8)
        iron.add_cylinder((bx, 1.04, -3.55), 0.34, 0.34, 0.52, sides=10, cap_top=False)
        ember.add_cylinder((bx, 1.24, -3.55), 0.18, 0.42, 0.24, sides=10)

    # Angled war banner standards & embedded halberds
    for fx, fz, tilt in [(-0.2, -4.05, 0.10), (10.2, -4.05, -0.10), (-3.8, -3.65, 0.16), (13.8, -3.65, -0.16)]:
        iron.add_cylinder((fx, 0.0, fz), 3.65, 0.055, 0.04, sides=8, lean_x=tilt * 2.2)
        iron.add_box((fx + tilt * 2.0, 3.35, fz), (0.95, 0.07, 0.07), rot_z=tilt)
        # Torn segmented crimson cloth fluttering slightly in canyon wind
        for seg in range(5):
            sy = 3.10 - seg * 0.36
            sway = math.sin(seg * 0.85) * 0.14
            width = 0.72 * (1.0 - seg * 0.07)
            banner.add_box((fx + tilt * 2.0 + sway, sy, fz + sway * 0.4), (width, 0.38, 0.03), rot_y=0.18 + seg * 0.06, rot_z=tilt * 0.5)

    # Embedded ancient battlefield blades/spears stuck in the perimeter stone
    for sx, sz, lean in [(0.7, -3.3, 0.24), (9.3, -3.3, -0.22), (3.4, -4.2, -0.15), (6.6, -4.2, 0.18)]:
        iron.add_cylinder((sx, 0.0, sz), 1.95, 0.03, 0.025, sides=6, lean_x=lean)
        iron.add_box((sx + lean * 0.95, 1.98, sz), (0.11, 0.42, 0.03), rot_z=-lean * 0.4)

    glb.add_mesh(iron)
    glb.add_mesh(ember)
    glb.add_mesh(banner)

    # 4. Curved Crimson Battlefield Sky Cyclorama
    sky = MeshBuilder("CrimsonCliff_SkyCyclorama", m_sky)
    sky.add_curved_sky_dome()
    glb.add_mesh(sky)

    glb.write(OUT_RES / "DuelStage_CrimsonCliff.glb")


# ---------------------------------------------------------------------------
# Stage 3: 霜雪悬桥 (DuelStage_FrostBridge.glb + DuelEnv_FrostMist.hdr)
# ---------------------------------------------------------------------------
def build_frost_bridge() -> None:
    rng = random.Random(202603)
    sky_src = find_art("stage_frost_bridge_sky")
    plank_src = find_art("pbr_frost_bridge_stone")

    build_stage_hdr(
        sky_src,
        OUT_RES / "DuelEnv_FrostMist.hdr",
        sky_gain=1.32,
        ground_col=(0.24, 0.30, 0.36),
        key_dir=(-0.54, 0.58, 0.61),
        key_col=(0.82, 0.94, 1.0),
        key_gain=12.0,
        rim_dir=(0.48, 0.52, -0.71),
        rim_col=(0.66, 0.88, 1.0),
        rim_gain=5.2,
    )

    glb = GLBPacker()
    alb, nrm, orm = make_pbr_maps(
        plank_src, albedo_size=1024, rough_range=(0.46, 0.90), metal_range=(0.04, 0.16), albedo_tint=(0.94, 0.98, 1.04)
    )
    t_alb = glb.add_texture(alb, "image/jpeg")
    t_nrm = glb.add_texture(nrm, "image/png")
    t_orm = glb.add_texture(orm, "image/png")
    t_sky = glb.add_texture(encode_jpeg(load_rgb(sky_src, 1536, 864), quality=88), "image/jpeg", clamp=True)

    m_deck = glb.add_pbr_material("Mat_FrostDeck", albedo_tex=t_alb, normal_tex=t_nrm, orm_tex=t_orm, roughness=1.0, metallic=1.0)
    m_stone = glb.add_pbr_material("Mat_GlacialGranite", base_color=(0.76, 0.84, 0.92, 1.0), roughness=0.68, metallic=0.04)
    m_timber = glb.add_pbr_material("Mat_FrostedCedar", base_color=(0.24, 0.25, 0.28, 1.0), roughness=0.72, metallic=0.06)
    m_iron = glb.add_pbr_material("Mat_FrozenChainIron", base_color=(0.30, 0.36, 0.42, 1.0), roughness=0.34, metallic=0.88)
    m_snow = glb.add_pbr_material("Mat_SnowCap", base_color=(0.88, 0.94, 0.99, 1.0), roughness=0.58, metallic=0.02)
    m_ice_glow = glb.add_pbr_material("Mat_FrostLanternGlow", base_color=(0.68, 0.95, 1.0, 1.0), roughness=0.25, emissive=(0.42, 0.88, 1.0))
    m_sky = glb.add_pbr_material("Mat_FrostMistSky", albedo_tex=t_sky, double_sided=True, unlit=True)

    # 1. Suspended Frosted Timber Bridge Deck + Snow-Rimed Curb Rails + Under-Beams
    deck = MeshBuilder("FrostBridge_Floor", m_deck, uv_scale=0.45)
    deck.add_box((5.0, -0.18, 0.0), (26.0, 0.36, 5.2))
    # Rear bridge curb & structural side stringers
    timber = MeshBuilder("FrostBridge_Timber", m_timber, uv_scale=0.6)
    snow = MeshBuilder("FrostBridge_Snow", m_snow, uv_scale=0.5)
    for cz in (-2.55, 2.55):
        timber.add_box((5.0, -0.02, cz), (26.0, 0.32, 0.28))
    snow.add_box((5.0, 0.16, -2.55), (26.0, 0.09, 0.24))
    # Cross-beams beneath bridge deck
    for bx in np.linspace(-6.0, 16.0, 12):
        timber.add_box((float(bx), -0.48, 0.0), (0.36, 0.28, 5.8))
    glb.add_mesh(deck)

    # 2. Four Alpine Suspension Bridge Pylons along rear Z = -2.65 + Curved Roofs + Frost Lanterns
    stone = MeshBuilder("FrostBridge_RuinsStone", m_stone, uv_scale=0.45)
    iron = MeshBuilder("FrostBridge_BrazierIron", m_iron, uv_scale=1.0)
    glow = MeshBuilder("FrostBridge_LanternGlow", m_ice_glow)

    tower_xs = [-2.2, 2.1, 7.9, 12.2]
    for tx in tower_xs:
        # Stone anchor plinth
        stone.add_box((tx, 0.45, -2.75), (0.86, 1.10, 0.86), taper_top=0.88)
        # Tall frosted cedar suspension pylon
        timber.add_box((tx, 2.35, -2.75), (0.44, 3.10, 0.44), taper_top=0.84)
        # Curved alpine roof eave + thick snow blanket
        timber.add_box((tx, 3.98, -2.75), (1.35, 0.18, 1.25), taper_top=0.72)
        snow.add_box((tx, 4.10, -2.75), (1.30, 0.14, 1.20), taper_top=0.68)
        # Hanging glacial frost lantern facing arena
        iron.add_box((tx, 2.68, -2.42), (0.08, 0.08, 0.32))
        glow.add_box((tx, 2.42, -2.30), (0.20, 0.28, 0.20))
        iron.add_box((tx, 2.58, -2.30), (0.28, 0.06, 0.28))
        iron.add_box((tx, 2.26, -2.30), (0.26, 0.06, 0.26))
        # Hanging icicle spikes beneath eaves
        for ix in (-0.42, 0.0, 0.42):
            snow.add_cylinder((tx + ix, 3.62, -2.28), 0.28, 0.012, 0.045, sides=5)

    # Rear safety guard-posts between pylons
    for px in np.linspace(-5.5, 15.5, 16):
        if any(abs(px - tx) < 0.7 for tx in tower_xs):
            continue
        timber.add_box((float(px), 0.56, -2.55), (0.14, 1.12, 0.14))
        snow.add_box((float(px), 1.14, -2.55), (0.16, 0.06, 0.16))

    # 3. Heavy 3D Catenary Iron Suspension Chains sweeping gracefully between pylons!
    spans = [(-7.2, -2.2), (-2.2, 2.1), (2.1, 7.9), (7.9, 12.2), (12.2, 17.2)]
    for x0, x1 in spans:
        # Upper main suspension cable (sagging catenary)
        pts_hi = []
        pts_lo = []
        steps = 12
        sag = 1.45 if (x1 - x0) > 5.0 else 0.95
        for k in range(steps + 1):
            t = k / steps
            x = x0 + (x1 - x0) * t
            u = 2.0 * t - 1.0  # -1..1
            y_hi = 3.65 - sag * (1.0 - u * u)
            y_lo = 1.05 - 0.24 * (1.0 - u * u)
            pts_hi.append((x, y_hi, -2.68))
            pts_lo.append((x, y_lo, -2.55))
        iron.add_tube_along_curve(pts_hi, radius=0.062, sides=7)
        iron.add_tube_along_curve(pts_lo, radius=0.036, sides=6)
        # Vertical hanger drop cables
        for k in range(2, steps, 2):
            p_top = pts_hi[k]
            iron.add_cylinder((p_top[0], 0.12, -2.62), p_top[1] - 0.12, 0.018, 0.018, sides=5)

    # 4. Distant Sculpted Snow-Dusted Gorge Crags (parallax backdrop)
    for cx, cz, ch, cr in [
        (-4.8, -8.5, 5.2, 1.8),
        (0.4, -10.8, 4.4, 1.6),
        (9.6, -10.6, 4.8, 1.7),
        (14.8, -8.4, 5.6, 1.9),
    ]:
        stone.add_cylinder((cx, -2.2, cz), ch, cr, cr * 0.22, sides=6, lean_x=rng.uniform(-0.4, 0.4))
        snow.add_cylinder((cx, -2.2 + ch * 0.62, cz), ch * 0.40, cr * 0.56, cr * 0.18, sides=6)

    glb.add_mesh(timber)
    glb.add_mesh(stone)
    glb.add_mesh(snow)
    glb.add_mesh(iron)
    glb.add_mesh(glow)

    # 5. Curved Frosted Gorge Sky Cyclorama
    sky = MeshBuilder("FrostBridge_SkyCyclorama", m_sky)
    sky.add_curved_sky_dome()
    glb.add_mesh(sky)

    glb.write(OUT_RES / "DuelStage_FrostBridge.glb")


def main() -> None:
    OUT_RES.mkdir(parents=True, exist_ok=True)
    build_bamboo_shrine()
    build_crimson_cliff()
    build_frost_bridge()
    print("[stages] ALL 3 NEW PBR STAGES + 3 HDR IBLS BUILT SUCCESSFULLY!")


if __name__ == "__main__":
    main()
