#!/usr/bin/env python3
"""Check Wu's tap, combo-to-guard and first free step after hit-stun in CaptureDefense."""
import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path


def check(ok, message):
    if not ok:
        raise ValueError(message)


def read(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def grouped(path, column):
    cases = defaultdict(list)
    for r in read(path):
        if column == "test" and r[column] not in ("tap", "combo"):
            continue
        for name, value in r.items():
            if name not in ("source", "shot", "test"):
                check(math.isfinite(float(value)), f"{path} non-finite {name} at {r['t']}")
        cases[int(r["side"]), r[column]].append(r)
    return cases


def peak(rows, start, end):
    def travel(a, b, prefix):
        return math.dist([float(a[prefix+k]) for k in "xyz"], [float(b[prefix+k]) for k in "xyz"])
    return tuple(max(values) for values in zip(*(
        (travel(rows[i-1], rows[i], "t"), travel(rows[i-1], rows[i], "w"), float(rows[i]["step"]))
        for i in range(start, end))))


def coverage(rows, side, length):
    check([int(r["t"]) for r in rows] == list(range(length)), f"Timeline side={side}")
    for r in rows:
        check(int(r["face"]) == side, f"Unexpected facing at {r['t']}")
        check(0 <= float(r["bindError"]) <= .005, f"Tip unbound at {r['t']}")
        check(19 <= float(r["flex"]) <= 100 and 0 <= float(r["wrist"]) <= 32 and
              abs(float(r["roll"])) <= 72.1, f"Arm limit at {r['t']}")


def upright(row):
    return (float(row["bladeUp"]) >= math.cos(math.radians(25)) and
            min(float(row[k]) for k in ("tipX", "guardX", "tipY")) > 0)


def image(path, side, test, t):
    name = f"brace_{side}_{test}_{t:03}.jpg"
    shot = path / name
    check(shot.is_file() and shot.stat().st_size > 0, f"Missing {name}")
    return name


def motion(path, images, enforce=True):
    cases = grouped(path / "ward.csv", "test")
    metrics = {}
    for side in (1, -1):
        for test in ("tap", "combo"):
            rows = cases[side, test]
            tap = test == "tap"
            coverage(rows, side, 36 if tap else 145)
            start, end = (11, 20) if tap else (113, 129)
            label = f"{side} {test}"
            check([i for i, r in enumerate(rows) if int(r["guardHeld"])] ==
                  ([start] if tap else list(range(start, end))), f"Input {label}")
            if tap:
                check([int(r["deflects"]) for r in rows] == [0]*14+[1]*22, f"Deflection {label}")
            else:
                check([int(r["move"]) for r in rows if int(r["damage"])] == [1, 2, 3], f"Combo {label}")
                check(all(int(r["guarding"]) for r in rows[start:end]), f"Guard dropped {label}")
            check(all(upright(r) for r in rows[start+3:end]), f"Brace {label}")
            check(all(min(float(r[c]) for c in ("tipX", "guardX", "tipY")) > 0
                      for r in rows[start:]), f"Blade crossed behind or below {label}")
            check(abs(float(rows[-1]["bladeUp"]) - .42) < .04, f"Did not settle {label}")
            if images:
                for i in range(4 if tap else 100, len(rows)):
                    image(path, side, test, i)
            for phase, low, high in (("raise", start, start+5), ("lower", end, end+10)):
                value = peak(rows, low, high)
                metrics[side, test, phase] = value
                if enforce:
                    # Per display step at 60 Hz, relative to the fighter root.
                    limits = (.85, .21, 51) if phase == "raise" else (.42, .14, 32)
                    check(all(0 <= v <= lim for v, lim in zip(value, limits)),
                          f"Discontinuity {label} {phase} {value}")
    return metrics


def recovery(path, images):
    cases = grouped(path / "brace.csv", "held")
    outcomes = {}
    for side in (1, -1):
        for held in ("1", "0"):
            rows = cases[side, held]
            coverage(rows, side, 86)
            label = f"{side} held={held}"
            hits = [i for i in range(1, len(rows)) if int(rows[i]["hp"]) < int(rows[i-1]["hp"])]
            check(len(hits) == 1, f"Expected one hit {label}")
            hit = hits[0]
            check(int(rows[hit]["stun"]) > 0 and int(rows[hit]["input"]) == 0, f"Setup {label}")
            free = next(i for i in range(hit+1, len(rows)) if int(rows[i]["stun"]) == 0)
            check(hit+8 < free < 65, f"Incomplete stun or hold {label}")
            check(any(int(r["input"]) for r in rows[hit+1:free]), f"No guard during stun {label}")
            check(all(not int(r["parry"]) for r in rows), f"Re-armed parry {label}")
            for i, r in enumerate(rows):
                expected = held == "1" and free <= i < 72
                check(bool(int(r["guard"])) == expected, f"Guard {label} t={i}")
                if i >= free:
                    check(bool(int(r["input"])) == expected, f"Input {label} t={i}")
                    check((r["source"] == "guard") == expected, f"Wrong clip {label} t={i}")
                    if expected and i >= free+4:
                        check(upright(r), f"Guard position {label} t={i}")
                if images and held == "1" and i >= 8:
                    check(r["shot"] == image(path, side, "hit", i), f"Wrong shot {label} t={i}")
            outcomes[side, held] = (hit, free, int(rows[0]["hp"]) - int(rows[-1]["hp"]))
            print(label, "hit / first free / damage", *outcomes[side, held], rows[free]["source"])
    check(len(set(outcomes.values())) == 1, "Stun timing or damage differs")


def shoulder(path, images):
    """Check the motion relative to Wu's original clavicle, not camera framing."""
    trace = path / "shoulder.csv"
    if not trace.exists():  # Older captures and the brace-end pass lack this probe.
        return
    rows = defaultdict(list)
    for r in read(trace):
        side, tick, kind = int(r["side"]), int(r["t"]), r["test"]
        label = f"{side} {kind} {tick}"
        check(side in (-1, 1) and int(r["face"]) == side, f"Facing {label}")
        radius = float(r["radius"])
        check(radius > .1 and abs(radius - float(r["rawRadius"])) < .001,
              f"Stretched clavicle {label}")
        check(19 <= float(r["flex"]) <= 100 and 0 <= float(r["wrist"]) <= 32
              and abs(float(r["roll"])) <= 72.1, f"Shoulder test joint limit {label}")
        if kind == "stance" and images and (tick % 30 == 0 or tick in (259, 263, 289, 292, 364, 369, 375)):
            shot = f"shoulder_{side}_{tick:03}.jpg"
            check(r["shot"] == shot and (path / shot).is_file(), f"Missing {shot}")
        rows[side, kind].append(r)

    def drop(r):
        return float(r["rawY"]) - float(r["shoulderY"])

    for side in (1, -1):
        stance, tap = rows[side, "stance"], rows[side, "tap"]
        for track, length in ((stance, 400), (tap, 36)):
            check([int(r["t"]) for r in track] == list(range(length)), f"Missing shoulder data {side}")
        check(all(int(r["motion"]) == 0 for r in stance), f"Unexpected attack {side}")
        # 240 idle ticks, 19 walk ticks, 30 stopped, 75 guard, 36 released.
        idle = stance[:240] + stance[274:289] + stance[380:]
        held = stance[301:364]
        check(all(r["source"] == "idle" for r in idle), f"Wrong idle {side}")
        check(all(r["source"] == "guard" for r in held), f"Wrong guard {side}")
        check(all(.045 < drop(r) < .10 for r in idle), f"Raised idle shoulder {side}")
        check(all(.015 < drop(r) < .065 for r in held), f"Raised guard shoulder {side}")
        flex = [float(r["flex"]) for r in stance[:240]]
        check(1.0 < max(flex)-min(flex) < 6.0, f"Idle elbow excursion {side}")
        fold = float(tap[14]["flex"]) - float(tap[10]["flex"])
        check(12 < fold < 30, f"Elbow did not fold on catch {side}")
        drift = max(abs(drop(a) - drop(b)) for a, b in zip(stance, stance[1:]))
        check(drift < .04, f"Shoulder offset snapped {side}")
        print(side, "idle / guard drop (mm), elbow bend on catch (deg), peak offset step (mm)",
              *(round(1000 * sum(map(drop, track)) / len(track), 1) for track in (idle, held)),
              round(fold, 1), round(drift * 1000, 1))


def compare(old, new):
    a, b = (read(p / "round_WuYong.csv") for p in (old, new))
    check(len(a) == len(b) and len(b) > 0, "Missing combat steps")
    fields = ("hero side test gap t move age stun hp otherhp myguard guard face othermove otherage "
              "guardIn weaponIn shadowIn otherIn verticalIn deflects blocks breaks crossings stop "
              "energy replyHits precision breakCredit riposte").split()
    for i, (x, y) in enumerate(zip(a, b)):
        for k in fields:
            check(x[k] == y[k], f"Gameplay changed on row {i} field {k}")
    print(len(b), "matching combat steps")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--images", action="store_true")
    args = parser.parse_args()
    current = motion(args.directory, args.images)
    recovery(args.directory, args.images)
    shoulder(args.directory, args.images)
    base = {}
    if args.control:
        compare(args.control, args.directory)
        base = motion(args.control, False, enforce=False)
    print("side test phase, peak tip (m), wrist (m), arm (deg) per step")
    for key, row in current.items():
        before = [*(round(v, 3) for v in base[key]), "->"] if base else []
        print(*key, *before, *(round(v, 3) for v in row))


if __name__ == "__main__":
    main()
