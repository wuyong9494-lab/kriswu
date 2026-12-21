#!/usr/bin/env python3
"""Validate the launched forward cut and second combo strike in the live camera."""
import csv
import math
from pathlib import Path
import sys


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        yield from csv.DictReader(f)


def hand_coverage(path, side, data, errors):
    """Depth samples from both fighters. A positive 2D grip gap can hide a buried hand."""
    expected = {(name, t) for name, ticks in (("forward", (10, 13, 14, 24, 28)),
                                             ("combo", (32, 35, 36, 45, 49))) for t in ticks}
    if not path.is_file():
        errors.append((side, "missing hand coverage"))
        return
    poses = {(r["test"], int(r["t"])): r for r in data}
    for hand in rows(path):
        key = hand["test"], int(hand["t"])
        if key not in expected or key not in poses:
            errors.append((side, key, "unexpected hand capture"))
            continue
        expected.remove(key)
        total, visible, legs, enemy = (int(hand[k]) for k in ("total", "visible", "legs", "opponent"))
        if (int(hand["hands"]) != 1 or total <= 0 or min(visible, legs, enemy) < 0 or
                visible + legs + enemy > total):
            errors.append((side, key, "invalid depth counts"))
            continue
        if not (hand["gripX"] == poses[key]["gripX"] and 0 <= float(hand["gripY"]) <= 360):
            errors.append((side, key, "camera or pose mismatch"))
        if key in (("combo", 45), ("combo", 49)):
            print("WuYong", side, key, f"follow-through glove visible {visible/total:.1%}")
        if key in (("forward", 14), ("combo", 36)):
            print("WuYong", side, key, f"right glove visible {visible/total:.1%}, leg mask {legs/total:.1%}")
            if visible * 4 < total or legs * 4 > total:
                errors.append((side, key, "obscured glove on contact", visible, legs, total))
    if expected:
        errors.append((side, "missing hand samples", sorted(expected)))


def cross_recovery(root, side, arm, errors):
    """The late recoil once unfurled 87 degrees in five active ticks."""
    label = "R" if side > 0 else "L"
    for t in range(30, 58):
        frame = root / f"cross_{label}_{t:03}.jpg"
        if not frame.is_file() or not frame.stat().st_size:
            errors.append((side, t, "missing chain frame"))
    active = [r for r in arm if r["move"] == "2" and 12 <= int(r["age"]) <= 20
              and int(r["stop"]) == 0]
    if [int(r["age"]) for r in active] != list(range(12, 21)):
        errors.append((side, "incomplete second-cut recovery"))
        return
    rolls = [float(r["roll"]) for r in active]
    # Upper-arm axial rotation is relative to the clavicle. Tracking only
    # quaternion step or absolute roll misses abrupt direction changes.
    steps = [abs(b-a) for a, b in zip(rolls, rolls[1:])]
    if not all(delta <= 15 for delta in steps):
        errors.append((side, "rapid arm roll in second cut", max(steps)))
    print(f"WuYong {label} Cross recovery max axial step {max(steps):.2f} deg")


def audit(root):
    errors = []
    marks = {}
    for arm in rows(root / "ward.csv"):
        if arm["test"] in ("forward", "combo"):
            marks.setdefault((int(arm["side"]), arm["test"]), []).append(arm)
    count = 0
    has_gloves = any(root.glob("glove_*.csv"))
    has_chain = any(root.glob("cross_?_???.jpg"))
    for side in (1, -1):
        table = root / f"space_{side}.csv"
        if not table.is_file():
            errors.append((side, "missing display trace"))
            continue
        data = list(rows(table))
        if has_gloves or any(r["test"] == "combo" and float(r["stride"]) > .19 for r in data):
            hand_coverage(root / f"glove_{side}.csv", side, data, errors)
        for key, move, hit in (("forward", 5, 14), ("combo", 2, 36)):
            group = side, key
            arm = marks.get(group, [])
            samples = [r for r in data if r["test"] == key]
            if len(samples) != len(arm) or len(samples) <= hit:
                errors.append((group, "missing frames", len(arm), len(samples)))
                continue
            if key == "combo":
                # The older short recovery returned most of the offset by t49
                # and did not yet write a dedicated frame sequence.
                long_recovery = len(samples) > 49 and float(samples[49]["stride"]) > .20
                if has_chain or long_recovery:
                    cross_recovery(root, side, arm, errors)
            previous = 0.
            peak = 0.
            # Compare the fixed exchange against its authored travel. Earlier
            # captures used a shorter step on Cross and no hand depth test.
            cross_travel = .27 if float(samples[hit]["stride"]) > .19 else .19
            limit = .235 if key == "forward" else cross_travel
            if abs(float(samples[hit]["stride"]) - limit) > .0001:
                errors.append((group, "wrong impact stride", samples[hit]["stride"]))
            for t, (r, bone) in enumerate(zip(samples, arm)):
                if int(r["t"]) != t or any(r[k] != bone[k] for k in ("t", "age", "move", "stop")):
                    errors.append((group, t, "mismatched ticks"))
                stride = float(r["stride"])
                # Limit per-step correction at 60 Hz and allow for decimal rounding.
                if not (-1e-5 <= stride <= limit + .00001 and abs(stride-previous) <= .03501):
                    errors.append((group, t, "stride discontinuity", previous, stride))
                peak = max(peak, abs(stride-previous))
                if int(r["move"]) != move and abs(stride) > 1e-5:
                    # Only the first steps of a chained Finisher can inherit
                    # the residual Cross offset. Never add new travel here.
                    if not (key == "combo" and int(r["move"]) == 3 and int(r["age"]) <= 4
                            and previous > 0 and abs(previous - stride - .035) <= .00001):
                        errors.append((group, t, "stride outside move", r["move"], stride))
                previous = stride
                if not all(0 <= float(r[k]) <= 640 for k in ("gripX", "tipX", "heelX", "headX")):
                    errors.append((group, t, "marker off screen"))
                if not abs(float(r["sole"])) <= .01 or not 0 < float(r["rootGap"]) < math.inf:
                    errors.append((group, t, "invalid grounding or root order"))
            r = samples[hit]
            if int(r["move"]) != move or int(arm[hit]["damage"]) <= 0 or not 0 <= float(r["flashX"]) <= 640:
                errors.append((group, "missed expected hit"))
                continue
            # Horizontal silhouette margins at 640 x 360, not a mesh visibility test.
            margins = [side*(float(r["flashX"])-float(r[k])) for k in ("heelX", "gripX", "headX")]
            if any(x < limit for x, limit in zip(margins, (25, 32, 35))):
                errors.append((group, hit, "crowded contact", margins))
            print("WuYong", side, key, "t", hit, "heel/grip/head px",
                  *(round(x, 1) for x in margins), "max stride step", round(peak, 4))
            count += 1
    if count != 4:
        errors.append(("incomplete spacing audit", count))
    print("space errors", len(errors), errors[:6])
    return bool(errors)


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
