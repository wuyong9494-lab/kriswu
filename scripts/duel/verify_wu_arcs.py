#!/usr/bin/env python3
"""Inspect each normal sword wind-up through the first reactive frames."""
import math
import sys
from pathlib import Path

if __package__:
    from .verify_wu_brace import read, check
    from .verify_wu_cut_entry import point
else:
    from verify_wu_brace import read, check
    from verify_wu_cut_entry import point


# Startup ticks and minimum change in elevation from apex to impact.
# The rising cut dips and then lifts, so its range uses the low point.
ARCS = dict(jab=(10, 26), heavy=(22, 39), forward=(14, 38),
            up=(15, 10), back=(16, 41), down=(16, 55))


def verify_reply(rows, label):
    # Include the very last held guard, not just the first two attack samples.
    begin = next((i for i, r in enumerate(rows) if r["move"] == "6" and r["age"] == "0"), -1)
    check(begin > 0 and int(rows[begin - 1]["deflects"]) > 0, f"Missing parry before {label}")
    arc = rows[begin-1:begin+16]
    check([int(r["age"]) for r in arc[1:]] == list(range(16)), f"Interrupted {label}")
    hits = [r for r in rows if int(r["damage"]) > 0]
    check(hits == [arc[-1]] and float(hits[0]["edgeDot"]) > .7, f"Missed edge {label}")
    step = max(float(r["step"]) for r in arc[1:])
    check(step < 35, f"Upper arm snapped on {label} {step:.2f}")
    for bone, limit in (("e", .20), ("w", .22), ("t", .54)):
        peak = max(math.dist(point(a, bone), point(b, bone)) for a, b in zip(arc, arc[1:]))
        check(peak <= limit, f"Jump {label} {bone} {peak:.3f}")
        print(label, bone, "peak step (m)", round(peak, 3), "arm (deg)", round(step, 2))


def verify(path):
    data = read(path / "ward.csv")
    for side in (1, -1):
        direction = "R" if side > 0 else "L"
        reply = [r for r in data if int(r["side"]) == side and r["test"] == "reply"]
        verify_reply(reply, f"{direction} reply")
        for t in range(10, 43):
            shot = path / f"reply_{direction}_{t:03}.jpg"
            check(shot.is_file() and shot.stat().st_size > 0, f"Missing {shot.name}")
        for key, (hit, minimum) in ARCS.items():
            rows = [r for r in data if int(r["side"]) == side and r["test"] == key]
            tag = f"{direction} {key}"
            check([int(r["t"]) for r in rows[:hit+11]] == list(range(hit+11)), f"Missing frames {tag}")
            for i in range(hit+11):
                shot = path / f"lead_{direction}_{key}_{i:03}.jpg"
                check(shot.is_file() and shot.stat().st_size > 0, f"No capture {shot}")
            check(int(rows[hit]["damage"]) > 0 and float(rows[hit]["edgeDot"]) > .7, f"Bad edge {tag}")
            lead = rows[:hit+1]
            check([int(r["age"]) for r in lead] == list(range(hit+1)), f"Interrupted {tag}")
            pitch = [math.degrees(math.asin(float(r["bladeUp"]))) for r in lead]
            swing = pitch[-1]-min(pitch) if key == "up" else max(pitch)-pitch[-1]
            check(swing >= minimum, f"Short arc {tag} {swing:.1f}")
            shoulder = max(float(r["step"]) for r in lead)
            check(shoulder < 35, f"Upper arm snapped {tag} {shoulder:.1f}")
            for r in lead:
                check(abs(float(r["roll"])) <= 67 and abs(float(r["foreRoll"])) < 35 and
                      19 < float(r["flex"]) < 99 and float(r["wrist"]) < 32, f"Joint limit {tag}")
            for bone, limit in (("e", .222), ("w", .236), ("t", .54)):
                peak = max(math.dist(point(a, bone), point(b, bone)) for a, b in zip(lead, lead[1:]))
                check(peak <= limit, f"Jump {tag} {bone} {peak:.3f}")
            print(tag, "elevation range / upper arm step", round(swing, 1), round(shoulder, 1))


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
