"""Replay the third input on both sides of the second cut's recovery boundary."""
import math
from collections import Counter, defaultdict
from pathlib import Path
import sys

if __package__:
    from .verify_wu_cadence import RATES, rows
else:
    from verify_wu_cadence import RATES, rows


def verify(root):
    runs = defaultdict(list)
    for r in rows(root / "cadence.csv"):
        runs[int(r["side"]), r["test"]].append(r)
    meshes = defaultdict(Counter)
    errors = Counter()
    for r in rows(root / "cadence_steel.csv"):
        key = int(r["side"]), r["test"], int(r["t"])
        if int(r["triangles"]) < 1:
            raise ValueError(f"Missing geometry {key}")
        meshes[key][r["part"]] += 1
        for section in ("blade", "guard", "tail"):
            if int(r[section]):
                print("Intersection", *key, section, r["part"])
                errors[key[1], section, r["part"]] += 1
    # The two accessory renderers are each reported as "other".
    expected_parts = Counter(body=1, offHand=1, top=1, armor=1, legs=1, details=1, other=2)
    checked = set()
    contact = {}
    for press in (16, 19, 22, 31, 37):
        for hz, phase in RATES:
            tag = f"link{press}_{hz}_{phase}"
            for side in (1, -1):
                data = runs[side, tag]
                if not data or len(data) != len(runs[-side, tag]):
                    raise ValueError(f"Missing or uneven capture {side} {tag}")
                lift = [r for r in data if r["move"] == "3"]
                if data[0]["move"] != "2" or not lift or int(lift[-1]["age"]) < 20:
                    raise ValueError(f"Incomplete third stroke {side} {tag}")
                if press in (16, 37) and data[-1]["move"] != "0":
                    errors[tag, "no recovery"] += 1
                expected = 1 if press == 16 else 0 if press == 19 else 2
                if any(int(r["path"]) != expected for r in lift):
                    errors[tag, "wrong handoff"] += 1
                if not press <= int(lift[0]["press"]) <= press+1:
                    errors[tag, "wrong input time"] += 1
                # Earlier taps continue the string. A deliberate pause can
                # reset scaling, so compare outcomes within a single timing.
                hits = [(int(r["age"]), int(prev["hp"]) - int(r["hp"]))
                        for prev, r in zip(data, data[1:]) if int(r["hp"]) < int(prev["hp"])]
                if len(hits) != 1 or hits[0][0] != 16 or hits != contact.setdefault(press, hits):
                    errors[tag, "contact changed across display rates"] += 1
                for i, r in enumerate(data):
                    key = side, tag, i
                    if int(r["t"]) != i or meshes[key] != expected_parts:
                        raise ValueError(f"Incomplete frame {key}")
                    if any(not math.isfinite(float(v)) for k, v in r.items() if k != "test"):
                        raise ValueError(f"Nonfinite pose {key}")
                    checked.add(key)
                    if not (0 <= float(r["bind"]) < .005 and 0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1):
                        errors[tag, "grip or camera"] += 1
                    if any(r[k] != runs[-side, tag][i][k] for k in ("age", "move", "path", "stop", "hp")):
                        errors[tag, "asymmetric"] += 1
                    if i and int(r["hp"]) < int(data[i-1]["hp"]) and float(r["edge"]) <= 0:
                        errors[tag, "back of blade"] += 1
    if set(meshes) != checked:
        raise ValueError("Unexpected probe frames")
    print(len(runs), "chains,", len(checked), "render frames")
    if errors:
        raise ValueError(errors)


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
