#!/usr/bin/env python3
"""Verify six grounded Wu recoveries and the first input after a forward kick."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import point
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import point


FIRST_IDLE = dict(kickF=64, kick=42, kickU=50, forward=60, back=59, down=61)
JOINTS = ("s", "e", "w", "h", "b", "t")


def traces(directory):
    by_key = {(side, name): [] for side in (1, -1) for name in FIRST_IDLE}
    for row in read(directory / "ward.csv"):
        key = int(row["side"]), row["test"]
        if key in by_key:
            by_key[key].append(row)
    return by_key


def peak(rows, end):
    pairs = list(zip(rows[end-1:], rows[end:]))
    return (max(float(r["step"]) for _, r in pairs),
            *(max(math.dist(point(p, k), point(r, k)) for p, r in pairs) for k in JOINTS))


def verify_inputs(path):
    rows = read(path / "release_input.csv")
    for side in (1, -1):
        for action in ("guard", "walk", "attack"):
            track = {int(r["t"]): r for r in rows if int(r["side"]) == side and r["input"] == action}
            label = f"{side:+} {action}"
            check(list(track) == list(range(63, 82)), f"Missing transitions {label}")
            check(track[63]["move"] == "KickForward" and track[64]["move"] == "None" and
                  track[65]["move"] == "None", f"Wrong lead-in {label}")
            for i, r in track.items():
                check(int(r["face"]) == side and 0 <= float(r["bindError"]) <= .005, f"Binding {label} t{i}")
                check(all(float(r[k]) > 0 for k in ("baseX", "tipX", "tipY")), f"Sword {label} t{i}")
                if action == "guard" and 66 <= i < 76:
                    check(int(r["guard"]) == 1 and r["clip"] == "guard", f"Late guard {label} t{i}")
                    if i >= 69:
                        check(float(r["rise"]) >= math.cos(math.radians(25)), f"Low guard {label} t{i}")
            if action == "attack":
                check(track[66]["move"] == "Jab" and track[66]["age"] == "0", f"Late attack {label}")
            if action == "walk":
                check(track[66]["clip"] == "walk", f"Late step {label}")
    check(len(rows) == 114, "Unexpected or duplicate interrupt samples")


def verify(path, control=None, images=False):
    data = traces(path)
    if control:
        compare(control, path)
        old = traces(control)
    errors = []
    for (side, name), rows in data.items():
        end = FIRST_IDLE[name]
        label = f"{side:+} {name}"
        check([int(r["t"]) for r in rows] == list(range(80)), f"Missing samples {label}")
        check(all((int(r["move"]) != 0) == (i < end) for i, r in enumerate(rows)), f"Timing {label}")
        for i, r in enumerate(rows):
            check(int(r["face"]) == side and 0 <= float(r["bindError"]) <= .005, f"Binding {label} t{i}")
            check(all(float(r[k]) > 0 for k in ("tipX", "guardX", "tipY")), f"Blade {label} t{i}")
            if i >= end:
                check(float(r["bladeUp"]) > 0 and 19 <= float(r["flex"]) <= 100 and
                      0 <= float(r["wrist"]) <= 32, f"Recovery pose {label} t{i}")
            if images and end-4 <= i < end+12:
                direction = "R" if side == 1 else "L"
                frame = path / f"return_{direction}_{name}_{i:03}.jpg"
                check(frame.is_file() and frame.stat().st_size > 0, f"Missing {frame}")
        if control:
            baseline = old[side, name]
            check(len(baseline) == len(rows), f"Baseline length {label}")
            for i, (a, b) in enumerate(zip(baseline, rows)):
                if end <= i < end+8:
                    continue
                for k in JOINTS:
                    check(math.dist(point(a, k), point(b, k)) <= .001, f"Outside release {label} t{i} {k}")
            print(label, "previous", *(round(v, 4) for v in peak(baseline, end)))
        maxima = peak(rows, end)
        print(label, "current ", *(round(v, 4) for v in maxima))
        if not all(0 <= x <= limit for x, limit in zip(maxima, (42, .21, .21, .21, .23, .25, .36))):
            errors.append(label)
    check(not errors, f"Release spikes {errors}")
    verify_inputs(path)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--images", action="store_true")
    args = parser.parse_args()
    verify(args.directory, args.control, args.images)
