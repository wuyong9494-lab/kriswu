#!/usr/bin/env python3
"""Check the projected motion of a stationary Wu blade on ordinary hits."""
import argparse
import csv
import math
from pathlib import Path

from verify_wu_plant import read, require


# Fixed 60 Hz CaptureDefense inputs. Reply and guard use their own camera cues.
CONTACTS = {"jab": (10,), "heavy": (22,), "up": (15,), "down": (16,),
            "forward": (14,), "back": (16,), "combo": (10, 36, 68)}


def measure(rows):
    results = {}
    for i, hit in enumerate(rows):
        kind = hit["test"]
        if kind not in CONTACTS or int(hit["damage"]) <= 0:
            continue
        side, tick, stop = (int(hit[k]) for k in ("side", "t", "stop"))
        key = side, kind, tick
        require(key not in results, f"{key} repeated contact")
        # Same interval as verify_wu_plant.check_cuts. The attacker can thaw
        # two ticks before the defender and the free blade will then move.
        held = rows[i:i+stop-2]
        require(stop >= 6 and len(held) == stop-2, f"{key} incomplete window")
        for j, row in enumerate(held):
            require(all(row[k] == hit[k] for k in ("side", "test", "move", "age")) and
                    int(row["t"]) == tick+j and int(row["stop"]) == stop-j,
                    f"{key} discontinuous window")
            require(all(0 <= float(row[k]) <= 1 for k in ("viewTipX", "viewTipY", "viewRootY"))
                    and 25 <= float(row["fov"]) <= 44, f"{key} invalid projection")

        def steps(name, scale=1):
            values = [float(r[name]) * scale for r in held]
            return [b-a for a,b in zip(values,values[1:])]

        # Report in equivalent 640 x 360 pixels, irrespective of render size.
        tip = [math.hypot(x,y) for x,y in zip(steps("viewTipX", 640), steps("viewTipY", 360))]
        results[key] = dict(side=side, move=kind, tick=tick, steps=len(held),
                            tipMax=max(tip), tipPath=sum(tip),
                            rootYMax=max(map(abs, steps("viewRootY", 360))),
                            fovMax=max(map(abs, steps("fov"))),
                            zoom=float(hit["fov"])-min(float(r["fov"]) for r in held))
    expected = {(side, k, t) for side in (-1,1) for k, times in CONTACTS.items() for t in times}
    require(set(results) == expected, f"Unexpected or missing contacts {set(results)^expected}")
    return results


def validate(results):
    for k, row in results.items():
        heavy = row["move"] == "heavy" or (row["move"] == "combo" and row["tick"] == 68)
        require((.4 if heavy else .18) <= row["zoom"] <= (.72 if heavy else .37),
                f"{k} lost or excessive lens response {row['zoom']:.3f} degrees")
        for name, limit in (("fovMax", .65), ("rootYMax", 3.), ("tipMax", 5.)):
            require(row[name] <= limit, f"{k} {name} {row[name]:.3f} exceeds {limit}")


def compare(old, new):
    # Only compare like-for-like capture modes. Lens and tracking of non-cut
    # exchanges (block, parry, kicks, reply, etc.) should remain identical.
    require(len(old) == len(new), "Control must have matching traces")
    count = 0
    for a,b in zip(old, new):
        require(all(a[k] == b[k] for k in ("side", "test", "t", "move", "age", "stop", "damage")),
                f"Control diverged at {b['test']} {b['t']}")
        if b["test"] not in CONTACTS:
            require(all(a[k] == b[k] for k in ("camZ", "fov")), f"Camera changed in {b['test']}")
            count += 1
    require(count > 0, "No other camera cases")
    print(count, "other steps with matching lens and depth")
    before, after = measure(old), measure(new)
    for k, row in after.items():
        print(*k, "max projected tip step", round(before[k]["tipMax"], 3), "->", round(row["tipMax"], 3))
    return before


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    new = read(args.directory, "ward.csv")
    results = measure(new)
    groups = []
    if args.control:
        groups.append(("before", compare(read(args.control, "ward.csv"), new)))
    groups.append(("after", results))
    if args.csv:
        with args.csv.open("w", encoding="utf8", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=["version", *next(iter(results.values()))])
            writer.writeheader()
            for version, records in groups:
                for row in records.values():
                    writer.writerow(dict(version=version, **{k:round(v, 5) if isinstance(v,float) else v
                                                             for k,v in row.items()}))
    validate(results)
    print(len(results), "verified contacts")
    for key in ("tipMax", "rootYMax", "fovMax"):
        print(key, round(max(r[key] for r in results.values()), 3))


if __name__ == "__main__":
    main()
