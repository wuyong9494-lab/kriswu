#!/usr/bin/env python3
"""Measure Wu's preparation before a clash, independently of the decision at contact."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, read
    from .verify_wu_cut_entry import point
else:
    from verify_wu_brace import check, read
    from verify_wu_cut_entry import point


def extent(rows):
    """Largest change in the direction of the *blade*, not a wrist joint angle."""
    vectors = []
    pitch = []
    for row in rows:
        v = tuple(t-b for t, b in zip(point(row, "t"), point(row, "b")))
        size = math.hypot(*v)
        check(math.isfinite(size) and size > .5, "Invalid blade")
        vectors.append(tuple(x/size for x in v))
        pitch.append(math.degrees(math.atan2(v[1], math.hypot(v[0], v[2]))))
    cosine = min(sum(x*y for x, y in zip(a, b)) for a in vectors for b in vectors)
    return math.degrees(math.acos(max(-1., min(1., cosine)))), max(pitch)


def arc_test(ward, side):
    for test, start, end, minimum, high in (("up", 0, 15, 65, 23), ("combo", 51, 68, 69, 50)):
        clip = [r for r in ward if r["test"] == test and int(r["side"]) == side and start <= int(r["t"]) <= end]
        tag = f"{side} {test}"
        check([int(r["t"]) for r in clip] == list(range(start, end+1)), f"Missing arc frames {tag}")
        arc, peak = extent(clip)
        print(tag, "maximum direction change and peak pitch", round(arc, 2), round(peak, 2))
        check(arc >= minimum and peak >= high, f"Short blade path {tag}")
        check(float(clip[-1]["edgeDot"]) > .8 and int(clip[-1]["damage"]) > 0, f"Back edge {tag}")


def screen(row, prefix):
    x, y = float(row[prefix+"x"]), float(row[prefix+"y"])
    check(0 < x < 1 and 0 < y < 1, f"Off screen {prefix} at {row['t']}")
    return x*640, y*360


def held(plan, t):
    if t < -8 or plan == "hold":
        return 0
    return -1 if plan == "yield" or (plan == "switch" and t >= -4) else 1


def swept_gap(track):
    # Bound point-to-segment clearance for linear motion between samples.
    # The maximum endpoint speed also bounds how quickly the distance can
    # change. Keep this estimate separate from the exact mesh tests.
    minimum = math.inf
    divisions = 16

    def relative(row, name):
        return tuple(x-y for x, y in zip(point(row, name), point(row, "g")))

    for a, b in zip(track, track[1:]):
        start = [relative(a, k) for k in ("heel", "point")]
        end = [relative(b, k) for k in ("heel", "point")]
        speed = max(math.dist(u, v) for u, v in zip(start, end))
        for i in range(divisions + 1):
            t = i / divisions
            heel, tip = [tuple(x + (y-x)*t for x, y in zip(u, v)) for u, v in zip(start, end)]
            axis = tuple(q-p for p, q in zip(heel, tip))
            size = sum(x*x for x in axis)
            check(math.isfinite(size) and size > .25, "Missing opponent blade")
            along = max(0., min(1., -sum(x*y for x, y in zip(axis, heel)) / size))
            distance = math.hypot(*(p+along*v for p, v in zip(heel, axis)))
            minimum = min(minimum, distance - speed/(2*divisions))
    return minimum


def verify(root):
    data = read(root / "lines.csv")
    ward = read(root / "ward.csv")
    costs = {"hold": 68, "press": 72, "yield": 16, "switch": 16}
    outcomes = {"hold": "Press", "press": "HeavyPress", "yield": "Yield", "switch": "Yield"}
    check(len(data) == len(outcomes)*20, "Incomplete line study")
    check(all(name+axis in data[0] for name in ("g", "heel", "point") for axis in "xyz"),
          "Missing 3D blade probes. Re-run CaptureGrip.")
    for side in (1, -1):
        arc_test(ward, side)
        motions = {}
        for plan, expected in outcomes.items():
            prefix = f"line_{side}_{plan}"
            track = [r for r in data if int(r["side"]) == side and r["plan"] == plan]
            surfaces = read(root / (prefix+".csv"))
            for seq in (track, surfaces):
                check([int(r["t"]) for r in seq] == list(range(-9, 1)), f"Missing samples {prefix}")
            for r, mesh in zip(track, surfaces):
                t = int(r["t"])
                tag = f"{prefix} {t}"
                check(int(r["input"]) == side*held(plan, t), f"Wrong input {tag}")
                check(int(r["clashes"]) == int(t == 0) and int(r["loss"]) == int(r["foeLoss"]) == 0,
                      f"Early contact or damage {tag}")
                check(t == 0 or (r["move"] == "Jab" and int(r["age"]) == 10+t), f"Wrong move {tag}")
                check(r["shot"] == f"{prefix}_{t+9:02d}.jpg" and (root / r["shot"]).stat().st_size > 1024,
                      f"Missing camera image {tag}")
                check(int(mesh["gloveFaces"]) > 0 and int(mesh["nearbyFaces"]) > 0
                      and 0 < int(mesh["visible"]) <= int(mesh["total"])
                      and 0 <= float(mesh["gloveBindError"]) < .001,
                      f"Missing glove {tag}")
                for part in ("legs", "body", "top", "armor", "details", "opponent", "other"):
                    check(int(mesh[part]) == 0, f"Glove crossing {tag} {part} {mesh[part]}")
                if t < 0:
                    check(19 < float(r["flex"]) < 100 and 0 <= float(r["wrist"]) < 32
                          and abs(float(r["roll"])) < 67 and abs(float(r["foreRoll"])) < 35
                          and 0 <= float(r["step"]) < 40, f"Arm limit {tag}")
                for key in "hbt":
                    screen(r, key)
                motions[plan, t] = r
            check(track[-1]["outcome"] == expected, f"Wrong clash result {prefix}")
            check(int(track[-2]["posture"])-int(track[-1]["posture"]) == costs[plan],
                  f"Wrong crossing cost {prefix}")
            gap = swept_gap(track)
            print(prefix, "minimum linear sweep clearance bound (mm)", round(gap*1000, 1))
            check(gap > .08, f"Opponent blade near grip {prefix}")

        def separation(a, b, t, key):
            return math.dist(screen(motions[a, t], key), screen(motions[b, t], key))

        for t in (-6, -5, -4):
            # All three preparations should be distinguishable *before*
            # the impact flash. Use screen distances and a separate hinge check.
            press, hold, give = (motions[k, t] for k in ("press", "hold", "yield"))
            flex = [float(r["flex"]) for r in (press, hold, give)]
            gaps = [separation(k, "hold", t, "t") for k in ("press", "yield")]
            print(side, "tick", t, "elbow angles", *(round(a, 2) for a in flex),
                  "tip separation from neutral in px", *(round(d, 2) for d in gaps))
            check(flex[0]+6 < flex[1] < flex[2]-6, f"Unreadable preparation {side} {t}")
            # As the tip turns into depth, the handle separates in screen
            # space. Check both, plus the full distance between the extremes.
            handles = [separation(k, "hold", t, "h") for k in ("press", "yield")]
            check(min(handles) > 4 and min(gaps) > (10 if t < -4 else 4)
                  and separation("press", "yield", t, "t") > 10
                  and side*float(press["hx"]) > side*float(hold["hx"]) > side*float(give["hx"]),
                  f"Lost cue in camera {side} {t}")
        check(separation("press", "switch", -5, "t") < 1, f"Anticipated input {side}")
        check(separation("hold", "switch", -4, "t") < 1, f"Skipped neutral {side}")
        check(separation("yield", "switch", -2, "t") < 1, f"Late reversal lost {side}")
    print("PASS two directions, three preparations and a late change in each")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    verify(args.directory)
