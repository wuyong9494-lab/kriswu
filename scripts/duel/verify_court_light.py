#!/usr/bin/env python3
"""Audit CaptureLook's frozen-frame pairs with Pillow. Do not use contact as a blade mask."""
import argparse
import csv
import math
from pathlib import Path
from statistics import median

from PIL import Image, ImageChops


def read(base, filename):
    with (base / filename).open(encoding="utf-8-sig", newline="") as src:
        return list(csv.DictReader(src))


def projections(base, finish=False):
    expected = {f"look_{stage}_{side}_{pose}.png": (stage, str(side), width)
                for stage, width in (("BambooShrine", 1560), ("Sanctuary", 1280))
                for side, pose in ((1, "stance"), (-1, "stance"), (1, "guard"),
                                   (-1, "guard"), (1, "contact"))}
    if finish:
        for stage,width in (("Sanctuary",1280),("BambooShrine",1560)):
            expected[f"look_{stage}_-1_contact.png"] = (stage,"-1",width)
        for side in ("1","-1"):
            for pose in ("meet","deflect"):
                expected[f"look_Sanctuary_{side}_{pose}.png"] = ("Sanctuary",side,1280)
    frames = {}
    for row in read(base, "framing.csv"):
        name = row["shot"]
        if name not in expected:
            continue
        actual = row["stage"], row["side"], int(row["width"])
        if (name in frames or actual != expected[name] or row["hero"] != "WuYong"
                or int(row["height"]) != 720):
            raise ValueError(f"Unexpected framing: {name}")
        frames[name] = {}
    if frames.keys() != expected.keys():
        raise ValueError(f"Missing framing: {sorted(expected.keys() - frames.keys())}")
    for row in read(base, "blade_view.csv"):
        name, index = row["shot"], int(row["section"])
        if name not in frames or index not in range(6) or index in frames[name]:
            raise ValueError(f"Unexpected section: {name} {index}")
        x, y, dx, dy = (float(row[f]) for f in ("x", "y", "offsetX", "offsetY"))
        if not (0 < x < 1 and 0 < y < 1 and 0 < math.hypot(dx, dy) < .1):
            raise ValueError(f"Bad projection: {name} {index}")
        w = expected[name][2]
        frames[name][index] = (x*w, (1-y)*720, dx*w, -dy*720)
    for name, sections in frames.items():
        if len(sections) != 6:
            raise ValueError(f"Incomplete blade: {name}")
        yield name, (expected[name][2], 720), [sections[i] for i in range(6)]


def sample(pixels, size, section, tangent, radius):
    # Work in display code values, not linear light. Select pixel centres
    # geometrically, independent of the brightness we are trying to measure.
    x, y = section[:2]
    u, v = tangent
    inner, left, right = [], [], []
    bound = math.ceil(radius + 13)
    for j in range(int(y)-bound, int(y)+bound+1):
        for i in range(int(x)-bound, int(x)+bound+1):
            a, b = i+.5-x, j+.5-y
            if abs(a*u+b*v) > 3:
                continue
            across = b*u-a*v
            if abs(across) <= .9*radius:
                region = inner
            elif 4 <= abs(across)-radius <= 10:
                region = left if across < 0 else right
            else:
                continue
            if not (0 <= i < size[0] and 0 <= j < size[1]):
                raise ValueError("Sample window outside frame")
            r, g, blue = pixels[i, j]
            region.append(.2126*r + .7152*g + .0722*blue)
    center = median(inner)
    edge = median([abs(center - median(side)) for side in (left, right)])
    inner.sort()
    return center, edge, inner[round(.9*(len(inner)-1))] - inner[round(.1*(len(inner)-1))]


def audit(base, finish=False):
    for name, size, line in projections(base, finish):
        with Image.open(base / ("before_"+name)) as a, Image.open(base / name) as b:
            if any(im.size != size or im.format != "PNG" or im.mode != "RGB" for im in (a, b)):
                raise ValueError(f"Expected two RGB PNGs of size {size}: {name}")
            if not ImageChops.difference(a, b).getbbox():
                raise ValueError(f"No lighting change: {name}")
            if name.endswith("_contact.png"):
                continue
            kept = 0
            for i, section in enumerate(line):
                prev, nxt = line[max(i-1, 0)], line[min(i+1, len(line)-1)]
                length = math.dist(prev[:2], nxt[:2])
                if length < 1:
                    raise ValueError(f"Degenerate centreline: {name} {i}")
                u, v = (nxt[0]-prev[0])/length, (nxt[1]-prev[1])/length
                radius = abs(section[3]*u-section[2]*v)
                if radius < 2:
                    continue
                kept += 1
                old, new = (sample(im.load(), size, section, (u, v), radius) for im in (a, b))
                yield (name, i, round(radius, 3), *(round(n, 2) for pair in zip(old, new) for n in pair))
            if not kept:
                raise ValueError(f"Blade too foreshortened to measure: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--strict", action="store_true",
                        help="Fail on large losses in local separation or blade detail")
    parser.add_argument("--finish", action="store_true",
                        help="Inspect blade finish with both contacts and close deflections")
    args = parser.parse_args()
    results = list(audit(args.folder, args.finish))
    if args.csv:
        with args.csv.open("w", newline="", encoding="utf-8") as dst:
            out = csv.writer(dst)
            out.writerow("shot,section,radius,oldY,newY,oldSurroundDelta,newSurroundDelta,oldRange,newRange".split(","))
            out.writerows(results)
    pairs = 16 if args.finish else 10
    print(f"{pairs} render pairs, {pairs*6} projections. Sampled {len(results)}/{72 if args.finish else 48} non-contact sections.")
    print("Medians in display code values (0-255). Surround delta is unsigned.")
    regressions = []
    for name in [*dict.fromkeys(row[0] for row in results), "ALL"]:
        group = [r for r in results if name == "ALL" or name == r[0]]
        values = [median(col) for col in list(zip(*group))[3:]]
        if name != "ALL":
            if len(group) < 4:
                regressions.append(f"{name}: fewer than four usable sections")
            if values[3] < .75*values[2]:
                regressions.append(f"{name}: lost over 25% of separation from surroundings")
            if values[5] < .60*values[4]:
                regressions.append(f"{name}: lost over 40% of blade tonal range")
        print(f"{name:<36} Y {values[0]:5.1f}->{values[1]:5.1f}  surround {values[2]:5.1f}->{values[3]:5.1f}"
              f"  range {values[4]:5.1f}->{values[5]:5.1f}")
    if args.strict and regressions:
        raise SystemExit("\n".join(regressions))


if __name__ == "__main__":
    main()
