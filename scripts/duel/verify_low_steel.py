#!/usr/bin/env python3
"""Compare the paired 640x360 Unity renders from [low-steel] [steel-fit].

Requires NumPy and Pillow. Only screen samples changed by the shader are
measured. This checks local contrast, not visibility of the entire weapon.
"""
import argparse
import csv
from pathlib import Path
from statistics import median

import numpy as np
from PIL import Image

SHOTS = {
    "combo": (30, 34, 36, 44, 45),
    "forward": (8, 14, 24, 28),
    "last": (34, 37, 46, 48, 50, 54, 60, 65),
    "deflect": (14,),
    "block": (14,),
}


def measure(root, row):
    """Compare the same affected blade pixels against their original surround."""
    name = "{action}_{side}_{t:03d}.png".format(**row)
    before, after = [
        np.asarray(Image.open(root / (s + "_" + name)).convert("RGB"), dtype=np.float32)
        for s in ("base", "lit")
    ]
    if before.shape != (360, 640, 3) or after.shape != before.shape:
        raise ValueError("Unexpected dimensions for " + name)

    def project(axis):
        return np.array([float(row[axis+"x"]) * 640, (1 - float(row[axis+"y"])) * 360])

    base, tip = project("b"), project("t")
    span = np.linalg.norm(tip - base)
    if not 10 < span < 600:
        raise ValueError("Blade projection missing in " + name)
    along = (tip - base) / span
    normal = np.array([-along[1], along[0]])
    luma = np.stack((before, after)) @ np.array([.2126, .7152, .0722], dtype=np.float32)
    yy, xx = np.nonzero(np.max(np.abs(after - before), axis=2) >= 5)
    offsets = np.column_stack([xx + .5, yy + .5]) - base
    distance, height = offsets @ along, offsets @ normal
    # Guard-tip is a chord. Allow for curvature, the taper, and subpixel edges.
    tube = (distance > -6) & (distance < span + 6) & (np.abs(height) < .13 * span + 5)
    core = tube & (distance > .12 * span) & (distance < .96 * span)
    bins = np.rint(distance).astype(int)
    dark = []
    for index in np.unique(bins[core]):
        subset = core & (bins == index)
        mid = median(height[subset])
        samples = base + along * index + normal * (mid + np.array([-11,-10,-9,9,10,11])[:,None])
        u, v = np.floor(samples).astype(int).T
        if min(u) < 0 or min(v) < 0 or max(u) >= 640 or max(v) >= 360:
            continue
        # Reject bright or high-variation strips (sky, sparks, other weapons)
        # using only the control frame. Values are in 8-bit sRGB luma units.
        bg = luma[0, v, u].reshape(2, 3)
        if np.max(np.median(bg, axis=1)) > 82 or np.max(np.ptp(bg, axis=1)) > 36:
            continue
        metal = np.median(luma[:, yy[subset], xx[subset]], axis=1)
        dark.append(np.abs(metal - np.median(bg)))
    a, b = np.median(dark, axis=0) if dark else (None, None)
    # A guard impact can advance unrelated screen distortion between renders.
    # Keep these diagnostic frames in the report, outside the contrast score.
    action = row["action"]
    if action in ("block", "deflect"):
        group = "impact"
    elif row["t"] == SHOTS[action][0]:
        group = "lift"
    else:
        group = "stroke" if len(dark) >= 30 else "sparse"
    return dict(name=name, action=action, side=int(row["side"]), group=group,
                changed=int(tube.sum()), outside=int((~tube).sum()), dark=len(dark),
                old=round(float(a), 1) if a is not None else None,
                new=round(float(b), 1) if b is not None else None,
                clipped=int(np.sum((luma[0, yy, xx] < 248) & (luma[1, yy, xx] >= 248))))


def report(root):
    expected = {(action, side, tick) for action, ticks in SHOTS.items()
                for side in (-1, 1) for tick in ticks}
    output = []
    with (root / "steel_light.csv").open() as stream:
        for row in csv.DictReader(stream):
            row["t"] = int(row["t"])
            key = row["action"], int(row["side"]), row["t"]
            if key not in expected:
                raise ValueError("Unexpected sample " + str(key))
            expected.remove(key)
            output.append(measure(root, row))
    if expected:
        raise ValueError("Missing steel pairs " + str(sorted(expected)))
    return output


def verify(result):
    for r in result:
        if r["group"] == "impact":
            continue
        if r["outside"] > 12 or r["clipped"] > 3:
            raise ValueError(f"Check off-blade changes or clipped steel in {r['name']}")
        if r["group"] == "lift" and r["action"] == "forward" and r["changed"] > 8:
            raise ValueError(f"Low bounce visible in the high lift {r['name']}")
    for action in ("combo", "forward", "last"):
        for side in (1, -1):
            good = [r for r in result if (r["action"], r["side"], r["group"]) ==
                    (action, side, "stroke")]
            if len(good) < 2 or median(r["new"] - r["old"] for r in good) < 5:
                raise ValueError(f"Insufficient dark lane contrast for {action} {side}")
    selected = [r for r in result if r["group"] == "stroke"]
    print(len(result), "pairs,", len(selected), "dark stroke samples, median contrast",
          median(r["old"] for r in selected), "to", median(r["new"] for r in selected))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    result = report(args.capture)
    if args.csv:
        with args.csv.open("w", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=result[0])
            writer.writeheader()
            writer.writerows(result)
    verify(result)
