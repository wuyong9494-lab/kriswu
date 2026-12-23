#!/usr/bin/env python3
"""Check the palm, guard and elbow between the last cut pose and standing idle."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import point
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import point


# First idle tick, move id, strike tick and damage for CaptureGrip.
CASES = {"jab": (42, 1, 10, 268), "up": (59, 6, 15, 422), "reply": (77, 6, 33, 318)}
PARTS = ("opponent", "legs", "body", "armor", "top", "details", "other")


def cross(a, b):
    return (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])


def unit(v):
    length = math.hypot(*v)
    check(math.isfinite(length) and length > 1e-5, "Degenerate grip axes")
    return tuple(c/length for c in v)


def palm(row):
    # The blade alone misses roll about its own axis. The wrist is offset
    # from the grip-to-guard line and gives an independent axis on the hand.
    w, h, b = (point(row, k) for k in "whb")
    x = unit(tuple(a-c for a, c in zip(h, w)))
    z = unit(cross(x, tuple(a-c for a, c in zip(b, h))))
    return x, cross(z, x), z


def delta(a, b):
    trace = sum(x*y for u, v in zip(palm(a), palm(b)) for x, y in zip(u, v))
    angle = math.degrees(math.acos(max(-1, min(1, (trace-1)/2))))
    return angle, *(math.dist(point(a, k), point(b, k)) for k in "ewhbt")


def tracks(ward):
    rows = {}
    for r in ward:
        if r["test"] not in CASES:
            continue
        key = int(r["side"]), r["test"], int(r["t"])
        check(key not in rows, f"Duplicate sample {key}")
        rows[key] = r
    return rows


def verify_footwork(samples, rows, previous=None):
    # The live rig is scaled. Compare the game's world samples with each
    # other, not directly with the pelvis translation in clip-local metres.
    def steps(source, side):
        block = [p for p in source if p["test"] == "jab" and int(p["side"]) == side]
        check([int(p["t"]) for p in block] == list(range(80)), f"Missing step on side {side}")
        return block

    shifts = {}
    fields = "hp otherhp stop frozen age x y z camX camY camZ victimX victimY victimZ".split()
    start = CASES["jab"][0]
    for side in (1, -1):
        block = steps(samples, side)
        prior = steps(previous, side) if previous is not None else None
        for t, p in enumerate(block):
            tag = f"{side} jab t{t}"
            amount = float(p["stepReturn"])
            check(math.isfinite(amount) and 0 <= amount < .08, f"Invalid stride {tag}")
            if start <= t < start+3:
                # Follow only the excess above the ordinary local idle limit.
                raw = float(p["cleanAdvance"])
                check(math.isfinite(raw) and abs(amount - max(0, raw-.14)) < .00001, f"Wrong hip return {tag}")
            else:
                check(amount == 0, f"Late or premature step {tag}")
            if prior is None:
                continue
            old = prior[t]
            check(all(abs(float(p[k])-float(old[k])) < .0001 for k in fields), f"Changed state or view {tag}")
            dx = float(p["leftX"])-float(old["leftX"])
            if amount == 0:
                check(abs(dx) < .0001, f"Unrelated foot movement {tag}")
            else:
                check(amount-.0001 < side*dx < 1.2*amount+.0001, f"Mismatched step {tag}")
                shifts[side, "jab", t] = dx
            for bone in ("left", "right", "palm", "tip"):
                for axis in "XYZ":
                    delta = float(p[bone+axis])-float(old[bone+axis])
                    check(abs(delta - (dx if axis == "X" else 0)) < .0001, f"Changed {bone} arc {tag}")

        window = range(start, start+12)

        def travel(field):
            return [side*(float(block[t][field])-float(block[t-1][field])) for t in window]

        foot, sole = travel("leftX"), travel("leftSoleX")
        rear = travel("rightX")
        shoulder = [math.dist(point(rows[side, "jab", t-1], "s"), point(rows[side, "jab", t], "s")) for t in window]
        check(all(math.isfinite(v) for v in foot+sole+rear+shoulder), f"Missing joint position {side}")
        check(max(map(abs, foot)) < .025 and max(foot) < .005, f"Lead foot slid or rebounded {side}")
        check(max(map(abs, sole)) < .03 and max(map(abs, rear)) < .035, f"Foot jump {side}")
        check(shoulder[0] < .045 and max(shoulder) < .065, f"Shoulder jump {side}")
        check(all(-.005 <= float(block[t]["sole"]) <= .012 for t in window), f"Lost ground {side}")
        print(side, "first step / max ankle, max sole, first / max shoulder (mm)",
              *(round(abs(v)*1000, 2) for v in (foot[0], max(map(abs, foot)), max(map(abs, sole)),
                                               shoulder[0], max(shoulder))))
    return shifts if previous is not None else None


def compare_tracks(old, new, shifts=None):
    check(len(old) == len(new), "Different ward timelines")
    fields = "side test t face move age start active total damage stop guarding guardHeld blocks deflects".split()
    # Six crossing distances share a name and restart the clock. Pair in capture order.
    for prev, row in zip(old, new):
        key = int(row["side"]), row["test"], int(row["t"])
        _, name, t = key
        check(all(prev[k] == row[k] for k in fields), f"Combat changed {key}")
        returning = name in CASES and 0 <= t - CASES[name][0] < 8
        # The ninth step must already match the ordinary idle.
        bones = ("r", "s", "head", "ch")
        if not returning or shifts is not None:
            bones += tuple("ewhbt")
        for k in bones:
            x, y, z = point(prev, k)
            if shifts is not None and k != "r":
                x += shifts.get(key, 0)
            check(math.dist((x, y, z), point(row, k)) < .0001, f"Unexpected motion {key} {k}")
    print(len(new), "matching ward steps outside release, including contacts and linked cuts")


def visibility(path, side):
    masks, meshes = (read(path / f"settle_{kind}_{side}.csv") for kind in ("pixels", "surfaces"))
    expected = {(k, t) for k, (i, *_) in CASES.items() for t in range(i-3, i+12)}
    check(len(masks) == len(meshes) == len(expected), f"Missing depth samples {side}")
    ratios = {}
    for p, m in zip(masks, meshes):
        name, t = p["test"], int(p["t"])
        tag = f"{side} {name} t{t}"
        check((name, t) in expected and int(m["t"]) == t, f"Unpaired depth sample {tag}")
        expected.remove((name, t))
        check(p["pitch"] == p["yaw"] == "0", f"Diagnostic camera {tag}")
        check((path / f"settle_{side}_{name}_{t:03d}.jpg").stat().st_size > 1024, f"Missing view {tag}")
        visible, total = int(p["visible"]), int(p["total"])
        check(int(p["hands"]) == 1 and int(m["gloveFaces"]) > 0 and 0 < visible <= total,
              f"No visible grip {tag}")
        check(total == int(m["total"]) and visible == int(m["visible"]) and
              p["opponent"] == m["hiddenByOpponent"], f"Wrong glove sample {tag}")
        masks_by_part = [int(p[k]) for k in PARTS + ("weapon",)]
        check(min(masks_by_part) >= 0 and sum(masks_by_part)+visible == total, f"Invalid depth mask {tag}")
        check(0 <= float(m["gloveBindError"]) <= .00001, f"Baked skin mismatch {tag}")
        for part in PARTS:
            check(int(m[part]) == 0, f"Glove crossed {part} {tag}")
        ratios[name, t] = visible / total
        check(ratios[name, t] >= .30, f"Obscured grip {tag}")
    return ratios


def verify(path, control=None, step_control=None):
    ward = read(path / "ward.csv")
    rows = tracks(ward)
    plant = read(path / "plant.csv")
    check(plant, "No footwork samples")
    shifts = None
    if step_control or "stepReturn" in plant[0] or "cleanAdvance" in plant[0]:
        previous = read(step_control / "plant.csv") if step_control else None
        shifts = verify_footwork(plant, rows, previous)
    control = step_control or control
    if control:
        compare(control, path)
        compare_tracks(read(control / "ward.csv"), ward, shifts)
    for side in (1, -1):
        ratios = visibility(path, side)
        for name, (start, move, strike, damage) in CASES.items():
            key = f"{side} {name}"
            hit = rows[side, name, strike]
            check(int(hit["damage"]) == damage and float(hit["edgeDot"]) > .8, f"Contact changed {key}")
            steps, lengths = [], []
            for t in range(start-3, start+12):
                r = rows[side, name, t]
                tag = f"{key} t{t}"
                check(int(r["face"]) == side and r["guardHeld"] == r["guarding"] == r["stop"] == "0",
                      f"Interrupted return {tag}")
                check(0 < float(r["viewTipX"]) < 1 and 0 < float(r["viewTipY"]) < 1 and
                      float(r["tipX"]) > 0 and 0 <= float(r["bindError"]) < .001, f"Lost sword {tag}")
                check(abs(float(r["roll"])) < 67 and abs(float(r["foreRoll"])) < 35 and
                      0 < float(r["wrist"]) < 32 and 15 < float(r["flex"]) < 60, f"Joint limits {tag}")
                lengths.append([math.dist(point(r, k), point(r, j)) for k, j in zip("sewhb", "ewhbt")])
                if t < start:
                    check(int(r["move"]) == move and int(r["total"])-int(r["age"]) == start-t,
                          f"Wrong final pose {tag}")
                    continue
                check(r["move"] == r["damage"] == "0", f"Not idle {tag}")
                before = rows[side, name, t-1]
                step = delta(before, r)
                # Measure the arm in addition to the world displacement. A
                # shoulder retreat can either mask a snap or amplify it.
                old, new = (tuple(a-b for a, b in zip(point(q, "h"), point(q, "s"))) for q in (before, r))
                check(math.dist(old, new) < (.015 if t == start else .06), f"Grip jumped relative to shoulder {tag}")
                check(step[0] < 8, f"Palm snapped {tag} {step[0]:.1f} deg")
                for bone, dist in zip("ewhbt", step[1:]):
                    check(dist < (.15 if bone == "t" else .11), f"Jump in {bone} {tag} {dist:.3f} m")
                steps.append(step)
            for segment in zip(*lengths):
                check(max(segment)-min(segment) < .001, f"Arm stretch or grip drift {key}")
            low = min(value for (k, _), value in ratios.items() if k == name)
            print(key, "peak palm (deg), elbow/wrist/grip/guard/tip (mm), min visible glove",
                  round(max(s[0] for s in steps), 2), *(round(max(s)*1000, 1) for s in list(zip(*steps))[1:]),
                  f"{low:.1%}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    baseline = parser.add_mutually_exclusive_group()
    baseline.add_argument("--control", type=Path, help="Only the arm changed")
    baseline.add_argument("--step-control", type=Path, help="Before the display-only hip correction")
    args = parser.parse_args()
    verify(args.capture, args.control, args.step_control)
