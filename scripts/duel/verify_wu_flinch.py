#!/usr/bin/env python3
"""Verify unguarded mid-body hit, thaw and full standing recovery on both sides."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import point
    from .verify_wu_settle import delta, PARTS
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import point
    from verify_wu_settle import delta, PARTS


def peaks(rows, start, end):
    # Positions in both files are relative to the root. Exclude the
    # intentional knockback and camera kick from the joint excursion.
    values = []
    for t in range(start, end):
        a, b = rows[t-1], rows[t]
        angle, _, wrist, grip, _, tip = delta(a, b)
        values.append((math.dist(point(a, "head"), point(b, "head")),
                       math.dist(point(a, "s"), point(b, "s")), wrist, grip, tip, angle))
    return tuple(max(col) for col in zip(*values))


def check_control(control, path):
    compare(control, path)
    old, new = (read(p / "ward.csv") for p in (control, path))
    check(len(old) == len(new) > 0, "Mismatched ward capture")
    fields = "test side t move age face damage stop guardHeld guarding blocks deflects".split()
    for before, after in zip(old, new):
        key = after["test"], int(after["side"]), int(after["t"])
        check(all(before[k] == after[k] for k in fields), f"State changed {key}")
        hit = key[0] == "open" and 20 <= key[2] < 27
        for k in (("r",) if hit else ("r", "s", "e", "w", "h", "b", "t", "head", "ch")):
            check(math.dist(point(before, k), point(after, k)) < .0001, f"Other joint changed {key} {k}")
    for side in (1, -1):
        for label, data in (("before", old), ("after", new)):
            rows = [r for r in data if r["test"] == "open" and int(r["side"]) == side]
            check([int(r["t"]) for r in rows] == list(range(36)), f"Missing control {side}")
            print(side, label, "peak head, shoulder, wrist, grip, tip (m), palm turn (deg)",
                  *(round(v, 4) for v in peaks(rows, 20, 28)))


def verify(path, control=None):
    if control:
        check_control(control, path)
    for side in (1, -1):
        rows = read(path / f"flinch_{side}.csv")
        check([int(r["t"]) for r in rows] == list(range(76)), f"Missing reaction {side}")
        for t, r in enumerate(rows):
            tag = f"{side} t{t}"
            check(int(r["face"]) == side and int(r["guard"]) == 0, f"Wrong control {tag}")
            check(int(r["hp"]) == (8100 if t < 14 else 7864) and r["foeHP"] == rows[0]["foeHP"],
                  f"Wrong contact {tag}")
            check(int(r["stop"]) == (20-t if 14 <= t < 20 else 0), f"Pause changed {tag}")
            check(r["clip"] == ("hit" if int(r["stun"]) else "idle"), f"Wrong clip {tag}")
            check(int(r["restores"]) == t and 0 <= float(r["restoreError"]) < .0001,
                  f"Collision restore {tag}")
            check(0 < float(r["tipU"]) < 1 and 0 < float(r["tipV"]) < 1, f"Blade off screen {tag}")
            check(abs(float(r["roll"])) <= 67 and abs(float(r["foreRoll"])) < 36 and
                  14 < float(r["flex"]) < 67 and 0 < float(r["wrist"]) < 32, f"Joint limit {tag}")
        check(int(rows[20]["stun"]) > 0 and all(r["stun"] == "0" for r in rows[-10:]),
              f"No return to idle {side}")
        check(min(float(r["headx"])*side for r in rows[20:29]) < -.18, f"No recoil {side}")
        peak = peaks(rows, 20, 28)
        print(side, "release", *(round(v, 4) for v in peak),
              "recovery", *(round(v, 4) for v in peaks(rows, 28, len(rows))))
        recovery = peaks(rows, 28, len(rows))
        check(all(a < b for a, b in zip(recovery, (.085, .075, .08, .08, .25, 9))), f"Second snap {side}")
        check(all(a < b for a, b in zip(peak, (.2, .16, .16, .16, .5, 15))), f"Hit snap {side}")
        pixels, mesh = (read(path / f"flinch_{k}_{side}.csv") for k in ("pixels", "surfaces"))
        check(len(pixels) == len(mesh) == 58, f"Missing depth samples {side}")
        for t, (p, m) in enumerate(zip(pixels, mesh), 12):
            tag = f"{side} t{t}"
            shot = f"flinch_{side}_{t:03d}.jpg"
            check(rows[t]["shot"] == shot and (path / shot).stat().st_size > 1024, f"Missing view {tag}")
            check(int(p["t"]) == int(m["t"]) == t and p["test"] == "open", f"Wrong sample {tag}")
            check(int(p["hands"]) == 1 and 0 < int(p["visible"]) <= int(p["total"]) and
                  m["visible"] == p["visible"] and m["total"] == p["total"], f"Obscured grip {tag}")
            check(int(m["gloveFaces"]) > 0 and 0 <= float(m["gloveBindError"]) <= .00001,
                  f"Skin mismatch {tag}")
            for part in PARTS:
                check(int(m[part]) == 0, f"Glove crossed {part} {tag}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--control", type=Path)
    args = parser.parse_args()
    verify(args.capture, args.control)
