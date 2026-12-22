#!/usr/bin/env python3
"""Check actual blade contacts from the full Unity defense capture."""
from collections import defaultdict
import argparse
import csv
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
    print("PASS", len(groups), "contacts / both directions / both weapon roles")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    verify(parser.parse_args().folder)
