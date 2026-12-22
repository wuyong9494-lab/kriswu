#!/usr/bin/env python3
"""Check the grounded lead-in using CaptureDefense's post-solve display rig."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import point
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import point


# First active age in the fixed input record. A forward kick hits twice.
STARTS = dict(heavy=22, forward=14, down=16, kickF=16, kickB=12, kickD=13)


def tracks(path):
    data = {(side, key): [] for side in (1, -1) for key in STARTS}
    for r in read(path / "ward.csv"):
        k = int(r["side"]), r["test"]
        if k not in data:
            continue
        check(int(r["t"]) == len(data[k]) and int(r["face"]) == k[0], f"Trace gap or turn {k}")
        data[k].append(r)
    return data


def scan(rows, end):
    timeline = rows[:end+1]
    check([int(r["age"]) for r in timeline] == list(range(end+1)), "Interrupted start")
    def travel(key):
        return max(math.dist(point(a, key), point(b, key))
                   for a, b in zip(timeline, timeline[1:]))
    return (max(float(x["step"]) for x in timeline),
            *(travel(k) for k in ("s", "e", "w", "h", "t", "head")))


def verify_recovery(path, images):
    """Isolate the rear-step pivot and the inactive part of the low sweep."""
    data = read(path / "ward.csv")
    for side in (1, -1):
        direction = "R" if side > 0 else "L"
        for key, start, end, tip_limit, step_limit in (("retreat", 0, 12, .38, 26),
                                                       ("kickD", 26, 46, .59, 25)):
            tag = f"{direction} {key}"
            rows = [r for r in data if r["test"] == key and int(r["side"]) == side]
            check([int(r["t"]) for r in rows] == list(range(80)), f"Trace gap {tag}")
            sweep = key == "kickD"
            if sweep:
                check([(r["t"], r["damage"]) for r in rows if int(r["damage"])] == [("13", "250")],
                      f"Changed sweep contact {tag}")
            else:
                check(not any(int(r["damage"]) for r in rows), f"Damaging retreat {tag}")
            track = rows[start:end+1]
            for r in track:
                t = int(r["t"])
                check(int(r["face"]) == side and int(r["move"]) == (12 if sweep else 20) and
                      int(r["age"]) == (t-7 if sweep else t), f"Phase or direction {tag} t{t}")
                check(0 < float(r["viewTipX"]) < 1 and 0 < float(r["viewTipY"]) < 1 and
                      0 <= float(r["bindError"]) < .005, f"Blade left frame or hand {tag} t{t}")
                if images:
                    shot = path / f"return_{direction}_{key}_{t:03}.jpg"
                    check(shot.is_file() and shot.stat().st_size > 0, f"Missing {shot}")
            def peak(part):
                return max(math.dist(point(a, part), point(b, part)) for a, b in zip(track, track[1:]))
            tip, wrist = peak("t"), peak("w")
            step = max(float(r["step"]) for r in track)
            print(tag, "peak point / wrist / arm", round(tip, 4), round(wrist, 4), round(step, 2))
            check(tip < tip_limit and wrist < .23 and step < step_limit, f"Blade or arm jump {tag}")


def verify(path, control=None, images=False):
    verify_recovery(path, images)
    current = tracks(path)
    if control:
        compare(control, path)
        baseline = tracks(control)
    problems = []
    for (side, move), rows in current.items():
        tag = f"{side:+} {move}"
        first = STARTS[move]
        peak = scan(rows, first)
        check(int(rows[first]["start"]) == first and int(rows[first]["damage"]) > 0,
              f"Missing first contact {tag}")
        if images:
            direction = "R" if side == 1 else "L"
            for t in range(10):
                image = path / f"lead_{direction}_{move}_{t:03}.jpg"
                check(image.is_file() and image.stat().st_size > 0, f"Missing {image}")
        for i, r in enumerate(rows):
            check(0 <= float(r["bindError"]) <= .005, f"Hilt binding {tag} t{i}")
            check(all(float(r[k]) > 0 for k in ("tipX", "guardX", "tipY")), f"Blade position {tag} t{i}")
            check(19 <= float(r["flex"]) <= 100 and 0 <= float(r["wrist"]) <= 32, f"Arm limits {tag} t{i}")
            if int(r["damage"]) and not move.startswith("kick"):
                check(float(r["edgeDot"]) > 0 and float(r["travel"]) > .001, f"Cut direction {tag} t{i}")
        if control:
            old = baseline[side, move]
            before = scan(old, first)
            print(tag, "previous", *(round(x, 4) for x in before))
            check(len(old) == len(rows), f"Missing recovery {tag}")
            # Preserve both contacts and the complete return outside
            # the inactive arm track for the low sweep (ages 21..37).
            for i, (a, b) in enumerate(zip(old[first:], rows[first:]), first):
                check(a["move"] == b["move"] and a["age"] == b["age"] and a["damage"] == b["damage"],
                      f"Action timing {tag} t{i}")
                changed = move == "kickD" and 21 <= int(b["age"]) <= 37
                parts = ("r", "s", "head") if changed else ("s", "e", "w", "h", "b", "t")
                for k in parts:
                    if not math.dist(point(a, k), point(b, k)) <= .001:
                        problems.append(f"Contact or return {tag} t{i} {k}")
                        break
        print(tag, "current ", *(round(x, 4) for x in peak))
        # At 60 Hz a fast torso turn can coexist with almost no
        # blade motion. Bound the joint angle and displacement separately.
        if not (peak[0] < 45 and peak[1] < .25 and peak[2] < .27 and
                peak[3] < .25 and peak[4] < .25 and peak[5] < .65 and peak[6] < .30):
            problems.append(f"Startup jump {tag}")
    check(not problems, f"{len(problems)} problems, first samples {problems[:6]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--images", action="store_true")
    args = parser.parse_args()
    verify(args.directory, args.control, args.images)
