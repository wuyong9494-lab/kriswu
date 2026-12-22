#!/usr/bin/env python3
"""Check Wu's opening shoulder turn, the two links and a three-tick catch."""
import argparse
import csv
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
else:
    from verify_wu_brace import check, compare, read


# CaptureDefense uses these fixed inputs on both sides. Positions are in
# metres relative to the fighter root, so a camera move or dash cannot pass
# for a smoother shoulder. The samples include the first contact frame.
WINDOWS = (("jab", 0, 10), ("combo", 0, 10), ("combo", 24, 36),
           ("combo", 52, 68), ("tap", 11, 14))


def tracks(base):
    result = {(s, k): [] for s in (-1, 1) for k in ("jab", "combo", "tap")}
    for row in read(base / "ward.csv"):
        key = int(row["side"]), row["test"]
        if key in result:
            check(int(row["t"]) == len(result[key]), f"Discontinuous {key}")
            check(int(row["face"]) == key[0], f"Facing changed {key}")
            result[key].append(row)
    return result


def point(row, bone):
    return tuple(float(row[bone + a]) for a in "xyz")


def excursion(rows, start, end):
    check(len(rows) > end, f"Missing samples through {end}")
    steps = range(max(1, start), end + 1)
    def peak(bone):
        return max(math.dist(point(rows[i-1], bone), point(rows[i], bone)) for i in steps)
    return (*(peak(bone) for bone in ("s", "w", "head", "t")),
            max(float(rows[i]["step"]) for i in steps))


def room(path, side):
    return {int(r["t"]): float(r["stride"]) for r in read(path / f"space_{side}.csv")
            if r["test"] == "combo"}


def check_reference(control, candidate, old_room, new_room):
    check(len(control) == len(candidate), "Timeline length changed")
    fields = "move age start active total face damage guardHeld guarding deflects blocks stop".split()
    for a, b in zip(control, candidate):
        label = f'{b["side"]} {b["test"]} t{b["t"]}'
        for field in fields:
            check(a[field] == b[field], f"{label} changed {field}")
        if int(b["damage"]) or (b["test"] == "tap" and int(b["t"]) == 14):
            # Preserve the absolute contact except for the explicitly tracked
            # lateral room on the third cut. Test the entire grip-to-tip chain,
            # then verify the hilt still precedes the contact in the camera.
            shift = 0.
            if b["test"] == "combo" and int(b["move"]) == 3:
                tick = int(b["t"])
                shift = int(b["side"]) * (old_room[tick] - new_room[tick])
                check(abs(shift) <= .27001, f"Unexpected offset {label}")
            for bone in ("s", "w", "h", "b", "t"):
                x, y, z = point(a, bone)
                distance = math.dist((x + shift, y, z), point(b, bone))
                check(distance < .005, f"{label} contact {bone} moved {distance:.4f} m")


def inspect_grip(base, side):
    samples = read(base / f"entry_grip_{side}.csv")
    check([int(r["t"]) for r in samples] == [4, 27, 54, 56, 58, 60, 68],
          f"Missing visibility probes on side {side}")
    for r in samples:
        count, visible = int(r["total"]), int(r["visible"])
        check(int(r["hands"]) == 1 and 0 <= visible <= count and count > 0,
              f"Invalid hand mask {side} t{r['t']}")
        # A glove can be momentarily hidden on the far side of the torso
        # while turning. Require a readable hand on approach and at impact.
        if int(r["t"]) in (4, 27, 54, 68):
            check(4 * visible >= count, f"Obscured glove {side} t{r['t']} {visible}/{count}")
        print(side, "glove visible at", r["t"], f"{visible / count:.1%}")
    camera = next(r for r in read(base / f"space_{side}.csv")
                  if r["test"] == "combo" and int(r["t"]) == 68)
    x = float(camera["flashX"])
    margin = side * (x - float(camera["gripX"]))
    beyond = side * (float(camera["tipX"]) - x)
    check(0 < x < 640 and margin >= 32 and beyond > 0,
          f"Third cut hilt, flash and tip {side} {margin:.1f} / {beyond:.1f}")
    print(side, "third cut grip to flash, flash to tip (px)", round(margin, 2), round(beyond, 2))


def verify(base, control=None, images=False):
    candidate = tracks(base)
    if control:
        compare(control, base)
        reference = tracks(control)
        for key in candidate:
            check_reference(reference[key], candidate[key], room(control, key[0]), room(base, key[0]))
    metrics = []
    for side in (1, -1):
        inspect_grip(base, side)
        combo = candidate[side, "combo"]
        contacts = [(int(r["t"]), int(r["move"])) for r in combo if int(r["damage"])]
        check(contacts == [(10, 1), (36, 2), (68, 3)], f"{side} combo contacts {contacts}")
        if images:
            for key, span in (("tap", range(6, 36)), ("combo", range(76))):
                for t in span:
                    file = base / f"cut_{side}_{key}_{t:03}.jpg"
                    with file.open("rb") as stream:
                        check(stream.read(2) == b"\xff\xd8", f"Invalid {file}")
                        stream.seek(-2, 2)
                        check(stream.read() == b"\xff\xd9", f"Incomplete {file}")
        for name, start, end in WINDOWS:
            key = side, name
            now = excursion(candidate[key], start, end)
            label = f"{side} {name} {start}-{end}"
            check(all(math.isfinite(v) for v in now), f"Non-finite {label}")
            if name != "tap":
                check(now[0] < .24 and now[1] < .30 and now[3] < .55 and now[4] < 50,
                      f"Opening discontinuity {label} {now}")
            else:
                check(now[0] < .16 and now[2] < .19 and now[4] < 42,
                      f"Guard turn discontinuity {label} {now}")
            if control:
                old = excursion(reference[key], start, end)
                print(label, "previous", *(round(v, 4) for v in old))
            print(label, "current", *(round(v, 4) for v in now))
            metrics.append((side, name, start, end, *now))
    return metrics


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--images", action="store_true")
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    results = verify(args.folder, args.control, args.images)
    if args.csv:
        with args.csv.open("w", newline="") as stream:
            writer = csv.writer(stream)
            writer.writerow("side test start end shoulderM wristM headM tipM upperDeg".split())
            writer.writerows(results)


if __name__ == "__main__":
    main()
