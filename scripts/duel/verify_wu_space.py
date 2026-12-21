#!/usr/bin/env python3
"""Validate the launched forward cut and second combo strike in the live camera."""
import csv
import math
from pathlib import Path
import sys


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        yield from csv.DictReader(f)


def audit(root):
    errors = []
    marks = {}
    for arm in rows(root / "ward.csv"):
        if arm["test"] in ("forward", "combo"):
            marks.setdefault((int(arm["side"]), arm["test"]), []).append(arm)
    count = 0
    for side in (1, -1):
        table = root / f"space_{side}.csv"
        if not table.is_file():
            errors.append((side, "missing display trace"))
            continue
        data = list(rows(table))
        for key, move, hit in (("forward", 5, 14), ("combo", 2, 36)):
            group = side, key
            arm = marks.get(group, [])
            samples = [r for r in data if r["test"] == key]
            if len(samples) != len(arm) or len(samples) <= hit:
                errors.append((group, "missing frames", len(arm), len(samples)))
                continue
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
                previous = stride
                if int(r["move"]) != move and abs(stride) > 1e-5:
                    errors.append((group, t, "stride outside move", r["move"], stride))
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
