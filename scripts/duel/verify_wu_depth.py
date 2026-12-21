#!/usr/bin/env python3
"""Recompute separation from skin markers and the struck capsule for both facings."""
import csv
import math
from pathlib import Path
import sys


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        yield from csv.DictReader(f)


def point(row, prefix, axes="xyz"):
    xyz = tuple(float(row[prefix + k]) for k in axes)
    if not all(math.isfinite(x) for x in xyz):
        raise ValueError(f"invalid {prefix} marker")
    return xyz


def distance(a, b, c, d):
    """Minimize point-to-axis distance along the blade, independent of Unity's solver."""
    cd = tuple(y - x for x, y in zip(c, d))
    den = sum(v * v for v in cd)
    if den < 1e-10:
        raise ValueError("empty struck capsule axis")

    def at(t):
        p = tuple(x + t * (y-x) for x, y in zip(a, b))
        u = sum((x-y)*v for x, y, v in zip(p, c, cd)) / den
        u = min(1., max(0., u))
        return math.dist(p, tuple(y + u*v for y, v in zip(c, cd)))

    lo, hi = 0., 1.
    for _ in range(45):
        delta = (hi-lo)/3
        if at(lo + delta) < at(hi - delta):
            hi -= delta
        else:
            lo += delta
    return at((lo+hi)/2)


def audit(root):
    marks = {}
    for r in rows(root / "ward.csv"):
        if int(r["damage"]) <= 0 or r["test"].startswith("kick"):
            continue
        key = int(r["side"]), r["test"], int(r["t"])
        if key in marks:
            raise ValueError(f"duplicate arm sample {key}")
        marks[key] = r
    problems, samples = [], []
    for side in [1, -1]:
        for hit in rows(root / f"fx_WuYong_{side}.csv"):
            if hit["kind"] not in {"Cut", "Reply"} or hit["key"] == "open" or float(hit["bladePx"]) < 0:
                continue
            key = side, hit["key"], int(hit["tick"])
            arm = marks.pop(key, None)
            if not arm:
                problems.append((key, "missing damage or duplicate contact"))
                continue
            pos = point(arm, "r")
            # ward stores a mesh tip, not the transform used by SampleDisplayBlade.
            base, tip = [tuple(a+b for a, b in zip(pos, point(arm, p))) for p in ("b", "t")]
            axis = distance(base, tip, point(hit, "zoneA", "XYZ"), point(hit, "zoneB", "XYZ"))
            radius = float(hit["zoneRadius"])
            discrepancy = abs(axis - float(hit["axisDistance"]))
            if not (discrepancy <= float(arm["bindError"]) + .00002 and discrepancy <= .005):
                problems.append((key, "marker vs Unity measurement", discrepancy))
            if not (0 < radius < 1 and axis <= radius and float(hit["axisDistance"]) <= radius):
                problems.append((key, "separated", axis, radius))
            if not (0 <= float(hit["bladePx"]) <= 4 and float(arm["edgeDot"]) > 0 and float(arm["travel"]) > .001):
                problems.append((key, "glint, edge or speed"))
            samples.append((*key, axis, radius, discrepancy))
    if marks or len(samples) != 20:
        problems.append(("incomplete cuts", len(samples), sorted(marks)))
    if samples:
        print("WuYong depth", len(samples), "contacts, max solver difference",
              round(1000*max(r[-1] for r in samples), 3), "mm")
    print("depth errors", len(problems), problems[:12])
    return bool(problems)


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
