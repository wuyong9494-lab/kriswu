#!/usr/bin/env python3
"""Check actual blade contacts from the full Unity defense capture."""
from collections import defaultdict
import argparse
import csv
import math
from pathlib import Path

# Slots are ordered by initiating the heavy vs responding to it, independent
# of where the camera and Wu are. Recoil is measured away from contact.
CASES = {
    "press": ("HeavyPress", (120, 72), (4, 10), (.55, 2.35)),
    "yield": ("Yield", (84, 16), (11, 4), (1.4, 1.6)),
    "hold": ("Press", (64, 68), (4, 9), (.35, 2.15)),
    "equal": ("Even", (72, 72), (8, 8), (1.65, 1.65)),
}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def projected_distance(q, a, b):
    dx, dy = b[0]-a[0], b[1]-a[1]
    length2 = dx*dx + dy*dy
    check(length2 > 1., "collapsed blade")
    t = ((q[0]-a[0])*dx + (q[1]-a[1])*dy) / length2
    t = min(1., max(0., t))
    return math.dist(q, (a[0] + t*dx, a[1] + t*dy))


def verify_projection(path, keys):
    # Both measured socket segments should touch the flash in the actual
    # 640x360 camera. Never substitute a solver target for a rendered edge.
    frames = set()
    worst = [0., 0., 0.]
    with path.open(encoding="utf-8-sig") as source:
        for row in csv.DictReader(source):
            t = int(row["t"])
            if not 0 <= t < 3:
                continue
            key = int(row["side"]), int(row["heavy"]), row["plan"]
            check((key,t) not in frames, f"duplicate contact {key} {t}")
            frames.add((key,t))
            a,b,c,d = [(640*float(row[k+"x"]),360*float(row[k+"y"])) for k in "abcd"]
            q = 640*float(row["photoX"]), 360*float(row["photoY"])
            check(0 < q[0] < 640 and 0 < q[1] < 360, f"off-screen flash {key} {t}")
            check(math.dist(a,c) > 20, f"hilts stacked {key} {t}")
            # Check both moving edges through the shared stop.
            for name, start, end in (("Wu",a,b),("Xu",c,d)):
                error = projected_distance(q, start, end)
                check(error <= (2.0 if t == 0 else 4.0), f"{key} {t} {name} missed by {error:.2f}px")
                worst[t] = max(worst[t], error)
    check(frames == {(key,t) for key in keys for t in range(3)}, "missing contact projections")
    print("PASS", len(frames), "contact frames. Maximum error (px) by tick", *(round(d,2) for d in worst))


def verify_clearance(root, keys):
    """Check the rendered helmet, plus withdrawal before the first buffered jab."""
    frames = {}
    with (root / "pressure_clearance.csv").open(encoding="utf-8-sig") as source:
        for r in csv.DictReader(source):
            key = int(r["side"]), int(r["heavy"]), r["plan"]
            t = int(r["t"])
            check((key, t) not in frames, f"duplicate helmet sample {key} {t}")
            check(int(r["vertices"]) > 0, f"missing helmet mesh {key} {t}")
            gap = float(r["gapPx"])
            # Leave room for the width of the rendered steel. The three
            # held frames must read separately even at half resolution.
            threshold = 8. if 0 <= t <= 2 else 2.
            check(math.isfinite(gap) and gap >= threshold,
                  f"helmet clearance {key} {t} only {gap:.2f}px")
            frames[key, t] = gap
    check(set(frames) == {(k,t) for k in keys for t in range(-6,8)}, "missing helmet samples")
    paths = {}
    with (root / "pressure_edge.csv").open(encoding="utf-8-sig") as source:
        for r in csv.DictReader(source):
            t = int(r["t"])
            if not 2 <= t <= 7:
                continue
            key = int(r["side"]), int(r["heavy"]), r["plan"]
            heel, tip = [(640*float(r[k+"x"]), 360*float(r[k+"y"])) for k in "cd"]
            check((key,t) not in paths and math.dist(tip,heel) > 1., f"invalid blade sample {key} {t}")
            paths[key,t] = tip, math.atan2(tip[1]-heel[1], tip[0]-heel[0])
    check(set(paths) == {(k,t) for k in keys for t in range(2,8)}, "missing recoil samples")
    peak = turn = 0.
    for key in keys:
        for t in range(3,8):
            prev, a = paths[key,t-1]
            tip, b = paths[key,t]
            speed = math.dist(tip,prev)
            degrees = abs(math.degrees(math.remainder(b-a, math.tau)))
            check(speed < 60 and degrees < 22,
                  f"recoil jump {key} {t} moved {speed:.2f}px, rotated {degrees:.2f} deg")
            peak, turn = max(peak,speed), max(turn,degrees)
    print("PASS", len(frames), "helmet samples. Minimum gap (px)", round(min(frames.values()),2),
          "Max rebound (px, deg)", round(peak,2), round(turn,2))


def verify(root):
    groups = defaultdict(list)
    with (root / "pressure.csv").open(encoding="utf-8-sig") as source:
        for row in csv.DictReader(source):
            groups[int(row["side"]), int(row["heavy"]), row["plan"]].append(row)
    expected = {(face, slot, name) for face in [1, -1] for slot in [0, 1]
                for name in CASES if not (name == "equal" and slot == 1)}
    check(set(groups) == expected, f"case mismatch {expected ^ set(groups)}")
    for key, rows in groups.items():
        face, slot, name = key
        outcome, costs, recoveries, recoil = CASES[name]
        check([int(r["t"]) for r in rows] == list(range(-6, 21)), f"{key} incomplete trace")
        approach, contact = rows[:6], rows[6:]
        hit = contact[0]

        def pair(r, field, convert=int):
            values = (convert(r[field]), convert(r["foe" + field.title()]))
            return values[::-1] if slot else values

        check(pair(approach[-1], "move", str) == ("Heavy", "Heavy" if name == "equal" else "Jab"),
              f"{key} wrong input")
        check(all(int(r["clashes"]) == 0 for r in approach), f"{key} early contact")
        check(all(int(r["clashes"]) == 1 for r in contact[:15]), f"{key} missing or duplicate clash")
        check(all(pair(r, "loss") == (0, 0) for r in rows[:6+15]), f"{key} free damage")
        check(hit["kind"] == "Crossing" and hit["outcome"] == outcome, f"{key} wrong feedback")
        check(pair(hit, "cost") == costs, f"{key} spent {pair(hit, 'cost')}")
        check(pair(hit, "stun") == recoveries, f"{key} recovery")
        check(all(abs(v-w) < .001 for v, w in zip(pair(hit, "recoil", float), recoil)), f"{key} recoil")
        check([int(r["stop"]) for r in contact[:4]] == [3, 2, 1, 0], f"{key} shared stop")
        check(any(int(r["vertices"]) > 0 and 0 < float(r["x"]) < 1 and 0 < float(r["y"]) < 1
                  for r in contact[:4]), f"{key} no visible flash")
        start = tuple(next((t for t, r in enumerate(contact)
                            if pair(r, "move", str)[i] == "Jab"), None) for i in [0, 1])
        check(start == tuple(v+4 for v in recoveries), f"{key} next actions {start}")
        if name in ("press", "yield"):
            for t in range(27):
                frame = root / f"press_{face}_{slot}_{name}_{t:02d}.jpg"
                check(frame.stat().st_size > 1024, f"{key} empty shot {t}")
        print(face, slot, name, outcome, "cost", *costs, "next jab", *start)
    verify_projection(root / "pressure_edge.csv", expected)
    verify_clearance(root, expected)
    print("PASS", len(groups), "contacts / both directions / both weapon roles")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    verify(parser.parse_args().folder)
