"""Check Wu's display skeleton at render rates above and below the simulation clock."""
from collections import Counter, defaultdict
import csv
import math
from pathlib import Path
import sys


MOVES = {"jab": 1, "heavy": 4, "forward": 5, "back": 8, "down": 7, "up": 6, "kickD": 12, "combo": 2}
RATES = [(60, 0), (90, 0), (120, 0), (30, 0), (30, 1)]


def rows(path):
    with path.open(newline="") as stream:
        yield from csv.DictReader(stream)


def verify(root):
    runs = defaultdict(list)
    for row in rows(root / "cadence.csv"):
        runs[int(row["side"]), row["test"]].append(row)
    surfaces = defaultdict(set)
    errors = Counter()
    frames = set()
    for row in rows(root / "cadence_steel.csv"):
        key = int(row["side"]), row["test"], int(row["t"])
        surfaces[key].add(row["part"])
        if int(row["triangles"]) <= 0:
            raise ValueError(f"Empty mesh {key}")
        for section in ("blade", "guard", "tail"):
            if int(row[section]):
                errors[key[1], section, row["part"]] += 1
                print("Intersection", *key, section, row["part"])
    impacts = {}
    for sample, move in MOVES.items():
        for hz, phase in RATES:
            tag = f"{sample}_{hz}_{phase}"
            count = 3*hz//2 if sample == "combo" else 3*hz//4
            for side in (1, -1):
                data = runs[side, tag]
                if [int(r["t"]) for r in data] != list(range(count)):
                    raise ValueError(f"Incomplete {side} {tag}")
                if not any(int(r["move"]) == move for r in data):
                    errors[tag, "missing move"] += 1
                if sample == "combo" and int(data[-1]["move"]) != 0:
                    errors[tag, "did not settle"] += 1
                # Compare the outcomes in the same starting stance. Rendering
                # can skip an age at 30 Hz, but cannot add or drop a contact.
                hits = [(int(b["move"]), int(b["hp"])) for a, b in zip(data, data[1:])
                        if int(b["hp"]) < int(a["hp"])]
                if len(hits) != (2 if sample == "combo" else 1) or hits != impacts.setdefault(sample, hits):
                    errors[tag, "inconsistent impact"] += 1
                for frame, r in enumerate(data):
                    key = side, tag, frame
                    if sample == "kickD" and frame:
                        def delta(prefix):
                            return math.sqrt(sum((float(r[prefix+axis])-float(data[frame-1][prefix+axis]))**2
                                                 for axis in "xyz"))
                        # A pole flip used to throw the tip over two metres in
                        # one display frame. Give a two-tick frame more travel.
                        if delta("t") > (1.1 if hz == 30 else .85) or delta("w") > (.45 if hz == 30 else .35):
                            errors[tag, "sweep discontinuity"] += 1
                    frames.add(key)
                    if not {"body", "offHand", "armor", "legs"} <= surfaces.get(key, set()):
                        raise ValueError(f"Incomplete mesh {key}")
                    if not (0 <= float(r["bind"]) < .005 and 0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1):
                        errors[tag, "grip or camera"] += 1
                    if not all(math.isfinite(float(v)) for k, v in r.items() if k != "test"):
                        raise ValueError(f"Nonfinite pose {key}")
                    if any(r[k] != runs[-side, tag][frame][k] for k in ("age", "move", "stop", "hp")):
                        errors[tag, "asymmetric result"] += 1
    if set(surfaces) != frames:
        raise ValueError("Unexpected pose or mesh rows")
    print(len(runs), "runs,", len(frames), "render frames")
    if errors:
        raise ValueError(errors)


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
