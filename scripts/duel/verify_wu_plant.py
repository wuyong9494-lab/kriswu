#!/usr/bin/env python3
"""Measure planted Wu attacks in world space during the attacker's own hit-stop."""
import argparse
import csv
from itertools import groupby
import math
from pathlib import Path


def read(base, file):
    with (base / file).open(newline="", encoding="utf-8-sig") as stream:
        return list(csv.DictReader(stream))


def require(valid, problem):
    if not valid:
        raise ValueError(problem)


def position(row, key):
    return tuple(float(row[key+c]) for c in ("XYZ" if key else "xyz"))


def extent(points):
    """Diameter, not the endpoint difference: detect alternating translations."""
    return 1000*max(math.dist(a, b) for a in points for b in points)


def check(base, require_images=False):
    rows = read(base, "plant.csv")
    require_images = require_images or any(r["shot"] for r in rows)
    seen = set()
    for (side, kind), group in groupby(rows, lambda r: (int(r["side"]), r["test"])):
        samples = list(group)
        key = f"{side:+d} {kind}"
        require((side, kind) not in seen, f"Repeated trace: {key}")
        seen.add((side, kind))
        hit, total, stop, lead, damage, first, last = (
            (10, 80, 6, 0, 268, 6, 22) if kind == "jab" else (22, 104, 11, 2, 439, 17, 38))
        require([int(r["t"]) for r in samples] == list(range(total)), f"{key}: bad timeline")
        hp = [int(r["otherhp"]) for r in samples]
        require([(i, hp[i-1]-hp[i]) for i in range(1, total) if hp[i] != hp[i-1]]
                == [(hit, damage)], f"{key}: contact or damage changed")
        require(len({r["hp"] for r in samples}) == 1, f"{key}: unexpected trade")
        for i, row in enumerate(samples):
            require(all(math.isfinite(float(v)) for k,v in row.items() if k not in ("test","shot")),
                    f"{key}: bad number at {i}")
            if row["shot"]:
                name = f"plant_{kind}_{'R' if side == 1 else 'L'}_{i:03}.jpg"
                require(row["shot"] == name and (base/name).is_file(), f"{key}: missing {name}")
            require(int(row["stop"]) == (hit+stop-i if hit <= i < hit+stop else 0),
                    f"{key}: global stop at {i}")
            require(int(row["frozen"]) == int(hit <= i < hit+stop-lead),
                    f"{key}: personal freeze at {i}")
        if require_images:
            require([i for i,r in enumerate(samples) if r["shot"]] == list(range(first, last+1)),
                    f"{key}: missing sample frame")
        held = samples[hit:hit+stop-lead]
        require(len({s["age"] for s in held}) == 1, f"{key}: animation advanced")
        distances = {name: round(extent([position(s, attr) for s in held]), 3)
                     for name,attr in (("root",""), ("hand","palm"), ("tip","tip"),
                                       ("footL","left"), ("footR","right"),
                                       ("camera","cam"), ("opponent","victim"))}
        for name, limit in (("root", .1), ("footL", 3), ("footR", 3), ("hand", 3), ("tip", 3)):
            require(distances[name] <= limit, f"{key}: {name} moved {distances[name]} mm")
        require(all(-.005 <= float(s["sole"]) <= .012 for s in held), f"{key}: lost ground")
        require(distances["camera"] > 1 and distances["opponent"] > 1,
                f"{key}: camera or opponent response missing")
        print(key, len(held), "held ticks, millimetres", distances)
    require(seen == {(s,t) for s in (1,-1) for t in ("jab","heavy")}, "Incomplete coverage")


def check_cuts(base):
    """Check a common hold interval even in recordings without personal freeze data."""
    rows = read(base, "ward.csv")
    kinds = ("jab", "heavy", "up", "down", "forward", "back", "reply", "combo")
    counts = {(side, kind): 0 for side in (-1, 1) for kind in kinds}
    maxima = {"w": 0., "t": 0.}
    for i, contact in enumerate(rows):
        kind = contact["test"]
        if kind not in kinds or int(contact["damage"]) <= 0:
            continue
        side = int(contact["side"])
        key = f"{side:+d} {kind} at {contact['t']}"
        require((side, kind) in counts, f"Unexpected side for {key}")
        counts[side, kind] += 1
        # Wu may resume moving two ticks earlier than the opponent.
        stop = int(contact["stop"])
        held = rows[i:i+stop-2]
        require(stop >= 4 and len(held) == stop-2, f"{key}: incomplete hold")
        for j, row in enumerate(held):
            require(all(row[k] == contact[k] for k in ("test", "side", "move", "age"))
                    and int(row["t"]) == int(contact["t"])+j and int(row["stop"]) == stop-j,
                    f"{key}: broken hold at offset {j}")
        for joint in maxima:
            # ward.csv stores world-axis offsets from the actor root.
            points = [tuple(float(r["r"+axis])+float(r[joint+axis]) for axis in "xyz")
                      for r in held]
            require(all(math.isfinite(x) for p in points for x in p), f"{key}: invalid {joint}")
            distance = extent(points)
            require(distance <= 5., f"{key}: {joint} moved {distance:.3f} mm")
            maxima[joint] = max(maxima[joint], distance)
    for (side, kind), count in counts.items():
        require(count == (3 if kind == "combo" else 1), f"{side:+d} {kind}: {count} hits")
    print(f"{sum(counts.values())} blade hits, maximum wrist {maxima['w']:.3f} mm, "
          f"tip {maxima['t']:.3f} mm in shared window")


def compare(old, new):
    # CaptureDefense omits the optional full-meter comparison from CaptureCourt.
    for file, fields in (
        ("round_WuYong.csv", "side test t gap move age hp otherhp guard myguard held cooldown bind "
                             "stun face othermove otherage deflects blocks breaks crossings stop energy"),
        ("ward.csv", "side test t move age face damage rx ry rz deflects blocks stop guardHeld guarding")):
        a,b = ([r for r in read(p,file) if r["test"] != "strong"] for p in (old,new))
        require(a and len(a) == len(b), f"{file}: missing control rows")
        for idx, (x,y) in enumerate(zip(a,b)):
            for k in fields.split():
                require(x[k] == y[k], f"{file}: changed {k} on row {idx+2}, {x[k]} -> {y[k]}")
        print(file, len(a), "state samples unchanged")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path, help="previous CaptureCourt or CaptureDefense folder")
    parser.add_argument("--require-images", action="store_true", help="require all CaptureDefense shots")
    args = parser.parse_args()
    check(args.directory, args.require_images)
    check_cuts(args.directory)
    if args.control:
        compare(args.control, args.directory)


if __name__ == "__main__":
    main()
