#!/usr/bin/env python3
"""Check Wu's displayed steel against his own body in a full ward.csv capture.

The joint capsules are proxies, not a triangle intersection test. All distances
are in Unity world units. Keep the mesh samples in sync with SampleDisplayBlade.
"""
import csv
import math
import sys
from pathlib import Path


# WuView_weapon_r coordinates, glTF X reflected as in Unity. Midpoints of
# odachi cross sections measured offline in the inverse bind of the socket.
BASE = (-.005, -.0033, -.14)
TIP = (-.2541094, -.003329, -1.5455)
BLADE = (BASE, (-.0111, -.0033, -.31), (-.0171, -.0033, -.49),
         (-.0353, -.0033, -.71), (-.0620, -.0033, -.94),
         (-.1033, -.0033, -1.15), (-.1593, -.0033, -1.35),
         (-.2104, -.0033, -1.50), TIP)
# Guard extremities (mesh vertices 343, 661, 607 and the far left rim).
GUARD = ((.16847, .01147, -.10061), (-.09630, .06257, -.12165),
         (-.07026, -.09424, -.13562), (.06122, .08758, -.12652))
TAIL = ((0., 0., 0.), (-.0329, -.0032, .185), (-.0741, -.0032, .394),
        (-.1017, -.0032, .512))


def sub(a, b):
    return a[0]-b[0], a[1]-b[1], a[2]-b[2]


def advance(a, d, t):
    return a[0]+t*d[0], a[1]+t*d[1], a[2]+t*d[2]


def dot(a, b):
    return a[0]*b[0]+a[1]*b[1]+a[2]*b[2]


def cross(a, b):
    x, y, z = a
    i, j, k = b
    return y*k-z*j, z*i-x*k, x*j-y*i


def clamp(x):
    return min(1., max(0., x))


def gap(a, b, p, q):
    """Minimum distance of finite segments ab and pq, including end caps."""
    u, v, r = sub(b, a), sub(q, p), sub(a, p)
    uu, uv, vv = dot(u, u), dot(u, v), dot(v, v)
    ur, vr = dot(u, r), dot(v, r)
    den = uu*vv-uv*uv
    s = clamp((uv*vr-vv*ur)/den) if den > 1e-14 else 0.
    t = (uv*s+vr)/vv
    if t < 0. or t > 1.:
        t = clamp(t)
        s = clamp((uv*t-ur)/uu) if uu else 0.
    return math.dist(advance(a, u, s), advance(p, v, t))


def axes(b, t):
    # The grip, guard and tip are non-collinear because the blade curves.
    # This resolves the blade's roll without any camera-space coordinates.
    n = cross(b, t)
    if math.hypot(*n) < 1e-6:
        raise ValueError("degenerate Wu grip/guard/tip")
    return b, t, n


X, Y, Z = axes(BASE, TIP)
DET = dot(Z, Z)


def coefficients(p):
    return dot(cross(p, Y), Z)/DET, dot(cross(X, p), Z)/DET, dot(p, Z)/DET


SAMPLES = tuple(map(coefficients, BLADE+GUARD+TAIL))


def pose(row):
    def point(name):
        v = tuple(float(row[name+c]) for c in 'xyz')
        if not all(map(math.isfinite, v)):
            raise ValueError("non-finite Wu joint " + name)
        return v
    h, b, t = point("h"), point("b"), point("t")
    chest, head = point("ch"), point("head")
    if not .4 < math.dist(head, chest) < .53:
        raise ValueError("unexpected head/chest spacing")
    scale = math.dist(b, t)/math.dist(BASE, TIP)
    if not 1.05 < scale < 1.18:
        raise ValueError("unexpected Wu blade scale")
    u, v, n = axes(sub(b, h), sub(t, h))
    points = [advance(advance(advance(h, u, x), v, y), n, z/scale)
              for x, y, z in SAMPLES]
    return [chest, head] + points


def gaps(points):
    chest, head = points[:2]
    axis = sub(head, chest)
    # ward has no pelvis. Extrapolate about 30 cm below the chest along
    # the spine. This region is less reliable in twisting and bent poses.
    body = (('head', head, advance(head, axis, .15), .14),
            ('chest', chest, advance(chest, axis, .62), .20),
            ('hip', chest, advance(chest, axis, -.64), .18))
    blade = points[2:2+len(BLADE)]
    guard, tail = points[2+len(BLADE):-len(TAIL)], points[-len(TAIL):]
    # Radii in world units. The blade is about 6 cm wide and much thinner
    # out of plane, so its enclosing capsules err towards detecting contact.
    parts = [('chord', blade[0], blade[-1], 0.)]
    parts += [('blade', a, b, .034) for a, b in zip(blade, blade[1:])]
    parts += [('guard', blade[0], b, .012) for b in guard]
    parts += [('tail', a, b, .045) for a, b in zip(tail, tail[1:])]
    for name, p, q, radius in body:
        for kind, a, b, width in parts:
            yield kind, name, gap(a, b, p, q) - radius - width


# Frame numbers are the combat clock including freeze. The sweep is captured
# every tick and the other films every other tick. Mesh probes stay at 60 Hz.
SHOTS = {"jab", "heavy", "up", "down", "forward", "back", "combo", "reply",
         "kick", "kickF", "kickB", "kickD", "kickU"}


def check_mesh(source):
    with source.open(newline="") as stream:
        expected = {(int(r["side"]), r["test"], int(r["t"]))
                    for r in csv.DictReader(stream) if r["test"] in SHOTS}
    if {(s, k) for s, k, _ in expected} != {(s, k) for s in (-1, 1) for k in SHOTS}:
        raise ValueError("Incomplete double-sided form reel")
    parts = {}
    hits = {}
    count = 0
    with (source.parent / "form_steel.csv").open(newline="") as stream:
        for r in csv.DictReader(stream):
            key = int(r["side"]), r["test"], int(r["t"])
            parts.setdefault(key, set()).add(r["part"])
            total = int(r["triangles"])
            if total < 1:
                raise ValueError(f"Empty surface at {key}")
            for section in ("blade", "guard", "tail"):
                n = int(r[section])
                if not 0 <= n <= total:
                    raise ValueError(f"Invalid intersection count at {key}")
                if n:
                    hits.setdefault((*key[:2], section, r["part"]), set()).add(key[2])
    if set(parts) != expected:
        raise ValueError("Surface log lost sync with ward")
    for key, groups in parts.items():
        side, test, t = key
        if not {"legs", "armor", "body"} <= groups:
            raise ValueError(f"Incomplete surface capture {key} {groups}")
        if test == "kickD" or not t % 2:
            shot = source.parent / f"form_{'R' if side == 1 else 'L'}_{test}_{t:03}.jpg"
            if shot.stat().st_size < 1024:
                raise ValueError(f"Bad frame {shot}")
            count += 1
    for k, ticks in sorted(hits.items()):
        print("mesh intersection", *k, sorted(ticks))
    print("Wu mesh frames", len(expected), "images", count, "intersection groups", len(hits))
    return bool(hits)


def check_pivots(directory):
    """Cover roll, throw, turn and first return to the standing guard."""
    with (directory / "pivot_carry.csv").open(newline="") as stream:
        frames = list(csv.DictReader(stream))
    with (directory / "pivot_steel.csv").open(newline="") as stream:
        contacts = list(csv.DictReader(stream))
    expected = {"rollF": "RollForward", "rollB": "RollBack",
                "throwF": "ThrowForward", "throwB": "ThrowBack"}
    errors = []
    for side in ("1", "-1"):
        for test, move in expected.items():
            rows = [r for r in frames if r["test"] == test and r["side"] == side]
            mesh = [r for r in contacts if r["test"] == test and r["side"] == side]
            shots = [r["shot"] for r in rows if r["shot"]]
            if (not rows or not any(r["move"] == move for r in rows)
                    or [int(r["t"]) for r in rows] != list(range(len(rows)))
                    or len(rows) < 24 or not all(r["move"] == "None" for r in rows[-12:])
                    or not any(r["guard"] == "1" for r in rows[-24:])
                    or {int(r["t"]) for r in mesh} != set(range(len(rows)))
                    or not shots or not all((directory / x).stat().st_size > 1024 for x in shots)):
                errors.append((side, test, "incomplete"))
                continue
            if not all(0 <= float(r["bindError"]) < .005 for r in rows):
                errors.append((side, test, "grip binding"))
            hits = sorted({(int(r["t"]), r["part"], key) for r in mesh
                           for key in ("blade", "guard", "tail") if int(r[key])})
            print("pivot", side, move, len(rows), "frames, intersections", hits[:10])
            if hits:
                errors.append((side, test, "steel"))
    if errors:
        print("pivot problems", errors)
    return bool(errors)


def verify(source):
    """Return True on failure, matching verify_wu_ward.verify."""
    previous = None
    minima, hits, seen = {}, {}, set()
    frames = 0
    with Path(source).open(newline="") as f:
        for row in csv.DictReader(f):
            side, test = int(row['side']), row['test']
            tick, age = int(row['t']), int(row['age'])
            now = pose(row)
            frames += 1
            if test == "kickD" and int(row["move"]) == 12:
                seen.add((side, age))
            # Sample the swept mesh chords at quarter ticks. Do not connect
            # separate scenarios, repeated crossing runs or missing ticks.
            contiguous = previous and previous[:3] == (side, test, tick-1)
            for dt in ((.75, .5, .25, 0.) if contiguous else (0.,)):
                sample = ([advance(a, sub(b, a), dt) for a, b in zip(now, previous[3])]
                          if dt else now)
                for kind, name, distance in gaps(sample):
                    record = (distance, side, test, tick-dt, name)
                    if kind not in minima or record < minima[kind]:
                        minima[kind] = record
                    if distance < 0.:
                        key = kind, side, test, name
                        if key not in hits or record < hits[key]:
                            hits[key] = record
            previous = side, test, tick, now
    missing = {(s, age) for s in (-1, 1) for age in range(21, 38)} - seen
    if missing:
        print("missing KickDown recovery samples", sorted(missing))
    print("Wu steel frames", frames)
    for kind, (d, side, test, tick, name) in sorted(minima.items()):
        print(f"{kind} minimum {d:+.4f}  {side:+d} {test} t={tick:g} {name}")
    failed = bool(missing)
    for (kind, side, test, name), (d, _, _, tick, _) in sorted(hits.items()):
        blocking = kind in ('blade', 'guard')
        failed |= blocking
        print("FAIL" if blocking else "info", kind, f"{side:+d} {test} t={tick:g} {name} {d:+.4f}")
    if (source.parent / "form_steel.csv").exists() or any(source.parent.glob("form_*.jpg")):
        failed |= check_mesh(source)
    if (source.parent / "pivot_carry.csv").exists() or (source.parent / "pivot_steel.csv").exists():
        failed |= check_pivots(source.parent)
    return failed


if __name__ == "__main__":
    sys.exit(verify(Path(sys.argv[1])))
