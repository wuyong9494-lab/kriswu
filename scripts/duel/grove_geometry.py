"""Small indexed surfaces in stage-local glTF axes (+Y up, +Z towards camera)."""

# Mesh.strip evaluates every vertex function immediately inside its defining loop.
# No callback is retained for a subsequent iteration.
# ruff: noqa: B023

import itertools
import math
import random

import numpy as np


class Mesh:
    def __init__(self):
        self.p, self.uv, self.faces = [], [], []

    def strip(self, rows, cols, fn, reverse=False):
        start = len(self.p)
        for j in range(rows + 1):
            for i in range(cols + 1):
                position, uv = fn(i / cols, j / rows)
                self.p.append(position)
                self.uv.append(uv)
                if i and j:
                    d = start + j * (cols + 1) + i
                    a, b, c = d - cols - 2, d - cols - 1, d - 1
                    self.faces.extend(((a, c, b), (b, c, d)) if reverse else ((a, b, c), (b, d, c)))

    def surface(self):
        p, uv, f = np.array(self.p), np.array(self.uv), np.array(self.faces)
        a, b, c = p[f].transpose(1, 0, 2)
        area = np.cross(b - a, c - a)
        n = np.zeros_like(p, dtype=float)
        for col in f.T:
            np.add.at(n, col, area)
        n /= np.linalg.norm(n, axis=1)[:, None]
        return p, n, uv, f

    def turned(self, x, z, profile, sides=12, slope=0, repeat=1):
        """Join rings in bottom-to-top order, including the underside and top bevels."""
        for (h0, r0), (h1, r1) in itertools.pairwise(profile):

            def vertex(u, v):
                a = u * math.tau
                r, h = r0 + (r1 - r0) * v, h0 + (h1 - h0) * v
                return (
                    (x + slope * h + r * math.cos(a), h, z - r * math.sin(a)),
                    (repeat * u, 1 - h * 0.83 - r * 0.33),
                )

            self.strip(1, sides, vertex)

    def beam(self, x, y, z, span, height, depth, rise=0, segments=1):
        # Closed lintel with a continuous curved profile and chamfered edges.
        w, d = height * 0.5, depth * 0.5
        k = min(0.025, w * 0.31, d * 0.31)
        cross = (
            (-w + k, d),
            (w - k, d),
            (w, d - k),
            (w, -d + k),
            (w - k, -d),
            (-w + k, -d),
            (-w, -d + k),
            (-w, d - k),
        )

        def point(u, offset):
            t = 2 * u - 1
            return x + t * span / 2, y + offset[0] + rise * t * t, z + offset[1]

        for a, b in zip(cross, cross[1:] + cross[:1]):

            def section(u, v):
                q = tuple(ai + (bi - ai) * v for ai, bi in zip(a, b))
                return point(u, q), (u * span * 0.82, 1 - v * math.dist(a, b) * 0.9)

            self.strip(1, segments, section)
        for side in (0, 1):
            start = len(self.p)
            for q in cross:
                self.p.append(point(side, q))
                self.uv.append((q[0], q[1]))
            for i in range(1, 7):
                self.faces.append(
                    (start, start + i + 1, start + i) if side else (start, start + i, start + i + 1)
                )


def gate():
    """A red-lacquer gate with layered eaves, inset stone footings and two suspended lights."""
    red, trim, stone, glow = Mesh(), Mesh(), Mesh(), Mesh()
    z = -4.25
    for sign in (-1, 1):
        x = 5 + sign * 1.98
        slope = -sign * 0.035
        # Keep the lower joint seated inside the collar as the columns lean inward.
        stone.turned(
            x,
            z,
            [
                (0.412, 0.38),
                (0.48, 0.38),
                (0.51, 0.345),
                (0.65, 0.315),
                (0.67, 0.35),
                (0.73, 0.35),
                (0.758, 0.30),
                (0.758, 0.21),
            ],
            12,
            slope,
        )
        trim.turned(
            x,
            z,
            [
                (0.735, 0.28),
                (0.78, 0.28),
                (0.80, 0.257),
                (1.10, 0.249),
                (1.127, 0.27),
                (1.16, 0.27),
                (1.18, 0.235),
                (1.18, 0.18),
            ],
            16,
            slope,
        )
        red.turned(x, z, [(1.15, 0.225), (3.67, 0.198), (4.55, 0.183)], 18, slope)
        for h in (1.25, 3.42, 3.86, 4.25):
            r = 0.224 if h < 2 else 0.201
            trim.turned(
                x,
                z,
                [
                    (h - 0.04, r - 0.017),
                    (h - 0.025, r + 0.012),
                    (h + 0.01, r + 0.012),
                    (h + 0.02, r - 0.016),
                ],
                16,
                slope,
            )
        trim.beam(x + 4.28 * slope, 4.30, z, 0.68, 0.11, 0.48)
        red.beam(x + 4.36 * slope, 4.37, z, 0.86, 0.09, 0.46)
        trim.beam(x + 3.58 * slope, 3.51, z, 0.72, 0.06, 0.38)
        # Paper shades hang from the extended rafters, outside the central opening.
        sx = 5 + sign * 3.23
        sz = z + 0.08
        trim.turned(sx, sz, [(3.72, 0.013), (4.68, 0.013)], 6)
        trim.turned(sx, sz, [(3.65, 0.135), (3.725, 0.135), (3.75, 0.045)], 12)
        trim.turned(sx, sz, [(3.10, 0.05), (3.12, 0.14), (3.18, 0.14)], 12)
        red.turned(sx, sz, [(2.86, 0.034), (3.06, 0.012), (3.10, 0.036), (3.14, 0.025)], 8)
        profile = [
            (3.15, 0.13),
            (3.20, 0.20),
            (3.28, 0.247),
            (3.408, 0.265),
            (3.54, 0.247),
            (3.62, 0.20),
            (3.68, 0.13),
        ]
        glow.turned(sx, sz, profile, 16)
        for h, r in profile[1:-1]:
            red.turned(sx, sz, [(h - 0.009, r + 0.004), (h + 0.009, r + 0.004)], 16)
        for i in range(8):

            def rib(u, v):
                a = i * math.tau / 8 + (u - 0.5) * 0.056
                h, r = profile[round(v * (len(profile) - 1))]
                return (sx + (r + 0.004) * math.cos(a), h, sz - (r + 0.004) * math.sin(a)), (u, v)

            trim.strip(len(profile) - 1, 1, rib)
    red.beam(5, 3.675, z, 5.55, 0.225, 0.265)
    trim.beam(5, 3.64, z, 5.64, 0.046, 0.28)
    # Slightly staggered reveal at the eaves, without the stepped box seams.
    red.beam(5, 4.39, z, 6.96, 0.22, 0.36, 0.325, 24)
    trim.beam(5, 4.56, z, 7.28, 0.16, 0.57, 0.37, 24)
    red.beam(5, 4.66, z, 7.34, 0.05, 0.59, 0.378, 24)
    trim.beam(5, 4.72, z, 7.40, 0.079, 0.61, 0.39, 24)
    trim.beam(5, 4.026, z + 0.057, 0.43, 0.535, 0.15)
    red.beam(5, 4.026, z + 0.139, 0.336, 0.423, 0.022)
    trim.beam(5, 4.026, z + 0.156, 0.28, 0.374, 0.018)
    return red, trim, stone, glow


def grove():
    """Place shoots at actual three-dimensional nodes, preserving an opening to the valley."""
    stalk, leaf = Mesh(), Mesh()
    rng = random.Random(11071)
    pick = rng.uniform
    for low, high, near, far, count in [
        (-5.8, 1.8, 4.15, 11.2, 22),
        (8.2, 15.8, 4.15, 11.2, 22),
        (1.8, 4.2, 8.4, 12.5, 5),
        (5.8, 8.2, 8.4, 12.5, 5),
    ]:
        for i in range(count):
            x = low + (high - low) * (i + pick(-0.33, 1.20)) / count
            z = -pick(near, far)
            dx, dz = pick(-0.18, 0.18), pick(-0.065, 0.065)
            if 1.8 <= x <= 8.2:
                dx = math.copysign(abs(dx), x - 5)
            h = pick(6.4, 9.8)
            radius = pick(0.04, 0.092) if z > -8 else pick(0.038, 0.068)
            nodes = 8

            def spine(t):
                return np.array([x + dx * h * t**1.6, 0.30 + h * t, z + dz * h * t**1.35])

            for k in range(nodes):
                a, b = k / nodes, (k + 1) / nodes
                for start, end, scale in ((a, b, 1.0), (b - 0.004, b + 0.001, 1.14)):

                    def segment(u, v):
                        t = start + v * (end - start)
                        angle = math.tau * u
                        r = radius * scale * (1 - 0.55 * t)
                        return (
                            spine(t) + np.array((r * math.cos(angle), 0, -r * math.sin(angle))),
                            (u, 1 - t * nodes * 0.25),
                        )

                    stalk.strip(1, 6, segment)
                if k == 0 or k >= 6 or (k == 1 and z < -7) or rng.random() < 0.18:
                    continue
                node = spine(b)
                for direction in [1, -1] if rng.random() < 0.43 else [pick(-1, 1)]:
                    theta = pick(-0.95, 0.95) + (math.pi if direction < 0 else 0)
                    reach = np.array([math.cos(theta), 0, math.sin(theta)])
                    tilt = pick(-0.53, 0.49)
                    across = np.array(
                        [
                            -math.sin(theta) * math.sin(tilt),
                            -math.cos(tilt),
                            math.cos(theta) * math.sin(tilt),
                        ]
                    )
                    extent = pick(0.94, 1.68) if z > -8 else pick(0.72, 1.21)
                    if 1.8 <= x <= 8.2:
                        extent *= 0.83
                    width = extent * pick(0.52, 0.78)
                    lift = pick(0.01, 0.58)
                    sag = pick(0.18, 0.49)

                    # In the existing leaf atlas the cut stem is at (.986,.247).
                    # Offset the strip there instead of centering two cards on empty air.
                    def frond(u, v):
                        t = u - 0.014
                        pos = node + reach * extent * t + across * (v - 0.247) * width
                        pos[1] += extent * (lift * t - sag * t * t)
                        return pos, (1 - u, v)

                    leaf.strip(1, 3, frond)
    # Short shoots screen the bases at the outer edges without crossing
    # the playable floor. Their thin branches emerge from a shared rhizome.
    for x0, z in ((0.31, -3.63), (9.78, -3.68), (-0.57, -4.82), (10.65, -5.03)):
        for i in range(13):
            x = x0 + pick(-0.36, 0.36)
            reach = pick(0.35, 0.83)
            bend = pick(-0.69, 0.69)

            def shoot(u, v):
                t = u - 0.014
                return (
                    (
                        x + t * bend,
                        0.37 + t * reach + 0.16 * t * (1 - t) - 0.28 * (v - 0.247),
                        z + 0.15 * math.sin(i) * t + (v - 0.247) * 0.31,
                    ),
                    (1 - u, v),
                )

            leaf.strip(1, 3, shoot)
    return stalk, leaf


def ivy():
    # Smaller, uneven lengths leave the key stones visible. The clusters
    # are four quadrants in one cutout atlas, with their roots at the top.
    leaf = Mesh()
    rng = random.Random(306)
    for pier in (-2.5, 2.60, 7.40, 12.50):
        sign = -1 if pier < 5 else 1
        for j in range(9):
            t = (j - 4) * 0.23 + rng.uniform(-0.12, 0.12)
            x = pier + sign * t
            y = 3.71 + abs(t) * 1.04 - t * t * 0.31 + rng.uniform(-0.12, 0.12)
            length = (1.36 - 0.64 * abs(t)) * rng.uniform(0.68, 1.22)
            _cascade(leaf, rng, x, y, -4.19 + rng.uniform(-0.11, 0.12), length)
    for x, y, z in [
        (0.05, 4.72, -4.28),
        (5.23, 4.75, -4.30),
        (9.94, 4.76, -4.30),
        (0.1, 1.20, -3.1),
        (9.9, 1.24, -3.1),
    ]:
        for j in range(4):
            _cascade(
                leaf,
                rng,
                x + rng.uniform(-0.37, 0.40),
                y + rng.uniform(-0.08, 0.11),
                z + rng.uniform(0, 0.18),
                rng.uniform(0.57, 1.02),
            )
    return leaf


def _cascade(mesh, rng, x, y, z, length):
    q = rng.randrange(4)
    width = length * rng.uniform(0.6, 0.87)
    twist = rng.uniform(-0.64, 0.64)
    drift = rng.uniform(-0.32, 0.32)

    def point(u, v):
        d = (u - 0.5) * width
        a = twist + 0.36 * v
        return (
            (
                x + d * math.cos(a) + drift * v * v,
                y - length * v + 0.17 * d,
                z + d * math.sin(a) + 0.17 * math.sin(v * 2.3),
            ),
            (0.014 + 0.5 * (q % 2) + 0.472 * u, 0.014 + 0.5 * (q // 2) + 0.472 * v),
        )

    mesh.strip(3, 2, point, reverse=True)


def cloister():
    """Simpler continuous vaults for the far row at 10.8 metres."""
    stone = Mesh()
    section = (
        (1.91, -0.32),
        (1.91, 0.32),
        (1.955, 0.38),
        (2.20, 0.38),
        (2.24, 0.415),
        (2.31, 0.415),
        (2.36, 0.34),
        (2.36, -0.32),
    )
    for cx in (-3.7, 13.7):
        for (r0, z0), (r1, z1) in zip(section, section[1:] + section[:1]):

            def ring(u, v):
                a = math.pi * u
                r = r0 + (r1 - r0) * v
                return (
                    (cx + r * math.cos(a), 2.35 + r * math.sin(a), -10.80 + z0 + (z1 - z0) * v),
                    (u * 3, v * math.hypot(r1 - r0, z1 - z0) * 0.5),
                )

            stone.strip(1, 28, ring, reverse=True)
        for x in (cx - 2.1, cx + 2.1):
            stone.beam(x, 2.35, -10.80, 0.8, 0.20, 0.94)
            stone.beam(x, 2.20, -10.80, 0.69, 0.18, 0.89)
    return stone.surface()
