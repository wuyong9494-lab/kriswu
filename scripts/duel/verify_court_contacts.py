#!/usr/bin/env python3
"""Match every Court contact emitter to the independent combat trace for the same tick."""
from collections import Counter
import csv
import math
from pathlib import Path
import sys


def read(path):
    with path.open(encoding='utf-8-sig', newline='') as f:
        yield from csv.DictReader(f)


def expected(before, after, hero):
    """Prefer break over deflect, and reply over the underlying strike."""
    def grew(key):
        return int(after[key]) > int(before[key])

    if grew("breaks"):
        return "Break"
    if grew("crossings"):
        return "Crossing"
    if grew("deflects"):
        return "StrongCatch" if after["test"] == "strong" else "Deflect"
    if grew("blocks"):
        return "Guard"
    if grew("replyHits"):
        return "Reply"
    if int(after["otherhp"]) < int(before["otherhp"]):
        blunt = hero in ("SunDeng", "LiuQuanwei") or "Kick" in after["move"]
        return "Blunt" if blunt else "Cut"
    if int(after["hp"]) < int(before["hp"]):
        # Only the opponent's basic weapon strike is used in this exercise.
        return "Blunt" if hero == "XuXiao" else "Cut"
    return None


def audit(root):
    errors = []
    totals = Counter()
    matched = 0
    for hero in ("WuYong", "XuXiao", "SunDeng", "LiuQuanwei"):
        cases = {}
        for r in read(root / f"round_{hero}.csv"):
            key = (int(r["side"]), r["test"], float(r["gap"]), int(r["t"]))
            if key in cases:
                raise ValueError(f"{hero} repeated tick {key}")
            cases[key] = r
        for side in (1, -1):
            serial, age = 0, 0.
            counts = Counter()
            seen = set()
            for r in read(root / f"fx_{hero}_{side}.csv"):
                t = int(r["tick"])
                key = side, r["key"], float(r["gap"]), t
                if not t:
                    serial, age = 0, 0.
                n, vertices = int(r["serial"]), int(r["vertices"])
                elapsed = float(r["age"])
                fresh = n > serial
                actual = r["kind"] if fresh else None
                if n - serial not in (0, 1):
                    errors.append((hero, key, "event jump", serial, n))
                if fresh:
                    counts[actual] += 1
                    if vertices <= 0 or not all(0 <= float(r[d]) <= 1 for d in ("x", "y")):
                        errors.append((hero, key, "missing mesh or offscreen"))
                if n and (not math.isfinite(elapsed) or elapsed < 0 or
                          (not fresh and elapsed < age) or (elapsed >= .245 and vertices)):
                    errors.append((hero, key, "invalid age or lingering mesh", elapsed, vertices))
                if not n and vertices:
                    errors.append((hero, key, "mesh before contact"))
                if key in cases:
                    if key in seen:
                        errors.append((hero, key, "duplicate"))
                    seen.add(key)
                    prev = cases[key[:3] + (t-1,)] if t else cases[key]
                    want = expected(prev, cases[key], hero)
                    if actual != want:
                        errors.append((hero, key, "expected", want, "got", actual))
                    matched += 1
                    if actual:
                        totals[actual] += 1
                elif hero != "WuYong" or key[1] not in ("heavy", "combo", "reply"):
                    errors.append((hero, key, "missing round row"))
                serial, age = n, elapsed
            missing = {k for k in cases if k[0] == side} - seen
            if missing or not seen or not counts:
                errors.append((hero, side, "missing trace or events", len(missing)))
            print(hero, side, len(seen), "ticks", sum(counts.values()), "contacts including arm checks")
    print("matched", matched, "ticks", sum(totals.values()), "contacts", dict(totals))
    print("contact errors", len(errors), errors[:8])
    return bool(errors)


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
