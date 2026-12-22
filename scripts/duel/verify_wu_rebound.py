#!/usr/bin/env python3
"""Check simultaneous contact, a distant whiff and an actual unguarded hit."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import excursion
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import excursion


def data(directory, side):
    def group(name, key):
        return [r for r in read(directory / name) if int(r["side"]) == side and r["test"] == key]
    return group("ward.csv", "cross"), group("round_WuYong.csv", "cross"), group("round_WuYong.csv", "open")


def verify(directory, control=None, images=False):
    if control:
        compare(control, directory)
    errors = []
    for side in (1, -1):
        rig, story, hit = data(directory, side)
        check(len(rig) == len(story) == 216, "Expected six 36-tick distances")
        check(len(hit) == 36 and int(hit[14]["hp"]) < int(hit[13]["hp"]) and
              hit[14]["source"].startswith("hit"), f"Missing body hit {side}")
        if control:
            before, events, opened = data(control, side)
            check(len(opened) == len(hit) and all(a["source"] == b["source"] for a, b in zip(opened, hit)),
                  f"Unguarded hit clip changed {side}")
        for index, gap in enumerate((1.30, 1.05, 1.55, 1.80, 2.05, 4.0)):
            span = slice(36*index, 36*(index+1))
            samples, actions = rig[span], story[span]
            near = gap < 4
            label = f"{side:+} {gap:.2f}m"
            for i, (r, a) in enumerate(zip(samples, actions)):
                check(int(r["t"]) == int(a["t"]) == i and float(a["gap"]) == gap, f"Timeline {label}")
                check(int(r["face"]) == side and int(a["crossings"]) == int(near and i >= 14),
                      f"Wrong contact {label} t{i}")
                check(a["hp"] == actions[0]["hp"] and a["otherhp"] == actions[0]["otherhp"],
                      f"Clash damaged fighter {label}")
                check(0 <= float(r["bindError"]) <= .005 and
                      min(float(r[c]) for c in ("guardX", "tipX", "tipY")) > 0,
                      f"Blade {label} t{i}")
                if near and 14 <= i < 23:
                    if a["source"] != "idle" or int(r["guarding"]):
                        errors.append(f"Unexpected {a['source']} {label} t{i}")
                if control and (not near or i < 14):
                    old = before[36*index+i]
                    # Compare clip identity and discrete fields exactly. CSV
                    # samples of Unity rotations vary a few thousandths of a
                    # degree even when the same exchange is run unchanged.
                    for k, value in r.items():
                        if k in ("roll", "foreRoll", "flex", "wrist", "step"):
                            same = abs(float(value)-float(old[k])) <= .01
                        elif k in ("test", "shot", "side", "t", "face", "move", "age", "stop"):
                            same = value == old[k]
                        else:
                            same = abs(float(value)-float(old[k])) <= .001
                        check(same, f"Unrelated motion changed {label} t{i} {k}")
                    check(a["source"] == events[36*index+i]["source"], f"Unrelated clip {label} t{i}")
            if not near:
                continue
            values = excursion(samples, 13, 35)
            print(label, "peak shoulder/wrist/head/tip/arm", *(round(x, 4) for x in values))
            if not all(math.isfinite(v) and v < limit for v, limit in zip(values, (.30, .32, .30, .86, 52))):
                errors.append(f"Rebound spike {label}")
            if images and index == 0:
                direction = "R" if side == 1 else "L"
                for t in range(12, 33):
                    shot = directory / f"rebound_{direction}_{t:03}.jpg"
                    check(shot.is_file() and shot.stat().st_size > 0, f"Missing {shot}")
    check(not errors, f"{len(errors)} issues {errors[:4]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--images", action="store_true")
    args = parser.parse_args()
    verify(args.directory, args.control, args.images)
