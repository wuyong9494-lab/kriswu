"""Keep Wu's heavy release and second-cut recovery continuous in the match camera."""
import math
import sys
from collections import Counter, defaultdict
from pathlib import Path

if __package__:
    from .verify_wu_cadence import RATES, point, rows
else:
    from verify_wu_cadence import RATES, point, rows


def direction(row, start, end):
    a, b = point(row, start), point(row, end)
    v = tuple(y - x for x, y in zip(a, b))
    length = math.hypot(*v)
    if length < 1e-6:
        raise ValueError(f"Collapsed {start}-{end} at {row['test']} {row['t']}")
    return tuple(x / length for x in v)


def peak_turn(data, start, end):
    axes = [direction(r, start, end) for r in data]
    return max(math.degrees(math.acos(max(-1., min(1., sum(x*y for x, y in zip(a, b))))))
               for a, b in zip(axes, axes[1:]))


def metrics(data, heavy):
    # Use the last stopped sample as the entry to the heavy follow-through.
    move, lo, hi = (4, 22, 29) if heavy else (2, 15, 24)
    window = [r for r in data if int(r["move"]) == move and lo <= int(r["age"]) <= hi]
    if heavy:
        begin = next(i for i, r in enumerate(window) if int(r["age"]) > lo)
        window = window[max(0, begin-1):]
    def travel(joint):
        return max(math.dist(point(a, joint), point(b, joint)) for a, b in zip(window, window[1:]))
    # Count a vertical reversal only when successive displacements have opposite signs.
    v = [float(r["v"]) for r in window]
    dv = [y-x for x, y in zip(v, v[1:])]
    reversal = max((abs(b-a) for a, b in zip(dv, dv[1:]) if a*b < 0), default=0.)
    return (peak_turn(window, "s", "e"), peak_turn(window, "e", "w"),
            peak_turn(window, "b", "t"), travel("w"), travel("t"), reversal)


def verify(root):
    cases = {"heavy": [(4, 22, 8261)], "combo": [(1, 10, 8432), (2, 12, 8183)]}
    links = {"link16": 1, "link19": 0, "link22": 2}
    parts = Counter(body=1, offHand=1, top=1, armor=1, legs=1, details=1, other=2)
    runs, meshes = defaultdict(list), defaultdict(Counter)
    for r in rows(root / "cadence.csv"):
        runs[int(r["side"]), r["test"]].append(r)
    for r in rows(root / "cadence_steel.csv"):
        key = int(r["side"]), r["test"], int(r["t"])
        if int(r["triangles"]) < 1 or any(int(r[k]) for k in ("blade", "guard", "tail")):
            raise ValueError(f"Invalid geometry or self-intersection {key} {r['part']}")
        meshes[key][r["part"]] += 1
    checked = 0
    for case in (*cases, *links):
        for hz, phase in RATES:
            tag = f"{case}_{hz}_{phase}"
            for side in (1, -1):
                data, mirror = runs[side, tag], runs[-side, tag]
                if not data or len(data) != len(mirror):
                    raise ValueError(f"Unpaired {tag}")
                if case in links:
                    lift = [r for r in data if r["move"] == "3"]
                    tap = int(case[4:])
                    if (not lift or int(lift[-1]["age"]) < 20 or
                            not tap <= int(lift[0]["press"]) <= tap+1 or
                            any(int(r["path"]) != links[case] for r in lift)):
                        raise ValueError(f"Third input lost or routed incorrectly {side} {tag}")
                else:
                    expected = 7*hz//4 if case == "heavy" else 3*hz//2
                    if len(data) != expected or data[-1]["move"] != "0":
                        raise ValueError(f"Missing recovery {side} {tag}")
                hits = []
                for i, (r, other) in enumerate(zip(data, mirror)):
                    key = side, tag, i
                    if int(r["t"]) != i or meshes.pop(key, None) != parts:
                        raise ValueError(f"Incomplete mesh {key}")
                    if any(not math.isfinite(float(v)) for k, v in r.items() if k != "test"):
                        raise ValueError(f"Non-finite pose {key}")
                    if not (0 <= float(r["bind"]) < .005 and 0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1):
                        raise ValueError(f"Binding or camera {key}")
                    if any(r[k] != other[k] for k in ("move", "age", "stop", "hp", "path")):
                        raise ValueError(f"Different mirrored result {key}")
                    if i and int(r["hp"]) != int(data[i-1]["hp"]):
                        hits.append(tuple(int(r[k]) for k in ("move", "age", "hp")))
                        if float(r["edge"]) <= 0:
                            raise ValueError(f"Back of blade at contact {key}")
                    if hz == 60 and case in cases:
                        shot = root / f"touch_{tag}_{side}_{i:03d}.jpg"
                        if shot.stat().st_size == 0:
                            raise ValueError(f"Empty image {key}")
                    checked += 1
                if hits != cases.get(case, [(3, 16, 7857)]):
                    raise ValueError(f"Contact change {side} {tag} {hits}")
                if case in cases:
                    m = metrics(data, case == "heavy")
                    print(tag, side, "arm, forearm, blade, wrist, tip, reversal", *(round(x, 4) for x in m))
                    # A 30 Hz camera can span two steps. Faster displays may
                    # repeat the same key while the torso continues to blend.
                    # Limit the biggest jump, not the size of the whole swing.
                    if case == "heavy":
                        limits = (21, 33, 31, .24, .68, .12) if hz == 30 else (13, 18, 18, .15, .35, .08)
                    elif hz == 30:
                        limits = (20, 18, 20, .16, .70, .16)
                    else:
                        limits = (12, 12, 11, .10, .35, .05 if hz == 60 else .09)
                    if any(x > cap for x, cap in zip(m, limits)):
                        raise ValueError(f"Recovery jump {side} {tag} {m}")
    if meshes or len(runs) != 2*len(RATES)*(len(cases)+len(links)):
        raise ValueError("Unexpected capture data")
    print(f"PASS {len(runs)} runs, {checked} frames")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
