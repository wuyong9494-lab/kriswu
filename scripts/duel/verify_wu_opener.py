#!/usr/bin/env python3
"""Check Wu's step cut in CaptureGrip and CaptureDefense on both sides."""
import math
from pathlib import Path
import sys

if __package__:
    from .verify_wu_brace import check, read
else:
    from verify_wu_brace import check, read


def attack(side, name, rows, body, effects):
    label = f"Wu {side:+} {name}"
    check(len(rows) >= 36 and all(int(r["t"]) == t and int(r["face"]) == side
                                 for t, r in enumerate(rows)), f"Broken trace {label}")
    check(int(rows[10]["damage"]) == (268 if name == "jab" else 235), f"Hit timing {label}")
    check([int(r["stop"]) for r in rows[10:17]] == list(range(6, -1, -1)), f"Hit stop {label}")
    impact = [r for r in effects if r["key"] == name and int(r["tick"]) == 10]
    check(len(impact) == 1 and impact[0]["kind"] == "Cut" and
          0 <= float(impact[0]["axisDistance"]) < float(impact[0]["zoneRadius"]) and
          0 <= float(impact[0]["bladePx"]) <= 3, f"Blade missed struck capsule or glint {label}")

    # Only count advancing samples. In a shared freeze another frame at
    # age 10 can have sub-millimetre breathing motion in either direction.
    live = rows[:11] + rows[17:22]
    check([int(r["age"]) for r in live] == list(range(16)) and
          all((r["move"], r["start"], r["active"]) == ("1", "10", "6") for r in live),
          f"Wrong attack window {label}")
    edges = [float(r["edgeDot"]) for r in live[10:]]
    check(min(edges) > 0 and edges[0] > .7 and all(float(r["travel"]) > .001 for r in live[10:]),
          f"Back edge or stalled blade {label} {edges}")
    elevation = [math.degrees(math.asin(float(r["bladeUp"]))) for r in live[:11]]
    sweep = max(elevation) - elevation[-1]
    check(sweep >= 26, f"Short downswing {label} {sweep}")
    for r in rows[:22]:
        check(19 < float(r["flex"]) < 99 and 0 <= float(r["wrist"]) <= 32 and
              abs(float(r["foreRoll"])) < 35 and abs(float(r["roll"])) <= 67 and
              0 <= float(r["bindError"]) <= .005, f"Joint or socket {label} t{r['t']}")
    if name == "combo":
        # The old link went through nearly opposite upper-arm keys, looping
        # the blade around the back even though both contact poses were good.
        link = rows[23:37]
        points = [tuple(float(r["t" + c]) for c in "xyz") for r in link]
        peak = max(math.dist(a, b) for a, b in zip(points, points[1:]))
        check(peak < .55 and all(float(r["guardShoulder"]) > -.035 and
                                 float(r["bladeUp"]) >= -.10 for r in link),
              f"Broken link {label} {peak}")

    # Project the shoulder line into the floor plane. Remove the half turn
    # for the other facing before testing which shoulder is nearer the camera.
    segment = [r for r in body if r["test"] == name and int(r["t"]) <= 21]
    check([int(r["t"]) for r in segment] == list(range(22)), f"Missing shoulder pair {label}")
    yaw = [math.degrees(math.atan2(side * float(r["x"]), -side * float(r["z"]))) for r in segment]
    check(all(abs(v) < 90 for v in yaw[4:]), f"Reversed shoulders {label} {yaw}")
    check(all(abs(b-a) < 35 for a, b in zip(yaw, yaw[1:])), f"Spinning torso {label}")
    print(label, "yaw at hit / blade sweep / least active edge / capsule distance",
          round(yaw[10], 2), round(sweep, 2), round(min(edges), 3), impact[0]["axisDistance"])


def verify_glove(path, side, name):
    prefix, ticks = {"combo": ("link", list(range(22, 37))), "heavy": ("lift", list(range(23)))}[name]
    masks = read(path / f"{prefix}_pixels_{side}.csv")
    mesh = read(path / f"{prefix}_surfaces_{side}.csv")
    for r, m in zip(masks, mesh):
        tick = int(r["t"])
        check(r["test"] == name and r["t"] == m["t"] and int(r["hands"]) == 1,
              f"Bad {name} probe {side} {tick}")
        check(0 < int(r["visible"]) <= int(r["total"]) and float(m["gloveBindError"]) <= .005,
              f"Hidden or unbound {name} {side} {tick}")
        if name == "combo" and tick in (25, 27):
            check(4 * int(r["visible"]) >= int(r["total"]), f"Obscured grip {side} {tick}")
        check(all(r[k] == m[k] for k in ("total", "visible")), f"Mask changed {name} {side} {tick}")
        hits = {k: int(m[k]) for k in ("top", "body", "armor", "legs", "details", "opponent", "other")
                if int(m[k])}
        check(not hits, f"Crossed glove on {name} {side} {tick} {hits}")
    check([int(r["t"]) for r in masks] == [int(m["t"]) for m in mesh] == ticks,
          f"Incomplete {name} {side}")
    print(side, name, "mesh samples", len(mesh))


def verify(path):
    data = read(path / "ward.csv")
    timeline = read(path / "round_WuYong.csv")
    for side in (1, -1):
        distant = [r for r in timeline if int(r["side"]) == side and r["test"] == "cross"
                   and float(r["gap"]) == 4]
        check(len(distant) == 36 and all(r["hp"] == distant[0]["hp"] and
                                         r["otherhp"] == distant[0]["otherhp"] and
                                         r["crossings"] == "0" for r in distant),
              f"Four metre whiff changed {side}")
        if (path / "link_pixels_1.csv").exists():
            verify_glove(path, side, "combo")
        body = read(path / f"opener_body_{side}.csv")
        effects = read(path / f"fx_WuYong_{side}.csv")
        for key in ("jab", "combo"):
            rows = [r for r in data if int(r["side"]) == side and r["test"] == key]
            attack(side, key, rows, body, effects)
            hits = [(int(r["t"]), int(r["move"])) for r in rows if int(r["damage"])]
            check(hits == ([(10, 1)] if key == "jab" else [(10, 1), (36, 2), (68, 3)]),
                  f"Contact shifted {side} {key} {hits}")

        masks = read(path / f"opener_glove_{side}.csv")
        mesh = read(path / f"opener_mesh_{side}.csv")
        expected = [("jab", t) for t in range(26) if t <= 10 or t >= 16]
        expected += [("cross", t) for t in range(4, 19)]
        check(len(mesh) == len(masks) == len(expected), f"Missing grip samples {side}")
        for key, r, m in zip(expected, masks, mesh):
            check(key == (r["test"], int(r["t"])) and r["t"] == m["t"] and
                  int(r["hands"]) == 1 and 0 <= int(r["visible"]) <= int(r["total"]) and
                  int(r["total"]) > 0, f"Grip trace {side} {key}")
            check(int(r["visible"]) > 0 and float(m["gloveBindError"]) <= .005,
                  f"Hidden or unbound glove {side} {key}")
            surfaces = ("legs", "details", "top", "body", "armor", "other", "opponent")
            overlap = {k: int(m[k]) for k in surfaces if int(m[k])}
            check(not overlap, f"Glove overlap {side} {key} {overlap}")
        print(side, "baked hand samples", len(mesh))


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
