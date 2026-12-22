"""Five dressed stone arches in the original Sanctuary glTF coordinate system.

The source mesh also owns the parapets, paving trim, debris and columns. Keep
those triangles and all their authored attributes except regenerated tangents.
"""

import json
import math
import struct
from pathlib import Path

STONE = "Sanctuary_RuinsStone"
# Original mesh's three main arch assemblies and two incomplete outer spans.
# Each run ends before the next plinth. The incoming vertex order is checked.
RUNS = ((5016, 7056), (7704, 9504), (10152, 11952), (12360, 13200), (13608, 14448))
Z = -4.65
SPRING = 2.54
TILE = 0.58  # repeats per metre on the original ruin stone
PIERS = (-6.40, -2.80, 2.60, 7.40, 12.80, 16.40)


def _other_stone(path):
    raw = Path(path).read_bytes()
    size = struct.unpack_from("<I", raw, 12)[0]
    doc = json.loads(raw[20 : 20 + size])
    binary = memoryview(raw)[28 + size :]
    (mesh,) = (m for m in doc["meshes"] if m.get("name") == STONE)
    (prim,) = mesh["primitives"]
    attr = prim["attributes"]

    def read(key):
        a = doc["accessors"][key]
        view = doc["bufferViews"][a["bufferView"]]
        offset = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        fmt = struct.Struct(
            "<"
            + {"SCALAR": "1", "VEC3": "3", "VEC2": "2"}[a["type"]]
            + {5126: "f", 5123: "H", 5125: "I"}[a["componentType"]]
        )
        step = view.get("byteStride", fmt.size)
        return [fmt.unpack_from(binary, offset + i * step) for i in range(a["count"])]

    pos, normals, uv = (read(attr[k]) for k in ("POSITION", "NORMAL", "TEXCOORD_0"))
    indices = [v[0] for v in read(prim["indices"])]
    if (
        len(pos) != 16872
        or len(indices) != 26172
        or doc["materials"][prim["material"]]["name"] != "Mat_RuinStone"
    ):
        raise ValueError("Expected the original Sanctuary stone assembly")
    dropped = {i for first, last in RUNS for i in range(first, last)}
    for i in dropped:
        x, y, z = pos[i]
        if not (1.95 < y < 4.92 and -5.15 < z < -4.15 and -5.6 < x < 15.6):
            raise ValueError(f"Unexpected arch vertex {i}: {pos[i]}")
    keep = {i: j for j, i in enumerate(i for i in range(len(pos)) if i not in dropped)}
    faces = []
    for tri in zip(*[iter(indices)] * 3):
        if all(i in dropped for i in tri):
            continue
        if any(i in dropped for i in tri):
            raise ValueError("Refusing to separate a shared stone face")
        faces.append(tuple(keep[i] for i in tri))
    return [pos[i] for i in keep], [normals[i] for i in keep], [uv[i] for i in keep], faces


def _sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def _normal(a, b):
    x, y, z = a
    u, v, w = b
    n = y * w - z * v, z * u - x * w, x * v - y * u
    length = math.hypot(*n)
    return tuple(q / length for q in n)


class _Stonework:
    def __init__(self, path):
        self.pos, self.normals, self.uv, self.faces = _other_stone(path)

    def quad(self, a, b, c, d):
        n = _normal(_sub(b, a), _sub(d, a))
        # Planar projection on the prevailing plane, as on the original piers.
        axes = ((2, 1), (0, 2), (0, 1))[max(range(3), key=lambda k: abs(n[k]))]
        i = len(self.pos)
        for p in (a, b, c, d):
            self.pos.append(p)
            self.normals.append(n)
            self.uv.append((p[axes[0]] * TILE, 1 - p[axes[1]] * TILE))
        self.faces.extend(((i, i + 1, i + 2), (i, i + 2, i + 3)))

    def span(self, left, right, top, stones):
        # The whole ring springs from the pier caps. Paired elliptical arcs
        # share a centre, so the underside never forms a staircase.
        cx = (left + right) * 0.5
        rx, ry = (right - left) * 0.5, top - SPRING
        # Section from the soffit to the front bead and recessed reveal,
        # across the ashlar face and coping, then around the back.
        section = (
            (0, -0.294),
            (0, 0.298),
            (0.038, 0.359),
            (0.083, 0.359),
            (0.105, 0.332),
            (0.122, 0.316),
            (0.147, 0.345),
            (0.360, 0.345),
            (0.377, 0.328),
            (0.406, 0.372),
            (0.450, 0.372),
            (0.48, 0.339),
            (0.48, -0.303),
            (0.442, -0.342),
            (0.044, -0.342),
        )
        # Each radial joint has a shallow recessed seam. No air gaps.
        sweep = [(0.0, 0.0)]
        half_joint = 0.019 / ((rx + ry) * 0.5)
        for j in range(stones):
            a, b = math.pi * j / stones, math.pi * (j + 1) / stones
            if j:
                sweep.append((a + half_joint, 0.0))
            sweep.append(((a + b) * 0.5, 0.0))
            if j + 1 < stones:
                sweep.extend(((b - half_joint, 0.0), (b, 0.019)))
            else:
                sweep.append((b, 0.0))

        def point(profile, angle, inset):
            r, z = profile
            return (
                cx + (rx - 0.48 + r) * math.cos(angle),
                SPRING + (ry - 0.48 + r) * math.sin(angle),
                Z + z - math.copysign(inset, z),
            )

        # Separate normals at moulding edges, smooth along the elliptical arc.
        v = 0.0
        for p, q in zip(section, section[1:] + section[:1]):
            depth = math.dist(p, q)
            for k, (theta, recess) in enumerate(sweep):
                a, b = point(p, theta, recess), point(q, theta, recess)
                i = len(self.pos)
                for profile, vertex, h in ((p, a, v), (q, b, v + depth)):
                    r = profile[0]
                    tangent = (-(rx - 0.48 + r) * math.sin(theta), (ry - 0.48 + r) * math.cos(theta), 0.0)
                    self.pos.append(vertex)
                    self.normals.append(_normal(_sub(b, a), tangent))
                    self.uv.append(((cx + theta * ((rx + ry) * 0.5 - 0.24)) * TILE, 1 - h * TILE))
                if k:
                    self.faces.extend(((i - 2, i - 1, i + 1), (i - 2, i + 1, i)))
            v += depth

    def capital(self, x, z, levels):
        # Eight-sided stone courses taper under the load; the wider top
        # moulding is carried by the projecting shoulders of the shaft.
        previous = None
        for y, w, d in levels:
            r = min(0.06, w * 0.22, d * 0.22)
            ring = [
                (x + u, y, z + v)
                for u, v in (
                    (-w + r, -d),
                    (w - r, -d),
                    (w, -d + r),
                    (w, d - r),
                    (w - r, d),
                    (-w + r, d),
                    (-w, d - r),
                    (-w, -d + r),
                )
            ]
            if previous:
                for j in range(8):
                    self.quad(previous[j - 1], ring[j - 1], ring[j], previous[j])
            else:
                self.cap(ring)
            previous = ring
        self.cap(previous[::-1])

    def cap(self, ring):
        for i in (1, 3, 5):
            self.quad(ring[0], ring[i], ring[i + 1], ring[i + 2])

    def jade_disc(self, x, y, z, radius):
        # A low stone relief echoing a pierced bi disc, carved into the
        # front of the pier. The backing stone shows through the opening.
        rings = []
        count = 24
        for r, h in (
            (1, -0.05),
            (0.91, 0.19),
            (0.77, 0.19),
            (0.69, 0.10),
            (0.39, 0.10),
            (0.30, 0.22),
            (0.22, 0.22),
            (0.21, -0.05),
        ):
            ring = [
                (
                    x + r * radius * math.cos(j * math.tau / count),
                    y + r * radius * math.sin(j * math.tau / count),
                    z + h * radius,
                )
                for j in range(count)
            ]
            if rings:
                for j in range(count):
                    self.quad(rings[j - 1], rings[j], ring[j], ring[j - 1])
            rings = ring

    def pier(self, x, i):
        outside = i in (0, 5)
        z = Z - 0.12 if outside else Z
        y0 = 2.07 if i in (1, 4) else 2.18
        self.capital(
            x,
            z,
            [
                (y0, 0.33, 0.34),
                (2.29, 0.34, 0.35),
                (2.34, 0.42, 0.41),
                (2.37, 0.42, 0.41),
                (2.46, 0.54, 0.47),
                (2.50, 0.56, 0.49),
                (2.54, 0.56, 0.49),
                (2.565, 0.53, 0.46),
            ],
        )
        if outside:
            return
        # Raised tablet between the haunches, with a narrow neck and
        # overhanging cap. It covers the vertical meeting line of both spans.
        self.capital(
            x,
            z,
            [
                (2.54, 0.34, 0.40),
                (2.64, 0.29, 0.39),
                (2.67, 0.25, 0.38),
                (3.16, 0.25, 0.38),
                (3.205, 0.29, 0.41),
                (3.245, 0.29, 0.41),
                (3.31, 0.38, 0.46),
                (3.36, 0.38, 0.46),
                (3.39, 0.345, 0.42),
                (3.46, 0.21, 0.30),
                (3.50, 0.16, 0.235),
            ],
        )
        self.jade_disc(x, 2.92, z + 0.38, 0.203)


def build_arch(path):
    stone = _Stonework(path)
    for i, x in enumerate(PIERS):
        stone.pier(x, i)
    for left, right, top, count in zip(
        PIERS, PIERS[1:], (4.06, 4.78, 4.82, 4.78, 4.06), (11, 17, 15, 17, 11)
    ):
        stone.span(left, right, top, count)
    return {STONE: (stone.pos, stone.normals, stone.uv, stone.faces)}
