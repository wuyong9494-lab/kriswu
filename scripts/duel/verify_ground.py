#!/usr/bin/env python3
"""Check the ground contact trace recorded by CaptureLook."""
import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path


ACTORS = {"Sanctuary": "WuYong", "BambooShrine": "WuYong",
          "CrimsonCliff": "XuXiao", "FrostBridge": "SunDeng"}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def trace(directory):
    with (directory / "ground.csv").open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def verify(directory, stages):
    jumps = defaultdict(list)
    jump_shots = defaultdict(set)
    poses = set()
    images = set()
    rows = trace(directory)
    for row in rows:
        stage, hero, side = row["stage"], row["hero"], int(row["side"])
        tick, action, shot = int(row["tick"]), row["action"], row["shot"]
        key = stage, side, action, tick
        check(side in (-1, 1) and stage in stages, f"Unexpected stage or side {key}")
        check(ACTORS.get(stage) == hero, f"Wrong lead fighter {key}")
        v = {k: float(n) for k, n in row.items() if k not in ("hero", "stage", "shot", "action")}
        check(all(map(math.isfinite, v.values())), f"Nonfinite value {key}")
        check(.9 <= v["width"] <= 2.3 and .96 <= v["depth"] <= 1.21,
              f"Unexpected torso patch extent {key}")
        check(0 < v["opacity"] <= .461, f"Body density out of range {key}")
        support = 0.
        for limb, marker in (("left", "soleL"), ("right", "soleR")):
            check(0 <= v[limb+"Error"] <= .001, f"{limb} displaced patch {key}")
            contact = 1-min(1., max(0., (v[marker]-.008)/(.46-.008)))
            support = max(support, contact*contact)
            check(abs(v[limb+"Opacity"]-.82*contact*contact) <= .0011,
                  f"{limb} density does not follow sole height {key}")
        expected = (.34+.12*support)/(1+1.8*max(0., v["rootY"])**2)
        check(abs(expected-v["opacity"]) <= .0011, f"Body density does not follow lift {key}")
        if shot:
            check(shot not in images and Path(shot).name == shot, f"Bad comparison name {shot}")
            for prefix in ("", "old_ground_"):
                path = directory / (prefix+shot)
                check(path.is_file() and path.stat().st_size > 0, f"Missing image {path}")
            images.add(shot)
        if action == "jump":
            jumps[stage, side].append(v)
            if shot:
                jump_shots[stage, side].add(tick)
        else:
            check(action in ("guard", "stance") or (action == "rise" and hero == "WuYong"),
                  f"Unexpected pose {key}")
            check(tick == -1, f"Unexpected pose tick {key}")
            check((stage, side, action) not in poses, f"Duplicate pose {key}")
            check(bool(shot) == (side == 1), f"Missing pose comparison {key}")
            poses.add((stage, side, action))

    check(set(jumps) == {(s,d) for s in stages for d in (1,-1)}, "Missing jump sequence")
    for (stage, side), samples in jumps.items():
        case = f"{stage} {side:+d}"
        for action in ("guard", "stance"):
            check((stage, side, action) in poses, f"Missing {case} {action}")
        if ACTORS[stage] == "WuYong":
            check((stage, side, "rise") in poses, f"Missing kick on {case}")
        check([v["tick"] for v in samples] == list(range(80)), f"Bad timeline {case}")
        peak = max(samples, key=lambda v: v["rootY"])
        check(samples[0]["rootY"] <= .01 and peak["rootY"] > .35 and samples[-1]["rootY"] <= .01,
              f"Missing takeoff or landing {case}")
        check(peak["opacity"] < samples[0]["opacity"] and peak["opacity"] < samples[-1]["opacity"],
              f"Constant density in flight {case}")
        check(peak["leftOpacity"] < .002 and peak["rightOpacity"] < .002, f"Floating shoe mark {case}")
        takeoff = next(i for i, v in enumerate(samples) if v["rootY"] > .35)
        landing = next(i for i in range(takeoff+1, len(samples)) if samples[i]["rootY"] <= .01)
        required = {2, 7, 18, landing} if ACTORS[stage] == "WuYong" and side == 1 else set()
        check(jump_shots[stage, side] == required, f"Wrong jump comparisons {case}")
        print(case, "apex (m)", round(peak["rootY"],3), "body alpha",
              *[round(v["opacity"],3) for v in (samples[0], peak, samples[-1])])
    print(len(rows), "ground samples,", len(images), "paired images")


def measure(directory, output):
    """Optional rendering check. Environment shaders can keep animating between draws."""
    from PIL import Image, ImageChops, ImageStat

    def changed(diff):
        return sum(diff.histogram()[4:])

    def mean_luma(image, center):
        # Encoded-value proxy, not linear scene luminance or material opacity.
        r, g, b = ImageStat.Stat(image.crop(center)).mean
        return round(.2126*r + .7152*g + .0722*b, 2)

    records = []
    for row in trace(directory):
        name = row["shot"]
        if not name:
            continue
        with Image.open(directory / ("old_ground_"+name)) as a, Image.open(directory / name) as b:
            check(a.size == b.size and a.mode == b.mode == "RGB", f"Different image layouts {name}")
            w, h = a.size
            x, y = round(float(row["bodyU"])*w), round((1-float(row["bodyV"]))*h)
            check(20 <= x < w-20 and 4 <= y < h-4, f"Offscreen contact sample {name}")
            center = (x-20, y-4, x+21, y+5)
            old, new = mean_luma(a, center), mean_luma(b, center)
            # Check frozen stances, where the boots straddle the middle of the patch.
            # Airborne and kicking poses can have different centres in the two views.
            if row["action"] == "stance":
                check(new > old+3, f"No visible relief between boots {name}")
            r, g, blue = ImageChops.difference(a, b).split()
            diff = ImageChops.lighter(ImageChops.lighter(r, g), blue)
            high = changed(diff.crop((0, 0, w, max(0, y-110))))
            records.append((name, w, h, x, y, changed(diff), high, old, new))
    with output.open("w", encoding="utf-8", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(("shot", "width", "height", "x", "y", "px", "high", "oldLuma", "newLuma"))
        writer.writerows(records)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--stage", action="append", choices=ACTORS, help="stage(s) from a filtered capture")
    parser.add_argument("--pixels", type=Path, metavar="CSV", help="measure rendered pairs with Pillow")
    args = parser.parse_args()
    verify(args.directory, set(args.stage or ACTORS))
    if args.pixels:
        measure(args.directory, args.pixels)
