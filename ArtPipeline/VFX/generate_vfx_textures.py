#!/usr/bin/env python3
"""
Zero-Cost Procedural AAA VFX Texture Baker for BladeRift.

Generates 6 high-resolution, 100% original transparent RGBA PNG VFX textures using
multi-octave value/fBM turbulence, curl-warped smoke plumes, directional forged-steel
spark streaks, razor impact flares, shockwave rings, and painted steel slash ribbons.

Outputs directly into `App/Resources/DuelVFX/`.
"""

import math
from pathlib import Path
from PIL import Image


def hash2(ix: int, iy: int, seed: int) -> float:
    n = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = (n ^ (n >> 13)) * 1274126177 & 0xFFFFFFFF
    n = n ^ (n >> 16)
    return (n & 0xFFFFFF) / float(0x1000000)


def value_noise(x: float, y: float, seed: int) -> float:
    ix = math.floor(x)
    iy = math.floor(y)
    fx = x - ix
    fy = y - iy
    ux = fx * fx * (3.0 - 2.0 * fx)
    uy = fy * fy * (3.0 - 2.0 * fy)
    a = hash2(ix, iy, seed)
    b = hash2(ix + 1, iy, seed)
    c = hash2(ix, iy + 1, seed)
    d = hash2(ix + 1, iy + 1, seed)
    return (a + (b - a) * ux) + ((c + (d - c) * ux) - (a + (b - a) * ux)) * uy


def fbm(x: float, y: float, seed: int, octaves: int = 4) -> float:
    val = 0.0
    amp = 0.5
    freq = 1.0
    norm = 0.0
    for o in range(octaves):
        val += amp * value_noise(x * freq, y * freq, seed + o * 97)
        norm += amp
        amp *= 0.5
        freq *= 2.05
    return val / norm


def clamp8(v: float) -> int:
    return max(0, min(255, int(round(v * 255.0))))


def bake_spark_streak(out: Path) -> None:
    """Incandescent forged-steel vertical spark needle (128x128 square, razor-thin along X, stretched along Y by SceneKit stretchFactor)."""
    s = 128
    img = Image.new("RGBA", (s, s))
    px = img.load()
    for y in range(s):
        ny = y / (s - 1)  # 0=hot leading tip, 1=fading tail (SceneKit stretches along vertical Y axis)
        # Smooth teardrop envelope along vertical velocity axis
        if ny < 0.26:
            ly = max(0.0, (ny / 0.26) ** 0.72)
        else:
            ly = max(0.0, (1.0 - (ny - 0.26) / 0.74) ** 1.45)
        # Keep needle strictly razor-thin across horizontal X so additive stacking never creates blobs!
        width_at_y = max(0.016, 0.022 + 0.068 * ly)
        for x in range(s):
            nx = (x / (s - 1)) * 2.0 - 1.0  # -1..+1 perpendicular cross-section
            if abs(nx) > 0.28 or ly <= 0.001:
                px[x, y] = (0, 0, 0, 0)
                continue
            rad_x = abs(nx) / width_at_y
            core = math.exp(-rad_x * rad_x * 4.8) * (ly ** 0.75)
            glow = math.exp(-rad_x * rad_x * 1.35) * (ly ** 1.15) * 0.42
            intensity = min(1.0, core + glow)
            # Clean incandescent white core so SceneKit particleColor tints gold, cyan, and violet sharply
            r = min(1.0, core * 1.12 + glow * 0.96)
            g = min(1.0, core * 1.05 + glow * 0.88)
            b = min(1.0, core * 0.96 + glow * 0.76)
            a = min(1.0, intensity ** 0.92)
            px[x, y] = (clamp8(r), clamp8(g), clamp8(b), clamp8(a))
    img.save(out)


def bake_hit_flare(out: Path) -> None:
    """Razor-sharp asymmetric impact star + angled slash glint (zero clipart look)."""
    s = 256
    img = Image.new("RGBA", (s, s))
    px = img.load()
    half = (s - 1) * 0.5
    for y in range(s):
        dy = (y - half) / half
        for x in range(s):
            dx = (x - half) / half
            r = math.hypot(dx, dy)
            if r > 1.05:
                px[x, y] = (0, 0, 0, 0)
                continue
            ang = math.atan2(dy, dx)
            # Main horizontal razor flash + subtle diagonal secondary cross + hot core
            h_spike = math.exp(-abs(dy) * 26.0) * max(0.0, 1.0 - abs(dx) * 1.05) ** 1.6
            v_spike = math.exp(-abs(dx) * 22.0) * max(0.0, 1.0 - abs(dy) * 1.35) ** 1.8 * 0.72
            d1 = (dx * 0.707 + dy * 0.707)
            d2 = (-dx * 0.707 + dy * 0.707)
            diag1 = math.exp(-abs(d2) * 32.0) * max(0.0, 1.0 - abs(d1) * 1.65) ** 2.0 * 0.48
            diag2 = math.exp(-abs(d1) * 32.0) * max(0.0, 1.0 - abs(d2) * 1.65) ** 2.0 * 0.42
            core = math.exp(-r * r * 14.0)
            rays = (0.5 + 0.5 * math.cos(ang * 12.0 + fbm(dx * 3.0, dy * 3.0, 19, 2) * 2.4))
            halo = math.exp(-r * 4.5) * (0.28 + 0.22 * rays)
            val = min(1.0, core * 1.15 + h_spike * 1.1 + v_spike + diag1 + diag2 + halo)
            edge_fade = max(0.0, min(1.0, (1.0 - r) * 5.0))
            v = val * edge_fade
            px[x, y] = (clamp8(v), clamp8(v * 0.98), clamp8(v * 0.94), clamp8(v))
    img.save(out)


def bake_smoke_cloud(out: Path, seed: int, wispy: bool) -> None:
    """Organic curl-warped multi-octave fBM smoke / stone-dust cloud."""
    s = 256
    img = Image.new("RGBA", (s, s))
    px = img.load()
    half = (s - 1) * 0.5
    for y in range(s):
        dy = (y - half) / half
        for x in range(s):
            dx = (x - half) / half
            r = math.hypot(dx, dy)
            if r >= 1.0:
                px[x, y] = (0, 0, 0, 0)
                continue
            # Domain warp for genuine turbulent fluid tendrils
            wx = fbm(dx * 2.4 + 4.1, dy * 2.4 - 1.7, seed + 11, 3) - 0.5
            wy = fbm(dx * 2.4 - 2.3, dy * 2.4 + 3.5, seed + 29, 3) - 0.5
            warp = 0.85 if wispy else 0.55
            n = fbm((dx + wx * warp) * 2.8, (dy + wy * warp) * 2.8, seed + 53, 4)
            # Soft radial mask warped by turbulence so outline is never a circle!
            radial = max(0.0, 1.0 - r * (1.0 + (0.5 - n) * (0.65 if wispy else 0.42)))
            radial = radial * radial * (3.0 - 2.0 * radial)
            density = max(0.0, min(1.0, radial * (0.45 + n * (1.05 if wispy else 0.85))))
            if wispy:
                # Billowing ink-smoke tendrils with crisp wispy highs
                density = max(0.0, min(1.0, (density - 0.08) * 1.25))
                shade = 0.72 + 0.28 * n
            else:
                # Dusty volumetric sunlit stone cloud with gentle top-lit shading
                shade = max(0.45, min(1.0, 0.78 - dy * 0.18 + (n - 0.5) * 0.28))
            px[x, y] = (clamp8(shade), clamp8(shade), clamp8(shade), clamp8(density))
    img.save(out)


def bake_shockwave_ring(out: Path) -> None:
    """High-energy fractured shockwave ring with turbulence distortion."""
    s = 256
    img = Image.new("RGBA", (s, s))
    px = img.load()
    half = (s - 1) * 0.5
    for y in range(s):
        dy = (y - half) / half
        for x in range(s):
            dx = (x - half) / half
            r = math.hypot(dx, dy)
            if r >= 1.0 or r < 0.25:
                px[x, y] = (0, 0, 0, 0)
                continue
            ang = math.atan2(dy, dx)
            n = fbm(math.cos(ang) * 2.6 + r * 3.0, math.sin(ang) * 2.6 - r * 3.0, 77, 4)
            ring_center = 0.78 + (n - 0.5) * 0.06
            dist = abs(r - ring_center)
            # Crisp bright leading edge + soft inward turbulent tail
            sharp_edge = math.exp(-dist * dist * 240.0)
            inward_tail = math.exp(-max(0.0, ring_center - r) * 9.0) * (1.0 if r < ring_center else 0.15) * (0.35 + 0.65 * n)
            outer_fade = max(0.0, min(1.0, (0.98 - r) * 10.0))
            val = min(1.0, (sharp_edge * 1.15 + inward_tail * 0.65) * outer_fade)
            px[x, y] = (clamp8(val), clamp8(val), clamp8(val), clamp8(val))
    img.save(out)


def bake_slash_blade(out: Path) -> None:
    """Thick painted weapon trail ribbon: razor-bright tip edge fading into streaked smoky ink."""
    w, h = 512, 128
    img = Image.new("RGBA", (w, h))
    px = img.load()
    for y in range(h):
        v = y / (h - 1)  # 0=base of weapon, 1=razor tip edge
        for x in range(w):
            u = x / (w - 1)  # 0=oldest tail, 1=leading weapon blade
            n = fbm(u * 6.5, v * 5.0, 131, 4)
            # Leading edge bright and opaque, tail tapers into dry ink streaks
            u_env = (u ** 0.72) * (1.0 - max(0.0, (u - 0.92) / 0.08) ** 2 * 0.25)
            # Blade edge concentrated near v in [0.55, 0.98] with soft fade toward handle (v=0)
            edge_core = math.exp(-((v - 0.88) ** 2) * 48.0)
            body_band = max(0.0, min(1.0, (v - 0.12) / 0.75)) * (1.0 - max(0.0, (v - 0.95) / 0.05))
            streaks = 0.52 + 0.65 * n
            alpha = min(1.0, (edge_core * 1.1 + body_band * 0.72 * streaks) * u_env)
            # White-hot blade edge, slightly softer body so hero tint multiplies cleanly
            lum = min(1.0, 0.78 + edge_core * 0.35)
            px[x, y] = (clamp8(lum), clamp8(lum), clamp8(lum), clamp8(alpha))
    img.save(out)


def main() -> None:
    out_dir = Path("App/Resources/DuelVFX")
    out_dir.mkdir(parents=True, exist_ok=True)
    bake_spark_streak(out_dir / "vfx_spark_streak.png")
    bake_hit_flare(out_dir / "vfx_hit_flare.png")
    bake_smoke_cloud(out_dir / "vfx_dust_puff.png", seed=41, wispy=False)
    bake_smoke_cloud(out_dir / "vfx_shadow_smoke.png", seed=89, wispy=True)
    bake_shockwave_ring(out_dir / "vfx_shockwave_ring.png")
    bake_slash_blade(out_dir / "vfx_slash_blade.png")
    for p in sorted(out_dir.glob("*.png")):
        print(f"Baked {p} ({p.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
